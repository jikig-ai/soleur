/**
 * Shared 9-field canonical HMAC-SHA256 for the factory-orchestrator Worker and the factory
 * runner (ADR-344 §2.3.1, ADR-352 D4/D5). Both sides import this one module, and both suites
 * run the golden vectors in `./fixtures/canonical-hmac-golden-vectors.json`.
 *
 * Canonical input: nine fields joined by LF with no trailing newline: domain (default
 * `soleur-factory/v1`), direction, METHOD (uppercased), path, timestampSec, nonce, opKey,
 * executionEpoch, and the lowercase hex SHA-256 of the body.
 *
 * Web Crypto and `TextEncoder` only, and imports only `./bytes.ts`, so the module runs under
 * workerd, Bun and Node 24 type stripping alike.
 */

import { CONTROL_OR_SEP_RE, UTF8_ENCODER, bytesToHex, hexToBytes, isRecord } from "./bytes.ts";
import { NONCE_MAX_LENGTH } from "./runner-wire.ts";

/** Allowed clock skew between signer and verifier: ±300 s. Nonces are kept for twice this. */
export const TIMESTAMP_SKEW_MS = 300_000;

/** Domain used when a caller passes none (field 1 of the canonical input). */
export const DEFAULT_HMAC_DOMAIN = "soleur-factory/v1";

/**
 * Direction of a signed message (field 2 of the canonical input). Each direction is a separate
 * signing context, so a signature made for one never verifies for another.
 *
 * - `worker-to-runner`: Worker requests to the runner (dispatch, reconcile, purge).
 * - `runner-to-worker`: runner stage callbacks to the Worker.
 * - `worker-to-do`: Worker calls into its Durable Objects.
 * - `control-plane-to-worker`: control-plane calls into the Worker.
 * - `runner-to-worker-response`: the runner's signed responses (ADR-352 D5, T5).
 */
export type HmacDirection =
  | "worker-to-runner"
  | "runner-to-worker"
  | "worker-to-do"
  | "control-plane-to-worker"
  | "runner-to-worker-response";

/**
 * Exhaustive runtime list of canonical HMAC directions (`tsc` enforces one key per
 * `HmacDirection` member); both golden-vector suites assert the fixture covers every key.
 */
export const HMAC_DIRECTIONS: Readonly<Record<HmacDirection, true>> = {
  "worker-to-runner": true,
  "runner-to-worker": true,
  "worker-to-do": true,
  "control-plane-to-worker": true,
  "runner-to-worker-response": true,
};

/** Async-compatible replay protection store (isolate-local, or durable in a DO, Postgres or SQLite). */
export interface NonceReplayStore {
  /**
   * Records `nonce` for `ttlMs` and reports whether it was fresh.
   *
   * @returns `true` when the nonce was unseen (and is now recorded), `false` on a replay.
   */
  checkAndRecord(nonce: string, nowMs: number, ttlMs: number): boolean | Promise<boolean>;
}

/** Bounded TTL store preventing unbounded isolate memory growth for nonces and dedup keys. */
export class BoundedNonceStore implements NonceReplayStore {
  private readonly maxEntries: number;
  private readonly seen = new Map<string, number>();

  /**
   * @param maxEntries - Capacity; once full, expired entries are evicted first, then the oldest.
   */
  constructor(maxEntries = 10_000) {
    this.maxEntries = maxEntries;
  }

  /** Reports whether `nonce` is recorded and unexpired at `nowMs` (an expired entry is dropped). */
  has(nonce: string, nowMs: number): boolean {
    const expiresAt = this.seen.get(nonce);
    if (expiresAt === undefined) return false;
    if (expiresAt <= nowMs) {
      this.seen.delete(nonce);
      return false;
    }
    return true;
  }

  /** Records `nonce` until `nowMs + ttlMs`, evicting to stay within capacity. */
  record(nonce: string, nowMs: number, ttlMs = TIMESTAMP_SKEW_MS * 2): void {
    if (this.seen.size >= this.maxEntries) {
      // Stop on the first unexpired front entry (O(1) amortized under fixed-TTL monotonic insertion).
      for (const [k, exp] of this.seen.entries()) {
        if (exp <= nowMs) {
          this.seen.delete(k);
        } else {
          break;
        }
      }
      while (this.seen.size >= this.maxEntries) {
        const oldest = this.seen.keys().next();
        if (oldest.done) break;
        this.seen.delete(oldest.value);
      }
    }
    this.seen.set(nonce, nowMs + ttlMs);
  }

  /** {@inheritDoc NonceReplayStore.checkAndRecord} */
  checkAndRecord(nonce: string, nowMs: number, ttlMs = TIMESTAMP_SKEW_MS * 2): boolean {
    if (this.has(nonce, nowMs)) {
      return false;
    }
    this.record(nonce, nowMs, ttlMs);
    return true;
  }
}

const HMAC_KEY_CACHE = new Map<string, Promise<CryptoKey>>();

function importHmacKey(secret: string): Promise<CryptoKey> {
  const cached = HMAC_KEY_CACHE.get(secret);
  if (cached !== undefined) {
    return cached;
  }
  if (HMAC_KEY_CACHE.size >= 32) {
    HMAC_KEY_CACHE.clear();
  }
  const encoded = UTF8_ENCODER.encode(secret);
  const rawBuf = new Uint8Array(new ArrayBuffer(encoded.byteLength));
  rawBuf.set(encoded);
  const promise = crypto.subtle.importKey(
    "raw",
    rawBuf,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign", "verify"],
  );
  HMAC_KEY_CACHE.set(secret, promise);
  return promise;
}

/**
 * Lowercase hex SHA-256 of `bytes` (Web Crypto).
 *
 * @param bytes - The bytes to hash; copied into a fresh ArrayBuffer before digesting.
 * @returns 64 lowercase hex characters.
 */
export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const copy = new Uint8Array(new ArrayBuffer(bytes.byteLength));
  copy.set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  return bytesToHex(new Uint8Array(digest));
}

/**
 * Pseudonymous tenant identifier (GDPR Art. 4(5)): unsalted lowercase hex SHA-256 of the UTF-8
 * tenant id, with no trimming or case folding. It is byte for byte the hash the Worker's
 * erased-tenant tombstone key (`v1/erased-tenants/<hash>.tombstone`) already uses, so live
 * tombstones keep resolving; the runner stores and logs only this value (ADR-352 D9).
 *
 * @param tenantId - The raw tenant id, exactly as carried in the envelope.
 * @returns 64 lowercase hex characters.
 */
export async function tenantIdHash(tenantId: string): Promise<string> {
  return sha256Hex(UTF8_ENCODER.encode(tenantId));
}

/**
 * Pseudonymous project identifier (F21): the same unsalted SHA-256 hex as {@link tenantIdHash},
 * applied to the raw project id. The runner stores `project_id_hash`, never the raw id.
 *
 * @param projectId - The raw project id, exactly as carried in the envelope.
 * @returns 64 lowercase hex characters.
 */
export async function projectIdHash(projectId: string): Promise<string> {
  return sha256Hex(UTF8_ENCODER.encode(projectId));
}

/** The nine canonical fields, with the body already reduced to its SHA-256 hex. */
export interface CanonicalHmacFields {
  /** Field 1; defaults to {@link DEFAULT_HMAC_DOMAIN}. */
  readonly domain?: string;
  /** Field 2. */
  readonly direction: HmacDirection;
  /** Field 3; uppercased by the builder. */
  readonly method: string;
  /** Field 4: the URL pathname, never the query. */
  readonly path: string;
  /** Field 5: Unix seconds as decimal text. */
  readonly timestampSec: string;
  /** Field 6. */
  readonly nonce: string;
  /** Field 7 (`purge:<tenantIdHash>` on the purge route). */
  readonly opKey: string;
  /** Field 8: decimal text (`0` on the purge route). */
  readonly executionEpoch: string;
  /** Field 9: lowercase hex SHA-256 of the body bytes. */
  readonly bodySha256Hex: string;
}

/**
 * Builds the canonical pre-image: the nine fields joined by LF, no trailing newline, UTF-8.
 * It does not check its fields: {@link verifyCanonicalHmacSignature} refuses a control character
 * or separator in any free-form field, so an ambiguous pre-image never verifies.
 *
 * @param fields - The canonical fields; `method` is uppercased and a missing `domain` defaults.
 * @returns The UTF-8 bytes of the canonical input, in a fresh ArrayBuffer.
 */
export function buildCanonicalHmacInput(fields: CanonicalHmacFields): Uint8Array<ArrayBuffer> {
  const canonical = [
    fields.domain ?? DEFAULT_HMAC_DOMAIN,
    fields.direction,
    fields.method.toUpperCase(),
    fields.path,
    fields.timestampSec,
    fields.nonce,
    fields.opKey,
    fields.executionEpoch,
    fields.bodySha256Hex,
  ].join("\n");
  const encoded = UTF8_ENCODER.encode(canonical);
  const copy = new Uint8Array(new ArrayBuffer(encoded.byteLength));
  copy.set(encoded);
  return copy;
}

/** Signing input: the canonical fields with raw body bytes, plus the shared secret. */
export interface CanonicalHmacSignInput {
  /** Field 1; defaults to {@link DEFAULT_HMAC_DOMAIN}. */
  readonly domain?: string;
  /** HMAC key material, used as its UTF-8 bytes. */
  readonly secret: string;
  readonly direction: HmacDirection;
  readonly method: string;
  readonly path: string;
  readonly timestampSec: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  /** The exact bytes sent on the wire; hashed into field 9. */
  readonly bodyBytes: Uint8Array;
}

/**
 * Computes the 9-field directional canonical HMAC-SHA256 hex digest using Web Crypto.
 *
 * @param input - Secret, canonical fields and the exact body bytes.
 * @returns 64 lowercase hex characters, sent as `x-soleur-signature`.
 */
export async function createCanonicalHmacHeader(input: CanonicalHmacSignInput): Promise<string> {
  const bodyHash = await sha256Hex(input.bodyBytes);
  const key = await importHmacKey(input.secret);
  const payload = buildCanonicalHmacInput({
    ...(input.domain !== undefined ? { domain: input.domain } : {}),
    direction: input.direction,
    method: input.method,
    path: input.path,
    timestampSec: input.timestampSec,
    nonce: input.nonce,
    opKey: input.opKey,
    executionEpoch: input.executionEpoch,
    bodySha256Hex: bodyHash,
  });
  const sigBuf = await crypto.subtle.sign("HMAC", key, payload);
  return bytesToHex(new Uint8Array(sigBuf));
}

/** Result of the nonce-free signature check. */
export type HmacSignatureVerifyResult =
  | { readonly ok: true }
  | { readonly ok: false; readonly reason: "invalid_signature" | "timestamp_out_of_window" };

/** Result of {@link verifyCanonicalHmacHeader}: the signature result plus `nonce_replay`. */
export type HmacVerifyResult =
  | { readonly ok: true }
  | { readonly ok: false; readonly reason: "invalid_signature" | "timestamp_out_of_window" | "nonce_replay" };

/** Verification input: the signing input plus the received signature and the verifier's clock. */
export interface CanonicalHmacVerifyInput extends CanonicalHmacSignInput {
  /** The received `x-soleur-signature` value. */
  readonly signatureHex: string;
  /** The verifier's current time in milliseconds. */
  readonly nowMs: number;
}

/**
 * Verifies the 9-field directional canonical HMAC-SHA256 signature and the ±300 s skew, with
 * no nonce store (ADR-352 request pipeline step 3). It records nothing, so the runner can run
 * it before its own durable nonce check, and never signs a response to a request that failed it.
 *
 * Malformed inputs (timestamp not 9-12 digits, empty or over-128-character nonce, a control
 * character or line/paragraph separator in the domain, method, path, nonce, opKey or
 * executionEpoch, a signature that is not 32 bytes of hex) report `invalid_signature`.
 * `direction` is not checked: it is a compile-time literal at every call site. The comparison is
 * Web Crypto's constant-time `verify`.
 *
 * @param input - Secret, canonical fields, body bytes, the received signature and `nowMs`.
 * @returns `{ ok: true }`, or `{ ok: false, reason }`.
 * @throws Only if Web Crypto itself rejects (for example an unusable key); malformed or forged
 *   input never throws.
 */
export async function verifyCanonicalHmacSignature(input: CanonicalHmacVerifyInput): Promise<HmacSignatureVerifyResult> {
  if (
    !/^\d{9,12}$/.test(input.timestampSec) ||
    input.nonce.length === 0 ||
    input.nonce.length > NONCE_MAX_LENGTH ||
    CONTROL_OR_SEP_RE.test(input.domain ?? DEFAULT_HMAC_DOMAIN) ||
    CONTROL_OR_SEP_RE.test(input.method) ||
    CONTROL_OR_SEP_RE.test(input.path) ||
    CONTROL_OR_SEP_RE.test(input.nonce) ||
    CONTROL_OR_SEP_RE.test(input.opKey) ||
    CONTROL_OR_SEP_RE.test(input.executionEpoch)
  ) {
    return { ok: false, reason: "invalid_signature" };
  }

  const tsMs = Number.parseInt(input.timestampSec, 10) * 1000;
  if (!Number.isFinite(tsMs) || Math.abs(input.nowMs - tsMs) > TIMESTAMP_SKEW_MS) {
    return { ok: false, reason: "timestamp_out_of_window" };
  }

  const sigBytes = hexToBytes(input.signatureHex);
  if (sigBytes === null || sigBytes.byteLength !== 32) {
    return { ok: false, reason: "invalid_signature" };
  }

  const bodyHash = await sha256Hex(input.bodyBytes);
  const key = await importHmacKey(input.secret);
  const payload = buildCanonicalHmacInput({
    ...(input.domain !== undefined ? { domain: input.domain } : {}),
    direction: input.direction,
    method: input.method,
    path: input.path,
    timestampSec: input.timestampSec,
    nonce: input.nonce,
    opKey: input.opKey,
    executionEpoch: input.executionEpoch,
    bodySha256Hex: bodyHash,
  });

  const valid = await crypto.subtle.verify("HMAC", key, sigBytes, payload);
  if (!valid) {
    return { ok: false, reason: "invalid_signature" };
  }
  return { ok: true };
}

/**
 * Verifies the 9-field directional canonical HMAC-SHA256 signature via constant-time
 * Web Crypto `crypto.subtle.verify`, enforcing `±300s` skew and nonce replay defense.
 * Records nonces ONLY after cryptographic verification succeeds to prevent unauthenticated DoS.
 * It is {@link verifyCanonicalHmacSignature} followed by `nonceStore.checkAndRecord`.
 *
 * @param input - As for {@link verifyCanonicalHmacSignature}, plus the replay store.
 * @returns `{ ok: true }`, or `{ ok: false, reason }` (`nonce_replay` on a seen nonce).
 * @throws When Web Crypto rejects, or when `nonceStore.checkAndRecord` throws or rejects (for
 *   example a durable store that is unavailable); callers map that to their own 5xx.
 */
export async function verifyCanonicalHmacHeader(
  input: CanonicalHmacVerifyInput & { readonly nonceStore: BoundedNonceStore | NonceReplayStore },
): Promise<HmacVerifyResult> {
  const signature = await verifyCanonicalHmacSignature(input);
  if (!signature.ok) {
    return signature;
  }
  const fresh = await input.nonceStore.checkAndRecord(input.nonce, input.nowMs, TIMESTAMP_SKEW_MS * 2);
  if (!fresh) {
    return { ok: false, reason: "nonce_replay" };
  }
  return { ok: true };
}

/** The request fields a signed response is bound to (ADR-352 D5, T5). */
export interface SignedRequestRef {
  /** The request's method. */
  readonly method: string;
  /** The request's URL pathname. */
  readonly path: string;
  /** The request's nonce, echoed into the response's canonical input. */
  readonly nonce: string;
  /** The request's opKey (`purge:<tenantIdHash>` on the purge route). */
  readonly opKey: string;
  /** The request's execution epoch as decimal text (`0` on the purge route). */
  readonly executionEpoch: string;
}

/**
 * Signs a runner response (T5): direction `runner-to-worker-response`, the request's method,
 * path, nonce, opKey and executionEpoch, a fresh timestamp and the response body bytes. The
 * body must be JSON carrying the numeric HTTP `status` and the request's `opKey`
 * (see `buildSignedResponseBody` in `./runner-wire.ts`).
 *
 * @param input - Secret, the request reference, the response's fresh `timestampSec`, the body bytes.
 * @returns The `x-soleur-signature` value for the response.
 */
export async function signCanonicalHmacResponse(input: {
  readonly domain?: string;
  readonly secret: string;
  readonly request: SignedRequestRef;
  readonly timestampSec: string;
  readonly bodyBytes: Uint8Array;
}): Promise<string> {
  return createCanonicalHmacHeader({
    ...(input.domain !== undefined ? { domain: input.domain } : {}),
    secret: input.secret,
    direction: "runner-to-worker-response",
    method: input.request.method,
    path: input.request.path,
    timestampSec: input.timestampSec,
    nonce: input.request.nonce,
    opKey: input.request.opKey,
    executionEpoch: input.request.executionEpoch,
    bodyBytes: input.bodyBytes,
  });
}

/** Result of {@link verifyCanonicalHmacResponse}. */
export type HmacResponseVerifyResult =
  | { readonly ok: true }
  | {
      readonly ok: false;
      readonly reason: "missing_signature" | "invalid_signature" | "timestamp_out_of_window" | "body_binding_mismatch";
    };

/**
 * Verifies a runner's signed response (ADR-352 D5, T5) against the Worker's own request. It
 * rebuilds the canonical input with direction `runner-to-worker-response` and the request's
 * method, path, nonce, opKey and executionEpoch, checks the ±300 s skew and the signature over
 * the raw body bytes, then requires the body to be a JSON record whose numeric `status` equals
 * the HTTP status and whose `opKey` equals the request's. No nonce store is used: the echoed
 * request nonce already binds the response to one request.
 *
 * A missing signature or timestamp header reports `missing_signature`, so the caller can tell
 * an unsigned answer from a forged one.
 *
 * @param input - Secret, the request reference, the HTTP status, the received
 *   `x-soleur-timestamp` and `x-soleur-signature` (or `null` when absent), the raw bounded body
 *   bytes and the verifier's `nowMs`.
 * @returns `{ ok: true }`, or `{ ok: false, reason }`.
 * @throws Only if Web Crypto itself rejects; malformed or forged input never throws.
 */
export async function verifyCanonicalHmacResponse(input: {
  readonly domain?: string;
  readonly secret: string;
  readonly request: SignedRequestRef;
  readonly status: number;
  readonly timestampSec: string | null;
  readonly signatureHex: string | null;
  readonly bodyBytes: Uint8Array;
  readonly nowMs: number;
}): Promise<HmacResponseVerifyResult> {
  if (input.timestampSec === null || input.signatureHex === null || input.signatureHex.length === 0) {
    return { ok: false, reason: "missing_signature" };
  }
  const signature = await verifyCanonicalHmacSignature({
    ...(input.domain !== undefined ? { domain: input.domain } : {}),
    secret: input.secret,
    direction: "runner-to-worker-response",
    method: input.request.method,
    path: input.request.path,
    timestampSec: input.timestampSec,
    nonce: input.request.nonce,
    opKey: input.request.opKey,
    executionEpoch: input.request.executionEpoch,
    bodyBytes: input.bodyBytes,
    signatureHex: input.signatureHex,
    nowMs: input.nowMs,
  });
  if (!signature.ok) {
    return signature;
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(input.bodyBytes));
  } catch {
    return { ok: false, reason: "body_binding_mismatch" };
  }
  if (!isRecord(parsed) || parsed["status"] !== input.status || parsed["opKey"] !== input.request.opKey) {
    return { ok: false, reason: "body_binding_mismatch" };
  }
  return { ok: true };
}
