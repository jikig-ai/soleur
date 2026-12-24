import { NextResponse } from "next/server";
import { z } from "zod";
import { validateOrigin, rejectCsrf } from "@/lib/auth/validate-origin";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import type { OpencodeOffboardApiResponse } from "@/lib/opencode-ui-types";
import {
  getDefaultCustomerAuthorizationService,
  readFreshWorkspaceMembershipRoleFromDb,
  resolveWorkspaceOrganizationIdFromDb,
} from "@/server/customer-authorization";
import { getDefaultOpencodeCapLedgerService } from "@/server/opencode-cap-ledger";
import {
  getDefaultOpencodeCredentialLifecycleService,
  type ApiKeyVersionStatus,
} from "@/server/opencode-credential-lifecycle";
import {
  assertSafeLifecycleAllowed,
  EMPTY_OPENCODE_WORKSPACE_PRESENCE,
  getDefaultOpencodeOffboardingService,
  reportOpencodeOffboardingFallback,
  toCustomerOffboardingSummary,
  type OpencodeLayerState,
  type OpencodeOffboardingEventType,
} from "@/server/opencode-offboarding";
import { SlidingWindowCounter, startPruneInterval } from "@/server/rate-limiter";
import { verifiedUserId } from "@/server/request-auth";

export const dynamic = "force-dynamic";

const offboardBodySchema = z.strictObject({
  workspaceId: z.uuid(),
  action: z.enum([
    "start",
    "confirm_provider_revoked",
    "report_provider_failed",
    "recheck",
  ]),
});

const LIVE_VERSION_STATUSES = new Set<ApiKeyVersionStatus>([
  "CANDIDATE_UNVALIDATED",
  "STORED_INACTIVE",
  "ACTIVE",
]);

const offboardLimiter = new SlidingWindowCounter({
  windowMs: 60_000,
  maxRequests: 15,
});
startPruneInterval(offboardLimiter);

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

export async function POST(request: Request) {
  const { valid: originValid, origin } = validateOrigin(request);
  if (!originValid) {
    return rejectCsrf("api/services/opencode/offboard", origin);
  }

  const actorUserId = await verifiedUserId(request);
  if (!actorUserId) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  if (!offboardLimiter.isAllowed(actorUserId)) {
    return noStoreJson(
      { error: "Too many offboarding requests. Please wait a moment.", code: "rate_limited" },
      429,
    );
  }

  const rawBody: unknown = await request.json().catch(() => null);
  const parsed = offboardBodySchema.safeParse(rawBody);
  if (!parsed.success) {
    return noStoreJson(
      { error: "Invalid offboarding request payload.", code: "invalid_offboard_payload" },
      400,
    );
  }
  const { workspaceId, action } = parsed.data;

  // Non-probing order: verify workspace membership & owner role BEFORE org/flag/presence lookups.
  const membership = await readFreshWorkspaceMembershipRoleFromDb(
    actorUserId,
    workspaceId,
  );
  if (!membership.ok || membership.role !== "owner") {
    return noStoreJson(
      {
        error: "Workspace owner permissions are required for offboarding.",
        code: membership.ok ? "forbidden" : membership.code,
      },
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
      "Presence RPC failed on POST /api/services/opencode/offboard",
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
      : EMPTY_OPENCODE_WORKSPACE_PRESENCE,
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

  const credentialService = getDefaultOpencodeCredentialLifecycleService();
  const authzService = getDefaultCustomerAuthorizationService();
  const capService = getDefaultOpencodeCapLedgerService();

  const [existingRes, versionsRes, grantsRes, capRes] = await Promise.all([
    offboardingService.readState(workspaceId),
    credentialService.listWorkspaceVersions(workspaceId),
    authzService.listWorkspaceGrants(workspaceId),
    capService.loadCapStatus(workspaceId, currentUtcYyyymm()),
  ]);

  if (!existingRes.ok || !versionsRes.ok || !grantsRes.ok) {
    reportOpencodeOffboardingFallback(
      "status-route-error",
      "Failed to read live state before offboarding transition",
      workspaceId,
      "pre_offboard_read_failed",
    );
    return noStoreJson(
      { error: "Offboarding status could not be confirmed.", code: "opencode_status_unavailable" },
      503,
    );
  }

  const existing = existingRes.state;
  const liveVersions = versionsRes.versions.filter((v) =>
    LIVE_VERSION_STATUSES.has(v.status),
  );
  const activeGrants = grantsRes.grants.filter((g) => g.status === "ACTIVE");

  let localVersionsRevokedCount = 0;
  let grantsWithdrawnCount = 0;
  let layer1LocalState: OpencodeLayerState;

  if (action === "start") {
    let failures = 0;
    for (const version of liveVersions) {
      const revoked = await credentialService.revokeOrDeleteLocal({
        apiKeyVersionId: version.id,
        actorUserId,
        actorWorkspaceRole: "owner",
        mode: "revoke_local",
      });
      if (revoked.ok) {
        localVersionsRevokedCount += 1;
      } else {
        failures += 1;
      }
    }
    for (const grant of activeGrants) {
      const withdrawn = await authzService.withdrawGrant({
        grantId: grant.id,
        actorUserId,
      });
      if (withdrawn.ok) {
        grantsWithdrawnCount += 1;
      } else {
        failures += 1;
      }
    }
    if (failures === 0) {
      layer1LocalState = "confirmed";
    } else if (localVersionsRevokedCount > 0 || grantsWithdrawnCount > 0) {
      layer1LocalState = "partial";
    } else {
      layer1LocalState = "failed";
    }
  } else {
    if (liveVersions.length === 0 && activeGrants.length === 0) {
      layer1LocalState = "confirmed";
    } else if (
      existing?.layer1_local_state === "partial" ||
      existing?.layer1_local_state === "failed"
    ) {
      layer1LocalState = existing.layer1_local_state;
    } else {
      // Never preserve stale 'confirmed' when live credentials or ACTIVE grants exist.
      layer1LocalState = "pending";
    }
  }

  let layer2ProviderState: OpencodeLayerState;
  let providerRevocationTargetAt = existing?.provider_revocation_target_at ?? null;
  let providerRevocationConfirmedAt =
    existing?.provider_revocation_confirmed_at ?? null;
  let eventType: OpencodeOffboardingEventType;

  if (action === "start") {
    layer2ProviderState =
      existing?.layer2_provider_state === "confirmed" ? "confirmed" : "pending";
    if (!providerRevocationTargetAt) {
      providerRevocationTargetAt = new Date(Date.now() + 300_000).toISOString();
    }
    eventType = "OFFBOARDING_REQUESTED";
  } else if (action === "confirm_provider_revoked") {
    layer2ProviderState = "confirmed";
    providerRevocationConfirmedAt = new Date().toISOString();
    eventType = "PROVIDER_CHECKPOINT_RECORDED";
  } else if (action === "report_provider_failed") {
    layer2ProviderState = "failed";
    providerRevocationConfirmedAt = null;
    eventType = "PROVIDER_REVOCATION_FAILED";
  } else {
    layer2ProviderState = existing?.layer2_provider_state ?? "pending";
    eventType = "SETTLEMENT_CHECKED";
  }

  // Layer 3: cross-period cap settlement & unknown-exposure check.
  let layer3SettlementState: OpencodeLayerState;
  if (!capRes.ok) {
    layer3SettlementState = "unknown";
  } else if (
    capRes.status.crossPeriodUnknownExposureCount > 0 ||
    capRes.status.periodUnknownExposureCount > 0
  ) {
    layer3SettlementState = "unknown";
  } else if (
    capRes.status.crossPeriodUnsettledCount > 0 ||
    capRes.status.periodReservedCount > 0 ||
    capRes.status.periodDispatchedCount > 0
  ) {
    layer3SettlementState = "pending";
  } else {
    layer3SettlementState = "confirmed";
  }

  // Layer 4: continuing statutory/backup retention + CLO Art. 17(3)(e) legal hold guard.
  const legalHoldActive = existing?.legal_hold_active ?? false;
  const layer4RetentionState: OpencodeLayerState = legalHoldActive
    ? "pending"
    : "confirmed";

  const saved = await offboardingService.recordOffboardingTransition({
    organizationId,
    workspaceId,
    actorUserId,
    eventType,
    layer1LocalState,
    layer2ProviderState,
    layer3SettlementState,
    layer4RetentionState,
    legalHoldActive,
    providerRevocationTargetAt,
    providerRevocationConfirmedAt,
  });

  if (!saved.ok) {
    const status = saved.code === "forbidden" ? 403 : 503;
    return noStoreJson(
      { error: "Offboarding status could not be saved.", code: saved.code },
      status,
    );
  }

  const body: OpencodeOffboardApiResponse = {
    offboarding: toCustomerOffboardingSummary(saved.state),
    localVersionsRevokedCount,
    grantsWithdrawnCount,
    layer1LocalState,
  };
  return noStoreJson(body, 200);
}
