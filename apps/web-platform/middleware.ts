// live-verify gate exercise: deliberate no-op to trigger the report-only
// post-deploy harness (this file matches scripts/live-verify/trigger-paths.txt
// `^apps/web-platform/middleware\.ts`, re-homed by PR #5488). No behavior change;
// report-only cannot block deploy. Re-armed to validate the start_session-ack
// fix (PR #5573) — confirm the harness now reaches PASS rather than session-rejected.
import { createServerClient, type CookieOptions } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { TC_VERSION } from "@/lib/legal/tc-version";
import { buildCspHeader } from "@/lib/csp";
import { resolveOrigin } from "@/lib/auth/resolve-origin";
import { isSessionFault } from "@/lib/auth/revocation-bounce";
import { PUBLIC_PATHS, TC_EXEMPT_PATHS } from "@/lib/routes";
import { safeReturnTo } from "@/lib/safe-return-to";
// Edge middleware cannot import `@/server/observability` (pulls `node:crypto`
// + `pino`, breaks edge bundle). Use the lib/ edge-safe variant instead;
// see `lib/auth/validate-origin.ts:3-7` for the documented constraint.
import { reportEdgeSilentFallback } from "@/lib/observability-edge";
import { LRUCache } from "@/lib/feature-flags/lru-cache";

// Positive-only verdict caches (Phase 1, plan §Guard Contract Guard 2).
// TTL-bounded allow-verdicts ONLY — deny/redirect outcomes (revoked === true,
// tc mismatch, unpaid, any error) are never stored, so every fail-closed
// branch keeps per-request freshness. Expiry is absolute (write-anchored —
// LRUCache does not refresh TTL on read), so an entry lives ≤ TTL in isolate
// RAM regardless of hit rate and is gone on restart — no persistence
// substrate (plan §Encryption Posture plaintext-exception). Single-process
// Hetzner deployment = one middleware isolate, so the caches are coherent.
const MW_VERDICT_TTL_MS = 30_000;
// Capacity cap: 2000 entries bounds RAM per cache (~O(100) bytes/entry ⇒
// <1 MB); past that, oldest allow-verdicts evict early → extra RPCs, never a
// correctness issue (a miss re-queries).
const MW_VERDICT_CACHE_MAX = 2_000;
const revocationOkCache = new LRUCache<string, true>(MW_VERDICT_CACHE_MAX, MW_VERDICT_TTL_MS);

// Bounds on every remote Supabase leg (#8978 residual cold tiers): the
// post-merge probe measured 20–38 s stalls on individual PostgREST/auth
// calls — a stalled upstream must degrade onto an EXISTING verdict arm,
// never hang the document. postgrest-js resolves an abort as
// `{ error: { hint: "Request was aborted (timeout or manual cancellation)" } }`
// (PostgrestBuilder then-catch, !shouldThrowOnError) — no rejection — so the
// existing error arms (revocation grace / tcError fail-closed / identity
// degrade) absorb the timeout with no new verdict semantics. 10 s clears
// the largest observed legit cold miss (6.9 s, probe cold-5) with ~45%
// headroom — the T&C select's timeout lands on a user-visible
// db_unavailable bounce, so it must not abort slow-but-completing reads —
// while still capping the 26–30 s stall class; 10 s likewise bounds the
// auth-server RTT (2.6–4.9 s recurring).
// Read lazily (per call) so a test can pin a short bound via env stub; the
// literal `||` keeps 0/absent on the default.
const mwRpcTimeoutMs = () =>
  Math.max(Number(process.env.SOLEUR_MW_RPC_TIMEOUT_MS) || 10_000, 1);
const mwAuthTimeoutMs = () =>
  Math.max(Number(process.env.SOLEUR_MW_AUTH_TIMEOUT_MS) || 10_000, 1);

// In-flight dedup for revocation misses (#8978): concurrent requests on the
// same `${sub}:${iat}` cold cache were each issuing their own RPC — the
// mount fan-out amplified one cold upstream stall N-fold. Sharing the
// PROMISE shares work, never verdicts: positive-only cache rules unchanged.
const revocationInFlight = new Map<string, Promise<RevocationOutcome>>();

// Bounded fail-open (PR #9034 data-integrity review): grace outcomes are
// never verdict-cached, so a SUSTAINED upstream outage would land every
// request on grace forever — a member revoked mid-session keeps access
// indefinitely while the `revoked` verdict can't land. A per-sub strike
// counter caps the window: consecutive grace outcomes escalate to
// fail-closed (a /login bounce that PRESERVES the session — deny access
// temporarily, never destroy credentials during an outage). Keyed on
// `sub`, not `${sub}:${iat}` — a rotated session must not reset the
// strikes that bound its own risk. An `ok` outcome resets. 8× the verdict
// TTL keeps strikes alive across a request-sparse outage without
// accumulating stale counts after recovery.
const MW_GRACE_STRIKE_LIMIT = 20;
const revocationGraceStrikes = new LRUCache<string, number>(
  MW_VERDICT_CACHE_MAX,
  MW_VERDICT_TTL_MS * 8,
);

// postgrest-js settles an abort as an error OBJECT (never a rejection):
// { message: "<Name>: <msg>", hint: "Request was aborted …", code: "" }.
// gotrue/Promise.race surfaces land as DOMException name "TimeoutError".
function isAbortShapedError(err: unknown): boolean {
  if (typeof err !== "object" || err === null) return false;
  const e = err as { message?: unknown; hint?: unknown; name?: unknown };
  if (typeof e.hint === "string" && e.hint.includes("aborted")) return true;
  if (e.name === "TimeoutError" || e.name === "AbortError") return true;
  return (
    typeof e.message === "string" && /^(TimeoutError|AbortError)\b/.test(e.message)
  );
}
const tcRowCache = new LRUCache<
  string,
  { tc_accepted_version: string | null; subscription_status: string | null }
>(MW_VERDICT_CACHE_MAX, MW_VERDICT_TTL_MS);

// Settled outcome of the revocation leg, which launches concurrently with
// getUser(). The leg's promise chain ends in an armed .catch so it resolves
// to one of these values and NEVER rejects — a redirecting path may leave it
// un-awaited without producing an unhandled rejection.
type RevocationOutcome =
  | { kind: "hit" } // positive-only verdict cache preempted the RPC
  | { kind: "ok"; cacheKey: string | null } // RPC: revoked === false
  | { kind: "revoked"; reason: string } // fail-CLOSED bounce
  | { kind: "grace"; error: unknown } // transient RPC error / throw
  | { kind: "skipped" }; // no token / decode hiccup / missing iat

// Inline JWT-payload decoder (edge-safe). The canonical decoder lives at
// `lib/supabase/tenant.ts:decodeJwtPayloadUnsafe` but tenant.ts transitively
// imports `@/server/observability` (pino), which is incompatible with the
// edge runtime. Per #4307 plan §2.1 (C2 + K-P0-1): inline the decoder
// rather than refactor tenant.ts to extract a shared edge-safe module.
// Throws a plain `Error` so the call site (revocation gate below) can
// route it through `reportEdgeSilentFallback` + 401 — no shared
// RuntimeAuthError class on the edge.
function decodeJwtPayloadEdgeSafe(jwt: string): Record<string, unknown> {
  const parts = jwt.split(".");
  if (parts.length !== 3) {
    throw new Error("malformed_jwt: expected 3 segments");
  }
  const padded =
    parts[1].replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - (parts[1].length % 4)) % 4);
  try {
    const json = atob(padded);
    return JSON.parse(json);
  } catch {
    throw new Error("malformed_jwt: payload not JSON");
  }
}

// `clearSessionAndRedirect`: helper for the #4307 revocation gate. Clears
// every `sb-*` cookie on BOTH Domain shapes (Domain-less AND
// `Domain=NEXT_PUBLIC_COOKIE_DOMAIN` — F8 in plan-review) so a Domain-
// scoped Supabase cookie can't survive the Domain-less clear as a phantom.
// Sets `Cache-Control: no-store` so a downstream cache (Vercel edge cache
// or operator-side proxy) cannot serve the redirect target with cookies
// still attached.
function clearSessionAndRedirect(
  request: NextRequest,
  cspValue: string,
  pathname: string,
  searchParams: URLSearchParams,
): NextResponse {
  const url = request.nextUrl.clone();
  url.pathname = pathname;
  url.search = searchParams.toString();
  const response = NextResponse.redirect(url, { status: 302 });
  response.headers.set("Content-Security-Policy", cspValue);
  response.headers.set("Cache-Control", "no-store, no-cache, must-revalidate");
  response.headers.set("Pragma", "no-cache");
  const cookieDomain = process.env.NEXT_PUBLIC_COOKIE_DOMAIN;
  // Append Set-Cookie headers directly. `response.cookies.set(name, ...)`
  // dedupes by name and would clobber the Domain-less clear with the
  // Domain= clear; we need BOTH on the wire so a Supabase-set cookie with
  // either Domain shape gets killed (F8).
  for (const cookie of request.cookies.getAll()) {
    if (cookie.name.startsWith("sb-")) {
      response.headers.append(
        "Set-Cookie",
        `${cookie.name}=; Max-Age=0; Path=/`,
      );
      if (cookieDomain) {
        response.headers.append(
          "Set-Cookie",
          `${cookie.name}=; Max-Age=0; Path=/; Domain=${cookieDomain}`,
        );
      }
    }
  }
  return response;
}

function withCspHeaders(response: NextResponse, cspValue: string): NextResponse {
  response.headers.set("Content-Security-Policy", cspValue);
  return response;
}

// GAP G (ADR-067 staleTimes amendment): `Sec-Fetch-Dest` values that carry
// cacheable NON-document payloads (RSC/API fetches send `empty`; sub-resources
// send `script`/`style`/`image`/…). Everything else — a real `document` nav OR
// an ABSENT header (legacy Safari < 16.4) — is treated as a document and gets
// `no-store` (fail-closed). Module-scoped so it is allocated once, not per request.
const NON_DOCUMENT_DESTS = new Set([
  "empty",
  "script",
  "style",
  "image",
  "font",
  "audio",
  "video",
  "object",
  "embed",
  "manifest",
  "worker",
  "sharedworker",
]);

// #4672 — the away-user approval landing path (/dashboard/approvals/<uuid>), the one dashboard path whose signed-out
// redirect carries a return target.
const APPROVAL_LANDING_PATH_RE = /^\/dashboard\/approvals\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const AUTH_FAULT_REPORT_INTERVAL_MS = 60_000;
// By status: a made-up cookie counts as a fault with status 0, and must not hide a 429 or a 5xx. The keys are few.
const lastAuthFaultReport = new Map<number | undefined, number>();

export async function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;

  // Strip any client-forged verified-identity header BEFORE any response —
  // including the /health early return below — so no exit can forward an
  // attacker-supplied x-soleur-auth-user-id downstream (delete-once-at-
  // construction is the only ordering that covers all exits).
  const requestHeaders = new Headers(request.headers);
  requestHeaders.delete("x-soleur-auth-user-id");

  // Health check: no HTML rendered, CSP unnecessary
  if (pathname === "/health") {
    return NextResponse.next({ request: { headers: requestHeaders } });
  }

  // Generate per-request nonce for CSP
  const nonce = Buffer.from(crypto.randomUUID()).toString("base64");
  // Resolve client-facing host via the same validated fallback chain used by
  // the auth callback (resolveOrigin). This prevents CSP injection via spoofed
  // x-forwarded-host headers and eliminates duplication with resolve-origin.ts.
  const origin = resolveOrigin(
    request.headers.get("x-forwarded-host"),
    request.headers.get("x-forwarded-proto"),
    request.headers.get("host"),
  );
  const appHost = new URL(origin).host;
  // `/internal/github-app-init` POSTs the committed manifest JSON to
  // GitHub's App-create form (https://github.com/settings/apps/new) per
  // the manifest-flow design in #4115. Default `form-action 'self'`
  // CSP-blocks the POST. Narrow per-route extension keeps the
  // default-deny posture for every other route.
  const formActionExtra =
    pathname === "/internal/github-app-init"
      ? ["https://github.com"]
      : undefined;
  const cspValue = buildCspHeader({
    nonce,
    isDev: process.env.NODE_ENV === "development",
    supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL ?? "",
    appHost,
    formActionExtra,
  });

  // Set nonce and CSP on request headers for Next.js SSR nonce extraction.
  // SECURITY: x-nonce is a request-only header for server-side rendering.
  // Never render it into HTML output or expose it in API responses.
  // x-soleur-auth-user-id was already deleted above the /health return —
  // every NextResponse.next() snapshots requestHeaders downstream, so the
  // single construction-time delete covers all exits (plan §Sharp Edges).
  requestHeaders.set("x-nonce", nonce);
  requestHeaders.set("Content-Security-Policy", cspValue);

  // Allow public paths (exact match or sub-path only, not prefix collisions)
  if (PUBLIC_PATHS.some((p) => pathname === p || pathname.startsWith(p + "/"))) {
    return withCspHeaders(
      NextResponse.next({ request: { headers: requestHeaders } }),
      cspValue,
    );
  }

  let response = NextResponse.next({
    request: { headers: requestHeaders },
  });

  // Skip Supabase auth when env vars are missing in dev mode — allow
  // unauthenticated access so the dev server can boot without Doppler.
  // Only triggers for NODE_ENV=development (not test, where mocks provide the client).
  if (
    process.env.NODE_ENV === "development" &&
    (!process.env.NEXT_PUBLIC_SUPABASE_URL || !process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY)
  ) {
    console.warn(
      "[supabase] Middleware env vars missing — skipping auth. " +
        "Run with: doppler run -c dev -- npm run dev",
    );
    return withCspHeaders(response, cspValue);
  }

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookieOptions: {
        sameSite: "lax" as const, // SECURITY: blocks cross-site cookie transmission
        secure: process.env.NODE_ENV === "production", // SECURITY: HTTPS-only in production
        path: "/",
      },
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(
          cookiesToSet: {
            name: string;
            value: string;
            options: CookieOptions;
          }[],
        ) {
          cookiesToSet.forEach(({ name, value }) =>
            request.cookies.set(name, value),
          );
          // Propagate the rotated session into the forwarded snapshot:
          // requestHeaders was cloned BEFORE auth resolved, so without this
          // downstream cookies()/getSession() see the PRE-refresh token and
          // pay a second remote refresh (PR #8984 review — the expired-token
          // cold-session arm this header exists to accelerate).
          requestHeaders.set(
            "cookie",
            request.headers.get("cookie") ?? "",
          );
          response = NextResponse.next({
            request: { headers: requestHeaders },
          });
          cookiesToSet.forEach(({ name, value, options }) =>
            response.cookies.set(name, value, options),
          );
        },
      },
    },
  );

  // getSession() is a LOCAL cookie read on the warm path — hoisted BEFORE
  // getUser() so the revocation leg launches concurrently with the
  // auth-server round trip. It is retained ONLY to read the raw
  // access-token bytes for the local `iat`/`sub` decode; getUser() does not
  // expose the token string. This is NOT the redundant
  // getSession()-after-getUser() re-validation the @supabase/ssr docs warn
  // against (framework-docs §2.4) — it is a token-bytes read, not a second
  // auth round trip. (AC4: documented single getSession() call.)
  //
  // COLD-path caveat (arch review, PR #9034): on an EXPIRED token
  // `__loadSession()` performs a remote `/auth/v1/token` refresh inside
  // getSession() — an unbounded leg ahead of every bound below, exactly on
  // the idle-then-cold shape this PR attacks. Race it against the same
  // bound: a timeout yields `accessToken = undefined` → revocation leg
  // `skipped`, and getUser() still verifies inside its own race — the
  // pre-hoist behavior, not a hang. The raced loser may still finish its
  // refresh in the background; its cookie writes land via setAll only when
  // it wins before the check below.
  let _sessionTimer: ReturnType<typeof setTimeout> | undefined;
  const sessionOutcome = await Promise.race([
    supabase.auth
      .getSession()
      .then((r) => ({ kind: "ok" as const, data: r.data, error: r.error }))
      .catch((err) => ({ kind: "threw" as const, error: err as unknown })),
    new Promise<{ kind: "timeout" }>((resolve) => {
      _sessionTimer = setTimeout(
        () => resolve({ kind: "timeout" }),
        mwAuthTimeoutMs(),
      );
    }),
  ]);
  clearTimeout(_sessionTimer);
  const accessToken =
    sessionOutcome.kind === "ok"
      ? (sessionOutcome.data?.session?.access_token ?? undefined)
      : undefined;
  if (sessionOutcome.kind !== "ok") {
    // Named ops: every other bound in this file distinguishes its timeout
    // arm — a refresh stall inside getSession must surface as its own
    // signature, not silently degrade to "skipped" (cq-silent-fallback).
    void reportEdgeSilentFallback(
      sessionOutcome.kind === "threw" ? sessionOutcome.error : null,
      {
        feature: "middleware",
        op:
          sessionOutcome.kind === "timeout"
            ? "session_get.timeout"
            : "session_get.threw",
        message:
          "getSession() remote-refresh leg exceeded the bound — access token unavailable; revocation leg skipped, getUser() still verifies",
      },
    );
  }

  // Local decode of sub + iat — both computable before getUser() resolves,
  // so the verdict-cache check below preempts the RPC without serializing
  // behind the auth RTT (keying on user.id would defeat the parallelism).
  let jwtSub: string | null = null;
  let iatSeconds: number | null = null;
  let decodeThrew = false;
  let decodeErr: unknown = null;
  if (accessToken) {
    try {
      const payload = decodeJwtPayloadEdgeSafe(accessToken);
      if (typeof payload.iat === "number") {
        iatSeconds = payload.iat;
      }
      if (typeof payload.sub === "string") {
        jwtSub = payload.sub;
      }
    } catch (err) {
      decodeThrew = true;
      decodeErr = err;
    }
  }

  // #4307 revocation gate — the leg launches HERE, concurrently with
  // getUser(), so a removed- or role-changed member with a still-valid JWT
  // (natural ~1h expiry) is bounced to /login before any downstream
  // RLS-bound query trusts the workspace_id claim.
  //
  // Topology:
  //   - Positive-only verdict cache (revocationOkCache, TTL
  //     MW_VERDICT_TTL_MS): a hit preempts the RPC entirely; only
  //     `revoked === false` is ever stored (Guard 2), so every deny stays
  //     per-request fresh. Bounded staleness ≤ TTL on the allow direction
  //     — the load-bearing data boundary stays RLS `is_workspace_member`
  //     (ADR-253). Single-process deployment = one coherent isolate.
  //   - GENUINE revocation is fail-CLOSED: a row with revoked=true clears
  //     cookies and redirects to /login. That boundary is non-negotiable
  //     (a silent fall-open would re-leak a removed member's stale JWT).
  //   - TRANSIENT failures are NOT revocations and must NOT log the user
  //     out (2026-06-15 session-disconnect fix). A transient RPC error or a
  //     JWT-decode hiccup grace-falls-through (request allowed, re-checked
  //     next request) instead of 503-for-all / forced /login. The parallel
  //     getUser() leg already authenticates the session against the auth
  //     server, so "RPC errored" and "can't decode iat" tell us nothing
  //     about removal.
  //   - User-global predicate (plan F5): the RPC is keyed on auth.uid()
  //     alone, NOT current_organization_id — multi-workspace user removed
  //     from one workspace is bounced on ANY context.
  const revokeStart = performance.now();
  let revokeOutcomePromise: Promise<RevocationOutcome>;
  if (!decodeThrew && iatSeconds !== null) {
    const revokeCacheKey =
      jwtSub !== null ? `${jwtSub}:${iatSeconds}` : null;
    if (
      revokeCacheKey !== null &&
      revocationOkCache.get(revokeCacheKey) === true
    ) {
      revokeOutcomePromise = Promise.resolve({ kind: "hit" });
    } else {
      const inFlight =
        revokeCacheKey !== null
          ? revocationInFlight.get(revokeCacheKey)
          : undefined;
      if (inFlight !== undefined) {
        // Join the identical in-flight miss — dedup shares the RPC work,
        // never the verdict: every joiner independently applies the
        // positive-only store/arm rules to the shared outcome.
        // The joiner carries its OWN bound: if the shared promise never
        // settles despite the leader's abort (a signal the transport did
        // not honor), every joiner would hang with it AND the map entry
        // would pin forever. The race reclassifies that residual as grace —
        // the same arm a fresh RPC abort would land on.
        let joinerTimer: ReturnType<typeof setTimeout> | undefined;
        revokeOutcomePromise = Promise.race<RevocationOutcome>([
          inFlight,
          new Promise<RevocationOutcome>((resolve) => {
            joinerTimer = setTimeout(
              () =>
                resolve({
                  kind: "grace",
                  error: new Error("dedup_joiner_timeout"),
                }),
              mwRpcTimeoutMs(),
            );
          }),
        ]).finally(() => {
          clearTimeout(joinerTimer);
        });
      } else {
        const iat = new Date(iatSeconds * 1000);
        // Armed .catch: the leg settles to a value and never rejects — a
        // redirecting path below can leave it un-awaited without producing
        // an unhandled rejection (plan §Sharp Edges).
        // Promise.resolve() unwraps the PostgREST thenable into a real Promise —
        // its .then() returns PromiseLike (no .catch), so the unwrap is required
        // for the armed-catch shape below, not just cosmetic.
        const started: Promise<RevocationOutcome> = Promise.resolve()
          // rpc() evaluated inside the chain so a synchronous throw (URL/config
          // construction) lands in the armed .catch instead of escaping the
          // middleware with a 500.
          .then(() =>
            supabase
              .rpc("check_my_revocation", { p_jwt_iat: iat.toISOString() })
              // MW_RPC_TIMEOUT_MS bound: an abort resolves as a PostgREST
              // error object → the `revokeError` arm below → grace.
              .abortSignal(AbortSignal.timeout(mwRpcTimeoutMs())),
          )
          .then((result): RevocationOutcome => {
            const { data: revokeData, error: revokeError } = result;
            if (revokeError) return { kind: "grace", error: revokeError };
            const row = Array.isArray(revokeData) ? revokeData[0] : revokeData;
            if (!row) {
              // An empty payload from a one-row-function is anomalous — treat
              // as grace (re-query next request, no cache write), not a
              // cacheable allow.
              return { kind: "grace", error: new Error("empty_revocation_row") };
            }
            if (row.revoked === true) {
              const reason =
                row.reason === "ownership-transferred"
                  ? "ownership-transferred"
                  : row.reason === "role-changed"
                    ? "role-changed"
                    : "removed";
              return { kind: "revoked", reason };
            }
            return { kind: "ok", cacheKey: revokeCacheKey };
          })
          .catch((error): RevocationOutcome => ({ kind: "grace", error }));
        if (revokeCacheKey !== null) {
          // Track until settle: the entry is deleted on settlement so a LATER
          // request (post-settle, still verdict-cache-cold) issues a fresh RPC.
          const tracked = started.finally(() => {
            revocationInFlight.delete(revokeCacheKey);
          });
          revocationInFlight.set(revokeCacheKey, tracked);
          revokeOutcomePromise = tracked;
        } else {
          revokeOutcomePromise = started;
        }
        }
    }
  } else {
    revokeOutcomePromise = Promise.resolve({ kind: "skipped" });
  }

  const mwAuthStart = performance.now();
  // Bound the auth-server RTT (Phase-1.4 arm fires: the Phase-0 probe
  // measured recurring multi-second getUser() stalls — 2.6–4.9 s on 4/6
  // samples). A timeout lands on TODAY'S failure arm verbatim — user ===
  // null → /login redirect — reclassified earlier, not a new verdict. The
  // raced loser settles in the background: its setAll cookie writes mutate
  // closure state only, never the already-returned redirect. A synchronous
  // THROW is not reclassified — it keeps today's propagate-to-500 semantics.
  let mwAuthTimer: ReturnType<typeof setTimeout> | undefined;
  const authOutcome = await Promise.race([
    supabase.auth
      .getUser()
      .then((result) => ({ kind: "resolved" as const, result }))
      .catch((error) => ({ kind: "threw" as const, error })),
    new Promise<{ kind: "timeout" }>((resolve) => {
      mwAuthTimer = setTimeout(
        () => resolve({ kind: "timeout" }),
        mwAuthTimeoutMs(),
      );
    }),
  ]);
  clearTimeout(mwAuthTimer);
  const mwAuthDurMs = performance.now() - mwAuthStart;
  if (authOutcome.kind === "threw") {
    throw authOutcome.error;
  }
  if (authOutcome.kind === "timeout") {
    // Distinct op so an auth-server stall is visible without SSH — same
    // redirect consequence as a getUser error, named separately.
    await reportEdgeSilentFallback(
      new Error("mw-auth getUser exceeded MW_AUTH_TIMEOUT_MS"),
      {
        feature: "middleware",
        op: "mw_auth.timeout",
      },
    );
  }
  const user =
    authOutcome.kind === "resolved" ? authOutcome.result.data.user : null;
  if (!user && authOutcome.kind === "resolved") {
    // The browser drops the redirect that follows as an ended session, so this is the only trace of a fault.
    // Both errors: a renewal that fails deletes the session, and `getUser()` then only says "missing".
    const sessionError = sessionOutcome.kind === "ok" ? sessionOutcome.error : null;
    const fault = [authOutcome.result.error, sessionError].find(isSessionFault);
    // At most one a minute per process and status: an outage hits every request.
    if (fault && Date.now() - (lastAuthFaultReport.get(fault.status) ?? 0) >= AUTH_FAULT_REPORT_INTERVAL_MS) {
      lastAuthFaultReport.set(fault.status, Date.now());
      await reportEdgeSilentFallback(new Error("mw-auth: no usable answer about the session"), {
        feature: "middleware",
        op: "mw_auth.error",
        extra: { errorName: fault.name, status: fault.status, code: fault.code },
      });
    }
  }

  // Server-Timing stage descriptors — emitted on EVERY authenticated
  // passthrough (documents AND /api/*, #8978; success path only —
  // redirects stay silent).
  let mwRevokeDurMs = 0;
  let revokeDesc: "hit" | "miss" | "grace" = "grace";
  let mwTcDurMs = 0;
  let tcDesc: "hit" | "miss" | "grace" | "exempt" = "exempt";

  if (user) {
    // Verified-identity forwarding (Phase 2): mint AFTER auth resolves, then
    // RE-ISSUE the carrying next() response. Verified against installed
    // next@16.3.6 (`handleMiddlewareField` in
    // node_modules/next/dist/server/web/spec-extension/response.js):
    // NextResponse.next({ request: { headers } }) snapshots the headers into
    // x-middleware-request-* AT CONSTRUCTION, so a requestHeaders.set() made
    // after the response object exists never propagates. Cookies the
    // supabase setAll callback already wrote onto `response` (token refresh
    // during getSession/getUser) are carried across verbatim.
    requestHeaders.set("x-soleur-auth-user-id", user.id);
    const carryingResponse = NextResponse.next({
      request: { headers: requestHeaders },
    });
    response.cookies.getAll().forEach((cookie) =>
      carryingResponse.cookies.set(cookie.name, cookie.value, cookie),
    );
    response = carryingResponse;

    if (accessToken) {
      if (decodeThrew) {
        // Malformed JWT. getUser() already validated the session, so this is
        // a decoder/transport hiccup, NOT a removal — grant GRACE (allow the
        // request through; re-check next request) rather than forcing a
        // logout. Still mirror to Sentry so a real decoder regression is
        // visible without SSH.
        await reportEdgeSilentFallback(decodeErr, {
          feature: "middleware",
          op: "revocation_gate.malformed_jwt",
          extra: { userId: user.id },
        });
      } else if (iatSeconds === null) {
        // Decode succeeded but carried no numeric `iat`. Same grace rationale
        // as malformed_jwt: getUser() validated the session, a missing iat is
        // a token-shape hiccup, not a revocation. Distinct op slug preserved.
        await reportEdgeSilentFallback(new Error("JWT missing iat claim"), {
          feature: "middleware",
          op: "revocation_gate.no_iat",
          extra: { userId: user.id },
        });
      }
    }

    // Join the concurrent revocation leg (usually already settled — it has
    // been in flight since before getUser() was awaited).
    const revokeOutcome = await revokeOutcomePromise;
    mwRevokeDurMs = performance.now() - revokeStart;
    revokeDesc =
      revokeOutcome.kind === "hit"
        ? "hit"
        : revokeOutcome.kind === "ok" || revokeOutcome.kind === "revoked"
          ? "miss"
          : "grace";

    if (revokeOutcome.kind === "grace") {
      // Transient revocation-RPC failure (connectivity blip, pool
      // exhaustion, read-replica lag). Previously fail-CLOSED to 503 for
      // EVERY authenticated request — a single DB blip became a site-wide
      // outage / mass forced-logout. Now: GRACE — allow the
      // otherwise-valid session through and re-check on the next request.
      // The genuine revoked=true branch below stays fail-CLOSED. Distinct
      // op slug so operators see transient DB degradation without SSH.
      //
      // DELIBERATE divergence from the T&C gate below, which
      // fail-OPENs a transient `tcError` by REDIRECTING to /accept-terms.
      // The two transient-Supabase-error handlers intentionally differ:
      // revocation is a getUser()-authenticated user whose REMOVAL status
      // is merely unknown (and RLS `is_workspace_member` still denies a
      // removed member at the data layer), so we serve the request; T&C is
      // a consent-demonstrability legal gate where serving /dashboard would
      // be an Art. 7(1) breach, so we bounce. Not drift — by threat model.
      await reportEdgeSilentFallback(revokeOutcome.error, {
        feature: "middleware",
        // A bounded-wait timeout lands here as a PostgREST abort-shaped
        // error object — tag it distinct from transient-RPC errors so an
        // upstream stall pattern is visible without decoding the message.
        // The dedup joiner's own timeout is NOT abort-shaped (it is our
        // marker Error) and gets its own op — a never-settling shared
        // promise is a third failure class, not generic grace.
        op:
          revokeOutcome.error instanceof Error &&
          revokeOutcome.error.message === "dedup_joiner_timeout"
            ? "revocation_gate.dedup_joiner_timeout"
            : isAbortShapedError(revokeOutcome.error)
              ? "revocation_gate.rpc_timeout"
              : "revocation_gate.transient_grace",
        extra: { userId: user.id },
      });
      // Fail-open is BOUNDED, not open-ended: count consecutive grace
      // outcomes for this subject and escalate past the limit — a member
      // revoked mid-session would otherwise ride grace indefinitely while
      // the upstream can't answer (data-integrity review, PR #9034). The
      // bounce preserves the session: deny now, recover on the next
      // healthy verdict.
      const strikes = (revocationGraceStrikes.get(user.id) ?? 0) + 1;
      revocationGraceStrikes.set(user.id, strikes);
      if (strikes >= MW_GRACE_STRIKE_LIMIT) {
        await reportEdgeSilentFallback(revokeOutcome.error, {
          feature: "middleware",
          op: "revocation_gate.grace_window_exceeded",
          message:
            "revocation grace strike limit reached — failing closed until the RPC answers",
          extra: { userId: user.id, strikes },
        });
        const params = new URLSearchParams();
        params.set("error", "revocation_unavailable");
        return redirectWithCookies("/login", params);
      }
    } else {
      // Any non-grace outcome means the RPC answered — the outage is over
      // for this subject; reset the strike counter (LRUCache exposes no
      // delete — a 0 entry is the clean state and expires on its own TTL).
      revocationGraceStrikes.set(user.id, 0);
    }
    if (revokeOutcome.kind === "revoked") {
      const params = new URLSearchParams({ revoked: revokeOutcome.reason });
      return clearSessionAndRedirect(request, cspValue, "/login", params);
    } else if (
      revokeOutcome.kind === "ok" &&
      revokeOutcome.cacheKey !== null
    ) {
      // Guard 2 (positive-only store): `revoked === false` is the ONLY
      // verdict that lands here — revoked / RPC-error / decode-hiccup
      // outcomes never reach a set().
      revocationOkCache.set(revokeOutcome.cacheKey, true);
    }
  }

  function redirectWithCookies(pathname: string, searchParams?: URLSearchParams) {
    const url = request.nextUrl.clone();
    url.pathname = pathname;
    if (searchParams) {
      // Replace the query string entirely with the caller-supplied params.
      url.search = searchParams.toString();
    }
    const redirectResponse = NextResponse.redirect(url);
    response.cookies.getAll().forEach((cookie) =>
      redirectResponse.cookies.set(cookie.name, cookie.value),
    );
    return withCspHeaders(redirectResponse, cspValue);
  }

  if (!user) {
    // #4672 — a signed-out tap on an approval push lands on sign-in and comes back to the same request after sign-in and
    // MFA. Only the exact approval landing path is carried (UUID-shaped, then re-validated by safeReturnTo, which the
    // login form applies again); every other path keeps the bare /login redirect it always had.
    if (APPROVAL_LANDING_PATH_RE.test(pathname)) {
      const returnTo = safeReturnTo(pathname);
      if (returnTo) return redirectWithCookies("/login", new URLSearchParams({ redirectTo: returnTo }));
    }
    return redirectWithCookies("/login");
  }

  // Skip T&C check for exempt paths (accept-terms page and API)
  if (!TC_EXEMPT_PATHS.some((p) => pathname === p || pathname.startsWith(p + "/"))) {
    // Positive-only verdict cache (Guard 2): stores ONLY fully-passing rows
    // (tc_accepted_version === TC_VERSION && subscription_status !==
    // "unpaid"), so a stale accept→dashboard bounce or a stale unpaid write
    // block is structurally impossible. A hit is honored only while the
    // stored version still matches TC_VERSION — a TC_VERSION bump
    // self-invalidates every entry at READ time with no write path.
    const tcStart = performance.now();
    const cachedTcRow = tcRowCache.get(user.id);
    const tcRowHit =
      cachedTcRow !== undefined &&
      cachedTcRow.tc_accepted_version === TC_VERSION;
    tcDesc = tcRowHit ? "hit" : "miss";
    const { data: userRow, error: tcError } = tcRowHit
      ? { data: cachedTcRow, error: null }
      : await supabase
          .from("users")
          .select("tc_accepted_version, subscription_status")
          .eq("id", user.id)
          // MW_RPC_TIMEOUT_MS bound: an abort resolves as a PostgREST
          // error object → the fail-closed tcError arm below
          // (/accept-terms?error=db_unavailable) — compliance posture
          // unchanged, the ~30 s stall class becomes a ~8 s bounce.
          .abortSignal(AbortSignal.timeout(mwRpcTimeoutMs()))
          .single();
    mwTcDurMs = performance.now() - tcStart;

    if (tcError) {
      // Fail CLOSED. The TC_EXEMPT_PATHS short-circuit above already covers
      // /accept-terms + /api/accept-terms + the github-resolve recovery
      // callback; this branch fires only on non-exempt paths.
      // Without this redirect, a Supabase outage silently lets every
      // authenticated user reach /dashboard without consent verification
      // — Art. 7(1) demonstrability breach (plan §"User-Brand Impact").
      // The Sentry mirror gives operations a paging signal.
      // Best-effort fire-and-forget: edge runtime can outlive the response
      // via waitUntil semantics, but Next.js middleware does not give us a
      // waitUntil handle on the response object. We accept that some events
      // may be lost on cold-edge isolate teardown; the redirect itself is
      // the load-bearing signal and runs synchronously below.
      void reportEdgeSilentFallback(tcError, {
        feature: "middleware",
        op: "tc_query_failed",
        message: "users.tc_accepted_version SELECT failed",
        extra: { userId: user.id },
      });
      const params = new URLSearchParams();
      params.set("error", "db_unavailable");
      return redirectWithCookies("/accept-terms", params);
    }

    if (userRow?.tc_accepted_version !== TC_VERSION) {
      return redirectWithCookies("/accept-terms");
    }

    // Billing enforcement: unpaid users are read-only (GET only).
    // Allow billing/checkout paths so users can resolve payment.
    if (
      userRow?.subscription_status === "unpaid" &&
      request.method !== "GET" &&
      !pathname.startsWith("/api/billing") &&
      !pathname.startsWith("/api/checkout")
    ) {
      return withCspHeaders(
        NextResponse.json(
          { error: "subscription_suspended" },
          { status: 403 },
        ),
        cspValue,
      );
    }

    // Guard 2 (positive-only store): reached only when EVERY gate above
    // passed, and the predicate is re-stated explicitly so no error/unpaid/
    // version-mismatch row can ever be written. An `unpaid` GET request DOES
    // reach this line (unpaid is read-only, not bounced) — the
    // `!== "unpaid"` clause is load-bearing, not redundant. `!tcRowHit`
    // gates the write: re-stamping a served hit would refresh its absolute
    // expiry and reintroduce the sliding-TTL hole (a perpetually-active
    // user's verdict would never age).
    if (
      !tcRowHit &&
      userRow != null &&
      userRow.tc_accepted_version === TC_VERSION &&
      userRow.subscription_status !== "unpaid"
    ) {
      tcRowCache.set(user.id, {
        tc_accepted_version: userRow.tc_accepted_version,
        subscription_status: userRow.subscription_status,
      });
    }
  }

  // GAP G (ADR-067 staleTimes amendment): defeat bfcache for authenticated
  // documents. A hard navigation wipes the App Router *Router Cache*, but NOT
  // the browser's back/forward cache (bfcache) — a whole-document snapshot that
  // could restore a rendered authenticated page after sign-out + browser Back.
  // `force-dynamic` tabs already emit no-store (Next maps revalidate=0 →
  // no-store); this covers the non-`force-dynamic` authenticated routes (the
  // `"use client"` dashboard/kb pages, settings/billing). We EXCLUDE only the
  // fetch dests that carry cacheable non-document payloads (RSC/API/asset
  // fetches send `Sec-Fetch-Dest: empty`, and `script`/`style`/`image`/etc.),
  // so those keep their caching and the client Router Cache — which is NOT
  // governed by Cache-Control — keeps the perf win. Everything else (a real
  // `document` navigation, OR a request that OMITS the header — legacy Safari
  // < 16.4 still supports bfcache but sends no `Sec-Fetch-*`) is treated as a
  // document and gets `no-store`: FAIL-CLOSED, because a missed no-store on an
  // authenticated document is the exact leak (a shared-device Back restoring
  // the prior user's shell). Public paths already returned above (the
  // PUBLIC_PATHS gate), so they never reach this line and keep their
  // bfcache eligibility.
  const fetchDest = request.headers.get("sec-fetch-dest");
  const fetchMode = request.headers.get("sec-fetch-mode");
  // Document-ness keys on the fetch MODE, not only the dest: a service
  // worker forwarding a navigation (`respondWith(fetch(event.request))`)
  // keeps `sec-fetch-mode: navigate` while `sec-fetch-dest` degrades to
  // `empty` — the dest-only gate skipped no-store AND Server-Timing for the
  // dominant real-session navigation shape (#8969). `fetch()` API calls
  // never send mode `navigate`, so API/RSC fetches stay non-documents.
  const isDocument =
    fetchMode === "navigate" ||
    // Defensive belt: the Fetch spec forbids constructing mode:"navigate"
    // requests and Node middleware always sees "cors", so this arm is inert
    // here — it exists for runtimes that surface the FetchEvent's mode
    // (vitest cannot construct it; pinned as untestable, not dead-by-accident).
    request.mode === "navigate" ||
    fetchDest === null ||
    !NON_DOCUMENT_DESTS.has(fetchDest);

  // Per-stage Server-Timing (plan §Observability / Phase 0): emitted on
  // EVERY authenticated passthrough — documents AND /api/* fetches — the
  // no-SSH instrument that names which tier dominates the cold window
  // (#8978). mw-revoke desc: hit = verdict cache preempted the RPC, miss =
  // RPC ran, grace = leg skipped (no token / decode hiccup / no iat) or RPC
  // errored. mw-tc desc adds "exempt" for TC_EXEMPT_PATHS.
  response.headers.set(
    "Server-Timing",
    `mw-auth;dur=${mwAuthDurMs.toFixed(1)}, ` +
      `mw-revoke;dur=${mwRevokeDurMs.toFixed(1)};desc=${revokeDesc}, ` +
      `mw-tc;dur=${mwTcDurMs.toFixed(1)};desc=${tcDesc}`,
  );

  if (isDocument) {
    response.headers.set("Cache-Control", "no-store, no-cache, must-revalidate");
    response.headers.set("Pragma", "no-cache");
  }

  return withCspHeaders(response, cspValue);
}

export const config = {
  // Exclusions (paths where middleware does NOT run):
  //  - _next/static|_next/image — build assets
  //  - favicon.ico / sw.js / icons/ — static public assets
  //  - single-segment asset filenames ([^/]+\.ext$) — e.g. /logo.png.
  //
  // Nested paths ending in an extension are DELIBERATELY NOT excluded:
  // `/api/kb/file/x.png`, `/dashboard/chat/x.png` etc. reach dynamic route
  // handlers, and skipping middleware there would bypass the forged-header
  // strip + revocation/T&C/billing gates (matcher-coverage test pins every
  // app/**/route.ts handler as covered, including .ext probe pathnames).
  // A future nested public-assets dir (e.g. /images/) must be added here
  // or to PUBLIC_PATHS or its unauthenticated fetches will hit the auth
  // chain.
  matcher: [
    "/((?!_next/static|_next/image|favicon\\.ico|sw\\.js|icons/|[^/]+\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",
  ],
};
