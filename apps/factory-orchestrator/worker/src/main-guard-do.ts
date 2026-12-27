/**
 * Gate 1 Ask #2a: EU-pinned hibernation-safe `MainGuardDO` and
 * `CloudflareMainGuardCoordinator` (`implements RepositoryCoordinator`).
 *
 * Security & cost invariants:
 * - Authenticates internal RPC HMAC (`soleur-factory/v1/main-guard`) INSIDE `MainGuardDO.fetch()`
 *   over streaming `readCapped(request, 16 KB)` with repoId bound into the signed path
 *   (`/v1/main-guard/<repoId>/<action>`) and enforced against stored `existing.repoId`.
 * - Redacts `activeRepairLease.attestationMac` on read-only `/state` responses.
 * - Always resolves Durable Object stubs via `namespace.jurisdiction("eu").idFromName(repoId)`.
 * - Single-row `repo_guard_state` schema, unchanged-heartbeat no-op suppression within 75% TTL
 *   (clock-skew-aware), lazy on-read 3-signal SHA+TTL freshness (`alarmCalls === 0`),
 *   and ZERO outbound `fetch()`.
 */

import {
  CONTROL_OR_SEP_RE,
  FORBIDDEN_PROTO_KEYS,
  GuardRefusalError,
  SHA_RE,
  UTF8_DECODER,
  UTF8_ENCODER,
  assertSegmentId,
  bytesToHex,
  detectSensitivePatternClass,
  hexToBytes,
  isRecord,
  isTimestampExpiredOrInvalid,
  parseIsoTimestampMs,
  readCapped,
  type AuthorizationLane,
  type CoordinatorAdmissionResult,
  type FencingLeaseResult,
  type GuardRefusalReason,
  type HealthSignal,
  type RepairLease,
  type RepoGuardState,
  type RepositoryCoordinator,
  type TelemetrySink,
} from "./contracts.ts";
import {
  BoundedNonceStore,
  createCanonicalHmacHeader,
  verifyCanonicalHmacHeader,
  type NonceReplayStore,
} from "../../contract/canonical-hmac.ts";

const STATE_ROW_KEY = "repo_guard_state";
export const MAIN_GUARD_HMAC_DOMAIN = "soleur-factory/v1/main-guard";
const REPAIR_ATTESTATION_DOMAIN = "soleur-factory/v1/repair-lease";
const MAIN_GUARD_MAX_BODY_BYTES = 16 * 1024;
const FUTURE_SKEW_MAX_MS = 60_000;
const HEARTBEAT_NOOP_RATIO = 0.75;
const DEFAULT_REPAIR_TTL_SECONDS = 900;
const MAX_REPAIR_TTL_SECONDS = 3600;
const DO_PATH_RE = /^\/v1\/main-guard\/([a-z0-9][a-z0-9_-]{0,63})\/(state|health|acquire-lease|verify-admission|trip-andon|clear-andon)$/;

export interface MainGuardStorageTxn {
  get<T>(key: string): Promise<T | undefined>;
  put<T>(key: string, value: T): Promise<void>;
  delete(key: string): Promise<boolean>;
}

export interface MainGuardStorage {
  get<T>(key: string): Promise<T | undefined>;
  put<T>(key: string, value: T): Promise<void>;
  delete(key: string): Promise<boolean>;
  transaction<T>(closure: (txn: MainGuardStorageTxn) => Promise<T>): Promise<T>;
}

export interface MainGuardDOId {
  readonly name: string;
  readonly jurisdiction: string | null;
}

export interface MainGuardDOStub {
  fetch(input: Request | string, init?: RequestInit): Promise<Response>;
}

export interface MainGuardDONamespace {
  idFromName(name: string): MainGuardDOId;
  jurisdiction(location: string): {
    idFromName(name: string): MainGuardDOId;
    get(id: MainGuardDOId): MainGuardDOStub;
  };
  get(id: MainGuardDOId): MainGuardDOStub;
}

function defaultRepoState(repoId: string, nowIso: string): RepoGuardState {
  return {
    repoId,
    currentMainSha: "0000000000000000",
    fencingToken: 0,
    guardEpoch: 0,
    normalMergesPaused: false,
    allowPipelinedDeploys: false,
    ciSignal: null,
    deploySignal: null,
    serviceSignal: null,
    activeRepairLease: null,
    updatedAtIso: nowIso,
  };
}

function redactStateForRead(state: RepoGuardState): RepoGuardState {
  if (state.activeRepairLease === null) {
    return state;
  }
  const { attestationMac: _omitted, ...safeLease } = state.activeRepairLease;
  return {
    ...state,
    activeRepairLease: safeLease,
  };
}

function assertAllowedBodyKeys(
  body: Record<string, unknown>,
  allowed: ReadonlySet<string>,
  telemetry?: TelemetrySink,
): void {
  const proto: unknown = Object.getPrototypeOf(body);
  if (proto !== Object.prototype && proto !== null) {
    throw new GuardRefusalError("prototype_pollution_refused", 400, "Non-plain object rejected in MainGuardDO");
  }
  for (const key of Object.getOwnPropertyNames(body)) {
    if (FORBIDDEN_PROTO_KEYS.has(key)) {
      telemetry?.emit({
        event: "redaction_refusal",
        level: "error",
        reason: "prototype_pollution_refused",
        surface: "coordinator",
      });
      throw new GuardRefusalError("prototype_pollution_refused", 400, "Forbidden prototype key in MainGuardDO");
    }
    if (!allowed.has(key)) {
      telemetry?.emit({
        event: "redaction_refusal",
        level: "error",
        reason: "unknown_envelope_field_refused",
        surface: "coordinator",
        extra: { keyLength: key.length },
      });
      throw new GuardRefusalError("unknown_envelope_field_refused", 400, "Unknown field in MainGuardDO request");
    }
  }
}

function assertValidSha(value: unknown, field: string): string {
  if (typeof value !== "string" || CONTROL_OR_SEP_RE.test(value) || !SHA_RE.test(value)) {
    throw new GuardRefusalError("invalid_envelope_value", 400, `Invalid SHA for ${field}`, { field });
  }
  return value;
}

function assertCleanReasonToken(value: unknown, telemetry?: TelemetrySink): string {
  if (typeof value !== "string" || value.length === 0 || value.length > 128 || CONTROL_OR_SEP_RE.test(value)) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid reason string", { field: "reason" });
  }
  const sensitive = detectSensitivePatternClass(value);
  if (sensitive !== null) {
    telemetry?.emit({
      event: "redaction_refusal",
      level: "error",
      reason: "unredacted_payload_refused",
      surface: "coordinator",
      extra: { patternClass: sensitive },
    });
    throw new GuardRefusalError(
      "unredacted_payload_refused",
      422,
      `Sensitive pattern (${sensitive}) refused in MainGuardDO reason`,
      { patternClass: sensitive },
    );
  }
  return value;
}

const HEALTH_SIGNAL_KEYS: ReadonlySet<string> = new Set([
  "source",
  "verdict",
  "observedAtIso",
  "ttlSeconds",
  "commitSha",
  "deployedSha",
]);

function parseHealthSignal(raw: unknown, telemetry?: TelemetrySink): HealthSignal {
  if (!isRecord(raw)) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "Health signal must be an object");
  }
  assertAllowedBodyKeys(raw, HEALTH_SIGNAL_KEYS, telemetry);
  const source = raw["source"];
  const verdict = raw["verdict"];
  const observedAtIso = raw["observedAtIso"];
  const ttlSeconds = raw["ttlSeconds"];
  const commitSha = assertValidSha(raw["commitSha"], "commitSha");
  const deployedSha = raw["deployedSha"];

  if (
    (source !== "ci" && source !== "deploy" && source !== "service_health") ||
    (verdict !== "healthy" && verdict !== "degraded" && verdict !== "unhealthy" && verdict !== "unknown") ||
    typeof observedAtIso !== "string" ||
    typeof ttlSeconds !== "number" ||
    !Number.isFinite(ttlSeconds)
  ) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "Malformed HealthSignal fields");
  }
  parseIsoTimestampMs(observedAtIso, "observedAtIso");

  return {
    source,
    verdict,
    observedAtIso,
    ttlSeconds,
    commitSha,
    ...(deployedSha !== undefined ? { deployedSha: assertValidSha(deployedSha, "deployedSha") } : {}),
  };
}

function isSingleSignalFresh(
  signal: HealthSignal | null,
  nowMs: number,
  currentMainSha: string,
  allowPipelinedDeploys: boolean,
  referenceDeployedSha?: string,
): boolean {
  if (signal === null) return false;
  if (signal.verdict !== "healthy") return false;
  if (!Number.isFinite(signal.ttlSeconds) || signal.ttlSeconds <= 0) return false;

  let observedMs: number;
  try {
    observedMs = parseIsoTimestampMs(signal.observedAtIso, "observedAtIso");
  } catch {
    return false;
  }

  // Reject future clock skew > 60s
  if (observedMs > nowMs + FUTURE_SKEW_MAX_MS) {
    return false;
  }
  // Reject expired signal (observedAt + ttl <= now)
  if (observedMs + signal.ttlSeconds * 1000 <= nowMs) {
    return false;
  }

  if (signal.source === "ci") {
    return signal.commitSha === currentMainSha;
  }
  if (signal.source === "deploy") {
    if (!allowPipelinedDeploys) {
      return signal.commitSha === currentMainSha && signal.deployedSha === currentMainSha;
    }
    return signal.deployedSha !== undefined && signal.deployedSha === signal.commitSha;
  }
  // service_health
  if (!allowPipelinedDeploys) {
    return signal.commitSha === currentMainSha;
  }
  return referenceDeployedSha !== undefined
    ? signal.commitSha === referenceDeployedSha
    : signal.commitSha === currentMainSha;
}

/**
 * Evaluates lazy on-read 3-signal SHA+TTL freshness without any Durable Object alarm.
 */
export function areAllThreeSignalsFresh(state: RepoGuardState, nowMs: number): boolean {
  const refDeployedSha = state.deploySignal?.deployedSha;
  return (
    isSingleSignalFresh(state.ciSignal, nowMs, state.currentMainSha, state.allowPipelinedDeploys) &&
    isSingleSignalFresh(state.deploySignal, nowMs, state.currentMainSha, state.allowPipelinedDeploys) &&
    isSingleSignalFresh(
      state.serviceSignal,
      nowMs,
      state.currentMainSha,
      state.allowPipelinedDeploys,
      refDeployedSha,
    )
  );
}

function isUnchangedHeartbeatWithinNoopWindow(
  existing: HealthSignal | null,
  incoming: HealthSignal,
  nowMs: number,
): boolean {
  if (existing === null) return false;
  if (
    existing.source !== incoming.source ||
    existing.verdict !== incoming.verdict ||
    existing.commitSha !== incoming.commitSha ||
    existing.deployedSha !== incoming.deployedSha ||
    existing.ttlSeconds !== incoming.ttlSeconds
  ) {
    return false;
  }
  if (existing.ttlSeconds <= 0) return false;
  let existingObservedMs: number;
  let incomingObservedMs: number;
  try {
    existingObservedMs = parseIsoTimestampMs(existing.observedAtIso, "observedAtIso");
    incomingObservedMs = parseIsoTimestampMs(incoming.observedAtIso, "observedAtIso");
  } catch {
    return false;
  }
  // Never suppress a skewed (>60s) or expired incoming heartbeat as a no-op.
  if (incomingObservedMs > nowMs + FUTURE_SKEW_MAX_MS || incomingObservedMs + incoming.ttlSeconds * 1000 <= nowMs) {
    return false;
  }
  const elapsedMs = nowMs - existingObservedMs;
  // Permit valid producer forward clock skew within [-FUTURE_SKEW_MAX_MS, +0.75 * ttl).
  return elapsedMs >= -FUTURE_SKEW_MAX_MS && elapsedMs < existing.ttlSeconds * 1000 * HEARTBEAT_NOOP_RATIO;
}

function applySignalToState(state: RepoGuardState, signal: HealthSignal, nowIso: string): RepoGuardState {
  switch (signal.source) {
    case "ci":
      return { ...state, ciSignal: signal, updatedAtIso: nowIso };
    case "deploy":
      return { ...state, deploySignal: signal, updatedAtIso: nowIso };
    case "service_health":
      return { ...state, serviceSignal: signal, updatedAtIso: nowIso };
  }
}

function getSignalFromState(state: RepoGuardState, source: HealthSignal["source"]): HealthSignal | null {
  switch (source) {
    case "ci":
      return state.ciSignal;
    case "deploy":
      return state.deploySignal;
    case "service_health":
      return state.serviceSignal;
  }
}

function denyAdmission(state: RepoGuardState, reason: GuardRefusalReason): CoordinatorAdmissionResult {
  return {
    admitted: false,
    reason,
    fencingToken: state.fencingToken,
    guardEpoch: state.guardEpoch,
    currentMainSha: state.currentMainSha,
    normalMergesPaused: state.normalMergesPaused,
  };
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

function buildRepairAttestationBytes(input: {
  readonly repoId: string;
  readonly runId: string;
  readonly prNumber: number;
  readonly fencingToken: number;
  readonly guardEpoch: number;
}): Uint8Array<ArrayBuffer> {
  const encoded = UTF8_ENCODER.encode(
    [
      REPAIR_ATTESTATION_DOMAIN,
      input.repoId,
      input.runId,
      String(input.prNumber),
      String(input.fencingToken),
      String(input.guardEpoch),
    ].join("\n"),
  );
  const copy = new Uint8Array(new ArrayBuffer(encoded.byteLength));
  copy.set(encoded);
  return copy;
}

const STATE_KEYS: ReadonlySet<string> = new Set(["repoId"]);
const HEALTH_KEYS: ReadonlySet<string> = new Set([
  "repoId",
  "signal",
  "currentMainSha",
  "allowPipelinedDeploys",
]);
const ACQUIRE_KEYS: ReadonlySet<string> = new Set([
  "repoId",
  "lane",
  "runId",
  "prNumber",
  "ttlSeconds",
]);
const VERIFY_KEYS: ReadonlySet<string> = new Set([
  "repoId",
  "lane",
  "fencingToken",
  "guardEpoch",
  "runId",
  "prNumber",
  "repairAttestationMac",
]);
const TRIP_KEYS: ReadonlySet<string> = new Set(["repoId", "reason", "failingSignal"]);
const CLEAR_KEYS: ReadonlySet<string> = new Set(["repoId", "currentMainSha", "releaseRepairRunId"]);

/**
 * EU-pinned hibernation-safe Durable Object owning per-repository fencing token,
 * guard epoch, 3-signal freshness, Andon pause, and signed repair lease.
 */
export class MainGuardDO {
  private readonly storage: MainGuardStorage;
  private readonly internalSecret: string;
  private readonly repairAttestationSecret: string;
  private readonly telemetry: TelemetrySink | undefined;
  private readonly nowMs: () => number;
  private readonly nonceStore: BoundedNonceStore | NonceReplayStore;
  private repairKeyPromise: Promise<CryptoKey> | null = null;

  constructor(deps: {
    readonly storage: MainGuardStorage;
    readonly internalSecret: string;
    readonly repairAttestationSecret: string;
    readonly telemetry?: TelemetrySink;
    readonly nonceStore?: BoundedNonceStore | NonceReplayStore;
    readonly nowMs?: () => number;
  }) {
    this.storage = deps.storage;
    this.internalSecret = deps.internalSecret;
    this.repairAttestationSecret = deps.repairAttestationSecret;
    this.telemetry = deps.telemetry;
    this.nonceStore = deps.nonceStore ?? new BoundedNonceStore(2_000);
    this.nowMs = deps.nowMs ?? (() => Date.now());
  }

  private getRepairKey(): Promise<CryptoKey> {
    if (this.repairKeyPromise === null) {
      const encoded = UTF8_ENCODER.encode(this.repairAttestationSecret);
      const raw = new Uint8Array(new ArrayBuffer(encoded.byteLength));
      raw.set(encoded);
      this.repairKeyPromise = crypto.subtle.importKey(
        "raw",
        raw,
        { name: "HMAC", hash: "SHA-256" },
        false,
        ["sign", "verify"],
      );
    }
    return this.repairKeyPromise;
  }

  private async signRepairAttestation(input: {
    readonly repoId: string;
    readonly runId: string;
    readonly prNumber: number;
    readonly fencingToken: number;
    readonly guardEpoch: number;
  }): Promise<string> {
    const key = await this.getRepairKey();
    const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, buildRepairAttestationBytes(input)));
    return bytesToHex(sig);
  }

  private async verifyRepairAttestation(input: {
    readonly repoId: string;
    readonly runId: string;
    readonly prNumber: number;
    readonly fencingToken: number;
    readonly guardEpoch: number;
    readonly macHex: string;
  }): Promise<boolean> {
    const sigBytes = hexToBytes(input.macHex);
    if (sigBytes === null || sigBytes.byteLength !== 32) {
      return false;
    }
    const key = await this.getRepairKey();
    return crypto.subtle.verify("HMAC", key, sigBytes, buildRepairAttestationBytes(input));
  }

  private assertRepoOwner(existing: RepoGuardState | undefined, repoId: string): void {
    if (existing !== undefined && existing.repoId !== repoId) {
      throw new GuardRefusalError(
        "cross_repo_mismatch",
        403,
        "Request repoId does not match Durable Object owner repoId",
      );
    }
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const read = await readCapped(request, MAIN_GUARD_MAX_BODY_BYTES);
    if (!read.ok) {
      return jsonResponse({ reason: read.reason }, 413);
    }

    const auth = await verifyCanonicalHmacHeader({
      domain: MAIN_GUARD_HMAC_DOMAIN,
      secret: this.internalSecret,
      direction: "worker-to-do",
      method: request.method,
      path: url.pathname,
      timestampSec: request.headers.get("x-soleur-timestamp") ?? "",
      nonce: request.headers.get("x-soleur-nonce") ?? "",
      opKey: request.headers.get("soleur-op-key") ?? "",
      executionEpoch: request.headers.get("x-soleur-execution-epoch") ?? "0",
      bodyBytes: read.bytes,
      signatureHex: request.headers.get("x-soleur-signature") ?? "",
      nowMs: this.nowMs(),
      nonceStore: this.nonceStore,
    });
    if (!auth.ok) {
      this.telemetry?.emit({
        event: "do_auth_refusal",
        level: "error",
        reason: auth.reason,
        surface: "coordinator",
      });
      return jsonResponse({ reason: auth.reason }, 401);
    }

    const pathMatch = DO_PATH_RE.exec(url.pathname);
    if (pathMatch === null) {
      return jsonResponse({ reason: "not_found" }, 404);
    }
    const pathRepoId = pathMatch[1];
    const action = pathMatch[2];
    if (pathRepoId === undefined || action === undefined) {
      return jsonResponse({ reason: "not_found" }, 404);
    }

    let parsed: unknown = {};
    if (read.bytes.byteLength > 0) {
      try {
        parsed = JSON.parse(UTF8_DECODER.decode(read.bytes));
      } catch {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }
    }
    if (!isRecord(parsed)) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }

    try {
      const bodyRepoId = assertSegmentId(parsed["repoId"], "repoId");
      if (bodyRepoId !== pathRepoId) {
        throw new GuardRefusalError(
          "cross_repo_mismatch",
          403,
          "Body repoId does not match signed path repoId",
        );
      }
      const headerRepoId = request.headers.get("x-soleur-repo-id");
      if (headerRepoId !== null && headerRepoId !== pathRepoId) {
        throw new GuardRefusalError(
          "cross_repo_mismatch",
          403,
          "Routing header repoId does not match signed path repoId",
        );
      }

      switch (action) {
        case "state":
          return await this.handleGetState(parsed, pathRepoId);
        case "health":
          return await this.handleRecordHealth(parsed, pathRepoId);
        case "acquire-lease":
          return await this.handleAcquireLease(parsed, pathRepoId);
        case "verify-admission":
          return await this.handleVerifyAdmission(parsed, pathRepoId);
        case "trip-andon":
          return await this.handleTripAndon(parsed, pathRepoId);
        case "clear-andon":
          return await this.handleClearAndon(parsed, pathRepoId);
        default:
          return jsonResponse({ reason: "not_found" }, 404);
      }
    } catch (err) {
      if (err instanceof GuardRefusalError) {
        return jsonResponse({ reason: err.reason }, err.statusCode);
      }
      throw err;
    }
  }

  private async handleGetState(body: Record<string, unknown>, repoId: string): Promise<Response> {
    assertAllowedBodyKeys(body, STATE_KEYS, this.telemetry);
    const existing = await this.storage.get<RepoGuardState>(STATE_ROW_KEY);
    this.assertRepoOwner(existing, repoId);
    const state = existing ?? defaultRepoState(repoId, new Date(this.nowMs()).toISOString());
    return jsonResponse(redactStateForRead(state));
  }

  private async handleRecordHealth(body: Record<string, unknown>, repoId: string): Promise<Response> {
    assertAllowedBodyKeys(body, HEALTH_KEYS, this.telemetry);
    const signal = parseHealthSignal(body["signal"], this.telemetry);
    const nextMainSha =
      body["currentMainSha"] !== undefined
        ? assertValidSha(body["currentMainSha"], "currentMainSha")
        : undefined;
    const nextAllowPipelined =
      body["allowPipelinedDeploys"] !== undefined
        ? typeof body["allowPipelinedDeploys"] === "boolean"
          ? body["allowPipelinedDeploys"]
          : (() => {
              throw new GuardRefusalError("invalid_envelope_value", 400, "allowPipelinedDeploys must be boolean");
            })()
        : undefined;

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const result = await this.storage.transaction(async (txn) => {
      const existing = await txn.get<RepoGuardState>(STATE_ROW_KEY);
      this.assertRepoOwner(existing, repoId);
      const current = existing ?? defaultRepoState(repoId, nowIso);
      const effectiveMainSha = nextMainSha ?? current.currentMainSha;
      const effectivePipelined = nextAllowPipelined ?? current.allowPipelinedDeploys;

      const existingSig = getSignalFromState(current, signal.source);
      if (
        effectiveMainSha === current.currentMainSha &&
        effectivePipelined === current.allowPipelinedDeploys &&
        isUnchangedHeartbeatWithinNoopWindow(existingSig, signal, nowMs)
      ) {
        return { state: redactStateForRead(current), persisted: false };
      }

      const updatedBase: RepoGuardState = {
        ...current,
        currentMainSha: effectiveMainSha,
        allowPipelinedDeploys: effectivePipelined,
      };
      const updated = applySignalToState(updatedBase, signal, nowIso);
      await txn.put(STATE_ROW_KEY, updated);
      return { state: redactStateForRead(updated), persisted: true };
    });

    return jsonResponse(result);
  }

  private async handleAcquireLease(body: Record<string, unknown>, repoId: string): Promise<Response> {
    assertAllowedBodyKeys(body, ACQUIRE_KEYS, this.telemetry);
    const lane = body["lane"];
    const runId = assertSegmentId(body["runId"], "runId");
    const prNumber = body["prNumber"];
    const rawTtl = body["ttlSeconds"];
    const ttlSeconds = rawTtl === undefined ? DEFAULT_REPAIR_TTL_SECONDS : rawTtl;
    if (
      (lane !== "normal" && lane !== "repair") ||
      typeof prNumber !== "number" ||
      !Number.isSafeInteger(prNumber) ||
      prNumber <= 0 ||
      typeof ttlSeconds !== "number" ||
      !Number.isFinite(ttlSeconds) ||
      ttlSeconds <= 0 ||
      ttlSeconds > MAX_REPAIR_TTL_SECONDS
    ) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid acquire-lease parameters");
    }

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const result = await this.storage.transaction<FencingLeaseResult>(async (txn) => {
      const existing = await txn.get<RepoGuardState>(STATE_ROW_KEY);
      this.assertRepoOwner(existing, repoId);
      const current = existing ?? defaultRepoState(repoId, nowIso);

      if (lane === "normal") {
        if (current.normalMergesPaused) {
          return {
            granted: false,
            reason: "main_guard_paused",
            fencingToken: current.fencingToken,
            guardEpoch: current.guardEpoch,
            state: redactStateForRead(current),
          };
        }
        if (!areAllThreeSignalsFresh(current, nowMs)) {
          return {
            granted: false,
            reason: "main_guard_unhealthy",
            fencingToken: current.fencingToken,
            guardEpoch: current.guardEpoch,
            state: redactStateForRead(current),
          };
        }
        const nextState: RepoGuardState = {
          ...current,
          fencingToken: current.fencingToken + 1,
          updatedAtIso: nowIso,
        };
        await txn.put(STATE_ROW_KEY, nextState);
        return {
          granted: true,
          fencingToken: nextState.fencingToken,
          guardEpoch: nextState.guardEpoch,
          state: redactStateForRead(nextState),
        };
      }

      // Repair lane: non-deadlocking even when normalMergesPaused === true
      const existingLease = current.activeRepairLease;
      if (
        existingLease !== null &&
        !isTimestampExpiredOrInvalid(existingLease.expiresAtIso, nowMs) &&
        existingLease.runId !== runId
      ) {
        return {
          granted: false,
          reason: "repair_lane_unauthorized",
          fencingToken: current.fencingToken,
          guardEpoch: current.guardEpoch,
          state: redactStateForRead(current),
        };
      }

      const nextToken = current.fencingToken + 1;
      const attestationMac = await this.signRepairAttestation({
        repoId,
        runId,
        prNumber,
        fencingToken: nextToken,
        guardEpoch: current.guardEpoch,
      });

      const nextState: RepoGuardState = {
        ...current,
        fencingToken: nextToken,
        activeRepairLease: {
          runId,
          prNumber,
          fencingToken: nextToken,
          guardEpoch: current.guardEpoch,
          acquiredAtIso: nowIso,
          expiresAtIso: new Date(nowMs + ttlSeconds * 1000).toISOString(),
          attestationMac,
        },
        updatedAtIso: nowIso,
      };
      await txn.put(STATE_ROW_KEY, nextState);
      return {
        granted: true,
        fencingToken: nextState.fencingToken,
        guardEpoch: nextState.guardEpoch,
        state: nextState,
      };
    });

    return jsonResponse(result);
  }

  private async handleVerifyAdmission(body: Record<string, unknown>, repoId: string): Promise<Response> {
    assertAllowedBodyKeys(body, VERIFY_KEYS, this.telemetry);
    const lane = body["lane"];
    const fencingToken = body["fencingToken"];
    const guardEpoch = body["guardEpoch"];
    if (
      (lane !== "normal" && lane !== "repair") ||
      typeof fencingToken !== "number" ||
      !Number.isSafeInteger(fencingToken) ||
      fencingToken < 0 ||
      typeof guardEpoch !== "number" ||
      !Number.isSafeInteger(guardEpoch) ||
      guardEpoch < 0
    ) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid verify-admission parameters");
    }

    const nowMs = this.nowMs();
    const existing = await this.storage.get<RepoGuardState>(STATE_ROW_KEY);
    this.assertRepoOwner(existing, repoId);
    const current = existing ?? defaultRepoState(repoId, new Date(nowMs).toISOString());

    if (lane === "repair") {
      const lease = current.activeRepairLease;
      const runId = typeof body["runId"] === "string" ? body["runId"] : "";
      const prNumber = typeof body["prNumber"] === "number" ? body["prNumber"] : -1;
      const mac = typeof body["repairAttestationMac"] === "string" ? body["repairAttestationMac"] : "";

      if (
        lease === null ||
        isTimestampExpiredOrInvalid(lease.expiresAtIso, nowMs) ||
        lease.runId !== runId ||
        lease.prNumber !== prNumber ||
        lease.fencingToken !== fencingToken ||
        lease.guardEpoch !== guardEpoch
      ) {
        this.telemetry?.emit({
          event: "repair_lane_unauthorized",
          level: "error",
          reason: "repair_lane_unauthorized",
          repoId,
        });
        return jsonResponse(denyAdmission(current, "repair_lane_unauthorized"));
      }

      const macValid = await this.verifyRepairAttestation({
        repoId,
        runId,
        prNumber,
        fencingToken,
        guardEpoch,
        macHex: mac,
      });
      if (!macValid) {
        this.telemetry?.emit({
          event: "repair_lane_unauthorized",
          level: "error",
          reason: "repair_lane_unauthorized",
          repoId,
        });
        return jsonResponse(denyAdmission(current, "repair_lane_unauthorized"));
      }

      const admitted: CoordinatorAdmissionResult = {
        admitted: true,
        fencingToken: lease.fencingToken,
        guardEpoch: lease.guardEpoch,
        currentMainSha: current.currentMainSha,
        normalMergesPaused: current.normalMergesPaused,
      };
      return jsonResponse(admitted);
    }

    let denyReason: GuardRefusalReason | undefined;
    if (current.normalMergesPaused) {
      denyReason = "main_guard_paused";
    } else if (!areAllThreeSignalsFresh(current, nowMs)) {
      denyReason = "main_guard_unhealthy";
    } else if (guardEpoch !== current.guardEpoch) {
      denyReason = "stale_guard_epoch";
    } else if (fencingToken !== current.fencingToken) {
      denyReason = "stale_fencing_token";
    }

    if (denyReason !== undefined) {
      this.telemetry?.emit({
        event: "fencing_rejected",
        level: "warning",
        reason: denyReason,
        repoId,
        extra: {
          presentedToken: fencingToken,
          currentToken: current.fencingToken,
          guardEpoch: current.guardEpoch,
        },
      });
      return jsonResponse(denyAdmission(current, denyReason));
    }

    const admitted: CoordinatorAdmissionResult = {
      admitted: true,
      fencingToken: current.fencingToken,
      guardEpoch: current.guardEpoch,
      currentMainSha: current.currentMainSha,
      normalMergesPaused: current.normalMergesPaused,
    };
    return jsonResponse(admitted);
  }

  private async handleTripAndon(body: Record<string, unknown>, repoId: string): Promise<Response> {
    assertAllowedBodyKeys(body, TRIP_KEYS, this.telemetry);
    const reason =
      body["reason"] !== undefined
        ? assertCleanReasonToken(body["reason"], this.telemetry)
        : "andon_tripped";
    const failingSignal =
      body["failingSignal"] !== undefined
        ? parseHealthSignal(body["failingSignal"], this.telemetry)
        : undefined;

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const nextState = await this.storage.transaction(async (txn) => {
      const existing = await txn.get<RepoGuardState>(STATE_ROW_KEY);
      this.assertRepoOwner(existing, repoId);
      const current = existing ?? defaultRepoState(repoId, nowIso);
      // Drop any expired/malformed repair lease when Andon trips.
      const activeRepairLease =
        current.activeRepairLease !== null &&
        !isTimestampExpiredOrInvalid(current.activeRepairLease.expiresAtIso, nowMs)
          ? current.activeRepairLease
          : null;
      let updated: RepoGuardState = {
        ...current,
        normalMergesPaused: true,
        activeRepairLease,
        fencingToken: current.fencingToken + 1,
        guardEpoch: current.guardEpoch + 1,
        updatedAtIso: nowIso,
      };
      if (failingSignal !== undefined) {
        updated = applySignalToState(updated, failingSignal, nowIso);
      }
      await txn.put(STATE_ROW_KEY, updated);
      return updated;
    });

    this.telemetry?.emit({
      event: "andon_tripped",
      level: "error",
      reason,
      repoId,
      extra: {
        fencingToken: nextState.fencingToken,
        guardEpoch: nextState.guardEpoch,
      },
    });
    return jsonResponse(redactStateForRead(nextState));
  }

  private async handleClearAndon(body: Record<string, unknown>, repoId: string): Promise<Response> {
    assertAllowedBodyKeys(body, CLEAR_KEYS, this.telemetry);
    const currentMainSha = assertValidSha(body["currentMainSha"], "currentMainSha");
    const releaseRepairRunId =
      body["releaseRepairRunId"] !== undefined
        ? assertSegmentId(body["releaseRepairRunId"], "releaseRepairRunId")
        : undefined;

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const result = await this.storage.transaction(async (txn) => {
      const existing = await txn.get<RepoGuardState>(STATE_ROW_KEY);
      this.assertRepoOwner(existing, repoId);
      const current = existing ?? defaultRepoState(repoId, nowIso);
      const candidate: RepoGuardState = { ...current, currentMainSha };
      if (!areAllThreeSignalsFresh(candidate, nowMs)) {
        return {
          cleared: false,
          reason: "andon_clear_precondition_failed" as const,
          state: redactStateForRead(current),
        };
      }
      const lease = current.activeRepairLease;
      if (
        lease !== null &&
        !isTimestampExpiredOrInvalid(lease.expiresAtIso, nowMs) &&
        lease.runId !== releaseRepairRunId
      ) {
        return {
          cleared: false,
          reason: "andon_clear_precondition_failed" as const,
          state: redactStateForRead(current),
        };
      }

      const nextState: RepoGuardState = {
        ...candidate,
        normalMergesPaused: false,
        activeRepairLease: null,
        fencingToken: current.fencingToken + 1,
        guardEpoch: current.guardEpoch + 1,
        updatedAtIso: nowIso,
      };
      await txn.put(STATE_ROW_KEY, nextState);
      return { cleared: true, state: redactStateForRead(nextState) };
    });

    return jsonResponse(result);
  }
}

// Runtime trust-boundary parsers for MainGuardDO JSON responses (zero `as T` casts).
function parseRepairLeaseDto(raw: unknown): RepairLease | null {
  if (raw === null) return null;
  if (!isRecord(raw)) throw new Error("Malformed RepairLease response");
  if (
    typeof raw["runId"] !== "string" ||
    typeof raw["prNumber"] !== "number" ||
    typeof raw["fencingToken"] !== "number" ||
    typeof raw["guardEpoch"] !== "number" ||
    typeof raw["acquiredAtIso"] !== "string" ||
    typeof raw["expiresAtIso"] !== "string"
  ) {
    throw new Error("Malformed RepairLease fields");
  }
  const mac = raw["attestationMac"];
  return {
    runId: raw["runId"],
    prNumber: raw["prNumber"],
    fencingToken: raw["fencingToken"],
    guardEpoch: raw["guardEpoch"],
    acquiredAtIso: raw["acquiredAtIso"],
    expiresAtIso: raw["expiresAtIso"],
    ...(typeof mac === "string" ? { attestationMac: mac } : {}),
  };
}

function parseOptionalSignalDto(raw: unknown): HealthSignal | null {
  if (raw === null) return null;
  return parseHealthSignal(raw);
}

function parseRepoGuardStateDto(raw: unknown): RepoGuardState {
  if (!isRecord(raw)) throw new Error("Malformed RepoGuardState response");
  if (
    typeof raw["repoId"] !== "string" ||
    typeof raw["currentMainSha"] !== "string" ||
    typeof raw["fencingToken"] !== "number" ||
    typeof raw["guardEpoch"] !== "number" ||
    typeof raw["normalMergesPaused"] !== "boolean" ||
    typeof raw["allowPipelinedDeploys"] !== "boolean" ||
    typeof raw["updatedAtIso"] !== "string"
  ) {
    throw new Error("Malformed RepoGuardState fields");
  }
  return {
    repoId: raw["repoId"],
    currentMainSha: raw["currentMainSha"],
    fencingToken: raw["fencingToken"],
    guardEpoch: raw["guardEpoch"],
    normalMergesPaused: raw["normalMergesPaused"],
    allowPipelinedDeploys: raw["allowPipelinedDeploys"],
    ciSignal: parseOptionalSignalDto(raw["ciSignal"]),
    deploySignal: parseOptionalSignalDto(raw["deploySignal"]),
    serviceSignal: parseOptionalSignalDto(raw["serviceSignal"]),
    activeRepairLease: parseRepairLeaseDto(raw["activeRepairLease"]),
    updatedAtIso: raw["updatedAtIso"],
  };
}

const ALLOWED_GUARD_REFUSAL_REASONS: ReadonlyMap<string, GuardRefusalReason> = new Map<
  string,
  GuardRefusalReason
>([
  ["unknown_envelope_field_refused", "unknown_envelope_field_refused"],
  ["prototype_pollution_refused", "prototype_pollution_refused"],
  ["envelope_too_large", "envelope_too_large"],
  ["invalid_envelope_value", "invalid_envelope_value"],
  ["unredacted_payload_refused", "unredacted_payload_refused"],
  ["unredacted_artifact_refused", "unredacted_artifact_refused"],
  ["artifact_too_large", "artifact_too_large"],
  ["invalid_segment_id", "invalid_segment_id"],
  ["cross_tenant_read_refused", "cross_tenant_read_refused"],
  ["cross_repo_mismatch", "cross_repo_mismatch"],
  ["tenant_erased", "tenant_erased"],
  ["invalid_event_type", "invalid_event_type"],
  ["event_type_too_long", "event_type_too_long"],
  ["invalid_signature", "invalid_signature"],
  ["timestamp_out_of_window", "timestamp_out_of_window"],
  ["nonce_replay", "nonce_replay"],
  ["payload_too_large", "payload_too_large"],
  ["stale_execution_epoch", "stale_execution_epoch"],
  ["run_already_terminal", "run_already_terminal"],
  ["callback_field_mismatch", "callback_field_mismatch"],
  ["stale_fencing_token", "stale_fencing_token"],
  ["stale_guard_epoch", "stale_guard_epoch"],
  ["repair_lane_unauthorized", "repair_lane_unauthorized"],
  ["unsafe_auto_revert_refused", "unsafe_auto_revert_refused"],
  ["main_guard_paused", "main_guard_paused"],
  ["main_guard_unhealthy", "main_guard_unhealthy"],
  ["merge_queue_entry_missing", "merge_queue_entry_missing"],
  ["merge_queue_direct_merge_refused", "merge_queue_direct_merge_refused"],
  ["ruleset_preflight_unavailable", "ruleset_preflight_unavailable"],
  ["merge_queue_not_serialized_for_tier2", "merge_queue_not_serialized_for_tier2"],
  ["tier2_deployment_approval_required", "tier2_deployment_approval_required"],
  ["expected_head_oid_mismatch", "expected_head_oid_mismatch"],
  ["andon_clear_precondition_failed", "andon_clear_precondition_failed"],
  ["invalid_url_scheme", "invalid_url_scheme"],
  ["dispatch_timeout", "dispatch_timeout"],
  ["live_flag_required", "live_flag_required"],
  ["keyward_account_forbidden", "keyward_account_forbidden"],
  ["legacy_account_forbidden", "legacy_account_forbidden"],
  ["account_not_in_staging_allowlist", "account_not_in_staging_allowlist"],
  ["production_tunnel_forbidden", "production_tunnel_forbidden"],
  ["host_not_in_staging_allowlist", "host_not_in_staging_allowlist"],
  ["https_required", "https_required"],
  ["missing_required_secret", "missing_required_secret"],
  ["non_eu_jurisdiction_refused", "non_eu_jurisdiction_refused"],
  ["run_repo_not_configured", "run_repo_not_configured"],
  ["run_repo_misconfigured", "run_repo_misconfigured"],
  ["invalid_dispatch_mode", "invalid_dispatch_mode"],
  ["tenant_erase_refused", "tenant_erase_refused"],
]);

function parseOptionalReason(raw: unknown): GuardRefusalReason | undefined {
  if (typeof raw !== "string" || raw.length === 0) return undefined;
  return ALLOWED_GUARD_REFUSAL_REASONS.get(raw);
}

/**
 * Provider-agnostic `RepositoryCoordinator` adapter backed by EU-pinned `MainGuardDO`.
 */
export class CloudflareMainGuardCoordinator implements RepositoryCoordinator {
  private readonly namespace: MainGuardDONamespace;
  private readonly internalSecret: string;
  private readonly nowMs: () => number;

  constructor(deps: {
    readonly namespace: MainGuardDONamespace;
    readonly internalSecret: string;
    readonly nowMs?: () => number;
  }) {
    this.namespace = deps.namespace;
    this.internalSecret = deps.internalSecret;
    this.nowMs = deps.nowMs ?? (() => Date.now());
  }

  private async rpc<T>(
    repoId: string,
    action: "state" | "health" | "acquire-lease" | "verify-admission" | "trip-andon" | "clear-andon",
    payload: Record<string, unknown>,
    parse: (raw: unknown) => T,
  ): Promise<T> {
    const cleanRepoId = assertSegmentId(repoId, "repoId");
    // Always route through .jurisdiction("eu") — never call bare namespace.idFromName().
    const euNs = this.namespace.jurisdiction("eu");
    const id = euNs.idFromName(cleanRepoId);
    const stub = euNs.get(id);

    const path = `/v1/main-guard/${cleanRepoId}/${action}`;
    const bodyText = JSON.stringify({ ...payload, repoId: cleanRepoId });
    const bodyBytes = UTF8_ENCODER.encode(bodyText);
    const timestampSec = String(Math.floor(this.nowMs() / 1000));
    const nonce = `do-${crypto.randomUUID()}`;
    const opKey = `${cleanRepoId}:${action}:${nonce}`;
    const signature = await createCanonicalHmacHeader({
      domain: MAIN_GUARD_HMAC_DOMAIN,
      secret: this.internalSecret,
      direction: "worker-to-do",
      method: "POST",
      path,
      timestampSec,
      nonce,
      opKey,
      executionEpoch: "0",
      bodyBytes,
    });

    const res = await stub.fetch(`https://do.internal${path}`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-soleur-repo-id": cleanRepoId,
        "soleur-op-key": opKey,
        "x-soleur-timestamp": timestampSec,
        "x-soleur-nonce": nonce,
        "x-soleur-execution-epoch": "0",
        "x-soleur-signature": signature,
      },
      body: bodyText,
    });
    if (!res.ok) {
      throw new Error(`MainGuardDO RPC failed (${res.status}) on ${path}`);
    }
    const raw: unknown = await res.json();
    return parse(raw);
  }

  async getState(repoId: string): Promise<RepoGuardState> {
    return this.rpc(repoId, "state", {}, parseRepoGuardStateDto);
  }

  async recordHealthSignal(
    repoId: string,
    signal: HealthSignal,
    opts?: { readonly currentMainSha?: string; readonly allowPipelinedDeploys?: boolean },
  ): Promise<{ readonly state: RepoGuardState; readonly persisted: boolean }> {
    return this.rpc(
      repoId,
      "health",
      {
        signal,
        ...(opts?.currentMainSha !== undefined ? { currentMainSha: opts.currentMainSha } : {}),
        ...(opts?.allowPipelinedDeploys !== undefined
          ? { allowPipelinedDeploys: opts.allowPipelinedDeploys }
          : {}),
      },
      (raw) => {
        if (!isRecord(raw) || typeof raw["persisted"] !== "boolean") {
          throw new Error("Malformed health response");
        }
        return { state: parseRepoGuardStateDto(raw["state"]), persisted: raw["persisted"] };
      },
    );
  }

  async acquireLease(input: {
    readonly repoId: string;
    readonly lane: AuthorizationLane;
    readonly runId: string;
    readonly prNumber: number;
    readonly ttlSeconds?: number;
  }): Promise<FencingLeaseResult> {
    return this.rpc(
      input.repoId,
      "acquire-lease",
      {
        lane: input.lane,
        runId: input.runId,
        prNumber: input.prNumber,
        ...(input.ttlSeconds !== undefined ? { ttlSeconds: input.ttlSeconds } : {}),
      },
      (raw) => {
        if (
          !isRecord(raw) ||
          typeof raw["granted"] !== "boolean" ||
          typeof raw["fencingToken"] !== "number" ||
          typeof raw["guardEpoch"] !== "number"
        ) {
          throw new Error("Malformed acquire-lease response");
        }
        const reason = parseOptionalReason(raw["reason"]);
        return {
          granted: raw["granted"],
          ...(reason !== undefined ? { reason } : {}),
          fencingToken: raw["fencingToken"],
          guardEpoch: raw["guardEpoch"],
          state: parseRepoGuardStateDto(raw["state"]),
        };
      },
    );
  }

  async verifyAdmission(input: {
    readonly repoId: string;
    readonly lane: AuthorizationLane;
    readonly fencingToken: number;
    readonly guardEpoch: number;
    readonly runId?: string;
    readonly prNumber?: number;
    readonly repairAttestationMac?: string;
  }): Promise<CoordinatorAdmissionResult> {
    return this.rpc(
      input.repoId,
      "verify-admission",
      {
        lane: input.lane,
        fencingToken: input.fencingToken,
        guardEpoch: input.guardEpoch,
        ...(input.runId !== undefined ? { runId: input.runId } : {}),
        ...(input.prNumber !== undefined ? { prNumber: input.prNumber } : {}),
        ...(input.repairAttestationMac !== undefined
          ? { repairAttestationMac: input.repairAttestationMac }
          : {}),
      },
      (raw) => {
        if (
          !isRecord(raw) ||
          typeof raw["admitted"] !== "boolean" ||
          typeof raw["fencingToken"] !== "number" ||
          typeof raw["guardEpoch"] !== "number" ||
          typeof raw["currentMainSha"] !== "string" ||
          typeof raw["normalMergesPaused"] !== "boolean"
        ) {
          throw new Error("Malformed verify-admission response");
        }
        const reason = parseOptionalReason(raw["reason"]);
        return {
          admitted: raw["admitted"],
          ...(reason !== undefined ? { reason } : {}),
          fencingToken: raw["fencingToken"],
          guardEpoch: raw["guardEpoch"],
          currentMainSha: raw["currentMainSha"],
          normalMergesPaused: raw["normalMergesPaused"],
        };
      },
    );
  }

  async tripAndon(input: {
    readonly repoId: string;
    readonly reason: string;
    readonly failingSignal?: HealthSignal;
  }): Promise<RepoGuardState> {
    return this.rpc(
      input.repoId,
      "trip-andon",
      {
        reason: input.reason,
        ...(input.failingSignal !== undefined ? { failingSignal: input.failingSignal } : {}),
      },
      parseRepoGuardStateDto,
    );
  }

  async clearAndon(input: {
    readonly repoId: string;
    readonly currentMainSha: string;
    readonly releaseRepairRunId?: string;
  }): Promise<{ readonly cleared: boolean; readonly reason?: GuardRefusalReason; readonly state: RepoGuardState }> {
    return this.rpc(
      input.repoId,
      "clear-andon",
      {
        currentMainSha: input.currentMainSha,
        ...(input.releaseRepairRunId !== undefined ? { releaseRepairRunId: input.releaseRepairRunId } : {}),
      },
      (raw) => {
        if (!isRecord(raw) || typeof raw["cleared"] !== "boolean") {
          throw new Error("Malformed clear-andon response");
        }
        const reason = parseOptionalReason(raw["reason"]);
        return {
          cleared: raw["cleared"],
          ...(reason !== undefined ? { reason } : {}),
          state: parseRepoGuardStateDto(raw["state"]),
        };
      },
    );
  }
}
