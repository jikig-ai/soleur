import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockVerifiedUserId,
  mockValidateOrigin,
  mockReadFreshRole,
  mockResolveWorkspaceOrg,
  mockFlagEnabled,
  mockWriteBudgetPolicy,
  mockWriteResidencyPolicy,
  mockEmitSynthetic,
} = vi.hoisted(() => ({
  mockVerifiedUserId: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockReadFreshRole: vi.fn(),
  mockResolveWorkspaceOrg: vi.fn(),
  mockFlagEnabled: vi.fn(),
  mockWriteBudgetPolicy: vi.fn(),
  mockWriteResidencyPolicy: vi.fn(),
  mockEmitSynthetic: vi.fn(),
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
  };
});

vi.mock("@/server/opencode-cap-ledger", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-cap-ledger")>();
  return {
    ...actual,
    getDefaultOpencodeCapLedgerService: () => ({
      writeBudgetPolicy: (...args: unknown[]) => mockWriteBudgetPolicy(...args),
    }),
  };
});

vi.mock("@/server/opencode-residency-policy", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/opencode-residency-policy")>();
  return {
    ...actual,
    getDefaultOpencodeResidencyPolicyService: () => ({
      writeResidencyPolicy: (...args: unknown[]) => mockWriteResidencyPolicy(...args),
    }),
  };
});

vi.mock("@/server/opencode-telemetry-synthetic-writer", () => ({
  emitOpencodeTelemetrySyntheticHeartbeat: (...args: unknown[]) =>
    mockEmitSynthetic(...args),
}));

import { POST as syntheticPost } from "../app/api/internal/opencode-telemetry-synthetic/route";
import { POST as budgetPost } from "../app/api/admin/opencode-budget/route";
import { POST as residencyPost } from "../app/api/admin/opencode-residency/route";

const ORG_ID = "11111111-1111-4111-8111-111111111111";
const WS_ID = "22222222-2222-4222-8222-222222222222";
const USER_ID = "33333333-3333-4333-8333-333333333333";

describe("OpenCode admin & synthetic internal routes (W09 / W11 / W41)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockVerifiedUserId.mockResolvedValue(USER_ID);
    mockReadFreshRole.mockResolvedValue({ ok: true, role: "owner" });
    mockResolveWorkspaceOrg.mockResolvedValue(ORG_ID);
    mockFlagEnabled.mockResolvedValue(false);
    process.env.OPENCODE_TELEMETRY_SYNTHETIC_TOKEN = "w41-dedicated-synthetic-secret";
  });

  afterEach(() => {
    delete process.env.OPENCODE_TELEMETRY_SYNTHETIC_TOKEN;
  });

  it("POST /api/internal/opencode-telemetry-synthetic enforces dedicated bearer token and correlationId", async () => {
    const unauth = await syntheticPost(
      new Request("https://app.soleur.ai/api/internal/opencode-telemetry-synthetic", {
        method: "POST",
        headers: { authorization: "Bearer wrong-token", "content-type": "application/json" },
        body: JSON.stringify({ correlationId: "c-1" }),
      }),
    );
    expect(unauth.status).toBe(401);

    const badBody = await syntheticPost(
      new Request("https://app.soleur.ai/api/internal/opencode-telemetry-synthetic", {
        method: "POST",
        headers: {
          authorization: "Bearer w41-dedicated-synthetic-secret",
          "content-type": "application/json",
        },
        body: JSON.stringify({ correlationId: "" }),
      }),
    );
    expect(badBody.status).toBe(400);

    mockEmitSynthetic.mockReturnValueOnce({
      accepted: true,
      correlationId: "w41-corr-1",
      sequence: 1,
      payloadSha256: "a".repeat(64),
    });
    const ok = await syntheticPost(
      new Request("https://app.soleur.ai/api/internal/opencode-telemetry-synthetic", {
        method: "POST",
        headers: {
          authorization: "Bearer w41-dedicated-synthetic-secret",
          "content-type": "application/json",
        },
        body: JSON.stringify({ correlationId: "w41-corr-1" }),
      }),
    );
    expect(ok.status).toBe(202);
    expect(ok.headers.get("cache-control")).toBe("no-store");
  });

  it("POST /api/admin/opencode-budget rejects client cohortCeilingMicroUsd, enforces flag-off, and enforces owner role", async () => {
    const ceilingRes = await budgetPost(
      new Request("https://app.soleur.ai/api/admin/opencode-budget", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          monthlyCapMicroUsd: 1000,
          cohortCeilingMicroUsd: 999_999_999,
        }),
      }),
    );
    expect(ceilingRes.status).toBe(400);
    expect(((await ceilingRes.json()) as { code?: string }).code).toBe(
      "cohort_ceiling_forbidden",
    );

    const flagOffRes = await budgetPost(
      new Request("https://app.soleur.ai/api/admin/opencode-budget", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          monthlyCapMicroUsd: 0,
        }),
      }),
    );
    expect(flagOffRes.status).toBe(403);
    expect(((await flagOffRes.json()) as { code?: string }).code).toBe(
      "provider_rollout_hidden",
    );

    mockFlagEnabled.mockResolvedValueOnce(true);
    mockReadFreshRole.mockResolvedValueOnce({ ok: true, role: "member" });
    const memberRes = await budgetPost(
      new Request("https://app.soleur.ai/api/admin/opencode-budget", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          monthlyCapMicroUsd: 0,
        }),
      }),
    );
    expect(memberRes.status).toBe(403);
    expect(((await memberRes.json()) as { code?: string }).code).toBe("owner_required");
  });

  it("POST /api/admin/opencode-residency requires boolean euEligible, enforces flag-off, and requires workspace owner", async () => {
    const nonBoolRes = await residencyPost(
      new Request("https://app.soleur.ai/api/admin/opencode-residency", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          dataClass: "synthetic",
          allowedRegion: "NON_EU",
          euEligible: "false",
        }),
      }),
    );
    expect(nonBoolRes.status).toBe(400);

    const flagOffRes = await residencyPost(
      new Request("https://app.soleur.ai/api/admin/opencode-residency", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          dataClass: "synthetic",
          allowedRegion: "NON_EU",
          euEligible: false,
        }),
      }),
    );
    expect(flagOffRes.status).toBe(403);
    expect(((await flagOffRes.json()) as { code?: string }).code).toBe(
      "provider_rollout_hidden",
    );

    mockFlagEnabled.mockResolvedValueOnce(true);
    mockReadFreshRole.mockResolvedValueOnce({ ok: true, role: "member" });
    const memberRes = await residencyPost(
      new Request("https://app.soleur.ai/api/admin/opencode-residency", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          workspaceId: WS_ID,
          expectedVersion: 0,
          dataClass: "synthetic",
          allowedRegion: "NON_EU",
          euEligible: false,
        }),
      }),
    );
    expect(memberRes.status).toBe(403);
    expect(((await memberRes.json()) as { code?: string }).code).toBe("owner_required");
  });
});
