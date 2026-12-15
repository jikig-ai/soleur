/**
 * Isolated Gate 2 Staging Dispatch Sink Worker (`soleur-factory-dispatch-sink-staging`).
 *
 * Mounted exclusively behind Cloudflare Access (`dispatch-staging.soleur.ai`) via
 * `cloudflare_workers_custom_domain` with `workers.dev` disabled (CTO Ruling T1).
 *
 * Enforces fail-closed defense-in-depth verification (CTO Ruling T2):
 * 1. Origin (`DISPATCH_ORIGIN`), path (`/v1/dispatch`), and method (`POST`) pinning
 * 2. Configured secret & Access audience gate (`503` if unset)
 * 3. `Cf-Access-Jwt-Assertion` structural + `aud` + `exp` check (`401`, zero token echo)
 * 4. Streaming 64 KiB `readCapped()` body limit (`413`)
 * 5. 9-field directional `worker-to-runner` HMAC-SHA256 + `±300s` skew + module-scoped nonce replay (`401`)
 * 6. Closed-allowlist `assertMinimalOrchestratorPayload()` + header/body `opKey` & `executionEpoch` parity (`400`/`422`)
 * 7. Returns HTTP 202 Accepted (`cache-control: no-store`) for valid Gate 2 staging dispatches
 */

import {
  GuardRefusalError,
  MAX_ORCHESTRATOR_ENVELOPE_BYTES,
  UTF8_DECODER,
  assertMinimalOrchestratorPayload,
  isRecord,
  readCapped,
  type MinimalOrchestratorEnvelope,
  type TelemetryEvent,
  type TelemetrySink,
} from "./contracts.ts";
import { buildSentryCompatibleEvent } from "./index.ts";
import { BoundedNonceStore, verifyCanonicalHmacHeader } from "./workflow.ts";

const BASE64URL_SEGMENT_RE = /^[A-Za-z0-9_-]+$/;
const DEFAULT_SINK_NONCE_STORE = new BoundedNonceStore(10_000);

export interface DispatchSinkEnv {
  readonly DISPATCH_ORIGIN: string;
  readonly ACCESS_AUD: string;
  readonly FACTORY_DISPATCH_HMAC_SECRET: string;
  readonly telemetry?: TelemetrySink;
  readonly nowMs?: () => number;
}

function createDefaultSinkTelemetry(nowMs: () => number): TelemetrySink {
  return {
    emit(event: TelemetryEvent): void {
      const payload = JSON.stringify(buildSentryCompatibleEvent(event, nowMs()));
      if (event.level === "error") {
        console.error(payload);
      } else if (event.level === "warning") {
        console.warn(payload);
      } else {
        console.info(payload);
      }
    },
  };
}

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
  if (segment.length === 0 || !BASE64URL_SEGMENT_RE.test(segment) || segment.length % 4 === 1) {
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
    return UTF8_DECODER.decode(bytes);
  } catch {
    return null;
  }
}

function verifyAccessJwtAssertion(
  rawJwt: string | null,
  expectedAud: string,
  nowMs: number,
): boolean {
  if (rawJwt === null || rawJwt.length === 0) {
    return false;
  }
  const parts = rawJwt.split(".");
  if (parts.length !== 3) {
    return false;
  }
  const headerPart = parts[0];
  const payloadPart = parts[1];
  const sigPart = parts[2];
  if (
    headerPart === undefined ||
    payloadPart === undefined ||
    sigPart === undefined ||
    !BASE64URL_SEGMENT_RE.test(headerPart) ||
    !BASE64URL_SEGMENT_RE.test(payloadPart) ||
    !BASE64URL_SEGMENT_RE.test(sigPart)
  ) {
    return false;
  }

  const decoded = decodeBase64UrlToUtf8(payloadPart);
  if (decoded === null) {
    return false;
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(decoded);
  } catch {
    return false;
  }
  if (!isRecord(parsed)) {
    return false;
  }

  const aud = parsed["aud"];
  const audMatches =
    (typeof aud === "string" && aud === expectedAud) ||
    (Array.isArray(aud) && aud.some((item) => typeof item === "string" && item === expectedAud));
  if (!audMatches) {
    return false;
  }

  const exp = parsed["exp"];
  if (typeof exp !== "number" || !Number.isFinite(exp) || exp * 1000 <= nowMs) {
    return false;
  }

  return true;
}

function buildDispatchSinkHandler(
  env: DispatchSinkEnv,
  nonceStore: BoundedNonceStore,
): { fetch(request: Request): Promise<Response> } {
  const nowMs = env.nowMs ?? (() => Date.now());
  const sink: TelemetrySink = env.telemetry ?? createDefaultSinkTelemetry(nowMs);

  return {
    async fetch(request: Request): Promise<Response> {
      const url = new URL(request.url);
      if (url.origin !== env.DISPATCH_ORIGIN) {
        return jsonResponse({ reason: "origin_not_found" }, 404);
      }

      if (url.pathname !== "/v1/dispatch") {
        return jsonResponse({ reason: "not_found" }, 404);
      }

      if (request.method !== "POST") {
        return jsonResponse({ reason: "method_not_allowed" }, 405);
      }

      if (env.FACTORY_DISPATCH_HMAC_SECRET.length === 0 || env.ACCESS_AUD.length === 0) {
        return jsonResponse({ reason: "sink_not_configured" }, 503);
      }

      const currentNowMs = nowMs();
      const accessAssertion = request.headers.get("cf-access-jwt-assertion");
      if (!verifyAccessJwtAssertion(accessAssertion, env.ACCESS_AUD, currentNowMs)) {
        sink.emit({
          event: "dispatch_access_refusal",
          level: "warning",
          reason: "access_assertion_invalid",
          surface: "dispatch_sink",
        });
        return jsonResponse({ reason: "access_assertion_invalid" }, 401);
      }

      const read = await readCapped(request, MAX_ORCHESTRATOR_ENVELOPE_BYTES);
      if (!read.ok) {
        return jsonResponse({ reason: "payload_too_large" }, 413);
      }

      const opKey = request.headers.get("soleur-op-key") ?? "";
      const headerEpoch = request.headers.get("x-soleur-execution-epoch") ?? "";
      const auth = await verifyCanonicalHmacHeader({
        secret: env.FACTORY_DISPATCH_HMAC_SECRET,
        direction: "worker-to-runner",
        method: "POST",
        path: url.pathname,
        timestampSec: request.headers.get("x-soleur-timestamp") ?? "",
        nonce: request.headers.get("x-soleur-nonce") ?? "",
        opKey,
        executionEpoch: headerEpoch,
        bodyBytes: read.bytes,
        signatureHex: request.headers.get("x-soleur-signature") ?? "",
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

      if (opKey.length === 0) {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      let parsed: unknown;
      try {
        parsed = JSON.parse(UTF8_DECODER.decode(read.bytes));
      } catch {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      let cleanPayload: MinimalOrchestratorEnvelope;
      try {
        cleanPayload = assertMinimalOrchestratorPayload(parsed, "workflow", sink);
      } catch (err) {
        if (err instanceof GuardRefusalError) {
          return jsonResponse({ reason: err.reason }, err.statusCode);
        }
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      if (
        (cleanPayload.opKey !== undefined && cleanPayload.opKey !== opKey) ||
        String(cleanPayload.executionEpoch ?? 0) !== headerEpoch
      ) {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }

      return jsonResponse(
        {
          accepted: true,
          surface: "factory-dispatch-sink-staging",
          runId: cleanPayload.runId,
          opKey,
        },
        202,
      );
    },
  };
}

export function createDispatchSinkHandler(
  env: DispatchSinkEnv,
): { fetch(request: Request): Promise<Response> } {
  return buildDispatchSinkHandler(env, new BoundedNonceStore(10_000));
}

export default {
  async fetch(request: Request, env: DispatchSinkEnv): Promise<Response> {
    return buildDispatchSinkHandler(env, DEFAULT_SINK_NONCE_STORE).fetch(request);
  },
};
