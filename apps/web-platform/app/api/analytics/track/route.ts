import { NextResponse } from "next/server";
import { createChildLogger } from "@/server/logger";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { extractClientIpFromHeaders } from "@/server/rate-limiter";
import {
  analyticsTrackThrottle,
  connectFunnelGlobalLogThrottle,
  connectFunnelLogThrottle,
} from "./throttle";
import { resolveConnectFunnelStage } from "@/lib/connect-funnel";
import { sanitizeProps, sanitizeForLog } from "./sanitize";

// Same-origin-checked, per-IP rate-limited Plausible forwarder. No session
// required — browser-only callers on allowlisted Origins (null Origin is
// rejected with 403). Props are allowlisted in ./sanitize.ts to keep PII out
// of third-party telemetry.
//
// HTTP caller contract (mirrors the JSDoc on lib/analytics-client.ts#track):
//
// - POST JSON body: `{ goal: string (≤120 chars), props?: Record<string, unknown> }`.
// - The only allowlisted `props` key today is `path`. All others are dropped;
//   when no allowlisted props remain, the `props` key is omitted from the
//   Plausible payload so prop-free goals never trigger Plausible Growth 402.
// - Callers MUST pass a NORMALIZED `path` — dynamic segments replaced with
//   stable placeholders (Next.js-style): `/users/[uid]/settings`, NOT
//   `/users/alice@example.com/settings`.
// - The server enforces defense-in-depth: emails, UUIDs, and 6+ digit runs
//   in `path` are replaced with fixed sentinels `[email]`, `[uuid]`, `[id]`
//   before forwarding. The scrubber is a safety net, not the happy path.
// - Allowlisted connect-funnel goals (`connect.funnel.{apply,install,refusal,abandonment}`)
//   also emit a PII-free `log.warn({ event: "connect_funnel", stage })` marker
//   (level 40 -> Vector -> Better Stack) before the `PLAUSIBLE_SITE_ID` skip,
//   gated by a 15/min/IP + 300/min global warn throttle (always returns 204).
// - Response is 204 on success (forwarded), 204 on graceful skip (missing
//   PLAUSIBLE_SITE_ID, 402 from Plausible), 400 on malformed body, 403 on
//   rejected/missing origin, 429 on per-IP rate limit.

const log = createChildLogger("analytics-track");

const MAX_GOAL_LEN = 120;
const MAX_PROP_KEYS = 20;
const MAX_ERR_LOG_LEN = 500;

interface TrackBody {
  goal: string;
  props?: Record<string, unknown>;
}

function isTrackBody(v: unknown): v is TrackBody {
  if (!v || typeof v !== "object") return false;
  const g = (v as { goal?: unknown }).goal;
  if (typeof g !== "string" || g.length === 0 || g.length > MAX_GOAL_LEN) {
    return false;
  }
  const p = (v as { props?: unknown }).props;
  if (p !== undefined) {
    if (typeof p !== "object" || p === null || Array.isArray(p)) return false;
    if (Object.keys(p as Record<string, unknown>).length > MAX_PROP_KEYS) {
      return false;
    }
  }
  return true;
}

export async function POST(req: Request): Promise<Response> {
  const { valid, origin } = validateOrigin(req);
  // Browser-only: reject null Origin (validateOrigin otherwise allows it for
  // non-browser clients, but analytics from non-browsers should emit directly).
  if (!valid || !origin) {
    return rejectCsrf("/api/analytics/track", origin);
  }

  // cf-connecting-ip first; XFF is spoofable when traffic bypasses Cloudflare.
  const ip = extractClientIpFromHeaders(req.headers);
  if (!analyticsTrackThrottle.isAllowed(ip)) {
    return NextResponse.json(
      { error: "rate_limited" },
      { status: 429, headers: { "Retry-After": "60" } },
    );
  }

  let parsed: unknown;
  try {
    parsed = await req.json();
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400 });
  }
  if (!isTrackBody(parsed)) {
    return NextResponse.json({ error: "invalid_body" }, { status: 400 });
  }

  const funnelStage = resolveConnectFunnelStage(parsed.goal);
  if (
    funnelStage !== null &&
    connectFunnelLogThrottle.isAllowed(ip) &&
    connectFunnelGlobalLogThrottle.isAllowed("global")
  ) {
    // Emit at warn (level 40) so Vector's app_container_warn_filter ships
    // aggregate funnel transitions to Better Stack Logs without SSH or
    // vector.toml edits, and without Sentry exceptions. Strictly 2 keys —
    // zero PII, IP, userId, repo, or installation identifiers.
    log.warn(
      { event: "connect_funnel", stage: funnelStage },
      "connect-funnel event",
    );
  }

  const siteId = process.env.PLAUSIBLE_SITE_ID;
  const eventsUrl = process.env.PLAUSIBLE_EVENTS_URL ?? "https://plausible.io/api/event";
  if (!siteId) {
    // Graceful skip — analytics must never block UX.
    return new NextResponse(null, { status: 204 });
  }

  const { clean: safeProps, dropped, scrubbed } = sanitizeProps(parsed.props);
  if (dropped.length > 0) {
    log.debug({ dropped }, "analytics.track dropped non-allowlisted props");
  }
  if (scrubbed.length > 0) {
    // Pattern names only — never the raw or scrubbed value. Operator signal
    // that a caller is sending unnormalized paths (see lib/analytics-client.ts
    // JSDoc for the caller contract). Not mirrored to Sentry: intentional
    // transformation, not silent fallback (cq-silent-fallback-must-mirror-to-sentry).
    log.debug({ scrubbed }, "analytics.track scrubbed PII from path");
  }

  const payload = {
    name: parsed.goal,
    domain: siteId,
    url: origin ?? "",
    ...(Object.keys(safeProps).length > 0 ? { props: safeProps } : {}),
  };

  try {
    const res = await fetch(eventsUrl, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "user-agent": req.headers.get("user-agent") ?? "soleur-analytics/1.0",
        // Forward the trusted IP so Plausible geo-IP sees the real client.
        "x-forwarded-for": ip,
      },
      body: JSON.stringify(payload),
    });

    if (res.status === 402) {
      // Learning 2026-03-30: free plans reject custom props with 402. Treat
      // as graceful skip so the client never sees the error.
      log.warn(
        { goal: sanitizeForLog(parsed.goal) },
        "Plausible returned 402 — plan quota exhausted",
      );
      return new NextResponse(null, { status: 204 });
    }

    // Body intentionally not drained — undici releases the socket when
    // the Response is GC'd. Historical drain (removed #2387 7E) was
    // defensive against a parsing concern, not a socket-leak one.
    void res;
  } catch (err) {
    log.warn(
      {
        err: sanitizeForLog(String(err).slice(0, MAX_ERR_LOG_LEN)),
        goal: sanitizeForLog(parsed.goal),
      },
      "Plausible forward failed",
    );
  }

  return new NextResponse(null, { status: 204 });
}

export async function GET(): Promise<Response> {
  return NextResponse.json({ error: "method_not_allowed" }, { status: 405 });
}
