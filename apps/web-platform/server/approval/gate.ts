/**
 * Production factory for the gated branch's approval dependency (#4672). Wires the flag seam, the service-role
 * gate-side RPC wrappers, the tenant client for the two owner-scoped reads, and the resolvers for the fields the model
 * cannot supply. Tests drive `permission-callback.ts` with a hand-built `ApprovalGateDeps`; this file is the only place
 * that touches Supabase and git for the gate.
 *
 * Boundary: this module must never import `./decide` (the Owner's decision path). The agent shares this process;
 * test/approval/decide-boundary.test.ts walks the import graph to hold that line.
 */

import { createServiceClient } from "@/lib/supabase/service";
import { getFreshTenantClient } from "@/lib/supabase/tenant";
import { MERGE_CARD_TEXT_VERSION, MERGE_METHODS, type MergeMethod } from "@/lib/approval-merge";
import { isUuid } from "@/lib/is-uuid";
import { ApprovalCanonicalError, COMMIT_SHA_RE, PullRequestRefError, PushBranchRefError, type ServerDerived } from "./canonical";
import { isApprovalQueueEnabled } from "./flag";
import { MergeStateError } from "./merge-refusal";
import { notifyApprovalRequested } from "./notify";
import type { ApprovalGateDeps } from "./gate-types";
import type { ExecutionGrants } from "./grants";
import { consumeApproval, getApprovalStatus, submitApprovalRequest, type ApprovalRpcClient } from "./service";
import { toApprovalRpcClient } from "./rpc-client";
import type { WaitStatus } from "./waiters";
import type { readMergeFacts } from "../github-merge-state";
import type { resolveWorkflowRefCommit } from "../workflow-ref";
import { pullRequestBranchProblem, rejectProtectedBranch, validateBranchFormat } from "../branch-validation";
import { readWorkspaceBranchSha, WorkspaceHeadUnreadable } from "./workspace-head";

/**
 * The commit an approved push sends: the tip of the local branch the call names (#12668), never the workspace HEAD. Work is
 * committed in linked worktrees, so HEAD is often another commit than the one the agent means. Binding it content-addresses
 * the pushed commits. ADR-309 flip item 9b: read as data by `readWorkspaceBranchSha` (no git child, no environment, no repo
 * config). A refusal is a `PushBranchRefError` with a closed code; the gate flow reports it once, and no card is created.
 */
async function localBranchSha(workspacePath: string, branch: string): Promise<string> {
  let sha: string | undefined;
  try {
    sha = readWorkspaceBranchSha(workspacePath, branch);
  } catch (err) {
    throw new PushBranchRefError(err instanceof WorkspaceHeadUnreadable ? err.reason : "ref_unresolvable");
  }
  if (sha === undefined) throw new PushBranchRefError("branch_not_found");
  if (!COMMIT_SHA_RE.test(sha)) throw new PushBranchRefError("not_hex40");
  return sha;
}

/** The branch a push may name: the checks `pushBranch` makes, before the Owner is asked. The repository's own default branch is not known here. */
function pushableBranch(branch: unknown): string {
  if (typeof branch !== "string") throw new PushBranchRefError("branch_name_invalid");
  try {
    validateBranchFormat(branch);
    rejectProtectedBranch(branch);
  } catch {
    throw new PushBranchRefError("branch_name_invalid");
  }
  return branch;
}

/**
 * The base, head and title a pull request of a web conversation may name (#14893). The shared spec fills in `main` for a missing base, so
 * it is checked here, on what the model sent, before the Owner is asked.
 */
function checkPullRequestBranches(snapshot: Readonly<Record<string, unknown>>, defaultBranch: string | null): void {
  if (defaultBranch === null) throw Object.assign(new Error("this session has no pull request tool"), { code: "no_pull_request_tool" });
  const problem = pullRequestBranchProblem(snapshot.head, snapshot.base, defaultBranch);
  if (problem !== null) throw new PullRequestRefError(problem);
  // GitHub refuses an empty title, and the approval would be spent by then.
  if (typeof snapshot.title === "string" && snapshot.title.trim() === "") throw new PullRequestRefError("title_blank");
}

const MEMBER_COUNT_MS = 5_000;

/** A failed read of the gate. It carries the database's error code (or a static one) for the report, never its message. */
const readFailed = (what: "reply target" | "viewer role", code: unknown): Error => Object.assign(new Error(`${what} read failed`), { code });

/** How many people the workspace has now (#14893: a merge is offered with one only). A count that cannot be read throws: nobody may take it for "one". */
export async function countWorkspaceMembers(workspaceId: string): Promise<number> {
  const { count, error } = await createServiceClient()
    .from("workspace_members")
    .select("user_id", { count: "exact", head: true })
    .eq("workspace_id", workspaceId)
    .abortSignal(AbortSignal.timeout(MEMBER_COUNT_MS));
  if (error || typeof count !== "number") throw new Error("the members of the workspace could not be counted");
  return count;
}

/** The slice of a tenant client the gate reads through (owner-scoped by RLS / the RPC's own check). */
interface TenantLike {
  rpc(fn: string, args?: Record<string, unknown>): PromiseLike<{ data: unknown; error: unknown }>;
  from(table: string): {
    select(cols: string): {
      eq(col: string, val: string): { maybeSingle(): PromiseLike<{ data: unknown; error: unknown }> };
    };
  };
}

export interface CreateApprovalGateDepsArgs {
  userId: string;
  /** Active workspace id of the session (the hash and the row are bound to it). */
  workspaceId: string;
  /** `owner/name` of the connected repository, or "" when none is connected. */
  repoSlug: string;
  workspacePath: string;
  /** The connected GitHub installation, for the commit behind a workflow's branch or tag; null = none, which denies that tool. */
  installationId: number | null;
  /** The execution grants: one per user message in agent-runner, one per Query in the cc dispatcher; shared with the tool builders. */
  grants: ExecutionGrants;
  /**
   * Web runner only (#14893): the one base a pull request may have, null when the session has no pull request tool. Absent (the
   * legacy runner): any base, as before.
   */
  pullRequestBase?: string | null;
  /** Web runner only (#14893): the one branch a merge may go into. Absent: the session has no merge tool, and a merge is denied. */
  mergeBase?: string | null;
  /** Test seams. */
  isEnabled?: () => Promise<boolean>;
  serviceClient?: () => ApprovalRpcClient;
  tenantClient?: () => Promise<TenantLike | null>;
  headSha?: (workspacePath: string, branch: string) => Promise<string>;
  workflowRefSha?: typeof resolveWorkflowRefCommit;
  mergeFacts?: typeof readMergeFacts;
  countMembers?: (workspaceId: string) => Promise<number>;
  /** Push/email dispatch for a newly created request; false = nothing reached the Owner. */
  notifyRequested?: (approvalId: string, workspaceId: string, expiresAt: string | null) => Promise<boolean>;
}

export function createApprovalGateDeps(args: CreateApprovalGateDepsArgs): ApprovalGateDeps {
  let service: ApprovalRpcClient | null = null;
  const svc = (): ApprovalRpcClient => (service ??= (args.serviceClient ?? (() => toApprovalRpcClient(createServiceClient())))());
  const tenant = (): Promise<TenantLike | null> =>
    args.tenantClient ? args.tenantClient() : (getFreshTenantClient(args.userId) as unknown as Promise<TenantLike | null>);
  const headSha = args.headSha ?? localBranchSha;
  // Imported on use: a gate that binds no workflow does not load the resolver.
  const workflowRefSha: typeof resolveWorkflowRefCommit =
    args.workflowRefSha ?? (async (a) => (await import("../workflow-ref")).resolveWorkflowRefCommit(a));
  const mergeFacts: typeof readMergeFacts = args.mergeFacts ?? (async (a) => (await import("../github-merge-state")).readMergeFacts(a));
  const requireRepo = (): string => {
    if (!args.repoSlug) throw new Error("no connected repository to bind");
    return args.repoSlug;
  };

  return {
    isEnabled: args.isEnabled ?? (() => isApprovalQueueEnabled({ userId: args.userId, workspaceId: args.workspaceId })),
    workspaceId: args.workspaceId,
    grants: args.grants,

    async resolveServerDerived(toolName, snapshot, signal): Promise<ServerDerived | undefined> {
      switch (toolName) {
        case "mcp__soleur_platform__email_reply": {
          // The recipient is the stored sender of the inbound item, owner-scoped, exactly as the handler derives it.
          // #11534 (R7): an id the model got wrong is `invalid_input` (warn, its own text); a read that failed is a server
          // fault (`approval-bind-failed`). A malformed id and one that matches nothing the user can use are the SAME
          // outcome, so the refusal never says whether an id exists.
          const messageId = snapshot.messageId;
          if (!isUuid(messageId)) throw new ApprovalCanonicalError("invalid_input");
          const t = await tenant();
          if (!t) throw readFailed("reply target", "no_tenant");
          const { data, error } = await t.from("email_triage_items").select("id, sender").eq("id", messageId).maybeSingle();
          const sender = (data as { sender?: string | null } | null)?.sender;
          if (error) throw readFailed("reply target", (error as { code?: unknown }).code);
          if (typeof sender !== "string" || sender.length === 0) throw new ApprovalCanonicalError("invalid_input");
          return { recipient: sender };
        }
        case "mcp__soleur_platform__github_push_branch":
          return { repo: requireRepo(), headSha: await headSha(args.workspacePath, pushableBranch(snapshot.branch)) };
        case "mcp__soleur_platform__create_pull_request":
          if (args.pullRequestBase !== undefined) checkPullRequestBranches(snapshot, args.pullRequestBase);
          return { repo: requireRepo() };
        case "mcp__soleur_platform__github_merge_pull_request": {
          if (!args.mergeBase) throw Object.assign(new Error("this session has no merge tool"), { code: "no_merge_tool" });
          const { pull_number: number, method } = snapshot;
          // Anything else that is wrong with the arguments is the canonical step's to refuse, with its own text.
          if (typeof number !== "number" || !Number.isSafeInteger(number) || number < 1) return undefined;
          const slug = requireRepo();
          if (method === "rebase") throw new MergeStateError([{ code: "method_rebase" }], { repo: slug, number, main: args.mergeBase });
          if (!(MERGE_METHODS as readonly unknown[]).includes(method)) return undefined;
          const [owner = "", repo = ""] = slug.split("/");
          const facts = await mergeFacts({
            installationId: args.installationId,
            owner,
            repo,
            defaultBranch: args.mergeBase,
            number,
            method: method as MergeMethod,
            countMembers: () => (args.countMembers ?? countWorkspaceMembers)(args.workspaceId),
            signal,
          });
          // Copies: the facts are read-only, and the canonical object is built from plain values.
          const { checks, files, areas, notices, ...rest } = facts;
          return { ...rest, textVersion: MERGE_CARD_TEXT_VERSION, checks: { ...checks }, files: { ...files }, areas: { ...areas }, notices: [...notices] };
        }
        case "mcp__soleur_platform__github_trigger_workflow": {
          const slug = requireRepo();
          const [owner = "", repo = ""] = slug.split("/");
          const refCommit = await workflowRefSha({ installationId: args.installationId, owner, repo, ref: snapshot.ref, signal });
          return { repo: slug, headSha: refCommit };
        }
        default:
          return undefined;
      }
    },

    submit: (p) => submitApprovalRequest(svc(), p),

    async readStatus(approvalId): Promise<WaitStatus | null> {
      const row = await getApprovalStatus(svc(), approvalId);
      return row ? row.status : null;
    },

    consume: (p) => consumeApproval(svc(), p),

    async onRequested({ approvalId, created, notify, expiresAt }) {
      // A re-ask finds the existing request, whose row was already pushed when it was created: no second nudge. A new
      // request inside the workspace's coalescing window keeps its card and inbox row but does not push again.
      if (!created || !notify) return;
      const delivered = await (args.notifyRequested ?? notifyApprovalRequested)(approvalId, args.workspaceId, expiresAt);
      // The gate reports this as its own approval-notify-failed op; the inbox row remains the fallback surface.
      if (!delivered) throw new Error("approval notification not delivered");
    },

    async viewerRole() {
      const t = await tenant();
      // A null tenant (a denied principal) is a failed role read, exactly as in the reattach closure.
      if (!t) throw readFailed("viewer role", "no_tenant");
      const { data, error } = await t.rpc("is_workspace_owner", { p_workspace_id: args.workspaceId, p_user_id: args.userId });
      // A read error is thrown (the gate reports it and shows the read-only card); only a boolean answer is a role: a null /
      // undefined / garbage payload is a failed read, never a silent "member".
      if (error) throw readFailed("viewer role", (error as { code?: unknown }).code);
      if (typeof data !== "boolean") throw readFailed("viewer role", "not_boolean");
      return data === true ? "owner" : "member";
    },
  };
}
