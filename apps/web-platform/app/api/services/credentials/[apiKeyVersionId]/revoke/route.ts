import { NextResponse } from "next/server";
import { z } from "zod";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import type { OpencodeRevokeApiResponse } from "@/lib/opencode-ui-types";
import {
  readFreshWorkspaceMembershipRoleFromDb,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";
import { getDefaultOpencodeCredentialLifecycleService } from "@/server/opencode-credential-lifecycle";
import {
  assertSafeLifecycleAllowed,
  getDefaultOpencodeOffboardingService,
  reportOpencodeOffboardingFallback,
} from "@/server/opencode-offboarding";
import { SlidingWindowCounter, startPruneInterval } from "@/server/rate-limiter";
import { verifiedUserId } from "@/server/request-auth";

export const dynamic = "force-dynamic";

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const revokeBodySchema = z.strictObject({
  workspaceId: z.uuid(),
  mode: z.enum(["revoke_local", "delete_local"]),
});

const revokeLimiter = new SlidingWindowCounter({
  windowMs: 60_000,
  maxRequests: 20,
});
startPruneInterval(revokeLimiter);

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function POST(
  request: Request,
  context: { params: Promise<{ apiKeyVersionId: string }> },
) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) {
    return rejectCsrf("api/services/credentials/[apiKeyVersionId]/revoke", origin);
  }

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  if (!revokeLimiter.isAllowed(actorUserId)) {
    return noStoreJson(
      { error: "Too many revocation requests. Please wait a moment.", code: "rate_limited" },
      429,
    );
  }

  const { apiKeyVersionId } = await context.params;
  if (!UUID_RE.test(apiKeyVersionId)) {
    return noStoreJson(
      { error: "Invalid credential version identifier.", code: "invalid_credential_version_id" },
      400,
    );
  }

  const rawBody: unknown = await request.json().catch(() => null);
  const parsed = revokeBodySchema.safeParse(rawBody);
  if (!parsed.success) {
    return noStoreJson(
      { error: "Invalid revocation request payload.", code: "invalid_revoke_payload" },
      400,
    );
  }
  const { workspaceId, mode } = parsed.data;

  // Non-probing order: verify workspace membership BEFORE org/flag/presence lookups.
  const membership = await readFreshWorkspaceMembershipRoleFromDb(
    actorUserId,
    workspaceId,
  );
  if (!membership.ok) {
    return noStoreJson(
      { error: "Workspace membership could not be verified.", code: membership.code },
      403,
    );
  }

  const organizationId = await resolveWorkspaceOrganizationIdFromDb(workspaceId);
  if (!organizationId) {
    return noStoreJson(
      { error: "Workspace organization could not be resolved.", code: "forbidden" },
      403,
    );
  }

  const offboardingService = getDefaultOpencodeOffboardingService();
  const [rolloutEnabled, presenceResult] = await Promise.all([
    isOpencodeOpenRouterByokEnabled(organizationId),
    offboardingService.readPresence(workspaceId),
  ]);

  if (!rolloutEnabled && !presenceResult.ok) {
    reportOpencodeOffboardingFallback(
      "status-route-error",
      "Presence RPC failed on POST /api/services/credentials/[apiKeyVersionId]/revoke",
      workspaceId,
      presenceResult.code,
    );
    return noStoreJson(
      { error: "Status could not be confirmed.", code: "opencode_status_unavailable" },
      503,
    );
  }

  const gate = assertSafeLifecycleAllowed({
    rolloutEnabled,
    presence: presenceResult.ok
      ? presenceResult.presence
      : {
          hasAnyRows: false,
          hasCredentialVersions: false,
          hasLeases: false,
          hasResidencyPolicies: false,
          hasAuthorizationGrants: false,
          hasBudgetPolicies: false,
          hasCapReservations: false,
          hasUsageEvents: false,
          hasOffboardingState: false,
        },
  });
  if (!gate.allowed) {
    return noStoreJson(
      {
        error: "OpenRouter BYOK execution is not enabled for this workspace.",
        code: gate.code,
      },
      403,
    );
  }

  // Tenant-pin check BEFORE calling revokeOrDeleteLocal so cross-workspace IDOR fails 404.
  const credentialService = getDefaultOpencodeCredentialLifecycleService();
  const authoritative = await credentialService.readAuthoritative(apiKeyVersionId);
  if (!authoritative.ok) {
    if (authoritative.code === "not_found") {
      return noStoreJson(
        { error: "Credential version not found.", code: "not_found" },
        404,
      );
    }
    return noStoreJson(
      { error: "Credential status could not be confirmed.", code: authoritative.code },
      503,
    );
  }
  if (
    authoritative.version.workspaceId !== workspaceId ||
    authoritative.version.organizationId !== organizationId
  ) {
    return noStoreJson(
      { error: "Credential version not found.", code: "not_found" },
      404,
    );
  }

  const revoked = await credentialService.revokeOrDeleteLocal({
    apiKeyVersionId,
    actorUserId,
    actorWorkspaceRole: membership.role,
    mode,
  });
  if (!revoked.ok) {
    const status =
      revoked.code === "credential_owner_required"
        ? 403
        : revoked.code === "not_found"
          ? 404
          : revoked.code === "invalid_state"
            ? 409
            : 503;
    return noStoreJson(
      { error: "Local credential revocation did not complete.", code: revoked.code },
      status,
    );
  }

  const body: OpencodeRevokeApiResponse = {
    apiKeyVersionId: revoked.readBack.id,
    status: revoked.readBack.status,
    localState: revoked.readBack.localState,
    providerState: "unknown",
    ciphertextNulledAt: revoked.readBack.ciphertextNulledAt,
    providerRevocationWindowSeconds: 300,
  };
  return noStoreJson(body, 200);
}
