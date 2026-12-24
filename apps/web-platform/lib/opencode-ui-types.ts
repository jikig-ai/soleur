import type {
  ApiKeyVersionStatus,
  LocalLifecycleState,
  ProviderLifecycleState,
} from "@/server/opencode-credential-lifecycle";
import type {
  OpencodeLayerState,
  OpencodeOffboardingCustomerSummary,
  OpencodeWorkspacePresence,
} from "@/server/opencode-offboarding";
export type { OpencodeOffboardingCustomerSummary };
import type {
  OpencodeAllowedRegion,
  OpencodeResidencyDataClass,
} from "@/server/opencode-residency-policy";

export type OpencodeSettingsMode = "hidden" | "safe_lifecycle_only" | "full";
export type OpencodeViewerRole = "owner" | "member";

export interface OpencodeCustomerCredentialVersion {
  readonly id: string;
  readonly credentialId: string;
  readonly credentialVersion: number;
  readonly keyPurpose: "byok_inference" | "credential_validation" | "managed_model1";
  readonly contentScopeId: string;
  readonly status: ApiKeyVersionStatus;
  readonly localState: LocalLifecycleState;
  readonly providerState: ProviderLifecycleState;
  readonly keyFingerprintPrefix: string | null;
  readonly candidateExpiresAt: string | null;
  readonly validatedAt: string | null;
  readonly promotedAt: string | null;
  readonly ciphertextNulledAt: string | null;
  readonly canRevokeLocal: boolean;
  readonly canDeleteLocal: boolean;
}

export interface OpencodeCustomerGrantSummary {
  readonly id: string;
  readonly apiKeyVersionId: string;
  readonly grantScope: "credential_validation" | "inference";
  readonly contentScopeId: string;
  readonly status: "ACTIVE" | "WITHDRAWN" | "EXPIRED" | "CONSUMED";
  readonly expiresAt: string;
  readonly withdrawnAt: string | null;
  readonly createdAt: string;
}

export interface OpencodeCustomerCapSummary {
  readonly billingPeriodYyyymm: string;
  readonly monthlyCapMicroUsd: number | null;
  readonly cohortCeilingMicroUsd: number | null;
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
  readonly statusUnavailable: boolean;
}

export interface OpencodeCustomerResidencySummary {
  readonly policyVersion: number;
  readonly dataClass: OpencodeResidencyDataClass;
  readonly allowedRegion: OpencodeAllowedRegion;
  readonly euEligible: boolean;
}

export interface OpencodeUiCopyProjection {
  readonly offeringNames: {
    readonly byok: string;
    readonly managed: string;
  };
  readonly modelId: string;
  readonly registerCellState: string;
  readonly egressHosts: readonly string[];
  readonly verifiedProviderPin: string;
  readonly outboxLimitMiB: number;
  readonly providerRevocationWindowSeconds: number;
  readonly backupRetention: {
    readonly supabaseDays: number;
    readonly hetznerBackups: number;
    readonly summary: string;
  };
  readonly auditRetention: {
    readonly byokPseudonymizedYears: number;
    readonly managedBillingYears: number;
    readonly layer4Summary: string;
  };
  readonly routeBindingSummary: string;
  readonly capStopPhrase: string;
  readonly capAccountingLabels: {
    readonly actual: string;
    readonly aboveReservation: string;
    readonly headroomDelta: string;
    readonly overageRule: string;
    readonly unavailableLabel: string;
  };
  readonly managedComingLaterNotice: string;
  readonly supportNotice: {
    readonly hoursLabel: string;
    readonly cohortWindowDays: number;
    readonly email: string;
    readonly incidentStatusUrl: string | null;
    readonly nonSlaDisclaimer: string;
  };
  readonly legalHoldContact: {
    readonly email: string;
    readonly attribution: string;
    readonly pauseExplanation: string;
  };
  readonly connectDisclosures: {
    readonly layer1Notices: readonly string[];
    readonly layer2Details: readonly string[];
    readonly step2Checkboxes: readonly {
      readonly id: string;
      readonly label: string;
    }[];
  };
}

export interface OpencodeWorkspaceStatusPayload {
  readonly workspaceId: string;
  readonly viewerRole: OpencodeViewerRole;
  readonly checkedAtIso: string;
  readonly presence: OpencodeWorkspacePresence;
  readonly residency: OpencodeCustomerResidencySummary;
  readonly credentials: readonly OpencodeCustomerCredentialVersion[];
  readonly grants: readonly OpencodeCustomerGrantSummary[];
  readonly cap: OpencodeCustomerCapSummary;
  readonly offboarding: OpencodeOffboardingCustomerSummary | null;
}

export type OpencodeStatusApiResponse =
  | {
      readonly rolloutEnabled: false;
      readonly hasAnyRows: false;
      readonly mode: "hidden";
      readonly policyProjection: null;
      readonly status: null;
    }
  | {
      readonly rolloutEnabled: boolean;
      readonly hasAnyRows: boolean;
      readonly mode: "safe_lifecycle_only" | "full";
      readonly policyProjection: OpencodeUiCopyProjection;
      readonly status: OpencodeWorkspaceStatusPayload;
    };

export interface OpencodeRevokeApiResponse {
  readonly apiKeyVersionId: string;
  readonly status: ApiKeyVersionStatus;
  readonly localState: LocalLifecycleState;
  readonly providerState: "unknown";
  readonly ciphertextNulledAt: string | null;
  readonly providerRevocationWindowSeconds: number;
}

export interface OpencodeOffboardApiResponse {
  readonly offboarding: OpencodeOffboardingCustomerSummary;
  readonly localVersionsRevokedCount: number;
  readonly grantsWithdrawnCount: number;
  readonly layer1LocalState: OpencodeLayerState;
}
