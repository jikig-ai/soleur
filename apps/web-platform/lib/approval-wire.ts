/**
 * Client-safe single source for the approval status and decide-outcome vocabularies (#4672). Pure leaf: no imports, so
 * `lib/types.ts`, the zod schemas, the landing page and the inbox types can all read it without crossing the
 * client/server import boundary. The server holds its own tuples (`APPROVAL_STATUSES` in server/approval/service.ts,
 * `DECIDE_OUTCOMES` in server/approval/decide.ts, plus the wire-only `broker_off`); test/approval/wire-parity.test.ts derives
 * the expected sets from those and fails when either side drifts.
 */

/**
 * The credential broker's vend name, client-safe (#11637). Equal to `CREDENTIAL_VEND_TOOL` in server/approval/tools.ts
 * (wire-parity test).
 */
export const APPROVAL_WIRE_VEND_TOOL = "mcp__soleur_platform__credential_vend" as const;
/** The merge tool's name (#14893), equal to `MERGE_PULL_REQUEST_TOOL` in server/approval/tools.ts (wire-parity test). */
export const APPROVAL_WIRE_MERGE_TOOL = "mcp__soleur_platform__github_merge_pull_request" as const;

/**
 * The tools whose approve must echo the hash of the action that was on screen: the database refuses it otherwise (AP409). An
 * `approval_request` frame carries `actionSha256` exactly when its `toolName` is one of them.
 */
export const approvalNeedsShownHash = (toolName: string): boolean => toolName === APPROVAL_WIRE_VEND_TOOL || toolName === APPROVAL_WIRE_MERGE_TOOL;

/**
 * An approval row's `action_sha256` (and the shown hash echoed for it): 64 LOWER-case hex characters, the exact form the
 * database CHECK and `decide_approval` accept. One definition for every TypeScript check, client and server.
 */
export const APPROVAL_SHA256_HEX_RE = /^[0-9a-f]{64}$/;

export const APPROVAL_WIRE_STATUSES = ["pending", "approved", "rejected", "expired", "consumed"] as const;
export type ApprovalWireStatus = (typeof APPROVAL_WIRE_STATUSES)[number];

export const APPROVAL_WIRE_DECIDE_OUTCOMES = [
  "decided",
  "unchanged",
  "already_decided",
  "conflict",
  "revoked",
  "expired",
  "closed",
  // #11637 PR-3a, #14893: a credential vend or merge approve refused because the card did not show the current request (AP409).
  "stale",
  // #11637 PR-3b2 (AC-B16, CTO R8): a credential vend approve refused before the RPC because the credential broker is off
  // (or its flag could not be read) for the row's workspace. Nothing recorded; the row is still pending. A wire outcome
  // only: never in the server's DECIDE_OUTCOMES, never an RPC outcome.
  "broker_off",
] as const;
export type ApprovalDecideOutcomeWire = (typeof APPROVAL_WIRE_DECIDE_OUTCOMES)[number];

/** `error` of the decide route's 403 when the database refused a short runtime session: the Owner must sign in again (#14596). */
export const APPROVAL_WEB_SESSION_REQUIRED = "web_session_required" as const;

export function isApprovalWireStatus(v: unknown): v is ApprovalWireStatus {
  return typeof v === "string" && (APPROVAL_WIRE_STATUSES as readonly string[]).includes(v);
}

export function isApprovalDecideOutcomeWire(v: unknown): v is ApprovalDecideOutcomeWire {
  return typeof v === "string" && (APPROVAL_WIRE_DECIDE_OUTCOMES as readonly string[]).includes(v);
}
