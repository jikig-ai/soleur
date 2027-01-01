/**
 * Per-session execution grants (#4672, ADR-309): the narrow side channel that carries what the Owner approved from
 * the gate to the tool handler that executes it.
 *
 * Why: the approval binds identifiers (and, for a push or a workflow start, the commit), but four handlers re-resolve something
 * at execution (`github_push_branch` and `github_trigger_workflow` name a branch or tag that can move,
 * `workspace_set_autonomous` and `kb_share_create` resolve the active workspace). The tool zod strips extra keys and an SDK tool handler gets no reliable `tool_use_id`, so a pinned value
 * cannot ride in the tool input without letting the model supply it. This object is created once per `startAgentSession` call in
 * `agent-runner.ts` (per leader, per user message), and once per Query (`realSdkQueryFactory`) in `cc-dispatcher.ts` (ADR-309
 * Addendum), and shared BY CLOSURE between `createApprovalGateDeps` (writer) and the tool builders (readers). No
 * MCP tool exposes it and the Bash sandbox holds no handle to it, so the model cannot write a grant.
 *
 * Contract:
 *  - The gate `put`s a grant immediately before `allow()` on BOTH allow paths (live consume and re-proposal release).
 *  - A handler `take`s it once (one-shot), keyed by `handlerArgsKey(tool, zodParsedArgs)`.
 *  - `enforcing` goes true the first time the flag evaluates true in the session and never goes back (sticky): from then
 *    on a handler that finds no grant REFUSES instead of falling back to the legacy path, so a flag turned off
 *    mid-session cannot reopen the drift. While it is false (flag never on) handlers run without a grant check.
 *  - Grants expire after 120 s and the map holds at most 64 entries (oldest dropped), so a grant for a call the SDK never
 *    executed cannot linger or grow without bound.
 *
 * Gate side only. Never imports the decide path.
 */

import { handlerArgsKey, type WorkflowRefCode, type WorkflowRefStage } from "./canonical";
import { reportApprovalOp, type GrantRefusedReason } from "./ops";
import type { ApprovalToolName } from "./tools";

export interface ExecutionBinding {
  /** The workspace the approval was granted in (the hash binds it). */
  workspaceId: string;
  /** For `github_push_branch` and `github_trigger_workflow`: the exact commit the Owner approved. */
  headSha?: string;
  /** For `github_merge_pull_request` (#14893): the approval's id, which the merge commit names, and what the merge must still match. */
  merge?: {
    readonly approvalId: string;
    readonly repoId: number;
    readonly headSha: string;
    readonly baseSha: string;
    readonly checks: "passed" | "none";
  };
}

export const GRANT_TTL_MS = 120_000;
export const GRANT_MAX_ENTRIES = 64;

interface Entry {
  binding: ExecutionBinding;
  expiresAt: number;
}

export class ExecutionGrants {
  /** Sticky: true once the approval flow ran in this session. A missing grant then means refuse. */
  enforcing = false;

  private readonly entries = new Map<string, Entry>();

  constructor(private readonly now: () => number = Date.now) {}

  private static id(tool: string, argsKey: string): string {
    return `${tool}\u0000${argsKey}`;
  }

  put(tool: string, argsKey: string, binding: ExecutionBinding): void {
    const id = ExecutionGrants.id(tool, argsKey);
    // Re-insert so the entry is the newest (Map keeps insertion order; oldest = first key).
    this.entries.delete(id);
    this.entries.set(id, { binding: { ...binding }, expiresAt: this.now() + GRANT_TTL_MS });
    while (this.entries.size > GRANT_MAX_ENTRIES) {
      const oldest = this.entries.keys().next();
      if (oldest.done) break;
      this.entries.delete(oldest.value);
    }
  }

  /** Read once: the grant is deleted whether or not it was still valid. */
  take(tool: string, argsKey: string): ExecutionBinding | null {
    const id = ExecutionGrants.id(tool, argsKey);
    const e = this.entries.get(id);
    if (!e) return null;
    this.entries.delete(id);
    return e.expiresAt > this.now() ? e.binding : null;
  }

  size(): number {
    return this.entries.size;
  }
}

/** Convenience for the gate: key the grant by the model-supplied snapshot, exactly as a handler keys its zod args. */
export function putGrant(grants: ExecutionGrants, tool: string, snapshot: unknown, binding: ExecutionBinding): void {
  grants.put(tool, handlerArgsKey(tool, snapshot), binding);
}

/**
 * Outcome of a handler's grant check. `refuse` = the flow ran in this session but no grant matched (never run the
 * action; the refusal is already reported). `legacy` = the approval flow never ran in this session, behave as before.
 * `granted` = proceed with the binding.
 */
export type GrantCheck =
  | { kind: "legacy" }
  | { kind: "refuse" }
  | { kind: "granted"; binding: ExecutionBinding };

export function checkGrant(grants: ExecutionGrants, tool: ApprovalToolName, args: unknown): GrantCheck {
  let binding: ExecutionBinding | null = null;
  let cause: unknown;
  let threw = false;
  try {
    binding = grants.take(tool, handlerArgsKey(tool, args));
  } catch (err) {
    binding = null;
    threw = true;
    cause = err;
  }
  if (binding) return { kind: "granted", binding };
  if (!grants.enforcing) return { kind: "legacy" };
  // A refusal is the abnormal path (the gate writes a grant before every allow): always visible, never silent.
  reportGrantRefused(tool, threw ? "grant_error" : "grant_missing", threw ? cause : null);
  return { kind: "refuse" };
}

/** Closed facts of a `ref_moved` / `ref_unverified` refusal: never a ref, a commit or GitHub's text. */
export interface GrantRefusedDetail {
  /** Absent for `stage: "unexpected"`: the report then carries the code and class name of the fault itself. */
  code?: WorkflowRefCode | "moved" | "no_commit";
  /** `flow_not_run`: the gate never ran in this session, so nobody was asked (a web pull request, #14893). */
  stage?: WorkflowRefStage | "unexpected" | "flow_not_run";
  status?: number;
}

/** Report one refused execution (op `approval-grant-refused`). Never throws. */
export function reportGrantRefused(tool: string, reason: GrantRefusedReason, cause: unknown = null, detail?: GrantRefusedDetail, workspaceId?: string): void {
  reportApprovalOp("grantRefused", cause, { toolName: tool, workspaceId, extra: { reason, ...detail } });
}

// The refusal texts are TERMINAL: the action was NOT performed and a retry in this conversation cannot succeed (the
// grant is one-shot and the gate has already consumed the approval), so the agent must not loop on it.
export const GRANT_MISSING_MESSAGE =
  "The approval for this action could not be applied to this call, so the action was NOT performed. Do not retry in this conversation. Tell the user, and ask them to start a new conversation if they still want it done.";
export const WORKSPACE_CHANGED_MESSAGE =
  "The active workspace changed after the approval was granted, so the action was NOT performed. Do not retry in this conversation. Tell the user, and ask them to start a new conversation in the intended workspace if they still want it done.";
export const APPROVED_COMMIT_UNAVAILABLE_MESSAGE =
  "The commit the Owner approved is not available in the workspace, so the push was NOT performed, and the Owner's approval is spent. Do not retry in this conversation. Tell the user, and ask them to start a new conversation if they still want it pushed.";
/** A conversation stays with the repository it started with, so another approval in it would be spent for nothing. */
export const REPO_CHANGED_NEXT_STEP =
  "Do not ask for another approval in this conversation. Ask the user to check the repository connection in Settings and to start a new conversation.";
/** The abort landed AFTER the approval was consumed: the request is no longer saved, it is spent. The gate and the workflow handler use it; a push that was ended has its own text. */
export const APPROVAL_ABORTED_SPENT_DENY =
  "The session ended after the approval was used but before the action ran, so the action was not performed and that approval is spent. Do not retry unless the user asks; the action needs a new approval.";
/** What to do when a run may exist. The list the agent can read has no start time and no trigger. */
export const WORKFLOW_CHECK_RUNS =
  "Read the recent runs with github_read_ci_status and tell the user what you find. A run you find can be an older one or one started another way: the list does not show when or how a run started, so give the user its link to check. Not finding a run does not prove that nothing started. Do not start the workflow again until the user decides.";
/** Workflow starts only: a new conversation does not have this tool, and of two identical calls the other one can have run. */
export const WORKFLOW_GRANT_MISSING_MESSAGE = `The approval could not be applied to this call, so this call started nothing. An identical call may have started a run. ${WORKFLOW_CHECK_RUNS}`;
/** The ending of a text that says an approved start did not happen, when the same call can work later (also after a 401, 403 or 429). Never used where a start may have happened. */
export const WORKFLOW_APPROVAL_SPENT =
  "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. Do not call again unless the user asks. If they do, call with the same arguments: this asks for a new approval for the commit the name points to then.";
/** The ending after GitHub refused the workflow, the name or the inputs: the same call would be refused again. */
export const WORKFLOW_APPROVAL_SPENT_CORRECT_FIRST =
  "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. The same call would probably be refused again. Ask the user what to correct (the workflow, the branch or tag, or the inputs), and do not call again until they answer. A corrected call needs a new approval.";
/** The ending after GitHub refused the request itself, as for a renamed repository: other arguments would not help. */
export const WORKFLOW_APPROVAL_SPENT_CHECK_CONNECTION =
  "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. The same call would probably be refused again. Ask the user to have the repository checked on GitHub first, and do not call again until they answer. Another start needs a new approval.";
const REF_MOVED_MESSAGE = `The name no longer points to the approved commit, or it is now missing or shared by a branch and a tag, so nothing was started. ${WORKFLOW_APPROVAL_SPENT}`;
const REF_UNVERIFIED_MESSAGE = `Which commit the branch or tag points to could not be confirmed, so nothing was started. ${WORKFLOW_APPROVAL_SPENT}`;

const REFUSAL_BY_REASON: Record<GrantRefusedReason, { error: string; code: string; status: number }> = {
  grant_missing: { error: GRANT_MISSING_MESSAGE, code: "approval_grant_missing", status: 403 },
  grant_error: { error: GRANT_MISSING_MESSAGE, code: "approval_grant_missing", status: 403 },
  workspace_changed: { error: WORKSPACE_CHANGED_MESSAGE, code: "workspace_changed", status: 409 },
  commit_mismatch: { error: APPROVED_COMMIT_UNAVAILABLE_MESSAGE, code: "approved_commit_unavailable", status: 409 },
  commit_unavailable: { error: APPROVED_COMMIT_UNAVAILABLE_MESSAGE, code: "approved_commit_unavailable", status: 409 },
  ref_moved: { error: REF_MOVED_MESSAGE, code: "workflow_ref_moved", status: 409 },
  ref_unverified: { error: REF_UNVERIFIED_MESSAGE, code: "workflow_ref_unverified", status: 409 },
};

/**
 * The ONE refusal shape of the four grant-checked tools: an error result whose JSON text is `{error, code, status}`,
 * `error` being the terminal agent-facing text. The caller reports the refusal (`reportGrantRefused`) before returning it.
 * `error` replaces the text for a tool whose user has something else to do (a workflow start without a grant).
 */
export function grantRefusalResponse(reason: GrantRefusedReason, error: string = REFUSAL_BY_REASON[reason].error): {
  content: Array<{ type: "text"; text: string }>;
  isError: true;
} {
  return { content: [{ type: "text", text: JSON.stringify({ ...REFUSAL_BY_REASON[reason], error }) }], isError: true };
}
