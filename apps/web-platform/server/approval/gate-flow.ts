/**
 * The approval flow of the gated branch (#4672), called from `createCanUseTool` for a slice-1 tool when
 * `deps.approval` is present. Everything here is fail-closed: every error, timeout, abort and unknown outcome is a
 * deny with a STATIC message (never tool input or database text), and the only way out with an allow is a database
 * `consumed: true` for the hash of the exact snapshot that is handed to `allow()`.
 *
 * Built ON the shared `holdForUser` lifecycle (ADR-305), not beside it: the caller passes `hold`, which is that
 * helper with the approval wait as the verdict source, so the pending-gate counter, the compare-and-set status hold
 * and restore, and the "an answer that lands after an abort is not honoured" rule are the same code as the Bash and
 * review-card lanes.
 *
 * Sequence (plan "Gated branch"):
 *   snapshot (deep clone, before the first await) -> flag (once) -> server-derived fields -> canonical + hash ->
 *   submit (create-or-find; an already-approved live row is consumed there, no card, no wait) -> card -> wait ->
 *   approved: consume(id, hash, conversation) -> execution grant -> allow(snapshot).
 *
 * Returns `null` ONLY when the flag is off (or unreadable): the caller then runs the in-memory review gate exactly as
 * it did before this module existed, except that for every approval-required tool only the workspace Owner may answer that
 * card (#12597, extends #12197 D1).
 */

import type { PermissionResult } from "@anthropic-ai/claude-agent-sdk";
import type { WSMessage } from "@/lib/types";
import type { ApprovalWireStatus } from "@/lib/approval-wire";
import { REQUESTER_SELF } from "@/lib/approval-copy";
import {
  ApprovalCanonicalError,
  canonicalizeAction,
  mergeFieldsOf,
  type CanonicalAction,
  type CanonicalValue,
  PullRequestRefError,
  type PullRequestRefCode,
  PushBranchRefError,
  type PushBranchRefCode,
  WorkflowRefError,
  type WorkflowRefCode,
} from "./canonical";
import { computeActionHash } from "./hash-key";
import { mergeRefusalText, MergeReadAborted, MergeStateError } from "./merge-refusal";
import { MERGE_PULL_REQUEST_TOOL, type ApprovalToolName } from "./tools";
import { isVerifiedRequester } from "./card-visibility";
import type { ApprovalGateDeps } from "./gate-types";
import { APPROVAL_ABORTED_SPENT_DENY, putGrant, type ExecutionBinding } from "./grants";
import { logApprovalMarker, logNotOffered, reportApprovalOp, type ApprovalOpContext } from "./ops";
import { renderApprovalView } from "./render";
import { approvalRequestFrame } from "./card-frame";
import { registerWaiter, unregisterWaiter, waitForDecision, type WaitStatus } from "./waiters";
import { isObj } from "./is-obj";

// Static deny texts: no tool input, no database text. The agent reads these.
export const APPROVAL_PENDING_DENY =
  "This action needs the workspace Owner's approval. The request is saved for the Owner. Do not retry now. Once the user says it is approved, call this tool again with byte-identical arguments (a regenerated or reworded body is a different action and needs a new approval). For a workflow start, the approval also covers the commit the branch or tag points to. If that changes, a new request is needed. Tell the user the action was not performed yet.";
export const APPROVAL_REJECTED_DENY =
  "The workspace Owner denied this action, so it was not performed. Do not retry or rephrase it. Tell the user and ask how they want to proceed.";
export const APPROVAL_EXPIRED_DENY =
  "The approval request expired before it was used, so the action was not performed. Do not retry unless the user asks. Tell the user the action was not performed and ask how they want to proceed.";
export const APPROVAL_CONSUME_REJECTED_DENY =
  "The approval could not be applied to this call (the arguments changed, or it was already used), so the action was not performed. An approval covers byte-identical arguments, and for a push also the commit of the local branch it names, and for a workflow start the commit the branch or tag points to. Do not retry with different arguments. Tell the user the exact action needs a new approval.";
export const APPROVAL_PRINCIPAL_CHANGED_DENY =
  "The approval can no longer be applied because workspace membership or roles changed after it was granted, so the action was not performed. Do not retry. Tell the user the action needs a new approval from a current workspace Owner.";
/** A database cap refused the request (per conversation, per workspace or per requester): nothing was saved. */
export const APPROVAL_TOO_MANY_PENDING_DENY =
  "Too many approval requests are already waiting for a workspace Owner, so this one was not saved and the action was not performed. Do not retry on your own. Tell the user that a workspace Owner must approve or decline waiting requests in the inbox, or wait for them to expire (within 24 hours), then ask how they want to proceed.";
/** The session's own cap (`MAX_PENDING_GATES` in permission-callback.ts): cards held plus slots reserved. */
export const APPROVAL_SESSION_FULL_DENY =
  "Too many approvals are already waiting or being prepared in this session, so this action was not performed. Do not retry on your own. Tell the user that a place opens when one of them is answered, declined, times out or ends without a card (some can only be decided by a workspace Owner), then ask whether to retry. If a workspace Owner already approved this exact action, this refusal did not use that approval: until it expires or is withdrawn, it applies when the action is repeated with identical arguments (for a push or a workflow start, also the same commit).";
export const APPROVAL_ABORTED_DENY =
  "The session ended before the approval was applied, so the action was not performed. The request stays saved for the workspace Owner. Do not retry unless the user asks.";
/** The session ended before this call reached the store: unlike `APPROVAL_ABORTED_DENY`, it saved nothing. */
export const APPROVAL_ABORTED_UNSAVED_DENY =
  "The session ended before the approval step was finished, so the action was not performed and no new request was saved. Do not retry unless the user asks.";
export const APPROVAL_UNAVAILABLE_DENY =
  "Approval is unavailable right now, so the action was not performed. Do not retry in this conversation. Tell the user the action was not performed.";
export const APPROVAL_INVALID_INPUT_DENY =
  "The arguments for this action cannot be approved as given (a field is missing, invalid or not part of the action, or a text holds a character that cannot be saved: a null character or half of an emoji), so it was not performed. Correct only that and call this tool once more; never remove, shorten or invent a required disclosure. If it is refused again, stop and tell the user.";

const GITHUB_UNUSABLE = {
  message:
    "GitHub could not be reached or did not give a usable answer. Nothing was started. Tell the user they can ask again in a few minutes. If it keeps failing, they should check the GitHub connection in Settings.",
  op: "bindFailed",
  decision: "approval bind failed",
} as const;
/**
 * What the agent reads and what is reported when a workflow's branch or tag gives no commit (#14595). A name is the user's to
 * correct (warn); a failed read is a server fault. `aborted` has no row: it is the ended session's own text.
 */
const WORKFLOW_REF_DENY: Record<
  Exclude<WorkflowRefCode, "aborted">,
  { message: string; op: "invalidInput" | "bindFailed"; decision: string }
> = {
  ref_not_found: {
    message:
      "That is not a branch or tag name that can be used here. Nothing was started. If you passed a path that starts with refs/, heads/ or tags/, call once more with only the short name. Otherwise, ask the user for another branch or tag. A commit, or a tag that does not lead directly to a commit, does not work.",
    op: "invalidInput",
    decision: "workflow ref not usable",
  },
  ref_ambiguous: {
    message: "A branch and a tag share this name. Nothing was started. Ask the user to rename one or choose another.",
    op: "invalidInput",
    decision: "workflow ref not usable",
  },
  no_installation: GITHUB_UNUSABLE,
  github_timeout: GITHUB_UNUSABLE,
  github_failed: GITHUB_UNUSABLE,
};

/**
 * What the agent reads when the branch a push names is its own to correct (#12668). Any other `PushBranchRefError` is a failed
 * read: the agent cannot fix it, so it gets the unavailable text.
 */
const PUSH_BRANCH_DENY: Partial<Record<PushBranchRefCode, string>> = {
  branch_not_found:
    "There is no local branch with that name, so nothing was pushed and no approval was requested. Create it at the commit you want with `git branch <name> <commit>`, then call this tool once more.",
  branch_name_invalid:
    "That branch name cannot be pushed to, so nothing was pushed and no approval was requested. It must be a valid git branch name and not main or master. Create a feature branch at the commit you want with `git branch <name> <commit>`, then call this tool once more with that name.",
};

/** What the agent reads when a pull request names a base or head it cannot have (#14893). */
const PULL_REQUEST_DENY: Readonly<Record<PullRequestRefCode, string>> = {
  base_not_default:
    "The `base` must be the repository's default branch, which the section \"Pushing a branch\" of your instructions names. No approval was requested and nothing was opened. Correct it and call this tool once more. If the default branch was renamed on GitHub since this conversation started, the user has to start a new conversation. If the user wants another base, tell them to open the pull request on GitHub.",
  head_invalid:
    "The `head` must be the name of a branch you pushed to the connected repository: a valid branch name, not the base, and without an owner in front. No approval was requested and nothing was opened. Correct it and call this tool once more.",
  title_blank: "The `title` is empty. No approval was requested and nothing was opened. Write a title and call this tool once more.",
};

/**
 * Tools with no named compliance field among their inputs: the agent may correct text it wrote itself. Free text can still
 * hold a disclosure, so the text protects it. A closed list; any other tool gets the strict text.
 */
const SELF_CORRECTABLE_TOOLS: ReadonlySet<string> = new Set<ApprovalToolName>([
  "mcp__soleur_platform__github_push_branch",
  "mcp__soleur_platform__create_pull_request",
  "mcp__soleur_platform__github_merge_pull_request",
  "mcp__soleur_platform__github_trigger_workflow",
  "mcp__soleur_platform__kb_share_create",
]);

/** A field over its cap (`overCapField`). The default never says "shorten it": some fields are legal disclosures (#11534, CLO L8). */
export const approvalOverCapDeny = (tool: string, over: { field: string; limit: string }): string =>
  `The ${over.field} is over its limit of ${over.limit}, so the action was not performed. ` +
  (SELF_CORRECTABLE_TOOLS.has(tool)
    ? "Tell the user the limit was hit. If you wrote this text yourself, correct it and call this tool once more. If it came from the user or names something that already exists, do not cut it: ask the user how to proceed. Never remove or shorten a required disclosure to make it fit."
    : "Tell the user the limit was hit and ask how to proceed. Do not cut the text on your own.");

/** The model named an inbound email that cannot be replied to. One text for every cause: it never says which. */
export const APPROVAL_REPLY_TARGET_DENY =
  "The inbound email to reply to could not be used (the id is not valid, the item is not available to this user, or it has no sender address), so nothing was sent. Check the id once with email_triage_get. If it is not found, or the reply is refused again, stop and tell the user.";

/** What the wait resolves to: a decided status (never `pending`), or the wait's own end. */
type WaitSelection = Exclude<WaitStatus, "pending"> | "timeout" | "aborted";

export interface RunApprovalGateArgs {
  toolName: string;
  toolInput: Record<string, unknown>;
  /** The per-call signal from the SDK (may be undefined in a degenerate caller; treated as never aborted). */
  callSignal: AbortSignal | undefined;
  controllerSignal: AbortSignal;
  userId: string;
  conversationId: string;
  approval: ApprovalGateDeps;
  sendToClient: (userId: string, payload: WSMessage) => boolean;
  /**
   * Take one of the session's card slots before the request is created (#12657): the calls above it are awaited, so
   * without a reservation two calls could both pass the caller's cap check. False = the session is full; nothing was
   * taken. The caller gives the slot back: when `hold` starts (the held card then counts) or when this function returns.
   */
  reserveSlot: () => boolean;
  /** `holdForUser` with the approval wait as the verdict source: null = aborted or failed. */
  hold: (approvalId: string, signal: AbortSignal, wait: () => Promise<string>) => Promise<string | null>;
  allow: (input: Record<string, unknown>) => PermissionResult;
  logDecision: (toolName: string, decision: "allow" | "deny", reason: string) => void;
}

const deny = (message: string): PermissionResult => ({ behavior: "deny" as const, message });

/** Texts that read otherwise for a merge (#14893), where the agent sends only the number and the method. The other tools keep theirs. */
const MERGE_DENY: Readonly<Record<string, string>> = {
  [APPROVAL_PENDING_DENY]:
    "This merge needs the workspace Owner's approval. The request is saved for the Owner, and nothing was merged by it yet. Do not retry now. Once the user says it is approved, call this tool again with the same number and method. The approval also covers the pull request's latest commit, the base branch with its commit, and what GitHub says about the checks. If one of them changes, a new request is needed. Tell the user that nothing was merged yet.",
  [APPROVAL_CONSUME_REJECTED_DENY]:
    "The approval could not be applied to this call (something changed, or it was already used), so this call merged nothing. An approval covers the same number and method, and the state of the pull request that the card showed. Do not retry with other arguments. Tell the user to look at the pull request on GitHub, and that a merge needs a new approval.",
};

/** The static agent text for a consume that did not release. Only the reasons that mean something else get their own text. */
export function consumeRejectedDeny(reason: string): string {
  switch (reason) {
    case "expired":
      return APPROVAL_EXPIRED_DENY;
    case "rpc_error":
      return APPROVAL_UNAVAILABLE_DENY;
    case "decider_not_owner":
    case "requester_not_member":
      return APPROVAL_PRINCIPAL_CHANGED_DENY;
    case "not_approved":
      // The consume lost to a revoke: the Owner denied it, so the honest text is the denial, not "arguments changed".
      return APPROVAL_REJECTED_DENY;
    default:
      return APPROVAL_CONSUME_REJECTED_DENY;
  }
}

/** What the card should show after a consume that did not release (the row's real state, so no "your agent is continuing"). */
function consumeRejectedCardStatus(reason: string): "approved" | "rejected" | "expired" | "consumed" {
  switch (reason) {
    case "expired":
      return "expired";
    case "not_approved":
      return "rejected";
    case "already_consumed":
      return "consumed";
    default:
      return "approved";
  }
}

/**
 * The row stays `approved` but can never be consumed (the decider is no longer an Owner, or the requester left the
 * workspace): the card must not tell the Owner that asking again is allowed.
 */
export function consumeRejectedIsUnusable(reason: string): boolean {
  return reason === "decider_not_owner" || reason === "requester_not_member";
}

/** The `onRequested` dispatch (a push/email) is best effort: the gate never waits on it longer than this. */
export const ON_REQUESTED_DEADLINE_MS = 10_000;

/**
 * Two of the reads the gate makes with a session slot held (the role read before the card, the status read after a refused
 * consume) wait at most this long and stop on an abort; the wait loop's reads have their own limit (waiters.ts). Two WRITES made with a slot held have no such bound and end
 * only with the network layer: `submit` (#12657), and the `waiting_for_user` write of `holdForUser` (#14602,
 * permission-callback.ts). A client deadline cannot cancel a write, and a late hold write could land after the restore.
 */
export const GATE_READ_DEADLINE_MS = 5_000;

type Bounded<T> = { kind: "ok"; value: T } | { kind: "aborted" } | { kind: "timeout" };

/** Run `fn`, but stop waiting for it when the signal aborts or the deadline passes. A late value is dropped; a throw of `fn` rejects. */
async function boundedByAbort<T>(fn: () => Promise<T>, signal: AbortSignal, deadlineMs: number): Promise<Bounded<T>> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let onAbort: (() => void) | undefined;
  const limit = new Promise<Bounded<T>>((resolve) => {
    timer = setTimeout(() => resolve({ kind: "timeout" }), deadlineMs);
    onAbort = () => resolve({ kind: "aborted" });
    if (signal.aborted) onAbort();
    else signal.addEventListener("abort", onAbort, { once: true });
  });
  try {
    return await Promise.race([fn().then((value): Bounded<T> => ({ kind: "ok", value })), limit]);
  } finally {
    if (timer) clearTimeout(timer);
    if (onAbort) signal.removeEventListener("abort", onAbort);
  }
}

/**
 * Every DEFINED value in the snapshot must appear, equal, in the canonical fields: an argument the canonical object
 * does not carry is an argument the Owner was never shown and the hash does not bind. (Zod strips unknown keys when
 * building the canonical action, so without this check an extra key would ride along on `allow(snapshot)`.)
 */
export function isCoveredByCanonical(snapshot: unknown, canonical: CanonicalValue | undefined): boolean {
  if (snapshot === undefined) return true;
  if (Array.isArray(snapshot)) {
    return (
      Array.isArray(canonical) &&
      canonical.length === snapshot.length &&
      snapshot.every((v, i) => isCoveredByCanonical(v, canonical[i]))
    );
  }
  if (isObj(snapshot)) {
    if (!isObj(canonical)) return false;
    return Object.entries(snapshot).every(([k, v]) => v === undefined || (k in canonical && isCoveredByCanonical(v, canonical[k] as CanonicalValue)));
  }
  return snapshot === canonical;
}

function combineSignals(a: AbortSignal | undefined, b: AbortSignal): AbortSignal {
  return a ? AbortSignal.any([a, b]) : b;
}

export async function runApprovalGate(a: RunApprovalGateArgs): Promise<PermissionResult | null> {
  // The snapshot is taken BEFORE the first await so nothing the agent does while the gate is waiting can reach the
  // object that is hashed and later handed to allow(). A value that cannot be cloned is not approvable (decided below,
  // after the flag, so a flag-off call is never affected).
  let snapshot: Record<string, unknown> | null;
  try {
    snapshot = structuredClone(a.toolInput);
  } catch {
    snapshot = null;
  }

  // Evaluated once per gate. An error is OFF: an unreadable flag can never turn the approval path on.
  let enabled = false;
  try {
    enabled = (await a.approval.isEnabled()) === true;
  } catch {
    enabled = false;
  }
  if (!enabled) {
    // A session that already ran the approval flow never falls back to the legacy (Owner-only, #12597) card for the other
    // tools after a mid-session flag-off or flag read error: only the grant-checked tools are protected by the sticky
    // `enforcing`, so every approval-required tool denies for the rest of the session (ADR-309 rollback).
    if (a.approval.grants.enforcing) {
      a.logDecision(a.toolName, "deny", "approval flow unavailable after it ran in this session");
      return deny(APPROVAL_UNAVAILABLE_DENY);
    }
    return null;
  }
  // From here the session is on the approval flow for good (sticky): a tool handler that finds no execution grant refuses
  // instead of falling back to the legacy path, even if the flag is turned off mid-session.
  a.approval.grants.enforcing = true;

  const op: ApprovalOpContext = {
    toolName: a.toolName,
    conversationId: a.conversationId,
    workspaceId: a.approval.workspaceId,
    userId: a.userId,
  };
  const isMerge = a.toolName === MERGE_PULL_REQUEST_TOOL;
  const forTool = (text: string): string => (isMerge && MERGE_DENY[text]) || text;
  const aborted = () => a.callSignal?.aborted === true || a.controllerSignal.aborted;
  const signal = combineSignals(a.callSignal, a.controllerSignal);
  let reachedStore = false;
  const denyAborted = (spent = false): PermissionResult => {
    a.logDecision(a.toolName, "deny", "approval wait aborted");
    if (spent) return deny(APPROVAL_ABORTED_SPENT_DENY);
    return deny(reachedStore ? APPROVAL_ABORTED_DENY : APPROVAL_ABORTED_UNSAVED_DENY);
  };

  // Tell the card what the agent is doing now, so it never claims "your agent is continuing" or "stopped waiting" from a
  // guess (wireframe 04C vs 04D). Best effort: a failed frame is one op and the card keeps its last state.
  // `stopped`: a merge that was approved and will not start, which its card must not wait for.
  const emitStatus = (approvalId: string, status: ApprovalWireStatus, agentWaiting: boolean, unusable = false, stopped = false): void => {
    try {
      a.sendToClient(a.userId, {
        type: "approval_status",
        approvalId,
        conversationId: a.conversationId,
        status,
        agentWaiting,
        ...(unusable ? { unusable: true } : {}),
        ...(stopped ? { mergeResult: { result: "stopped", at: new Date().toISOString() } } : {}),
      });
    } catch (err) {
      reportApprovalOp("notifyFailed", err, { ...op, approvalId, extra: { channel: "ws-status" } });
    }
  };

  // `not_approved` means the row is no longer approved: a revoke (rejected) or the sweep (expired). One best-effort read
  // tells them apart so an expired request is not reported to the agent and the card as "Owner denied". A failed, slow or
  // aborted read keeps the safe default (the denial text); a failed or slow one is reported, because that text may then be wrong.
  const refineConsumeReason = async (approvalId: string, reason: string): Promise<string> => {
    if (reason !== "not_approved") return reason;
    const failed = (err: unknown, extra?: Record<string, unknown>) =>
      reportApprovalOp("waitReadFailed", err, { ...op, approvalId, extra: { stage: "refine-consume", ...extra } });
    try {
      const read = await boundedByAbort(() => a.approval.readStatus(approvalId), signal, a.approval.readDeadlineMs ?? GATE_READ_DEADLINE_MS);
      if (read.kind === "timeout") failed(null, { cause: "timeout", code: "read_timeout" });
      return read.kind === "ok" && read.value === "expired" ? "expired" : reason;
    } catch (err) {
      failed(err);
      return reason;
    }
  };

  try {
    if (snapshot === null) {
      reportApprovalOp("gateFailed", null, { ...op, extra: { stage: "snapshot" } });
      return deny(APPROVAL_UNAVAILABLE_DENY);
    }
    if (aborted()) return denyAborted();

    // 1. The fields the model cannot supply but the executed action depends on.
    let derived: Awaited<ReturnType<ApprovalGateDeps["resolveServerDerived"]>>;
    try {
      derived = await a.approval.resolveServerDerived(a.toolName, snapshot, signal);
    } catch (err) {
      if (err instanceof WorkflowRefError) {
        if (err.code === "aborted" || aborted()) return denyAborted();
        const refused = WORKFLOW_REF_DENY[err.code];
        const { code, stage, status } = err;
        // `describeError` keeps the code only; where the read failed is a closed stage and a number, never GitHub's text.
        const extra = refused.op === "invalidInput" ? { stage: "bind", code } : { code, stage, status };
        reportApprovalOp(refused.op, refused.op === "invalidInput" ? null : err, { ...op, extra });
        a.logDecision(a.toolName, "deny", refused.decision);
        return deny(refused.message);
      }
      if (err instanceof PushBranchRefError) {
        // One event per refusal, without the branch name. null, not the error: the code is the whole finding.
        const reason = err.code;
        const correctable = PUSH_BRANCH_DENY[reason];
        if (correctable) reportApprovalOp("invalidInput", null, { ...op, tags: { reason }, extra: { stage: "bind", reason } });
        else reportApprovalOp("headReadFailed", null, { ...op, tags: { reason }, extra: { reason } });
        a.logDecision(a.toolName, "deny", correctable ? "push branch not usable" : "push branch not readable");
        return deny(correctable ?? APPROVAL_UNAVAILABLE_DENY);
      }
      if (err instanceof PullRequestRefError) {
        reportApprovalOp("invalidInput", null, { ...op, tags: { reason: err.code }, extra: { stage: "bind", reason: err.code } });
        a.logDecision(a.toolName, "deny", "pull request base, head or title not usable");
        return deny(PULL_REQUEST_DENY[err.code]);
      }
      if (err instanceof MergeReadAborted) return denyAborted();
      if (err instanceof MergeStateError) {
        // A pull request that is not ready is not a fault: one log line names the codes. A read that failed is reported, without a name or GitHub's text.
        const { fault, cause, codes } = err;
        logNotOffered(op, codes, cause);
        if (fault) reportApprovalOp("bindFailed", null, { ...op, tags: { reason: fault }, extra: { stage: "bind", reason: fault, cause } });
        a.logDecision(a.toolName, "deny", `merge not offered: ${codes.join(",")}`);
        return deny(mergeRefusalText(err));
      }
      // Only email_reply raises this (gate.ts): the reply target the model named is not usable. Not a server fault.
      if (err instanceof ApprovalCanonicalError && err.code === "invalid_input") {
        reportApprovalOp("invalidInput", null, { ...op, extra: { stage: "bind" } });
        a.logDecision(a.toolName, "deny", "reply target not usable");
        return deny(APPROVAL_REPLY_TARGET_DENY);
      }
      reportApprovalOp("bindFailed", err, op);
      a.logDecision(a.toolName, "deny", "approval bind failed");
      return deny(APPROVAL_UNAVAILABLE_DENY);
    }

    // 2. Canonical action + hash, from the snapshot only.
    let action: CanonicalAction;
    let hash: string;
    try {
      action = canonicalizeAction(a.toolName, snapshot, derived);
      if (!isCoveredByCanonical(snapshot, action.fields)) {
        reportApprovalOp("invalidInput", null, { ...op, extra: { stage: "not-covered" } });
        a.logDecision(a.toolName, "deny", "input not covered by the canonical action");
        return deny(APPROVAL_INVALID_INPUT_DENY);
      }
      hash = computeActionHash({
        toolName: a.toolName,
        workspaceId: a.approval.workspaceId,
        conversationId: a.conversationId,
        action,
      });
    } catch (err) {
      const code = err instanceof ApprovalCanonicalError ? err.code : "unknown";
      if (code === "invalid_input") {
        reportApprovalOp("invalidInput", null, { ...op, extra: { stage: "canonical" } });
        a.logDecision(a.toolName, "deny", "invalid input");
        return deny(APPROVAL_INVALID_INPUT_DENY);
      }
      if (code === "key_unavailable") {
        // The hash key (SENTRY_USERID_PEPPER) is unset: every gated call denies. Its own error-level op, so one alert
        // covers a mis-deployed container instead of sharing the generic gate-failure group.
        reportApprovalOp("keyUnavailable", null, { ...op, extra: { code } });
      } else {
        reportApprovalOp(code === "invalid_server_derived" ? "bindFailed" : "gateFailed", err, { ...op, extra: { code } });
      }
      a.logDecision(a.toolName, "deny", "approval bind failed");
      return deny(APPROVAL_UNAVAILABLE_DENY);
    }
    if (aborted()) return denyAborted();

    // 3. Create-or-find the live request. An already-approved live row is consumed inside submit (no card, no wait).
    //    The session slot is taken first, with nothing awaited between: a refused call has saved nothing and spent nothing.
    if (!a.reserveSlot()) {
      reportApprovalOp("capReached", null, { ...op, extra: { scope: "session" } });
      a.logDecision(a.toolName, "deny", "too many approvals waiting in this session");
      return deny(APPROVAL_SESSION_FULL_DENY);
    }
    let submitted: Awaited<ReturnType<ApprovalGateDeps["submit"]>>;
    reachedStore = true;
    try {
      submitted = await a.approval.submit({
        workspaceId: a.approval.workspaceId,
        conversationId: a.conversationId,
        requestedByUserId: a.userId,
        toolName: a.toolName,
        actionSha256: hash,
        canonicalAction: action,
      });
    } catch (err) {
      reportApprovalOp("createFailed", err, op);
      a.logDecision(a.toolName, "deny", "approval request not created");
      return deny(APPROVAL_UNAVAILABLE_DENY);
    }

    // The grant carries what was approved to the handler that executes it (ADR-309, execution grants). Written immediately before allow(), on
    // both allow paths, keyed by the zod-parsed handler args; a throw here is a deny (the outer catch).
    const allowWithGrant = (approvalId: string): PermissionResult => {
      const headSha = typeof derived?.headSha === "string" ? derived.headSha : undefined;
      const binding: ExecutionBinding = { workspaceId: a.approval.workspaceId, headSha };
      if (action.tool === MERGE_PULL_REQUEST_TOOL) {
        const f = mergeFieldsOf(action);
        binding.merge = { approvalId, repoId: f.repoId, headSha: f.headSha, baseSha: f.baseSha, checks: f.checks };
      }
      putGrant(a.approval.grants, a.toolName, snapshot, binding);
      return a.allow(snapshot);
    };

    switch (submitted.kind) {
      case "released": {
        const ctx = { ...op, approvalId: submitted.approvalId };
        // An approved live row that exists BEFORE this call means the agent is asking again after its wait ended.
        reportApprovalOp("reproposed", null, { ...ctx, extra: { requestCount: submitted.requestCount, released: true } });
        // The approval is spent (consumed inside submit). Log it whether or not the session is still alive, and tell the
        // open card, so it never stays "approved" for an action that already ran (duplicate-approval risk).
        const wasAborted = aborted();
        logApprovalMarker("SOLEUR_APPROVAL_CONSUMED", {
          approval_id: submitted.approvalId,
          tool: a.toolName,
          conversation_id: a.conversationId,
          path: "reproposal",
          aborted: wasAborted,
        });
        emitStatus(submitted.approvalId, "consumed", false, false, isMerge && wasAborted);
        if (wasAborted) {
          reportApprovalOp("consumedAborted", null, { ...ctx, extra: { path: "reproposal" } });
          return denyAborted(true);
        }
        a.logDecision(a.toolName, "allow", "approved request consumed on re-proposal");
        return allowWithGrant(submitted.approvalId);
      }
      case "consume_rejected": {
        reportApprovalOp("consumeRejected", null, {
          ...op,
          approvalId: submitted.approvalId,
          extra: { reason: submitted.reason, ...(submitted.code ? { code: submitted.code } : {}) },
        });
        const shown = await refineConsumeReason(submitted.approvalId, submitted.reason);
        emitStatus(submitted.approvalId, consumeRejectedCardStatus(shown), false, consumeRejectedIsUnusable(shown));
        a.logDecision(a.toolName, "deny", "approval consume rejected");
        return deny(forTool(consumeRejectedDeny(shown)));
      }
      case "cap_reached": {
        reportApprovalOp("capReached", null, { ...op, extra: { scope: submitted.scope } });
        a.logDecision(a.toolName, "deny", "too many pending approval requests");
        return deny(APPROVAL_TOO_MANY_PENDING_DENY);
      }
      case "not_waitable": {
        const ctx = { ...op, approvalId: submitted.approval.id };
        reportApprovalOp(submitted.approval.status === "expired" ? "expired" : "gateFailed", null, {
          ...ctx,
          extra: { status: submitted.approval.status },
        });
        a.logDecision(a.toolName, "deny", "approval request not waitable");
        return deny(APPROVAL_UNAVAILABLE_DENY);
      }
      case "wait":
        break;
    }

    // 4. Wait for the Owner. Register the in-process waiter before the card goes out so a fast decide is never missed
    //    (the poll covers a decide on another host regardless).
    const approvalId = submitted.approval.id;
    const ctx: ApprovalOpContext = { ...op, approvalId };
    const reg = registerWaiter(approvalId);
    try {
      if (!submitted.created || submitted.requestCount > 1) {
        reportApprovalOp("reproposed", null, { ...ctx, extra: { requestCount: submitted.requestCount, created: submitted.created } });
      }
      logApprovalMarker("SOLEUR_APPROVAL_REQUESTED", {
        approval_id: approvalId,
        tool: a.toolName,
        conversation_id: a.conversationId,
        created: submitted.created,
        request_count: submitted.requestCount,
      });

      let viewerRole: "owner" | "member" = "member"; // read-only card is the safe default
      try {
        const read = await boundedByAbort(() => a.approval.viewerRole(), signal, a.approval.readDeadlineMs ?? GATE_READ_DEADLINE_MS);
        if (read.kind === "ok") viewerRole = read.value;
        // `code` is the spelling the legacy card uses for the same timeout (permission-callback.ts), so one search finds both.
        else if (read.kind === "timeout") reportApprovalOp("viewerRoleFailed", null, { ...ctx, extra: { cause: "timeout", code: "role_read_timeout" } });
      } catch (err) {
        reportApprovalOp("viewerRoleFailed", err, ctx);
      }
      // The requester line (#9601): ONLY the literal "you", and only for the verified requester. This first send goes to the
      // proposing session user (their own agent's freshly canonicalised action) and never reads another member's identity:
      // a label for someone else is the reattach and landing surfaces' job, behind their Owner proof.
      const isSelf = isVerifiedRequester(a.userId, submitted.approval.requested_by_user_id);
      try {
        a.sendToClient(
          a.userId,
          approvalRequestFrame({
            approvalId,
            conversationId: a.conversationId,
            toolName: a.toolName,
            actionSha256: submitted.approval.action_sha256,
            view: renderApprovalView(action),
            status: "pending",
            expiresAt: submitted.approval.expires_at,
            requestCount: submitted.requestCount,
            viewerRole,
            agentWaiting: true,
            ...(isSelf ? { requester: REQUESTER_SELF } : {}),
          }),
        );
      } catch (err) {
        reportApprovalOp("notifyFailed", err, { ...ctx, extra: { channel: "ws-card" } });
      }

      if (a.approval.onRequested) {
        // Bounded: a slow push provider can neither hold the agent's turn open nor outlive an abort.
        try {
          const dispatched = await boundedByAbort(
            () =>
              a.approval.onRequested!({
                approvalId,
                created: submitted.created,
                notify: submitted.notify,
                expiresAt: submitted.expiresAt,
              }),
            signal,
            a.approval.onRequestedDeadlineMs ?? ON_REQUESTED_DEADLINE_MS,
          );
          if (dispatched.kind === "timeout") reportApprovalOp("notifyFailed", null, { ...ctx, extra: { channel: "onRequested", cause: "timeout" } });
        } catch (err) {
          reportApprovalOp("notifyFailed", err, { ...ctx, extra: { channel: "onRequested" } });
        }
      }

      let readErrors = 0;
      let lastReadError: unknown;
      const wait = async (): Promise<WaitSelection> => {
        const outcome = await waitForDecision({
          approvalId,
          read: () => a.approval.readStatus(approvalId),
          signal,
          woken: reg.woken,
          ...a.approval.waitOptions,
        });
        readErrors = outcome.readErrors;
        lastReadError = outcome.lastReadError;
        return outcome.kind === "decided" ? outcome.status : outcome.kind;
      };
      const selection = (await a.hold(approvalId, a.callSignal ?? a.controllerSignal, wait)) as WaitSelection | null;
      // ONE event per wait with the count, never one per poll.
      if (readErrors > 0) reportApprovalOp("waitReadFailed", lastReadError, { ...ctx, extra: { readErrors } });

      // null = the wait threw or the session aborted (holdForUser re-checks the abort AFTER its restore write).
      if (selection === null || selection === "aborted" || aborted()) return denyAborted();

      switch (selection) {
        case "approved": {
          let consumed: boolean;
          let reason = "unknown";
          let consumeError: unknown = null;
          try {
            const c = await a.approval.consume({ id: approvalId, hash, conversationId: a.conversationId });
            consumed = c.consumed === true;
            if (!c.consumed) {
              reason = c.reason;
              if (c.code) consumeError = { code: c.code };
            }
          } catch (err) {
            consumed = false;
            reason = "rpc_error";
            consumeError = err;
          }
          if (!consumed) {
            reportApprovalOp("consumeRejected", consumeError, { ...ctx, extra: { reason } });
            // The card said "released, your agent is continuing": it must stop saying so.
            const shown = await refineConsumeReason(approvalId, reason);
            emitStatus(approvalId, consumeRejectedCardStatus(shown), false, consumeRejectedIsUnusable(shown));
            a.logDecision(a.toolName, "deny", "approval consume rejected");
            return deny(forTool(consumeRejectedDeny(shown)));
          }
          // The approval is spent. Log it before the abort check, so a spent-then-aborted approval is visible; if the
          // session died while the consume was in flight it is spent for nothing: deny.
          const wasAborted = aborted();
          logApprovalMarker("SOLEUR_APPROVAL_CONSUMED", {
            approval_id: approvalId,
            tool: a.toolName,
            conversation_id: a.conversationId,
            path: "live",
            aborted: wasAborted,
          });
          emitStatus(approvalId, "consumed", false, false, isMerge && wasAborted);
          if (wasAborted) {
            reportApprovalOp("consumedAborted", null, { ...ctx, extra: { path: "live" } });
            return denyAborted(true);
          }
          a.logDecision(a.toolName, "allow", "approval consumed");
          return allowWithGrant(approvalId);
        }
        case "rejected":
          // The requester can be another person than the Owner who decided. A decision over HTTP sends no frame of its own, so
          // without this one their card stays on "waiting" (#14596).
          emitStatus(approvalId, "rejected", false);
          a.logDecision(a.toolName, "deny", "approval rejected by the owner");
          return deny(APPROVAL_REJECTED_DENY);
        case "timeout":
          emitStatus(approvalId, "pending", false);
          reportApprovalOp("waitTimeout", null, { ...ctx, extra: readErrors > 0 ? { readErrors } : undefined });
          a.logDecision(a.toolName, "deny", "approval wait ended undecided");
          return deny(forTool(APPROVAL_PENDING_DENY));
        case "expired":
          emitStatus(approvalId, "expired", false);
          reportApprovalOp("expired", null, ctx);
          logApprovalMarker("SOLEUR_APPROVAL_EXPIRED", { approval_id: approvalId, tool: a.toolName, conversation_id: a.conversationId, seen_by: "gate" });
          a.logDecision(a.toolName, "deny", "approval expired");
          return deny(APPROVAL_EXPIRED_DENY);
        case "consumed":
          // Another identical call spent the single use first.
          reportApprovalOp("consumeRejected", null, { ...ctx, extra: { reason: "already_consumed" } });
          a.logDecision(a.toolName, "deny", "approval already consumed");
          return deny(forTool(APPROVAL_CONSUME_REJECTED_DENY));
        default: {
          // Exhaustive over WaitSelection: a new wait outcome is a compile error here. The runtime deny is the fail-closed
          // backstop for the untyped `hold` seam (it returns a bare string), never a reachable branch.
          const unreachable: never = selection;
          void unreachable;
          reportApprovalOp("gateFailed", null, { ...ctx, extra: { stage: "unknown-outcome" } });
          a.logDecision(a.toolName, "deny", "approval outcome unknown");
          return deny(APPROVAL_UNAVAILABLE_DENY);
        }
      }
    } finally {
      unregisterWaiter(approvalId);
    }
  } catch (err) {
    reportApprovalOp("gateFailed", err, op);
    a.logDecision(a.toolName, "deny", "approval flow failed");
    return deny(APPROVAL_UNAVAILABLE_DENY);
  }
}
