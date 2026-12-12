/**
 * Gate 1 Ask #1: Prefix-free bijective Cloudflare Workflows event codec,
 * directional 9-field canonical Web Crypto HMAC-SHA256 signing & async Tunnel
 * dispatch, and FactoryRunWorkflow / CloudflareOrchestratorAdapter.
 */

import {
  CONTROL_OR_SEP_RE,
  GuardRefusalError,
  assertMinimalOrchestratorPayload,
  type MinimalOrchestratorEnvelope,
  type OrchestratorFactory,
  type OrchestratorProvider,
  type RunStateRepository,
  type Stage,
  type TelemetrySink,
} from "./contracts.ts";

/** Cloudflare Workflows event-type grammar and length limit. */
const CF_EVENT_TYPE_RE = /^[a-zA-Z0-9_][a-zA-Z0-9-_]*$/;
const CF_EVENT_TYPE_MAX_LEN = 100;
const DOMAIN_EVENT_RE = /^[a-zA-Z0-9_][a-zA-Z0-9._-]*$/;
const TIMESTAMP_SKEW_MS = 300_000;
const DEFAULT_DISPATCH_TIMEOUT_MS = 30_000;

export type HmacDirection = "worker-to-runner" | "runner-to-worker" | "worker-to-do";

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

/** Bounded nonce replay store preventing unbounded isolate memory growth. */
export class BoundedNonceStore {
  private readonly maxEntries: number;
  private readonly seen = new Map<string, number>();

  constructor(maxEntries = 10_000) {
    this.maxEntries = maxEntries;
  }

  has(nonce: string, nowMs: number): boolean {
    const expiresAt = this.seen.get(nonce);
    if (expiresAt === undefined) return false;
    if (expiresAt <= nowMs) {
      this.seen.delete(nonce);
      return false;
    }
    return true;
  }

  record(nonce: string, nowMs: number, ttlMs = TIMESTAMP_SKEW_MS * 2): void {
    if (this.seen.size >= this.maxEntries) {
      for (const [k, exp] of this.seen.entries()) {
        if (exp <= nowMs) {
          this.seen.delete(k);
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
}

function bytesToHex(bytes: Uint8Array): string {
  let hex = "";
  for (let i = 0; i < bytes.length; i += 1) {
    const b = bytes[i];
    if (b !== undefined) {
      hex += b.toString(16).padStart(2, "0");
    }
  }
  return hex;
}

function hexToBytes(hex: string): Uint8Array | null {
  if (hex.length === 0 || hex.length % 2 !== 0 || !/^[0-9a-f]+$/i.test(hex)) {
    return null;
  }
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i += 1) {
    out[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  return bytesToHex(new Uint8Array(digest));
}

async function importHmacKey(secret: string): Promise<CryptoKey> {
  return crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign", "verify"],
  );
}

function buildCanonicalHmacInput(fields: {
  readonly domain?: string;
  readonly direction: HmacDirection;
  readonly method: string;
  readonly path: string;
  readonly timestampSec: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly bodySha256Hex: string;
}): Uint8Array<ArrayBuffer> {
  const canonical = [
    fields.domain ?? "soleur-factory/v1",
    fields.direction,
    fields.method.toUpperCase(),
    fields.path,
    fields.timestampSec,
    fields.nonce,
    fields.opKey,
    fields.executionEpoch,
    fields.bodySha256Hex,
  ].join("\n");
  const encoded = new TextEncoder().encode(canonical);
  const copy = new Uint8Array(new ArrayBuffer(encoded.byteLength));
  copy.set(encoded);
  return copy;
}

/**
 * Computes the 9-field directional canonical HMAC-SHA256 hex digest using Web Crypto.
 */
export async function createCanonicalHmacHeader(input: {
  readonly domain?: string;
  readonly secret: string;
  readonly direction: HmacDirection;
  readonly method: string;
  readonly path: string;
  readonly timestampSec: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly bodyBytes: Uint8Array;
}): Promise<string> {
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

export type HmacVerifyResult =
  | { readonly ok: true }
  | { readonly ok: false; readonly reason: "invalid_signature" | "timestamp_out_of_window" | "nonce_replay" };

/**
 * Verifies the 9-field directional canonical HMAC-SHA256 signature via constant-time
 * Web Crypto `crypto.subtle.verify`, enforcing `±300s` skew and nonce replay defense.
 * Records nonces ONLY after cryptographic verification succeeds to prevent unauthenticated DoS.
 */
export async function verifyCanonicalHmacHeader(input: {
  readonly domain?: string;
  readonly secret: string;
  readonly direction: HmacDirection;
  readonly method: string;
  readonly path: string;
  readonly timestampSec: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly bodyBytes: Uint8Array;
  readonly signatureHex: string;
  readonly nowMs: number;
  readonly nonceStore: BoundedNonceStore;
}): Promise<HmacVerifyResult> {
  if (
    !/^\d{9,12}$/.test(input.timestampSec) ||
    input.nonce.length === 0 ||
    input.nonce.length > 128 ||
    CONTROL_OR_SEP_RE.test(input.nonce)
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

  const sigCopy = new Uint8Array(sigBytes.byteLength);
  sigCopy.set(sigBytes);
  const valid = await crypto.subtle.verify("HMAC", key, sigCopy, payload);
  if (!valid) {
    return { ok: false, reason: "invalid_signature" };
  }

  if (input.nonceStore.has(input.nonce, input.nowMs)) {
    return { ok: false, reason: "nonce_replay" };
  }
  input.nonceStore.record(input.nonce, input.nowMs);
  return { ok: true };
}

export interface TunnelFetcher {
  fetch(input: Request | string, init?: RequestInit): Promise<Response>;
}

export type DispatchOutcome =
  | { readonly kind: "accepted"; readonly status: 202 }
  | { readonly kind: "unexpected_sync_200"; readonly status: 200 }
  | { readonly kind: "auth_rejected"; readonly status: 401 }
  | { readonly kind: "access_or_waf_blocked"; readonly status: 403 }
  | { readonly kind: "duplicate_in_flight"; readonly status: 409 }
  | { readonly kind: "stale_epoch_rejected"; readonly status: 409 }
  | { readonly kind: "retryable_upstream"; readonly status: 429 | 502 | 503 }
  | { readonly kind: "reconcile_by_op_key"; readonly status: 504 | 524 | 0; readonly reason: string }
  | { readonly kind: "transport_or_redirect_error"; readonly reason: string }
  | { readonly kind: "unexpected_status"; readonly status: number };

/**
 * Dispatches a stage asynchronously to the Hetzner runner over Cloudflare Tunnel +
 * Cloudflare Access + directional 9-field HMAC-SHA256, releasing immediately on HTTP 202.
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
  const opKey = cleanEnvelope.opKey ?? `${cleanEnvelope.runId}:${cleanEnvelope.stage ?? "stage"}:${cleanEnvelope.stageAttempt ?? 1}`;
  const executionEpoch = String(cleanEnvelope.executionEpoch ?? 0);
  const timestampSec = String(Math.floor(input.nowMs / 1000));
  const bodyText = JSON.stringify(cleanEnvelope);
  const bodyBytes = new TextEncoder().encode(bodyText);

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
      return { kind: "accepted", status: 202 };
    case 200:
      return { kind: "unexpected_sync_200", status: 200 };
    case 401:
      return { kind: "auth_rejected", status: 401 };
    case 403:
      return { kind: "access_or_waf_blocked", status: 403 };
    case 409: {
      let code = "";
      try {
        const parsed: unknown = await res.json();
        if (typeof parsed === "object" && parsed !== null && "code" in parsed) {
          const maybeCode = (parsed as { readonly code?: unknown }).code;
          if (typeof maybeCode === "string") code = maybeCode;
        }
      } catch {
        code = "";
      }
      if (code === "stale_execution_epoch") {
        return { kind: "stale_epoch_rejected", status: 409 };
      }
      return { kind: "duplicate_in_flight", status: 409 };
    }
    case 429:
      return { kind: "retryable_upstream", status: 429 };
    case 502:
      return { kind: "retryable_upstream", status: 502 };
    case 503:
      return { kind: "retryable_upstream", status: 503 };
    case 504:
      return { kind: "reconcile_by_op_key", status: 504, reason: "gateway_timeout" };
    case 524:
      return { kind: "reconcile_by_op_key", status: 524, reason: "cloudflare_edge_timeout_524" };
    default:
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

export interface FactoryRunResult {
  readonly status: "succeeded" | "timed_out" | "failed";
  readonly dispatchOutcome: DispatchOutcome;
  readonly callbackEnvelope?: MinimalOrchestratorEnvelope;
}

/**
 * Gate 1 FactoryRunWorkflow implementing async Tunnel dispatch, API-valid
 * `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })`,
 * step-name memoization across retries, payload verification, and narrowed timeout catch.
 */
export class FactoryRunWorkflow {
  private readonly tunnelFetcher: TunnelFetcher;
  private readonly dispatchUrl: string;
  private readonly accessClientId: string;
  private readonly accessClientSecret: string;
  private readonly hmacSecret: string;
  private readonly runRepo: RunStateRepository;
  private readonly telemetry: TelemetrySink;
  private readonly nowMs: () => number;

  constructor(deps: {
    readonly tunnelFetcher: TunnelFetcher;
    readonly dispatchUrl: string;
    readonly accessClientId: string;
    readonly accessClientSecret: string;
    readonly hmacSecret: string;
    readonly runRepo: RunStateRepository;
    readonly telemetry: TelemetrySink;
    readonly nowMs?: () => number;
  }) {
    this.tunnelFetcher = deps.tunnelFetcher;
    this.dispatchUrl = deps.dispatchUrl;
    this.accessClientId = deps.accessClientId;
    this.accessClientSecret = deps.accessClientSecret;
    this.hmacSecret = deps.hmacSecret;
    this.runRepo = deps.runRepo;
    this.telemetry = deps.telemetry;
    this.nowMs = deps.nowMs ?? (() => Date.now());
  }

  async run(params: FactoryRunParams, step: WorkflowStepPort): Promise<FactoryRunResult> {
    const dispatchStepName =
      params.stageAttempt === 1
        ? "dispatch-stage"
        : `dispatch-stage-attempt-${params.stageAttempt}`;
    const waitStepName =
      params.stageAttempt === 1
        ? "wait-stage-completion"
        : `wait-stage-completion-attempt-${params.stageAttempt}`;

    const dispatchOutcome = await step.do(dispatchStepName, async () =>
      dispatchStageOverTunnel({
        fetcher: this.tunnelFetcher,
        dispatchUrl: this.dispatchUrl,
        accessClientId: this.accessClientId,
        accessClientSecret: this.accessClientSecret,
        hmacSecret: this.hmacSecret,
        nonce: `${params.opKey}-${params.stageAttempt}`,
        nowMs: this.nowMs(),
        payload: {
          runId: params.runId,
          tenantId: params.tenantId,
          projectId: params.projectId,
          repoId: params.repoId,
          stage: params.stage,
          stageAttempt: params.stageAttempt,
          executionEpoch: params.executionEpoch,
          opKey: params.opKey,
        },
        telemetry: this.telemetry,
      }),
    );

    if (
      dispatchOutcome.kind !== "accepted" &&
      dispatchOutcome.kind !== "duplicate_in_flight" &&
      dispatchOutcome.kind !== "reconcile_by_op_key"
    ) {
      return { status: "failed", dispatchOutcome };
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
      const current = await this.runRepo.getRun(params.runId);
      if (current !== null) {
        await this.runRepo.transitionRun(params.runId, current.version, {
          status: "timed_out",
          terminationReason: "ttl_exceeded",
          updatedAtIso: new Date(this.nowMs()).toISOString(),
        });
      }
      return { status: "timed_out", dispatchOutcome };
    }

    const cleanCallback = assertMinimalOrchestratorPayload(
      eventResult.payload,
      "workflow",
      this.telemetry,
    );
    if (
      cleanCallback.stage !== params.stage ||
      cleanCallback.stageAttempt !== params.stageAttempt ||
      cleanCallback.executionEpoch !== params.executionEpoch ||
      cleanCallback.opKey !== params.opKey
    ) {
      throw new GuardRefusalError(
        "callback_field_mismatch",
        409,
        "Workflow callback payload fields do not match active stage execution ownership",
      );
    }

    const current = await this.runRepo.getRun(params.runId);
    if (current !== null && current.status !== "succeeded") {
      await this.runRepo.transitionRun(params.runId, current.version, {
        status: "succeeded",
        updatedAtIso: new Date(this.nowMs()).toISOString(),
      });
    }

    return {
      status: "succeeded",
      dispatchOutcome,
      callbackEnvelope: cleanCallback,
    };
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

  constructor(binding: WorkflowBindingPort, jurisdiction: "eu", telemetry?: TelemetrySink) {
    this.binding = binding;
    this.jurisdiction = jurisdiction;
    this.telemetry = telemetry;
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
      },
      "workflow",
      this.telemetry,
    );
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
    readonly payload: MinimalOrchestratorEnvelope;
  }): Promise<{ readonly normalizedType: string }> {
    const cleanPayload = assertMinimalOrchestratorPayload(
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
    const instance = await this.binding.get(runId);
    await instance.terminate();
  }
}

/**
 * Factory creating EU-pinned `CloudflareOrchestratorAdapter` instances.
 */
export class CloudflareOrchestratorFactory implements OrchestratorFactory {
  private readonly binding: WorkflowBindingPort;
  private readonly telemetry: TelemetrySink | undefined;

  constructor(binding: WorkflowBindingPort, telemetry?: TelemetrySink) {
    this.binding = binding;
    this.telemetry = telemetry;
  }

  createProvider(jurisdiction: "eu"): OrchestratorProvider {
    return new CloudflareOrchestratorAdapter(this.binding, jurisdiction, this.telemetry);
  }
}
