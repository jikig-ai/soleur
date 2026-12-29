import { validateOrigin } from "@/lib/auth/validate-origin";
import {
  reportSilentFallback,
  warnSilentFallback,
} from "@/server/observability";
import {
  APPLY_CONTRACT,
  extractSafeErrorCode,
  getApplyExtraOrigins,
  handleApplyPost,
  redirect303,
  shouldEmitOriginRejectWarn,
} from "./apply";

// Cross-origin Beta Tester application intake (Segment B, #13980, ADR-345).
// Exports ONLY HTTP method handlers per cq-nextjs-route-files-http-only-exports.
// Every outcome is a 303 redirect — never JSON and never 403 (plain HTML forms
// cannot recover from a JSON error body).

export async function POST(req: Request): Promise<Response> {
  const { valid, origin } = validateOrigin(req, getApplyExtraOrigins());
  // Browser-only cross-origin form: reject requests with no Origin/Referer,
  // "null" Origin, or foreign Origin/Referer with a 303 redirect (never
  // rejectCsrf, which answers 403 JSON). Per-IP throttle on the Sentry warning
  // prevents unauthenticated origin-flood quota exhaustion.
  if (!valid || !origin || origin.toLowerCase() === "null") {
    if (shouldEmitOriginRejectWarn(req)) {
      warnSilentFallback(new Error("apply origin rejected"), {
        feature: "beta-apply",
        op: "origin",
        extra: { reason: "origin" },
      });
    }
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  try {
    return await handleApplyPost(req);
  } catch (err) {
    const code = extractSafeErrorCode(err, "handler_throw");
    // Pass `null` per #8629 so pino's mirrorToSentry does not strip feature/op tags.
    reportSilentFallback(null, {
      feature: "beta-apply",
      op: "handler",
      message: `apply handler unexpected error: ${code}`,
      extra: { code },
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }
}
