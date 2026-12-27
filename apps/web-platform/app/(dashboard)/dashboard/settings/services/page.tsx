import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { isOpencodeOpenRouterByokEnabled } from "@/lib/feature-flags/server";
import type {
  OpencodeCustomerCapSummary,
  OpencodeCustomerCredentialVersion,
  OpencodeCustomerGrantSummary,
  OpencodeUiCopyProjection,
  OpencodeWorkspaceStatusPayload,
} from "@/lib/opencode-ui-types";
import { ConnectedServicesContent } from "@/components/settings/connected-services-content";
import { OpencodeByokSettingsSection } from "@/components/settings/opencode/opencode-byok-settings-section";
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
import { resolveCurrentWorkspaceId } from "@/server/workspace-resolver";

function currentUtcYyyymm(now: Date = new Date()): string {
  const year = now.getUTCFullYear();
  const month = String(now.getUTCMonth() + 1).padStart(2, "0");
  return `${year}-${month}`;
}

async function loadDarkGatedOpencodeSection(
  userId: string,
  supabase: Awaited<ReturnType<typeof createClient>>,
): Promise<{
  mode: "full" | "safe_lifecycle_only";
  workspaceId: string;
  initialStatus: OpencodeWorkspaceStatusPayload;
  policyProjection: OpencodeUiCopyProjection;
} | null> {
  try {
    const workspaceId = await resolveCurrentWorkspaceId(userId, supabase);
    if (!workspaceId) return null;

    const [membership, organizationId] = await Promise.all([
      readFreshWorkspaceMembershipRoleFromDb(userId, workspaceId),
      resolveWorkspaceOrganizationIdFromDb(workspaceId),
    ]);
    if (!membership.ok || !organizationId) return null;

    const offboardingService = getDefaultOpencodeOffboardingService();
    const [rolloutEnabled, presenceRes] = await Promise.all([
      isOpencodeOpenRouterByokEnabled(organizationId),
      offboardingService.readPresence(workspaceId),
    ]);

    if (!presenceRes.ok) {
      reportOpencodeOffboardingFallback(
        "ssr-gate-fallback",
        "Presence RPC failed on Connected Services SSR; hiding OpenRouter section fail-closed",
        workspaceId,
        presenceRes.code,
      );
      return null;
    }

    // Dark-at-merge zero-row gate: emit ZERO OpenRouter DOM and 0 extra RPCs.
    if (!rolloutEnabled && !presenceRes.presence.hasAnyRows) {
      return null;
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
        "ssr-gate-fallback",
        "One or more STABLE reads failed on Connected Services SSR; hiding OpenRouter section fail-closed",
        workspaceId,
        "partial_read_error",
      );
      return null;
    }

    const credentials: OpencodeCustomerCredentialVersion[] =
      versionsRes.versions.map((v) => {
        const isCredentialOwner = v.credentialOwnerUserId === userId;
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
      });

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
          cohortCeilingMicroUsd:
            capRes.status.policy?.cohortCeilingMicroUsd ?? null,
          effectiveExposureMicroUsd: capRes.status.effectiveExposureMicroUsd,
          settledActualMicroUsd: capRes.status.settledActualMicroUsd,
          aboveReservationMicroUsd: capRes.status.aboveReservationMicroUsd,
          headroomDeltaMicroUsd: capRes.status.headroomDeltaMicroUsd,
          overageAboveMonthlyCapMicroUsd:
            capRes.status.overageAboveMonthlyCapMicroUsd,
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

    return {
      mode: rolloutEnabled ? "full" : "safe_lifecycle_only",
      workspaceId,
      policyProjection: buildOpencodeUiCopyProjection(),
      initialStatus: {
        workspaceId,
        viewerRole: membership.role,
        checkedAtIso: new Date().toISOString(),
        presence: presenceRes.presence,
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
  } catch {
    reportOpencodeOffboardingFallback(
      "ssr-gate-fallback",
      "Unexpected error during Connected Services OpenRouter SSR gate; preserving 13 baseline cards",
    );
    return null;
  }
}

export default async function ConnectedServicesPage() {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    redirect("/login");
  }

  // Stage 1: fetch baseline connected services + dark-gated OpenRouter BYOK check in parallel.
  const [{ data }, opencodeSection] = await Promise.all([
    supabase
      .from("api_keys")
      .select("provider, is_valid, validated_at, updated_at")
      .eq("user_id", user.id),
    loadDarkGatedOpencodeSection(user.id, supabase),
  ]);

  return (
    <div className="space-y-10">
      <ConnectedServicesContent initialServices={data ?? []} />
      {opencodeSection && (
        <OpencodeByokSettingsSection
          mode={opencodeSection.mode}
          workspaceId={opencodeSection.workspaceId}
          initialStatus={opencodeSection.initialStatus}
          policyProjection={opencodeSection.policyProjection}
        />
      )}
    </div>
  );
}
