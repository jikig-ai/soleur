/**
 * The Owner's decision on an approval request (#4672).
 *
 * This is the ONLY module that calls `decide_approval`, and it takes whichever client the CALLER holds. The HTTP
 * route passes the user's JWT client; the WebSocket handler passes the tenant client minted for the socket's
 * verified `userId`. The actor is `auth.uid()` inside the RPC (migration 180): there is no actor parameter, so a
 * forged payload cannot name a different user. Never hand this a service-role client (auth.uid() is NULL there and
 * the RPC refuses; the grant is `authenticated` only).
 *
 * Boundary (sentinel test, test/approval/decide-boundary.test.ts): no module reachable from the MCP tool builders or the `canUseTool` deps may
 * import this file. The agent shares the process, so that is the only thing keeping it from deciding its own
 * requests.
 */

import { APPROVAL_SHA256_HEX_RE } from "@/lib/approval-wire";
import { ApprovalServiceError, parseApprovalRow, type ApprovalRow, type ApprovalRpcClient } from "./service";

export const APPROVAL_DECISIONS = ["approve", "deny"] as const;
export type ApprovalDecision = (typeof APPROVAL_DECISIONS)[number];

/**
 * - decided: this call recorded the decision.
 * - unchanged: the SAME decider repeated the SAME decision (idempotent repeat).
 * - already_decided: a DIFFERENT Owner repeated the decision that is already recorded; `approval` is the current row.
 * - conflict: the OPPOSITE decision was already recorded, or the request was already used (consumed); `approval` is
 *   the current row (the loser of a two-Owner race; UI: "already used" for a consumed row).
 * - revoked: an Owner denied an APPROVED, unconsumed request (`approved -> rejected`); the frame status is `rejected`.
 * - expired: the request was overdue (pending or approved); flipped to expired, nothing was recorded as approved.
 * - closed: the conversation is archived or gone (pending requests only); nothing recorded.
 * - stale: a credential vend approve was refused because the hash the approver was shown is not the row's (AP409, mig
 *   198); nothing recorded, the row is still pending. Never an RPC outcome: the server's answer to that refusal, which
 *   `decideApproval` raises as `ApprovalVendUnshownError`.
 */
export const DECIDE_OUTCOMES = ["decided", "unchanged", "already_decided", "conflict", "revoked", "expired", "closed", "stale"] as const;
export type DecideOutcome = (typeof DECIDE_OUTCOMES)[number];

/** The outcomes `decide_approval` itself returns (every DECIDE_OUTCOMES value but `stale`). */
const RPC_OUTCOMES: readonly string[] = DECIDE_OUTCOMES.filter((o) => o !== "stale");

/** SQLSTATE `decide_approval` raises for a credential vend approve without the matching shown hash (mig 198). */
export const APPROVAL_VEND_UNSHOWN_CODE = "AP409";

/** A credential vend approve was refused: the card that sent it did not show the current request (AP409). */
export class ApprovalVendUnshownError extends ApprovalServiceError {
  constructor() {
    super("decide_approval", APPROVAL_VEND_UNSHOWN_CODE);
    this.name = "ApprovalVendUnshownError";
  }
}

export interface DecideResult {
  outcome: DecideOutcome;
  approval: ApprovalRow;
}

export async function decideApproval(
  client: ApprovalRpcClient,
  p: {
    id: string;
    decision: ApprovalDecision;
    /** The `action_sha256` of the credential vend row the approver was shown (echoed by the card, never recomputed). */
    shownActionSha256?: string | null;
  },
): Promise<DecideResult> {
  // Validate before the database: "Approve all", free text and case variants cannot be expressed.
  if (!(APPROVAL_DECISIONS as readonly string[]).includes(p.decision)) {
    throw new ApprovalServiceError("decide_approval", "bad_decision");
  }
  const shown = p.shownActionSha256 ?? null;
  if (shown !== null && !APPROVAL_SHA256_HEX_RE.test(shown)) throw new ApprovalServiceError("decide_approval", "bad_shown_hash");
  // The hash is sent only when there is one, so a tool-call decision calls exactly (p_id, p_decision): an app rolled
  // back ahead of a 198 down keeps working against the two-argument function.
  const args: Record<string, unknown> = { p_id: p.id, p_decision: p.decision };
  if (shown !== null) args.p_shown_action_sha256 = shown;
  const { data, error } = await client.rpc("decide_approval", args);
  if (error) {
    if (error.code === APPROVAL_VEND_UNSHOWN_CODE) throw new ApprovalVendUnshownError();
    throw new ApprovalServiceError("decide_approval", error.code);
  }
  const d = data as { outcome?: unknown; approval?: unknown } | null;
  if (!d || typeof d.outcome !== "string" || !RPC_OUTCOMES.includes(d.outcome)) {
    throw new ApprovalServiceError("decide_approval", "bad_payload");
  }
  return { outcome: d.outcome as DecideOutcome, approval: parseApprovalRow("decide_approval", d.approval) };
}
