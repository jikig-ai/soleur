import { beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockVerifiedUserId,
  mockValidateOrigin,
  mockReadFreshRole,
  mockResolveWorkspaceOrg,
  mockFlagEnabled,
  mockReadPresence,
  mockReadState,
  mockRecordOffboardingTransition,
  mockListWorkspaceVersions,
  mockReadAuthoritative,
  mockRevokeOrDeleteLocal,
  mockListWorkspaceGrants,
  mockWithdrawGrant,
  mockLoadCapStatus,
  mockLoadEffectiveResidencyPolicy,
  mockAssertGrant,
} = vi.hoisted(() => ({
  mockVerifiedUserId: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockReadFreshRole: vi.fn(),
  mockResolveWorkspaceOrg: vi.fn(),
  mockFlagEnabled: vi.fn(),
  mockReadPresence: vi.fn(),
  mockReadState: vi.fn(),
  mockRecordOffboardingTransition: vi.fn(),
  mockListWorkspaceVersions: vi.fn(),
  mockReadAuthoritative: vi.fn(),
  mockRevokeOrDeleteLocal: vi.fn(),
  mockListWorkspaceGrants: vi.fn(),
  mockWithdrawGrant: vi.fn(),
  mockLoadCapStatus: vi.fn(),
  mockLoadEffectiveResidencyPolicy: vi.fn(),
  mockAssertGrant: vi.fn(),
}));

vi.mock("@/server/request-auth", () => ({
  verifiedUserId: (...args: unknown[]) => mockVerifiedUserId(...args),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: (...args: unknown[]) => mockValidateOrigin(...args),
  rejectCsrf: () => new Response(JSON.stringify({ error: "CSRF" }), { status: 403 }),
}));

vi.mock("@/lib/feature-flags/server", () => ({
  isOpencodeOpenRouterByokEnabled: (...args: unknown[]) => mockFlagEnabled(...args),
}));

vi.mock("@/server/customer-authorization", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/customer-authorization")>();
  return {
    ...actual,
    readFreshWorkspaceMembershipRoleFromDb: (...args: unknown[]) =>
      mockReadFreshRole(...args),
    resolveWorkspaceOrganizationIdFromDb: (...args: unknown[]) =>
      mockResolveWorkspaceOrg(...args),
    getDefaultCustomerAuthorizationService: () => ({
      readFreshMembershipRole: (...args: unknown[]) => mockReadFreshRole(...args),
      assertCustomerAuthorization: (...args: unknown[]) => mockAssertGrant(...args),
      listWorkspaceGrants: (...args: unknown[]) => mockListWorkspaceGrants(...args),
      withdrawGrant: (...args: unknown[]) => mockWithdrawGrant(...args),
    }),
  };
});

vi.mock("@/server/opencode-offboarding", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-offboarding")>();
  return {
    ...actual,
    getDefaultOpencodeOffboardingService: () => ({
      readPresence: (...args: unknown[]) => mockReadPresence(...args),
      readState: (...args: unknown[]) => mockReadState(...args),
      recordOffboardingTransition: (...args: unknown[]) =>
        mockRecordOffboardingTransition(...args),
    }),
  };
});

vi.mock("@/server/opencode-credential-lifecycle", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-credential-lifecycle")>();
  return {
    ...actual,
    getDefaultOpencodeCredentialLifecycleService: () => ({
      listWorkspaceVersions: (...args: unknown[]) => mockListWorkspaceVersions(...args),
      readAuthoritative: (...args: unknown[]) => mockReadAuthoritative(...args),
      revokeOrDeleteLocal: (...args: unknown[]) => mockRevokeOrDeleteLocal(...args),
    }),
  };
});

vi.mock("@/server/opencode-cap-ledger", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-cap-ledger")>();
  return {
    ...actual,
    getDefaultOpencodeCapLedgerService: () => ({
      loadCapStatus: (...args: unknown[]) => mockLoadCapStatus(...args),
    }),
  };
});

vi.mock("@/server/opencode-residency-policy", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-residency-policy")>();
  return {
    ...actual,
    getDefaultOpencodeResidencyPolicyService: () => ({
      loadEffectiveResidencyPolicy: (...args: unknown[]) =>
        mockLoadEffectiveResidencyPolicy(...args),
    }),
  };
});

import { GET as statusGet } from "../app/api/services/opencode/status/route";
import { POST as revokePost } from "../app/api/services/credentials/[apiKeyVersionId]/revoke/route";
import { POST as offboardPost } from "../app/api/services/opencode/offboard/route";
import { POST as validateCandidatePost } from "../app/api/services/candidates/[credentialId]/route";
import {
  buildOpencodeUiCopyProjection,
  mapOpencodeApiErrorCode,
} from "../server/opencode-ui-copy-projection";
import { EMPTY_OPENCODE_WORKSPACE_PRESENCE } from "../server/opencode-offboarding";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_ID = "22222222-2222-4222-8222-222222222222";
const OTHER_WS_ID = "99999999-9999-4999-8999-999999999999";
const USER_ID = "33333333-3333-4333-8333-333333333333";
const VERSION_ID = "44444444-4444-4444-8444-444444444444";
const CRED_ID = "55555555-5555-4555-8555-555555555555";
const GRANT_ID = "66666666-6666-4666-8666-666666666666";

const NON_EMPTY_PRESENCE = {
  ...EMPTY_OPENCODE_WORKSPACE_PRESENCE,
  hasAnyRows: true,
  hasCredentialVersions: true,
};

function makeOffboardingRow(overrides: Record<string, unknown> = {}) {
  return {
    id: "77777777-7777-4777-8777-777777777777",
    organization_id: ORG_ID,
    workspace_id: WS_ID,
    requested_by_user_id: USER_ID,
    requested_by_pseudonym_hmac: "secret-hmac-never-exposed",
    overall_status: "pending",
    layer1_local_state: "confirmed",
    layer2_provider_state: "pending",
    layer3_settlement_state: "confirmed",
    layer4_retention_state: "confirmed",
    provider_revocation_target_at: "2026-12-24T12:05:00.000Z",
    provider_revocation_confirmed_at: null,
    legal_hold_active: true,
    legal_hold_reason_code: "litigation_hold",
    legal_hold_reference_id: "CASE-2026-CONFIDENTIAL",
    legal_hold_set_at: "2026-12-24T10:00:00.000Z",
    legal_hold_released_at: null,
    payload_sha256: "a".repeat(64),
    requested_at: "2026-12-24T12:00:00.000Z",
    updated_at: "2026-12-24T12:01:00.000Z",
    completed_at: null,
    ...overrides,
  };
}

describe("W38 + W31 consolidated status, safe_lifecycle API, and server copy projection", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockVerifiedUserId.mockResolvedValue(USER_ID);
    mockReadFreshRole.mockResolvedValue({ ok: true, role: "owner" });
    mockResolveWorkspaceOrg.mockResolvedValue(ORG_ID);
    mockFlagEnabled.mockResolvedValue(false);
    mockReadPresence.mockResolvedValue({
      ok: true,
      presence: EMPTY_OPENCODE_WORKSPACE_PRESENCE,
    });
    mockReadState.mockResolvedValue({ ok: true, state: null });
    mockListWorkspaceVersions.mockResolvedValue({ ok: true, versions: [] });
    mockListWorkspaceGrants.mockResolvedValue({ ok: true, grants: [] });
    mockLoadCapStatus.mockResolvedValue({
      ok: true,
      status: {
        billingPeriodYyyymm: "2026-12",
        policy: null,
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
      },
    });
    mockLoadEffectiveResidencyPolicy.mockResolvedValue({
      policyId: null,
      policyVersion: 0,
      dataClass: "UNKNOWN",
      allowedRegion: "UNKNOWN",
      euEligible: false,
      payloadSha256: null,
    });
  });

  it("buildOpencodeUiCopyProjection derives live route/outbox facts in General register without internal IDs or banned claims", () => {
    const projection = buildOpencodeUiCopyProjection();
    expect(projection.modelId).toBe("openrouter/deepseek/deepseek-v4.1-flash");
    expect(projection.outboxLimitMiB).toBe(512);
    expect(projection.verifiedProviderPin).toBe("google-vertex/global");
    expect(projection.offeringNames.byok).toBe("Soleur BYOK Execution (OpenRouter)");
    expect(projection.offeringNames.managed).toBe("Soleur-Managed Execution");
    expect(projection.capStopPhrase).toContain("stop new requests");
    expect(projection.legalHoldContact.email).toBe("legal@jikigai.com");
    expect(projection.legalHoldContact.attribution).toContain("Jikigai operates Soleur");

    const serialized = JSON.stringify(projection);
    expect(serialized).not.toMatch(/PR D|OD-\d+|mistral-5-flash|64 MiB|hard cap|SOC 2 certified|ISO 27001|HIPAA compliant|GDPR certified/i);

    const mapped = mapOpencodeApiErrorCode("broker_validation_not_armed");
    expect(mapped).toBe("Credential validation is not enabled for this workspace yet.");
    expect(mapOpencodeApiErrorCode("unknown_future_code")).not.toContain("unknown_future_code");
  });

  it("GET /api/services/opencode/status enforces non-probing order, fail-closed 503 on presence error, and dark zero-row short-circuit", async () => {
    // 1. Non-member returns 403 before org/flag/presence lookups
    mockReadFreshRole.mockResolvedValueOnce({ ok: false, code: "MEMBERSHIP_UNKNOWN" });
    const nonMemberRes = await statusGet(
      new Request("https://app.soleur.ai/api/services/opencode/status", {
        headers: { "x-soleur-workspace-id": WS_ID },
      }),
    );
    expect(nonMemberRes.status).toBe(403);
    expect(nonMemberRes.headers.get("cache-control")).toBe("no-store");
    expect(mockResolveWorkspaceOrg).not.toHaveBeenCalled();
    expect(mockReadPresence).not.toHaveBeenCalled();

    // 2. Presence RPC error fails closed with 503 (never 200 hasAnyRows: false)
    mockReadPresence.mockResolvedValueOnce({ ok: false, code: "presence_unavailable" });
    const errRes = await statusGet(
      new Request("https://app.soleur.ai/api/services/opencode/status", {
        headers: { "x-soleur-workspace-id": WS_ID },
      }),
    );
    expect(errRes.status).toBe(503);
    expect(errRes.headers.get("cache-control")).toBe("no-store");
    expect((await errRes.json()) as { code?: string }).toMatchObject({
      code: "opencode_status_unavailable",
    });

    // 3. Dark zero-row short-circuit returns policyProjection: null and 0 extra RPCs
    const darkEmptyRes = await statusGet(
      new Request("https://app.soleur.ai/api/services/opencode/status", {
        headers: { "x-soleur-workspace-id": WS_ID },
      }),
    );
    expect(darkEmptyRes.status).toBe(200);
    expect(darkEmptyRes.headers.get("cache-control")).toBe("no-store");
    const darkBody = (await darkEmptyRes.json()) as Record<string, unknown>;
    expect(darkBody).toEqual({
      rolloutEnabled: false,
      hasAnyRows: false,
      mode: "hidden",
      policyProjection: null,
      status: null,
    });
    expect(mockListWorkspaceVersions).not.toHaveBeenCalled();
    expect(mockListWorkspaceGrants).not.toHaveBeenCalled();
    expect(mockLoadCapStatus).not.toHaveBeenCalled();
    expect(mockLoadEffectiveResidencyPolicy).not.toHaveBeenCalled();
    expect(mockReadState).not.toHaveBeenCalled();
  });

  it("GET /api/services/opencode/status strips raw user IDs, HMACs, and confidential legal-hold reason/reference fields (AP-01)", async () => {
    mockReadPresence.mockResolvedValueOnce({ ok: true, presence: NON_EMPTY_PRESENCE });
    mockReadState.mockResolvedValueOnce({ ok: true, state: makeOffboardingRow() });
    mockListWorkspaceVersions.mockResolvedValueOnce({
      ok: true,
      versions: [
        {
          id: VERSION_ID,
          credentialId: CRED_ID,
          credentialVersion: 1,
          organizationId: ORG_ID,
          workspaceId: WS_ID,
          credentialOwnerUserId: USER_ID,
          provider: "openrouter",
          keyPurpose: "byok_inference",
          contentScopeId: "scope:repo:acme/web-app",
          encryptionEnvelopeVersion: 1,
          status: "ACTIVE",
          localState: "confirmed",
          providerState: "validated",
          keyFingerprintSha256: "f".repeat(64),
          candidateExpiresAt: null,
          validatedAt: "2026-12-24T11:00:00.000Z",
          promotedAt: "2026-12-24T11:01:00.000Z",
          ciphertextNulledAt: null,
        },
      ],
    });
    mockListWorkspaceGrants.mockResolvedValueOnce({
      ok: true,
      grants: [
        {
          id: GRANT_ID,
          organization_id: ORG_ID,
          workspace_id: WS_ID,
          actor_user_id: USER_ID,
          actor_pseudonym_hmac: "grant-hmac-never-exposed",
          api_key_version_id: VERSION_ID,
          residency_policy_id: null,
          credential_id: CRED_ID,
          credential_version: 1,
          encryption_envelope_version: 1,
          key_purpose: "byok_inference",
          grant_scope: "inference",
          grant_version: 1,
          content_scope_id: "scope:repo:acme/web-app",
          allowed_boundaries: ["content_read"],
          terms_version: "2.6.2",
          terms_digest_sha256: "b".repeat(64),
          idempotency_key: "idem-1",
          payload_sha256: "c".repeat(64),
          status: "ACTIVE",
          expires_at: "2027-01-01T00:00:00.000Z",
          withdrawn_at: null,
          created_at: "2026-12-24T11:00:00.000Z",
        },
      ],
    });

    const res = await statusGet(
      new Request("https://app.soleur.ai/api/services/opencode/status", {
        headers: { "x-soleur-workspace-id": WS_ID },
      }),
    );
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body.mode).toBe("safe_lifecycle_only");
    expect(body.policyProjection).not.toBeNull();
    const raw = JSON.stringify(body);
    expect(raw).not.toContain(USER_ID);
    expect(raw).not.toContain("secret-hmac-never-exposed");
    expect(raw).not.toContain("grant-hmac-never-exposed");
    expect(raw).not.toContain("litigation_hold");
    expect(raw).not.toContain("CASE-2026-CONFIDENTIAL");
    expect(raw).toContain('"legalHoldActive":true');
    expect(raw).toContain('"canDeleteLocal":true');
    expect(raw).toContain('"canRevokeLocal":true');
  });

  it("POST /api/services/credentials/[apiKeyVersionId]/revoke refuses dark zero-row workspaces with 403 and 0 writes, enforces tenant pin, and works under kill-switch rollback", async () => {
    // 1. Dark + zero-row => 403 provider_rollout_hidden, 0 DB writes
    const darkEmptyRes = await revokePost(
      new Request(`https://app.soleur.ai/api/services/credentials/${VERSION_ID}/revoke`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, mode: "delete_local" }),
      }),
      { params: Promise.resolve({ apiKeyVersionId: VERSION_ID }) },
    );
    expect(darkEmptyRes.status).toBe(403);
    expect(((await darkEmptyRes.json()) as { code?: string }).code).toBe(
      "provider_rollout_hidden",
    );
    expect(mockRevokeOrDeleteLocal).not.toHaveBeenCalled();

    // 2. Cross-workspace IDOR attempt returns 404 before revokeOrDeleteLocal
    mockReadPresence.mockResolvedValueOnce({ ok: true, presence: NON_EMPTY_PRESENCE });
    mockReadAuthoritative.mockResolvedValueOnce({
      ok: true,
      version: {
        id: VERSION_ID,
        workspaceId: OTHER_WS_ID,
        organizationId: ORG_ID,
        credentialOwnerUserId: USER_ID,
        status: "ACTIVE",
      },
    });
    const idorRes = await revokePost(
      new Request(`https://app.soleur.ai/api/services/credentials/${VERSION_ID}/revoke`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, mode: "revoke_local" }),
      }),
      { params: Promise.resolve({ apiKeyVersionId: VERSION_ID }) },
    );
    expect(idorRes.status).toBe(404);
    expect(mockRevokeOrDeleteLocal).not.toHaveBeenCalled();

    // 3. Dark + hasAnyRows (kill-switch rollback) succeeds with independent read-back
    mockReadPresence.mockResolvedValueOnce({ ok: true, presence: NON_EMPTY_PRESENCE });
    mockReadAuthoritative.mockResolvedValueOnce({
      ok: true,
      version: {
        id: VERSION_ID,
        workspaceId: WS_ID,
        organizationId: ORG_ID,
        credentialOwnerUserId: USER_ID,
        status: "ACTIVE",
      },
    });
    mockRevokeOrDeleteLocal.mockResolvedValueOnce({
      ok: true,
      readBack: {
        id: VERSION_ID,
        credentialId: CRED_ID,
        credentialVersion: 1,
        organizationId: ORG_ID,
        workspaceId: WS_ID,
        credentialOwnerUserId: USER_ID,
        provider: "openrouter",
        keyPurpose: "byok_inference",
        contentScopeId: "scope:repo:acme/web-app",
        encryptionEnvelopeVersion: 1,
        status: "DELETED",
        localState: "deleted",
        providerState: "unknown",
        keyFingerprintSha256: "f".repeat(64),
        candidateExpiresAt: null,
        validatedAt: null,
        promotedAt: null,
        ciphertextNulledAt: "2026-12-24T12:00:00.000Z",
      },
    });
    const okRes = await revokePost(
      new Request(`https://app.soleur.ai/api/services/credentials/${VERSION_ID}/revoke`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, mode: "delete_local" }),
      }),
      { params: Promise.resolve({ apiKeyVersionId: VERSION_ID }) },
    );
    expect(okRes.status).toBe(200);
    expect(okRes.headers.get("cache-control")).toBe("no-store");
    const okBody = (await okRes.json()) as { localState: string; providerState: string };
    expect(okBody.localState).toBe("deleted");
    expect(okBody.providerState).toBe("unknown");
  });

  it("POST /api/services/opencode/offboard refuses non-owners and dark zero-row workspaces, filters live versions & ACTIVE grants only, and persists multi-state read-back", async () => {
    // 1. Non-owner rejected with 403
    mockReadFreshRole.mockResolvedValueOnce({ ok: true, role: "member" });
    const memberRes = await offboardPost(
      new Request("https://app.soleur.ai/api/services/opencode/offboard", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, action: "start" }),
      }),
    );
    expect(memberRes.status).toBe(403);
    expect(mockRecordOffboardingTransition).not.toHaveBeenCalled();

    // 2. Dark zero-row workspace returns 403 provider_rollout_hidden with 0 DB writes
    const darkEmptyRes = await offboardPost(
      new Request("https://app.soleur.ai/api/services/opencode/offboard", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, action: "start" }),
      }),
    );
    expect(darkEmptyRes.status).toBe(403);
    expect(((await darkEmptyRes.json()) as { code?: string }).code).toBe(
      "provider_rollout_hidden",
    );
    expect(mockRecordOffboardingTransition).not.toHaveBeenCalled();

    // 3. Dark + hasAnyRows filters terminal versions & non-ACTIVE grants out of Layer-1 teardown
    mockReadPresence.mockResolvedValueOnce({ ok: true, presence: NON_EMPTY_PRESENCE });
    mockReadState.mockResolvedValueOnce({ ok: true, state: null });
    mockListWorkspaceVersions.mockResolvedValueOnce({
      ok: true,
      versions: [
        {
          id: VERSION_ID,
          workspaceId: WS_ID,
          organizationId: ORG_ID,
          status: "ACTIVE",
        },
        {
          id: "44444444-4444-4444-8444-444444444445",
          workspaceId: WS_ID,
          organizationId: ORG_ID,
          status: "DELETED",
        },
      ],
    });
    mockRevokeOrDeleteLocal.mockResolvedValueOnce({
      ok: true,
      readBack: { id: VERSION_ID, status: "REVOKED_LOCAL", localState: "revoked" },
    });
    mockListWorkspaceGrants.mockResolvedValueOnce({
      ok: true,
      grants: [
        { id: GRANT_ID, status: "ACTIVE" },
        { id: "66666666-6666-4666-8666-666666666667", status: "EXPIRED" },
      ],
    });
    mockWithdrawGrant.mockResolvedValueOnce({ ok: true, grant: { id: GRANT_ID, status: "WITHDRAWN" } });
    mockRecordOffboardingTransition.mockResolvedValueOnce({
      ok: true,
      state: makeOffboardingRow({ legal_hold_active: false }),
    });

    const startRes = await offboardPost(
      new Request("https://app.soleur.ai/api/services/opencode/offboard", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, action: "start" }),
      }),
    );
    expect(startRes.status).toBe(200);
    expect(mockRevokeOrDeleteLocal).toHaveBeenCalledTimes(1);
    expect(mockRevokeOrDeleteLocal).toHaveBeenCalledWith(
      expect.objectContaining({ apiKeyVersionId: VERSION_ID, mode: "revoke_local" }),
    );
    expect(mockWithdrawGrant).toHaveBeenCalledTimes(1);
    expect(mockWithdrawGrant).toHaveBeenCalledWith(
      expect.objectContaining({ grantId: GRANT_ID }),
    );
    const startRaw = await startRes.text();
    expect(startRaw).not.toContain("CASE-2026-CONFIDENTIAL");
    expect(startRaw).not.toContain("litigation_hold");

    // 4. Recheck NEVER preserves stale layer1_local_state="confirmed" when a live credential exists
    mockReadPresence.mockResolvedValueOnce({ ok: true, presence: NON_EMPTY_PRESENCE });
    mockReadState.mockResolvedValueOnce({
      ok: true,
      state: makeOffboardingRow({
        legal_hold_active: false,
        layer1_local_state: "confirmed",
      }),
    });
    mockListWorkspaceVersions.mockResolvedValueOnce({
      ok: true,
      versions: [
        {
          id: VERSION_ID,
          workspaceId: WS_ID,
          organizationId: ORG_ID,
          status: "ACTIVE",
        },
      ],
    });
    mockListWorkspaceGrants.mockResolvedValueOnce({ ok: true, grants: [] });
    mockRecordOffboardingTransition.mockResolvedValueOnce({
      ok: true,
      state: makeOffboardingRow({
        legal_hold_active: false,
        layer1_local_state: "pending",
      }),
    });
    const recheckRes = await offboardPost(
      new Request("https://app.soleur.ai/api/services/opencode/offboard", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: WS_ID, action: "recheck" }),
      }),
    );
    expect(recheckRes.status).toBe(200);
    expect(mockRecordOffboardingTransition).toHaveBeenLastCalledWith(
      expect.objectContaining({ layer1LocalState: "pending" }),
    );
  });

  it("POST /api/services/candidates/[credentialId] scrubs internal 'PR D' token while preserving code and 503", async () => {
    mockFlagEnabled.mockResolvedValueOnce(true);
    mockAssertGrant.mockResolvedValueOnce({ ok: true, grant: { id: GRANT_ID }, role: "owner" });
    const req = new Request(`https://app.soleur.ai/api/services/candidates/${CRED_ID}`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-soleur-grant-id": GRANT_ID,
        "x-soleur-workspace-id": WS_ID,
        "x-soleur-credential-version": "1",
        "x-soleur-content-scope-id": "scope:repo:acme/web-app",
      },
      body: JSON.stringify({ rawKey: ["sk", "or", "v1", "synthetic-test-only"].join("-") }),
    });
    const res = await validateCandidatePost(req, {
      params: Promise.resolve({ credentialId: CRED_ID }),
    });
    expect(res.status).toBe(503);
    const body = (await res.json()) as { error: string; code: string };
    expect(body.code).toBe("broker_validation_not_armed");
    expect(body.error).toBe("Credential validation is not enabled for this workspace yet.");
    expect(body.error).not.toContain("PR D");
  });
});
