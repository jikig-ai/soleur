/**
 * Observability for the approval gate (#4672): the Sentry fault ops and the `SOLEUR_APPROVAL_*` log markers.
 *
 * Two channels, on purpose:
 *  - Sentry carries only FAULTS and degraded conditions an operator must see. Every op has its OWN static message
 *    (never a shared default, never tool input or database text), tagged with `approval_id`, so one Sentry group is
 *    one condition. `approval_id` is a row UUID, not personal data; it is the one tag that lets an operator walk from
 *    an event to the row (the same id is in every marker).
 *  - Better Stack carries the lifecycle as `SOLEUR_APPROVAL_*` markers (information, not faults). The app
 *    container source ships a pino line only at level >= 40 (`app_container_warn_filter` in infra/vector.toml), so a
 *    marker is logged at WARN: it is the level that reaches the aggregator, not a severity claim. Markers carry ids,
 *    the tool name, closed values and counts, never action text (the Vector user-content key drop is a backstop, not the control).
 *
 * The ops registry is the single place a message string lives; a test fails when two ops share an op name or a message.
 * Ops fired by the expiry cron are registered here too so the uniqueness check covers the whole family.
 */

import { isUuid } from "@/lib/is-uuid";

import { createChildLogger } from "../logger";
import { reportSilentFallback, warnSilentFallback } from "../observability";

const log = createChildLogger("approval");

const FEATURE = "approval-queue";

export interface ApprovalOp {
  readonly op: string;
  readonly message: string;
  readonly level: "error" | "warn";
  /**
   * Set the Sentry fingerprint `[op, <value>]` so each value is its own issue; any other value keeps Sentry's default
   * grouping. `"approvalId"` (#11637 PR-3b2, CTO G9; a row UUID, CLO L6) is for an alert that counts per row.
   * `"refusal"` (#14596) takes the tag of that name when it is one of the closed set.
   */
  readonly fingerprintBy?: "approvalId" | "refusal";
}

export const APPROVAL_OPS = {
  /** `create_approval_request` (or the canonical/hash step before it) failed: the gate denies. */
  createFailed: {
    op: "approval-create-failed",
    message: "Approval gate: could not create the approval request; the action was denied",
    level: "error",
  },
  /** Anything unexpected inside the approval flow (a throw, an unknown outcome): the gate denies. */
  gateFailed: {
    op: "approval-gate-failed",
    message: "Approval gate: unexpected failure inside the approval flow; the action was denied",
    level: "error",
  },
  /**
   * The server-derived fields (reply recipient, repository, the commit behind a workflow's branch or tag) could not be
   * read: nothing to bind, deny. A reply target or a branch or tag name the model got wrong is `invalidInput` with
   * `stage: "bind"`, not this (#11534, #14595), and a push branch that could not be read is `headReadFailed` (#12668). A failed read on GitHub carries a closed `code`, `stage` and `status`.
   */
  bindFailed: {
    op: "approval-bind-failed",
    message: "Approval gate: the server-derived fields could not be resolved; the action was denied",
    level: "error",
  },
  /** The agent stopped waiting (5 minutes) and the request is still pending. Routine; the row stays pending. */
  waitTimeout: {
    op: "approval-wait-timeout",
    message: "Approval gate: the agent stopped waiting while the request was still pending",
    level: "warn",
  },
  /** The request expired (observed by a waiting gate, or swept by the cron). */
  expired: {
    op: "approval-expired",
    message: "Approval gate: the request expired before it was consumed",
    level: "warn",
  },
  /** `consume_approval` did not return `consumed: true` (changed input, replay, expiry, wrong conversation). */
  consumeRejected: {
    op: "approval-consume-rejected",
    message: "Approval gate: the approval could not be consumed for this call; the action was denied",
    level: "warn",
  },
  /** The agent asked again for an action that already has earlier requests (request count 2 or more). */
  reproposed: {
    op: "approval-reproposed",
    message: "Approval gate: the agent proposed the same action again",
    level: "warn",
  },
  /** The card or the notification could not be delivered; the inbox row remains the fallback surface. */
  notifyFailed: {
    op: "approval-notify-failed",
    message: "Approval gate: the approval card or notification could not be delivered",
    level: "warn",
  },
  /**
   * The database refused a decision (42501): the user is not an Owner, there is no such request (one error for these two, by
   * design), or the call itself was refused. Nothing was recorded. `tags.surface` is `ws` or `http`.
   * `tags.refusal` is `rpc_refused` (the function refused the caller) or `privilege` (the call itself was refused: the RPC
   * lost its grant, or the client had no signed-in user's role). It is a tag, so it is in
   * Sentry and not in the log line. A burst of `rpc_refused` proves nothing: one user can cause it with made-up ids. Each
   * value is its own Sentry issue, so archiving that noise does not silence `privilege`, which emails.
   */
  decideRefused: {
    op: "approval-decide-refused",
    message: "Approval gate: the database refused a decision; the refusal tag says whether the function or a missing privilege did",
    level: "warn",
    fingerprintBy: "refusal",
  },
  /** A decision could not be recorded (any other RPC error on the decide path). */
  decideFailed: {
    op: "approval-decide-failed",
    message: "Approval gate: the decision could not be recorded",
    level: "error",
  },
  /**
   * #11637 PR-3a (mig 198): a credential vend approve was refused (AP409) because the card or landing page that sent it
   * did not show the current request (a stale tab, or an old client that sends no hash). Nothing was recorded. Carries
   * the approval id; every event has this one static message, so `fingerprintBy` makes each row its own Sentry issue
   * (`["approval-vend-unshown", approvalId]`) and the approval-vend-unshown alert (issue-alerts.tf) pages per row
   * (#11637 PR-3b2, CTO G9).
   */
  vendUnshown: {
    op: "approval-vend-unshown",
    message: "Approval gate: a credential vend approve was refused because the approver was not shown the current request",
    level: "warn",
    fingerprintBy: "approvalId",
  },
  /**
   * #11637 PR-3b2 (AC-B16, CTO G10): the `credential-broker` flag could not be read definitively (Flagsmith failed, threw, or
   * the env mirror answered) where a human surface had to decide whether a vend row may be approved: the decide route or the
   * WebSocket decide (the approve was refused with `broker_off`), the landing page (Approve not drawn) or reattach (the vend
   * card not re-sent). Fails closed every time; warn level, Sentry's default grouping, no alert of its own.
   */
  vendFlagReadFailed: {
    op: "approval-vend-flag-read-failed",
    message: "Approval gate: the credential broker flag could not be read, so a credential vend approval was not offered",
    level: "warn",
  },
  /** Re-sending live approval cards on session attach failed. */
  reattachFailed: {
    op: "approval-reattach-failed",
    message: "Approval gate: live approval cards could not be re-sent on session attach",
    level: "warn",
  },
  /** The away-user landing page could not read the row (RLS read error, not a missing row). */
  landingReadFailed: {
    op: "approval-landing-read-failed",
    message: "Approval gate: the landing page could not read the approval request",
    level: "error",
  },
  /**
   * #11637 PR-3a (CTO F62): the landing page read a row whose stored action does not verify against its bound hash
   * (`extra.cause`: shape, tool-mismatch or hash-mismatch); the page shows no Approve/Deny. A key fault reports
   * `keyUnavailable` instead. Warn level: one row, fail closed, but it means a stored action changed or a builder drifted.
   */
  landingUnverifiable: {
    op: "approval-landing-unverifiable",
    message: "Approval gate: the landing page could not verify the stored request against its bound hash",
    level: "warn",
  },
  /** GET /api/inbox could not read the approval requests behind its rows, or could not build a title; those rows keep the static one. */
  inboxEnrichFailed: {
    op: "approval-inbox-enrich-failed",
    message: "Approval gate: the inbox could not read or name the approval requests behind its rows",
    level: "warn",
  },
  /** The expiry cron's `sweep_approvals()` call failed; the next 5-minute tick retries. */
  sweepFailed: {
    op: "approval-sweep-failed",
    message: "Approval expiry cron: the sweep_approvals call failed; the next tick retries",
    level: "error",
  },
  /**
   * A cap on waiting requests refused the call; `extra.scope` says which: `session` (the in-process cap, a lost race for the
   * last slot), or `conversation` / `workspace` / `requester` (a database cap). Nothing was saved and the gate denies.
   */
  capReached: {
    op: "approval-cap-reached",
    message: "Approval gate: too many requests are already waiting; the action was refused before a new request was saved",
    level: "warn",
  },
  /**
   * The model's arguments cannot be approved as given. `extra.stage` says why: `canonical` (missing or invalid field),
   * `not-covered` (a field the card would not show), `bind` (an unusable reply target; a workflow's branch or
   * tag name that gives no commit, with `extra.code`; a push whose branch does not exist or may not be pushed to, with `reason` as tag and extra) or `cap` (over a limit, `extra.field`
   * names it; never the value or its length). Low volume.
   */
  invalidInput: {
    op: "approval-invalid-input",
    message: "Approval gate: the arguments cannot be approved as given; the action was denied",
    level: "warn",
  },
  /** The approval was consumed (spent) but the session had already ended, so the action was denied. */
  consumedAborted: {
    op: "approval-consumed-aborted",
    message: "Approval gate: the approval was spent but the session ended before the action ran",
    level: "warn",
  },
  /**
   * A status read failed. During a wait: ONE event per wait with the count (not one per poll), however the wait ended. After a
   * refused consume: `extra.stage` is `refine-consume`, and the "Owner denied" the agent was told may really be an expiry.
   */
  waitReadFailed: {
    op: "approval-wait-read-failed",
    message: "Approval gate: the status of a request could not be read",
    level: "warn",
  },
  /**
   * The requester's role could not be read; the card falls back to the read-only member view. Also reported, with tag
   * `stage = legacy-push-owner-check` and `extra.outcome = denied-no-card` (or `denied-on-answer` for the read made after an
   * Approve), when the legacy card's Owner check fails: the action is refused, before any card for `denied-no-card` and after
   * the card was answered for `denied-on-answer` (#12197 D1). Since #12597
   * that check covers every approval-required tool; the tag and the pino decision key keep their push-era names (production
   * query handles) and the report's `toolName` tells the tools apart.
   */
  viewerRoleFailed: {
    op: "approval-viewer-role-failed",
    message: "Approval gate: the viewer role could not be read; the card shows the read-only view",
    level: "warn",
  },
  /** The requester label (who raised the request) could not be read; the card shows no requester line. Ids only, never the address. */
  requesterLabelFailed: {
    op: "approval-requester-label-failed",
    message: "Approval card: the requester label could not be read; the card shows no requester line",
    level: "warn",
  },
  /** The read of a flag of the approval flow threw (`tags.flag`); the flag is treated as OFF. Debounced to one report per flag, 10 minutes and process (flag.ts). */
  flagReadFailed: {
    op: "approval-flag-read-failed",
    message: "Approval gate: a flag of the approval flow could not be read; the flag was treated as off",
    level: "warn",
  },
  /**
   * An execution grant was refused at a tool handler (the approval flow ran in the session but the handler could not
   * match what the Owner approved): the action was NOT performed. `extra.reason` is one of GRANT_REFUSED_REASONS (with a
   * closed `code`, `stage` and `status` for `ref_moved` and `ref_unverified`; for stage `unexpected` the code is that of the fault itself) and `extra.tool` is the tool; the approval id is not known to the handler. Low volume (a refusal is an abnormal path).
   */
  grantRefused: {
    op: "approval-grant-refused",
    message: "Approval gate: a tool handler refused to run because the execution grant did not match; the action was not performed",
    level: "warn",
  },
  /**
   * A workflow start did not happen (#14595). `extra.cause`: `session_limit`, `session_ended`, `not_sent` or `refused` (GitHub
   * answered 3xx or 4xx, with `status`); `extra.path`: `grant` (an approval was used) or `legacy`. `not_sent` adds the fault's `errName`,
   * and its `code` when it has one.
   */
  workflowNotStarted: {
    op: "approval-workflow-not-started",
    message: "Workflow start: the start was not sent or GitHub refused it; no run was started",
    level: "warn",
  },
  /**
   * A workflow start whose outcome or commit is not known (#14595). `extra.stage` `start`: the answer to the start
   * (`no_answer`, `http`, `bad_shape`); `read`: the read of the run GitHub named (`timeout`, `http`, `transport`, `bad_shape`,
   * with `tries`). A steady rate at `start`/`bad_shape` means GitHub no longer returns the run's details, or that its answer
   * cannot be read. An underlying fault adds its `errName`, and its `code` when it has one; a missing run id has neither.
   */
  workflowRunUnconfirmed: {
    op: "approval-workflow-run-unconfirmed",
    message: "Workflow start: the outcome of the start or the commit of its run could not be confirmed",
    level: "warn",
  },
  /** GitHub reports that the started run used another commit than the approved one (#14595). Carries no commit and no name. */
  workflowCommitDiffers: {
    op: "approval-workflow-commit-differs",
    message: "Workflow start: the run used a different commit than the approved one",
    level: "error",
  },
  /**
   * The keyed-hash secret (SENTRY_USERID_PEPPER) is unset or empty: no approval can be hashed, so EVERY gated call denies.
   * Error level, own op, so one alert covers a mis-deployed container without sharing a group with other gate failures.
   */
  keyUnavailable: {
    op: "approval-key-unavailable",
    message: "Approval gate: the approval hash key is unavailable (SENTRY_USERID_PEPPER unset or empty); gated actions are denied",
    level: "error",
  },
  /**
   * The gate's no-git read of the branch a `github_push_branch` call names (`readWorkspaceBranchSha`) refused (ADR-309 9b, #12668):
   * no card was created and the gate denies. `tags.reason` / `extra.reason` is the reader's closed `WorkspaceHeadReason`, never
   * the Error, the branch name, a path or file content. The one event of that refusal: no `approval-bind-failed` follows. The op
   * keeps its HEAD-era name (a production query handle).
   */
  headReadFailed: {
    op: "approval-head-read-failed",
    message: "Approval gate: the branch to push could not be read safely; no approval card was created",
    level: "error",
  },
  /** Fired by the expiry cron (15 minutes pending): issue-alerts registers THIS op only. */
  gateUnanswered: {
    op: "gate_unanswered",
    message: "Approval gate unanswered: a request has been pending for more than 15 minutes",
    level: "warn",
  },
} as const satisfies Record<string, ApprovalOp>;

export type ApprovalOpKey = keyof typeof APPROVAL_OPS;

/** The `extra.reason` values of the `approval-grant-refused` op (a closed set: the alert and the tests pin it). */
export const GRANT_REFUSED_REASONS = ["grant_missing", "workspace_changed", "commit_mismatch", "commit_unavailable", "grant_error", "ref_moved", "ref_unverified"] as const;
export type GrantRefusedReason = (typeof GRANT_REFUSED_REASONS)[number];

export interface ApprovalOpContext {
  approvalId?: string;
  toolName?: string;
  conversationId?: string;
  workspaceId?: string;
  userId?: string;
  /** Extra low-cardinality Sentry TAGS (searchable), merged after `approval_id`. Static enum values only, never user content. */
  tags?: Record<string, string>;
  extra?: Record<string, unknown>;
  /** `reportLegalOp` only: sets the severity of ONE report (default: the op's own level). Ignored by `reportApprovalOp`. */
  level?: "error" | "warn";
}

/**
 * What a thrown value contributes to the event: a short code (`err.code`, else the class name), the failing RPC (`fn`) and
 * the class name. Never the message or the stack (database text can echo row content).
 */
function describeError(err: unknown): { code?: string; fn?: string; errName?: string } {
  if (err === null || err === undefined) return {};
  if (typeof err !== "object") return { errName: typeof err };
  const e = err as { code?: unknown; fn?: unknown; name?: unknown };
  return {
    ...(typeof e.code === "string" && e.code ? { code: e.code } : {}),
    ...(typeof e.fn === "string" && e.fn ? { fn: e.fn } : {}),
    ...(typeof e.name === "string" && e.name ? { errName: e.name } : {}),
  };
}

function fingerprintOf(def: ApprovalOp, ctx: ApprovalOpContext): string[] | undefined {
  if (def.fingerprintBy === "approvalId" && isUuid(ctx.approvalId)) return [def.op, ctx.approvalId];
  const refusal = ctx.tags?.refusal;
  if (def.fingerprintBy === "refusal" && (refusal === "rpc_refused" || refusal === "privilege")) return [def.op, refusal];
  return undefined;
}

/**
 * Report one approval op. `err` is the caught error or null for a condition with no error object. The Error object is
 * NEVER handed to the Sentry helper: with an Error the pino mirror (logger.error) captures it first, without the
 * `feature`/`op` tags, and one Sentry group would hold untagged events no alert can route. The op's static message is the
 * Sentry message and the thrown value contributes only `{code, fn, errName}` in `extra`.
 */
export function reportApprovalOp(key: ApprovalOpKey, err: unknown, ctx: ApprovalOpContext = {}): void {
  const def: ApprovalOp = APPROVAL_OPS[key];
  const fingerprint = fingerprintOf(def, ctx);
  const options = {
    feature: FEATURE,
    op: def.op,
    message: def.message,
    ...(fingerprint ? { fingerprint } : {}),
    // A browser can send any text as the id of a decision: only a UUID may become a tag.
    tags: ctx.approvalId || ctx.tags ? { ...(ctx.approvalId ? { approval_id: isUuid(ctx.approvalId) ? ctx.approvalId : "invalid" } : {}), ...ctx.tags } : undefined,
    extra: {
      ...(ctx.toolName ? { tool: ctx.toolName } : {}),
      ...(ctx.conversationId ? { conversationId: ctx.conversationId } : {}),
      ...(ctx.workspaceId ? { workspaceId: ctx.workspaceId } : {}),
      ...(ctx.userId ? { userId: ctx.userId } : {}),
      ...describeError(err),
      ...ctx.extra,
    },
  };
  try {
    if (def.level === "error") reportSilentFallback(null, options);
    else warnSilentFallback(null, options);
  } catch {
    // Observability must never turn a deny into a throw.
  }
}

/**
 * Founder legal acceptance ops (#12011, ADR-319). A separate registry and helper, NOT members of APPROVAL_OPS: the Sentry
 * alert rules match `feature=legal-acceptance` plus the op, while every gate op keeps `feature=approval-queue` (the gate's
 * alert and its contract tests iterate APPROVAL_OPS). Same rules as above: one static message per op, no database text,
 * the thrown value contributes only `{code, fn, errName}`, and never the note, the code, the address or the text.
 */
export const LEGAL_OPS = {
  /** One event per RECORDED row (any choice; `extra.choice` says which). The liveness signal: a row the decide route did not acknowledge after flushing this event is `row_without_event`. */
  accepted: {
    op: "accepted",
    message: "Legal acceptance: a founder decision was recorded",
    level: "warn",
  },
  /** A decision was not recorded; `tags.reason` is one of DecideRejectReason (hash_mismatch, replaced, expired, denied_42501, db_error, unexpected, ...). */
  decideRejected: {
    op: "decide_rejected",
    message: "Legal acceptance: a founder decision was not recorded",
    level: "warn",
  },
  /** The email-code step failed for a reason other than a wrong code; `extra.errorClass` is the provider error class, never the address. */
  reauthFailed: {
    op: "reauth_failed",
    message: "Legal acceptance: the email code step failed at the auth service; nothing was recorded",
    level: "error",
  },
  /**
   * Reconciliation found a legal_acceptance row with no acknowledgement (reported by the verify endpoint, PR-D): the decide
   * route writes the ack only after the `accepted` event was flushed, so this proves the route did not acknowledge, not that
   * Sentry received or missed the event. Alert-only. `extra` carries `key`, the public `textHash`, `ageSeconds` and `status`.
   */
  rowWithoutEvent: {
    op: "row_without_event",
    message: "Legal acceptance: a legal acceptance row has no recorded acknowledgement",
    level: "error",
  },
  /**
   * A legal-acceptance page could not read the founder's decisions or the registry text (a read error, not "no rows"). Recorded, not paged.
   * `extra.read` names the read. The Inbox legal row (`read: legal_acceptance_inbox`, server/legal-acceptance/inbox-rows.ts) adds a static
   * `extra.step` saying where it stopped: gate | registry | read | shape | state. The registry step also carries `extra.key`.
   */
  pageReadFailed: {
    op: "page_read_failed",
    message: "Legal acceptance: the page could not read the founder's decisions or the legal text",
    level: "error",
  },
  /** A registered text has no declared card kind (LEGAL_TEXT_KIND), so the page renders nothing for it. Reported on every render, once the founder surface gate has passed; `tags.key` names the text. */
  kindUndeclared: {
    op: "kind_undeclared",
    message: "Legal acceptance: a registry text has no declared card kind",
    level: "warn",
  },
  /** The check endpoint read a row whose checksum no longer matches (status `invalid`). Recorded in Sentry; no paging rule yet (#12195). `extra` carries `key` and the public `textHash`. */
  recordInvalid: {
    op: "record_invalid",
    message: "Legal acceptance: a stored decision failed its integrity check",
    level: "error",
  },
  /**
   * A store call on the verify or ack path failed, threw or answered an unrecognised payload; `tags.stage` is one of
   * STORE_FAILED_STAGES: `verify` (the verify RPC), `ack_state` (the reconciliation RPC), `ack` (the decide path's flush or
   * ack write), `registry` (the legal text could not be read, or the committed text is malformed: bad_bytes, no_front_matter, bad_version, bad_valid_until; the on-call reads extra.code; the verify route's step 4 and the counts route's step 4, so both
   * routes emit it) or `config` (a token or founder id that is SET but malformed; once per route module, so a malformed
   * token yields one event from each of the verify and counts routes; names only the variable) or `counts` (the aggregate
   * read behind GET /api/internal/legal-acceptance/[key]/counts failed, threw, or answered an undocumented shape, including
   * migration 186 not applied; extra.code is the SQLSTATE and extra.reason is "too_many_hashes" when the RPC refused with
   * 54000; #12429). No paging rule yet (#12195).
   */
  storeFailed: {
    op: "store_failed",
    message: "Legal acceptance: a store call on the verify or acknowledge path failed",
    level: "error",
  },
} as const satisfies Record<string, ApprovalOp>;

export type LegalOpKey = keyof typeof LEGAL_OPS;

/** The closed set of `store_failed` `tags.stage` values; every storeFailed report carries exactly one (the contract test pins it). */
export const STORE_FAILED_STAGES = ["verify", "ack_state", "ack", "registry", "config", "counts"] as const;
export type StoreFailedStage = (typeof STORE_FAILED_STAGES)[number];

export function reportLegalOp(key: LegalOpKey, err: unknown, ctx: ApprovalOpContext = {}): void {
  const def: ApprovalOp = LEGAL_OPS[key];
  const level = ctx.level ?? def.level;
  const options = {
    feature: "legal-acceptance",
    op: def.op,
    message: def.message,
    tags: ctx.tags,
    extra: {
      ...(ctx.userId ? { userId: ctx.userId } : {}),
      ...describeError(err),
      ...ctx.extra,
    },
  };
  try {
    if (level === "error") reportSilentFallback(null, options);
    else warnSilentFallback(null, options);
  } catch {
    // Observability must never turn a deny into a throw.
  }
}

export const APPROVAL_MARKERS = [
  "SOLEUR_APPROVAL_REQUESTED",
  // #14596: one line per decision that reaches the WebSocket handler's case, recorded or not. Approval id and `path=ws` only.
  "SOLEUR_APPROVAL_DECIDE_RECEIVED",
  "SOLEUR_APPROVAL_DECIDED",
  "SOLEUR_APPROVAL_CONSUMED",
  "SOLEUR_APPROVAL_EXPIRED",
  "SOLEUR_APPROVAL_SWEEP",
] as const;
export type ApprovalMarker = (typeof APPROVAL_MARKERS)[number];

/**
 * Log one lifecycle marker. The message is `<MARKER> key=value ...` so one grep reconstructs the lifecycle. Values are
 * ids, enums and counts; never action text. Logged at warn so the line reaches Better Stack (see the file header).
 */
export function logApprovalMarker(marker: ApprovalMarker, fields: Record<string, string | number | boolean | null | undefined>): void {
  const pairs = Object.entries(fields)
    .filter(([, v]) => v !== undefined && v !== null)
    .map(([k, v]) => `${k}=${String(v)}`)
    .join(" ");
  log.warn({ sec: true, marker, ...fields }, pairs ? `${marker} ${pairs}` : marker);
}

/** A merge the gate did not offer (#14893), at warn like the markers above. Closed codes and ids only. */
export function logNotOffered(op: ApprovalOpContext, codes: readonly string[], cause: string | undefined): void {
  const { toolName, workspaceId, conversationId, userId } = op;
  log.warn({ sec: true, outcome: "not_offered", codes, cause, toolName, workspaceId, conversationId, userId }, "Approval not offered");
}
