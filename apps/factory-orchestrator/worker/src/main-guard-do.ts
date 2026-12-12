/**
 * Gate 1 Ask #2a: EU-pinned hibernation-safe `MainGuardDO` and
 * `CloudflareMainGuardCoordinator` (`implements RepositoryCoordinator`).
 *
 * Security & cost invariants:
 * - Authenticates internal RPC HMAC (`soleur-factory/v1/main-guard`) INSIDE `MainGuardDO.fetch()`
 *   (the outer Worker is never treated as the sole security boundary).
 * - Always resolves Durable Object stubs via `namespace.jurisdiction("eu").idFromName(repoId)`.
 * - Single-row `repo_guard_state` schema, unchanged-heartbeat no-op suppression within 75% TTL,
 *   lazy on-read 3-signal SHA+TTL freshness (`alarmCalls === 0`), and ZERO outbound `fetch()`.
 */

import {
  assertSegmentId,
  isRecord,
  parseIsoTimestampMs,
  type AuthorizationLane,
  type CoordinatorAdmissionResult,
  type FencingLeaseResult,
  type GuardRefusalReason,
  type HealthSignal,
  type RepoGuardState,
  type RepositoryCoordinator,
  type TelemetrySink,
} from "./contracts.ts";
import {
  BoundedNonceStore,
  createCanonicalHmacHeader,
  verifyCanonicalHmacHeader,
} from "./workflow.ts";

const STATE_ROW_KEY = "repo_guard_state";
const MAIN_GUARD_HMAC_DOMAIN = "soleur-factory/v1/main-guard";
const REPAIR_ATTESTATION_DOMAIN = "soleur-factory/v1/repair-lease";
const FUTURE_SKEW_MAX_MS = 60_000;
const HEARTBEAT_NOOP_RATIO = 0.75;
const DEFAULT_REPAIR_TTL_SECONDS = 900;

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

function isSingleSignalFresh(
  signal: HealthSignal | null,
  nowMs: number,
  currentMainSha: string,
  allowPipelinedDeploys: boolean,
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
  if (signal.commitSha !== currentMainSha) {
    return false;
  }
  if (signal.source === "deploy" && !allowPipelinedDeploys) {
    if (signal.deployedSha !== currentMainSha) {
      return false;
    }
  }
  return true;
}

/**
 * Evaluates lazy on-read 3-signal SHA+TTL freshness without any Durable Object alarm.
 */
export function areAllThreeSignalsFresh(state: RepoGuardState, nowMs: number): boolean {
  return (
    isSingleSignalFresh(state.ciSignal, nowMs, state.currentMainSha, state.allowPipelinedDeploys) &&
    isSingleSignalFresh(state.deploySignal, nowMs, state.currentMainSha, state.allowPipelinedDeploys) &&
    isSingleSignalFresh(state.serviceSignal, nowMs, state.currentMainSha, state.allowPipelinedDeploys)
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
  // Never suppress a skewed or expired incoming heartbeat as a no-op.
  if (incomingObservedMs > nowMs + FUTURE_SKEW_MAX_MS || incomingObservedMs + incoming.ttlSeconds * 1000 <= nowMs) {
    return false;
  }
  const elapsedMs = nowMs - existingObservedMs;
  return elapsedMs >= 0 && elapsedMs < existing.ttlSeconds * 1000 * HEARTBEAT_NOOP_RATIO;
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

async function signRepairAttestation(input: {
  readonly secret: string;
  readonly repoId: string;
  readonly runId: string;
  readonly prNumber: number;
  readonly fencingToken: number;
  readonly guardEpoch: number;
}): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(input.secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const data = new TextEncoder().encode(
    [
      REPAIR_ATTESTATION_DOMAIN,
      input.repoId,
      input.runId,
      String(input.prNumber),
      String(input.fencingToken),
      String(input.guardEpoch),
    ].join("\n"),
  );
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, data));
  let hex = "";
  for (let i = 0; i < sig.length; i += 1) {
    const b = sig[i];
    if (b !== undefined) hex += b.toString(16).padStart(2, "0");
  }
  return hex;
}

async function verifyRepairAttestation(input: {
  readonly secret: string;
  readonly repoId: string;
  readonly runId: string;
  readonly prNumber: number;
  readonly fencingToken: number;
  readonly guardEpoch: number;
  readonly macHex: string;
}): Promise<boolean> {
  if (input.macHex.length !== 64 || !/^[0-9a-f]{64}$/i.test(input.macHex)) {
    return false;
  }
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(input.secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const sigBytes = new Uint8Array(32);
  for (let i = 0; i < 32; i += 1) {
    sigBytes[i] = Number.parseInt(input.macHex.slice(i * 2, i * 2 + 2), 16);
  }
  const data = new TextEncoder().encode(
    [
      REPAIR_ATTESTATION_DOMAIN,
      input.repoId,
      input.runId,
      String(input.prNumber),
      String(input.fencingToken),
      String(input.guardEpoch),
    ].join("\n"),
  );
  return crypto.subtle.verify("HMAC", key, sigBytes, data);
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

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
  private readonly nonceStore = new BoundedNonceStore(2_000);

  constructor(deps: {
    readonly storage: MainGuardStorage;
    readonly internalSecret: string;
    readonly repairAttestationSecret: string;
    readonly telemetry?: TelemetrySink;
    readonly nowMs?: () => number;
  }) {
    this.storage = deps.storage;
    this.internalSecret = deps.internalSecret;
    this.repairAttestationSecret = deps.repairAttestationSecret;
    this.telemetry = deps.telemetry;
    this.nowMs = deps.nowMs ?? (() => Date.now());
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const bodyBytes = new Uint8Array(await request.arrayBuffer());
    if (bodyBytes.byteLength > 16 * 1024) {
      return jsonResponse({ reason: "payload_too_large" }, 413);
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
      bodyBytes,
      signatureHex: request.headers.get("x-soleur-signature") ?? "",
      nowMs: this.nowMs(),
      nonceStore: this.nonceStore,
    });
    if (!auth.ok) {
      this.telemetry?.emit({
        event: "do_auth_refusal",
        level: "error",
        reason: auth.reason,
        surface: "durable_object",
      });
      return jsonResponse({ reason: auth.reason }, 401);
    }

    let parsed: unknown = {};
    if (bodyBytes.byteLength > 0) {
      try {
        parsed = JSON.parse(new TextDecoder().decode(bodyBytes));
      } catch {
        return jsonResponse({ reason: "invalid_envelope_value" }, 400);
      }
    }
    if (!isRecord(parsed)) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }

    switch (url.pathname) {
      case "/v1/main-guard/state":
        return this.handleGetState(parsed);
      case "/v1/main-guard/health":
        return this.handleRecordHealth(parsed);
      case "/v1/main-guard/acquire-lease":
        return this.handleAcquireLease(parsed);
      case "/v1/main-guard/verify-admission":
        return this.handleVerifyAdmission(parsed);
      case "/v1/main-guard/trip-andon":
        return this.handleTripAndon(parsed);
      case "/v1/main-guard/clear-andon":
        return this.handleClearAndon(parsed);
      default:
        return jsonResponse({ reason: "not_found" }, 404);
    }
  }

  private async handleGetState(body: Record<string, unknown>): Promise<Response> {
    const repoId = assertSegmentId(body["repoId"], "repoId");
    const existing = await this.storage.get<RepoGuardState>(STATE_ROW_KEY);
    const state = existing ?? defaultRepoState(repoId, new Date(this.nowMs()).toISOString());
    return jsonResponse(state);
  }

  private async handleRecordHealth(body: Record<string, unknown>): Promise<Response> {
    const repoId = assertSegmentId(body["repoId"], "repoId");
    const rawSignal = body["signal"];
    if (!isRecord(rawSignal)) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }
    const source = rawSignal["source"];
    const verdict = rawSignal["verdict"];
    const observedAtIso = rawSignal["observedAtIso"];
    const ttlSeconds = rawSignal["ttlSeconds"];
    const commitSha = rawSignal["commitSha"];
    const deployedSha = rawSignal["deployedSha"];
    if (
      (source !== "ci" && source !== "deploy" && source !== "service_health") ||
      (verdict !== "healthy" && verdict !== "degraded" && verdict !== "unhealthy" && verdict !== "unknown") ||
      typeof observedAtIso !== "string" ||
      typeof ttlSeconds !== "number" ||
      typeof commitSha !== "string"
    ) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }
    const signal: HealthSignal = {
      source,
      verdict,
      observedAtIso,
      ttlSeconds,
      commitSha,
      ...(typeof deployedSha === "string" ? { deployedSha } : {}),
    };
    const nextMainSha = typeof body["currentMainSha"] === "string" ? body["currentMainSha"] : undefined;
    const nextAllowPipelined =
      typeof body["allowPipelinedDeploys"] === "boolean" ? body["allowPipelinedDeploys"] : undefined;

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const result = await this.storage.transaction(async (txn) => {
      const current = (await txn.get<RepoGuardState>(STATE_ROW_KEY)) ?? defaultRepoState(repoId, nowIso);
      const effectiveMainSha = nextMainSha ?? current.currentMainSha;
      const effectivePipelined = nextAllowPipelined ?? current.allowPipelinedDeploys;

      const existingSig = getSignalFromState(current, signal.source);
      if (
        effectiveMainSha === current.currentMainSha &&
        effectivePipelined === current.allowPipelinedDeploys &&
        isUnchangedHeartbeatWithinNoopWindow(existingSig, signal, nowMs)
      ) {
        return { state: current, persisted: false };
      }

      const updatedBase: RepoGuardState = {
        ...current,
        currentMainSha: effectiveMainSha,
        allowPipelinedDeploys: effectivePipelined,
      };
      const updated = applySignalToState(updatedBase, signal, nowIso);
      await txn.put(STATE_ROW_KEY, updated);
      return { state: updated, persisted: true };
    });

    return jsonResponse(result);
  }

  private async handleAcquireLease(body: Record<string, unknown>): Promise<Response> {
    const repoId = assertSegmentId(body["repoId"], "repoId");
    const lane = body["lane"];
    const runId = assertSegmentId(body["runId"], "runId");
    const prNumber = body["prNumber"];
    const ttlSeconds = typeof body["ttlSeconds"] === "number" ? body["ttlSeconds"] : DEFAULT_REPAIR_TTL_SECONDS;
    if ((lane !== "normal" && lane !== "repair") || typeof prNumber !== "number" || !Number.isSafeInteger(prNumber)) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const result = await this.storage.transaction<FencingLeaseResult>(async (txn) => {
      const current = (await txn.get<RepoGuardState>(STATE_ROW_KEY)) ?? defaultRepoState(repoId, nowIso);

      if (lane === "normal") {
        if (current.normalMergesPaused) {
          return {
            granted: false,
            reason: "main_guard_paused",
            fencingToken: current.fencingToken,
            guardEpoch: current.guardEpoch,
            state: current,
          };
        }
        if (!areAllThreeSignalsFresh(current, nowMs)) {
          return {
            granted: false,
            reason: "main_guard_unhealthy",
            fencingToken: current.fencingToken,
            guardEpoch: current.guardEpoch,
            state: current,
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
          state: nextState,
        };
      }

      // Repair lane: non-deadlocking even when normalMergesPaused === true
      const existingLease = current.activeRepairLease;
      if (existingLease !== null) {
        const expMs = Date.parse(existingLease.expiresAtIso);
        if (Number.isFinite(expMs) && expMs > nowMs && existingLease.runId !== runId) {
          return {
            granted: false,
            reason: "repair_lane_unauthorized",
            fencingToken: current.fencingToken,
            guardEpoch: current.guardEpoch,
            state: current,
          };
        }
      }

      const nextToken = current.fencingToken + 1;
      const attestationMac = await signRepairAttestation({
        secret: this.repairAttestationSecret,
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

  private async handleVerifyAdmission(body: Record<string, unknown>): Promise<Response> {
    const repoId = assertSegmentId(body["repoId"], "repoId");
    const lane = body["lane"];
    const fencingToken = body["fencingToken"];
    const guardEpoch = body["guardEpoch"];
    if (
      (lane !== "normal" && lane !== "repair") ||
      typeof fencingToken !== "number" ||
      typeof guardEpoch !== "number"
    ) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }

    const nowMs = this.nowMs();
    const current =
      (await this.storage.get<RepoGuardState>(STATE_ROW_KEY)) ??
      defaultRepoState(repoId, new Date(nowMs).toISOString());

    if (lane === "repair") {
      const lease = current.activeRepairLease;
      const runId = typeof body["runId"] === "string" ? body["runId"] : "";
      const prNumber = typeof body["prNumber"] === "number" ? body["prNumber"] : -1;
      const mac = typeof body["repairAttestationMac"] === "string" ? body["repairAttestationMac"] : "";

      if (
        lease === null ||
        Date.parse(lease.expiresAtIso) <= nowMs ||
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
        const denied: CoordinatorAdmissionResult = {
          admitted: false,
          reason: "repair_lane_unauthorized",
          fencingToken: current.fencingToken,
          guardEpoch: current.guardEpoch,
          currentMainSha: current.currentMainSha,
          normalMergesPaused: current.normalMergesPaused,
        };
        return jsonResponse(denied);
      }

      const macValid = await verifyRepairAttestation({
        secret: this.repairAttestationSecret,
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
        const denied: CoordinatorAdmissionResult = {
          admitted: false,
          reason: "repair_lane_unauthorized",
          fencingToken: current.fencingToken,
          guardEpoch: current.guardEpoch,
          currentMainSha: current.currentMainSha,
          normalMergesPaused: current.normalMergesPaused,
        };
        return jsonResponse(denied);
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

    // Normal lane admission checks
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
      const denied: CoordinatorAdmissionResult = {
        admitted: false,
        reason: denyReason,
        fencingToken: current.fencingToken,
        guardEpoch: current.guardEpoch,
        currentMainSha: current.currentMainSha,
        normalMergesPaused: current.normalMergesPaused,
      };
      return jsonResponse(denied);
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

  private async handleTripAndon(body: Record<string, unknown>): Promise<Response> {
    const repoId = assertSegmentId(body["repoId"], "repoId");
    const reason = typeof body["reason"] === "string" ? body["reason"] : "andon_tripped";
    const nowIso = new Date(this.nowMs()).toISOString();

    const nextState = await this.storage.transaction(async (txn) => {
      const current = (await txn.get<RepoGuardState>(STATE_ROW_KEY)) ?? defaultRepoState(repoId, nowIso);
      let updated: RepoGuardState = {
        ...current,
        normalMergesPaused: true,
        fencingToken: current.fencingToken + 1,
        guardEpoch: current.guardEpoch + 1,
        updatedAtIso: nowIso,
      };
      const rawSig = body["failingSignal"];
      if (isRecord(rawSig)) {
        const source = rawSig["source"];
        const verdict = rawSig["verdict"];
        const observedAtIso = rawSig["observedAtIso"];
        const ttlSeconds = rawSig["ttlSeconds"];
        const commitSha = rawSig["commitSha"];
        if (
          (source === "ci" || source === "deploy" || source === "service_health") &&
          (verdict === "healthy" || verdict === "degraded" || verdict === "unhealthy" || verdict === "unknown") &&
          typeof observedAtIso === "string" &&
          typeof ttlSeconds === "number" &&
          typeof commitSha === "string"
        ) {
          updated = applySignalToState(
            updated,
            {
              source,
              verdict,
              observedAtIso,
              ttlSeconds,
              commitSha,
              ...(typeof rawSig["deployedSha"] === "string" ? { deployedSha: rawSig["deployedSha"] } : {}),
            },
            nowIso,
          );
        }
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
    return jsonResponse(nextState);
  }

  private async handleClearAndon(body: Record<string, unknown>): Promise<Response> {
    const repoId = assertSegmentId(body["repoId"], "repoId");
    const currentMainSha = typeof body["currentMainSha"] === "string" ? body["currentMainSha"] : "";
    const releaseRepairRunId =
      typeof body["releaseRepairRunId"] === "string" ? body["releaseRepairRunId"] : undefined;
    if (currentMainSha.length === 0) {
      return jsonResponse({ reason: "invalid_envelope_value" }, 400);
    }

    const nowMs = this.nowMs();
    const nowIso = new Date(nowMs).toISOString();

    const result = await this.storage.transaction(async (txn) => {
      const current = (await txn.get<RepoGuardState>(STATE_ROW_KEY)) ?? defaultRepoState(repoId, nowIso);
      const candidate: RepoGuardState = { ...current, currentMainSha };
      if (!areAllThreeSignalsFresh(candidate, nowMs)) {
        return {
          cleared: false,
          reason: "andon_clear_precondition_failed" as const,
          state: current,
        };
      }
      const lease = current.activeRepairLease;
      if (lease !== null && Date.parse(lease.expiresAtIso) > nowMs && lease.runId !== releaseRepairRunId) {
        return {
          cleared: false,
          reason: "andon_clear_precondition_failed" as const,
          state: current,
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
      return { cleared: true, state: nextState };
    });

    return jsonResponse(result);
  }
}

/**
 * Provider-agnostic `RepositoryCoordinator` adapter backed by EU-pinned `MainGuardDO`.
 */
export class CloudflareMainGuardCoordinator implements RepositoryCoordinator {
  private readonly namespace: MainGuardDONamespace;
  private readonly internalSecret: string;
  private readonly nowMs: () => number;
  private nonceSeq = 0;

  constructor(deps: {
    readonly namespace: MainGuardDONamespace;
    readonly internalSecret: string;
    readonly nowMs?: () => number;
  }) {
    this.namespace = deps.namespace;
    this.internalSecret = deps.internalSecret;
    this.nowMs = deps.nowMs ?? (() => Date.now());
  }

  private async rpc<T>(repoId: string, path: string, payload: Record<string, unknown>): Promise<T> {
    const cleanRepoId = assertSegmentId(repoId, "repoId");
    // Always route through .jurisdiction("eu") — never call bare namespace.idFromName().
    const euNs = this.namespace.jurisdiction("eu");
    const id = euNs.idFromName(cleanRepoId);
    const stub = euNs.get(id);

    const bodyText = JSON.stringify({ ...payload, repoId: cleanRepoId });
    const bodyBytes = new TextEncoder().encode(bodyText);
    const timestampSec = String(Math.floor(this.nowMs() / 1000));
    const nonce = `do-${++this.nonceSeq}-${timestampSec}`;
    const opKey = `${cleanRepoId}:${path}:${this.nonceSeq}`;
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
    return (await res.json()) as T;
  }

  async getState(repoId: string): Promise<RepoGuardState> {
    return this.rpc<RepoGuardState>(repoId, "/v1/main-guard/state", {});
  }

  async recordHealthSignal(
    repoId: string,
    signal: HealthSignal,
    opts?: { readonly currentMainSha?: string; readonly allowPipelinedDeploys?: boolean },
  ): Promise<{ readonly state: RepoGuardState; readonly persisted: boolean }> {
    return this.rpc<{ readonly state: RepoGuardState; readonly persisted: boolean }>(
      repoId,
      "/v1/main-guard/health",
      {
        signal,
        ...(opts?.currentMainSha !== undefined ? { currentMainSha: opts.currentMainSha } : {}),
        ...(opts?.allowPipelinedDeploys !== undefined
          ? { allowPipelinedDeploys: opts.allowPipelinedDeploys }
          : {}),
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
    return this.rpc<FencingLeaseResult>(input.repoId, "/v1/main-guard/acquire-lease", {
      lane: input.lane,
      runId: input.runId,
      prNumber: input.prNumber,
      ...(input.ttlSeconds !== undefined ? { ttlSeconds: input.ttlSeconds } : {}),
    });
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
    return this.rpc<CoordinatorAdmissionResult>(input.repoId, "/v1/main-guard/verify-admission", {
      lane: input.lane,
      fencingToken: input.fencingToken,
      guardEpoch: input.guardEpoch,
      ...(input.runId !== undefined ? { runId: input.runId } : {}),
      ...(input.prNumber !== undefined ? { prNumber: input.prNumber } : {}),
      ...(input.repairAttestationMac !== undefined
        ? { repairAttestationMac: input.repairAttestationMac }
        : {}),
    });
  }

  async tripAndon(input: {
    readonly repoId: string;
    readonly reason: string;
    readonly failingSignal?: HealthSignal;
  }): Promise<RepoGuardState> {
    return this.rpc<RepoGuardState>(input.repoId, "/v1/main-guard/trip-andon", {
      reason: input.reason,
      ...(input.failingSignal !== undefined ? { failingSignal: input.failingSignal } : {}),
    });
  }

  async clearAndon(input: {
    readonly repoId: string;
    readonly currentMainSha: string;
    readonly releaseRepairRunId?: string;
  }): Promise<{ readonly cleared: boolean; readonly reason?: GuardRefusalReason; readonly state: RepoGuardState }> {
    return this.rpc<{ readonly cleared: boolean; readonly reason?: GuardRefusalReason; readonly state: RepoGuardState }>(
      input.repoId,
      "/v1/main-guard/clear-andon",
      {
        currentMainSha: input.currentMainSha,
        ...(input.releaseRepairRunId !== undefined ? { releaseRepairRunId: input.releaseRepairRunId } : {}),
      },
    );
  }
}
