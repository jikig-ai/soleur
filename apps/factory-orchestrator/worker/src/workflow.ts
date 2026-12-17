/**
 * Gate 1 Ask #1: Prefix-free bijective Cloudflare Workflows event codec,
 * directional 9-field canonical Web Crypto HMAC-SHA256 signing & async Tunnel
 * dispatch, and FactoryRunWorkflow / CloudflareOrchestratorAdapter.
 */

import {
  CONTROL_OR_SEP_RE,
  GuardRefusalError,
  MAX_STAGE_TIMEOUT_MS,
  UTF8_ENCODER,
  assertMinimalOrchestratorPayload,
  bytesToHex,
  hexToBytes,
  isRecord,
  readBoundedResponseText,
  type MinimalOrchestratorEnvelope,
  type OrchestratorFactory,
  type OrchestratorProvider,
  type RunState,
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
const TERMINAL_STATUSES: ReadonlySet<RunState["status"]> = new Set([
  "succeeded",
  "failed",
  "timed_out",
  "cancelled",
]);

export type HmacDirection =
  | "worker-to-runner"
  | "runner-to-worker"
  | "worker-to-do"
  | "control-plane-to-worker";

/**
 * Exhaustive runtime list of canonical HMAC directions (`tsc` enforces one key per
 * `HmacDirection` member); the golden-vector test asserts its fixture covers every key.
 */
export const HMAC_DIRECTIONS: Readonly<Record<HmacDirection, true>> = {
  "worker-to-runner": true,
  "runner-to-worker": true,
  "worker-to-do": true,
  "control-plane-to-worker": true,
};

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

/** Async-compatible replay protection store (isolate-local or durable DO/Postgres). */
export interface NonceReplayStore {
  checkAndRecord(nonce: string, nowMs: number, ttlMs: number): boolean | Promise<boolean>;
}

/** Bounded TTL store preventing unbounded isolate memory growth for nonces and dedup keys. */
export class BoundedNonceStore implements NonceReplayStore {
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

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const copy = new Uint8Array(new ArrayBuffer(bytes.byteLength));
  copy.set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  return bytesToHex(new Uint8Array(digest));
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
  const encoded = UTF8_ENCODER.encode(canonical);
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
  readonly nonceStore: BoundedNonceStore | NonceReplayStore;
}): Promise<HmacVerifyResult> {
  if (
    !/^\d{9,12}$/.test(input.timestampSec) ||
    input.nonce.length === 0 ||
    input.nonce.length > 128 ||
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

  const fresh = await input.nonceStore.checkAndRecord(
    input.nonce,
    input.nowMs,
    TIMESTAMP_SKEW_MS * 2,
  );
  if (!fresh) {
    return { ok: false, reason: "nonce_replay" };
  }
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
  // Produced only by the Worker's own `isTenantErased` pre-check (dispatch and redispatch).
  // Saved step results of this kind replay as cancelled without re-reading, because their
  // producer had already confirmed the tombstone; before this PR no runner 410 mapped to this
  // kind and hetzner_tunnel was never deployed (CLO ruling D3, 2026-12-17).
  | { readonly kind: "tenant_erased"; readonly status: 410 }
  // The runner's unsigned 410 body claims an erasure; the Workflow cancels only when the
  // Worker's own tombstone confirms it (DI-1), otherwise it fails as unconfirmed.
  | { readonly kind: "runner_claimed_tenant_erased"; readonly status: 410 }
  | { readonly kind: "unexpected_status"; readonly status: number };

/**
 * Cap on a runner 409/410 error body read for its `code`: 64 KiB. Written as a literal
 * (not `64 * 1024`) so the bundler drops it from `dist/dispatch-sink.js`, which never uses it.
 */
export const DISPATCH_ERROR_BODY_CAP_BYTES = 65_536;

/**
 * Reads a runner 409/410 error body and returns its `code` when the bounded body is a JSON
 * record whose `code` is a string, else "". No trim or case-fold: callers compare exactly.
 * An unreadable (oversize, read error) or non-JSON body emits a warning without body text.
 */
async function readDispatchErrorCode(
  res: Response,
  telemetry: TelemetrySink | undefined,
  runId: string,
  status: 409 | 410,
): Promise<string> {
  const event = status === 409 ? "dispatch_409_unparseable_body" : "dispatch_410_unparseable_body";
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
      await res.body?.cancel().catch(() => undefined);
      return { kind: "accepted", status: 202 };
    case 200:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "unexpected_sync_200", status: 200 };
    case 401:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "auth_rejected", status: 401 };
    case 403:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "access_or_waf_blocked", status: 403 };
    case 409: {
      const code = await readDispatchErrorCode(res, input.telemetry, cleanEnvelope.runId, 409);
      if (code === "stale_execution_epoch") {
        return { kind: "stale_epoch_rejected", status: 409 };
      }
      return { kind: "duplicate_in_flight", status: 409 };
    }
    case 410: {
      // Only a bounded JSON record whose `code` is exactly "tenant_erased" is a runner
      // erasure claim (confirmed against the Worker tombstone by the Workflow); any other
      // 410 (read failure, oversize, non-JSON, non-record) is a stray status. Body text
      // never reaches telemetry.
      const code = await readDispatchErrorCode(res, input.telemetry, cleanEnvelope.runId, 410);
      if (code === "tenant_erased") {
        return { kind: "runner_claimed_tenant_erased", status: 410 };
      }
      return { kind: "unexpected_status", status: 410 };
    }
    case 429:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "retryable_upstream", status: 429 };
    case 502:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "retryable_upstream", status: 502 };
    case 503:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "retryable_upstream", status: 503 };
    case 504:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "reconcile_by_op_key", status: 504, reason: "gateway_timeout" };
    case 524:
      await res.body?.cancel().catch(() => undefined);
      return { kind: "reconcile_by_op_key", status: 524, reason: "cloudflare_edge_timeout_524" };
    default:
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
 * Read-only external reconciliation probe result for ambiguous 504/524/timeout
 * dispatch outcomes (ADR-344 §1.5 guarantee 4, Gate 2 hardening).
 */
export type ExternalReconcileResult =
  | { readonly kind: "found_running"; readonly opKey: string }
  | {
      readonly kind: "found_completed";
      readonly opKey: string;
      readonly outcome: "succeeded" | "failed";
      readonly headSha?: string;
    }
  | { readonly kind: "not_found"; readonly opKey: string }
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
  readonly callbackEnvelope?: MinimalOrchestratorEnvelope;
  readonly reconcileResult?: ExternalReconcileResult;
}

const NOOP_TELEMETRY: TelemetrySink = {
  emit(): void {
    // intentionally silent default when caller omits telemetry sink
  },
};

/**
 * FactoryRunWorkflow implementing async Tunnel dispatch, API-valid
 * `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })`,
 * step-name memoization across retries, external `reconcile-by-opKey` probing
 * on 504/524, OCC state commits, and narrowed timeout catch.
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
  }

  /**
   * Commits a terminal run transition via OCC without clobbering already-terminal
   * runs or newer execution epochs, mirroring conflicts to telemetry.
   */
  private async commitTerminalOutcome(
    params: FactoryRunParams,
    targetStatus: "succeeded" | "timed_out" | "failed" | "cancelled",
    terminationReason?: string,
    options: { readonly skipTombstoneRecheck?: boolean } = {},
  ): Promise<"succeeded" | "timed_out" | "failed" | "cancelled"> {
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
   * DI-1 (CLO ruling): a runner 410 `tenant_erased` claim rides an unsigned body, so it
   * cancels the run only when the Worker's own tombstone confirms it. False, a failed
   * read, or no tombstone dependency commits `failed` / `dispatch_runner_erased_unconfirmed`
   * (no retry, no deletion). The tombstone read happens inside the commit step, so a
   * replay reuses the saved status instead of re-reading.
   *
   * A thrown tombstone read commits unconfirmed without step retry by design: the outcome
   * asserts no erasure and has no side effect, and a confirmed erasure cascades the run row;
   * contrast the dispatch pre-check, which guards a not-yet-made dispatch (CLO ruling D1).
   */
  private async commitRunnerClaimedErasure(
    params: FactoryRunParams,
    step: WorkflowStepPort,
    commitStepName: string,
  ): Promise<"succeeded" | "timed_out" | "failed" | "cancelled"> {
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
      const status = await this.commitTerminalOutcome(params, "failed", "dispatch_runner_erased_unconfirmed", {
        skipTombstoneRecheck: tombstone !== "not_erased",
      });
      if (status === "failed") {
        this.telemetry.emit({
          event: "dispatch_runner_erased_unconfirmed",
          level: "error",
          reason: `tombstone_${tombstone}`,
          surface: "workflow",
          runId: params.runId,
        });
      }
      return status;
    });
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

    const dispatchStepName =
      params.stageAttempt === 1
        ? "dispatch-stage"
        : `dispatch-stage-attempt-${params.stageAttempt}`;
    const waitStepName =
      params.stageAttempt === 1
        ? "wait-stage-completion"
        : `wait-stage-completion-attempt-${params.stageAttempt}`;
    const commitStepName =
      params.stageAttempt === 1
        ? "commit-run-outcome"
        : `commit-run-outcome-attempt-${params.stageAttempt}`;

    const dispatchOutcome = await step.do<DispatchOutcome>(dispatchStepName, async () => {
      if (this.isTenantErased !== undefined && (await this.isTenantErased(params.tenantId))) {
        return { kind: "tenant_erased", status: 410 };
      }
      return dispatchStageOverTunnel({
        fetcher: this.tunnelFetcher,
        dispatchUrl: this.dispatchUrl,
        accessClientId: this.accessClientId,
        accessClientSecret: this.accessClientSecret,
        hmacSecret: this.hmacSecret,
        nonce: crypto.randomUUID(),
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
          timeoutMs: params.timeoutMs,
        },
        telemetry: this.telemetry,
      });
    });

    let effectiveDispatchOutcome: DispatchOutcome = dispatchOutcome;
    let recordedReconcileResult: ExternalReconcileResult | undefined;
    let proceedToWait = false;
    switch (dispatchOutcome.kind) {
      case "accepted":
      case "duplicate_in_flight":
        proceedToWait = true;
        break;
      case "reconcile_by_op_key": {
        this.telemetry.emit({
          event: "dispatch_reconcile_required",
          level: "warning",
          reason: dispatchOutcome.reason,
          surface: "workflow",
          runId: params.runId,
        });
        if (this.reconciler === undefined) {
          proceedToWait = true;
          break;
        }
        const reconcileStepName =
          params.stageAttempt === 1
            ? "reconcile-stage-by-opkey"
            : `reconcile-stage-by-opkey-attempt-${params.stageAttempt}`;
        const reconcileResult = await step.do<ExternalReconcileResult>(
          reconcileStepName,
          async () => {
            try {
              return await this.reconciler!.reconcileByOpKey({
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
          },
        );
        recordedReconcileResult = reconcileResult;
        if (reconcileResult.kind !== "probe_error" && reconcileResult.opKey !== params.opKey) {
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
        switch (reconcileResult.kind) {
          case "found_running":
            proceedToWait = true;
            break;
          case "found_completed": {
            const target = reconcileResult.outcome === "succeeded" ? "succeeded" : "failed";
            const finalStatus = await step.do(commitStepName, async () =>
              this.commitTerminalOutcome(
                params,
                target,
                target === "failed" ? "reconciled_remote_failure" : undefined,
              ),
            );
            return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
          }
          case "not_found": {
            const retryStepName =
              params.stageAttempt === 1
                ? "redispatch-stage-after-reconcile"
                : `redispatch-stage-after-reconcile-attempt-${params.stageAttempt}`;
            const retryOutcome = await step.do<DispatchOutcome>(retryStepName, async () => {
              if (this.isTenantErased !== undefined && (await this.isTenantErased(params.tenantId))) {
                return { kind: "tenant_erased", status: 410 };
              }
              return dispatchStageOverTunnel({
                fetcher: this.tunnelFetcher,
                dispatchUrl: this.dispatchUrl,
                accessClientId: this.accessClientId,
                accessClientSecret: this.accessClientSecret,
                hmacSecret: this.hmacSecret,
                nonce: crypto.randomUUID(),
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
                  timeoutMs: params.timeoutMs,
                },
                telemetry: this.telemetry,
              });
            });
            effectiveDispatchOutcome = retryOutcome;
            switch (retryOutcome.kind) {
              case "tenant_erased": {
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
              case "runner_claimed_tenant_erased": {
                const finalStatus = await this.commitRunnerClaimedErasure(params, step, commitStepName);
                return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
              }
              case "accepted":
              case "duplicate_in_flight":
              case "reconcile_by_op_key":
                proceedToWait = true;
                break;
              case "unexpected_sync_200":
              case "auth_rejected":
              case "access_or_waf_blocked":
              case "stale_epoch_rejected":
              case "retryable_upstream":
              case "transport_or_redirect_error":
              case "unexpected_status": {
                this.telemetry.emit({
                  event: "dispatch_failed",
                  level: "error",
                  reason: `redispatch_${retryOutcome.kind}`,
                  surface: "workflow",
                  runId: params.runId,
                  ...(retryOutcome.kind === "unexpected_status"
                    ? { extra: { status: retryOutcome.status } }
                    : {}),
                });
                const finalStatus = await step.do(commitStepName, async () =>
                  this.commitTerminalOutcome(params, "failed", `redispatch_${retryOutcome.kind}`),
                );
                return { status: finalStatus, dispatchOutcome: effectiveDispatchOutcome, reconcileResult };
              }
              default: {
                const _exhaustiveRetry: never = retryOutcome;
                throw new Error(`Unhandled redispatch outcome: ${JSON.stringify(_exhaustiveRetry)}`);
              }
            }
            break;
          }
          case "probe_error": {
            this.telemetry.emit({
              event: "dispatch_reconcile_failed",
              level: "error",
              reason: reconcileResult.reason,
              surface: "workflow",
              runId: params.runId,
            });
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
        break;
      }
      case "tenant_erased": {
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
        return {
          status: finalStatus,
          dispatchOutcome: effectiveDispatchOutcome,
          ...(recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {}),
        };
      }
      case "runner_claimed_tenant_erased": {
        const finalStatus = await this.commitRunnerClaimedErasure(params, step, commitStepName);
        return {
          status: finalStatus,
          dispatchOutcome: effectiveDispatchOutcome,
          ...(recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {}),
        };
      }
      case "unexpected_sync_200":
      case "auth_rejected":
      case "access_or_waf_blocked":
      case "stale_epoch_rejected":
      case "retryable_upstream":
      case "transport_or_redirect_error":
      case "unexpected_status": {
        this.telemetry.emit({
          event: "dispatch_failed",
          level: "error",
          reason: dispatchOutcome.kind,
          surface: "workflow",
          runId: params.runId,
          ...(dispatchOutcome.kind === "unexpected_status"
            ? { extra: { status: dispatchOutcome.status } }
            : {}),
        });
        const finalStatus = await step.do(commitStepName, async () =>
          this.commitTerminalOutcome(params, "failed", `dispatch_${dispatchOutcome.kind}`),
        );
        return {
        status: finalStatus,
        dispatchOutcome: effectiveDispatchOutcome,
        ...(recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {}),
      };
      }
      default: {
        const _exhaustive: never = dispatchOutcome;
        throw new Error(`Unhandled dispatch outcome: ${JSON.stringify(_exhaustive)}`);
      }
    }

    if (!proceedToWait) {
      return {
        status: "failed",
        dispatchOutcome: effectiveDispatchOutcome,
        ...(recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {}),
      };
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
      const finalStatus = await step.do(commitStepName, async () =>
        this.commitTerminalOutcome(params, "timed_out", "ttl_exceeded"),
      );
      return {
        status: finalStatus,
        dispatchOutcome: effectiveDispatchOutcome,
        ...(recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {}),
      };
    }

    const cleanCallback = assertMinimalOrchestratorPayload(
      eventResult.payload,
      "workflow",
      this.telemetry,
    );
    if (
      cleanCallback.runId !== params.runId ||
      cleanCallback.tenantId !== params.tenantId ||
      cleanCallback.projectId !== params.projectId ||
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

    const targetStatus: "succeeded" | "failed" =
      cleanCallback.outcome === "failed" || cleanCallback.status === "failed"
        ? "failed"
        : "succeeded";
    const finalStatus = await step.do(commitStepName, async () =>
      this.commitTerminalOutcome(
        params,
        targetStatus,
        targetStatus === "failed" ? "stage_failed" : undefined,
      ),
    );

    return {
      status: finalStatus,
      dispatchOutcome: effectiveDispatchOutcome,
      callbackEnvelope: cleanCallback,
      ...(recordedReconcileResult !== undefined ? { reconcileResult: recordedReconcileResult } : {}),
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
  private readonly runRepo: RunStateRepository | undefined;
  private readonly nowMs: () => number;

  constructor(
    binding: WorkflowBindingPort,
    jurisdiction: "eu",
    telemetry?: TelemetrySink,
    runRepo?: RunStateRepository,
    nowMs?: () => number,
  ) {
    this.binding = binding;
    this.jurisdiction = jurisdiction;
    this.telemetry = telemetry;
    this.runRepo = runRepo;
    this.nowMs = nowMs ?? (() => Date.now());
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

  constructor(
    binding: WorkflowBindingPort,
    telemetry?: TelemetrySink,
    runRepo?: RunStateRepository,
    nowMs?: () => number,
  ) {
    this.binding = binding;
    this.telemetry = telemetry;
    this.runRepo = runRepo;
    this.nowMs = nowMs;
  }

  createProvider(jurisdiction: "eu"): OrchestratorProvider {
    return new CloudflareOrchestratorAdapter(
      this.binding,
      jurisdiction,
      this.telemetry,
      this.runRepo,
      this.nowMs,
    );
  }
}
