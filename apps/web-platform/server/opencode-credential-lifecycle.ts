import { createServiceClient } from "@/lib/supabase/service";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";
import { hashUserIdValue } from "./userid-pseudonymize";
import { reportSilentFallback } from "./observability";

/** CTO T45 hard TTLs for candidate lifecycle states. */
export const CANDIDATE_UNVALIDATED_TTL_MS = 15 * 60 * 1000; // 15 minutes
export const STORED_INACTIVE_TTL_MS = 24 * 60 * 60 * 1000; // 24 hours

/**
 * Single source of truth for non-ciphertext metadata columns on `public.api_key_versions`.
 * Shared between credential lifecycle read-backs and DSAR Art. 15 export (`server/dsar-export.ts`).
 */
export const API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS =
  "id, credential_id, credential_version, organization_id, workspace_id, credential_owner_user_id, provider, key_purpose, content_scope_id, encryption_envelope_version, status, local_state, provider_state, key_fingerprint_sha256, candidate_expires_at, validated_at, promoted_at, ciphertext_nulled_at, created_at, updated_at";

export type ApiKeyVersionStatus =
  | "CANDIDATE_UNVALIDATED"
  | "STORED_INACTIVE"
  | "ACTIVE"
  | "SUPERSEDED"
  | "SUPERSEDED_UNPROMOTED"
  | "REVOKED_LOCAL"
  | "EXPIRED_UNVALIDATED"
  | "EXPIRED_INACTIVE"
  | "DELETED";

export type LocalLifecycleState =
  | "pending"
  | "confirmed"
  | "partial"
  | "unknown"
  | "revoked"
  | "deleted";

export type ProviderLifecycleState =
  | "unknown"
  | "validated"
  | "confirmed"
  | "partial"
  | "customer_managed_external";

export interface ApiKeyVersionRow {
  readonly id: string;
  readonly credential_id: string;
  readonly credential_version: number;
  readonly organization_id: string;
  readonly workspace_id: string;
  readonly credential_owner_user_id: string | null;
  readonly provider: "openrouter";
  readonly key_purpose: "byok_inference" | "credential_validation" | "managed_model1";
  readonly content_scope_id: string;
  readonly encryption_envelope_version: number;
  readonly status: ApiKeyVersionStatus;
  readonly local_state: LocalLifecycleState;
  readonly provider_state: ProviderLifecycleState;
  readonly key_fingerprint_sha256: string | null;
  readonly candidate_expires_at: string | null;
  readonly validated_at: string | null;
  readonly promoted_at: string | null;
  readonly ciphertext_nulled_at: string | null;
  readonly created_at: string;
  readonly updated_at: string;
}

export interface ApiKeyVersionSummary {
  readonly id: string;
  readonly credentialId: string;
  readonly credentialVersion: number;
  readonly organizationId: string;
  readonly workspaceId: string;
  readonly credentialOwnerUserId: string | null;
  readonly provider: "openrouter";
  readonly keyPurpose: ApiKeyVersionRow["key_purpose"];
  readonly contentScopeId: string;
  readonly encryptionEnvelopeVersion: number;
  readonly status: ApiKeyVersionStatus;
  readonly localState: LocalLifecycleState;
  readonly providerState: ProviderLifecycleState;
  readonly keyFingerprintSha256: string | null;
  readonly candidateExpiresAt: string | null;
  readonly validatedAt: string | null;
  readonly promotedAt: string | null;
  readonly ciphertextNulledAt: string | null;
}

export interface DbErrorLike {
  readonly code?: string;
  readonly message: string;
}

export interface OpencodeCredentialLifecycleDb {
  mintCandidate(params: {
    organizationId: string;
    workspaceId: string;
    actorUserId: string;
    credentialId: string | null;
    keyPurpose: ApiKeyVersionRow["key_purpose"];
    contentScopeId: string;
    actorPseudonymHmac: string;
    payloadSha256: string;
  }): Promise<{ data: ApiKeyVersionRow | null; error: DbErrorLike | null }>;
  storeCandidate(params: {
    apiKeyVersionId: string;
    actorUserId: string;
    encryptedKeyBase64: string;
    ivBase64: string;
    authTagBase64: string;
    keyFingerprintSha256: string;
    actorPseudonymHmac: string;
    payloadSha256: string;
  }): Promise<{ data: ApiKeyVersionRow | null; error: DbErrorLike | null }>;
  promoteVersion(params: {
    apiKeyVersionId: string;
    expectedCredentialVersion: number;
    actorUserId: string;
    actorPseudonymHmac: string;
    payloadSha256: string;
  }): Promise<{ data: ApiKeyVersionRow | null; error: DbErrorLike | null }>;
  revokeVersion(params: {
    apiKeyVersionId: string;
    actorUserId: string;
    targetStatus: "REVOKED_LOCAL" | "DELETED";
    actorPseudonymHmac: string;
    payloadSha256: string;
  }): Promise<{ data: ApiKeyVersionRow | null; error: DbErrorLike | null }>;
  readAuthoritativeVersion(
    apiKeyVersionId: string,
  ): Promise<{ data: ApiKeyVersionRow | null; error: DbErrorLike | null }>;
  listWorkspaceVersions?(
    workspaceId: string,
  ): Promise<{ data: readonly ApiKeyVersionRow[] | null; error: DbErrorLike | null }>;
  expireStaleCandidates(): Promise<{ data: number | null; error: DbErrorLike | null }>;
}

export type CredentialLifecycleErrorCode =
  | "not_found"
  | "credential_owner_required"
  | "candidate_expired"
  | "competing_rotation"
  | "invalid_state"
  | "credential_lifecycle_required"
  | "read_back_unknown";

function toSummary(row: ApiKeyVersionRow): ApiKeyVersionSummary {
  return {
    id: row.id,
    credentialId: row.credential_id,
    credentialVersion: row.credential_version,
    organizationId: row.organization_id,
    workspaceId: row.workspace_id,
    credentialOwnerUserId: row.credential_owner_user_id,
    provider: row.provider,
    keyPurpose: row.key_purpose,
    contentScopeId: row.content_scope_id,
    encryptionEnvelopeVersion: row.encryption_envelope_version,
    status: row.status,
    localState: row.local_state,
    providerState: row.provider_state,
    keyFingerprintSha256: row.key_fingerprint_sha256,
    candidateExpiresAt: row.candidate_expires_at,
    validatedAt: row.validated_at,
    promotedAt: row.promoted_at,
    ciphertextNulledAt: row.ciphertext_nulled_at,
  };
}

function isExpired(iso: string | null): boolean {
  if (!iso) return false;
  const ts = Date.parse(iso);
  return Number.isNaN(ts) || ts <= Date.now();
}

function mapLifecycleSqlError(
  error: DbErrorLike | null,
): CredentialLifecycleErrorCode | null {
  if (!error) return null;
  if (error.code === "40001") return "competing_rotation";
  if (error.code === "42501") return "credential_owner_required";
  if (error.code === "P0002") return "not_found";
  if (error.code === "22023") {
    return error.message.includes("expired") ? "candidate_expired" : "invalid_state";
  }
  if (error.message.includes("expired")) return "candidate_expired";
  return null;
}

export function createOpencodeCredentialLifecycleService(deps: {
  db: OpencodeCredentialLifecycleDb;
}) {
  const { db } = deps;

  return {
    async mintCandidate(input: {
      organizationId: string;
      workspaceId: string;
      actorUserId: string;
      credentialId?: string | null;
      keyPurpose: ApiKeyVersionRow["key_purpose"];
      contentScopeId: string;
    }): Promise<
      | { ok: true; version: ApiKeyVersionSummary }
      | { ok: false; code: CredentialLifecycleErrorCode }
    > {
      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const digest = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        op: "mint_candidate",
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        credentialId: input.credentialId ?? null,
        keyPurpose: input.keyPurpose,
        contentScopeId: input.contentScopeId,
      });

      const { data, error } = await db.mintCandidate({
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        actorUserId: input.actorUserId,
        credentialId: input.credentialId ?? null,
        keyPurpose: input.keyPurpose,
        contentScopeId: input.contentScopeId,
        actorPseudonymHmac,
        payloadSha256: digest.sha256Hex,
      });

      if (error || !data) {
        const mapped = mapLifecycleSqlError(error);
        if (mapped) return { ok: false, code: mapped };
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "mint-candidate",
          message: "Failed to mint credential candidate",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      return { ok: true, version: toSummary(data) };
    },

    async storeValidatedCandidate(input: {
      apiKeyVersionId: string;
      actorUserId: string;
      encryptedKeyBase64: string;
      ivBase64: string;
      authTagBase64: string;
      keyFingerprintSha256: string;
    }): Promise<
      | { ok: true; version: ApiKeyVersionSummary }
      | { ok: false; code: CredentialLifecycleErrorCode }
    > {
      const existing = await db.readAuthoritativeVersion(input.apiKeyVersionId);
      if (existing.error) {
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "read-authoritative-version",
          message:
            "Failed to read authoritative credential version before storing candidate",
          extra: { code: existing.error.code ?? "unknown", caller: "store-candidate" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      if (!existing.data) {
        return { ok: false, code: "not_found" };
      }
      if (existing.data.credential_owner_user_id !== input.actorUserId) {
        return { ok: false, code: "credential_owner_required" };
      }
      if (existing.data.status !== "CANDIDATE_UNVALIDATED") {
        return { ok: false, code: "invalid_state" };
      }
      if (isExpired(existing.data.candidate_expires_at)) {
        const { error: expireError } = await db.expireStaleCandidates();
        if (expireError) {
          reportSilentFallback(null, {
            feature: "opencode-credential-lifecycle",
            op: "expire-stale-candidates",
            message: "Failed to expire stale credential candidates during store",
            extra: { code: expireError.code ?? "unknown", caller: "store-candidate" },
          });
        }
        return { ok: false, code: "candidate_expired" };
      }

      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const digest = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        op: "store_candidate",
        apiKeyVersionId: input.apiKeyVersionId,
        keyFingerprintSha256: input.keyFingerprintSha256,
      });

      const { data, error } = await db.storeCandidate({
        ...input,
        actorPseudonymHmac,
        payloadSha256: digest.sha256Hex,
      });
      if (error || !data) {
        const mapped = mapLifecycleSqlError(error);
        if (mapped) return { ok: false, code: mapped };
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "store-candidate",
          message: "Failed to store validated credential candidate",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      if (
        data.status === "EXPIRED_UNVALIDATED" ||
        data.status === "EXPIRED_INACTIVE"
      ) {
        return { ok: false, code: "candidate_expired" };
      }
      return { ok: true, version: toSummary(data) };
    },

    async promoteVersion(input: {
      apiKeyVersionId: string;
      expectedCredentialVersion: number;
      actorUserId: string;
    }): Promise<
      | { ok: true; version: ApiKeyVersionSummary }
      | { ok: false; code: CredentialLifecycleErrorCode }
    > {
      const existing = await db.readAuthoritativeVersion(input.apiKeyVersionId);
      if (existing.error) {
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "read-authoritative-version",
          message:
            "Failed to read authoritative credential version before promotion",
          extra: { code: existing.error.code ?? "unknown", caller: "promote-version" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      if (!existing.data) {
        return { ok: false, code: "not_found" };
      }
      if (existing.data.credential_owner_user_id !== input.actorUserId) {
        return { ok: false, code: "credential_owner_required" };
      }
      if (existing.data.status !== "STORED_INACTIVE") {
        return { ok: false, code: "invalid_state" };
      }
      if (isExpired(existing.data.candidate_expires_at)) {
        const { error: expireError } = await db.expireStaleCandidates();
        if (expireError) {
          reportSilentFallback(null, {
            feature: "opencode-credential-lifecycle",
            op: "expire-stale-candidates",
            message: "Failed to expire stale credential candidates during promotion",
            extra: { code: expireError.code ?? "unknown", caller: "promote-version" },
          });
        }
        return { ok: false, code: "candidate_expired" };
      }

      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const digest = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        op: "promote_version",
        apiKeyVersionId: input.apiKeyVersionId,
        expectedCredentialVersion: input.expectedCredentialVersion,
      });

      const { data, error } = await db.promoteVersion({
        apiKeyVersionId: input.apiKeyVersionId,
        expectedCredentialVersion: input.expectedCredentialVersion,
        actorUserId: input.actorUserId,
        actorPseudonymHmac,
        payloadSha256: digest.sha256Hex,
      });

      if (error || !data) {
        const mapped = mapLifecycleSqlError(error);
        if (mapped) return { ok: false, code: mapped };
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "promote-version",
          message: "Failed to promote credential candidate",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      if (
        data.status === "EXPIRED_UNVALIDATED" ||
        data.status === "EXPIRED_INACTIVE"
      ) {
        return { ok: false, code: "candidate_expired" };
      }
      return { ok: true, version: toSummary(data) };
    },

    async revokeOrDeleteLocal(input: {
      apiKeyVersionId: string;
      actorUserId: string;
      actorWorkspaceRole: "owner" | "member" | "unknown";
      mode: "revoke_local" | "delete_local";
    }): Promise<
      | { ok: true; readBack: ApiKeyVersionSummary }
      | { ok: false; code: CredentialLifecycleErrorCode }
    > {
      const existing = await db.readAuthoritativeVersion(input.apiKeyVersionId);
      if (existing.error) {
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "read-authoritative-version",
          message:
            "Failed to read authoritative credential version before local revocation",
          extra: {
            code: existing.error.code ?? "unknown",
            caller: "revoke-or-delete-local",
          },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      if (!existing.data) {
        return { ok: false, code: "not_found" };
      }

      const isCredentialOwner =
        existing.data.credential_owner_user_id === input.actorUserId;
      // CTO T44: a workspace owner who is not credential_owner_user_id may execute
      // workspace-level local disable containment (revoke_local), but deletion/rotation
      // remains restricted to the credential owner.
      if (
        !isCredentialOwner &&
        !(input.mode === "revoke_local" && input.actorWorkspaceRole === "owner")
      ) {
        return { ok: false, code: "credential_owner_required" };
      }

      const targetStatus =
        input.mode === "delete_local" ? "DELETED" : "REVOKED_LOCAL";
      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const digest = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        op: input.mode,
        apiKeyVersionId: input.apiKeyVersionId,
        targetStatus,
      });

      const { data, error } = await db.revokeVersion({
        apiKeyVersionId: input.apiKeyVersionId,
        actorUserId: input.actorUserId,
        targetStatus,
        actorPseudonymHmac,
        payloadSha256: digest.sha256Hex,
      });

      if (error || !data) {
        const mapped = mapLifecycleSqlError(error);
        if (mapped) return { ok: false, code: mapped };
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "revoke-or-delete-local",
          message: "Authoritative read-back failed after local revocation",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "read_back_unknown" };
      }

      return { ok: true, readBack: toSummary(data) };
    },

    /**
     * CTO T45 / ARCH-04: Automated server-side rollback of superseded ciphertext
     * is disabled while `credential_lifecycle` is excluded. Customers revert via
     * a fresh rotation (`N+2`).
     */
    requestAutomatedRollback(): {
      ok: false;
      code: "credential_lifecycle_required";
    } {
      return { ok: false, code: "credential_lifecycle_required" };
    },

    async readAuthoritative(apiKeyVersionId: string): Promise<
      | { ok: true; version: ApiKeyVersionSummary }
      | { ok: false; code: "not_found" | "read_back_unknown" }
    > {
      const { data, error } = await db.readAuthoritativeVersion(apiKeyVersionId);
      if (error) {
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "read-authoritative-version",
          message: "Failed to read authoritative credential version",
          extra: { code: error.code ?? "unknown", caller: "read-authoritative" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      if (!data) return { ok: false, code: "not_found" };
      return { ok: true, version: toSummary(data) };
    },

    async listWorkspaceVersions(workspaceId: string): Promise<
      | { readonly ok: true; readonly versions: readonly ApiKeyVersionSummary[] }
      | { readonly ok: false; readonly code: "read_back_unknown" }
    > {
      if (!db.listWorkspaceVersions) {
        return { ok: true, versions: [] };
      }
      const { data, error } = await db.listWorkspaceVersions(workspaceId);
      if (error || !data) {
        reportSilentFallback(null, {
          feature: "opencode-credential-lifecycle",
          op: "list-workspace-versions",
          message: "Failed to list workspace OpenCode credential versions",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "read_back_unknown" };
      }
      return { ok: true, versions: data.map(toSummary) };
    },
  };
}

function createSupabaseCredentialLifecycleDb(): OpencodeCredentialLifecycleDb {
  const service = createServiceClient();

  return {
    async mintCandidate(p) {
      const { data, error } = await service.rpc(
        "mint_opencode_credential_candidate",
        {
          p_organization_id: p.organizationId,
          p_workspace_id: p.workspaceId,
          p_actor_user_id: p.actorUserId,
          p_credential_id: p.credentialId,
          p_key_purpose: p.keyPurpose,
          p_content_scope_id: p.contentScopeId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return { data: (data as ApiKeyVersionRow | null) ?? null, error };
    },
    async storeCandidate(p) {
      const { data, error } = await service.rpc(
        "store_opencode_credential_candidate",
        {
          p_api_key_version_id: p.apiKeyVersionId,
          p_actor_user_id: p.actorUserId,
          p_encrypted_key: p.encryptedKeyBase64,
          p_iv: p.ivBase64,
          p_auth_tag: p.authTagBase64,
          p_key_fingerprint_sha256: p.keyFingerprintSha256,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return { data: (data as ApiKeyVersionRow | null) ?? null, error };
    },
    async promoteVersion(p) {
      const { data, error } = await service.rpc(
        "promote_opencode_credential_version",
        {
          p_api_key_version_id: p.apiKeyVersionId,
          p_expected_credential_version: p.expectedCredentialVersion,
          p_actor_user_id: p.actorUserId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return { data: (data as ApiKeyVersionRow | null) ?? null, error };
    },
    async revokeVersion(p) {
      const { data, error } = await service.rpc(
        "revoke_opencode_credential_version",
        {
          p_api_key_version_id: p.apiKeyVersionId,
          p_actor_user_id: p.actorUserId,
          p_target_status: p.targetStatus,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_payload_sha256: p.payloadSha256,
        },
      );
      return { data: (data as ApiKeyVersionRow | null) ?? null, error };
    },
    async readAuthoritativeVersion(apiKeyVersionId) {
      const { data, error } = await service
        .from("api_key_versions")
        .select(API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS)
        .eq("id", apiKeyVersionId)
        .maybeSingle();
      return { data: (data as ApiKeyVersionRow | null) ?? null, error };
    },
    async listWorkspaceVersions(workspaceId) {
      const { data, error } = await service
        .from("api_key_versions")
        .select(API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS)
        .eq("workspace_id", workspaceId)
        .order("created_at", { ascending: false });
      return {
        data: Array.isArray(data) ? (data as ApiKeyVersionRow[]) : null,
        error,
      };
    },
    async expireStaleCandidates() {
      const { data, error } = await service.rpc(
        "expire_opencode_credential_candidates",
      );
      return { data: typeof data === "number" ? data : null, error };
    },
  };
}

export function getDefaultOpencodeCredentialLifecycleService() {
  return createOpencodeCredentialLifecycleService({
    db: createSupabaseCredentialLifecycleDb(),
  });
}
