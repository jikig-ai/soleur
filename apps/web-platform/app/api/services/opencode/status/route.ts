import { NextResponse } from "next/server";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import type {
  OpencodeCustomerCapSummary,
  OpencodeCustomerCredentialVersion,
  OpencodeCustomerGrantSummary,
  OpencodeStatusApiResponse,
} from "@/lib/opencode-ui-types";
import {
  getDefaultCustomerAuthorizationService,
  readFreshWorkspaceMembershipRoleFromDb,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";
import { getDefaultOpencodeCapLedgerService } from "@/server/opencode-cap-ledger";
import { getDefaultOpencodeCredentialLifecycleService } from "@/server/opencode-credential-lifecycle";
import {
  getDefaultOpencodeOffboardingService,
  reportOpencodeOffboardingFallback,
  toCustomerOffboardingSummary,
} from "@/server/opencode-offboarding";
import { getDefaultOpencodeResidencyPolicyService } from "@/server/opencode-residency-policy";
import { buildOpencodeUiCopyProjection } from "@/server/opencode-ui-copy-projection";
import { SlidingWindowCounter, startPruneInterval } from "@/server/rate-limiter";
import { verifiedUserId } from "@/server/request-auth";

export const dynamic = "force-dynamic";

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const statusLimiter = new SlidingWindowCounter({
  windowMs: 60_000,
  maxRequests: 60,
});
startPruneInterval(statusLimiter);

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

function currentUtcYyyymm(now: Date = new Date()): string {
  const year = now.getUTCFullYear();
  const month = String(now.getUTCMonth() + 1).padStart(2, "0");
  return `${year}-${month}`;
}

export async function GET(request: Request) {
  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  if (!statusLimiter.isAllowed(actorUserId)) {
    return noStoreJson(
      { error: "Too many status requests. Please wait a moment.", code: "rate_limited" },
      429,
    );
  }

  const workspaceId = (request.headers.get("x-soleur-workspace-id") ?? "").trim();
  if (!UUID_RE.test(workspaceId)) {
    return noStoreJson(
      { error: "A valid workspace identifier header is required.", code: "invalid_workspace_id" },
      400,
    );
  }

  // Non-probing order: verify workspace membership strictly BEFORE org/flag/presence lookups.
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

  // Fail closed on presence RPC error: never silently coerce to 200 { hasAnyRows: false }.
  if (!presenceResult.ok) {
    reportOpencodeOffboardingFallback(
      "status-route-error",
      "Presence RPC failed on GET /api/services/opencode/status",
      workspaceId,
      presenceResult.code,
    );
    return noStoreJson(
      {
        error: "Status could not be confirmed.",
        code: "opencode_status_unavailable",
      },
      503,
    );
  }

  const presence = presenceResult.presence;

  // Dark zero-row short-circuit: 0 extra RPCs and 0 OpenRouter copy leakage.
  if (!rolloutEnabled && !presence.hasAnyRows) {
    const body: OpencodeStatusApiResponse = {
      rolloutEnabled: false,
      hasAnyRows: false,
      mode: "hidden",
      policyProjection: null,
      status: null,
    };
    return noStoreJson(body, 200);
  }

  const period = currentUtcYyyymm();
  const credentialService = getDefaultOpencodeCredentialLifecycleService();
  const authzService = getDefaultCustomerAuthorizationService();
  const capService = getDefaultOpencodeCapLedgerService();
  const residencyService = getDefaultOpencodeResidencyPolicyService();

  const [versionsRes, grantsRes, capRes, residencyPolicy, offboardingRes] =
    await Promise.all([
      credentialService.listWorkspaceVersions(workspaceId),
      authzService.listWorkspaceGrants(workspaceId),
      capService.loadCapStatus(workspaceId, period),
      residencyService.loadEffectiveResidencyPolicy(workspaceId),
      offboardingService.readState(workspaceId),
    ]);

  if (!versionsRes.ok || !grantsRes.ok || !offboardingRes.ok) {
    reportOpencodeOffboardingFallback(
      "status-route-error",
      "One or more STABLE status reads failed on GET /api/services/opencode/status",
      workspaceId,
      "partial_read_error",
    );
    return noStoreJson(
      {
        error: "Status could not be confirmed.",
        code: "opencode_status_unavailable",
      },
      503,
    );
  }

  const credentials: OpencodeCustomerCredentialVersion[] = versionsRes.versions.map(
    (v) => {
      const isCredentialOwner = v.credentialOwnerUserId === actorUserId;
      return {
        id: v.id,
        credentialId: v.credentialId,
        credentialVersion: v.credentialVersion,
        keyPurpose: v.keyPurpose,
        contentScopeId: v.contentScopeId,
        status: v.status,
        localState: v.localState,
        providerState: v.providerState,
        keyFingerprintPrefix: v.keyFingerprintSha256
          ? v.keyFingerprintSha256.slice(0, 8)
          : null,
        candidateExpiresAt: v.candidateExpiresAt,
        validatedAt: v.validatedAt,
        promotedAt: v.promotedAt,
        ciphertextNulledAt: v.ciphertextNulledAt,
        canDeleteLocal: isCredentialOwner,
        canRevokeLocal: isCredentialOwner || membership.role === "owner",
      };
    },
  );

  const grants: OpencodeCustomerGrantSummary[] = grantsRes.grants.map((g) => ({
    id: g.id,
    apiKeyVersionId: g.api_key_version_id,
    grantScope: g.grant_scope,
    contentScopeId: g.content_scope_id,
    status: g.status,
    expiresAt: g.expires_at,
    withdrawnAt: g.withdrawn_at,
    createdAt: g.created_at,
  }));

  const cap: OpencodeCustomerCapSummary = capRes.ok
    ? {
        billingPeriodYyyymm: capRes.status.billingPeriodYyyymm,
        monthlyCapMicroUsd: capRes.status.policy?.monthlyCapMicroUsd ?? null,
        cohortCeilingMicroUsd: capRes.status.policy?.cohortCeilingMicroUsd ?? null,
        effectiveExposureMicroUsd: capRes.status.effectiveExposureMicroUsd,
        settledActualMicroUsd: capRes.status.settledActualMicroUsd,
        aboveReservationMicroUsd: capRes.status.aboveReservationMicroUsd,
        headroomDeltaMicroUsd: capRes.status.headroomDeltaMicroUsd,
        overageAboveMonthlyCapMicroUsd: capRes.status.overageAboveMonthlyCapMicroUsd,
        periodReservedCount: capRes.status.periodReservedCount,
        periodDispatchedCount: capRes.status.periodDispatchedCount,
        periodUnknownExposureCount: capRes.status.periodUnknownExposureCount,
        crossPeriodUnsettledCount: capRes.status.crossPeriodUnsettledCount,
        crossPeriodUnknownExposureCount:
          capRes.status.crossPeriodUnknownExposureCount,
        statusUnavailable: false,
      }
    : {
        billingPeriodYyyymm: period,
        monthlyCapMicroUsd: null,
        cohortCeilingMicroUsd: null,
        effectiveExposureMicroUsd: 0,
        settledActualMicroUsd: 0,
        aboveReservationMicroUsd: 0,
        headroomDeltaMicroUsd: 0,
        overageAboveMonthlyCapMicroUsd: 0,
        periodReservedCount: 0,
        periodDispatchedCount: 0,
        periodUnknownExposureCount: 0,
        crossPeriodUnsettledCount: 0,
        crossPeriodUnknownExposureCount: 0,
        statusUnavailable: true,
      };

  const body: OpencodeStatusApiResponse = {
    rolloutEnabled,
    hasAnyRows: presence.hasAnyRows,
    mode: rolloutEnabled ? "full" : "safe_lifecycle_only",
    policyProjection: buildOpencodeUiCopyProjection(),
    status: {
      workspaceId,
      viewerRole: membership.role,
      checkedAtIso: new Date().toISOString(),
      presence,
      residency: {
        policyVersion: residencyPolicy.policyVersion,
        dataClass: residencyPolicy.dataClass,
        allowedRegion: residencyPolicy.allowedRegion,
        euEligible: residencyPolicy.euEligible,
      },
      credentials,
      grants,
      cap,
      offboarding: offboardingRes.state
        ? toCustomerOffboardingSummary(offboardingRes.state)
        : null,
    },
  };

  return noStoreJson(body, 200);
}
