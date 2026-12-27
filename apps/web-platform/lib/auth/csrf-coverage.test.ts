import { describe, it, expect } from "vitest";
import { readFileSync, readdirSync, statSync } from "fs";
import { resolve, join } from "path";

/**
 * Negative-space test: every POST route handler in app/api/ must either
 * call validateOrigin or be in the explicit exemption list.
 *
 * Per institutional learning: enumerate the full attack surface when fixing
 * security boundaries. This test prevents new POST routes from being added
 * without CSRF protection.
 */

const EXEMPT_ROUTES = new Set([
  // Stripe webhook uses signature verification, not cookies
  "app/api/webhooks/stripe/route.ts",
  // PR-H (#3244) — GitHub App webhook uses X-Hub-Signature-256 HMAC
  // verification (constant-time timingSafeEqual), not cookies. Routes
  // called by GitHub.com (no browser session). See ADR-034.
  "app/api/webhooks/github/route.ts",
  // ADR-350 — customer GitHub App webhook uses its own X-Hub-Signature-256
  // HMAC secret (constant-time timingSafeEqual), not cookies. Called by
  // GitHub.com with no browser session; no cross-App secret fallback.
  "app/api/webhooks/github-customer/route.ts",
  // PR-H (#3244) — KB-drift ingest is called by the nightly GH Actions
  // cron job ONLY, authenticated via HMAC-SHA256 against
  // KB_DRIFT_INGEST_SIGNING_KEY. No cookies; not browser-reachable.
  "app/api/internal/kb-drift-ingest/route.ts",
  // #4734 — on-demand cron trigger is an internal operator/agent route
  // authenticated via a fail-closed Bearer shared secret
  // (INNGEST_MANUAL_TRIGGER_SECRET, length-guarded timingSafeEqual). No
  // cookies / no browser session, so origin-validation CSRF does not apply —
  // the secret is the trust boundary. Same class as kb-drift-ingest above.
  "app/api/internal/trigger-cron/route.ts",
  // Schedule-reminder emit route — internal operator/agent route authenticated
  // via the same fail-closed Bearer shared secret as trigger-cron
  // (INNGEST_MANUAL_TRIGGER_SECRET, length-guarded timingSafeEqual). No cookies /
  // no browser session, so origin-validation CSRF does not apply — the secret is
  // the trust boundary. Same class as trigger-cron / kb-drift-ingest above.
  "app/api/internal/schedule-reminder/route.ts",
  // #8880 — cohort-tag write route is an internal operator/agent route
  // authenticated via the same fail-closed Bearer shared secret as
  // trigger-cron / schedule-reminder (INNGEST_MANUAL_TRIGGER_SECRET,
  // length-guarded timingSafeEqual). No cookies / no browser session, so
  // origin-validation CSRF does not apply — the secret is the trust boundary.
  // Same class as the internal routes above.
  "app/api/internal/cohort/route.ts",
  // Counts-only HOME census (#10455): internal operator route authenticated via the same
  // fail-closed Bearer shared secret as trigger-cron (header only, never a cookie or query
  // string). No cookies / no browser session, so origin-validation CSRF does not apply — the
  // secret is the trust boundary. Removed with the route after its sunset (#11714).
  "app/api/internal/home-census/route.ts",
  // #9545 — egress audit rollup ingest is called by Vector on the same host ONLY,
  // authenticated via a bearer token (current + previous, constant-time compare) plus a
  // loopback-Host check that rejects any forwarded request. No cookies / no browser
  // session, so origin-validation CSRF does not apply — the token is the trust boundary.
  // Same class as the internal routes above.
  "app/api/internal/egress-audit-ingest/route.ts",
  // #14404 (W41) — hosted OpenCode telemetry synthetic heartbeat writer is an internal
  // dead-man cron route authenticated via a fail-closed Bearer shared secret
  // (OPENCODE_TELEMETRY_SYNTHETIC_TOKEN, constant-time compare). No cookies / no browser
  // session, so origin-validation CSRF does not apply — the token is the trust boundary.
  // Same class as trigger-cron / kb-drift-ingest / egress-audit-ingest above.
  "app/api/internal/opencode-telemetry-synthetic/route.ts",
  // #5103 — Resend Inbound email webhook uses svix signature verification
  // (resend.webhooks.verify → standardwebhooks constant-time HMAC + ±5-min
  // timestamp tolerance), not cookies. Called by Resend's servers (no browser
  // session). Same class as the stripe/github webhook routes above. See ADR-055.
  "app/api/webhooks/resend-inbound/route.ts",
]);

describe("CSRF coverage", () => {
  it("every state-mutating route either uses validateOrigin or is explicitly exempt", () => {
    const appDir = resolve(__dirname, "../../app/api");
    const routeFiles = findRouteFiles(appDir);

    const unprotected: string[] = [];
    const mutatingMethodRe = /export\s+(async\s+)?function\s+(POST|DELETE|PUT|PATCH)/;

    for (const filePath of routeFiles) {
      const content = readFileSync(filePath, "utf-8");
      const match = content.match(mutatingMethodRe);
      if (!match) continue;

      const relativePath = filePath
        .split("/apps/web-platform/")[1];

      if (EXEMPT_ROUTES.has(relativePath)) continue;

      // CSRF protection is satisfied either by an inline validateOrigin call
      // OR by proven delegation to the KB helper (scoped to kb routes).
      // "Proven" means the helper must be invoked AND its {ok: false} result
      // must trigger an early return — substring presence alone is too weak
      // (would accept dead imports). See #2245.
      const hasInline = content.includes("validateOrigin");
      const isKbRoute = relativePath.startsWith("app/api/kb/");
      const invokesKbHelper =
        /const\s+\w+\s*=\s*await\s+authenticateAndResolveKbPath\s*\(/.test(
          content,
        );
      const checksKbHelperResult =
        /if\s*\(\s*!\s*\w+\.ok\s*\)\s*return\s+\w+\.response/.test(content);
      const delegatesToKbHelper = isKbRoute && invokesKbHelper && checksKbHelperResult;

      if (!hasInline && !delegatesToKbHelper) {
        unprotected.push(`${relativePath} (${match[2]})`);
      }
    }

    expect(
      unprotected,
      `State-mutating routes missing validateOrigin (add protection or add to EXEMPT_ROUTES with justification): ${unprotected.join(", ")}`,
    ).toEqual([]);
  });
});

function findRouteFiles(dir: string): string[] {
  const results: string[] = [];

  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry);
    const stat = statSync(full);
    if (stat.isDirectory()) {
      results.push(...findRouteFiles(full));
    } else if (entry === "route.ts") {
      results.push(full);
    }
  }

  return results;
}
