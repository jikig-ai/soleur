import { NextResponse } from "next/server";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import { verifiedUserId } from "@/server/request-auth";
import {
  deriveOpencodeContentScope,
  getDefaultCustomerAuthorizationService,
  resolveWorkspaceOrganizationIdFromDb,
  type OpencodeContentScopeInput,
} from "@/server/customer-authorization";
import { getDefaultOpencodeCredentialLifecycleService } from "@/server/opencode-credential-lifecycle";

export const dynamic = "force-dynamic";

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function parseContentScopeInput(
  raw: Record<string, unknown>,
): OpencodeContentScopeInput | null {
  switch (raw.kind) {
    case "repository":
      return typeof raw.repositoryFullName === "string"
        ? { kind: "repository", repositoryFullName: raw.repositoryFullName }
        : null;
    case "conversation":
      return typeof raw.conversationId === "string"
        ? { kind: "conversation", conversationId: raw.conversationId }
        : null;
    case "routine":
      return typeof raw.routineId === "string"
        ? { kind: "routine", routineId: raw.routineId }
        : null;
    case "attachment":
      return typeof raw.attachmentDigestSha256 === "string"
        ? { kind: "attachment", attachmentDigestSha256: raw.attachmentDigestSha256 }
        : null;
    default:
      return null;
  }
}

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) return rejectCsrf("api/services/candidates", origin);

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const rawBody: unknown = await request.json().catch(() => null);
  if (!isPlainObject(rawBody)) {
    return noStoreJson({ error: "Invalid request payload" }, 400);
  }
  const body = rawBody;

  // FR2 / ARCH-03: Candidate mint NEVER accepts raw keys or client-authoritative version/tenant fields.
  if (
    "token" in body ||
    "rawKey" in body ||
    "apiKey" in body ||
    "credentialVersion" in body ||
    "encryptionEnvelopeVersion" in body
  ) {
    return noStoreJson(
      {
        error:
          "Candidate mint accepts no raw credential material or client-supplied version fields",
        code: "invalid_candidate_mint_payload",
      },
      400,
    );
  }

  if (body.provider !== "openrouter") {
    return noStoreJson({ error: "Unsupported candidate provider" }, 400);
  }

  const workspaceId =
    typeof body.workspaceId === "string" ? body.workspaceId : "";
  const credentialId =
    typeof body.credentialId === "string" ? body.credentialId : null;
  const idempotencyKey =
    typeof body.idempotencyKey === "string" ? body.idempotencyKey : "";
  const rawScope = body.scope;

  if (!workspaceId || !idempotencyKey || !isPlainObject(rawScope)) {
    return noStoreJson({ error: "Missing required candidate scope fields" }, 400);
  }

  // Verify workspace membership BEFORE org/flag lookup so non-members cannot
  // probe foreign workspace existence or rollout state.
  const authz = getDefaultCustomerAuthorizationService();
  const membership = await authz.readFreshMembershipRole(
    actorUserId,
    workspaceId,
  );
  if (!membership.ok) {
    return noStoreJson(
      { error: "Workspace membership could not be verified", code: membership.code },
      403,
    );
  }

  // Derive authoritative organizationId server-side and enforce org-scoped flag-off gate.
  const organizationId = await resolveWorkspaceOrganizationIdFromDb(workspaceId);
  if (!organizationId || !(await isOpencodeOpenRouterByokEnabled(organizationId))) {
    return noStoreJson(
      {
        error: "OpenRouter hosted OpenCode onboarding is not enabled",
        code: "provider_rollout_hidden",
      },
      403,
    );
  }

  const parsedScope = parseContentScopeInput(rawScope);
  const scope = parsedScope
    ? deriveOpencodeContentScope(parsedScope)
    : ({ ok: false, code: "invalid_content_scope" } as const);
  if (!scope.ok) {
    return noStoreJson({ error: "Invalid content scope", code: scope.code }, 400);
  }

  const lifecycle = getDefaultOpencodeCredentialLifecycleService();
  const minted = await lifecycle.mintCandidate({
    organizationId,
    workspaceId,
    actorUserId,
    credentialId,
    keyPurpose: "byok_inference",
    contentScopeId: scope.contentScopeId,
  });
  if (!minted.ok) {
    return noStoreJson({ error: "Candidate mint failed", code: minted.code }, 409);
  }

  const grantRes = await authz.issueValidationGrant({
    organizationId,
    workspaceId,
    actorUserId,
    apiKeyVersionId: minted.version.id,
    residencyPolicyId: null,
    contentScopeId: scope.contentScopeId,
    idempotencyKey,
  });
  if (!grantRes.ok) {
    return noStoreJson(
      { error: "Validation grant issuance failed", code: grantRes.code },
      403,
    );
  }

  return noStoreJson(
    {
      apiKeyVersionId: minted.version.id,
      credentialId: minted.version.credentialId,
      credentialVersion: minted.version.credentialVersion,
      encryptionEnvelopeVersion: minted.version.encryptionEnvelopeVersion,
      contentScopeId: minted.version.contentScopeId,
      status: minted.version.status,
      validationGrantId: grantRes.grant.id,
      validationGrantExpiresAt: grantRes.grant.expires_at,
    },
    201,
  );
}
