import { beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockVerifiedUserId,
  mockValidateOrigin,
  mockReadFreshRole,
  mockResolveWorkspaceOrg,
  mockFlagEnabled,
  mockAssertGrant,
  mockMintCandidate,
  mockRecordInferenceInstruction,
  mockWithdrawGrant,
} = vi.hoisted(() => ({
  mockVerifiedUserId: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockReadFreshRole: vi.fn(),
  mockResolveWorkspaceOrg: vi.fn(),
  mockFlagEnabled: vi.fn(),
  mockAssertGrant: vi.fn(),
  mockMintCandidate: vi.fn(),
  mockRecordInferenceInstruction: vi.fn(),
  mockWithdrawGrant: vi.fn(),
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
    resolveWorkspaceOrganizationIdFromDb: (...args: unknown[]) =>
      mockResolveWorkspaceOrg(...args),
    getDefaultCustomerAuthorizationService: () => ({
      readFreshMembershipRole: (...args: unknown[]) => mockReadFreshRole(...args),
      assertCustomerAuthorization: (...args: unknown[]) => mockAssertGrant(...args),
      recordInferenceInstruction: (...args: unknown[]) =>
        mockRecordInferenceInstruction(...args),
      withdrawGrant: (...args: unknown[]) => mockWithdrawGrant(...args),
      issueValidationGrant: vi.fn(async () => ({
        ok: true,
        grant: {
          id: "grant-val-1",
          grant_scope: "credential_validation",
          expires_at: new Date(Date.now() + 900_000).toISOString(),
        },
      })),
    }),
  };
});

vi.mock("@/server/opencode-credential-lifecycle", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-credential-lifecycle")>();
  return {
    ...actual,
    getDefaultOpencodeCredentialLifecycleService: () => ({
      mintCandidate: (...args: unknown[]) => mockMintCandidate(...args),
    }),
  };
});

import { POST as mintCandidatePost } from "../app/api/services/candidates/route";
import { POST as validateCandidatePost } from "../app/api/services/candidates/[credentialId]/route";
import { POST as inferenceAuthPost } from "../app/api/services/candidates/[credentialId]/inference-authorization/route";
import { POST as withdrawGrantPost } from "../app/api/services/grants/[grantId]/withdraw/route";
import { POST as budgetPost } from "../app/api/admin/opencode-budget/route";
import { POST as residencyPost } from "../app/api/admin/opencode-residency/route";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_ID = "22222222-2222-4222-8222-222222222222";
const USER_ID = "33333333-3333-4333-8333-333333333333";
const CRED_ID = "55555555-5555-4555-8555-555555555555";
const GRANT_ID = "66666666-6666-4666-8666-666666666666";

describe("api/services/candidates & grants routes (W42 / ARCH-03 / TS M2)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockVerifiedUserId.mockResolvedValue(USER_ID);
    mockReadFreshRole.mockResolvedValue({ ok: true, role: "owner" });
    mockResolveWorkspaceOrg.mockResolvedValue(ORG_ID);
    mockFlagEnabled.mockResolvedValue(false);
  });

  it("POST /api/services/candidates rejects raw keys and returns 403 provider_rollout_hidden when flag-off", async () => {
    const rawKeyReq = new Request("https://app.soleur.ai/api/services/candidates", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        provider: "openrouter",
        token: "sk-or-v1-must-never-be-accepted-at-mint",
      }),
    });
    const rawKeyRes = await mintCandidatePost(rawKeyReq);
    expect(rawKeyRes.status).toBe(400);
    const rawKeyBody = (await rawKeyRes.json()) as { code?: string };
    expect(rawKeyBody.code).toBe("invalid_candidate_mint_payload");
    expect(mockMintCandidate).not.toHaveBeenCalled();

    const flagOffReq = new Request("https://app.soleur.ai/api/services/candidates", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        provider: "openrouter",
        workspaceId: WS_ID,
        idempotencyKey: "idem-flag-off-1",
        scope: { kind: "repository", repositoryFullName: "acme/web-app" },
      }),
    });
    const flagOffRes = await mintCandidatePost(flagOffReq);
    expect(flagOffRes.status).toBe(403);
    const flagOffBody = (await flagOffRes.json()) as { code?: string };
    expect(flagOffBody.code).toBe("provider_rollout_hidden");
  });

  it("POST /api/services/candidates/[credentialId] fails closed flag-off and asserts credential_validation BEFORE reading request body", async () => {
    let bodyRead = false;
    const makeReq = () => {
      bodyRead = false;
      const req = new Request(
        `https://app.soleur.ai/api/services/candidates/${CRED_ID}`,
        {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "x-soleur-grant-id": "grant-val-1",
            "x-soleur-workspace-id": WS_ID,
            "x-soleur-credential-version": "1",
            "x-soleur-content-scope-id": "scope:repo:acme/web-app",
          },
          body: JSON.stringify({ rawKey: "sk-or-v1-must-not-be-read" }),
        },
      );
      const origJson = req.json.bind(req);
      req.json = async () => {
        bodyRead = true;
        return origJson();
      };
      return req;
    };

    // Flag-off fails closed before body read
    const flagOffRes = await validateCandidatePost(makeReq(), {
      params: Promise.resolve({ credentialId: CRED_ID }),
    });
    expect(flagOffRes.status).toBe(403);
    expect(((await flagOffRes.json()) as { code?: string }).code).toBe(
      "provider_rollout_hidden",
    );
    expect(bodyRead).toBe(false);

    // Flag-on still asserts credential_validation BEFORE reading body
    mockFlagEnabled.mockResolvedValueOnce(true);
    mockAssertGrant.mockResolvedValueOnce({
      ok: false,
      code: "grant_scope_mismatch",
    });
    const scopeRes = await validateCandidatePost(makeReq(), {
      params: Promise.resolve({ credentialId: CRED_ID }),
    });
    expect(scopeRes.status).toBe(403);
    expect(((await scopeRes.json()) as { code?: string }).code).toBe(
      "grant_scope_mismatch",
    );
    expect(bodyRead).toBe(false);
  });

  it("POST /api/services/candidates/[credentialId]/inference-authorization enforces auth, rejects client terms override, and enforces flag-off", async () => {
    mockVerifiedUserId.mockResolvedValueOnce(null);
    const unauthRes = await inferenceAuthPost(
      new Request(
        `https://app.soleur.ai/api/services/candidates/${CRED_ID}/inference-authorization`,
        { method: "POST", body: JSON.stringify({}) },
      ),
      { params: Promise.resolve({ credentialId: CRED_ID }) },
    );
    expect(unauthRes.status).toBe(401);

    const termsOverrideRes = await inferenceAuthPost(
      new Request(
        `https://app.soleur.ai/api/services/candidates/${CRED_ID}/inference-authorization`,
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({
            grantId: GRANT_ID,
            workspaceId: WS_ID,
            credentialVersion: 1,
            contentScope: { kind: "repository", repositoryFullName: "acme/web-app" },
            termsVersion: "spoofed-v99",
          }),
        },
      ),
      { params: Promise.resolve({ credentialId: CRED_ID }) },
    );
    expect(termsOverrideRes.status).toBe(400);
    expect(((await termsOverrideRes.json()) as { code?: string }).code).toBe(
      "client_terms_override_forbidden",
    );

    const flagOffRes = await inferenceAuthPost(
      new Request(
        `https://app.soleur.ai/api/services/candidates/${CRED_ID}/inference-authorization`,
        {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({
            grantId: GRANT_ID,
            workspaceId: WS_ID,
            credentialVersion: 1,
            contentScopeId: "scope:repo:acme/web-app",
          }),
        },
      ),
      { params: Promise.resolve({ credentialId: CRED_ID }) },
    );
    expect(flagOffRes.status).toBe(403);
    expect(((await flagOffRes.json()) as { code?: string }).code).toBe(
      "provider_rollout_hidden",
    );
  });

  it("POST /api/services/grants/[grantId]/withdraw requires auth and works independent of rollout flag (safe_lifecycle)", async () => {
    mockVerifiedUserId.mockResolvedValueOnce(null);
    const unauthRes = await withdrawGrantPost(
      new Request(`https://app.soleur.ai/api/services/grants/${GRANT_ID}/withdraw`, {
        method: "POST",
      }),
      { params: Promise.resolve({ grantId: GRANT_ID }) },
    );
    expect(unauthRes.status).toBe(401);

    mockWithdrawGrant.mockResolvedValue({
      ok: true,
      grant: {
        id: GRANT_ID,
        status: "WITHDRAWN",
        withdrawn_at: "2026-12-22T22:00:00.000Z",
      },
    });
    const req = new Request(
      `https://app.soleur.ai/api/services/grants/${GRANT_ID}/withdraw`,
      { method: "POST" },
    );
    const res = await withdrawGrantPost(req, {
      params: Promise.resolve({ grantId: GRANT_ID }),
    });
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toBe("no-store");
    const json = (await res.json()) as { withdrawn: boolean; status: string };
    expect(json.withdrawn).toBe(true);
    expect(json.status).toBe("WITHDRAWN");
  });

  it("rejects non-plain-object JSON bodies (primitive/array) with 400 across all workspace-scoped routes", async () => {
    const primitivePayloads = [
      JSON.stringify("x"),
      JSON.stringify(123),
      JSON.stringify(true),
      JSON.stringify([]),
    ];

    for (const payload of primitivePayloads) {
      const mintRes = await mintCandidatePost(
        new Request("https://app.soleur.ai/api/services/candidates", {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: payload,
        }),
      );
      expect(mintRes.status).toBe(400);

      const infRes = await inferenceAuthPost(
        new Request(
          `https://app.soleur.ai/api/services/candidates/${CRED_ID}/inference-authorization`,
          {
            method: "POST",
            headers: { "content-type": "application/json" },
            body: payload,
          },
        ),
        { params: Promise.resolve({ credentialId: CRED_ID }) },
      );
      expect(infRes.status).toBe(400);

      const budgetRes = await budgetPost(
        new Request("https://app.soleur.ai/api/admin/opencode-budget", {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: payload,
        }),
      );
      expect(budgetRes.status).toBe(400);

      const residencyRes = await residencyPost(
        new Request("https://app.soleur.ai/api/admin/opencode-residency", {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: payload,
        }),
      );
      expect(residencyRes.status).toBe(400);

      mockFlagEnabled.mockResolvedValueOnce(true);
      mockAssertGrant.mockResolvedValueOnce({ ok: true, role: "owner", grant: {} });
      const validateRes = await validateCandidatePost(
        new Request(`https://app.soleur.ai/api/services/candidates/${CRED_ID}`, {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "x-soleur-grant-id": "grant-val-1",
            "x-soleur-workspace-id": WS_ID,
            "x-soleur-credential-version": "1",
            "x-soleur-content-scope-id": "scope:repo:acme/web-app",
          },
          body: payload,
        }),
        { params: Promise.resolve({ credentialId: CRED_ID }) },
      );
      expect(validateRes.status).toBe(400);
    }

    // Invalid enum strings on residency route return 400 without DB access
    mockResolveWorkspaceOrg.mockClear();
    const invalidEnumRes = await residencyPost(
      new Request("https://app.soleur.ai/api/admin/opencode-residency", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          dataClass: "not_a_data_class",
          allowedRegion: "MARS_ONLY",
          euEligible: false,
        }),
      }),
    );
    expect(invalidEnumRes.status).toBe(400);
    expect(mockResolveWorkspaceOrg).not.toHaveBeenCalled();
  });

  it("checks workspace membership before org/rollout lookup to prevent cross-workspace rollout oracle", async () => {
    mockReadFreshRole.mockResolvedValueOnce({
      ok: false,
      code: "MEMBERSHIP_UNKNOWN",
    });
    const nonMemberRes = await mintCandidatePost(
      new Request("https://app.soleur.ai/api/services/candidates", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          provider: "openrouter",
          workspaceId: WS_ID,
          idempotencyKey: "idem-non-member",
          scope: { kind: "repository", repositoryFullName: "acme/web-app" },
        }),
      }),
    );
    expect(nonMemberRes.status).toBe(403);
    expect(((await nonMemberRes.json()) as { code?: string }).code).toBe(
      "MEMBERSHIP_UNKNOWN",
    );
    expect(mockResolveWorkspaceOrg).not.toHaveBeenCalled();
    expect(mockFlagEnabled).not.toHaveBeenCalled();
  });
});
