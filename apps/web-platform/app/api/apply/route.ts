import { validateOrigin } from "@/lib/auth/validate-origin";
import { warnSilentFallback } from "@/server/observability";
import {
  APPLY_CONTRACT,
  getApplyExtraOrigins,
  handleApplyPost,
  redirect303,
} from "./apply";

// Cross-origin Beta Tester application intake (Segment B, #13980, ADR-345).
// Exports ONLY HTTP method handlers per cq-nextjs-route-files-http-only-exports.
// Every outcome is a 303 redirect — never JSON and never 403 (plain HTML forms
// cannot recover from a JSON error body).

export async function POST(req: Request): Promise<Response> {
  const { valid, origin } = validateOrigin(req, getApplyExtraOrigins());
  // Browser-only cross-origin form: reject missing, null, or foreign Origin
  // with a 303 redirect (never rejectCsrf, which answers 403 JSON).
  if (!valid || !origin || origin.toLowerCase() === "null") {
    warnSilentFallback(new Error("apply origin rejected"), {
      feature: "beta-apply",
      op: "origin",
      extra: { reason: "origin" },
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }

  try {
    return await handleApplyPost(req);
  } catch {
    warnSilentFallback(new Error("apply handler unexpected error"), {
      feature: "beta-apply",
      op: "handler",
    });
    return redirect303(APPLY_CONTRACT.redirects.error);
  }
}
