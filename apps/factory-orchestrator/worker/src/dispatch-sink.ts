/**
 * Isolated Gate 2 Staging Dispatch Sink Worker (`soleur-factory-dispatch-sink-staging`).
 *
 * Mounted exclusively behind Cloudflare Access (`dispatch-staging.soleur.ai`) via
 * `cloudflare_workers_custom_domain` with `workers.dev` disabled (CTO Ruling T1).
 *
 * Enforces fail-closed defense-in-depth verification (CTO Ruling T2):
 * 1. Runtime binding configuration gate (`503` if unset) + origin, exact path (no query), and method pinning
 * 2. `Cf-Access-Jwt-Assertion` structural (`RS256` header, `kid`, signature size, strict UTF-8) + `aud` + `exp`/`nbf` check (`401`, zero token echo)
 * 3. Streaming 64 KiB `readCapped()` body limit (`413`)
 * 4. 9-field directional `worker-to-runner` HMAC-SHA256 + `±300s` skew + module-scoped nonce replay (`401`)
 * 5. Unconditional `soleur-op-key` validation + closed-allowlist `assertMinimalOrchestratorPayload()` + canonical `opKey`/`executionEpoch` parity (`400`/`422`)
 * 6. Synthetic staging tenant allowlist (`403` on non-synthetic tenant prior to Gate 3 `L1a` sign-off)
 * 7. Returns HTTP 202 Accepted (`cache-control: no-store`) for valid Gate 2 staging dispatches,
 *    signed with direction `runner-to-worker-response` over `{ status: 202, opKey, ... }` (ADR-352 T5)
 */

import {
  CONTROL_OR_SEP_RE,
  GuardRefusalError,
  MAX_ORCHESTRATOR_ENVELOPE_BYTES,
  OP_KEY_RE,
  assertMinimalOrchestratorPayload,
  detectSensitivePatternClass,
  isRecord,
  readCapped,
  type MinimalOrchestratorEnvelope,
  type TelemetrySink,
} from "./contracts.ts";
import { createDefaultSentrySink } from "./telemetry.ts";
import {
  BoundedNonceStore,
  signCanonicalHmacResponse,
  verifyCanonicalHmacHeader,
} from "../../contract/canonical-hmac.ts";
import { WIRE_HEADERS, buildSignedResponseBody } from "../../contract/runner-wire.ts";

const BASE64URL_SEGMENT_RE = /^[A-Za-z0-9_-]+$/;
const MAX_ACCESS_JWT_BYTES = 8 * 1024;
const MIN_ACCESS_JWT_SIG_CHARS = 32;
const NBF_SKEW_MS = 60_000;
const ALLOWED_SYNTHETIC_STAGING_TENANT_ID = "tenant-staging-synthetic";
const STRICT_UTF8_DECODER = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
const DEFAULT_SINK_NONCE_STORE = new BoundedNonceStore(10_000);

/** Runtime bindings and optional test seams for the isolated staging dispatch sink Worker. */
export interface DispatchSinkEnv {
  readonly DISPATCH_ORIGIN: string;
  readonly ACCESS_AUD: string;
  readonly FACTORY_DISPATCH_HMAC_SECRET: string;
  readonly telemetry?: TelemetrySink;
  readonly nowMs?: () => number;
}

type AccessJwtCheckResult =
  | { readonly ok: true }
  | { readonly ok: false; readonly check: "missing_header" | "malformed_jwt" | "aud_mismatch" | "expired" };

function jsonResponse(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json",
      "cache-control": "no-store",
    },
  });
}

function decodeBase64UrlToUtf8(segment: string): string | null {
  if (segment.length === 0 || segment.length % 4 === 1 || !BASE64URL_SEGMENT_RE.test(segment)) {
    return null;
  }
  const normalized = segment.replace(/-/g, "+").replace(/_/g, "/");
  const padLen = (4 - (normalized.length % 4)) % 4;
  const padded = normalized + "=".repeat(padLen);
  let binary: string;
  try {
    binary = atob(padded);
  } catch {
    return null;
  }
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  try {
    return STRICT_UTF8_DECODER.decode(bytes);
  } catch {
    return null;
  }
}

function decodeJwtJsonRecord(segment: string): Record<string, unknown> | null {
  const decoded = decodeBase64UrlToUtf8(segment);
  if (decoded === null) {
    return null;
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(decoded);
  } catch {
    return null;
  }
  return isRecord(parsed) ? parsed : null;
}

function verifyAccessJwtAssertion(
  rawJwt: string | null,
  expectedAud: string,
  nowMs: number,
): AccessJwtCheckResult {
  if (rawJwt === null || rawJwt.length === 0) {
    return { ok: false, check: "missing_header" };
  }
  if (rawJwt.length > MAX_ACCESS_JWT_BYTES || !Number.isFinite(nowMs)) {
    return { ok: false, check: "malformed_jwt" };
  }
  const parts = rawJwt.split(".", 4);
  if (parts.length !== 3) {
    return { ok: false, check: "malformed_jwt" };
  }
  const headerPart = parts[0];
  const payloadPart = parts[1];
  const sigPart = parts[2];
  if (
    headerPart === undefined ||
    payloadPart === undefined ||
    sigPart === undefined ||
    sigPart.length < MIN_ACCESS_JWT_SIG_CHARS ||
    sigPart.length % 4 === 1 ||
    !BASE64URL_SEGMENT_RE.test(sigPart)
  ) {
    return { ok: false, check: "malformed_jwt" };
  }

  const header = decodeJwtJsonRecord(headerPart);
  if (
    header === null ||
    !Object.hasOwn(header, "alg") ||
    header["alg"] !== "RS256" ||
    !Object.hasOwn(header, "kid") ||
    typeof header["kid"] !== "string" ||
    header["kid"].length === 0
  ) {
    return { ok: false, check: "malformed_jwt" };
  }

  const parsed = decodeJwtJsonRecord(payloadPart);
  if (parsed === null || !Object.hasOwn(parsed, "aud") || !Object.hasOwn(parsed, "exp")) {
    return { ok: false, check: "malformed_jwt" };
  }

  const aud = parsed["aud"];
  const audMatches =
    (typeof aud === "string" && aud === expectedAud) ||
    (Array.isArray(aud) && aud.some((item) => typeof item === "string" && item === expectedAud));
  if (!audMatches) {
    return { ok: false, check: "aud_mismatch" };
  }

  const exp = parsed["exp"];
  if (typeof exp !== "number" || !Number.isSafeInteger(exp) || !Number.isFinite(exp * 1000)) {
    return { ok: false, check: "malformed_jwt" };
  }
  if (!(exp * 1000 > nowMs)) {
    return { ok: false, check: "expired" };
  }

  if (Object.hasOwn(parsed, "nbf")) {
    const nbf = parsed["nbf"];
    if (
      typeof nbf !== "number" ||
      !Number.isSafeInteger(nbf) ||
      !Number.isFinite(nbf * 1000) ||
      nbf * 1000 > nowMs + NBF_SKEW_MS
    ) {
      return { ok: false, check: "expired" };
    }
  }

  return { ok: true };
}

function buildDispatchSinkHandler(
  env: DispatchSinkEnv,
  nonceStore: BoundedNonceStore,
): { fetch(request: Request): Promise<Response> } {
  const nowMs = env.nowMs ?? (() => Date.now());
  const sink: TelemetrySink =
    env.telemetry ?? createDefaultSentrySink(nowMs, "factory-dispatch-sink-staging");

  return {
    async fetch(request: Request): Promise<Response> {
      const dispatchOrigin = env.DISPATCH_ORIGIN;
      if (typeof dispatchOrigin !== "string" || dispatchOrigin.length === 0) {
        sink.emit({
          event: "dispatch_sink_not_configured",
          level: "error",
          reason: "sink_not_configured",
          surface: "dispatch_sink",
        });
        return jsonResponse({ reason: "sink_not_configured" }, 503);
      }

      const url = new URL(request.url);
      if (url.origin !== dispatchOrigin) {
        return jsonResponse({ reason: "origin_not_found" }, 404);
      }

      if (url.pathname !== "/v1/dispatch" || url.search !== "") {
        return jsonResponse({ reason: "not_found" }, 404);
      }

      if (request.method !== "POST") {
        return jsonResponse({ reason: "method_not_allowed" }, 405);
      }

      const hmacSecret = env.FACTORY_DISPATCH_HMAC_SECRET;
      const accessAud = env.ACCESS_AUD;
      if (
        typeof hmacSecret !== "string" ||
        hmacSecret.length === 0 ||
        typeof accessAud !== "string" ||
        accessAud.length === 0
      ) {
        sink.emit({
          event: "dispatch_sink_not_configured",
          level: "error",
          reason: "sink_not_configured",
          surface: "dispatch_sink",
        });
        return jsonResponse({ reason: "sink_not_configured" }, 503);
      }

      const currentNowMs = nowMs();
      const accessCheck = verifyAccessJwtAssertion(
        request.headers.get("cf-access-jwt-assertion"),
        accessAud,
        currentNowMs,
      );
      if (!accessCheck.ok) {
        sink.emit({
          event: "dispatch_access_refusal",
          level: "warning",
          reason: "access_assertion_invalid",
          surface: "dispatch_sink",
          extra: { check: accessCheck.check },
        });
        return jsonResponse({ reason: "access_assertion_invalid" }, 401);
      }

      const read = await readCapped(request, MAX_ORCHESTRATOR_ENVELOPE_BYTES);
      if (!read.ok) {
        sink.emit({
          event: "dispatch_payload_refusal",
          level: "warning",
          reason: read.reason,
          surface: "dispatch_sink",
        });
        return jsonResponse({ reason: read.reason }, 413);
      }

      const opKey = request.headers.get(WIRE_HEADERS.opKey) ?? "";
      const headerEpoch = request.headers.get(WIRE_HEADERS.executionEpoch) ?? "";
      const auth = await verifyCanonicalHmacHeader({
        secret: hmacSecret,
        direction: "worker-to-runner",
        method: "POST",
        path: url.pathname,
        timestampSec: request.headers.get(WIRE_HEADERS.timestamp) ?? "",
        nonce: request.headers.get(WIRE_HEADERS.nonce) ?? "",
        opKey,
        executionEpoch: headerEpoch,
        bodyBytes: read.bytes,
        signatureHex: request.headers.get(WIRE_HEADERS.signature) ?? "",
        nowMs: currentNowMs,
        nonceStore,
      });

      if (!auth.ok) {
        sink.emit({
          event: "dispatch_auth_refusal",
          level: "error",
          reason: auth.reason,
          surface: "dispatch_sink",
        });
        return jsonResponse({ reason: auth.reason }, 401);
      }

      if (opKey.length === 0 || opKey.length > 128 || CONTROL_OR_SEP_RE.test(opKey)) {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }
      const opKeySensitive = detectSensitivePatternClass(opKey);
      if (opKeySensitive !== null) {
        sink.emit({
          event: "redaction_refusal",
          level: "error",
          reason: "unredacted_payload_refused",
          surface: "dispatch_sink",
          extra: { patternClass: opKeySensitive },
        });
        return jsonResponse({ reason: "unredacted_payload_refused" }, 422);
      }
      if (!OP_KEY_RE.test(opKey)) {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      let bodyText: string;
      let parsed: unknown;
      try {
        bodyText = STRICT_UTF8_DECODER.decode(read.bytes);
        parsed = JSON.parse(bodyText);
      } catch {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      let cleanPayload: MinimalOrchestratorEnvelope;
      try {
        cleanPayload = assertMinimalOrchestratorPayload(parsed, "dispatch_sink", sink);
      } catch (err) {
        if (err instanceof GuardRefusalError) {
          return jsonResponse({ reason: err.reason }, err.statusCode);
        }
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      const expectedOpKey =
        cleanPayload.opKey ??
        `${cleanPayload.runId}:${cleanPayload.stage ?? "stage"}:${cleanPayload.stageAttempt ?? 1}`;
      if (expectedOpKey !== opKey || String(cleanPayload.executionEpoch ?? 0) !== headerEpoch) {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      if (cleanPayload.tenantId !== ALLOWED_SYNTHETIC_STAGING_TENANT_ID) {
        sink.emit({
          event: "dispatch_tenant_refusal",
          level: "warning",
          reason: "synthetic_tenant_required",
          surface: "dispatch_sink",
          runId: cleanPayload.runId,
        });
        return jsonResponse({ reason: "synthetic_tenant_required" }, 403);
      }

      // T5: the 202 is signed like the runner's, so the Worker verifies one wire in both modes.
      const signedBody = buildSignedResponseBody(202, expectedOpKey, {
        accepted: true,
        surface: "factory-dispatch-sink-staging",
        runId: cleanPayload.runId,
      });
      const responseTimestampSec = String(Math.floor(currentNowMs / 1000));
      const responseSignature = await signCanonicalHmacResponse({
        secret: hmacSecret,
        request: {
          method: "POST",
          path: url.pathname,
          nonce: request.headers.get(WIRE_HEADERS.nonce) ?? "",
          opKey,
          executionEpoch: headerEpoch,
        },
        timestampSec: responseTimestampSec,
        bodyBytes: signedBody.bytes,
      });
      return new Response(signedBody.text, {
        status: 202,
        headers: {
          "content-type": "application/json",
          "cache-control": "no-store",
          [WIRE_HEADERS.timestamp]: responseTimestampSec,
          [WIRE_HEADERS.signature]: responseSignature,
        },
      });
    },
  };
}

/** Creates a dispatch-sink handler with an isolated per-handler nonce store for deterministic unit tests. */
export function createDispatchSinkHandler(
  env: DispatchSinkEnv,
): { fetch(request: Request): Promise<Response> } {
  return buildDispatchSinkHandler(env, new BoundedNonceStore(10_000));
}

/** Cloudflare Workers entrypoint bound to the module-scoped isolate nonce store (`DEFAULT_SINK_NONCE_STORE`). */
export default {
  async fetch(request: Request, env: DispatchSinkEnv): Promise<Response> {
    return buildDispatchSinkHandler(env, DEFAULT_SINK_NONCE_STORE).fetch(request);
  },
};
