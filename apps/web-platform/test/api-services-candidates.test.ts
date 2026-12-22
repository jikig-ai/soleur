import { beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockVerifiedUserId,
  mockValidateOrigin,
  mockReadFreshRole,
  mockAssertGrant,
  mockMintCandidate,
  mockRecordInferenceInstruction,
  mockWithdrawGrant,
} = vi.hoisted(() => ({
  mockVerifiedUserId: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockReadFreshRole: vi.fn(),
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

vi.mock("@/server/customer-authorization", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/customer-authorization")>();
  return {
    ...actual,
    getDefaultCustomerAuthorizationService: () => ({
      readFreshMembershipRole: (...args: unknown[]) => mockReadFreshRole(...args),
      assertCustomerAuthorization: (...args: unknown[]) => mockAssertGrant(...args),
      recordInferenceInstruction: (...args: unknown[]) => mockRecordInferenceInstruction(...args),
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

describe("api/services/candidates & grants routes (W42 / ARCH-03 / TS M2)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockVerifiedUserId.mockResolvedValue("33333333-3333-4333-8333-333333333333");
    mockReadFreshRole.mockResolvedValue({ ok: true, role: "owner" });
  });

  it("POST /api/services/candidates rejects raw keys in the body and stays flag-off by default", async () => {
    const req = new Request("https://app.soleur.ai/api/services/candidates", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        provider: "openrouter",
        token: "sk-or-v1-must-never-be-accepted-at-mint",
      }),
    });
    const res = await mintCandidatePost(req);
    expect(res.status).toBe(400);
    expect(mockMintCandidate).not.toHaveBeenCalled();
  });

  it("POST /api/services/candidates/[credentialId] asserts credential_validation BEFORE reading request body", async () => {
    mockAssertGrant.mockResolvedValue({ ok: false, code: "grant_scope_mismatch" });

    let bodyRead = false;
    const req = new Request(
      "https://app.soleur.ai/api/services/candidates/55555555-5555-4555-8555-555555555555",
      {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-grant-id": "grant-val-1",
          "x-soleur-workspace-id": "22222222-2222-4222-8222-222222222222",
          "x-soleur-organization-id": "11111111-1111-4111-8111-111111111111",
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

    const res = await validateCandidatePost(req, {
      params: Promise.resolve({
        credentialId: "55555555-5555-4555-8555-555555555555",
      }),
    });
    expect(res.status).toBe(403);
    expect(bodyRead).toBe(false);
  });

  it("POST /api/services/candidates/[credentialId]/inference-authorization requires authenticated owner and awaits Next.js 16 params", async () => {
    mockVerifiedUserId.mockResolvedValueOnce(null);
    const req = new Request(
      "https://app.soleur.ai/api/services/candidates/55555555-5555-4555-8555-555555555555/inference-authorization",
      { method: "POST", body: JSON.stringify({}) },
    );
    const res = await inferenceAuthPost(req, {
      params: Promise.resolve({
        credentialId: "55555555-5555-4555-8555-555555555555",
      }),
    });
    expect(res.status).toBe(401);
  });

  it("POST /api/services/grants/[grantId]/withdraw allows authenticated withdrawal independent of rollout flag (safe_lifecycle)", async () => {
    mockWithdrawGrant.mockResolvedValue({
      ok: true,
      grant: {
        id: "66666666-6666-4666-8666-666666666666",
        status: "WITHDRAWN",
        withdrawn_at: "2026-12-22T22:00:00.000Z",
      },
    });
    const req = new Request(
      "https://app.soleur.ai/api/services/grants/66666666-6666-4666-8666-666666666666/withdraw",
      { method: "POST" },
    );
    const res = await withdrawGrantPost(req, {
      params: Promise.resolve({
        grantId: "66666666-6666-4666-8666-666666666666",
      }),
    });
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toBe("no-store");
    const json = (await res.json()) as { withdrawn: boolean; status: string };
    expect(json.withdrawn).toBe(true);
    expect(json.status).toBe("WITHDRAWN");
  });
});
