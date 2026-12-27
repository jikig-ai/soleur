import { createServiceClient } from "@/lib/supabase/service";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";
import { reportSilentFallback } from "./observability";

export type OpencodeCapReservationStatus =
  | "RESERVED"
  | "DISPATCHED"
  | "SETTLED"
  | "RELEASED"
  | "UNKNOWN_EXPOSURE";

export type OpencodeMetricProvenance = "reported" | "estimated" | "unavailable";

export interface OpencodeBudgetPolicyRow {
  readonly id: string;
  readonly organization_id: string;
  readonly workspace_id: string;
  readonly policy_version: number;
  readonly is_active: boolean;
  readonly currency: "USD";
  readonly monthly_cap_micro_usd: number;
  readonly cohort_ceiling_micro_usd: number;
  readonly updated_by: string | null;
  readonly payload_sha256: string;
  readonly created_at: string;
}

export interface OpencodeCapReservationRow {
  readonly id: string;
  readonly organization_id: string;
  readonly workspace_id: string;
  readonly actor_user_id: string | null;
  readonly budget_policy_id: string;
  readonly api_key_version_id: string;
  readonly authorization_grant_id: string;
  readonly run_id: string | null;
  readonly attempt_id: string;
  readonly operation_idempotency_key: string;
  readonly billing_period_yyyymm: string;
  readonly status: OpencodeCapReservationStatus;
  readonly reserved_micro_usd: number;
  readonly actual_micro_usd: number | null;
  readonly above_reservation_micro_usd: number | null;
  readonly headroom_delta_micro_usd: number | null;
  readonly effective_exposure_micro_usd: number;
  readonly dispatched_at: string | null;
  readonly settled_at: string | null;
  readonly created_at: string;
  readonly updated_at: string;
}

export interface CfoCapAccountingResult {
  readonly effectiveExposureMicroUsd: number;
  readonly aboveReservationMicroUsd: number;
  readonly headroomDeltaMicroUsd: number;
}

/**
 * CFO canonical cap equation (ARCH-07 / W09):
 * - Exposure = A (`actualMicroUsd`)
 * - Above-reservation component within A = `A - R`
 * - Headroom delta = `R - A = -(A - R)`
 * - Double-counting `A + (A - R)` is structurally forbidden.
 */
export function computeCfoCapAccounting(input: {
  readonly reservedMicroUsd: number;
  readonly actualMicroUsd: number;
}): CfoCapAccountingResult {
  if (
    !Number.isSafeInteger(input.reservedMicroUsd) ||
    input.reservedMicroUsd <= 0 ||
    !Number.isSafeInteger(input.actualMicroUsd) ||
    input.actualMicroUsd < 0
  ) {
    throw new Error("Cap accounting amounts must be safe non-negative integer micro-USD");
  }
  const aboveReservationMicroUsd =
    input.actualMicroUsd - input.reservedMicroUsd;
  const headroomDeltaMicroUsd = input.reservedMicroUsd - input.actualMicroUsd;
  return Object.freeze({
    effectiveExposureMicroUsd: input.actualMicroUsd,
    aboveReservationMicroUsd,
    headroomDeltaMicroUsd,
  });
}

export interface OpencodeCapStatusSnapshot {
  readonly billingPeriodYyyymm: string;
  readonly policy: {
    readonly id: string;
    readonly policyVersion: number;
    readonly currency: "USD";
    readonly monthlyCapMicroUsd: number;
    readonly cohortCeilingMicroUsd: number;
    readonly createdAt: string;
  } | null;
  readonly effectiveExposureMicroUsd: number;
  readonly settledActualMicroUsd: number;
  readonly aboveReservationMicroUsd: number;
  readonly headroomDeltaMicroUsd: number;
  readonly overageAboveMonthlyCapMicroUsd: number;
  readonly periodReservedCount: number;
  readonly periodDispatchedCount: number;
  readonly periodUnknownExposureCount: number;
  readonly crossPeriodUnsettledCount: number;
  readonly crossPeriodUnknownExposureCount: number;
}

export interface OpencodeCapLedgerDb {
  upsertBudgetPolicy(params: {
    organizationId: string;
    workspaceId: string;
    expectedVersion: number;
    monthlyCapMicroUsd: number;
    cohortCeilingMicroUsd: number;
    actorUserId: string;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeBudgetPolicyRow | null;
    error: { code?: string; message: string } | null;
  }>;
  reserveCap(params: {
    organizationId: string;
    workspaceId: string;
    actorUserId: string;
    apiKeyVersionId: string;
    authorizationGrantId: string;
    runId: string;
    attemptId: string;
    operationIdempotencyKey: string;
    billingPeriodYyyymm: string;
    estimatedMicroUsd: number;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeCapReservationRow | null;
    error: { code?: string; message: string } | null;
  }>;
  markDispatched(params: {
    reservationId: string;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeCapReservationRow | null;
    error: { code?: string; message: string } | null;
  }>;
  settleCap(params: {
    reservationId: string;
    costProvenance: OpencodeMetricProvenance;
    tokensProvenance: OpencodeMetricProvenance;
    actualMicroUsd: number | null;
    inputTokens: number | null;
    outputTokens: number | null;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeCapReservationRow | null;
    error: { code?: string; message: string } | null;
  }>;
  releaseCap(params: {
    reservationId: string;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeCapReservationRow | null;
    error: { code?: string; message: string } | null;
  }>;
  readCapStatus?(params: {
    workspaceId: string;
    billingPeriodYyyymm: string;
  }): Promise<{
    data: OpencodeCapStatusSnapshot | null;
    error: { code?: string; message: string } | null;
  }>;
}

export type CapLedgerErrorCode =
  | "estimate_unknown"
  | "budget_unconfigured"
  | "monthly_cap_reached"
  | "unknown_exposure_blocked"
  | "stale_version"
  | "invalid_transition"
  | "ledger_error";

export function createOpencodeCapLedgerService(deps: {
  db: OpencodeCapLedgerDb;
}) {
  const { db } = deps;

  return {
    async writeBudgetPolicy(input: {
      organizationId: string;
      workspaceId: string;
      expectedVersion: number;
      monthlyCapMicroUsd: number;
      cohortCeilingMicroUsd: number;
      actorUserId: string;
    }): Promise<
      | { ok: true; policy: OpencodeBudgetPolicyRow }
      | { ok: false; code: "stale_version" | "invalid_transition" | "ledger_error" }
    > {
      if (
        !Number.isSafeInteger(input.expectedVersion) ||
        input.expectedVersion < 0 ||
        !Number.isSafeInteger(input.monthlyCapMicroUsd) ||
        input.monthlyCapMicroUsd < 0 ||
        !Number.isSafeInteger(input.cohortCeilingMicroUsd) ||
        input.cohortCeilingMicroUsd < 0 ||
        input.monthlyCapMicroUsd > input.cohortCeilingMicroUsd
      ) {
        return { ok: false, code: "invalid_transition" };
      }

      const digest = hashOpencodeCanonicalPayload("opencode.budget.v1", {
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        expectedVersion: input.expectedVersion,
        monthlyCapMicroUsd: input.monthlyCapMicroUsd,
        cohortCeilingMicroUsd: input.cohortCeilingMicroUsd,
      });

      const { data, error } = await db.upsertBudgetPolicy({
        ...input,
        payloadSha256: digest.sha256Hex,
      });
      if (error || !data) {
        if (error?.code === "40001") {
          return { ok: false, code: "stale_version" };
        }
        if (error?.code === "22023" || error?.code === "42501") {
          return { ok: false, code: "invalid_transition" };
        }
        reportSilentFallback(null, {
          feature: "opencode-cap-ledger",
          op: "write-budget-policy",
          message: "Failed to write OpenCode budget policy",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "ledger_error" };
      }
      return { ok: true, policy: data };
    },

    async reserveRequest(input: {
      organizationId: string;
      workspaceId: string;
      actorUserId: string;
      apiKeyVersionId: string;
      authorizationGrantId: string;
      runId: string;
      attemptId: string;
      operationIdempotencyKey: string;
      billingPeriodYyyymm: string;
      estimatedMicroUsd: number | null;
    }): Promise<
      | { ok: true; reservation: OpencodeCapReservationRow }
      | { ok: false; code: CapLedgerErrorCode }
    > {
      // Pre-dispatch unknown estimate denies immediately without creating a hold.
      if (
        input.estimatedMicroUsd === null ||
        !Number.isSafeInteger(input.estimatedMicroUsd) ||
        input.estimatedMicroUsd <= 0
      ) {
        return { ok: false, code: "estimate_unknown" };
      }

      const digest = hashOpencodeCanonicalPayload("opencode.usage.v1", {
        op: "reserve",
        workspaceId: input.workspaceId,
        attemptId: input.attemptId,
        operationIdempotencyKey: input.operationIdempotencyKey,
        billingPeriodYyyymm: input.billingPeriodYyyymm,
        estimatedMicroUsd: input.estimatedMicroUsd,
      });

      const { data, error } = await db.reserveCap({
        ...input,
        estimatedMicroUsd: input.estimatedMicroUsd,
        payloadSha256: digest.sha256Hex,
      });

      if (error || !data) {
        const msg = error?.message ?? "";
        if (msg.includes("unknown_exposure")) {
          return { ok: false, code: "unknown_exposure_blocked" };
        }
        if (msg.includes("monthly spend cap reached")) {
          return { ok: false, code: "monthly_cap_reached" };
        }
        if (msg.includes("budget policy unconfigured")) {
          return { ok: false, code: "budget_unconfigured" };
        }
        reportSilentFallback(null, {
          feature: "opencode-cap-ledger",
          op: "reserve-cap",
          message: "Failed to reserve OpenCode cap",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "ledger_error" };
      }

      return { ok: true, reservation: data };
    },

    async markDispatched(reservationId: string): Promise<
      | { ok: true; reservation: OpencodeCapReservationRow }
      | { ok: false; code: "invalid_transition" | "ledger_error" }
    > {
      const digest = hashOpencodeCanonicalPayload("opencode.usage.v1", {
        op: "dispatched",
        reservationId,
      });
      const { data, error } = await db.markDispatched({
        reservationId,
        payloadSha256: digest.sha256Hex,
      });
      if (error || !data) {
        if (error?.code === "22023") {
          return { ok: false, code: "invalid_transition" };
        }
        reportSilentFallback(null, {
          feature: "opencode-cap-ledger",
          op: "mark-dispatched",
          message: "Failed to mark OpenCode cap reservation dispatched",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "ledger_error" };
      }
      return { ok: true, reservation: data };
    },

    async settleRequest(input: {
      reservationId: string;
      costProvenance: OpencodeMetricProvenance;
      tokensProvenance: OpencodeMetricProvenance;
      actualMicroUsd: number | null;
      inputTokens: number | null;
      outputTokens: number | null;
    }): Promise<
      | { ok: true; reservation: OpencodeCapReservationRow }
      | { ok: false; code: "invalid_transition" | "ledger_error" }
    > {
      if (
        (input.actualMicroUsd !== null &&
          (!Number.isSafeInteger(input.actualMicroUsd) ||
            input.actualMicroUsd < 0)) ||
        (input.inputTokens !== null &&
          (!Number.isSafeInteger(input.inputTokens) ||
            input.inputTokens < 0)) ||
        (input.outputTokens !== null &&
          (!Number.isSafeInteger(input.outputTokens) ||
            input.outputTokens < 0))
      ) {
        return { ok: false, code: "invalid_transition" };
      }
      const normalizedCostProvenance: OpencodeMetricProvenance =
        input.actualMicroUsd === null ? "unavailable" : input.costProvenance;
      const digest = hashOpencodeCanonicalPayload("opencode.usage.v1", {
        op: "settle",
        reservationId: input.reservationId,
        costProvenance: normalizedCostProvenance,
        tokensProvenance: input.tokensProvenance,
        actualMicroUsd:
          normalizedCostProvenance === "unavailable" ? null : input.actualMicroUsd,
        inputTokens: input.inputTokens,
        outputTokens: input.outputTokens,
      });

      const { data, error } = await db.settleCap({
        reservationId: input.reservationId,
        costProvenance: normalizedCostProvenance,
        tokensProvenance: input.tokensProvenance,
        actualMicroUsd:
          normalizedCostProvenance === "unavailable" ? null : input.actualMicroUsd,
        inputTokens: input.inputTokens,
        outputTokens: input.outputTokens,
        payloadSha256: digest.sha256Hex,
      });
      if (error || !data) {
        if (error?.code === "22023") {
          return { ok: false, code: "invalid_transition" };
        }
        reportSilentFallback(null, {
          feature: "opencode-cap-ledger",
          op: "settle-cap",
          message: "Failed to settle OpenCode cap reservation",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "ledger_error" };
      }
      return { ok: true, reservation: data };
    },

    async releasePreDispatch(reservationId: string): Promise<
      | { ok: true; reservation: OpencodeCapReservationRow }
      | { ok: false; code: "invalid_transition" | "ledger_error" }
    > {
      const digest = hashOpencodeCanonicalPayload("opencode.usage.v1", {
        op: "release",
        reservationId,
      });
      const { data, error } = await db.releaseCap({
        reservationId,
        payloadSha256: digest.sha256Hex,
      });
      if (error || !data) {
        if (error?.code === "22023") {
          return { ok: false, code: "invalid_transition" };
        }
        reportSilentFallback(null, {
          feature: "opencode-cap-ledger",
          op: "release-cap",
          message: "Failed to release OpenCode cap reservation",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "ledger_error" };
      }
      return { ok: true, reservation: data };
    },

    async loadCapStatus(
      workspaceId: string,
      billingPeriodYyyymm: string,
    ): Promise<
      | { readonly ok: true; readonly status: OpencodeCapStatusSnapshot }
      | { readonly ok: false; readonly code: "ledger_error" }
    > {
      if (!db.readCapStatus) {
        return { ok: false, code: "ledger_error" };
      }
      const { data, error } = await db.readCapStatus({
        workspaceId,
        billingPeriodYyyymm,
      });
      if (error || !data) {
        reportSilentFallback(null, {
          feature: "opencode-cap-ledger",
          op: "read-cap-status",
          message: "Failed to read OpenCode cap status snapshot",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "ledger_error" };
      }
      return { ok: true, status: data };
    },
  };
}

function createSupabaseCapLedgerDb(): OpencodeCapLedgerDb {
  const service = createServiceClient();
  return {
    async upsertBudgetPolicy(p) {
      const { data, error } = await service.rpc(
        "upsert_opencode_budget_policy",
        {
          p_organization_id: p.organizationId,
          p_workspace_id: p.workspaceId,
          p_expected_version: p.expectedVersion,
          p_monthly_cap_micro_usd: p.monthlyCapMicroUsd,
          p_cohort_ceiling_micro_usd: p.cohortCeilingMicroUsd,
          p_actor_user_id: p.actorUserId,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return { data: (data as OpencodeBudgetPolicyRow | null) ?? null, error };
    },
    async reserveCap(p) {
      const { data, error } = await service.rpc("reserve_opencode_cap", {
        p_organization_id: p.organizationId,
        p_workspace_id: p.workspaceId,
        p_actor_user_id: p.actorUserId,
        p_api_key_version_id: p.apiKeyVersionId,
        p_authorization_grant_id: p.authorizationGrantId,
        p_run_id: p.runId,
        p_attempt_id: p.attemptId,
        p_operation_idempotency_key: p.operationIdempotencyKey,
        p_billing_period_yyyymm: p.billingPeriodYyyymm,
        p_estimated_micro_usd: p.estimatedMicroUsd,
        p_payload_sha256: p.payloadSha256,
      });
      return { data: (data as OpencodeCapReservationRow | null) ?? null, error };
    },
    async markDispatched(p) {
      const { data, error } = await service.rpc(
        "mark_opencode_cap_dispatched",
        {
          p_reservation_id: p.reservationId,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return { data: (data as OpencodeCapReservationRow | null) ?? null, error };
    },
    async settleCap(p) {
      const { data, error } = await service.rpc("settle_opencode_cap", {
        p_reservation_id: p.reservationId,
        p_cost_provenance: p.costProvenance,
        p_tokens_provenance: p.tokensProvenance,
        p_actual_micro_usd: p.actualMicroUsd,
        p_input_tokens: p.inputTokens,
        p_output_tokens: p.outputTokens,
        p_payload_sha256: p.payloadSha256,
      });
      return { data: (data as OpencodeCapReservationRow | null) ?? null, error };
    },
    async releaseCap(p) {
      const { data, error } = await service.rpc("release_opencode_cap", {
        p_reservation_id: p.reservationId,
        p_payload_sha256: p.payloadSha256,
      });
      return { data: (data as OpencodeCapReservationRow | null) ?? null, error };
    },
    async readCapStatus(p) {
      const { data, error } = await service.rpc("read_opencode_cap_status", {
        p_workspace_id: p.workspaceId,
        p_billing_period_yyyymm: p.billingPeriodYyyymm,
      });
      if (error) {
        return { data: null, error };
      }
      if (typeof data !== "object" || data === null || Array.isArray(data)) {
        return {
          data: null,
          error: { code: "malformed", message: "malformed cap status jsonb" },
        };
      }
      return { data: data as OpencodeCapStatusSnapshot, error: null };
    },
  };
}

export function getDefaultOpencodeCapLedgerService() {
  return createOpencodeCapLedgerService({
    db: createSupabaseCapLedgerDb(),
  });
}
