/**
 * Tenant-scoped Supabase client factory for the server-side agentic runtime
 * (PR-B #3244, plan §1.1 / §1.4).
 *
 * Resolution C (#3363, this PR): Supabase asymmetric signing keys (ES256).
 * Node holds no signing material. `precheck_jwt_mint` continues to own the
 * atomic rate-limit + jti supply; the `runtime_jwt_mint_hook` Custom Access
 * Token Hook (migration 047) calls it from inside the auth-issuance
 * transaction so the precheck-issued jti lands directly in the JWT's `jti`
 * claim. PostgREST sees the same jti our `denied_jti` table indexes —
 * no binding table required.
 *
 * Mint flow:
 *   1. resolveFounderEmail(userId) — service-role lookup of auth.users.email
 *   2. service.auth.admin.generateLink({type:"magiclink", email}) — produces
 *      a hashed_token without sending email.
 *   3. service.auth.verifyOtp({token_hash, type:"email"}) — exchanges the
 *      hashed token for an asymmetrically-signed JWT. The hook fires
 *      synchronously during issuance (gated on authentication_method='otp')
 *      and injects jti/exp/iat/aud='soleur-runtime'/role='authenticated'
 *      into the claims.
 *   4. decodeJwtPayloadUnsafe(jwt) — extract jti for the cache layer.
 *      No signature verification on this side; PostgREST verifies via the
 *      JWKS endpoint (Supabase-managed asymmetric keys, never leave Supabase).
 *
 * Phase 0.4 pre-commit decision (plan-review panel, empirically validated):
 * the hook gates on `event->>'authentication_method' = 'otp'`. The aud
 * claim is set inside the hook (not injected from Node). The JWT_AUDIENCE
 * constant below is retained for Node-side parity with PostgREST audience
 * validation if it's ever turned on; the hook is the actual write site.
 *
 * Type asymmetry: `type:"magiclink"` for `generateLink`, `type:"email"`
 * for `verifyOtp`. The `magiclink` literal is deprecated for `verifyOtp`
 * (Razikus pattern + Supabase PKCE-fix article). Documented at the call
 * sites below — DO NOT "fix" this asymmetry.
 *
 * Residuals to address in follow-ups:
 *   - aud=soleur-runtime is structurally distinct on the wire but PostgREST
 *     does not enforce aud by default. Dashboard-replay prevention requires
 *     middleware-level aud filtering. Tracked separately.
 *
 * Cross-process JWT-deny (mig 068, #3930+#3932): the RESTRICTIVE policy
 * `<table>_jti_not_denied` on every tenant table now reads
 * `current_setting('request.jwt.claims', true)::jsonb->>'jti'` and AND-
 * combines `NOT is_jti_denied_from_jwt()` with the existing PERMISSIVE
 * policies. Node-side `denyProbe` below stays as defense-in-depth (cuts
 * the round-trip cost on cache-hit), but a stolen JWT used DIRECTLY
 * against PostgREST is now also rejected at the policy boundary.
 * `getMyRevocationStatus(userId)` exposes the matching founder-readable
 * reader for ws-handler discrimination.
 */

import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { mirrorWarnWithDebounce, mirrorWithDebounce } from "@/server/observability";
import { withRpcDeadline } from "./rpc-deadline";
import { createServiceClient, getServiceClient, serverUrl } from "./service";

export type UserId = string;

export interface MintFounderJwtOpts {
  /** Token TTL in seconds. Default 600 (10min). The cache remints at TTL/4. */
  ttlSec?: number;
}

export interface MintedJwt {
  jwt: string;
  ttlSec: number;
  /** Wall-clock ms when this JWT was minted (Date.now() snapshot). */
  mintedAt: number;
  /**
   * The jti claim baked into the JWT. Mirrored at the boundary so the
   * deny-list consumer (`getFreshTenantClient`) can probe `is_jti_denied`
   * without redundantly base64url-decoding the JWT payload.
   */
  jti: string;
}

/**
 * Why a "jwt_mint" failed, for callers that decide whether another try can help (#14696). Set only when known:
 *   - "otp_expired": both attempts lost their sign-in token to another mint or an emailed code
 *   - "over_request_rate_limit": GoTrue's per-IP limit, shared by every user on this server
 *   - "user_gone": the auth user no longer exists
 */
export type MintFailure = "otp_expired" | "over_request_rate_limit" | "user_gone";

/** Marks a `RuntimeAuthError` of ANY copy of this module: see {@link TENANT_JWT_STATE_KEY}. */
const RUNTIME_AUTH_ERROR_BRAND = Symbol.for("soleur.RuntimeAuthError");

/**
 * Auth-domain error class. Distinct from `ByokLeaseError` (BYOK-domain) and
 * `RlsDenyError` (data-access-domain) per plan §1.6 / type-design F4.
 *
 * Causes:
 *   - "jwt_mint": signing failed, RPC failed, or claim shape malformed
 *   - "rotation": rate-limit exceeded (60 mints/hour ceiling tripped)
 *   - "denied_jti": cached JWT's jti landed in `public.denied_jti`
 */
export class RuntimeAuthError extends Error {
  // `cause` shadows the standard Error.cause to keep the auth-domain
  // discriminant on the surface. The standard ErrorOptions.cause is not
  // used here; we intentionally do not chain wrapped errors so the public
  // surface stays sanitized.
  public readonly cause: "jwt_mint" | "rotation" | "denied_jti";

  // Never rename it to `code`: `email_send` returns any `error.code` to the agent.
  public readonly mintFailure?: MintFailure;

  constructor(
    cause: "jwt_mint" | "rotation" | "denied_jti",
    message: string,
    mintFailure?: MintFailure,
  ) {
    super(message);
    this.name = "RuntimeAuthError";
    this.cause = cause;
    this.mintFailure = mintFailure;
  }

  get [RUNTIME_AUTH_ERROR_BRAND](): true {
    return true;
  }

  /** By brand, not by class identity: see {@link RUNTIME_AUTH_ERROR_BRAND}. */
  static [Symbol.hasInstance](value: unknown): value is RuntimeAuthError {
    return typeof value === "object" && value !== null && RUNTIME_AUTH_ERROR_BRAND in value;
  }
}

/**
 * Map a `RuntimeAuthError.cause` to a stable client-side error-code string.
 * Mirrors the `mapByokLeaseCauseToErrorCode` precedent in
 * `apps/web-platform/server/byok-lease.ts` so on-call playbooks and any
 * future per-cause UX can distinguish revocation (`session_revoked`)
 * from rate-limit (`auth_throttled`) from RPC outage / missing-secret
 * (`auth_unavailable`).
 *
 * Per `cq-union-widening-grep-three-patterns`: the exhaustive `switch` +
 * `: never` rail makes a future `cause` widening a TS build break here
 * rather than a silent fall-through to `undefined` at every call site.
 *
 * Catch sites that today collapse all three causes to a generic toast
 * MAY adopt this mapper to emit `extra: { code: mapRuntimeAuthCauseToErrorCode(err.cause) }`
 * on the existing `reportSilentFallback` calls. Widening the user-facing
 * message per cause is out of scope (the sanitized "Authentication
 * unavailable; retry shortly" message is intentional to avoid leaking
 * cause-discriminant info to the user surface — see the docblock on
 * `RuntimeAuthError` above).
 */
export function mapRuntimeAuthCauseToErrorCode(
  cause: RuntimeAuthError["cause"],
): "session_revoked" | "auth_throttled" | "auth_unavailable" {
  switch (cause) {
    case "denied_jti":
      return "session_revoked";
    case "rotation":
      return "auth_throttled";
    case "jwt_mint":
      return "auth_unavailable";
    default: {
      const _exhaustive: never = cause;
      return _exhaustive;
    }
  }
}

const DEFAULT_TTL_SEC = 600;

/**
 * `auth.uid()` is ALWAYS a UUID. A non-UUID `userId` reaching the tenant-mint
 * path is a programming/test-fixture error (e.g. an e2e mock seeding a literal
 * "test-user-id") — it can never resolve a real tenant. The mint guard below
 * rejects it as a `RuntimeAuthError` so callers fail-open
 * (`ws-handler.tenantFor` → `null`, server callers early-return) instead of
 * letting the Supabase Admin SDK throw a RAW `Expected parameter to be UUID`
 * rejection deep in `resolveFounderEmail` (`getUserById`). That raw error is
 * NOT a `RuntimeAuthError`, so it escapes `tenantFor`'s typed catch and, in the
 * WebSocket connect path, becomes a process-killing `unhandledRejection` that
 * crashes the dev/prod server. The regex shape mirrors the
 * `server/workspace.ts` `UUID_RE` precondition guards; the failure SEMANTICS
 * differ deliberately — this throws a typed `RuntimeAuthError` (caught by
 * `tenantFor` → fail-open `null`) rather than a plain validation error, which
 * is the entire mechanism by which the WS path degrades instead of crashing.
 */
const TENANT_USER_ID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Audience claim baked into runtime JWTs by `public.runtime_jwt_mint_hook`
 * (migration 047). Node holds this constant for parity with the hook —
 * future PostgREST-level aud filtering (dashboard-replay defense) reads
 * this value. The hook is the actual write site.
 */
export const JWT_AUDIENCE = "soleur-runtime";

/**
 * `verifyOtp` retry config for GoTrue's `over_request_rate_limit` 429
 * response. Distinct from the precheck-ceiling `mint_rate_exceeded` raise
 * (cause:rotation, no retry — the per-founder ceiling won't clear in
 * seconds) and from generic verifyOtp errors (cause:jwt_mint, no retry —
 * network/malformed-response symptoms don't get better with backoff).
 *
 * Bounded retries smooth transient bursts (concurrent CI runs, prior-hour
 * residue against the dev project's per-instance ceiling). They do NOT
 * fix steady-state ceiling exhaustion — see
 * `knowledge-base/engineering/operations/runbooks/supabase-magiclink-rate-limit.md`
 * for the operational fix.
 */
const DEFAULT_VERIFY_OTP_MAX_RETRIES = 3;
const DEFAULT_VERIFY_OTP_BASE_DELAY_MS = 500;

/**
 * How long callers wait for one mint (#14696). No call in it has a timeout of its own, and every caller of a user joins
 * the same promise, so one dead connection would hold them all. The slowest legitimate mint takes about 8 s.
 */
const MINT_DEADLINE_MS = 20_000;

function getAnonKey(): string {
  const key = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!key) {
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
    );
  }
  return key;
}

/**
 * Decode a JWT's middle (payload) segment WITHOUT signature verification.
 *
 * Used only to extract claims (`jti`, `exp`, `iat`) the cache layer AND the
 * middleware revocation gate (#4307) need. The "Unsafe" suffix is load-
 * bearing — a reader sees immediately that this is NOT a JWT verifier.
 * PostgREST verifies the signature on the server side via the JWKS endpoint
 * (Supabase-managed asymmetric keys).
 *
 * THROWS `RuntimeAuthError("jwt_mint", ...)` on:
 *   - JWT does not have exactly 3 dot-separated segments
 *   - Middle segment is not a base64url-encoded JSON object
 * Callers MUST wrap in try/catch (the middleware revocation gate at
 * `middleware.ts` does this explicitly to translate the throw into a
 * 401 + Sentry capture; see #4307 plan §2.2).
 */
export function decodeJwtPayloadUnsafe(jwt: string): Record<string, unknown> {
  const parts = jwt.split(".");
  if (parts.length !== 3) {
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
    );
  }
  const padded =
    parts[1].replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - (parts[1].length % 4)) % 4);
  let payload: unknown;
  try {
    payload = JSON.parse(Buffer.from(padded, "base64").toString("utf8"));
  } catch {
    payload = null;
  }
  if (typeof payload !== "object" || payload === null) {
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
    );
  }
  return payload as Record<string, unknown>;
}

/**
 * The token and email caches, one pair per PROCESS. Anchored on globalThis via Symbol.for, as in
 * `server/agent-session-registry.ts`: the custom server bundle (`dist/server/index.cjs`) and the Next.js bundle
 * (`.next/server/**`) each load their own copy of this module. See {@link cache} for why they need one (#14696).
 */
const TENANT_JWT_STATE_KEY = Symbol.for("soleur.tenantJwtCache");
interface TenantJwtState {
  cache: Map<UserId, Promise<CacheEntry>>;
  emailCache: Map<UserId, string>;
}
const tenantJwtGlobals = globalThis as typeof globalThis & {
  [TENANT_JWT_STATE_KEY]?: TenantJwtState;
};
const tenantJwtState = (tenantJwtGlobals[TENANT_JWT_STATE_KEY] ??= {
  cache: new Map<UserId, Promise<CacheEntry>>(),
  emailCache: new Map<UserId, string>(),
});

/**
 * Per-process founder-email cache. Resolves `auth.users.id → email` via the
 * Supabase Admin API (service-role only). Cached for the process lifetime,
 * except that a token of another user (`mint.sub_mismatch`) evicts the entry.
 * For multi-tenant prod, add a TTL (tracked separately).
 */
const emailCache = tenantJwtState.emailCache;

/** The structured `code` of a GoTrue or PostgREST error, if it has one. */
function errorCodeOf(err: unknown): string | undefined {
  const code = (err as { code?: unknown } | null | undefined)?.code;
  return typeof code === "string" ? code : undefined;
}

/** GoTrue's per-IP limit, on whichever call of a mint it answers. */
function rateLimitOf(code: string | undefined): MintFailure | undefined {
  return code === "over_request_rate_limit" ? code : undefined;
}

async function resolveFounderEmail(userId: UserId): Promise<string> {
  const cached = emailCache.get(userId);
  if (cached) return cached;
  const service = getServiceClient();
  const { data, error } = await service.auth.admin.getUserById(userId);
  if (error || !data?.user?.email) {
    const code = errorCodeOf(error);
    const userGone = code === "user_not_found";
    if (!userGone) {
      mirrorWithDebounce(
        error ?? new Error("getUserById returned no email"),
        { feature: "tenant-jwt", op: "mint.get_user_error", extra: { userId, code } },
        userId,
        "mint.get_user_error",
      );
    }
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
      userGone ? "user_gone" : rateLimitOf(code),
    );
  }
  emailCache.set(userId, data.user.email);
  return data.user.email;
}

/**
 * One attempt's intent row and sign-in link. Returns the link's one-time token hash. Past `deadlineAt` nobody waits for
 * this mint any more, so it requests no link: that would void a newer mint's token. A request already sent when the
 * deadline passes can still do so; the newer mint's own retry recovers.
 */
async function issueMintToken(userId: UserId, email: string, deadlineAt: number): Promise<string> {
  const service = getServiceClient();

  // The erasure guard, written before EVERY link (#14696): for a deleted user
  // the insert fails (23503, foreign key to auth.users), while `generateLink`
  // would create a new account for the now-unknown email.
  //
  // The live hook does not read this row: ADR-033, 2026-12-25 amendment, #14619.
  const { error: intentError } = await service
    .from("runtime_mint_intent")
    .upsert({ user_id: userId }, { onConflict: "user_id" });
  if (intentError) {
    const code = errorCodeOf(intentError);
    const userGone = code === "23503";
    mirrorWithDebounce(
      // Never the raw 23503: its `details` holds the deleted user's id.
      userGone ? null : intentError,
      {
        feature: "tenant-jwt",
        op: "mint.intent_upsert_error",
        message: userGone ? "runtime mint: the user no longer exists; intent row refused" : undefined,
        extra: { userId, code },
      },
      userId,
      "mint.intent_upsert_error",
    );
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
      userGone ? "user_gone" : undefined,
    );
  }

  if (Date.now() >= deadlineAt) {
    throw deadlineExceeded(userId);
  }

  // generateLink — produces a hashed_token. type='magiclink' here is the
  // template selector; no email is sent (we consume the hashed_token
  // server-side via verifyOtp below).
  const link = await service.auth.admin.generateLink({
    type: "magiclink",
    email,
  });
  if (link.error || !link.data?.properties?.hashed_token) {
    mirrorWithDebounce(
      link.error ?? new Error("generateLink returned no hashed_token"),
      {
        feature: "tenant-jwt",
        op: "mint.generate_link_error",
        extra: { userId, msg: link.error?.message },
      },
      userId,
      "mint.generate_link_error",
    );
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
      rateLimitOf(errorCodeOf(link.error)),
    );
  }
  return link.data.properties.hashed_token;
}

/**
 * verifyOtp — exchanges the hashed token for an asymmetrically-signed JWT.
 * type='email' (NOT 'magiclink' — the 'magiclink' literal for verifyOtp is
 * deprecated per Razikus pattern + Supabase PKCE-fix article).
 *
 * CRITICAL: verifyOtp mutates the client's in-memory auth state via
 * GoTrueClient._saveSession (auth-js/main/GoTrueClient.js:1125). Even
 * with `persistSession: false`, the resolved session is held in-memory
 * and supabase-js's `_getAccessToken()` will subsequently prefer the
 * saved session.access_token over `supabaseKey` for all RPC/REST calls
 * on that client (see supabase-js/src/SupabaseClient.ts:506-513). If
 * we used the shared `getServiceClient()` singleton here, every
 * post-mint call (notably `denyProbe`'s `is_jti_denied` RPC) would
 * travel under the FOUNDER's tenant JWT — which lacks EXECUTE on the
 * service-role-only deny-probe function (migration 037) and yields
 * `42501 permission denied for function is_jti_denied`. Use a
 * throw-away client for the OTP exchange so the singleton's auth
 * state stays pristine.
 *
 * Bounded retry on GoTrue's structured `over_request_rate_limit` 429
 * code only. The precheck-ceiling raise (`mint_rate_exceeded` in
 * `message`, no `code`) is NOT retried — that's a per-founder ceiling
 * that won't clear in seconds. Generic errors (network, malformed) are
 * NOT retried either — backoff doesn't recover them. See retry config
 * block above + runbook for the steady-state-ceiling caveat. Nor is a retry
 * sent past `deadlineAt`: nobody waits, and the limit is shared.
 */
async function verifyWithBackoff(tokenHash: string, budget: { rateLimitRetries: number }, deadlineAt: number) {
  const { maxRetries, baseDelayMs } = getVerifyOtpRetryConfig();
  const otpClient = createServiceClient();
  for (;;) {
    const verified = await otpClient.auth.verifyOtp({
      token_hash: tokenHash,
      type: "email",
    });
    // Jittered exponential backoff: base * 2^retries ± 25%. Random jitter
    // prevents concurrent callers from re-bursting in lockstep.
    const baseDelay = baseDelayMs * Math.pow(2, budget.rateLimitRetries);
    const jitter = baseDelay * 0.25 * (Math.random() * 2 - 1);
    const delay = Math.max(0, baseDelay + jitter);
    if (
      !rateLimitOf(errorCodeOf(verified.error)) ||
      budget.rateLimitRetries >= maxRetries ||
      Date.now() + delay >= deadlineAt
    ) {
      return verified;
    }
    budget.rateLimitRetries += 1;
    await sleepMs(delay);
  }
}

/**
 * Mint a fresh founder-scoped JWT via Supabase asymmetric signing.
 *
 * Goes through GoTrue's `generateLink + verifyOtp` admin path. The
 * `runtime_jwt_mint_hook` Custom Access Token Hook (migration 047) fires
 * synchronously during issuance, calls `precheck_jwt_mint` for atomic
 * rate-limit + jti supply (SQLSTATE '45001' on ceiling trip, migration
 * 048), and injects jti/exp/iat/aud/role into the JWT claims. Node side
 * never holds a signing key.
 *
 * @throws {RuntimeAuthError} cause="rotation" — precheck rate-limit
 *   ceiling tripped (the hook bubbled `mint_rate_exceeded` from
 *   SQLSTATE 45001 raise via GoTrue).
 * @throws {RuntimeAuthError} cause="jwt_mint" — generateLink failed,
 *   verifyOtp failed (after one retry when the token was replaced), GoTrue
 *   rate-limit hit, JWT missing hook-injected jti (hook unregistered
 *   defensive seam), JWT of another user, or claim shape malformed.
 */
export async function mintFounderJwt(
  userId: UserId,
  opts: MintFounderJwtOpts = {},
): Promise<MintedJwt> {
  // Fail closed on a malformed (non-UUID) userId BEFORE any Admin SDK call —
  // see TENANT_USER_ID_RE docblock. A raw `getUserById` UUID-validation throw
  // would otherwise escape the RuntimeAuthError-only catch in ws-handler and
  // crash the process via unhandledRejection.
  if (!TENANT_USER_ID_RE.test(userId)) {
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
    );
  }

  const deadlineAt = Date.now() + MINT_DEADLINE_MS;
  const ttlSec = opts.ttlSec ?? DEFAULT_TTL_SEC;

  const email = await resolveFounderEmail(userId);

  // One retry on `otp_expired`: ADR-033, 2026-12-25 amendment, item 2 (#14696).
  // It waits first, because a fresh link voids the rival's token too.
  const retryConfig = getVerifyOtpRetryConfig();
  // Shared by both attempts and never reset: the 429 budget AND the backoff
  // exponent, so one mint makes at most `maxRetries + 2` verifyOtp calls.
  const budget = { rateLimitRetries: 0 };
  let attempts = 1;
  let verified = await verifyWithBackoff(await issueMintToken(userId, email, deadlineAt), budget, deadlineAt);
  const retryWait = retryConfig.baseDelayMs * (0.5 + Math.random());
  if (errorCodeOf(verified.error) === "otp_expired" && Date.now() + retryWait < deadlineAt) {
    // Its own op and message, so a recovered overlap is not grouped with the
    // final failure below. Debounced per user: a lower bound, not a rate.
    mirrorWarnWithDebounce(
      null,
      {
        feature: "tenant-jwt",
        op: "mint.otp_expired_retry",
        message:
          "runtime mint: the sign-in token was replaced before use; minting once more",
        extra: { userId },
      },
      userId,
      "mint.otp_expired_retry",
    );
    await sleepMs(retryWait);
    attempts = 2;
    verified = await verifyWithBackoff(await issueMintToken(userId, email, deadlineAt), budget, deadlineAt);
  }
  const errCode = errorCodeOf(verified.error);
  if (verified.error || !verified.data?.session?.access_token) {
    const msg = verified.error?.message ?? "";
    // The hook bubbled the precheck ceiling raise (SQLSTATE 45001,
    // MESSAGE 'mint_rate_exceeded') via GoTrue. Distinct cause for the
    // catch-site mapper.
    if (msg.includes("mint_rate_exceeded")) {
      throw new RuntimeAuthError(
        "rotation",
        "Authentication unavailable; retry shortly",
      );
    }
    // Mirror underlying GoTrue error to Sentry/Pino before collapsing
    // to the wrapper. Per cq-silent-fallback-must-mirror-to-sentry: the
    // wrapper hides the underlying SDK error (rate-limit, network,
    // malformed response, "User not found", etc.) — without this mirror,
    // tenant-integration failures surface as a generic
    // `RuntimeAuthError: Authentication unavailable` with no root cause.
    mirrorWithDebounce(
      verified.error ?? new Error("verifyOtp returned no session"),
      {
        feature: "tenant-jwt",
        op: "mint.verify_otp_error",
        extra: { userId, msg, code: errCode, attempts },
      },
      userId,
      "mint.verify_otp_error",
    );
    // GoTrue rate-limit (no retry left, or no time for one), network failure,
    // malformed response — all collapse to jwt_mint. The catch site
    // logs via the mirror above.
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
      errCode === "otp_expired" ? errCode : rateLimitOf(errCode),
    );
  }

  const jwt = verified.data.session.access_token;
  const payload = decodeJwtPayloadUnsafe(jwt);

  // The link is requested by EMAIL, from a cache that lives as long as the
  // process, so an address that moved to another account would yield that
  // account's token. Never return it, and look the address up again next time.
  if (
    typeof payload.sub !== "string" ||
    payload.sub.toLowerCase() !== userId.toLowerCase()
  ) {
    emailCache.delete(userId);
    mirrorWithDebounce(
      null,
      {
        feature: "tenant-jwt",
        op: "mint.sub_mismatch",
        message: "runtime mint: the token belongs to another user; refused",
        extra: { userId },
        tags: { sec: "true" },
      },
      userId,
      "mint.sub_mismatch",
    );
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
    );
  }

  // Defensive: the hook is supposed to inject jti (precheck-issued UUID)
  // and override exp/iat. If jti is missing or not UUID-shaped, the hook
  // either didn't fire (unregistered, or auth method drift), OR fired but
  // pass-through'd (e.g., concurrent dashboard OTP stole the intent row,
  // ADR-033 §0.7 race window). In either case our `denied_jti` revocation
  // surface would have no anchor — throw rather than return a half-trusted
  // client. The UUID-shape check (vs typeof-string alone) defends against
  // a future Supabase change that adds a non-UUID natural `jti` claim to
  // pass-through JWTs (would silently bypass denied_jti lookup space).
  // Phase 2.8 adds a parallel startup probe in service.ts so unregistered
  // hook failures surface at boot, not just at mint time.
  const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (
    typeof payload.jti !== "string" ||
    !UUID_RE.test(payload.jti) ||
    typeof payload.exp !== "number"
  ) {
    mirrorWithDebounce(
      null,
      {
        feature: "tenant-jwt",
        op: "mint.jti_missing",
        message: "runtime mint: the token carries no usable jti or exp; is the access-token hook registered?",
        extra: { userId },
      },
      userId,
      "mint.jti_missing",
    );
    throw new RuntimeAuthError(
      "jwt_mint",
      "Authentication unavailable; retry shortly",
    );
  }

  return {
    jwt,
    ttlSec,
    mintedAt: Date.now(),
    jti: payload.jti,
  };
}

/**
 * Build a fresh `SupabaseClient` bound to a tenant-scoped JWT.
 *
 * Private to this module — callers use `getFreshTenantClient` instead so
 * the auto-remint boundary is consistently applied (per Kieran P1.1).
 */
function createTenantClient(jwt: string): SupabaseClient {
  return createClient(serverUrl(), getAnonKey(), {
    global: { headers: { Authorization: `Bearer ${jwt}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

interface CacheEntry {
  jwt: string;
  mintedAt: number;
  ttlSec: number;
  client: SupabaseClient;
  jti: string;
}

/**
 * Process-wide per-userId cache of `Promise<CacheEntry>` (both module copies: see {@link TENANT_JWT_STATE_KEY}).
 *
 * Storing the in-flight Promise (not the resolved value) is the load-
 * bearing dedup: concurrent cold callers (e.g., `Promise.all([lease.getAgentCredential(),
 * getUserServiceTokens(userId)])` at session start) await the same
 * pending mint instead of each consuming a slot from the 60/hr ceiling.
 * The same holds when the entry is stale or denied: one caller starts the
 * remint and the others join it (`getFreshTenantClient`'s loop). That is more
 * than a saving: GoTrue keeps one sign-in token per user, so two overlapping
 * mints void each other's token (#14696).
 * Entries are reminted when `now - mintedAt > ttlSec/4` (Resolution C
 * boundary — TTL/2 under HS256 was halved to TTL/4 to keep cache hit-rate
 * high under the ~750ms generateLink+verifyOtp cost; ≤24 mints/hr/founder
 * stays below the precheck_jwt_mint 60/hour ceiling).
 * In-flight queries holding the previous client reference
 * continue to completion (PostgREST's resultset is unaffected by
 * subsequent header changes).
 */
const cache = tenantJwtState.cache;

/**
 * Test-only seam — replaces the `mintFounderJwt` call inside
 * `getFreshTenantClient`'s cache-miss path for the next call.
 *
 * Required for Test C of `tenant-jwt-deny.tenant-isolation.test.ts`: the
 * deny-check at the cache-miss boundary can only fire when a freshly-
 * minted jti is already on the deny-list — a structurally impossible
 * race under random-UUID minting. The seam lets the test inject a
 * pre-denied jti deterministically.
 *
 * Null default. Production callers MUST NOT use this. Guarded against
 * production use by a `NODE_ENV === "production"` check in
 * `_setMintFnForTest`.
 */
let __mintFnForTest:
  | ((userId: UserId, opts?: MintFounderJwtOpts) => Promise<MintedJwt>)
  | null = null;
export function _setMintFnForTest(
  fn: typeof __mintFnForTest,
): void {
  if (process.env.NODE_ENV === "production") {
    throw new Error(
      "_setMintFnForTest is a test-only seam and must not be called in production",
    );
  }
  __mintFnForTest = fn;
}

/**
 * Test-only seam — overrides the verifyOtp 429-retry config. Pass `null`
 * to restore defaults. Tests use a tiny `baseDelayMs` (e.g. 1ms) so the
 * retry path is exercised without dilating test runtime. Production
 * callers MUST NOT use this.
 */
interface VerifyOtpRetryConfig {
  maxRetries: number;
  baseDelayMs: number;
}
let __verifyOtpRetryConfigForTest: VerifyOtpRetryConfig | null = null;
export function _setVerifyOtpRetryConfigForTest(
  config: VerifyOtpRetryConfig | null,
): void {
  if (process.env.NODE_ENV === "production") {
    throw new Error(
      "_setVerifyOtpRetryConfigForTest is a test-only seam and must not be called in production",
    );
  }
  __verifyOtpRetryConfigForTest = config;
}

function getVerifyOtpRetryConfig(): VerifyOtpRetryConfig {
  return (
    __verifyOtpRetryConfigForTest ?? {
      maxRetries: DEFAULT_VERIFY_OTP_MAX_RETRIES,
      baseDelayMs: DEFAULT_VERIFY_OTP_BASE_DELAY_MS,
    }
  );
}

function sleepMs(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * Reports a mint that ran out of time and returns the error to throw. `callMint`'s timer and a mint that stops itself
 * both use it, because either can come first. The debounce keeps it to one row.
 */
function deadlineExceeded(userId: UserId): RuntimeAuthError {
  mirrorWithDebounce(
    null,
    {
      feature: "tenant-jwt",
      op: "mint.deadline_exceeded",
      message: "runtime mint: no answer within the deadline; giving up",
      extra: { userId, deadlineMs: MINT_DEADLINE_MS },
    },
    userId,
    "mint.deadline_exceeded",
  );
  return new RuntimeAuthError("jwt_mint", "Authentication unavailable; retry shortly");
}

/** One mint, bounded by {@link MINT_DEADLINE_MS}. An abandoned one may still settle; its result is dropped. */
async function callMint(userId: UserId): Promise<MintedJwt> {
  const fn = __mintFnForTest ?? mintFounderJwt;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(deadlineExceeded(userId)), MINT_DEADLINE_MS);
  });
  try {
    return await Promise.race([fn(userId, { ttlSec: DEFAULT_TTL_SEC }), deadline]);
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Cache-eviction guard — delete only if the caller is still the current
 * inflight Promise for `userId`. Two call sites in `getFreshTenantClient`
 * use this: post-mint deny throw, and the trailing `catch` that handles
 * thrown mint failures. Centralizing the
 * referential-equality check prevents subtle drift between them (e.g.,
 * a racing caller installing a fresh `minting` after eviction should
 * NOT be clobbered).
 */
function evictIf(userId: UserId, expected: Promise<CacheEntry>): void {
  if (cache.get(userId) === expected) cache.delete(userId);
}

/**
 * Probe the deny-list for `jti`. Returns `true` iff the row exists.
 *
 * Centralizes the RPC call + Sentry mirror so the cache-hit (falls
 * through to remint) and cache-miss (throws) paths in
 * `getFreshTenantClient` share identical observability.
 *
 * Sentry mirrors use `mirrorWithDebounce` (5-min per-key TTL) so a
 * misconfigured RPC or a sustained revocation campaign cannot bury
 * other signals with thousands of identical events. RPC failures —
 * including thrown errors (network reject, malformed client) — are
 * caught and treated as "not denied" (fail-open) so a transient deny-
 * list outage does not lock out every founder; the Sentry mirror is the
 * durable signal that the deny surface is unreachable. **Why fail-open
 * vs fail-closed:** at the `single-user incident` brand-survival
 * threshold for the closed-preview alpha, the user-impact of a
 * wholesale lockout (every founder loses access until a flake clears)
 * dominates the impact of missed revocation latency (bounded by the
 * cache TTL/4 ≤ 2.5min). Promote to fail-closed via a circuit-breaker if
 * the deny surface drops repeatedly under steady state — Tracked in
 * the deny-list-circuit-breaker follow-up.
 *
 * A lookup that hangs counts as a failure after `RPC_DEADLINE_MS` (#14696).
 * The jti policies of migration 068 still refuse a revoked token on the tables
 * that carry them; `is_workspace_member` has no such check.
 */
async function denyProbe(jti: string, userId: UserId): Promise<boolean> {
  let denied = false;
  try {
    const service = getServiceClient();
    const { data, error } = await withRpcDeadline(service.rpc("is_jti_denied", { p_jti: jti }));
    if (error) {
      mirrorWithDebounce(
        error,
        {
          feature: "tenant-jwt",
          op: "is_jti_denied.error",
          extra: { userId, jti },
        },
        userId,
        "is_jti_denied.error",
      );
      return false;
    }
    denied = data === true;
  } catch (err) {
    // Thrown RPC failure — fall-open same as the `{error}` branch and
    // mirror to Sentry. Without this catch, a thrown deny probe on the
    // cache-hit branch would propagate as an uncaught exception out of
    // `getFreshTenantClient` (a different failure mode from the
    // documented `{error}` path).
    mirrorWithDebounce(
      err,
      {
        feature: "tenant-jwt",
        op: "is_jti_denied.error",
        extra: { userId, jti },
      },
      userId,
      "is_jti_denied.error",
    );
    return false;
  }
  if (denied) {
    mirrorWithDebounce(
      null,
      {
        feature: "tenant-jwt",
        op: "is_jti_denied.deny",
        extra: { userId, jti },
      },
      userId,
      "is_jti_denied.deny",
    );
  }
  return denied;
}

/**
 * Founder-readable revocation status for a given userId. Wraps the
 * `my_revocation_status()` SECURITY DEFINER RPC from mig 068. The RPC
 * returns `(false, NULL, NULL)` for un-denied callers, `(true, denied_at,
 * reason)` for denied callers. Used by ws-handler to discriminate the
 * generic "Authentication unavailable; retry shortly" toast into a
 * `revocation_notice` WS message when the cause is jti-deny.
 *
 * Fail-open semantics (per `cq-silent-fallback-must-mirror-to-sentry`):
 * on RPC error or thrown exception, returns null AND mirrors the error
 * to Sentry. Caller treats null as "could not determine — use generic
 * toast" rather than "definitely not revoked", since the truth-value is
 * unknown.
 *
 * The call goes through `getFreshTenantClient(userId)` rather than the
 * service-role client because the RPC's body uses `auth.uid()` as the
 * scope key — service-role context produces NULL auth.uid() and the
 * RPC raises 28000. The tenant client carries the founder's JWT.
 *
 * #3930 PR-E follow-up.
 */
export interface MyRevocationStatus {
  revoked: boolean;
  deniedAt: string | null;
  reason: string | null;
}

// Test-only injection point so unit tests can substitute the tenant
// client without booting the full mint pipeline. Mirrors
// `_setMintFnForTest` precedent. Default `null` → real path uses
// `getFreshTenantClient(userId)`. Production code MUST NOT call this.
let _revocationStatusTenantFn:
  | ((userId: UserId) => Promise<SupabaseClient>)
  | null = null;

export function _setRevocationStatusTenantFnForTest(
  fn: ((userId: UserId) => Promise<SupabaseClient>) | null,
): void {
  if (process.env.NODE_ENV === "production") {
    throw new Error(
      "_setRevocationStatusTenantFnForTest is a test-only seam and must not be called in production",
    );
  }
  _revocationStatusTenantFn = fn;
}

export async function getMyRevocationStatus(
  userId: UserId,
): Promise<MyRevocationStatus | null> {
  try {
    const tenant = _revocationStatusTenantFn
      ? await _revocationStatusTenantFn(userId)
      : await getFreshTenantClient(userId);
    const { data, error } = await tenant.rpc("my_revocation_status");
    if (error) {
      mirrorWithDebounce(
        error,
        {
          feature: "tenant-jwt",
          op: "my_revocation_status.error",
          extra: { userId },
        },
        userId,
        "my_revocation_status.error",
      );
      return null;
    }
    // RPC returns TABLE(revoked, denied_at, reason) — always a single row.
    const row = Array.isArray(data) && data.length > 0 ? data[0] : null;
    if (!row) return null;
    const typed = row as {
      revoked: boolean;
      denied_at: string | null;
      reason: string | null;
    };
    return {
      revoked: typed.revoked === true,
      deniedAt: typed.denied_at ?? null,
      reason: typed.reason ?? null,
    };
  } catch (err) {
    mirrorWithDebounce(
      err,
      {
        feature: "tenant-jwt",
        op: "my_revocation_status.error",
        extra: { userId },
      },
      userId,
      "my_revocation_status.error",
    );
    return null;
  }
}

/**
 * Get a tenant-scoped Supabase client for the given founder, transparently
 * reminting the underlying JWT when it crosses the TTL/4 freshness
 * boundary.
 *
 * This is the only public boundary call sites should use for tenant-data
 * reads/writes. Long-running tool calls already holding the previous
 * client reference continue to completion; the next call gets a fresh
 * client.
 *
 * @throws {RuntimeAuthError} on remint failure (rate-limit, RPC error,
 *   missing secret).
 */
export async function getFreshTenantClient(
  userId: UserId,
): Promise<SupabaseClient> {
  let inflight = cache.get(userId);

  while (inflight) {
    // Settled or in-flight: we can't synchronously inspect a Promise's state,
    // so await it and then validate its freshness. Cost on a hot path is one
    // extra microtask vs the alternative double-mint.
    const entry = await inflight;
    // Deny-list check FIRST, on every joined entry: a denied jti must not be
    // returned even when the entry is otherwise fresh. On deny: remint (or join
    // a remint), which replaces the entry.
    const denied = await denyProbe(entry.jti, userId);
    if (!denied && Date.now() - entry.mintedAt < (entry.ttlSec * 1000) / 4) {
      // Resolution C (#3363): TTL/4 (was TTL/2 under HS256). The ~750ms
      // p95 generateLink+verifyOtp cost is absorbed at session start
      // (PR-B's ALS lazy-fetch hits cache after the first call). TTL/4
      // = ~150s remint window at ttlSec=600 → ≤24 mints/hour/founder,
      // below the precheck_jwt_mint 60/hour ceiling. See plan §2.5.
      return entry.client;
    }
    // Concurrent-callers note (#14696): N callers may await the same entry and
    // each find it stale or denied. The first to get here breaks out and
    // installs its `minting` below; the others see a NEW entry and join it
    // (why they must: the `cache` docblock).
    const current = cache.get(userId);
    if (!current || current === inflight) break;
    inflight = current;
  }
  // No await between the break and `cache.set`, so exactly one caller mints.

  const minting: Promise<CacheEntry> = (async () => {
    const minted = await callMint(userId);
    return {
      jwt: minted.jwt,
      mintedAt: minted.mintedAt,
      ttlSec: minted.ttlSec,
      client: createTenantClient(minted.jwt),
      jti: minted.jti,
    };
  })();
  cache.set(userId, minting);

  try {
    const entry = await minting;
    // Post-mint deny probe: a freshly-minted jti landing on the deny-list
    // is a near-zero-probability race (random UUID), but the WORM-audit
    // assertion at Art. 5(2) requires the surface to be closed regardless.
    // On deny: evict + throw `RuntimeAuthError("denied_jti")` so the
    // caller gets an explicit auth-domain failure instead of a silently
    // unusable client.
    if (await denyProbe(entry.jti, userId)) {
      evictIf(userId, minting);
      throw new RuntimeAuthError(
        "denied_jti",
        "Authentication unavailable; retry shortly",
      );
    }
    return entry.client;
  } catch (err) {
    // Don't keep a rejected Promise in the cache — every subsequent
    // caller would re-throw the same error without retrying the mint.
    evictIf(userId, minting);
    throw err;
  }
}

/**
 * Test-only introspection — return the `jti` baked into the cached
 * entry. Returns `null` if no cache entry exists.
 *
 * Reads through the same Promise<CacheEntry> the production path consults,
 * so concurrent test setup that races with a mint sees a consistent view.
 * Production callers MUST NOT use this. Guarded against production use
 * by a `NODE_ENV === "production"` check.
 */
export async function _peekCachedJti(userId: UserId): Promise<string | null> {
  if (process.env.NODE_ENV === "production") {
    throw new Error(
      "_peekCachedJti is a test-only seam and must not be called in production",
    );
  }
  const inflight = cache.get(userId);
  if (!inflight) return null;
  const entry = await inflight;
  return entry.jti;
}

/**
 * Test-only cache reset. Public so unit tests can isolate state without
 * touching internals. Callers in production code MUST NOT use this.
 */
export function _resetTenantCache(): void {
  cache.clear();
  emailCache.clear();
}
