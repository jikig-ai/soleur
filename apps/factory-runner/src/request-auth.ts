/**
 * Request authentication (plan "Runner request pipeline", steps 3-5). Step 3 runs the shared,
 * nonce-free `verifyCanonicalHmacSignature` (signature plus ±300 s skew) and records nothing;
 * a request that fails it gets an unsigned `401 invalid_signature`, so the runner is never a
 * signing oracle over an attacker-chosen nonce and opKey. Steps 4 (fresh store) and 5 (nonce
 * seen) are synchronous reads done by the server right before the route decision.
 *
 * Canonical fields: `soleur-op-key` and `x-soleur-execution-epoch` headers, as the Worker sends
 * them. On `/v1/purge` the canonical opKey is `purge:<tenantIdHash>` and the epoch `0`: when the
 * headers are absent they are derived from the body; when present, the route handler requires
 * them to equal the derived values.
 */

import type { IncomingHttpHeaders } from "node:http";

import { verifyCanonicalHmacSignature, type SignedRequestRef } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import { isRecord } from "../../factory-orchestrator/contract/bytes.ts";
import {
  NONCE_MIN_LENGTH,
  PURGE_EXECUTION_EPOCH,
  RUNNER_PATHS,
  SHA256_HEX_RE,
  WIRE_HEADERS,
  type RunnerErrorCode,
  type RunnerRoute,
  type WireScalar,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import type { CallbackDelivery } from "./callbacks.ts";
import type { Clock, StageRunner } from "./stage-runner.ts";
import type { RunnerStore } from "./store.ts";

/** A request that passed step 3. */
export interface VerifiedRequest {
  readonly route: RunnerRoute;
  readonly nonce: string;
  readonly timestampSec: string;
  /** The request timestamp in milliseconds. */
  readonly tsMs: number;
  /** The canonical opKey the signature covered. */
  readonly opKey: string;
  /** The canonical execution epoch text the signature covered. */
  readonly executionEpoch: string;
  /** The raw `soleur-op-key` header (`null` when absent). */
  readonly opKeyHeader: string | null;
  /** The raw `x-soleur-execution-epoch` header (`null` when absent). */
  readonly executionEpochHeader: string | null;
  /** The reference a signed response is bound to. */
  readonly ref: SignedRequestRef;
}

/**
 * Reads one header as a single string (`null` when absent or repeated).
 *
 * @param headers - Node's incoming headers (names lowercased).
 * @param name - The lowercase header name.
 */
export function headerValue(headers: IncomingHttpHeaders, name: string): string | null {
  const value = headers[name];
  return typeof value === "string" ? value : null;
}

function purgeHashFromBody(bodyBytes: Uint8Array): string | null {
  try {
    const parsed: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bodyBytes));
    if (!isRecord(parsed)) return null;
    const hash = parsed["tenantIdHash"];
    return typeof hash === "string" && SHA256_HEX_RE.test(hash) ? hash : null;
  } catch {
    return null;
  }
}

/**
 * Pipeline step 3: verifies the signature and skew with the dispatch secret.
 *
 * @param input.route - The pinned route.
 * @param input.headers - Incoming headers.
 * @param input.bodyBytes - The exact body bytes read (within the 64 KiB cap).
 * @param input.secret - `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`.
 * @param input.nowMs - The runner's clock.
 * @returns The verified request, or `invalid_signature` (which also covers a bad skew).
 */
export async function verifyRunnerRequest(input: {
  readonly route: RunnerRoute;
  readonly headers: IncomingHttpHeaders;
  readonly bodyBytes: Uint8Array;
  readonly secret: string;
  readonly nowMs: number;
}): Promise<{ readonly ok: true; readonly request: VerifiedRequest } | { readonly ok: false; readonly code: "invalid_signature" }> {
  const { route, headers, bodyBytes } = input;
  const signatureHex = headerValue(headers, WIRE_HEADERS.signature);
  const timestampSec = headerValue(headers, WIRE_HEADERS.timestamp);
  const nonce = headerValue(headers, WIRE_HEADERS.nonce);
  const opKeyHeader = headerValue(headers, WIRE_HEADERS.opKey);
  const executionEpochHeader = headerValue(headers, WIRE_HEADERS.executionEpoch);
  if (signatureHex === null || timestampSec === null || nonce === null || nonce.length < NONCE_MIN_LENGTH) {
    return { ok: false, code: "invalid_signature" };
  }
  let opKey: string | null = opKeyHeader;
  let executionEpoch: string | null = executionEpochHeader;
  if (route === "purge") {
    const hash = purgeHashFromBody(bodyBytes);
    opKey ??= hash === null ? null : `purge:${hash}`;
    executionEpoch ??= PURGE_EXECUTION_EPOCH;
  }
  if (opKey === null || executionEpoch === null) return { ok: false, code: "invalid_signature" };
  const path = RUNNER_PATHS[route];
  const result = await verifyCanonicalHmacSignature({
    secret: input.secret,
    direction: "worker-to-runner",
    method: "POST",
    path,
    timestampSec,
    nonce,
    opKey,
    executionEpoch,
    bodyBytes,
    signatureHex,
    nowMs: input.nowMs,
  });
  if (!result.ok) return { ok: false, code: "invalid_signature" };
  return {
    ok: true,
    request: {
      route,
      nonce,
      timestampSec,
      tsMs: Number.parseInt(timestampSec, 10) * 1000,
      opKey,
      executionEpoch,
      opKeyHeader,
      executionEpochHeader,
      ref: { method: "POST", path, nonce, opKey, executionEpoch },
    },
  };
}

/**
 * A route handler's answer. `signed` bodies are `{status, opKey, ...extra}` signed
 * `runner-to-worker-response`; `unsigned` bodies are `{"code"}`. The server logs one
 * `request_refused` line for every answer with a non-null `code`.
 */
export type RouteOutcome =
  | {
      readonly kind: "signed";
      readonly status: number;
      readonly code: RunnerErrorCode | null;
      readonly extra: Readonly<Record<string, WireScalar>>;
    }
  | {
      readonly kind: "unsigned";
      readonly status: number;
      readonly code: RunnerErrorCode;
      readonly headers?: Readonly<Record<string, string>>;
    };

/** Test-only fault seams for the accept transaction (FR-7). */
export interface RouteFaults {
  /** Called between the `ops` insert and the nonce insert of the accept transaction. */
  readonly afterOpsInsert?: () => void;
}

/** What every route decision reads and writes. */
export interface RouteContext {
  readonly store: RunnerStore;
  readonly clock: Clock;
  readonly stages: StageRunner;
  readonly deliveries: CallbackDelivery;
  readonly workspaceRoot: string;
  readonly faults?: RouteFaults;
}

/** Shorthand for a signed refusal. */
export function signedRefusal(status: number, code: RunnerErrorCode): RouteOutcome {
  return { kind: "signed", status, code, extra: { code } };
}

/** Shorthand for an unsigned refusal. */
export function unsignedRefusal(status: number, code: RunnerErrorCode, headers?: Readonly<Record<string, string>>): RouteOutcome {
  return headers === undefined ? { kind: "unsigned", status, code } : { kind: "unsigned", status, code, headers };
}
