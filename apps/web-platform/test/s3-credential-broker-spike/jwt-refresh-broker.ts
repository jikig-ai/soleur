/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Offline `600 s` Tenant JWT Refresh
 * Protocol (`RemoteQuery` v1.1 `jwt_refresh` frame, `TTL/4` = `150 s` elapsed, singleflight
 * coalescing, & `<= 100 ms` `denied_jti` fail-closed revocation; CTO T1 & T4).
 *
 * Matches production semantics in `apps/web-platform/lib/supabase/tenant.ts:81-169,624-669,957-963`
 * without importing production modules or modifying S4's archived `test/remote-query-spike/`.
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 */
import { randomUUID } from "node:crypto";
import { z } from "zod/v4";

export const TENANT_JWT_DEFAULT_TTL_SEC = 600;
export const TENANT_JWT_REFRESH_DIVISOR = 4;
export const TENANT_JWT_REFRESH_ELAPSED_SEC = TENANT_JWT_DEFAULT_TTL_SEC / TENANT_JWT_REFRESH_DIVISOR;
export const TENANT_JWT_AUDIENCE = "soleur-runtime" as const;
export const TENANT_JWT_HOURLY_MINT_CEILING = 60;
export const MAX_FRAME_BYTES = 4 * 1024 * 1024;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type S3RuntimeAuthCause = "jwt_mint" | "rotation" | "denied_jti";

export class S3RuntimeAuthError extends Error {
  readonly cause: S3RuntimeAuthCause;

  constructor(cause: S3RuntimeAuthCause, message: string) {
    super(message);
    this.name = "S3RuntimeAuthError";
    this.cause = cause;
  }
}

export function mapS3RuntimeAuthCauseToErrorCode(
  cause: S3RuntimeAuthCause,
): "session_revoked" | "auth_throttled" | "auth_unavailable" {
  switch (cause) {
    case "denied_jti":
      return "session_revoked";
    case "rotation":
      return "auth_throttled";
    case "jwt_mint":
      return "auth_unavailable";
  }
}

/**
 * Proposed Stage-1 `RemoteQuery` v1.1 Parent -> Executor `jwt_refresh` frame (`z.strictObject`).
 * Deliberately carries ONLY the short-lived tenant JWT and expiry metadata — NEVER
 * `SUPABASE_SERVICE_ROLE_KEY`, signing material, GoTrue OTP `hashed_token`, or another tenant's `sub`.
 */
export const JwtRefreshFrameSchema = z.strictObject({
  type: z.literal("jwt_refresh"),
  epoch: z.number().int().positive(),
  jwt: z.string().min(20),
  jti: z.string().regex(UUID_RE),
  expiresAtMs: z.number().int().positive(),
  refreshedAtMs: z.number().int().positive(),
});
export type JwtRefreshFrame = z.infer<typeof JwtRefreshFrameSchema>;

/**
 * S3 spike control-plane revocation notice carrying S4's `runtime_auth_denied_jti` error code
 * (`apps/web-platform/test/remote-query-spike/protocol.ts:28`).
 * Note on Stage-1 wire direction: in S4 `protocol.ts:142-159,216-243`, `FatalFrameSchema` is
 * `Executor -> Parent` only; Stage-1 control-plane revocation either sends S4's existing
 * `Parent -> Executor` `close` frame (`{ type: "close", reason: "runtime_auth_denied_jti" }`)
 * + `SIGTERM`/`SIGKILL` while rejecting the parent `RemoteQuery` iterator directly, or adds a
 * dedicated `jwt_revoked` variant alongside `jwt_refresh` in `ParentToExecutorFrameSchema`.
 */
export const JwtFatalFrameSchema = z.strictObject({
  type: z.literal("fatal"),
  code: z.enum(["runtime_auth_denied_jti", "auth_failed"]),
  message: z.string().min(1).max(512),
});
export type JwtFatalFrame = z.infer<typeof JwtFatalFrameSchema>;

export const BrokerControlFrameSchema = z.discriminatedUnion("type", [
  JwtRefreshFrameSchema,
  JwtFatalFrameSchema,
]);
export type BrokerControlFrame = z.infer<typeof BrokerControlFrameSchema>;

/** 4-byte uint32BE length-prefixed UTF-8 JSON framing matching S4 (`MAX_FRAME_BYTES = 4 MiB`). */
export function encodeLengthPrefixedFrame(frame: BrokerControlFrame): Buffer {
  const payload = Buffer.from(JSON.stringify(frame), "utf8");
  if (payload.length === 0 || payload.length > MAX_FRAME_BYTES) {
    throw new Error(`frame payload exceeds MAX_FRAME_BYTES (${MAX_FRAME_BYTES})`);
  }
  const header = Buffer.allocUnsafe(4);
  header.writeUInt32BE(payload.length, 0);
  return Buffer.concat([header, payload]);
}

export function decodeLengthPrefixedFrame(buf: Buffer): BrokerControlFrame {
  if (buf.length < 4) throw new Error("truncated frame header");
  const len = buf.readUInt32BE(0);
  if (len === 0 || len > MAX_FRAME_BYTES) {
    throw new Error(`invalid frame length: ${len}`);
  }
  if (buf.length !== 4 + len) throw new Error("truncated or trailing frame body");
  const raw: unknown = JSON.parse(buf.subarray(4, 4 + len).toString("utf8"));
  return BrokerControlFrameSchema.parse(raw);
}

export interface DecodedJwtClaims {
  readonly sub: string;
  readonly aud: string;
  readonly role: string;
  readonly jti: string;
  readonly iat: number;
  readonly exp: number;
}

export function decodeJwtPayloadUnsafe(jwt: string): DecodedJwtClaims {
  const parts = jwt.split(".");
  if (parts.length !== 3) {
    throw new S3RuntimeAuthError("jwt_mint", "Malformed JWT segment count");
  }
  const padded =
    parts[1].replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - (parts[1].length % 4)) % 4);
  let parsed: unknown;
  try {
    parsed = JSON.parse(Buffer.from(padded, "base64").toString("utf8"));
  } catch {
    throw new S3RuntimeAuthError("jwt_mint", "Invalid base64url JWT payload");
  }
  if (!parsed || typeof parsed !== "object") {
    throw new S3RuntimeAuthError("jwt_mint", "Non-object JWT payload");
  }
  const obj = parsed as Record<string, unknown>;
  if (
    typeof obj.sub !== "string" ||
    typeof obj.aud !== "string" ||
    typeof obj.role !== "string" ||
    typeof obj.jti !== "string" ||
    typeof obj.iat !== "number" ||
    typeof obj.exp !== "number"
  ) {
    throw new S3RuntimeAuthError("jwt_mint", "Missing required JWT claims");
  }
  return {
    sub: obj.sub,
    aud: obj.aud,
    role: obj.role,
    jti: obj.jti,
    iat: obj.iat,
    exp: obj.exp,
  };
}

function b64url(input: string): string {
  return Buffer.from(input, "utf8")
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

export interface OfflineGoTrueMintStub {
  readonly mintCount: () => number;
  readonly denyJti: (jti: string) => void;
  readonly isJtiDenied: (jti: string) => Promise<boolean>;
  readonly mintViaServiceRoleOffline: (userId: string, nowMs: number, ttlSec: number) => Promise<{
    readonly jwt: string;
    readonly jti: string;
    readonly expSec: number;
    readonly iatSec: number;
    /** Simulated internal service-role OTP hash — MUST NEVER escape control plane into sandbox frames. */
    readonly internalOtpHash: string;
  }>;
}

/**
 * Simulates Supabase GoTrue's offline service-role mint path (`generateLink` + `verifyOtp` +
 * `runtime_jwt_mint_hook`) with ZERO browser session / online WebSocket dependency and a
 * `60 mints/hour` precheck rate-limit ceiling (`tenant.ts:81-106`).
 */
export function createOfflineGoTrueMintStub(opts?: {
  readonly hourlyCeiling?: number;
  readonly mintDelayMs?: number;
}): OfflineGoTrueMintStub {
  const hourlyCeiling = opts?.hourlyCeiling ?? TENANT_JWT_HOURLY_MINT_CEILING;
  const mintDelayMs = opts?.mintDelayMs ?? 0;
  const deniedJtis = new Set<string>();
  const mintTimestampsByUser = new Map<string, number[]>();
  let totalMints = 0;

  return {
    mintCount: () => totalMints,
    denyJti: (jti: string) => {
      deniedJtis.add(jti);
    },
    isJtiDenied: async (jti: string) => deniedJtis.has(jti),
    mintViaServiceRoleOffline: async (userId: string, nowMs: number, ttlSec: number) => {
      if (!UUID_RE.test(userId)) {
        throw new S3RuntimeAuthError("jwt_mint", "Non-UUID userId rejected fail-closed");
      }
      if (mintDelayMs > 0) {
        await new Promise((r) => setTimeout(r, mintDelayMs));
      }
      const cutoff = nowMs - 3_600_000;
      const history = (mintTimestampsByUser.get(userId) ?? []).filter((t) => t > cutoff);
      if (history.length >= hourlyCeiling) {
        throw new S3RuntimeAuthError("rotation", "mint_rate_exceeded (60/hr ceiling)");
      }
      history.push(nowMs);
      mintTimestampsByUser.set(userId, history);
      totalMints += 1;

      const iatSec = Math.floor(nowMs / 1000);
      const expSec = iatSec + ttlSec;
      const jti = randomUUID();
      const header = { alg: "ES256", kid: "s3-synthetic-kid-0001", typ: "JWT" };
      const payload = {
        sub: userId,
        role: "authenticated",
        aud: TENANT_JWT_AUDIENCE,
        iss: "https://s3-synthetic-project.supabase.co/auth/v1",
        iat: iatSec,
        exp: expSec,
        jti,
      };
      const jwt = `${b64url(JSON.stringify(header))}.${b64url(JSON.stringify(payload))}.s3_synthetic_es256_sig`;
      return {
        jwt,
        jti,
        expSec,
        iatSec,
        internalOtpHash: `s3-internal-otp-hash-never-for-sandbox-${randomUUID()}`,
      };
    },
  };
}

interface CachedJwtEntry {
  readonly epoch: number;
  readonly jwt: string;
  readonly jti: string;
  readonly mintedAtMs: number;
  readonly ttlSec: number;
  readonly expiresAtMs: number;
}

/**
 * Control-plane offline Tenant JWT Refresh Broker for a sandboxed executor session.
 * - Requires ZERO online user WebSocket or user refresh token.
 * - Remints proactively when `now() - entry.mintedAtMs >= (entry.ttlSec * 1000) / 4`
 *   (exact `tenant.ts:957` rule: `150 s` elapsed / `450 s` remaining for `600 s` TTL).
 * - Coalesces concurrent requests onto a singleflight mint promise.
 * - Checks `isJtiDenied` on every cache-hit and revocation push, emitting a `fatal`
 *   (`runtime_auth_denied_jti`) frame fail-closed in `<= 100 ms`.
 */
export class OfflineTenantJwtBroker {
  private readonly userId: string;
  private readonly ttlSec: number;
  private readonly mintStub: OfflineGoTrueMintStub;
  private readonly now: () => number;
  private readonly onFrame: (encodedFrame: Buffer) => void;
  private cache: CachedJwtEntry | null = null;
  private inFlightMint: Promise<CachedJwtEntry> | null = null;
  private epoch = 0;
  private revoked = false;

  constructor(opts: {
    readonly userId: string;
    readonly ttlSec?: number;
    readonly mintStub: OfflineGoTrueMintStub;
    readonly now?: () => number;
    readonly onFrame: (encodedFrame: Buffer) => void;
  }) {
    this.userId = opts.userId;
    this.ttlSec = opts.ttlSec ?? TENANT_JWT_DEFAULT_TTL_SEC;
    this.mintStub = opts.mintStub;
    this.now = opts.now ?? (() => Date.now());
    this.onFrame = opts.onFrame;
  }

  /**
   * Returns a valid tenant JWT (serving from cache if age < TTL/4 and not denied, or reminting
   * via singleflight and pushing a `jwt_refresh` frame to the sandbox).
   */
  async ensureFreshJwt(): Promise<JwtRefreshFrame> {
    if (this.revoked) {
      throw new S3RuntimeAuthError("denied_jti", "Session already revoked via denied_jti");
    }

    const nowMs = this.now();
    const refreshThresholdMs = (this.ttlSec * 1000) / TENANT_JWT_REFRESH_DIVISOR; // 150_000 ms for 600 s TTL (tenant.ts:957)

    const cached = this.cache;
    if (cached !== null) {
      if (await this.mintStub.isJtiDenied(cached.jti)) {
        this.emitRevocationFatal("Cached tenant JWT jti was revoked");
        throw new S3RuntimeAuthError("denied_jti", "Cached tenant JWT jti was revoked");
      }
      if (this.revoked) {
        throw new S3RuntimeAuthError("denied_jti", "Session revoked during cache verification");
      }
      const ageMs = nowMs - cached.mintedAtMs;
      if (ageMs < refreshThresholdMs) {
        return {
          type: "jwt_refresh",
          epoch: cached.epoch,
          jwt: cached.jwt,
          jti: cached.jti,
          expiresAtMs: cached.expiresAtMs,
          refreshedAtMs: cached.mintedAtMs,
        };
      }
    }

    // Singleflight coalescing: concurrent callers share one mint promise.
    if (!this.inFlightMint) {
      this.inFlightMint = this.performOfflineMint(nowMs).finally(() => {
        this.inFlightMint = null;
      });
    }
    const entry = await this.inFlightMint;
    if (this.revoked) {
      throw new S3RuntimeAuthError("denied_jti", "Session revoked during offline mint");
    }

    return {
      type: "jwt_refresh",
      epoch: entry.epoch,
      jwt: entry.jwt,
      jti: entry.jti,
      expiresAtMs: entry.expiresAtMs,
      refreshedAtMs: entry.mintedAtMs,
    };
  }

  /**
   * Proactive revocation sweep (called on control-plane revocation event or heartbeat).
   * Measures exact propagation latency to `fatal("runtime_auth_denied_jti")`.
   */
  async checkRevocationNow(): Promise<{ readonly revoked: boolean; readonly latencyMs: number }> {
    const start = performance.now();
    const cached = this.cache;
    if (!cached) return { revoked: this.revoked, latencyMs: performance.now() - start };
    if (await this.mintStub.isJtiDenied(cached.jti)) {
      this.emitRevocationFatal("Tenant JWT jti denied; terminating executor session");
      return { revoked: true, latencyMs: performance.now() - start };
    }
    return { revoked: this.revoked, latencyMs: performance.now() - start };
  }

  /** Validates that a sandbox-presented JWT belongs exclusively to `expectedUserId`. */
  static assertTenantSubMatch(jwt: string, expectedUserId: string): DecodedJwtClaims {
    const claims = decodeJwtPayloadUnsafe(jwt);
    if (claims.sub.toLowerCase() !== expectedUserId.toLowerCase()) {
      throw new S3RuntimeAuthError("jwt_mint", "Cross-tenant JWT sub mismatch refused");
    }
    if (claims.aud !== TENANT_JWT_AUDIENCE) {
      throw new S3RuntimeAuthError("jwt_mint", "Unexpected JWT audience refused");
    }
    if (!UUID_RE.test(claims.jti)) {
      throw new S3RuntimeAuthError("jwt_mint", "Non-UUID jti claim refused");
    }
    return claims;
  }

  private async performOfflineMint(nowMs: number): Promise<CachedJwtEntry> {
    const minted = await this.mintStub.mintViaServiceRoleOffline(this.userId, nowMs, this.ttlSec);
    if (this.revoked) {
      throw new S3RuntimeAuthError("denied_jti", "Session revoked while offline mint was in flight");
    }
    // Validate claims strictly before caching or emitting.
    const claims = OfflineTenantJwtBroker.assertTenantSubMatch(minted.jwt, this.userId);
    if (claims.exp - claims.iat !== this.ttlSec) {
      throw new S3RuntimeAuthError("jwt_mint", `Unexpected TTL: ${claims.exp - claims.iat} !== ${this.ttlSec}`);
    }
    // Verify newly minted jti is NOT denied BEFORE caching or pushing onto the wire.
    if (await this.mintStub.isJtiDenied(claims.jti)) {
      this.emitRevocationFatal("Newly minted tenant JWT jti was revoked");
      throw new S3RuntimeAuthError("denied_jti", "Newly minted tenant JWT jti was revoked");
    }
    if (this.revoked) {
      throw new S3RuntimeAuthError("denied_jti", "Session revoked prior to jwt_refresh emit");
    }

    this.epoch += 1;
    const entry: CachedJwtEntry = {
      epoch: this.epoch,
      jwt: minted.jwt,
      jti: claims.jti,
      mintedAtMs: nowMs,
      ttlSec: this.ttlSec,
      expiresAtMs: claims.exp * 1000,
    };
    this.cache = entry;

    // Emit ONLY sanitized `jwt_refresh` frame — never `internalOtpHash` or service-role key.
    const frame: JwtRefreshFrame = JwtRefreshFrameSchema.parse({
      type: "jwt_refresh",
      epoch: entry.epoch,
      jwt: entry.jwt,
      jti: entry.jti,
      expiresAtMs: entry.expiresAtMs,
      refreshedAtMs: entry.mintedAtMs,
    });
    this.onFrame(encodeLengthPrefixedFrame(frame));
    return entry;
  }

  private emitRevocationFatal(message: string): void {
    if (this.revoked) return;
    this.revoked = true;
    this.cache = null;
    const frame: JwtFatalFrame = JwtFatalFrameSchema.parse({
      type: "fatal",
      code: "runtime_auth_denied_jti",
      message,
    });
    this.onFrame(encodeLengthPrefixedFrame(frame));
  }
}
