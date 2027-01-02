import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { boundedAuthGetSession, type VerifiedUser } from "@/server/request-auth";
import { withUserRateLimit } from "@/server/with-user-rate-limit";
import { APPROVAL_DECISIONS, ApprovalBrokerOffError, ApprovalVendUnshownError, decideApproval, type ApprovalDecision } from "@/server/approval/decide";
import { decideTargetReader, resolveVendGate } from "@/server/approval/vend-gate";
import { ApprovalServiceError } from "@/server/approval/service";
import { toApprovalRpcClient } from "@/server/approval/rpc-client";
import { isUuid } from "@/lib/is-uuid";
import { APPROVAL_SHA256_HEX_RE, APPROVAL_WEB_SESSION_REQUIRED } from "@/lib/approval-wire";
import { logApprovalMarker, reportApprovalOp } from "@/server/approval/ops";
import { wakeWaiter } from "@/server/approval/waiters";
import { classifyAccessToken } from "@/lib/session-claims";

/**
 * POST /api/approvals/[id]/decide — the Owner's decision, from the away-user landing page (#4672) and the chat card (#14596).
 *
 * Auth posture (cookie session, so NOT a PUBLIC_PATHS entry): CSRF origin check, then `withUserRateLimit` (401 when
 * unauthenticated), then the decision runs on the USER-CONTEXT client. The actor is `auth.uid()` inside
 * `decide_approval`; there is no user field in the body and the service client is never used here (it has no
 * `auth.uid()`, the RPC would refuse it, and an Owner check made with it would be meaningless).
 *
 * Responses: 200 { outcome, approval } · 400 malformed id, decision or shown hash · 401 (wrapper) · 403 CSRF · 404 not
 * found OR not an Owner (the RPC raises one error for both, so the response is not an existence oracle) · 409
 * { outcome: "stale" } a credential vend approve without the hash of the current request (AP409, mig 198; nothing
 * recorded) · 403 { outcome: "broker_off" } a credential vend approve while the credential broker is off (or its flag could
 * not be read) for the row's workspace (#11637 PR-3b2, AC-B16; refused before the RPC, nothing recorded) · 403
 * { error: "web_session_required" } the database refused and the session is a short runtime one, which the browser refreshes before it sends: sign in again (#14596) · 429
 * (wrapper) · 500. The body's optional `shownActionSha256` is the `action_sha256` of the vend or merge row the page
 * rendered (echoed, never recomputed); a decision on any other tool sends none.
 * `approval` carries ids, status and timestamps only: never the action text.
 *
 * The session is read once and only classed (`lib/session-claims.ts`) for the decided marker and the typed 403. This route asks for no
 * refresh, but reading a session whose token has expired or is about to can refresh it. `uiSurface` comes from the browser and can be forged: it is logged as `ui_surface`, it authorises nothing.
 *
 * Thin HTTP-only export (cq-nextjs-route-files-http-only-exports). After a recorded decision it wakes the agent that waits in
 * this process (`server/approval/waiters.ts`, one registry for both bundles). When the agent waits on the other host, its own
 * poll sees the row within one interval.
 */

export const dynamic = "force-dynamic";

async function decideHandler(req: Request, user: VerifiedUser): Promise<Response> {
  // Path shape: /api/approvals/<id>/decide (withUserRateLimit does not thread Next's dynamic params).
  const id = new URL(req.url).pathname.split("/").filter(Boolean).at(-2) ?? "";
  if (!isUuid(id)) return NextResponse.json({ error: "Invalid id" }, { status: 400 });

  const body = (await req.json().catch(() => null)) as { decision?: unknown; shownActionSha256?: unknown; uiSurface?: unknown } | null;
  const decision = body?.decision;
  if (typeof decision !== "string" || !(APPROVAL_DECISIONS as readonly string[]).includes(decision)) {
    return NextResponse.json({ error: "Invalid decision" }, { status: 400 });
  }
  const shown = body?.shownActionSha256;
  if (shown !== undefined && (typeof shown !== "string" || !APPROVAL_SHA256_HEX_RE.test(shown))) {
    return NextResponse.json({ error: "Invalid shown hash" }, { status: 400 });
  }

  let session = classifyAccessToken(null);
  try {
    const supabase = await createClient();
    session = classifyAccessToken((await boundedAuthGetSession<{ access_token?: string }>(supabase))?.session?.access_token);
    const result = await decideApproval(
      toApprovalRpcClient(supabase),
      {
        id,
        decision: decision as ApprovalDecision,
        shownActionSha256: shown,
      },
      // AC-B16: the pre-read runs on the RAW user-context client (RLS), never the narrowed RPC client or the service client.
      { readTarget: decideTargetReader(supabase), vendGate: resolveVendGate },
    );
    const row = result.approval;
    logApprovalMarker("SOLEUR_APPROVAL_DECIDED", {
      approval_id: row.id,
      tool: row.tool_name,
      conversation_id: row.conversation_id,
      decision,
      outcome: result.outcome,
      status: row.status,
      path: "http",
      ui_surface: body?.uiSurface === "chat" ? "chat" : "unspecified",
      audience: session.audience,
      sign_in: session.signIn,
    });
    // A hint that causes one database read, and only for a status the database holds.
    if (row.status !== "pending") wakeWaiter(row.id, row.status);
    return NextResponse.json({
      outcome: result.outcome,
      approval: {
        id: row.id,
        status: row.status,
        expires_at: row.expires_at,
        created_at: row.created_at,
        decided_at: row.decided_at,
        decided_by: row.decided_by,
      },
    });
  } catch (err) {
    // AC-B16: the credential broker is off for the row's workspace; refused before the RPC, nothing recorded, no marker.
    // The page shows the broker alert and keeps Deny. A failed flag read is reported (ids only).
    if (err instanceof ApprovalBrokerOffError) {
      if (err.readFailed) reportApprovalOp("vendFlagReadFailed", null, { approvalId: id, userId: user.id });
      return NextResponse.json({ outcome: "broker_off" }, { status: 403 });
    }
    // AP409: the page did not show the current credential vend request; nothing was recorded. The page reloads.
    if (err instanceof ApprovalVendUnshownError) {
      reportApprovalOp("vendUnshown", err, { approvalId: id, userId: user.id });
      return NextResponse.json({ outcome: "stale" }, { status: 409 });
    }
    // 42501: a missing row, a non-owner and a call the database refused get the same response. Reported as a refusal (ids and
    // the closed `refusal` tag only), not a fault. A short runtime session is told apart, so its Owner is asked to sign in again
    // instead of reading "Not found"; that answer depends on the session alone and says nothing about the request.
    if (err instanceof ApprovalServiceError && err.code === "42501") {
      reportApprovalOp("decideRefused", err, {
        approvalId: id,
        userId: user.id,
        tags: { surface: "http", ...(err.refusal ? { refusal: err.refusal } : {}) },
      });
      if (session.audience === "runtime") return NextResponse.json({ error: APPROVAL_WEB_SESSION_REQUIRED }, { status: 403 });
      return NextResponse.json({ error: "Not found" }, { status: 404 });
    }
    reportApprovalOp("decideFailed", err, { approvalId: id, userId: user.id, tags: { surface: "http" } });
    return NextResponse.json({ error: "Internal error" }, { status: 500 });
  }
}

const rateLimited = withUserRateLimit(decideHandler, { perMinute: 30, feature: "approvals.decide" });

export async function POST(request: Request): Promise<Response> {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/approvals/[id]/decide", origin);
  return rateLimited(request);
}
