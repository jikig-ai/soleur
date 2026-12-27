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
import { isUuid } from "@/lib/is-uuid";
import { ApprovalCanonicalError, COMMIT_SHA_RE, type ServerDerived } from "./canonical";
import { isApprovalQueueEnabled } from "./flag";
import { notifyApprovalRequested } from "./notify";
import { reportApprovalOp } from "./ops";
import type { ApprovalGateDeps } from "./gate-types";
import type { ExecutionGrants } from "./grants";
import { consumeApproval, getApprovalStatus, submitApprovalRequest, type ApprovalRpcClient } from "./service";
import { toApprovalRpcClient } from "./rpc-client";
import type { WaitStatus } from "./waiters";
import type { resolveWorkflowRefCommit } from "../workflow-ref";
import { readWorkspaceHeadSha, WorkspaceHeadUnreadable } from "./workspace-head";

/**
 * The workspace HEAD that `pushBranch` pushes (the pinned approved sha): binding it content-addresses the pushed commits.
 * ADR-309 flip item 9b: read as data by `readWorkspaceHeadSha` (no git child, no environment, no repo config), not with
 * `git rev-parse HEAD` run in the server process under agent-controlled configuration. A refusal is reported with its closed
 * reason (the registered `approval-head-read-failed` op; never the Error, never a path) and rethrown, so the existing `approval-bind-failed` report from the gate flow
 * still fires and the gate still denies; no card is created.
 */
async function gitHeadSha(workspacePath: string): Promise<string> {
  let sha: string;
  try {
    sha = readWorkspaceHeadSha(workspacePath);
  } catch (err) {
    const reason = err instanceof WorkspaceHeadUnreadable ? err.reason : "head_unreadable";
    reportApprovalOp("headReadFailed", null, { tags: { reason }, extra: { reason } });
    throw err;
  }
  if (!COMMIT_SHA_RE.test(sha)) throw new Error("workspace HEAD is not a commit sha");
  return sha;
}

/** A failed read of the gate. It carries the database's error code (or a static one) for the report, never its message. */
const readFailed = (what: "reply target" | "viewer role", code: unknown): Error => Object.assign(new Error(`${what} read failed`), { code });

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
  /** Test seams. */
  isEnabled?: () => Promise<boolean>;
  serviceClient?: () => ApprovalRpcClient;
  tenantClient?: () => Promise<TenantLike | null>;
  headSha?: (workspacePath: string) => Promise<string>;
  workflowRefSha?: typeof resolveWorkflowRefCommit;
  /** Push/email dispatch for a newly created request; false = nothing reached the Owner. */
  notifyRequested?: (approvalId: string, workspaceId: string, expiresAt: string | null) => Promise<boolean>;
}

export function createApprovalGateDeps(args: CreateApprovalGateDepsArgs): ApprovalGateDeps {
  let service: ApprovalRpcClient | null = null;
  const svc = (): ApprovalRpcClient => (service ??= (args.serviceClient ?? (() => toApprovalRpcClient(createServiceClient())))());
  const tenant = (): Promise<TenantLike | null> =>
    args.tenantClient ? args.tenantClient() : (getFreshTenantClient(args.userId) as unknown as Promise<TenantLike | null>);
  const headSha = args.headSha ?? gitHeadSha;
  // Imported on use: the GitHub App client stays out of the module graph of everything that only builds a gate.
  const workflowRefSha: typeof resolveWorkflowRefCommit =
    args.workflowRefSha ?? (async (a) => (await import("../workflow-ref")).resolveWorkflowRefCommit(a));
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
          return { repo: requireRepo(), headSha: await headSha(args.workspacePath) };
        case "mcp__soleur_platform__create_pull_request":
          return { repo: requireRepo() };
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
