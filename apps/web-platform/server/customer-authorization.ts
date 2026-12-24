import { createServiceClient } from "@/lib/supabase/service";
import { hashOpencodeCanonicalPayload } from "./opencode-canonicalization";
import { hashUserIdValue } from "./userid-pseudonymize";
import { reportSilentFallback } from "./observability";
import { unwrapSetofSingleRow } from "./opencode-offboarding";

/**
 * Closed set of 7 executable content-processing boundaries enforced by W42 / F18 / DS-01.
 */
export const OPENCODE_CONTENT_BOUNDARIES = Object.freeze([
  "content_read",
  "content_dispatch",
  "prompt_construction",
  "tool_execution",
  "persistence",
  "telemetry",
  "content_transmission",
] as const);

export type OpencodeContentBoundary =
  (typeof OPENCODE_CONTENT_BOUNDARIES)[number];

export type CustomerAuthorizationScope = "credential_validation" | "inference";

export type OpencodeContentScopeInput =
  | { readonly kind: "repository"; readonly repositoryFullName: string }
  | { readonly kind: "conversation"; readonly conversationId: string }
  | { readonly kind: "routine"; readonly routineId: string }
  | { readonly kind: "attachment"; readonly attachmentDigestSha256: string };

const REPO_SLUG_RE = /^[a-z0-9][a-z0-9-]{0,38}\/[a-z0-9._-]{1,100}$/;
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ROUTINE_ID_RE = /^[a-zA-Z0-9._-]{1,128}$/;
const SHA256_RE = /^[0-9a-f]{64}$/;

/**
 * Server-owned fail-closed derivation of `contentScopeId` (DS-04 / FR2).
 * Rejects empty, path-traversal, or ambiguous scope descriptors.
 */
export function deriveOpencodeContentScope(
  input: OpencodeContentScopeInput,
): { ok: true; contentScopeId: string } | { ok: false; code: "invalid_content_scope" } {
  if (typeof input !== "object" || input === null || Array.isArray(input)) {
    return { ok: false, code: "invalid_content_scope" };
  }
  switch (input.kind) {
    case "repository": {
      if (typeof input.repositoryFullName !== "string") {
        return { ok: false, code: "invalid_content_scope" };
      }
      const normalized = input.repositoryFullName.trim().toLowerCase();
      if (
        !REPO_SLUG_RE.test(normalized) ||
        normalized.includes("..") ||
        normalized.endsWith(".git")
      ) {
        return { ok: false, code: "invalid_content_scope" };
      }
      return { ok: true, contentScopeId: `scope:repo:${normalized}` };
    }
    case "conversation": {
      if (typeof input.conversationId !== "string") {
        return { ok: false, code: "invalid_content_scope" };
      }
      const id = input.conversationId.trim().toLowerCase();
      if (!UUID_RE.test(id)) {
        return { ok: false, code: "invalid_content_scope" };
      }
      return { ok: true, contentScopeId: `scope:conversation:${id}` };
    }
    case "routine": {
      if (typeof input.routineId !== "string") {
        return { ok: false, code: "invalid_content_scope" };
      }
      const id = input.routineId.trim();
      if (!ROUTINE_ID_RE.test(id) || id.includes("..")) {
        return { ok: false, code: "invalid_content_scope" };
      }
      return { ok: true, contentScopeId: `scope:routine:${id}` };
    }
    case "attachment": {
      if (typeof input.attachmentDigestSha256 !== "string") {
        return { ok: false, code: "invalid_content_scope" };
      }
      const sha = input.attachmentDigestSha256.trim().toLowerCase();
      if (!SHA256_RE.test(sha)) {
        return { ok: false, code: "invalid_content_scope" };
      }
      return { ok: true, contentScopeId: `scope:attachment:${sha}` };
    }
    default: {
      const _exhaustive: never = input;
      void _exhaustive;
      return { ok: false, code: "invalid_content_scope" };
    }
  }
}

export type FreshMembershipResult =
  | { readonly ok: true; readonly role: "owner" | "member" }
  | { readonly ok: false; readonly code: "MEMBERSHIP_UNKNOWN" };

export type FreshMembershipReader = (
  actorUserId: string,
  workspaceId: string,
) => Promise<FreshMembershipResult>;

export interface CustomerAuthorizationGrantRow {
  readonly id: string;
  readonly organization_id: string;
  readonly workspace_id: string;
  readonly actor_user_id: string | null;
  readonly actor_pseudonym_hmac: string;
  readonly api_key_version_id: string;
  readonly residency_policy_id: string | null;
  readonly credential_id: string;
  readonly credential_version: number;
  readonly encryption_envelope_version: number;
  readonly key_purpose: "byok_inference" | "credential_validation" | "managed_model1";
  readonly grant_scope: CustomerAuthorizationScope;
  readonly grant_version: number;
  readonly content_scope_id: string;
  readonly allowed_boundaries: readonly string[];
  readonly terms_version: string;
  readonly terms_digest_sha256: string;
  readonly idempotency_key: string;
  readonly payload_sha256: string;
  readonly status: "ACTIVE" | "WITHDRAWN" | "EXPIRED" | "CONSUMED";
  readonly expires_at: string;
  readonly withdrawn_at: string | null;
  readonly created_at: string;
}

export interface CustomerAuthorizationDb {
  issueGrant(params: {
    organizationId: string;
    workspaceId: string;
    actorUserId: string;
    actorPseudonymHmac: string;
    apiKeyVersionId: string;
    residencyPolicyId: string | null;
    grantScope: CustomerAuthorizationScope;
    contentScopeId: string;
    allowedBoundaries: readonly OpencodeContentBoundary[];
    termsVersion: string;
    termsDigestSha256: string;
    idempotencyKey: string;
    payloadSha256: string;
    eventSha256: string;
    expiresAtIso: string;
  }): Promise<{ data: CustomerAuthorizationGrantRow | null; error: { code?: string; message: string } | null }>;
  recordInferenceInstruction(params: {
    grantId: string;
    actorUserId: string;
    workspaceId: string;
    credentialId: string;
    credentialVersion: number;
    contentScopeId: string;
    actorPseudonymHmac: string;
    payloadSha256: string;
    eventSha256: string;
  }): Promise<{ data: { id: string } | null; error: { code?: string; message: string } | null }>;
  withdrawGrant(params: {
    grantId: string;
    actorUserId: string;
    actorPseudonymHmac: string;
    payloadSha256: string;
    eventSha256: string;
  }): Promise<{ data: CustomerAuthorizationGrantRow | null; error: { code?: string; message: string } | null }>;
  readGrant(workspaceId: string, grantId: string): Promise<{
    data: CustomerAuthorizationGrantRow | null;
    error: { code?: string; message: string } | null;
  }>;
  listWorkspaceGrants?(workspaceId: string): Promise<{
    data: readonly CustomerAuthorizationGrantRow[] | null;
    error: { code?: string; message: string } | null;
  }>;
}

export type AuthorizationRefusalCode =
  | "MEMBERSHIP_UNKNOWN"
  | "grant_not_found"
  | "grant_withdrawn"
  | "grant_expired"
  | "grant_scope_mismatch"
  | "grant_tuple_mismatch"
  | "terms_changed"
  | "boundary_not_authorized"
  | "authorization_error";

export function createCustomerAuthorizationService(deps: {
  db: CustomerAuthorizationDb;
  readFreshWorkspaceMembershipRole: FreshMembershipReader;
  currentTerms: { readonly version: string; readonly digestSha256: string };
}) {
  const { db, readFreshWorkspaceMembershipRole, currentTerms } = deps;

  return {
    readFreshMembershipRole: readFreshWorkspaceMembershipRole,

    async issueValidationGrant(input: {
      organizationId: string;
      workspaceId: string;
      actorUserId: string;
      apiKeyVersionId: string;
      residencyPolicyId: string | null;
      contentScopeId: string;
      idempotencyKey: string;
      ttlMs?: number;
    }) {
      const membership = await readFreshWorkspaceMembershipRole(
        input.actorUserId,
        input.workspaceId,
      );
      if (!membership.ok) {
        return { ok: false as const, code: "MEMBERSHIP_UNKNOWN" as const };
      }

      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const expiresAtIso = new Date(
        Date.now() + (input.ttlMs ?? 15 * 60 * 1000),
      ).toISOString();
      const allowedBoundaries: readonly OpencodeContentBoundary[] = [
        "persistence",
        "telemetry",
      ];

      const payload = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        actorPseudonymHmac,
        apiKeyVersionId: input.apiKeyVersionId,
        grantScope: "credential_validation",
        contentScopeId: input.contentScopeId,
        allowedBoundaries,
        termsVersion: currentTerms.version,
        termsDigestSha256: currentTerms.digestSha256,
        idempotencyKey: input.idempotencyKey,
      });
      const event = hashOpencodeCanonicalPayload("opencode.receipt.v1", {
        eventType: "GRANT_ISSUED",
        payloadSha256: payload.sha256Hex,
        actorPseudonymHmac,
      });

      const { data, error } = await db.issueGrant({
        organizationId: input.organizationId,
        workspaceId: input.workspaceId,
        actorUserId: input.actorUserId,
        actorPseudonymHmac,
        apiKeyVersionId: input.apiKeyVersionId,
        residencyPolicyId: input.residencyPolicyId,
        grantScope: "credential_validation",
        contentScopeId: input.contentScopeId,
        allowedBoundaries,
        termsVersion: currentTerms.version,
        termsDigestSha256: currentTerms.digestSha256,
        idempotencyKey: input.idempotencyKey,
        payloadSha256: payload.sha256Hex,
        eventSha256: event.sha256Hex,
        expiresAtIso,
      });
      if (error || !data) {
        reportSilentFallback(null, {
          feature: "customer-authorization",
          op: "issue-validation-grant",
          message: "Failed to issue customer validation authorization grant",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false as const, code: "authorization_error" as const };
      }
      return { ok: true as const, grant: data };
    },

    async recordInferenceInstruction(input: {
      grantId: string;
      actorUserId: string;
      workspaceId: string;
      credentialId: string;
      credentialVersion: number;
      contentScopeId: string;
    }) {
      const membership = await readFreshWorkspaceMembershipRole(
        input.actorUserId,
        input.workspaceId,
      );
      if (!membership.ok) {
        return { ok: false as const, code: "MEMBERSHIP_UNKNOWN" as const };
      }
      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const payload = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        op: "inference_instruction",
        grantId: input.grantId,
        workspaceId: input.workspaceId,
        credentialId: input.credentialId,
        credentialVersion: input.credentialVersion,
        contentScopeId: input.contentScopeId,
        termsVersion: currentTerms.version,
        termsDigestSha256: currentTerms.digestSha256,
      });
      const event = hashOpencodeCanonicalPayload("opencode.receipt.v1", {
        eventType: "INFERENCE_INSTRUCTION_RECORDED",
        payloadSha256: payload.sha256Hex,
        actorPseudonymHmac,
      });
      const { data, error } = await db.recordInferenceInstruction({
        grantId: input.grantId,
        actorUserId: input.actorUserId,
        workspaceId: input.workspaceId,
        credentialId: input.credentialId,
        credentialVersion: input.credentialVersion,
        contentScopeId: input.contentScopeId,
        actorPseudonymHmac,
        payloadSha256: payload.sha256Hex,
        eventSha256: event.sha256Hex,
      });
      if (error || !data) {
        reportSilentFallback(null, {
          feature: "customer-authorization",
          op: "record-inference-instruction",
          message: "Failed to record customer inference instruction",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false as const, code: "authorization_error" as const };
      }
      return { ok: true as const, receiptId: data.id };
    },

    async withdrawGrant(input: { grantId: string; actorUserId: string }) {
      const actorPseudonymHmac = hashUserIdValue(input.actorUserId);
      const payload = hashOpencodeCanonicalPayload("opencode.authorization.v1", {
        op: "withdraw_grant",
        grantId: input.grantId,
        actorPseudonymHmac,
      });
      const event = hashOpencodeCanonicalPayload("opencode.receipt.v1", {
        eventType: "GRANT_WITHDRAWN",
        payloadSha256: payload.sha256Hex,
        actorPseudonymHmac,
      });
      const { data, error } = await db.withdrawGrant({
        grantId: input.grantId,
        actorUserId: input.actorUserId,
        actorPseudonymHmac,
        payloadSha256: payload.sha256Hex,
        eventSha256: event.sha256Hex,
      });
      if (error || !data) {
        reportSilentFallback(null, {
          feature: "customer-authorization",
          op: "withdraw-grant",
          message: "Failed to withdraw customer authorization grant",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false as const, code: "authorization_error" as const };
      }
      return { ok: true as const, grant: data };
    },

    async assertCustomerAuthorization(input: {
      grantId: string;
      actorUserId: string;
      workspaceId: string;
      organizationId: string;
      requiredScope: CustomerAuthorizationScope;
      boundary: OpencodeContentBoundary;
      credentialId: string;
      credentialVersion: number;
      encryptionEnvelopeVersion: number;
      contentScopeId: string;
    }): Promise<
      | { ok: true; grant: CustomerAuthorizationGrantRow; role: "owner" | "member" }
      | { ok: false; code: AuthorizationRefusalCode }
    > {
      const membership = await readFreshWorkspaceMembershipRole(
        input.actorUserId,
        input.workspaceId,
      );
      if (!membership.ok) {
        return { ok: false, code: "MEMBERSHIP_UNKNOWN" };
      }

      const { data: grant, error } = await db.readGrant(
        input.workspaceId,
        input.grantId,
      );
      if (error) {
        reportSilentFallback(null, {
          feature: "customer-authorization",
          op: "read-grant",
          message: "Failed to read customer authorization grant",
          extra: { code: error.code ?? "unknown", boundary: input.boundary },
        });
        return { ok: false, code: "authorization_error" };
      }
      if (!grant) {
        return { ok: false, code: "grant_not_found" };
      }
      if (grant.status === "WITHDRAWN" || grant.withdrawn_at !== null) {
        return { ok: false, code: "grant_withdrawn" };
      }
      const expiresTs = Date.parse(grant.expires_at);
      if (
        grant.status !== "ACTIVE" ||
        Number.isNaN(expiresTs) ||
        expiresTs <= Date.now()
      ) {
        return { ok: false, code: "grant_expired" };
      }
      if (grant.grant_scope !== input.requiredScope) {
        return { ok: false, code: "grant_scope_mismatch" };
      }
      if (
        grant.actor_user_id !== input.actorUserId ||
        grant.organization_id !== input.organizationId ||
        grant.workspace_id !== input.workspaceId ||
        grant.credential_id !== input.credentialId ||
        grant.credential_version !== input.credentialVersion ||
        grant.encryption_envelope_version !== input.encryptionEnvelopeVersion ||
        grant.content_scope_id !== input.contentScopeId
      ) {
        return { ok: false, code: "grant_tuple_mismatch" };
      }
      if (
        grant.terms_version !== currentTerms.version ||
        grant.terms_digest_sha256 !== currentTerms.digestSha256
      ) {
        return { ok: false, code: "terms_changed" };
      }
      if (!grant.allowed_boundaries.includes(input.boundary)) {
        return { ok: false, code: "boundary_not_authorized" };
      }

      return { ok: true, grant, role: membership.role };
    },

    async listWorkspaceGrants(workspaceId: string): Promise<
      | { readonly ok: true; readonly grants: readonly CustomerAuthorizationGrantRow[] }
      | { readonly ok: false; readonly code: "authorization_error" }
    > {
      if (!db.listWorkspaceGrants) {
        return { ok: true, grants: [] };
      }
      const { data, error } = await db.listWorkspaceGrants(workspaceId);
      if (error || !data) {
        reportSilentFallback(null, {
          feature: "customer-authorization",
          op: "list-grants",
          message: "Failed to list workspace customer authorization grants",
          extra: { code: error?.code ?? "empty" },
        });
        return { ok: false, code: "authorization_error" };
      }
      return { ok: true, grants: data };
    },
  };
}

export async function readFreshWorkspaceMembershipRoleFromDb(
  actorUserId: string,
  workspaceId: string,
): Promise<FreshMembershipResult> {
  try {
    const service = createServiceClient();
    const { data, error } = await service
      .from("workspace_members")
      .select("role")
      .eq("workspace_id", workspaceId)
      .eq("user_id", actorUserId)
      .maybeSingle();
    if (error) {
      reportSilentFallback(null, {
        feature: "customer-authorization",
        op: "fresh-membership-db-error",
        message: "Database error during fresh workspace membership check",
        extra: { code: error.code ?? "unknown" },
      });
      return { ok: false, code: "MEMBERSHIP_UNKNOWN" };
    }
    if (!data) {
      return { ok: false, code: "MEMBERSHIP_UNKNOWN" };
    }
    const role = (data as { role?: unknown }).role;
    if (role === "owner" || role === "member") {
      return { ok: true, role };
    }
    return { ok: false, code: "MEMBERSHIP_UNKNOWN" };
  } catch {
    reportSilentFallback(null, {
      feature: "customer-authorization",
      op: "fresh-membership-db-error",
      message: "Unexpected exception during fresh workspace membership check",
      extra: { reason: "exception" },
    });
    return { ok: false, code: "MEMBERSHIP_UNKNOWN" };
  }
}

/**
 * Authoritative server-side lookup of `organization_id` from `public.workspaces`.
 * Callers must NEVER trust client-supplied `organizationId` for tenant scoping or flag checks.
 */
export async function resolveWorkspaceOrganizationIdFromDb(
  workspaceId: string,
): Promise<string | null> {
  if (!UUID_RE.test(workspaceId)) {
    return null;
  }
  try {
    const service = createServiceClient();
    const { data, error } = await service
      .from("workspaces")
      .select("organization_id")
      .eq("id", workspaceId)
      .maybeSingle();
    if (error) {
      reportSilentFallback(null, {
        feature: "customer-authorization",
        op: "resolve-workspace-org",
        message: "Database error resolving authoritative workspace organization_id",
        extra: { code: error.code ?? "unknown" },
      });
      return null;
    }
    const orgId = (data as { organization_id?: unknown } | null)?.organization_id;
    return typeof orgId === "string" && UUID_RE.test(orgId) ? orgId : null;
  } catch {
    reportSilentFallback(null, {
      feature: "customer-authorization",
      op: "resolve-workspace-org",
      message: "Unexpected exception resolving workspace organization_id",
      extra: { reason: "exception" },
    });
    return null;
  }
}

const DEFAULT_TERMS_VERSION = "byok-openrouter-draft-v1";
const DEFAULT_TERMS_DIGEST = hashOpencodeCanonicalPayload(
  "opencode.authorization.v1",
  { termsVersion: DEFAULT_TERMS_VERSION, flagState: "flag-off-pr-c" },
).sha256Hex;

function createSupabaseCustomerAuthorizationDb(): CustomerAuthorizationDb {
  const service = createServiceClient();
  return {
    async issueGrant(p) {
      const { data, error } = await service.rpc(
        "issue_customer_authorization_grant",
        {
          p_organization_id: p.organizationId,
          p_workspace_id: p.workspaceId,
          p_actor_user_id: p.actorUserId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_api_key_version_id: p.apiKeyVersionId,
          p_residency_policy_id: p.residencyPolicyId,
          p_grant_scope: p.grantScope,
          p_content_scope_id: p.contentScopeId,
          p_allowed_boundaries: p.allowedBoundaries,
          p_terms_version: p.termsVersion,
          p_terms_digest_sha256: p.termsDigestSha256,
          p_idempotency_key: p.idempotencyKey,
          p_payload_sha256: p.payloadSha256,
          p_event_sha256: p.eventSha256,
          p_expires_at: p.expiresAtIso,
        },
      );
      return { data: (data as CustomerAuthorizationGrantRow | null) ?? null, error };
    },
    async recordInferenceInstruction(p) {
      const { data, error } = await service.rpc(
        "record_customer_inference_instruction",
        {
          p_grant_id: p.grantId,
          p_actor_user_id: p.actorUserId,
          p_workspace_id: p.workspaceId,
          p_credential_id: p.credentialId,
          p_credential_version: p.credentialVersion,
          p_content_scope_id: p.contentScopeId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_payload_sha256: p.payloadSha256,
          p_event_sha256: p.eventSha256,
        },
      );
      return { data: (data as { id: string } | null) ?? null, error };
    },
    async withdrawGrant(p) {
      const { data, error } = await service.rpc(
        "withdraw_customer_authorization_grant",
        {
          p_grant_id: p.grantId,
          p_actor_user_id: p.actorUserId,
          p_actor_pseudonym_hmac: p.actorPseudonymHmac,
          p_payload_sha256: p.payloadSha256,
          p_event_sha256: p.eventSha256,
        },
      );
      return { data: (data as CustomerAuthorizationGrantRow | null) ?? null, error };
    },
    async readGrant(workspaceId: string, grantId: string) {
      const { data, error } = await service.rpc(
        "read_opencode_authorization_grants",
        { p_workspace_id: workspaceId, p_grant_id: grantId },
      );
      if (error) {
        return { data: null, error };
      }
      return {
        data: unwrapSetofSingleRow<CustomerAuthorizationGrantRow>(data),
        error: null,
      };
    },
    async listWorkspaceGrants(workspaceId: string) {
      const { data, error } = await service.rpc(
        "read_opencode_authorization_grants",
        { p_workspace_id: workspaceId, p_grant_id: null },
      );
      if (error) {
        return { data: null, error };
      }
      const rows = Array.isArray(data)
        ? (data as CustomerAuthorizationGrantRow[]).filter(
            (r) => typeof r === "object" && r !== null && typeof r.id === "string",
          )
        : [];
      return { data: rows, error: null };
    },
  };
}

export function getDefaultCustomerAuthorizationService() {
  return createCustomerAuthorizationService({
    db: createSupabaseCustomerAuthorizationDb(),
    readFreshWorkspaceMembershipRole: readFreshWorkspaceMembershipRoleFromDb,
    currentTerms: {
      version: DEFAULT_TERMS_VERSION,
      digestSha256: DEFAULT_TERMS_DIGEST,
    },
  });
}
