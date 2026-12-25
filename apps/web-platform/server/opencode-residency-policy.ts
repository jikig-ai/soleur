import { createServiceClient } from "@/lib/supabase/service";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";
import { hashUserIdValue } from "./userid-pseudonymize";
import { reportSilentFallback } from "./observability";
import { unwrapSetofSingleRow } from "./opencode-offboarding";

export type OpencodeResidencyDataClass =
  | "UNKNOWN"
  | "synthetic"
  | "customer_non_eu"
  | "customer_eu";

export type OpencodeAllowedRegion = "UNKNOWN" | "NON_EU" | "EU_ONLY";

export interface OpencodeResidencyPolicyRow {
  readonly id: string;
  readonly organization_id: string;
  readonly workspace_id: string;
  readonly policy_type: "opencode_execution";
  readonly policy_version: number;
  readonly is_active: boolean;
  readonly data_class: OpencodeResidencyDataClass;
  readonly allowed_region: OpencodeAllowedRegion;
  readonly eu_eligible: boolean;
  readonly payload_sha256: string;
  readonly updated_by: string | null;
  readonly created_at: string;
}

export interface EffectiveResidencyPolicy {
  readonly policyId: string | null;
  readonly policyVersion: number;
  readonly dataClass: OpencodeResidencyDataClass;
  readonly allowedRegion: OpencodeAllowedRegion;
  readonly euEligible: boolean;
  readonly payloadSha256: string | null;
}

export const UNKNOWN_RESIDENCY_POLICY: EffectiveResidencyPolicy = Object.freeze({
  policyId: null,
  policyVersion: 0,
  dataClass: "UNKNOWN",
  allowedRegion: "UNKNOWN",
  euEligible: false,
  payloadSha256: null,
});

const VALID_DATA_CLASSES = new Set<OpencodeResidencyDataClass>([
  "UNKNOWN",
  "synthetic",
  "customer_non_eu",
  "customer_eu",
]);

const VALID_REGIONS = new Set<OpencodeAllowedRegion>([
  "UNKNOWN",
  "NON_EU",
  "EU_ONLY",
]);

export interface OpencodeResidencyPolicyDb {
  readActivePolicy(workspaceId: string): Promise<{
    data: OpencodeResidencyPolicyRow | null;
    error: { code?: string; message: string } | null;
  }>;
  upsertPolicy(params: {
    organizationId: string;
    workspaceId: string;
    policyType: "opencode_execution";
    expectedVersion: number;
    dataClass: OpencodeResidencyDataClass;
    allowedRegion: OpencodeAllowedRegion;
    euEligible: boolean;
    payloadSha256: string;
    actorUserId: string;
    actorPseudonymHmac: string;
  }): Promise<{
    data: OpencodeResidencyPolicyRow | null;
    error: { code?: string; message: string } | null;
  }>;
}

export function createOpencodeResidencyPolicyService(deps: {
  db: OpencodeResidencyPolicyDb;
}) {
  const { db } = deps;

  return {
    async loadEffectiveResidencyPolicy(
      workspaceId: string,
    ): Promise<EffectiveResidencyPolicy> {
      if (!workspaceId) return UNKNOWN_RESIDENCY_POLICY;
      const { data, error } = await db.readActivePolicy(workspaceId);
      if (error) {
        reportSilentFallback(null, {
          feature: "opencode-residency-policy",
          op: "load-active-policy",
          message: "Failed to read residency policy; failing closed to UNKNOWN",
          extra: { code: error.code ?? "unknown" },
        });
        return UNKNOWN_RESIDENCY_POLICY;
      }
      if (!data) return UNKNOWN_RESIDENCY_POLICY;

      // Fail-closed validation: any malformed row collapses to UNKNOWN with euEligible=false.
      if (
        !VALID_DATA_CLASSES.has(data.data_class) ||
        !VALID_REGIONS.has(data.allowed_region) ||
        typeof data.eu_eligible !== "boolean" ||
        !Number.isInteger(data.policy_version) ||
        data.policy_version < 1
      ) {
        reportSilentFallback(null, {
          feature: "opencode-residency-policy",
          op: "validate-policy-row",
          message: "Malformed residency policy row collapsed to UNKNOWN",
        });
        return UNKNOWN_RESIDENCY_POLICY;
      }

      const euEligible =
        data.data_class === "UNKNOWN" || data.allowed_region === "UNKNOWN"
          ? false
          : data.eu_eligible;

      return Object.freeze({
        policyId: data.id,
        policyVersion: data.policy_version,
        dataClass: data.data_class,
        allowedRegion: data.allowed_region,
        euEligible,
        payloadSha256: data.payload_sha256,
      });
    },

    async writeResidencyPolicy(input: {
      organizationId: string;
      workspaceId: string;
      expectedVersion: number;
      dataClass: OpencodeResidencyDataClass;
      allowedRegion: OpencodeAllowedRegion;
      euEligible: boolean;
      actorUserId: string;
    }): Promise<
      | { ok: true; policy: EffectiveResidencyPolicy }
      | { ok: false; code: "invalid_policy" | "stale_version" | "write_failed" }
    > {
      if (
        !VALID_DATA_CLASSES.has(input.dataClass) ||
        !VALID_REGIONS.has(input.allowedRegion) ||
        !Number.isInteger(input.expectedVersion) ||
        input.expectedVersion < 0 ||
        (input.euEligible &&
          (input.dataClass === "UNKNOWN" ||
            input.allowedRegion === "UNKNOWN" ||
            input.allowedRegion === "NON_EU"))
      ) {
        return { ok: false, code: "invalid_policy" };
      }

      const digest = hashOpencodeCanonicalPayload("opencode.residency.v1", {
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        policyType: "opencode_execution",
        expectedVersion: input.expectedVersion,
        dataClass: input.dataClass,
        allowedRegion: input.allowedRegion,
        euEligible: input.euEligible,
      });

      const { data, error } = await db.upsertPolicy({
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        policyType: "opencode_execution",
        expectedVersion: input.expectedVersion,
        dataClass: input.dataClass,
        allowedRegion: input.allowedRegion,
        euEligible: input.euEligible,
        payloadSha256: digest.sha256Hex,
        actorUserId: input.actorUserId,
        actorPseudonymHmac: hashUserIdValue(input.actorUserId),
      });

      if (error || !data) {
        if (error?.code === "40001") {
          return { ok: false, code: "stale_version" };
        }
        reportSilentFallback(null, {
          feature: "opencode-residency-policy",
          op: "write-policy",
          message: "Failed to persist residency policy",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "write_failed" };
      }

      return {
        ok: true,
        policy: Object.freeze({
          policyId: data.id,
          policyVersion: data.policy_version,
          dataClass: data.data_class,
          allowedRegion: data.allowed_region,
          euEligible: data.eu_eligible,
          payloadSha256: data.payload_sha256,
        }),
      };
    },
  };
}

function createSupabaseResidencyPolicyDb(): OpencodeResidencyPolicyDb {
  const service = createServiceClient();
  return {
    async readActivePolicy(workspaceId: string) {
      const { data, error } = await service.rpc(
        "read_opencode_active_residency_policy",
        { p_workspace_id: workspaceId },
      );
      if (error) {
        return { data: null, error };
      }
      return {
        data: unwrapSetofSingleRow<OpencodeResidencyPolicyRow>(data),
        error: null,
      };
    },
    async upsertPolicy(p) {
      const { data, error } = await service.rpc(
        "upsert_opencode_residency_policy",
        {
          p_organization_id: p.organizationId,
          p_workspace_id: p.workspaceId,
          p_policy_type: p.policyType,
          p_expected_version: p.expectedVersion,
          p_data_class: p.dataClass,
          p_allowed_region: p.allowedRegion,
          p_eu_eligible: p.euEligible,
          p_payload_sha256: p.payloadSha256,
          p_actor_user_id: p.actorUserId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
        },
      );
      return { data: (data as OpencodeResidencyPolicyRow | null) ?? null, error };
    },
  };
}

export function getDefaultOpencodeResidencyPolicyService() {
  return createOpencodeResidencyPolicyService({
    db: createSupabaseResidencyPolicyDb(),
  });
}
