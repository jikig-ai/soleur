/**
 * Zero-dependency Web `fetch()` Supabase PostgREST RPC persistence adapter
 * implementing `RunStateRepository` and `FactoryApprovalPersistencePort`
 * against migration `204_factory_orchestrator_state.sql`.
 *
 * Security invariants:
 * - Enforces `https://` URLs (unless explicit `allowLoopbackHttpForTest: true` on localhost/127.0.0.1).
 * - Pins `redirect: "error"` on every outbound request.
 * - Sends `service_role` credentials strictly via `apikey` + `Authorization: Bearer`.
 * - Never logs `serviceRoleKey` or raw `tenantId` in error messages or telemetry.
 */

import {
  ALLOWED_RUN_STATUSES,
  ALLOWED_STAGES,
  GuardRefusalError,
  isRecord,
  type ApprovalRecord,
  type ApprovalStatus,
  type ApprovalType,
  type FactoryActionIntentRecord,
  type FactoryActionIntentStatus,
  type FactoryActionType,
  type FactoryApprovalPersistencePort,
  type RunState,
  type RunStateRepository,
  type RunStatus,
  type ShipSubstate,
  type Stage,
  type TelemetrySink,
} from "./contracts.ts";

export interface PostgrestFetcher {
  fetch(input: string, init?: RequestInit): Promise<Response>;
}

export interface SupabaseRunRepoConfig {
  readonly supabaseUrl: string;
  readonly serviceRoleKey: string;
  readonly fetcher?: PostgrestFetcher;
  readonly timeoutMs?: number;
  readonly allowLoopbackHttpForTest?: boolean;
  readonly telemetry?: TelemetrySink;
}

const DEFAULT_TIMEOUT_MS = 10_000;
const MAX_RPC_RESPONSE_BYTES = 2 * 1024 * 1024;

const RUN_STATUSES = ALLOWED_RUN_STATUSES;
const STAGES = ALLOWED_STAGES;

const SHIP_SUBSTATES: ReadonlySet<string> = new Set<ShipSubstate>([
  "none",
  "evaluating_admission",
  "enqueued",
  "merging",
  "verifying_deploy",
  "completed",
  "remediation_required",
]);

const APPROVAL_TYPES: ReadonlySet<string> = new Set<ApprovalType>([
  "spec",
  "implementation",
  "deployment",
  "spend_cap",
]);

const APPROVAL_STATUSES: ReadonlySet<string> = new Set<ApprovalStatus>([
  "pending",
  "approved",
  "consumed",
  "rejected",
  "expired",
]);

const ACTION_TYPES: ReadonlySet<string> = new Set<FactoryActionType>([
  "merge_pr",
  "deploy_release",
  "raise_spend_cap",
]);

const INTENT_STATUSES: ReadonlySet<string> = new Set<FactoryActionIntentStatus>([
  "pending",
  "dispatched",
  "reconciled",
  "cancelled",
]);

function normalizeSupabaseOrigin(
  rawUrl: string,
  allowLoopbackHttpForTest: boolean,
): string {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    throw new GuardRefusalError(
      "invalid_url_scheme",
      400,
      "Invalid Supabase URL",
    );
  }
  const isLoopback =
    parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost";
  if (
    parsed.protocol !== "https:" &&
    !(allowLoopbackHttpForTest && isLoopback && parsed.protocol === "http:")
  ) {
    throw new GuardRefusalError(
      "invalid_url_scheme",
      400,
      "Supabase URL must use https://",
      { protocol: parsed.protocol },
    );
  }
  if (parsed.username !== "" || parsed.password !== "") {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      "Supabase URL must not contain embedded credentials",
    );
  }
  return parsed.origin;
}

function parseRunState(raw: unknown): RunState {
  if (!isRecord(raw)) {
    throw new Error("Supabase RPC returned non-object RunState");
  }
  const runId = raw["runId"];
  const tenantId = raw["tenantId"];
  const projectId = raw["projectId"];
  const repoId = raw["repoId"];
  const status = raw["status"];
  const stage = raw["stage"];
  const stageAttempt = raw["stageAttempt"];
  const executionEpoch = raw["executionEpoch"];
  const shipSubstate = raw["shipSubstate"];
  const retryCount = raw["retryCount"];
  const version = raw["version"];
  const terminationReason = raw["terminationReason"];
  const updatedAtIso = raw["updatedAtIso"];

  if (
    typeof runId !== "string" ||
    typeof tenantId !== "string" ||
    typeof projectId !== "string" ||
    typeof repoId !== "string" ||
    typeof status !== "string" ||
    !RUN_STATUSES.has(status) ||
    typeof stage !== "string" ||
    !STAGES.has(stage) ||
    typeof stageAttempt !== "number" ||
    !Number.isSafeInteger(stageAttempt) ||
    typeof executionEpoch !== "number" ||
    !Number.isSafeInteger(executionEpoch) ||
    typeof shipSubstate !== "string" ||
    !SHIP_SUBSTATES.has(shipSubstate) ||
    typeof retryCount !== "number" ||
    !Number.isSafeInteger(retryCount) ||
    typeof version !== "number" ||
    !Number.isSafeInteger(version) ||
    typeof updatedAtIso !== "string" ||
    (terminationReason !== undefined &&
      terminationReason !== null &&
      typeof terminationReason !== "string")
  ) {
    throw new Error("Supabase RPC returned malformed RunState");
  }

  return {
    runId,
    tenantId,
    projectId,
    repoId,
    status: status as RunStatus,
    stage: stage as Stage,
    stageAttempt,
    executionEpoch,
    shipSubstate: shipSubstate as ShipSubstate,
    retryCount,
    version,
    ...(typeof terminationReason === "string" && terminationReason.length > 0
      ? { terminationReason }
      : {}),
    updatedAtIso,
  };
}

function parseApprovalRecord(raw: unknown): ApprovalRecord {
  if (!isRecord(raw)) {
    throw new Error("Supabase RPC returned non-object ApprovalRecord");
  }
  const approvalId = raw["approvalId"];
  const tenantId = raw["tenantId"];
  const projectId = raw["projectId"];
  const runId = raw["runId"];
  const approvalType = raw["approvalType"];
  const status = raw["status"];
  const artifactDigest = raw["artifactDigest"];
  const headSha = raw["headSha"];
  const policyVersion = raw["policyVersion"];
  const requestedBy = raw["requestedBy"];
  const approvedBy = raw["approvedBy"];
  const approvedAtIso = raw["approvedAtIso"];
  const consumedAtIso = raw["consumedAtIso"];
  const expiresAtIso = raw["expiresAtIso"];
  const revokedAtIso = raw["revokedAtIso"];

  if (
    typeof approvalId !== "string" ||
    typeof tenantId !== "string" ||
    typeof projectId !== "string" ||
    typeof runId !== "string" ||
    typeof approvalType !== "string" ||
    !APPROVAL_TYPES.has(approvalType) ||
    typeof status !== "string" ||
    !APPROVAL_STATUSES.has(status) ||
    typeof artifactDigest !== "string" ||
    (headSha !== null && typeof headSha !== "string") ||
    typeof policyVersion !== "string" ||
    (requestedBy !== null && typeof requestedBy !== "string") ||
    (approvedBy !== null && typeof approvedBy !== "string") ||
    (approvedAtIso !== null && typeof approvedAtIso !== "string") ||
    (consumedAtIso !== null && typeof consumedAtIso !== "string") ||
    typeof expiresAtIso !== "string" ||
    (revokedAtIso !== null && typeof revokedAtIso !== "string")
  ) {
    throw new Error("Supabase RPC returned malformed ApprovalRecord");
  }

  return {
    approvalId,
    tenantId,
    projectId,
    runId,
    approvalType: approvalType as ApprovalType,
    status: status as ApprovalStatus,
    artifactDigest,
    headSha,
    policyVersion,
    requestedBy: requestedBy ?? "",
    approvedBy,
    approvedAtIso,
    consumedAtIso,
    expiresAtIso,
    revokedAtIso,
  };
}

function parseActionIntentRecord(raw: unknown): FactoryActionIntentRecord {
  if (!isRecord(raw)) {
    throw new Error("Supabase RPC returned non-object FactoryActionIntentRecord");
  }
  const operationId = raw["operationId"];
  const approvalId = raw["approvalId"];
  const tenantId = raw["tenantId"];
  const projectId = raw["projectId"];
  const runId = raw["runId"];
  const actionType = raw["actionType"];
  const status = raw["status"];
  const fencingSeq = raw["fencingSeq"];
  const guardEpoch = raw["guardEpoch"];
  const artifactDigest = raw["artifactDigest"];
  const headSha = raw["headSha"];
  const policyVersion = raw["policyVersion"];
  const createdAtIso = raw["createdAtIso"];

  if (
    typeof operationId !== "string" ||
    typeof approvalId !== "string" ||
    typeof tenantId !== "string" ||
    typeof projectId !== "string" ||
    typeof runId !== "string" ||
    typeof actionType !== "string" ||
    !ACTION_TYPES.has(actionType) ||
    typeof status !== "string" ||
    !INTENT_STATUSES.has(status) ||
    (fencingSeq !== null && typeof fencingSeq !== "number") ||
    (guardEpoch !== null && typeof guardEpoch !== "number")
  ) {
    throw new Error("Supabase RPC returned malformed FactoryActionIntentRecord");
  }

  return {
    operationId,
    approvalId,
    tenantId,
    projectId,
    runId,
    actionType: actionType as FactoryActionType,
    status: status as FactoryActionIntentStatus,
    fencingSeq,
    guardEpoch,
    ...(typeof artifactDigest === "string" ? { artifactDigest } : {}),
    ...(headSha === null || typeof headSha === "string" ? { headSha } : {}),
    ...(typeof policyVersion === "string" ? { policyVersion } : {}),
    ...(typeof createdAtIso === "string" ? { createdAtIso } : {}),
  };
}

export class SupabasePostgrestRunStateRepository
  implements RunStateRepository, FactoryApprovalPersistencePort
{
  private readonly baseOrigin: string;
  private readonly serviceRoleKey: string;
  private readonly fetcher: PostgrestFetcher;
  private readonly timeoutMs: number;
  private readonly telemetry: TelemetrySink | undefined;

  constructor(config: SupabaseRunRepoConfig) {
    if (config.serviceRoleKey.trim().length === 0) {
      throw new GuardRefusalError(
        "missing_required_secret",
        503,
        "Supabase service role key is required",
      );
    }
    this.baseOrigin = normalizeSupabaseOrigin(
      config.supabaseUrl,
      config.allowLoopbackHttpForTest === true,
    );
    this.serviceRoleKey = config.serviceRoleKey;
    this.fetcher = config.fetcher ?? {
      fetch: (input, init) => fetch(input, init),
    };
    this.timeoutMs = config.timeoutMs ?? DEFAULT_TIMEOUT_MS;
    this.telemetry = config.telemetry;
  }

  private async rpc(fnName: string, payload: Record<string, unknown>): Promise<unknown> {
    const endpoint = `${this.baseOrigin}/rest/v1/rpc/${fnName}`;
    let res: Response;
    try {
      res = await this.fetcher.fetch(endpoint, {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(this.timeoutMs),
        headers: {
          "content-type": "application/json",
          accept: "application/json",
          apikey: this.serviceRoleKey,
          authorization: `Bearer ${this.serviceRoleKey}`,
        },
        body: JSON.stringify(payload),
      });
    } catch (err) {
      const errName = err instanceof Error ? err.name : "unknown";
      this.telemetry?.emit({
        event: "supabase_rpc_error",
        level: "error",
        reason: "supabase_rpc_transport_error",
        surface: "supabase_run_repo",
        extra: { rpc: fnName, errName },
      });
      throw new Error(`Supabase RPC ${fnName} transport error: ${errName}`);
    }

    if (!res.ok) {
      await res.body?.cancel().catch(() => undefined);
      this.telemetry?.emit({
        event: "supabase_rpc_error",
        level: "error",
        reason: `supabase_http_${res.status}`,
        surface: "supabase_run_repo",
        extra: { rpc: fnName, status: res.status },
      });
      throw new Error(`Supabase RPC ${fnName} failed with HTTP ${res.status}`);
    }

    const contentLengthHeader = res.headers.get("content-length");
    if (contentLengthHeader !== null) {
      const declaredBytes = Number(contentLengthHeader);
      if (Number.isFinite(declaredBytes) && declaredBytes > MAX_RPC_RESPONSE_BYTES) {
        await res.body?.cancel().catch(() => undefined);
        this.telemetry?.emit({
          event: "supabase_rpc_error",
          level: "error",
          reason: "supabase_response_too_large",
          surface: "supabase_run_repo",
          extra: { rpc: fnName },
        });
        throw new Error(`Supabase RPC ${fnName} response exceeds byte limit`);
      }
    }

    let text: string;
    try {
      text = await res.text();
    } catch (err) {
      const errName = err instanceof Error ? err.name : "unknown";
      this.telemetry?.emit({
        event: "supabase_rpc_error",
        level: "error",
        reason: "supabase_rpc_transport_error",
        surface: "supabase_run_repo",
        extra: { rpc: fnName, errName },
      });
      throw new Error(`Supabase RPC ${fnName} body read error: ${errName}`);
    }
    if (text.length > MAX_RPC_RESPONSE_BYTES) {
      this.telemetry?.emit({
        event: "supabase_rpc_error",
        level: "error",
        reason: "supabase_response_too_large",
        surface: "supabase_run_repo",
        extra: { rpc: fnName },
      });
      throw new Error(`Supabase RPC ${fnName} response exceeds byte limit`);
    }
    if (text.trim().length === 0) {
      return null;
    }
    try {
      return JSON.parse(text) as unknown;
    } catch {
      this.telemetry?.emit({
        event: "supabase_rpc_error",
        level: "error",
        reason: "supabase_invalid_json",
        surface: "supabase_run_repo",
        extra: { rpc: fnName },
      });
      throw new Error(`Supabase RPC ${fnName} returned invalid JSON`);
    }
  }

  private async rpcRecord(
    fnName: string,
    payload: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const raw = await this.rpc(fnName, payload);
    if (!isRecord(raw)) {
      throw new Error(`${fnName} returned non-object payload`);
    }
    return raw;
  }

  private extractReason(raw: Record<string, unknown>, fallback: string): string {
    return typeof raw["reason"] === "string" ? raw["reason"] : fallback;
  }

  async getRun(runId: string): Promise<RunState | null> {
    const raw = await this.rpc("factory_get_run", { p_run_id: runId });
    if (raw === null) {
      return null;
    }
    return parseRunState(raw);
  }

  async createRun(state: RunState): Promise<void> {
    const raw = await this.rpc("factory_create_run", { p_run: state });
    if (!isRecord(raw) || raw["ok"] !== true) {
      const reason =
        isRecord(raw) && typeof raw["reason"] === "string"
          ? raw["reason"]
          : "unknown_create_error";
      throw new Error(`factory_create_run rejected: ${reason}`);
    }
  }

  async transitionRun(
    runId: string,
    expectedVersion: number,
    patch: Partial<Omit<RunState, "runId" | "tenantId" | "projectId" | "repoId" | "version">>,
  ): Promise<{ readonly ok: true; readonly state: RunState } | { readonly ok: false; readonly reason: string }> {
    const raw = await this.rpcRecord("factory_transition_run", {
      p_run_id: runId,
      p_expected_version: expectedVersion,
      p_patch: patch,
    });
    if (raw["ok"] === true) {
      return { ok: true, state: parseRunState(raw["state"]) };
    }
    return {
      ok: false,
      reason: this.extractReason(raw, "transition_failed"),
    };
  }

  async listActiveRunsByTenant(tenantId: string, limit = 100): Promise<readonly RunState[]> {
    const raw = await this.rpc("factory_list_active_runs_by_tenant", {
      p_tenant_id: tenantId,
      p_limit: limit,
    });
    if (!Array.isArray(raw)) {
      throw new Error("factory_list_active_runs_by_tenant returned non-array payload");
    }
    return raw.map((item) => {
      const parsed = parseRunState(item);
      if (parsed.tenantId !== tenantId) {
        throw new Error("factory_list_active_runs_by_tenant cross_tenant_mismatch");
      }
      return parsed;
    });
  }

  async canEraseTenant(tenantId: string): Promise<boolean> {
    const raw = await this.rpc("factory_can_erase_tenant", {
      p_tenant_id: tenantId,
    });
    if (typeof raw !== "boolean") {
      throw new Error("factory_can_erase_tenant returned non-boolean payload");
    }
    return raw;
  }

  async eraseTenantState(tenantId: string): Promise<{
    readonly deletedRuns: number;
    readonly deletedApprovals: number;
    readonly deletedIntents: number;
  }> {
    const raw = await this.rpcRecord("factory_erase_tenant_state", {
      p_user_id: null,
      p_tenant_id: tenantId,
      p_erase_tenant: true,
    });
    if (
      typeof raw["deletedRuns"] !== "number" ||
      typeof raw["deletedApprovals"] !== "number" ||
      typeof raw["deletedIntents"] !== "number" ||
      typeof raw["tenantErased"] !== "boolean"
    ) {
      throw new Error("factory_erase_tenant_state returned malformed payload");
    }
    if (raw["tenantErased"] !== true) {
      throw new Error("factory_erase_tenant_state refused tenant erasure");
    }
    return {
      deletedRuns: raw["deletedRuns"],
      deletedApprovals: raw["deletedApprovals"],
      deletedIntents: raw["deletedIntents"],
    };
  }

  async createApproval(input: {
    readonly approvalId: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly approvalType: ApprovalType;
    readonly artifactDigest: string;
    readonly headSha: string | null;
    readonly policyVersion: string;
    readonly requestedBy: string;
    readonly expiresAtIso: string;
  }): Promise<{ readonly ok: true; readonly approval: ApprovalRecord } | { readonly ok: false; readonly reason: string }> {
    const raw = await this.rpcRecord("factory_create_approval", { p_approval: input });
    if (raw["ok"] === true) {
      return { ok: true, approval: parseApprovalRecord(raw["approval"]) };
    }
    return {
      ok: false,
      reason: this.extractReason(raw, "create_approval_failed"),
    };
  }

  async decideApproval(
    approvalId: string,
    decision: "approved" | "rejected",
    decidedBy: string,
    nowIso?: string,
  ): Promise<{ readonly ok: true; readonly approval: ApprovalRecord } | { readonly ok: false; readonly reason: string }> {
    const raw = await this.rpcRecord("factory_decide_approval", {
      p_approval_id: approvalId,
      p_decision: decision,
      p_decided_by: decidedBy,
      ...(nowIso !== undefined ? { p_now: nowIso } : {}),
    });
    if (raw["ok"] === true) {
      return { ok: true, approval: parseApprovalRecord(raw["approval"]) };
    }
    return {
      ok: false,
      reason: this.extractReason(raw, "decide_approval_failed"),
    };
  }

  async invalidateOnHeadShaChange(
    runId: string,
    newHeadSha: string,
    nowIso?: string,
  ): Promise<{ readonly ok: true; readonly invalidatedCount: number } | { readonly ok: false; readonly reason: string }> {
    const raw = await this.rpcRecord("factory_invalidate_approvals_on_head_sha_change", {
      p_run_id: runId,
      p_new_head_sha: newHeadSha,
      ...(nowIso !== undefined ? { p_now: nowIso } : {}),
    });
    if (raw["ok"] === true && typeof raw["invalidatedCount"] === "number") {
      return { ok: true, invalidatedCount: raw["invalidatedCount"] };
    }
    return {
      ok: false,
      reason: this.extractReason(raw, "invalidate_failed"),
    };
  }

  async consumeApprovalAndCreateIntent(input: {
    readonly approvalId: string;
    readonly operationId: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly approvalType: ApprovalType;
    readonly actionType: FactoryActionType;
    readonly artifactDigest: string;
    readonly headSha: string | null;
    readonly policyVersion: string;
    readonly fencingSeq?: number | null;
    readonly guardEpoch?: number | null;
    readonly nowIso?: string;
  }): Promise<{ readonly ok: true; readonly intent: FactoryActionIntentRecord } | { readonly ok: false; readonly reason: string }> {
    const raw = await this.rpcRecord("factory_consume_approval_and_create_intent", { p_input: input });
    if (raw["ok"] === true) {
      return { ok: true, intent: parseActionIntentRecord(raw["intent"]) };
    }
    return {
      ok: false,
      reason: this.extractReason(raw, "consume_approval_failed"),
    };
  }

  async transitionActionIntent(
    operationId: string,
    nextStatus: FactoryActionIntentStatus,
    fencingSeq?: number | null,
    guardEpoch?: number | null,
  ): Promise<
    | { readonly ok: true; readonly idempotentReplay: boolean; readonly intent: FactoryActionIntentRecord }
    | { readonly ok: false; readonly reason: string }
  > {
    const raw = await this.rpcRecord("factory_transition_action_intent", {
      p_operation_id: operationId,
      p_next_status: nextStatus,
      p_fencing_seq: fencingSeq ?? null,
      p_guard_epoch: guardEpoch ?? null,
    });
    if (raw["ok"] === true) {
      return {
        ok: true,
        idempotentReplay: raw["idempotentReplay"] === true,
        intent: parseActionIntentRecord(raw["intent"]),
      };
    }
    return {
      ok: false,
      reason: this.extractReason(raw, "transition_intent_failed"),
    };
  }
}
