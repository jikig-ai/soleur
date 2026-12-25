// The one browser client of `POST /api/approvals/<id>/decide` (#14596): the chat card and the away-user landing page both
// use it, so an Owner's decision always travels with the Owner's own browser session. It returns a closed result and never
// guesses: only `settled`, `stale` and `broker_off` are the server's word about the request.

import { isAuthRetryableFetchError } from "@supabase/supabase-js";
import { APPROVAL_WEB_SESSION_REQUIRED, isApprovalDecideOutcomeWire, isApprovalWireStatus } from "@/lib/approval-wire";
import { isRevocationBounce, isSessionFault } from "@/lib/auth/revocation-bounce";
import { warnSilentFallback } from "@/lib/client-observability";
import { classifyAccessToken } from "@/lib/session-claims";
import { createClient } from "@/lib/supabase/client";
import type { ApprovalDecideOutcomeWire, ApprovalDecisionWire, ApprovalWireStatus } from "@/lib/types";

/** The session refresh waits at most this long; then the decision is sent with the session as it is. */
export const SESSION_REFRESH_TIMEOUT_MS = 5_000;
/** The request, body included. Together with the refresh it stays below `PENDING_WATCHDOG_MS`, which unlocks without a message. */
export const APPROVAL_DECIDE_TIMEOUT_MS = 20_000;

/** Why a decision was not confirmed: the closed list a Sentry report can carry. A session that simply ended is not on it: the card asks the Owner to sign in again, and nothing is reported (condition C10 of #14616). */
export type ApprovalDecideFailureReason =
  | "refresh_failed"
  | "forbidden"
  | "not_found"
  | "rate_limited"
  | "redirected"
  | "server_error"
  | "unexpected_status"
  | "bad_response"
  | "timeout"
  | "network";

export type ApprovalDecideResult =
  | { kind: "settled"; outcome: ApprovalDecideOutcomeWire; status: ApprovalWireStatus; decidedAt: string | null }
  /** 409: this page did not show the current credential vend request. Nothing was recorded. */
  | { kind: "stale" }
  /** 403 with that outcome: the credential broker is off. Nothing was recorded. */
  | { kind: "broker_off" }
  /** The Owner must sign in again. */
  | { kind: "signed_out" }
  /** No usable answer: the decision may or may not be recorded. */
  | { kind: "failed" };

export interface ApprovalDecideRequest {
  approvalId: string;
  decision: ApprovalDecisionWire;
  /** The vend row's hash exactly as the server sent it with the view that was on screen. Absent for every other decision. */
  shownActionSha256?: string;
  /** Sent by the chat only, so that the server's log can tell the two pages apart. It authorises nothing. */
  uiSurface?: "chat";
}

const FAILED: ApprovalDecideResult = { kind: "failed" };
const SIGNED_OUT: ApprovalDecideResult = { kind: "signed_out" };

/** One call per decision that was not confirmed, unless the session simply ended; one more when reading the session met a fault. This code adds a fixed message and one closed reason, never a body or an error text. The Sentry SDK can add the page and request addresses, which hold ids. */
// The reason is part of the message, because the SDK drops an event that equals the one before it and does not compare `extra`.
// Two failures in a row with the same reason in one tab are therefore one event.
function report(reason: ApprovalDecideFailureReason): ApprovalDecideResult {
  warnSilentFallback(null, {
    feature: "approval-queue",
    op: "approval-decide-client-failed",
    message: `Approval card: a decision was not confirmed by the server (${reason})`,
    extra: { reason },
  });
  return FAILED;
}

/**
 * An email-code login starts with a short runtime session; refresh it once. Every other session is left alone. When
 * the auth client gave the session up it has deleted it, and the Owner must sign in again: "ended" for a refusal, "fault" when
 * the service gave no usable answer. A timeout or a passing failure keeps the session, and the decision is sent with it.
 */
async function ensureWebSession(): Promise<"usable" | "ended" | "fault"> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const limit = new Promise<"usable">((resolve) => {
    timer = setTimeout(() => resolve("usable"), SESSION_REFRESH_TIMEOUT_MS);
  });
  const refresh = async () => {
    const { auth } = createClient();
    const { data, error: readError } = await auth.getSession();
    // Reading an expired session renews it. A fault there has deleted the session: say so, and send the decision
    // as before. The server then answers that the Owner must sign in, which is not reported.
    if (readError && !isAuthRetryableFetchError(readError) && isSessionFault(readError)) report("refresh_failed");
    if (classifyAccessToken(data.session?.access_token).audience !== "runtime") return "usable";
    const { error } = await auth.refreshSession();
    if (!error || isAuthRetryableFetchError(error)) return "usable";
    return isSessionFault(error) ? "fault" : "ended";
  };
  try {
    // A throw is not an answer from the auth server: the session is still there, so the decision goes out.
    return await Promise.race([refresh().catch(() => "usable" as const), limit]);
  } finally {
    clearTimeout(timer);
  }
}

function parseSettled(v: unknown): ApprovalDecideResult | null {
  if (!v || typeof v !== "object") return null;
  const { outcome, approval } = v as { outcome?: unknown; approval?: { status?: unknown; decided_at?: unknown } | null };
  if (!isApprovalDecideOutcomeWire(outcome) || !approval || !isApprovalWireStatus(approval.status)) return null;
  return { kind: "settled", outcome, status: approval.status, decidedAt: typeof approval.decided_at === "string" ? approval.decided_at : null };
}

async function readAnswer(res: Response): Promise<ApprovalDecideResult> {
  if (isRevocationBounce(res)) return SIGNED_OUT;
  // Any other redirect (the terms page): fetch followed it, so a 200 here is a page and not an answer.
  if (res.redirected) return report("redirected");
  if (res.status === 404) return report("not_found");
  if (res.status === 429) return report("rate_limited");
  if (res.status >= 500) return report("server_error");
  if (!res.ok && res.status !== 403 && res.status !== 409) return report("unexpected_status");

  const body = (await res.json()) as { outcome?: unknown; error?: unknown } | null;
  if (res.status === 409) return body?.outcome === "stale" ? { kind: "stale" } : report("bad_response");
  if (res.status === 403) {
    if (body?.outcome === "broker_off") return { kind: "broker_off" };
    if (body?.error === APPROVAL_WEB_SESSION_REQUIRED) return SIGNED_OUT;
    return report("forbidden");
  }
  return parseSettled(body) ?? report("bad_response");
}

/** Where an Owner signs in again: the login form checks `redirectTo` and brings them back to this request, in its current state. */
export function approvalSignInPath(approvalId: string): string {
  return `/login?redirectTo=${encodeURIComponent(`/dashboard/approvals/${approvalId}`)}`;
}

/** Send one decision. Never throws, and answers within `SESSION_REFRESH_TIMEOUT_MS` plus `APPROVAL_DECIDE_TIMEOUT_MS`. */
export async function sendApprovalDecision(req: ApprovalDecideRequest): Promise<ApprovalDecideResult> {
  const session = await ensureWebSession();
  if (session === "fault") report("refresh_failed");
  if (session !== "usable") return SIGNED_OUT;

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), APPROVAL_DECIDE_TIMEOUT_MS);
  try {
    const res = await fetch(`/api/approvals/${encodeURIComponent(req.approvalId)}/decide`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        decision: req.decision,
        // Absent fields are not sent: `JSON.stringify` leaves out `undefined`.
        shownActionSha256: req.shownActionSha256,
        uiSurface: req.uiSurface,
      }),
      signal: controller.signal,
      // A request that has started survives the tab closing.
      keepalive: true,
    });
    return await readAnswer(res);
  } catch (err) {
    if (controller.signal.aborted) return report("timeout");
    // A body that is not JSON throws a SyntaxError; everything else is the network.
    return report(err instanceof Error && err.name === "SyntaxError" ? "bad_response" : "network");
  } finally {
    clearTimeout(timer);
  }
}
