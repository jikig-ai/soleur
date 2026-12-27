import { createServiceClient } from "@/lib/supabase/service";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";
import { hashUserIdValue } from "./userid-pseudonymize";
import { reportSilentFallback } from "./observability";

export type OpencodeOffboardingOverallStatus =
  | "requested"
  | "pending"
  | "confirmed"
  | "failed"
  | "unknown";

export type OpencodeLayerState =
  | "pending"
  | "confirmed"
  | "partial"
  | "unknown"
  | "failed";

export type OpencodeLegalHoldReasonCode =
  | "litigation_hold"
  | "regulatory_inquiry"
  | "dispute_preservation"
  | "clo_hold";

export type OpencodeOffboardingEventType =
  | "OFFBOARDING_REQUESTED"
  | "LOCAL_TEARDOWN_RECORDED"
  | "PROVIDER_CHECKPOINT_RECORDED"
  | "PROVIDER_REVOCATION_FAILED"
  | "SETTLEMENT_CHECKED"
  | "LEGAL_HOLD_SET"
  | "LEGAL_HOLD_RELEASED"
  | "OFFBOARDING_CONFIRMED"
  | "OFFBOARDING_FAILED"
  | "ART17_ANONYMISED";

export interface OpencodeWorkspacePresence {
  readonly hasAnyRows: boolean;
  readonly hasCredentialVersions: boolean;
  readonly hasLeases: boolean;
  readonly hasResidencyPolicies: boolean;
  readonly hasAuthorizationGrants: boolean;
  readonly hasBudgetPolicies: boolean;
  readonly hasCapReservations: boolean;
  readonly hasUsageEvents: boolean;
  readonly hasOffboardingState: boolean;
}

export const EMPTY_OPENCODE_WORKSPACE_PRESENCE: OpencodeWorkspacePresence =
  Object.freeze({
    hasAnyRows: false,
    hasCredentialVersions: false,
    hasLeases: false,
    hasResidencyPolicies: false,
    hasAuthorizationGrants: false,
    hasBudgetPolicies: false,
    hasCapReservations: false,
    hasUsageEvents: false,
    hasOffboardingState: false,
  });

export interface OpencodeOffboardingStateRow {
  readonly id: string;
  readonly organization_id: string;
  readonly workspace_id: string;
  readonly requested_by_user_id: string | null;
  readonly requested_by_pseudonym_hmac: string | null;
  readonly overall_status: OpencodeOffboardingOverallStatus;
  readonly layer1_local_state: OpencodeLayerState;
  readonly layer2_provider_state: OpencodeLayerState;
  readonly layer3_settlement_state: OpencodeLayerState;
  readonly layer4_retention_state: OpencodeLayerState;
  readonly provider_revocation_target_at: string | null;
  readonly provider_revocation_confirmed_at: string | null;
  readonly legal_hold_active: boolean;
  readonly legal_hold_reason_code: OpencodeLegalHoldReasonCode | null;
  readonly legal_hold_reference_id: string | null;
  readonly legal_hold_set_at: string | null;
  readonly legal_hold_released_at: string | null;
  readonly payload_sha256: string;
  readonly requested_at: string;
  readonly updated_at: string;
  readonly completed_at: string | null;
}

/**
 * Customer-safe DTO stripped of raw user IDs, HMAC pseudonyms, and
 * internal CLO legal-hold reason/reference metadata (AP-01 / CLO C4).
 */
export interface OpencodeOffboardingCustomerSummary {
  readonly overallStatus: OpencodeOffboardingOverallStatus;
  readonly layer1LocalState: OpencodeLayerState;
  readonly layer2ProviderState: OpencodeLayerState;
  readonly layer3SettlementState: OpencodeLayerState;
  readonly layer4RetentionState: OpencodeLayerState;
  readonly providerRevocationTargetAt: string | null;
  readonly providerRevocationConfirmedAt: string | null;
  readonly legalHoldActive: boolean;
  readonly requestedAt: string;
  readonly updatedAt: string;
  readonly completedAt: string | null;
}

export function toCustomerOffboardingSummary(
  row: OpencodeOffboardingStateRow,
): OpencodeOffboardingCustomerSummary {
  return Object.freeze({
    overallStatus: row.overall_status,
    layer1LocalState: row.layer1_local_state,
    layer2ProviderState: row.layer2_provider_state,
    layer3SettlementState: row.layer3_settlement_state,
    layer4RetentionState: row.layer4_retention_state,
    providerRevocationTargetAt: row.provider_revocation_target_at,
    providerRevocationConfirmedAt: row.provider_revocation_confirmed_at,
    legalHoldActive: row.legal_hold_active,
    requestedAt: row.requested_at,
    updatedAt: row.updated_at,
    completedAt: row.completed_at,
  });
}

export const OPENCODE_LEGAL_HOLD_REF_RE = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/;

const VALID_LEGAL_HOLD_REASONS = new Set<OpencodeLegalHoldReasonCode>([
  "litigation_hold",
  "regulatory_inquiry",
  "dispute_preservation",
  "clo_hold",
]);

/**
 * Single chokepoint enforcing dark-at-merge zero-row refusal while preserving
 * kill-switch rollback reachability for workspaces that already have rows (Guard 3).
 */
export function assertSafeLifecycleAllowed(input: {
  readonly rolloutEnabled: boolean;
  readonly presence: OpencodeWorkspacePresence;
}):
  | { readonly allowed: true; readonly mode: "full" | "safe_lifecycle_only" }
  | { readonly allowed: false; readonly code: "provider_rollout_hidden" } {
  if (input.rolloutEnabled) {
    return { allowed: true, mode: "full" };
  }
  if (input.presence.hasAnyRows) {
    return { allowed: true, mode: "safe_lifecycle_only" };
  }
  return { allowed: false, code: "provider_rollout_hidden" };
}

/**
 * Fail-closed composite status evaluator: NEVER returns "confirmed" unless
 * all four layers are "confirmed" AND legalHoldActive is false.
 */
export function computeOffboardingOverallStatus(input: {
  readonly layer1LocalState: OpencodeLayerState;
  readonly layer2ProviderState: OpencodeLayerState;
  readonly layer3SettlementState: OpencodeLayerState;
  readonly layer4RetentionState: OpencodeLayerState;
  readonly legalHoldActive: boolean;
}): OpencodeOffboardingOverallStatus {
  const layers: readonly OpencodeLayerState[] = [
    input.layer1LocalState,
    input.layer2ProviderState,
    input.layer3SettlementState,
    input.layer4RetentionState,
  ];
  if (layers.includes("failed")) {
    return "failed";
  }
  if (input.legalHoldActive) {
    return "pending";
  }
  if (layers.every((s) => s === "confirmed")) {
    return "confirmed";
  }
  if (layers.includes("unknown")) {
    return "unknown";
  }
  return "pending";
}

export interface OpencodeOffboardingDb {
  readWorkspacePresence(workspaceId: string): Promise<{
    data: OpencodeWorkspacePresence | null;
    error: { code?: string; message: string } | null;
  }>;
  readOffboardingState(workspaceId: string): Promise<{
    data: OpencodeOffboardingStateRow | null;
    error: { code?: string; message: string } | null;
  }>;
  upsertOffboardingState(params: {
    organizationId: string;
    workspaceId: string;
    actorUserId: string;
    actorPseudonymHmac: string;
    eventType: OpencodeOffboardingEventType;
    overallStatus: OpencodeOffboardingOverallStatus;
    layer1LocalState: OpencodeLayerState;
    layer2ProviderState: OpencodeLayerState;
    layer3SettlementState: OpencodeLayerState;
    layer4RetentionState: OpencodeLayerState;
    providerRevocationTargetAt: string | null;
    providerRevocationConfirmedAt: string | null;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeOffboardingStateRow | null;
    error: { code?: string; message: string } | null;
  }>;
  setLegalHold(params: {
    organizationId: string;
    workspaceId: string;
    holdActive: boolean;
    reasonCode: OpencodeLegalHoldReasonCode | null;
    referenceId: string | null;
    actorPseudonymHmac: string;
    payloadSha256: string;
  }): Promise<{
    data: OpencodeOffboardingStateRow | null;
    error: { code?: string; message: string } | null;
  }>;
  hasActiveLegalHoldForUser(userId: string): Promise<{
    data: boolean | null;
    error: { code?: string; message: string } | null;
  }>;
}

/** Unwrap PostgREST RETURNS SETOF single-row responses safely (never trust scalar composite NULL). */
export function unwrapSetofSingleRow<T extends { id?: unknown }>(
  data: unknown,
): T | null {
  if (!Array.isArray(data) || data.length === 0) {
    return null;
  }
  const first = data[0] as T | null | undefined;
  if (!first || typeof first !== "object" || typeof first.id !== "string") {
    return null;
  }
  return first;
}

function parsePresenceJson(raw: unknown): OpencodeWorkspacePresence | null {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    return null;
  }
  const r = raw as Record<string, unknown>;
  const keys = [
    "hasAnyRows",
    "hasCredentialVersions",
    "hasLeases",
    "hasResidencyPolicies",
    "hasAuthorizationGrants",
    "hasBudgetPolicies",
    "hasCapReservations",
    "hasUsageEvents",
    "hasOffboardingState",
  ] as const;
  for (const k of keys) {
    if (typeof r[k] !== "boolean") {
      return null;
    }
  }
  return Object.freeze({
    hasAnyRows: r.hasAnyRows as boolean,
    hasCredentialVersions: r.hasCredentialVersions as boolean,
    hasLeases: r.hasLeases as boolean,
    hasResidencyPolicies: r.hasResidencyPolicies as boolean,
    hasAuthorizationGrants: r.hasAuthorizationGrants as boolean,
    hasBudgetPolicies: r.hasBudgetPolicies as boolean,
    hasCapReservations: r.hasCapReservations as boolean,
    hasUsageEvents: r.hasUsageEvents as boolean,
    hasOffboardingState: r.hasOffboardingState as boolean,
  });
}

/**
 * Funnel W38 SSR / API route fallback reporting through this module so
 * `OPENCODE_OBSERVABILITY_OP_REGISTRY` stays bidirectionally locked.
 */
export function reportOpencodeOffboardingFallback(
  op:
    | "read-presence"
    | "read-offboarding-state"
    | "upsert-offboarding-state"
    | "set-legal-hold"
    | "check-legal-hold"
    | "ssr-gate-fallback"
    | "status-route-error",
  message: string,
  workspaceId?: string,
  code?: string,
): void {
  const extra: Record<string, string> = {};
  if (workspaceId) {
    extra.workspaceIdHashPrefix = hashUserIdValue(workspaceId).slice(0, 8);
  }
  if (code) {
    extra.code = code;
  }
  switch (op) {
    case "read-presence":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "read-presence",
        message,
        extra,
      });
      return;
    case "read-offboarding-state":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "read-offboarding-state",
        message,
        extra,
      });
      return;
    case "upsert-offboarding-state":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "upsert-offboarding-state",
        message,
        extra,
      });
      return;
    case "set-legal-hold":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "set-legal-hold",
        message,
        extra,
      });
      return;
    case "check-legal-hold":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "check-legal-hold",
        message,
        extra,
      });
      return;
    case "ssr-gate-fallback":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "ssr-gate-fallback",
        message,
        extra,
      });
      return;
    case "status-route-error":
      reportSilentFallback(null, {
        feature: "opencode-offboarding",
        op: "status-route-error",
        message,
        extra,
      });
      return;
    default: {
      const _exhaustive: never = op;
      void _exhaustive;
    }
  }
}

export function createOpencodeOffboardingService(deps: {
  db: OpencodeOffboardingDb;
}) {
  const { db } = deps;

  return {
    async readPresence(workspaceId: string): Promise<
      | { readonly ok: true; readonly presence: OpencodeWorkspacePresence }
      | { readonly ok: false; readonly code: "presence_unavailable" }
    > {
      const { data, error } = await db.readWorkspacePresence(workspaceId);
      if (error || !data) {
        reportOpencodeOffboardingFallback(
          "read-presence",
          "Failed to read OpenCode workspace presence",
          workspaceId,
          error?.code ?? "empty",
        );
        return { ok: false, code: "presence_unavailable" };
      }
      return { ok: true, presence: data };
    },

    async readState(workspaceId: string): Promise<
      | { readonly ok: true; readonly state: OpencodeOffboardingStateRow | null }
      | { readonly ok: false; readonly code: "offboarding_read_failed" }
    > {
      const { data, error } = await db.readOffboardingState(workspaceId);
      if (error) {
        reportOpencodeOffboardingFallback(
          "read-offboarding-state",
          "Failed to read OpenCode offboarding state",
          workspaceId,
          error.code ?? "unknown",
        );
        return { ok: false, code: "offboarding_read_failed" };
      }
      return { ok: true, state: data };
    },

    async recordOffboardingTransition(input: {
      organizationId: string;
      workspaceId: string;
      actorUserId: string;
      eventType: OpencodeOffboardingEventType;
      layer1LocalState: OpencodeLayerState;
      layer2ProviderState: OpencodeLayerState;
      layer3SettlementState: OpencodeLayerState;
      layer4RetentionState: OpencodeLayerState;
      legalHoldActive: boolean;
      providerRevocationTargetAt?: string | null;
      providerRevocationConfirmedAt?: string | null;
    }): Promise<
      | { readonly ok: true; readonly state: OpencodeOffboardingStateRow }
      | { readonly ok: false; readonly code: "offboarding_write_failed" | "forbidden" }
    > {
      const overallStatus = computeOffboardingOverallStatus({
        layer1LocalState: input.layer1LocalState,
        layer2ProviderState: input.layer2ProviderState,
        layer3SettlementState: input.layer3SettlementState,
        layer4RetentionState: input.layer4RetentionState,
        legalHoldActive: input.legalHoldActive,
      });
      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const digest = hashOpencodeCanonicalPayload("opencode.offboarding.v1", {
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        eventType: input.eventType,
        overallStatus,
        layer1LocalState: input.layer1LocalState,
        layer2ProviderState: input.layer2ProviderState,
        layer3SettlementState: input.layer3SettlementState,
        layer4RetentionState: input.layer4RetentionState,
      });

      const { data, error } = await db.upsertOffboardingState({
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        actorUserId: input.actorUserId,
        actorPseudonymHmac,
        eventType: input.eventType,
        overallStatus,
        layer1LocalState: input.layer1LocalState,
        layer2ProviderState: input.layer2ProviderState,
        layer3SettlementState: input.layer3SettlementState,
        layer4RetentionState: input.layer4RetentionState,
        providerRevocationTargetAt: input.providerRevocationTargetAt ?? null,
        providerRevocationConfirmedAt:
          input.providerRevocationConfirmedAt ?? null,
        payloadSha256: digest.sha256Hex,
      });

      if (error || !data) {
        if (error?.code === "42501") {
          return { ok: false, code: "forbidden" };
        }
        reportOpencodeOffboardingFallback(
          "upsert-offboarding-state",
          "Failed to persist OpenCode offboarding transition",
          input.workspaceId,
          error?.code ?? "empty",
        );
        return { ok: false, code: "offboarding_write_failed" };
      }

      return { ok: true, state: data };
    },

    async updateLegalHold(input: {
      organizationId: string;
      workspaceId: string;
      actorUserId: string;
      holdActive: boolean;
      reasonCode: OpencodeLegalHoldReasonCode | null;
      referenceId: string | null;
    }): Promise<
      | { readonly ok: true; readonly state: OpencodeOffboardingStateRow }
      | {
          readonly ok: false;
          readonly code: "invalid_legal_hold" | "legal_hold_write_failed";
        }
    > {
      if (input.holdActive) {
        if (
          !input.reasonCode ||
          !VALID_LEGAL_HOLD_REASONS.has(input.reasonCode) ||
          !input.referenceId ||
          !OPENCODE_LEGAL_HOLD_REF_RE.test(input.referenceId)
        ) {
          return { ok: false, code: "invalid_legal_hold" };
        }
      }

      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const digest = hashOpencodeCanonicalPayload("opencode.offboarding.v1", {
        op: input.holdActive ? "legal_hold_set" : "legal_hold_released",
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        holdActive: input.holdActive,
        reasonCode: input.reasonCode,
        referenceId: input.referenceId,
      });

      const { data, error } = await db.setLegalHold({
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        holdActive: input.holdActive,
        reasonCode: input.reasonCode,
        referenceId: input.referenceId,
        actorPseudonymHmac,
        payloadSha256: digest.sha256Hex,
      });
      if (error || !data) {
        reportOpencodeOffboardingFallback(
          "set-legal-hold",
          "Failed to update OpenCode legal hold state",
          input.workspaceId,
          error?.code ?? "empty",
        );
        return { ok: false, code: "legal_hold_write_failed" };
      }

      return { ok: true, state: data };
    },

    async checkLegalHoldForUser(userId: string): Promise<
      | { readonly ok: true; readonly holdActive: boolean }
      | { readonly ok: false; readonly code: "legal_hold_check_failed" }
    > {
      const { data, error } = await db.hasActiveLegalHoldForUser(userId);
      if (error || typeof data !== "boolean") {
        reportOpencodeOffboardingFallback(
          "check-legal-hold",
          "Failed to check active OpenCode legal hold for user",
          userId,
          error?.code ?? "non_boolean",
        );
        return { ok: false, code: "legal_hold_check_failed" };
      }
      return { ok: true, holdActive: data };
    },
  };
}

function createSupabaseOpencodeOffboardingDb(): OpencodeOffboardingDb {
  const service = createServiceClient();
  return {
    async readWorkspacePresence(workspaceId) {
      const { data, error } = await service.rpc(
        "read_opencode_workspace_presence",
        { p_workspace_id: workspaceId },
      );
      if (error) {
        return { data: null, error };
      }
      const parsed = parsePresenceJson(data);
      if (!parsed) {
        return {
          data: null,
          error: { code: "malformed", message: "malformed presence jsonb" },
        };
      }
      return { data: parsed, error: null };
    },
    async readOffboardingState(workspaceId) {
      const { data, error } = await service.rpc(
        "read_opencode_offboarding_state",
        { p_workspace_id: workspaceId },
      );
      if (error) {
        return { data: null, error };
      }
      return {
        data: unwrapSetofSingleRow<OpencodeOffboardingStateRow>(data),
        error: null,
      };
    },
    async upsertOffboardingState(p) {
      const { data, error } = await service.rpc(
        "upsert_opencode_offboarding_state",
        {
          p_organization_id: p.organizationId,
          p_workspace_id: p.workspaceId,
          p_actor_user_id: p.actorUserId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_event_type: p.eventType,
          p_overall_status: p.overallStatus,
          p_layer1_local_state: p.layer1LocalState,
          p_layer2_provider_state: p.layer2ProviderState,
          p_layer3_settlement_state: p.layer3SettlementState,
          p_layer4_retention_state: p.layer4RetentionState,
          p_provider_revocation_target_at: p.providerRevocationTargetAt,
          p_provider_revocation_confirmed_at: p.providerRevocationConfirmedAt,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return {
        data: (data as OpencodeOffboardingStateRow | null) ?? null,
        error,
      };
    },
    async setLegalHold(p) {
      const { data, error } = await service.rpc("set_opencode_legal_hold", {
        p_organization_id: p.organizationId,
        p_workspace_id: p.workspaceId,
        p_hold_active: p.holdActive,
        p_reason_code: p.reasonCode,
        p_reference_id: p.referenceId,
        p_actor_pseudonym_hmac: p.actorPseudonymHmac,
        p_payload_sha256: p.payloadSha256,
      });
      return {
        data: (data as OpencodeOffboardingStateRow | null) ?? null,
        error,
      };
    },
    async hasActiveLegalHoldForUser(userId) {
      const { data, error } = await service.rpc(
        "has_active_opencode_legal_hold_for_user",
        { p_user_id: userId },
      );
      return { data: typeof data === "boolean" ? data : null, error };
    },
  };
}

export function getDefaultOpencodeOffboardingService() {
  return createOpencodeOffboardingService({
    db: createSupabaseOpencodeOffboardingDb(),
  });
}
