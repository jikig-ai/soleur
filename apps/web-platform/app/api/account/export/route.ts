// POST /api/account/export — admit a verified request and return its receipt.

import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isUuid } from "@/lib/is-uuid";
import { createClient } from "@/lib/supabase/server";
import { extractClientIpFromHeaders } from "@/server/rate-limiter";
import { DsarAdmissionRateLimited, getActiveSessionId, ReauthEventInvalid } from "@/server/dsar-reauth";
import { enqueueExport } from "@/server/dsar-export";
import { reportSilentFallback } from "@/server/observability";

async function requestProofId(request: Request): Promise<string> {
  const header = request.headers.get("x-reauth-event");
  const body = header ? null : await request.json().catch(() => null) as { reauth_event_id?: unknown } | null;
  const id = header ?? body?.reauth_event_id;
  if (!isUuid(id)) throw new ReauthEventInvalid("not_found");
  return id;
}

export async function POST(request: Request) {
  const { valid, origin } = validateOrigin(request);
  if (!valid) return rejectCsrf("api/account/export", origin);

  try {
    const { userId, sessionId } = await getActiveSessionId(await createClient());
    const { jobId, acknowledgedAt } = await enqueueExport({
      userId,
      workspaceId: userId,
      sessionId,
      reauthEventId: await requestProofId(request),
      requesterIp: extractClientIpFromHeaders(request.headers),
      userAgent: request.headers.get("user-agent") ?? "",
    });
    return NextResponse.json({ job_id: jobId, acknowledged_at: acknowledgedAt }, { status: 202 });
  } catch (err) {
    if (err instanceof ReauthEventInvalid) {
      return NextResponse.json(
        { error: "Step-up reauthentication required", reason: err.reason },
        { status: err.reason === "session_mismatch" ? 403 : 401 },
      );
    }
    if (err instanceof DsarAdmissionRateLimited) {
      return NextResponse.json({ error: "Too many requests. Please wait before trying again." }, { status: 429 });
    }
    reportSilentFallback(new Error("DSAR admission failed"), { feature: "dsar", op: "request-admission" });
    return NextResponse.json({ error: "Failed to enqueue export. Please try again." }, { status: 500 });
  }
}
