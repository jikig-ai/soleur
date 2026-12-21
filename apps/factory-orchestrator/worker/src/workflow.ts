/**
 * Gate 1 Ask #1: Prefix-free bijective Cloudflare Workflows event codec,
 * async Tunnel dispatch signed with the shared 9-field canonical HMAC
 * (`apps/factory-orchestrator/contract/canonical-hmac.ts`, ADR-352 D4) with verified signed
 * runner responses (ADR-352 D5, T5), and FactoryRunWorkflow / CloudflareOrchestratorAdapter.
 */

import {
  CONTROL_OR_SEP_RE,
  GuardRefusalError,
  MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS,
  MAX_STAGE_TIMEOUT_MS,
  UTF8_ENCODER,
  assertHashedCallbackPayload,
  assertMinimalOrchestratorPayload,
  assertStageCallbackPayload,
  isRecord,
  readBoundedResponseBytes,
  readBoundedResponseText,
  type MinimalOrchestratorEnvelope,
  type OrchestratorFactory,
  type OrchestratorProvider,
  type RunState,
  type RunStateRepository,
  type Stage,
  type StageCallbackPayload,
  type TelemetrySink,
} from "./contracts.ts";
import {
  createCanonicalHmacHeader,
  projectIdHash,
  tenantIdHash,
  verifyCanonicalHmacResponse,
} from "../../contract/canonical-hmac.ts";
import {
  DISPATCH_503_BACKOFF_SEC,
  DISPATCH_RETRY_ATTEMPT_BUDGET,
  RETRY_AFTER_MAX_SEC,
  RETRY_BACKOFF_FLOOR_SEC,
  RUNNER_MIN_TIMEOUT_MS,
  WIRE_HEADERS,
  isSignedResponse,
  parseRetryAfterSec,
  parseRunnerResponse,
  validateWireIdentifiers,
  type CallbackReason,
} from "../../contract/runner-wire.ts";

/** Cloudflare Workflows event-type grammar and length limit. */
const CF_EVENT_TYPE_RE = /^[a-zA-Z0-9_][a-zA-Z0-9-_]*$/;
const CF_EVENT_TYPE_MAX_LEN = 100;
const DOMAIN_EVENT_RE = /^[a-zA-Z0-9_][a-zA-Z0-9._-]*$/;
const DEFAULT_DISPATCH_TIMEOUT_MS = 30_000;
const TERMINAL_STATUSES: ReadonlySet<RunState["status"]> = new Set([
  "succeeded",
  "failed",
  "timed_out",
  "cancelled",
]);

/**
 * Bijectively encodes a dotted domain event name into Cloudflare Workflows'
 * `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$` alphabet (<=100 chars) via prefix-free escaping:
 * `_` -> `__`, `-` -> `_-`, `.` -> `-`.
 *
 * Preserves `"stage.completed"` -> `"stage-completed"` and
 * `"approval.spec.approved"` -> `"approval-spec-approved"` with zero collisions.
 */
export function normalizeWorkflowEventType(domainEvent: string): string {
  if (
    domainEvent.length === 0 ||
    CONTROL_OR_SEP_RE.test(domainEvent) ||
    !DOMAIN_EVENT_RE.test(domainEvent)
  ) {
    throw new GuardRefusalError(
      "invalid_event_type",
      400,
      "Domain event type violates allowed grammar",
    );
  }

  let out = "";
  for (let i = 0; i < domainEvent.length; i += 1) {
    const ch = domainEvent[i];
    if (ch === "_") {
      out += "__";
    } else if (ch === "-") {
      out += "_-";
    } else if (ch === ".") {
      out += "-";
    } else if (ch !== undefined) {
      out += ch;
    }
  }

  if (out.length > CF_EVENT_TYPE_MAX_LEN) {
    throw new GuardRefusalError(
      "event_type_too_long",
      400,
      `Normalized workflow event type exceeds ${CF_EVENT_TYPE_MAX_LEN} chars`,
      { length: out.length },
    );
  }
  if (!CF_EVENT_TYPE_RE.test(out)) {
    throw new GuardRefusalError(
      "invalid_event_type",
      400,
      "Normalized workflow event type failed Cloudflare regex",
    );
  }
  return out;
}

/**
 * Exact inverse of `normalizeWorkflowEventType()`.
 */
export function denormalizeWorkflowEventType(encoded: string): string {
  if (encoded.length === 0 || encoded.length > CF_EVENT_TYPE_MAX_LEN || !CF_EVENT_TYPE_RE.test(encoded)) {
    throw new GuardRefusalError("invalid_event_type", 400, "Invalid normalized event type");
  }

  let out = "";
  for (let i = 0; i < encoded.length; i += 1) {
    const ch = encoded[i];
    if (ch === "_") {
      const next = encoded[i + 1];
      if (next === "_") {
        out += "_";
        i += 1;
      } else if (next === "-") {
        out += "-";
        i += 1;
      } else {
        throw new GuardRefusalError("invalid_event_type", 400, "Malformed escape in normalized event type");
      }
    } else if (ch === "-") {
      out += ".";
    } else if (ch !== undefined) {
      out += ch;
    }
  }
  return out;
}

export interface TunnelFetcher {
  fetch(input: Request | string, init?: RequestInit): Promise<Response>;
}

/** The two Worker dispatch modes (`resolveRunnerBridgeConfig` in `runner-tunnel-bridge.ts`). */
export type DispatchMode = "staging_sink" | "hetzner_tunnel";

/** The unsigned 503 codes the runner answers before any write (ADR-352 D5, D6, D8). */
export type StoreUnavailableCode = "nonce_store_fresh" | "state_store_unavailable";

export type DispatchOutcome =
  | { readonly kind: "accepted"; readonly status: 202 }
  | { readonly kind: "unexpected_sync_200"; readonly status: 200 }
  | { readonly kind: "auth_rejected"; readonly status: 401 }
  | { readonly kind: "access_or_waf_blocked"; readonly status: 403 }
  | { readonly kind: "duplicate_in_flight"; readonly status: 409 }
  | { readonly kind: "stale_epoch_rejected"; readonly status: 409 }
  // A newer or older attempt of the same (runId, stage) is running: retried with backoff
  // inside `dispatchWithRetries`, terminal `dispatch_attempt_in_flight` on exhaustion.
  | { readonly kind: "attempt_in_flight"; readonly status: 409 }
  | { readonly kind: "tenant_not_admitted"; readonly status: 422 }
  | { readonly kind: "stage_timeout_exceeds_runner_cap"; readonly status: 400 }
  // 429: retried after `Retry-After` (clamped 15-300 s) within the stage deadline.
  | { readonly kind: "runner_busy"; readonly status: 429; readonly retryAfterSec: number }
  // The 429 loop ran out of attempts or stage time (`dispatch_runner_busy_exhausted`).
  | { readonly kind: "runner_busy_exhausted"; readonly status: 429 }
  // Unsigned 503 with a runner code: retried 15/30/60/120/120 s (F3).
  | { readonly kind: "store_unavailable"; readonly status: 503; readonly code: StoreUnavailableCode }
  // A status the wire table marks signed arrived with a missing or invalid signature (T5).
  | { readonly kind: "response_signature_invalid"; readonly status: number; readonly reason: string }
  // The exhausted-503-loop result; also decodes step results Workflows replays from
  // pre-deploy `staging_sink` runs (429/502/503 were all this kind before ADR-352).
  | { readonly kind: "retryable_upstream"; readonly status: 429 | 502 | 503 }
  | { readonly kind: "reconcile_by_op_key"; readonly status: 502 | 504 | 524 | 0; readonly reason: string }
  | { readonly kind: "transport_or_redirect_error"; readonly reason: string }
  // The Worker refused its own envelope before sending (hetzner_tunnel ingress rules, F21).
  | { readonly kind: "ingress_refused"; readonly reason: string }
  // Produced only by the Worker's own `isTenantErased` pre-check (dispatch and redispatch).
  // Saved step results of this kind replay as cancelled without re-reading, because their
  // producer had already confirmed the tombstone; before this PR no runner 410 mapped to this
  // kind and hetzner_tunnel was never deployed (CLO ruling D3, 2026-12-17).
  | { readonly kind: "tenant_erased"; readonly status: 410 }
  // The runner's signed 410 claims an erasure; the Workflow cancels only when the Worker's
  // own tombstone confirms it (DI-1), otherwise it fails as unconfirmed.
  | { readonly kind: "runner_claimed_tenant_erased"; readonly status: 410 }
  | { readonly kind: "unexpected_status"; readonly status: number };

/**
 * Cap on a runner response body read for verification and its `code`: 64 KiB. Written as a
 * literal (not `64 * 1024`) so the bundler drops it from `dist/dispatch-sink.js`, which never
 * uses it.
 */
export const DISPATCH_ERROR_BODY_CAP_BYTES = 65_536;

/** Result of {@link checkHetznerTunnelIngress}. */
export type HetznerIngressCheck =
  | { readonly ok: true }
  | {
      readonly ok: false;
      readonly reason: "timeout_ms_exceeds_hetzner_tunnel_cap" | "op_key_required" | "identifier_embeds_tenant" | "invalid_envelope_value";
      readonly field: string;
    };

/**
 * The `hetzner_tunnel` ingress rules (ADR-352 D11, F21), applied by
 * `CloudflareOrchestratorAdapter.startRun`, `FactoryRunWorkflow.run` and
 * `dispatchStageOverTunnel`: an explicit `opKey` (so the per-attempt fallback derivation is
 * unreachable), `timeoutMs` in `[RUNNER_MIN_TIMEOUT_MS, MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS]`, and
 * the shared identifier validator (segment rule, length cap, no raw tenant id inside).
 */
export function checkHetznerTunnelIngress(params: {
  readonly runId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly stage?: string;
  readonly opKey?: string;
  readonly timeoutMs?: number;
}): HetznerIngressCheck {
  if (params.opKey === undefined || params.opKey.length === 0) {
    return { ok: false, reason: "op_key_required", field: "opKey" };
  }
  if (params.timeoutMs === undefined || !Number.isSafeInteger(params.timeoutMs) || params.timeoutMs < RUNNER_MIN_TIMEOUT_MS) {
    return { ok: false, reason: "invalid_envelope_value", field: "timeoutMs" };
  }
  if (params.timeoutMs > MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS) {
    return { ok: false, reason: "timeout_ms_exceeds_hetzner_tunnel_cap", field: "timeoutMs" };
  }
  if (params.stage === undefined) {
    return { ok: false, reason: "invalid_envelope_value", field: "stage" };
  }
  const ids = validateWireIdentifiers(
    { opKey: params.opKey, runId: params.runId, projectId: params.projectId, stage: params.stage },
    params.tenantId,
  );
  if (!ids.ok) {
    return {
      ok: false,
      reason: ids.code === "identifier_embeds_tenant" ? "identifier_embeds_tenant" : "invalid_envelope_value",
      field: ids.field,
    };
  }
  return { ok: true };
}

/**
 * Reads an unsigned runner error body (the 503 refusals) and returns its `code` when the
 * bounded body is a JSON record whose `code` is a string, else "". No trim or case-fold:
 * callers compare exactly. An unreadable or non-JSON body emits a warning without body text.
 */
async function readUnsignedErrorCode(
  res: Response,
  telemetry: TelemetrySink | undefined,
  runId: string,
): Promise<string> {
  const event = `dispatch_${res.status}_unparseable_body`;
  const bodyRead = await readBoundedResponseText(res, DISPATCH_ERROR_BODY_CAP_BYTES);
  if (!bodyRead.ok) {
    telemetry?.emit({ event, level: "warning", reason: bodyRead.reason, surface: "workflow", runId });
    return "";
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(bodyRead.text);
  } catch {
    telemetry?.emit({ event, level: "warning", surface: "workflow", runId });
    return "";
  }
  return isRecord(parsed) && typeof parsed["code"] === "string" ? parsed["code"] : "";
}

/**
 * Verifies and classifies a dispatch answer whose status has a signed row in the wire table
 * (202, 400, 409, 410, 422). A missing or invalid signature, or a body not bound to this
 * request's status and opKey, is `response_signature_invalid`, except an unsigned 400, which is
 * the runner's unsigned `invalid_envelope` refusal and maps to `unexpected_status` (so the
 * signature alert fires only on a status the table marks signed).
 */
async function classifySignedDispatchAnswer(input: {
  readonly res: Response;
  readonly hmacSecret: string;
  readonly path: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly nowMs: number;
  readonly runId: string;
  readonly telemetry: TelemetrySink | undefined;
}): Promise<DispatchOutcome> {
  const { res } = input;
  const status = res.status;
  const signatureHex = res.headers.get(WIRE_HEADERS.signature);
  const timestampSec = res.headers.get(WIRE_HEADERS.timestamp);
  if (status === 400 && (signatureHex === null || timestampSec === null)) {
    await res.body?.cancel().catch(() => undefined);
    return { kind: "unexpected_status", status };
  }
  const read = await readBoundedResponseBytes(res, DISPATCH_ERROR_BODY_CAP_BYTES);
  if (!read.ok) {
    input.telemetry?.emit({
      event: `dispatch_${status}_unparseable_body`,
      level: "warning",
      reason: read.reason,
      surface: "workflow",
      runId: input.runId,
    });
    input.telemetry?.emit({
      event: "dispatch_response_signature_invalid",
      level: "error",
      reason: read.reason,
      surface: "workflow",
      runId: input.runId,
      extra: { status },
    });
    return { kind: "response_signature_invalid", status, reason: read.reason };
  }
  const verified = await verifyCanonicalHmacResponse({
    secret: input.hmacSecret,
    request: {
      method: "POST",
      path: input.path,
      nonce: input.nonce,
      opKey: input.opKey,
      executionEpoch: input.executionEpoch,
    },
    status,
    timestampSec,
    signatureHex,
    bodyBytes: read.bytes,
    nowMs: input.nowMs,
  });
  if (!verified.ok) {
    input.telemetry?.emit({
      event: "dispatch_response_signature_invalid",
      level: "error",
      reason: verified.reason,
      surface: "workflow",
      runId: input.runId,
      extra: { status },
    });
    return { kind: "response_signature_invalid", status, reason: verified.reason };
  }
  const parsed = parseRunnerResponse(read.bytes, { status, opKey: input.opKey });
  if (!parsed.ok) {
    input.telemetry?.emit({
      event: `dispatch_${status}_unparseable_body`,
      level: "warning",
      reason: parsed.code,
      surface: "workflow",
      runId: input.runId,
    });
    return { kind: "unexpected_status", status };
  }
  const code = parsed.value.code;
  if (!isSignedResponse("dispatch", status, code)) {
    return { kind: "unexpected_status", status };
  }
  switch (code) {
    case null:
      return status === 202 ? { kind: "accepted", status: 202 } : { kind: "unexpected_status", status };
    case "stale_execution_epoch":
      return { kind: "stale_epoch_rejected", status: 409 };
    case "duplicate_in_flight":
      return { kind: "duplicate_in_flight", status: 409 };
    case "attempt_in_flight":
      return { kind: "attempt_in_flight", status: 409 };
    case "tenant_erased":
      return { kind: "runner_claimed_tenant_erased", status: 410 };
    case "tenant_not_admitted":
      return { kind: "tenant_not_admitted", status: 422 };
    case "stage_timeout_exceeds_runner_cap":
      return { kind: "stage_timeout_exceeds_runner_cap", status: 400 };
    // Unsigned or pipeline-only codes: `isSignedResponse` already refused them above.
    case "runner_busy":
    case "nonce_store_fresh":
    case "state_store_unavailable":
    case "invalid_envelope":
    case "invalid_signature":
    case "nonce_replay":
    case "route_not_found":
    case "method_not_allowed":
    case "payload_too_large":
    case "unsupported_media_type":
      return { kind: "unexpected_status", status };
    default: {
      const _exhaustive: never = code;
      throw new Error(`Unhandled runner dispatch code: ${String(_exhaustive)}`);
    }
  }
}

/**
 * Dispatches a stage asynchronously to the Hetzner runner (or the staging sink) over
 * Cloudflare Tunnel + Cloudflare Access + directional 9-field HMAC-SHA256, releasing on a
 * verified signed HTTP 202. Every status the wire table marks signed is verified against this
 * request (T5); in `hetzner_tunnel` mode the envelope must also pass
 * {@link checkHetznerTunnelIngress}.
 */
export async function dispatchStageOverTunnel(input: {
  readonly fetcher: TunnelFetcher;
  readonly dispatchUrl: string;
  readonly accessClientId: string;
  readonly accessClientSecret: string;
  readonly hmacSecret: string;
  readonly nonce: string;
  readonly nowMs: number;
  readonly timeoutMs?: number;
  readonly allowLoopbackHttpForTest?: boolean;
  readonly payload: MinimalOrchestratorEnvelope;
  readonly telemetry?: TelemetrySink;
  readonly mode?: DispatchMode;
}): Promise<DispatchOutcome> {
  const url = new URL(input.dispatchUrl);
  const isLoopback = url.hostname === "127.0.0.1" || url.hostname === "localhost";
  if (url.protocol !== "https:" && !(input.allowLoopbackHttpForTest === true && isLoopback && url.protocol === "http:")) {
    throw new GuardRefusalError(
      "invalid_url_scheme",
      400,
      "Tunnel dispatch URL must use https://",
      { protocol: url.protocol },
    );
  }

  const cleanEnvelope = assertMinimalOrchestratorPayload(input.payload, "workflow", input.telemetry);
  if (input.mode === "hetzner_tunnel") {
    const ingress = checkHetznerTunnelIngress(cleanEnvelope);
    if (!ingress.ok) {
      throw new GuardRefusalError(ingress.reason, 400, "hetzner_tunnel dispatch envelope refused at ingress", {
        field: ingress.field,
      });
    }
  }
  const opKey = cleanEnvelope.opKey ?? `${cleanEnvelope.runId}:${cleanEnvelope.stage ?? "stage"}:${cleanEnvelope.stageAttempt ?? 1}`;
  const executionEpoch = String(cleanEnvelope.executionEpoch ?? 0);
  const timestampSec = String(Math.floor(input.nowMs / 1000));
  const bodyText = JSON.stringify(cleanEnvelope);
  const bodyBytes = UTF8_ENCODER.encode(bodyText);

  const signature = await createCanonicalHmacHeader({
    secret: input.hmacSecret,
    direction: "worker-to-runner",
    method: "POST",
    path: url.pathname,
    timestampSec,
    nonce: input.nonce,
    opKey,
    executionEpoch,
    bodyBytes,
  });

  let res: Response;
  try {
    res = await input.fetcher.fetch(input.dispatchUrl, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(input.timeoutMs ?? DEFAULT_DISPATCH_TIMEOUT_MS),
      headers: {
        "content-type": "application/json",
        "cf-access-client-id": input.accessClientId,
        "cf-access-client-secret": input.accessClientSecret,
        "soleur-op-key": opKey,
        "x-soleur-timestamp": timestampSec,
        "x-soleur-nonce": input.nonce,
        "x-soleur-execution-epoch": executionEpoch,
        "x-soleur-signature": signature,
      },
      body: bodyText,
    });
  } catch (err) {
    if (err instanceof Error && (err.name === "TimeoutError" || err.name === "AbortError")) {
      return { kind: "reconcile_by_op_key", status: 0, reason: "client_dispatch_timeout" };
    }
    return {
      kind: "transport_or_redirect_error",
      reason: err instanceof Error ? err.name : "unknown_transport_error",
    };
  }

  switch (res.status) {
    case 202:
    case 400:
    case 409:
    case 410:
    case 422:
      return classifySignedDispatchAnswer({
        res,
        hmacSecret: input.hmacSecret,
        path: url.pathname,
        nonce: input.nonce,
        opKey,
        executionEpoch,
        nowMs: input.nowMs,
        runId: cleanEnvelope.runId,
        telemetry: input.telemetry,
      });
    case 200:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "unexpected_sync_200", status: 200 };
    case 401:
      // Unsigned by design (invalid_signature / nonce_replay, or an Access refusal): terminal,
      // never `response_signature_invalid`.
      await res.body?.cancel().catch(() => undefined);
      return { kind: "auth_rejected", status: 401 };
    case 403:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "access_or_waf_blocked", status: 403 };
    case 429: {
      const retryAfterSec = parseRetryAfterSec(res.headers.get(WIRE_HEADERS.retryAfter));
      await res.body?.cancel().catch(() => undefined);
      return { kind: "runner_busy", status: 429, retryAfterSec };
    }
    case 502:
      // F9: a 502 can follow an origin that committed the row and lost the 202; reconcile is idempotent.
      await res.body?.cancel().catch(() => undefined);
      return { kind: "reconcile_by_op_key", status: 502, reason: "edge_bad_gateway_502" };
    case 503: {
      const code = await readUnsignedErrorCode(res, input.telemetry, cleanEnvelope.runId);
      if (code === "nonce_store_fresh" || code === "state_store_unavailable") {
        return { kind: "store_unavailable", status: 503, code };
      }
      return { kind: "retryable_upstream", status: 503 };
    }
    case 504:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "reconcile_by_op_key", status: 504, reason: "gateway_timeout" };
    case 524:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "reconcile_by_op_key", status: 524, reason: "cloudflare_edge_timeout_524" };
    default:
      // 530 (no connector) stays terminal here (F9).
      await res.body?.cancel().catch(() => undefined);
      return { kind: "unexpected_status", status: res.status };
  }
}

/**
 * Structural discriminator for Cloudflare Workflows `step.waitForEvent` timeout exceptions.
 * Narrowly matches timeout errors so non-timeout runtime or dispatch exceptions are never
 * silently downgraded into `status: "timed_out"`.
 */
export function isWaitForEventTimeoutError(err: unknown): boolean {
  if (!(err instanceof Error)) {
    return false;
  }
  if (err.name === "WaitForEventTimeoutError" || err.name === "WorkflowTimeoutError") {
    return true;
  }
  return /timed?\s*out\s+waiting\s+for\s+event|event\s+timeout\s+exceeded/i.test(err.message);
}

export interface WorkflowStepPort {
  do<T>(name: string, fn: () => Promise<T>): Promise<T>;
  waitForEvent<T>(
    name: string,
    options: { readonly type: string; readonly timeout: string | number },
  ): Promise<{ readonly payload: T; readonly timestamp: Date; readonly type: string }>;
  /**
   * Durable sleep (`step.sleep`). Every retry backoff is a named sleep step, because Workflows
   * re-run `run()` from the top on resume; a sleep does not count toward the step limit.
   */
  sleep(name: string, durationMs: number): Promise<void>;
}

export interface WorkflowInstancePort {
  readonly id: string;
  sendEvent(event: { readonly type: string; readonly payload: unknown }): Promise<void>;
  terminate(): Promise<void>;
}

export interface WorkflowBindingPort {
  create(options: {
    readonly id: string;
    readonly params: unknown;
    readonly jurisdiction?: string;
  }): Promise<WorkflowInstancePort>;
  get(id: string): Promise<WorkflowInstancePort>;
}

export interface FactoryRunParams {
  readonly runId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly repoId: string;
  readonly stage: Stage;
  readonly stageAttempt: number;
  readonly executionEpoch: number;
  readonly opKey: string;
  readonly timeoutMs: number;
}

/**
 * Read-only external reconciliation probe result for ambiguous 502/504/524/timeout dispatch
 * outcomes (ADR-344 §1.5 guarantee 4, ADR-352 D7). The bridge binds the signed reply to the
 * request (F2): a lower `(executionEpoch, stageAttempt)` is `earlier_attempt_active` (retried,
 * never committed), a higher one `stale_epoch_rejected` (terminal).
 */
export type ExternalReconcileResult =
  | { readonly kind: "found_running"; readonly opKey: string }
  | {
      readonly kind: "found_completed";
      readonly opKey: string;
      readonly outcome: "succeeded" | "failed";
      readonly headSha?: string;
      readonly reason?: CallbackReason;
    }
  | { readonly kind: "not_found"; readonly opKey: string }
  | { readonly kind: "earlier_attempt_active"; readonly opKey: string }
  | { readonly kind: "stale_epoch_rejected"; readonly opKey: string }
  // Signed reconcile 410: cancels only when the Worker's own tombstone confirms (FR-13).
  | { readonly kind: "runner_claimed_tenant_erased"; readonly opKey: string }
  // Unsigned reconcile 503: retried in the Workflow's 15/30/60/120/120 s step loop (F3).
  | { readonly kind: "store_unavailable"; readonly code: StoreUnavailableCode }
  | { readonly kind: "probe_error"; readonly reason: string };

/**
 * Read-only external reconciliation probe port called before retrying an
 * ambiguous `reconcile_by_op_key` Tunnel dispatch.
 */
export interface ExternalReconcilePort {
  reconcileByOpKey(params: {
    readonly runId: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly repoId: string;
    readonly stage: Stage;
    readonly stageAttempt: number;
    readonly executionEpoch: number;
    readonly opKey: string;
  }): Promise<ExternalReconcileResult>;
}

export interface FactoryRunResult {
  readonly status: "succeeded" | "timed_out" | "failed" | "cancelled";
  readonly dispatchOutcome: DispatchOutcome;
  readonly callbackEnvelope?: StageCallbackPayload;
  readonly reconcileResult?: ExternalReconcileResult;
}

type TerminalStatus = "succeeded" | "timed_out" | "failed" | "cancelled";

/**
 * T6 callback and reconcile reason mapping: `timeout` commits `timed_out` / `stage_timeout`;
 * the other reasons commit `failed` / `stage_failed_<reason>`.
 */
export function terminalForCallbackReason(reason: CallbackReason): {
  readonly status: "timed_out" | "failed";
  readonly terminationReason: string;
} {
  switch (reason) {
    case "timeout":
      return { status: "timed_out", terminationReason: "stage_timeout" };
    case "runner_restart_aborted":
      return { status: "failed", terminationReason: "stage_failed_runner_restart_aborted" };
    case "stage_error":
      return { status: "failed", terminationReason: "stage_failed_stage_error" };
    default: {
      const _exhaustive: never = reason;
      throw new Error(`Unhandled callback reason: ${String(_exhaustive)}`);
    }
  }
}

/** The backoff before the k-th (0-based) `attempt_in_flight` retry: 15 s doubling to 300 s. */
function attemptInFlightBackoffSec(k: number): number {
  return Math.min(RETRY_AFTER_MAX_SEC, RETRY_BACKOFF_FLOOR_SEC * 2 ** Math.min(k, 5));
}

/** How a dispatch outcome continues the run at one dispatch site. */
type DispatchContinuation = "wait" | "reconcile" | "cancel_erased" | "runner_claimed_erased" | "fail";

/**
 * Exhaustive classification of a final (post-retry) dispatch outcome. `reconcile_by_op_key`
 * reconciles only at the first site; the redispatch site waits, as it always has.
 */
function continuationFor(outcome: DispatchOutcome, site: "dispatch" | "redispatch"): DispatchContinuation {
  switch (outcome.kind) {
    case "accepted":
    case "duplicate_in_flight":
      return "wait";
    case "reconcile_by_op_key":
      return site === "dispatch" ? "reconcile" : "wait";
    case "tenant_erased":
      return "cancel_erased";
    case "runner_claimed_tenant_erased":
      return "runner_claimed_erased";
    case "unexpected_sync_200":
    case "auth_rejected":
    case "access_or_waf_blocked":
    case "stale_epoch_rejected":
    case "attempt_in_flight":
    case "tenant_not_admitted":
    case "stage_timeout_exceeds_runner_cap":
    case "runner_busy":
    case "runner_busy_exhausted":
    case "store_unavailable":
    case "response_signature_invalid":
    case "retryable_upstream":
    case "transport_or_redirect_error":
    case "ingress_refused":
    case "unexpected_status":
      return "fail";
    default: {
      const _exhaustive: never = outcome;
      throw new Error(`Unhandled dispatch outcome: ${JSON.stringify(_exhaustive)}`);
    }
  }
}

/** Dispatch outcomes that also emit a dedicated alertable event (`dispatch_<kind>`) when committed. */
const DEDICATED_DISPATCH_EVENTS: ReadonlySet<DispatchOutcome["kind"]> = new Set([
  "runner_busy_exhausted",
  "attempt_in_flight",
]);

const NOOP_TELEMETRY: TelemetrySink = {
  emit(): void {
    // intentionally silent default when caller omits telemetry sink
  },
};

/**
 * FactoryRunWorkflow implementing async Tunnel dispatch, API-valid
 * `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })`,
 * step-name memoization across retries, step-wrapped retry loops (`dispatchWithRetries`),
 * external `reconcile-by-opKey` probing on 502/504/524, OCC state commits, and narrowed
 * timeout catch.
 */
export class FactoryRunWorkflow {
  private readonly tunnelFetcher: TunnelFetcher;
  private readonly dispatchUrl: string;
  private readonly accessClientId: string;
  private readonly accessClientSecret: string;
  private readonly hmacSecret: string;
  private readonly runRepo: RunStateRepository;
  private readonly telemetry: TelemetrySink;
  private readonly reconciler: ExternalReconcilePort | undefined;
  private readonly isTenantErased: ((tenantId: string) => Promise<boolean>) | undefined;
  private readonly nowMs: () => number;
  private readonly dispatchMode: DispatchMode;

  constructor(deps: {
    readonly tunnelFetcher: TunnelFetcher;
    readonly dispatchUrl: string;
    readonly accessClientId: string;
    readonly accessClientSecret: string;
    readonly hmacSecret: string;
    readonly runRepo: RunStateRepository;
    readonly telemetry?: TelemetrySink;
    readonly reconciler?: ExternalReconcilePort;
    readonly isTenantErased?: (tenantId: string) => Promise<boolean>;
    readonly nowMs?: () => number;
    readonly dispatchMode?: DispatchMode;
  }) {
    this.tunnelFetcher = deps.tunnelFetcher;
    this.dispatchUrl = deps.dispatchUrl;
    this.accessClientId = deps.accessClientId;
    this.accessClientSecret = deps.accessClientSecret;
    this.hmacSecret = deps.hmacSecret;
    this.runRepo = deps.runRepo;
    this.telemetry = deps.telemetry ?? NOOP_TELEMETRY;
    this.reconciler = deps.reconciler;
    this.isTenantErased = deps.isTenantErased;
    this.nowMs = deps.nowMs ?? (() => Date.now());
    this.dispatchMode = deps.dispatchMode ?? "staging_sink";
  }

  /**
   * Commits a terminal run transition via OCC without clobbering already-terminal
   * runs or newer execution epochs, mirroring conflicts to telemetry.
   */
  private async commitTerminalOutcome(
    params: FactoryRunParams,
    targetStatus: TerminalStatus,
    terminationReason?: string,
    options: { readonly skipTombstoneRecheck?: boolean } = {},
  ): Promise<TerminalStatus> {
    // `skipTombstoneRecheck`: the caller's own tombstone read in this same step failed or had
    // no dependency (DI-1 unconfirmed commit), so a re-read must neither repeat nor flip it.
    const tombstone = options.skipTombstoneRecheck === true ? undefined : this.isTenantErased;
    const current = await this.runRepo.getRun(params.runId);
    if (current === null) {
      if (
        (targetStatus === "cancelled" && terminationReason === "tenant_erased") ||
        (tombstone !== undefined && (await tombstone(params.tenantId)))
      ) {
        // Control-plane Art. 17 cascade may delete the Postgres run row concurrently
        // (including while parked in waitForEvent); terminate gracefully as cancelled.
        if (targetStatus !== "cancelled") {
          this.telemetry.emit({
            event: "workflow_tenant_erased_cancelled",
            level: "warning",
            reason: "tenant_erased",
            surface: "workflow",
            runId: params.runId,
          });
        }
        return "cancelled";
      }
      this.telemetry.emit({
        event: "run_state_missing",
        level: "error",
        reason: "run_not_found",
        surface: "workflow",
        runId: params.runId,
      });
      throw new Error(`RunStateRepository missing run ${params.runId}`);
    }
    if (current.executionEpoch !== params.executionEpoch) {
      this.telemetry.emit({
        event: "workflow_epoch_superseded",
        level: "warning",
        reason: "stale_execution_epoch",
        surface: "workflow",
        runId: params.runId,
      });
      throw new GuardRefusalError(
        "stale_execution_epoch",
        409,
        "Run executionEpoch advanced before workflow outcome commit",
      );
    }
    if (TERMINAL_STATUSES.has(current.status)) {
      if (
        current.status === "succeeded" ||
        current.status === "timed_out" ||
        current.status === "failed" ||
        current.status === "cancelled"
      ) {
        return current.status;
      }
    }

    let effectiveStatus = targetStatus;
    let effectiveReason = terminationReason;
    if (
      effectiveStatus !== "cancelled" &&
      tombstone !== undefined &&
      (await tombstone(params.tenantId))
    ) {
      this.telemetry.emit({
        event: "workflow_tenant_erased_cancelled",
        level: "warning",
        reason: "tenant_erased",
        surface: "workflow",
        runId: params.runId,
      });
      effectiveStatus = "cancelled";
      effectiveReason = "tenant_erased";
    }

    const res = await this.runRepo.transitionRun(params.runId, current.version, {
      status: effectiveStatus,
      ...(effectiveReason !== undefined ? { terminationReason: effectiveReason } : {}),
      updatedAtIso: new Date(this.nowMs()).toISOString(),
    });
    if (!res.ok) {
      this.telemetry.emit({
        event: "run_state_occ_conflict",
        level: "error",
        reason: res.reason,
        surface: "workflow",
        runId: params.runId,
      });
      throw new Error(`RunStateRepository OCC conflict on ${params.runId}: ${res.reason}`);
    }
    return effectiveStatus;
  }

  /**
   * DI-1 (CLO ruling): a runner 410 `tenant_erased` claim cancels the run only when the
   * Worker's own tombstone confirms it. False, a failed read, or no tombstone dependency
   * commits `failed` with the unconfirmed reason (no retry, no deletion): on dispatch
   * `dispatch_runner_erased_unconfirmed` with its own event; on reconcile (FR-13)
   * `reconcile_probe_error` with a `dispatch_reconcile_failed` event. The tombstone read
   * happens inside the commit step, so a replay reuses the saved status instead of re-reading.
   *
   * A thrown tombstone read commits unconfirmed without step retry by design: the outcome
   * asserts no erasure and has no side effect, and a confirmed erasure cascades the run row;
   * contrast the dispatch pre-check, which guards a not-yet-made dispatch (CLO ruling D1).
   */
  private async commitRunnerClaimedErasure(
    params: FactoryRunParams,
    step: WorkflowStepPort,
    commitStepName: string,
    source: "dispatch" | "reconcile" = "dispatch",
  ): Promise<TerminalStatus> {
    return step.do(commitStepName, async () => {
      let tombstone: "erased" | "not_erased" | "error" | "unavailable" = "unavailable";
      if (this.isTenantErased !== undefined) {
        try {
          tombstone = (await this.isTenantErased(params.tenantId)) ? "erased" : "not_erased";
        } catch {
          tombstone = "error";
        }
      }
      // This helper emits its own events only after the commit returns (CTO ruling F1), so a
      // step attempt that throws emits none of them. `commitTerminalOutcome` still emits its
      // own `workflow_tenant_erased_cancelled` before `transitionRun` on the F2 re-check path,
      // so an OCC-conflict retry there can repeat that one event.
      if (tombstone === "erased") {
        const status = await this.commitTerminalOutcome(params, "cancelled", "tenant_erased");
        if (status === "cancelled") {
          this.telemetry.emit({
            event: "workflow_tenant_erased_cancelled",
            level: "warning",
            reason: "tenant_erased",
            surface: "workflow",
            runId: params.runId,
          });
        }
        return status;
      }
      // `not_erased` re-checks at commit (CTO ruling F2): an erasure landing between the two
      // reads commits cancelled (and `commitTerminalOutcome` emits that event). `error` and
      // `unavailable` skip the re-read so a second read can neither repeat nor flip them.
      const unconfirmedReason =
        source === "dispatch" ? "dispatch_runner_erased_unconfirmed" : "reconcile_probe_error";
      const status = await this.commitTerminalOutcome(params, "failed", unconfirmedReason, {
        skipTombstoneRecheck: tombstone !== "not_erased",
      });
      if (status === "failed") {
        this.telemetry.emit(
          source === "dispatch"
            ? {
                event: "dispatch_runner_erased_unconfirmed",
                level: "error",
                reason: `tombstone_${tombstone}`,
                surface: "workflow",
                runId: params.runId,
              }
            : {
                event: "dispatch_reconcile_failed",
                level: "error",
                reason: "reconcile_runner_erased_unconfirmed",
                surface: "workflow",
                runId: params.runId,
                extra: { tombstone },
              },
        );
      }
      return status;
    });
  }

  /**
   * One dispatch attempt, run inside a `step.do`. The tombstone pre-check is re-read inside
   * every attempt step. The callback never throws for a dispatch failure (refusals become
   * `ingress_refused`, anything else `transport_or_redirect_error`), so the platform's default
   * step retries never stack on `dispatchWithRetries`. A throwing tombstone read still
   * propagates: it guards a not-yet-made dispatch, so a platform retry is the safe outcome
   * (CLO ruling D1).
   */
  private async dispatchAttempt(params: FactoryRunParams): Promise<DispatchOutcome> {
    if (this.isTenantErased !== undefined && (await this.isTenantErased(params.tenantId))) {
      return { kind: "tenant_erased", status: 410 };
    }
    try {
      return await dispatchStageOverTunnel({
        fetcher: this.tunnelFetcher,
        dispatchUrl: this.dispatchUrl,
        accessClientId: this.accessClientId,
        accessClientSecret: this.accessClientSecret,
        hmacSecret: this.hmacSecret,
        nonce: crypto.randomUUID(),
        nowMs: this.nowMs(),
        mode: this.dispatchMode,
        payload: {
          runId: params.runId,
          tenantId: params.tenantId,
          projectId: params.projectId,
          repoId: params.repoId,
          stage: params.stage,
          stageAttempt: params.stageAttempt,
          executionEpoch: params.executionEpoch,
          opKey: params.opKey,
          timeoutMs: params.timeoutMs,
        },
        telemetry: this.telemetry,
      });
    } catch (err) {
      if (err instanceof GuardRefusalError) {
        return { kind: "ingress_refused", reason: err.reason };
      }
      return { kind: "transport_or_redirect_error", reason: "dispatch_step_threw" };
    }
  }

  /**
   * The one owner of every dispatch retry loop, used by both dispatch sites. Each retry is a
   * named `step.sleep` + `step.do` pair (`<base>-<code>-backoff-<i>` /
   * `<base>-<code>-retry-<i>`, plus the `-attempt-N` suffix), so a resumed `run()` replays
   * them. Rules: 503 at most five retries (15/30/60/120/120 s), then `retryable_upstream`; 429
   * honours `Retry-After` within the stage deadline, then `runner_busy_exhausted`;
   * `attempt_in_flight` backs off 15 s doubling to 300 s within the stage deadline, then stays
   * terminal. All retries share {@link DISPATCH_RETRY_ATTEMPT_BUDGET} per call; the stage
   * deadline is measured as the sum of the loop's sleeps, so it is replay-stable.
   */
  private async dispatchWithRetries(
    params: FactoryRunParams,
    step: WorkflowStepPort,
    base: string,
    suffix: string,
    initialWaitSec = 0,
  ): Promise<DispatchOutcome> {
    const deadlineSec = Math.floor(params.timeoutMs / 1000);
    let waitedSec = 0;
    if (initialWaitSec > 0) {
      await step.sleep(`${base}-earlier-attempt-backoff${suffix}`, initialWaitSec * 1000);
      waitedSec += initialWaitSec;
    }
    let outcome = await step.do<DispatchOutcome>(`${base}${suffix}`, () => this.dispatchAttempt(params));
    let retries = 0;
    let storeRetries = 0;
    let inFlightRetries = 0;
    for (;;) {
      let waitSec: number;
      let code: string;
      let exhausted: DispatchOutcome;
      switch (outcome.kind) {
        case "store_unavailable":
        case "retryable_upstream": {
          if (outcome.kind === "retryable_upstream" && outcome.status !== 503) return outcome;
          const backoff = DISPATCH_503_BACKOFF_SEC[storeRetries];
          exhausted = { kind: "retryable_upstream", status: 503 };
          if (backoff === undefined) return exhausted;
          waitSec = backoff;
          code = outcome.kind === "store_unavailable" ? outcome.code : "upstream_503";
          storeRetries += 1;
          break;
        }
        case "runner_busy": {
          exhausted = { kind: "runner_busy_exhausted", status: 429 };
          waitSec = Math.min(RETRY_AFTER_MAX_SEC, Math.max(RETRY_BACKOFF_FLOOR_SEC, outcome.retryAfterSec));
          if (waitedSec + waitSec > deadlineSec) return exhausted;
          code = "runner_busy";
          break;
        }
        case "attempt_in_flight": {
          exhausted = outcome;
          waitSec = attemptInFlightBackoffSec(inFlightRetries);
          if (waitedSec + waitSec > deadlineSec) return exhausted;
          code = "attempt_in_flight";
          inFlightRetries += 1;
          break;
        }
        case "accepted":
        case "unexpected_sync_200":
        case "auth_rejected":
        case "access_or_waf_blocked":
        case "duplicate_in_flight":
        case "stale_epoch_rejected":
        case "tenant_not_admitted":
        case "stage_timeout_exceeds_runner_cap":
        case "runner_busy_exhausted":
        case "response_signature_invalid":
        case "reconcile_by_op_key":
        case "transport_or_redirect_error":
        case "ingress_refused":
        case "tenant_erased":
        case "runner_claimed_tenant_erased":
        case "unexpected_status":
          return outcome;
        default: {
          const _exhaustive: never = outcome;
          throw new Error(`Unhandled dispatch outcome: ${JSON.stringify(_exhaustive)}`);
        }
      }
      if (retries >= DISPATCH_RETRY_ATTEMPT_BUDGET) return exhausted;
      retries += 1;
      await step.sleep(`${base}-${code}-backoff-${retries}${suffix}`, waitSec * 1000);
      waitedSec += waitSec;
      outcome = await step.do<DispatchOutcome>(`${base}-${code}-retry-${retries}${suffix}`, () =>
        this.dispatchAttempt(params),
      );
    }
  }

  /** One reconcile probe inside a step; never throws. */
  private async reconcileProbe(params: FactoryRunParams): Promise<ExternalReconcileResult> {
    const reconciler = this.reconciler;
    if (reconciler === undefined) {
      return { kind: "probe_error", reason: "reconciler_not_configured" };
    }
    try {
      return await reconciler.reconcileByOpKey({
        runId: params.runId,
        tenantId: params.tenantId,
        projectId: params.projectId,
        repoId: params.repoId,
        stage: params.stage,
        stageAttempt: params.stageAttempt,
        executionEpoch: params.executionEpoch,
        opKey: params.opKey,
      });
    } catch {
      return { kind: "probe_error", reason: "reconcile_probe_threw" };
    }
  }

  /**
   * Reconcile with the F3 loop: an unsigned 503 (`nonce_store_fresh` or
   * `state_store_unavailable`) is retried 15/30/60/120/120 s in named steps, then becomes
   * `probe_error`.
   */
  private async reconcileWithRetries(
    params: FactoryRunParams,
    step: WorkflowStepPort,
    base: string,
    suffix: string,
  ): Promise<ExternalReconcileResult> {
    let result = await step.do<ExternalReconcileResult>(`${base}${suffix}`, () => this.reconcileProbe(params));
    for (let i = 0; result.kind === "store_unavailable"; i += 1) {
      const backoff = DISPATCH_503_BACKOFF_SEC[i];
      const code = result.code;
      if (backoff === undefined) {
        return { kind: "probe_error", reason: `reconcile_${code}` };
      }
      await step.sleep(`${base}-${code}-backoff-${i + 1}${suffix}`, backoff * 1000);
      result = await step.do<ExternalReconcileResult>(`${base}-${code}-retry-${i + 1}${suffix}`, () =>
        this.reconcileProbe(params),
      );
    }
    return result;
  }

  /** Commits a bound `found_completed` reconcile result with the T6 reason mapping. */
  private async commitReconciledCompletion(
    params: FactoryRunParams,
    step: WorkflowStepPort,
    commitStepName: string,
    result: { readonly outcome: "succeeded" | "failed"; readonly reason?: CallbackReason },
  ): Promise<TerminalStatus> {
    if (result.outcome === "succeeded") {
      return step.do(commitStepName, async () => this.commitTerminalOutcome(params, "succeeded"));
    }
    if (result.reason !== undefined) {
      const mapped = terminalForCallbackReason(result.reason);
      return step.do(commitStepName, async () =>
        this.commitTerminalOutcome(params, mapped.status, mapped.terminationReason),
      );
    }
    return step.do(commitStepName, async () =>
      this.commitTerminalOutcome(params, "failed", "reconciled_remote_failure"),
    );
  }

  /** Emits `dispatch_failed` (plus a dedicated event for the alertable kinds) and commits `failed`. */
  private async commitDispatchFailure(
    params: FactoryRunParams,
    step: WorkflowStepPort,
    commitStepName: string,
    outcome: DispatchOutcome,
    prefix: "dispatch_" | "redispatch_",
  ): Promise<TerminalStatus> {
    const reason = `${prefix}${outcome.kind}`;
    this.telemetry.emit({
      event: "dispatch_failed",
      level: "error",
      reason: prefix === "dispatch_" ? outcome.kind : reason,
      surface: "workflow",
      runId: params.runId,
      ...(outcome.kind === "unexpected_status" ? { extra: { status: outcome.status } } : {}),
    });
    if (DEDICATED_DISPATCH_EVENTS.has(outcome.kind)) {
      this.telemetry.emit({
        event: `dispatch_${outcome.kind}`,
        level: "error",
        reason,
        surface: "workflow",
        runId: params.runId,
      });
    }
    return step.do(commitStepName, async () => this.commitTerminalOutcome(params, "failed", reason));
  }

  async run(params: FactoryRunParams, step: WorkflowStepPort): Promise<FactoryRunResult> {
    if (!Number.isSafeInteger(params.timeoutMs) || params.timeoutMs < 1 || params.timeoutMs > MAX_STAGE_TIMEOUT_MS) {
      throw new GuardRefusalError(
        "invalid_envelope_value",
        400,
        "FactoryRunWorkflow requires bounded positive timeoutMs",
        { field: "timeoutMs" },
      );
    }

    const suffix = params.stageAttempt === 1 ? "" : `-attempt-${params.stageAttempt}`;
    const waitStepName = `wait-stage-completion${suffix}`;
    const commitStepName = `commit-run-outcome${suffix}`;

    if (this.dispatchMode === "hetzner_tunnel") {
      const ingress = checkHetznerTunnelIngress(params);
      if (!ingress.ok) {
        this.telemetry.emit({
          event: ingress.reason === "timeout_ms_exceeds_hetzner_tunnel_cap" ? ingress.reason : "dispatch_ingress_refused",
          level: "error",
          reason: ingress.reason,
          surface: "workflow",
          runId: params.runId,
          extra: { field: ingress.field },
        });
        const finalStatus = await step.do(commitStepName, async () =>
          this.commitTerminalOutcome(params, "failed", ingress.reason),
        );
        return { status: finalStatus, dispatchOutcome: { kind: "ingress_refused", reason: ingress.reason } };
      }
    }

    const dispatchOutcome = await this.dispatchWithRetries(params, step, "dispatch-stage", suffix);

    let effectiveDispatchOutcome: DispatchOutcome = dispatchOutcome;
    let recordedReconcileResult: ExternalReconcileResult | undefined;
    const withReconcile = (): { readonly reconcileResult?: ExternalReconcileResult } =>
      recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {};

    const firstContinuation = continuationFor(dispatchOutcome, "dispatch");
    switch (firstContinuation) {
      case "wait":
        break;
      case "cancel_erased": {
        this.telemetry.emit({
          event: "workflow_tenant_erased_cancelled",
          level: "warning",
          reason: "tenant_erased",
          surface: "workflow",
          runId: params.runId,
        });
        const finalStatus = await step.do(commitStepName, async () =>
          this.commitTerminalOutcome(params, "cancelled", "tenant_erased"),
        );
        return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome };
      }
      case "runner_claimed_erased": {
        const finalStatus = await this.commitRunnerClaimedErasure(params, step, commitStepName);
        return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome };
      }
      case "fail": {
        const finalStatus = await this.commitDispatchFailure(params, step, commitStepName, dispatchOutcome, "dispatch_");
        return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome };
      }
      case "reconcile": {
        this.telemetry.emit({
          event: "dispatch_reconcile_required",
          level: "warning",
          reason: dispatchOutcome.kind === "reconcile_by_op_key" ? dispatchOutcome.reason : dispatchOutcome.kind,
          surface: "workflow",
          runId: params.runId,
        });
        if (this.reconciler === undefined) {
          break;
        }
        const reconcileResult = await this.reconcileWithRetries(params, step, "reconcile-stage-by-opkey", suffix);
        recordedReconcileResult = reconcileResult;
        if ("opKey" in reconcileResult && reconcileResult.opKey !== params.opKey) {
          const mismatchResult: ExternalReconcileResult = {
            kind: "probe_error",
            reason: "reconcile_op_key_mismatch",
          };
          this.telemetry.emit({
            event: "dispatch_reconcile_failed",
            level: "error",
            reason: "reconcile_op_key_mismatch",
            surface: "workflow",
            runId: params.runId,
          });
          const finalStatus = await step.do(commitStepName, async () =>
            this.commitTerminalOutcome(params, "failed", "reconcile_op_key_mismatch"),
          );
          return {
            status: finalStatus,
            dispatchOutcome: effectiveDispatchOutcome,
            reconcileResult: mismatchResult,
          };
        }
        let redispatchWaitSec: number | null = null;
        switch (reconcileResult.kind) {
          case "found_running":
            break;
          case "found_completed": {
            const finalStatus = await this.commitReconciledCompletion(params, step, commitStepName, reconcileResult);
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          case "not_found":
            redispatchWaitSec = 0;
            break;
          case "earlier_attempt_active":
            // F2: an earlier attempt still holds the (runId, stage); keep retrying the dispatch
            // through the attempt_in_flight loop and never commit the earlier attempt's outcome.
            redispatchWaitSec = RETRY_BACKOFF_FLOOR_SEC;
            break;
          case "stale_epoch_rejected": {
            this.telemetry.emit({
              event: "dispatch_reconcile_failed",
              level: "error",
              reason: "reconcile_stale_epoch_rejected",
              surface: "workflow",
              runId: params.runId,
            });
            const finalStatus = await step.do(commitStepName, async () =>
              this.commitTerminalOutcome(params, "failed", "reconcile_stale_epoch_rejected"),
            );
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          case "runner_claimed_tenant_erased": {
            const finalStatus = await this.commitRunnerClaimedErasure(params, step, commitStepName, "reconcile");
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          case "store_unavailable":
          case "probe_error": {
            const reason = reconcileResult.kind === "probe_error" ? reconcileResult.reason : `reconcile_${reconcileResult.code}`;
            this.telemetry.emit({
              event: "dispatch_reconcile_failed",
              level: "error",
              reason,
              surface: "workflow",
              runId: params.runId,
            });
            if (reason === "reconcile_response_signature_invalid") {
              this.telemetry.emit({
                event: "reconcile_response_signature_invalid",
                level: "error",
                reason,
                surface: "workflow",
                runId: params.runId,
              });
            }
            const finalStatus = await step.do(commitStepName, async () =>
              this.commitTerminalOutcome(params, "failed", "reconcile_probe_error"),
            );
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          default: {
            const _exhaustiveReconcile: never = reconcileResult;
            throw new Error(`Unhandled reconcile result: ${JSON.stringify(_exhaustiveReconcile)}`);
          }
        }
        if (redispatchWaitSec === null) {
          break;
        }
        const retryOutcome = await this.dispatchWithRetries(
          params,
          step,
          "redispatch-stage-after-reconcile",
          suffix,
          redispatchWaitSec,
        );
        effectiveDispatchOutcome = retryOutcome;
        const retryContinuation = continuationFor(retryOutcome, "redispatch");
        switch (retryContinuation) {
          case "wait":
          case "reconcile":
            break;
          case "cancel_erased": {
            this.telemetry.emit({
              event: "workflow_tenant_erased_cancelled",
              level: "warning",
              reason: "tenant_erased",
              surface: "workflow",
              runId: params.runId,
            });
            const finalStatus = await step.do(commitStepName, async () =>
              this.commitTerminalOutcome(params, "cancelled", "tenant_erased"),
            );
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          case "runner_claimed_erased": {
            const finalStatus = await this.commitRunnerClaimedErasure(params, step, commitStepName);
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          case "fail": {
            const finalStatus = await this.commitDispatchFailure(params, step, commitStepName, retryOutcome, "redispatch_");
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          default: {
            const _exhaustiveRetry: never = retryContinuation;
            throw new Error(`Unhandled redispatch continuation: ${String(_exhaustiveRetry)}`);
          }
        }
        break;
      }
      default: {
        const _exhaustive: never = firstContinuation;
        throw new Error(`Unhandled dispatch continuation: ${String(_exhaustive)}`);
      }
    }

    const normalizedEventType = normalizeWorkflowEventType("stage.completed");
    let eventResult: { readonly payload: unknown; readonly timestamp: Date; readonly type: string };
    try {
      eventResult = await step.waitForEvent<unknown>(waitStepName, {
        type: normalizedEventType,
        timeout: params.timeoutMs,
      });
    } catch (err) {
      if (!isWaitForEventTimeoutError(err)) {
        throw err;
      }
      this.telemetry.emit({
        event: "workflow_timed_out",
        level: "warning",
        reason: "ttl_exceeded",
        surface: "workflow",
        runId: params.runId,
        extra: {
          stage: params.stage,
          stageAttempt: params.stageAttempt,
          normalizedEventType,
        },
      });
      // F4: in hetzner_tunnel mode one reconcile runs before committing timed_out, so an
      // abandoned callback delays rather than drops a completed result.
      if (this.dispatchMode === "hetzner_tunnel" && this.reconciler !== undefined) {
        const afterWait = await step.do<ExternalReconcileResult>(`reconcile-after-wait-timeout${suffix}`, () =>
          this.reconcileProbe(params),
        );
        if (afterWait.kind === "found_completed" && afterWait.opKey === params.opKey) {
          const finalStatus = await this.commitReconciledCompletion(params, step, commitStepName, afterWait);
          return {
            status: finalStatus,
            dispatchOutcome: effectiveDispatchOutcome,
            reconcileResult: afterWait,
          };
        }
        const finalStatus = await step.do(commitStepName, async () =>
          this.commitTerminalOutcome(params, "timed_out", "ttl_exceeded"),
        );
        return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult: afterWait };
      }
      const finalStatus = await step.do(commitStepName, async () =>
        this.commitTerminalOutcome(params, "timed_out", "ttl_exceeded"),
      );
      return {
        status: finalStatus,
        dispatchOutcome: effectiveDispatchOutcome,
        ...withReconcile(),
      };
    }

    const cleanCallback = await this.assertCallbackOwnership(params, eventResult.payload);

    const failedOutcome = cleanCallback.outcome === "failed" || cleanCallback.status === "failed";
    let targetStatus: "succeeded" | "failed" | "timed_out" = failedOutcome ? "failed" : "succeeded";
    let terminationReason: string | undefined = failedOutcome ? "stage_failed" : undefined;
    if (failedOutcome && cleanCallback.reason !== undefined) {
      const mapped = terminalForCallbackReason(cleanCallback.reason);
      targetStatus = mapped.status;
      terminationReason = mapped.terminationReason;
    }
    const finalStatus = await step.do(commitStepName, async () =>
      this.commitTerminalOutcome(params, targetStatus, terminationReason),
    );

    return {
      status: finalStatus,
      dispatchOutcome: effectiveDispatchOutcome,
      callbackEnvelope: cleanCallback,
      ...withReconcile(),
    };
  }

  /**
   * Validates the stage-completion event and binds it to this stage execution. In
   * `hetzner_tunnel` mode the callback carries `tenantIdHash` / `projectIdHash` (F1, F21),
   * compared with the hashes of this run's ids; `staging_sink` compares the raw ids.
   */
  private async assertCallbackOwnership(params: FactoryRunParams, payload: unknown): Promise<StageCallbackPayload> {
    const mismatch = (): GuardRefusalError =>
      new GuardRefusalError(
        "callback_field_mismatch",
        409,
        "Workflow callback payload fields do not match active stage execution ownership",
      );
    let identityMatches: boolean;
    let cleanCallback: StageCallbackPayload;
    if (this.dispatchMode === "hetzner_tunnel") {
      const hashed = assertHashedCallbackPayload(payload, "workflow", this.telemetry);
      identityMatches =
        hashed.tenantIdHash === (await tenantIdHash(params.tenantId)) &&
        hashed.projectIdHash === (await projectIdHash(params.projectId));
      cleanCallback = hashed;
    } else {
      const raw = assertMinimalOrchestratorPayload(payload, "workflow", this.telemetry);
      identityMatches = raw.tenantId === params.tenantId && raw.projectId === params.projectId;
      cleanCallback = raw;
    }
    if (
      !identityMatches ||
      cleanCallback.runId !== params.runId ||
      cleanCallback.stage !== params.stage ||
      cleanCallback.stageAttempt !== params.stageAttempt ||
      cleanCallback.executionEpoch !== params.executionEpoch ||
      cleanCallback.opKey !== params.opKey
    ) {
      throw mismatch();
    }
    return cleanCallback;
  }
}

/**
 * Cloudflare Workflows implementation of provider-agnostic `OrchestratorProvider`.
 */
export class CloudflareOrchestratorAdapter implements OrchestratorProvider {
  readonly providerId = "cloudflare-workflows-eu";
  private readonly binding: WorkflowBindingPort;
  private readonly jurisdiction: "eu";
  private readonly telemetry: TelemetrySink | undefined;
  private readonly runRepo: RunStateRepository | undefined;
  private readonly nowMs: () => number;
  private readonly dispatchMode: DispatchMode;

  constructor(
    binding: WorkflowBindingPort,
    jurisdiction: "eu",
    telemetry?: TelemetrySink,
    runRepo?: RunStateRepository,
    nowMs?: () => number,
    dispatchMode?: DispatchMode,
  ) {
    this.binding = binding;
    this.jurisdiction = jurisdiction;
    this.telemetry = telemetry;
    this.runRepo = runRepo;
    this.nowMs = nowMs ?? (() => Date.now());
    this.dispatchMode = dispatchMode ?? "staging_sink";
  }

  async startRun(input: {
    readonly runId: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly repoId: string;
    readonly stage: Stage;
    readonly stageAttempt: number;
    readonly executionEpoch: number;
    readonly opKey: string;
    readonly timeoutMs: number;
  }): Promise<{ readonly instanceId: string }> {
    const cleanParams = assertMinimalOrchestratorPayload(
      {
        runId: input.runId,
        tenantId: input.tenantId,
        projectId: input.projectId,
        repoId: input.repoId,
        stage: input.stage,
        stageAttempt: input.stageAttempt,
        executionEpoch: input.executionEpoch,
        opKey: input.opKey,
        timeoutMs: input.timeoutMs,
      },
      "workflow",
      this.telemetry,
    );
    if (this.dispatchMode === "hetzner_tunnel") {
      // Ingress refusal (ADR-352 D11, F21): the caller learns synchronously, before any instance exists.
      const ingress = checkHetznerTunnelIngress(cleanParams);
      if (!ingress.ok) {
        this.telemetry?.emit({
          event: ingress.reason === "timeout_ms_exceeds_hetzner_tunnel_cap" ? ingress.reason : "dispatch_ingress_refused",
          level: "error",
          reason: ingress.reason,
          surface: "workflow",
          runId: cleanParams.runId,
          extra: { field: ingress.field },
        });
        throw new GuardRefusalError(ingress.reason, 400, "hetzner_tunnel run refused at ingress", {
          field: ingress.field,
        });
      }
    }
    const instance = await this.binding.create({
      id: input.runId,
      params: cleanParams,
      jurisdiction: this.jurisdiction,
    });
    return { instanceId: instance.id };
  }

  async deliverEvent(input: {
    readonly runId: string;
    readonly domainEventType: string;
    readonly payload: StageCallbackPayload;
  }): Promise<{ readonly normalizedType: string }> {
    const cleanPayload = assertStageCallbackPayload(
      input.payload,
      "workflow",
      this.telemetry,
    );
    const normalizedType = normalizeWorkflowEventType(input.domainEventType);
    const instance = await this.binding.get(input.runId);
    await instance.sendEvent({ type: normalizedType, payload: cleanPayload });
    return { normalizedType };
  }

  async cancelRun(runId: string): Promise<void> {
    // 1. Terminate the live Cloudflare Workflow instance FIRST so a transient terminate
    //    error never leaves Postgres marked 'cancelled' while the workflow keeps running.
    try {
      const instance = await this.binding.get(runId);
      await instance.terminate();
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (/not[_ ]found|already[_ ]terminated|cannot terminate/i.test(msg)) {
        this.telemetry?.emit({
          event: "workflow_cancel_already_absent",
          level: "warning",
          reason: "workflow_instance_absent",
          surface: "workflow",
          runId,
        });
      } else {
        throw err;
      }
    }

    // 2. Transition durable RunState to terminal 'cancelled' AFTER terminate succeeds.
    if (this.runRepo !== undefined) {
      const current = await this.runRepo.getRun(runId);
      if (current !== null && !TERMINAL_STATUSES.has(current.status)) {
        const res = await this.runRepo.transitionRun(runId, current.version, {
          status: "cancelled",
          terminationReason: "cancelled_by_caller",
          updatedAtIso: new Date(this.nowMs()).toISOString(),
        });
        if (!res.ok) {
          const latest = await this.runRepo.getRun(runId);
          if (latest !== null && TERMINAL_STATUSES.has(latest.status)) {
            return;
          }
          this.telemetry?.emit({
            event: "run_state_occ_conflict",
            level: "error",
            reason: res.reason,
            surface: "workflow",
            runId,
          });
          throw new Error(`cancelRun OCC conflict for ${runId}: ${res.reason}`);
        }
      }
    }
  }
}

/**
 * Factory creating EU-pinned `CloudflareOrchestratorAdapter` instances.
 */
export class CloudflareOrchestratorFactory implements OrchestratorFactory {
  private readonly binding: WorkflowBindingPort;
  private readonly telemetry: TelemetrySink | undefined;
  private readonly runRepo: RunStateRepository | undefined;
  private readonly nowMs: (() => number) | undefined;
  private readonly dispatchMode: DispatchMode | undefined;

  constructor(
    binding: WorkflowBindingPort,
    telemetry?: TelemetrySink,
    runRepo?: RunStateRepository,
    nowMs?: () => number,
    dispatchMode?: DispatchMode,
  ) {
    this.binding = binding;
    this.telemetry = telemetry;
    this.runRepo = runRepo;
    this.nowMs = nowMs;
    this.dispatchMode = dispatchMode;
  }

  createProvider(jurisdiction: "eu"): OrchestratorProvider {
    return new CloudflareOrchestratorAdapter(
      this.binding,
      jurisdiction,
      this.telemetry,
      this.runRepo,
      this.nowMs,
      this.dispatchMode,
    );
  }
}
