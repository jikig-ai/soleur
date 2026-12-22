import { beforeEach, describe, expect, it, vi } from "vitest";

const {
  mockValidateOrigin,
  mockRejectCsrf,
  mockVerifiedUserId,
  mockCreateClient,
  mockCreateServiceClient,
  mockResolveActiveWorkspace,
  mockResolveGithubLoginForUser,
  mockCheckCustomerPreRedirectEligibility,
  mockReportSilentFallback,
  mockLoggerWarn,
} = vi.hoisted(() => ({
  mockValidateOrigin: vi.fn(),
  mockRejectCsrf: vi.fn(),
  mockVerifiedUserId: vi.fn(),
  mockCreateClient: vi.fn(),
  mockCreateServiceClient: vi.fn(),
  mockResolveActiveWorkspace: vi.fn(),
  mockResolveGithubLoginForUser: vi.fn(),
  mockCheckCustomerPreRedirectEligibility: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockLoggerWarn: vi.fn(),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: mockValidateOrigin,
  rejectCsrf: mockRejectCsrf,
}));

vi.mock("@/server/request-auth", () => ({
  verifiedUserId: mockVerifiedUserId,
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: mockCreateClient,
  createServiceClient: mockCreateServiceClient,
}));

vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: mockResolveActiveWorkspace,
}));

vi.mock("@/server/github-login", () => ({
  resolveGithubLoginForUser: mockResolveGithubLoginForUser,
}));

vi.mock("@/server/github-app", () => ({
  checkCustomerPreRedirectEligibility: mockCheckCustomerPreRedirectEligibility,
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
  hashUserId: vi.fn(() => "ws_hash_stub"),
}));

vi.mock("@/server/logger", () => ({
  default: {
    warn: mockLoggerWarn,
    info: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  },
  createChildLogger: () => ({
    warn: mockLoggerWarn,
    info: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

import { NextResponse } from "next/server";
import { POST } from "@/app/api/repo/eligibility/route";
import {
  CONNECT_NOT_ELIGIBLE_CODE,
  GITHUB_IDENTITY_REQUIRED_CODE,
  WORKSPACE_OWNER_REQUIRED_CODE,
} from "@/lib/repo-connect-codes";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";

function makeRequest(origin = "https://app.soleur.ai"): Request {
  return new Request("https://app.soleur.ai/api/repo/eligibility", {
    method: "POST",
    headers: { origin },
  });
}

function getEligibilityWarnLogs(): Array<[Record<string, unknown>, string]> {
  return mockLoggerWarn.mock.calls.filter(
    (call) =>
      typeof call[0] === "object" &&
      call[0] !== null &&
      (call[0] as Record<string, unknown>).event === "connect_eligibility_check",
  ) as Array<[Record<string, unknown>, string]>;
}

describe("POST /api/repo/eligibility", () => {
  const mockRpc = vi.fn();

  beforeEach(() => {
    vi.clearAllMocks();
    _resetRepoBindRateLimitsForTesting();
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockRejectCsrf.mockImplementation(() =>
      NextResponse.json({ error: "Forbidden" }, { status: 403 }),
    );
    mockVerifiedUserId.mockResolvedValue("00000000-0000-4000-8000-000000000001");
    mockRpc.mockResolvedValue({ data: true, error: null });
    mockCreateClient.mockResolvedValue({ rpc: mockRpc });
    mockCreateServiceClient.mockReturnValue({ from: vi.fn(), auth: {} });
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "00000000-0000-4000-8000-000000000001",
    });
    mockResolveGithubLoginForUser.mockResolvedValue({
      ok: true,
      login: "synth-user",
    });
    mockCheckCustomerPreRedirectEligibility.mockResolvedValue({
      status: "eligible",
    });
  });

  it("rejects invalid CSRF origin with 403", async () => {
    mockValidateOrigin.mockReturnValue({ valid: false, origin: "https://evil.example.com" });
    const res = await POST(makeRequest("https://evil.example.com"));
    expect(res.status).toBe(403);
    expect(mockRejectCsrf).toHaveBeenCalledWith(
      "api/repo/eligibility",
      "https://evil.example.com",
    );
  });

  it("rejects unauthenticated callers with 401", async () => {
    mockVerifiedUserId.mockResolvedValue(null);
    const res = await POST(makeRequest());
    expect(res.status).toBe(401);
  });

  it("rate limits per user at 5 requests/min with 429 and Retry-After: 60", async () => {
    for (let i = 0; i < 5; i += 1) {
      const res = await POST(makeRequest());
      expect(res.status).toBe(200);
    }
    const sixth = await POST(makeRequest());
    expect(sixth.status).toBe(429);
    expect(sixth.headers.get("retry-after")).toBe("60");
  });

  it("returns 200 { eligible: true } and logs bound outcome on happy-path eligible caller", async () => {
    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({ eligible: true });
    expect("indeterminate" in body).toBe(false);

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(Object.keys(logs[0][0]).sort()).toEqual(["event", "outcome", "reason"]);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "eligible",
      reason: "bound",
    });
  });

  it("returns 403 workspace_owner_required (without connect_not_eligible) for non-owner team workspace members", async () => {
    mockRpc.mockResolvedValue({ data: false, error: null });
    const res = await POST(makeRequest());
    expect(res.status).toBe(403);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body.code).toBe(WORKSPACE_OWNER_REQUIRED_CODE);
    expect(body.error).toBe("Only the workspace owner can connect a repository.");
    expect(mockCreateServiceClient).not.toHaveBeenCalled();

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(Object.keys(logs[0][0]).sort()).toEqual(["event", "outcome", "reason"]);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "non_owner",
      reason: "not_workspace_owner",
    });
  });

  it("fails open with 200 { eligible: true } and workspace_check_failed log when resolveActiveWorkspace fails", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: false });

    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({ eligible: true });
    expect("indeterminate" in body).toBe(false);

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "indeterminate",
      reason: "workspace_check_failed",
    });
  });

  it("mirrors is_workspace_owner RPC error to Sentry with pg_code error object and workspaceIdHash, failing open with 200 { eligible: true }", async () => {
    const teamWsId = "00000000-0000-4000-8000-000000000099";
    const pgError = { code: "42501", message: "permission denied" };
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: teamWsId,
    });
    mockRpc.mockResolvedValue({ data: null, error: pgError });

    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({ eligible: true });
    expect("indeterminate" in body).toBe(false);

    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      pgError,
      expect.objectContaining({
        feature: "repo-eligibility",
        op: "is-workspace-owner",
        extra: {
          userId: "00000000-0000-4000-8000-000000000001",
          workspaceIdHash: "ws_hash_stub",
        },
      }),
    );
    const extraArg = (
      mockReportSilentFallback.mock.calls[0][1] as { extra: Record<string, unknown> }
    ).extra;
    expect("workspaceId" in extraArg).toBe(false);
    expect(JSON.stringify(mockReportSilentFallback.mock.calls)).not.toContain(teamWsId);

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "indeterminate",
      reason: "workspace_check_failed",
    });
  });

  it("fails open with 200 { eligible: true } and unexpected_error log when Supabase throws", async () => {
    mockCreateClient.mockRejectedValue(new Error("boom"));

    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ eligible: true });
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ name: "Error", message: "boom" }),
      expect.objectContaining({ feature: "repo-eligibility", op: "unexpected-error" }),
    );
    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "indeterminate",
      reason: "unexpected_error",
    });
  });

  it("returns 403 github_identity_required when caller has no GitHub login", async () => {
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: true, login: null });

    const res = await POST(makeRequest());
    expect(res.status).toBe(403);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body.code).toBe(GITHUB_IDENTITY_REQUIRED_CODE);
    expect(mockCheckCustomerPreRedirectEligibility).not.toHaveBeenCalled();

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(Object.keys(logs[0][0]).sort()).toEqual(["event", "outcome", "reason"]);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "identity_required",
      reason: "no_github_identity",
    });
  });

  it("fails open with 200 { eligible: true } (no indeterminate key) when identity lookup degrades", async () => {
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: false });

    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({ eligible: true });
    expect("indeterminate" in body).toBe(false);

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(Object.keys(logs[0][0]).sort()).toEqual(["event", "outcome", "reason"]);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "indeterminate",
      reason: "identity_degraded",
    });
  });

  it("returns 200 { eligible: false, code: connect_not_eligible } when customer predicate returns not_eligible", async () => {
    mockCheckCustomerPreRedirectEligibility.mockResolvedValue({
      status: "not_eligible",
    });

    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({ eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE });
    expect(mockCheckCustomerPreRedirectEligibility).toHaveBeenCalledWith(
      "customer",
      "synth-user",
      expect.any(AbortSignal),
    );

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(Object.keys(logs[0][0]).sort()).toEqual(["event", "outcome", "reason"]);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "not_eligible",
      reason: "not_bound",
    });
  });

  it("fails open with strictly { eligible: true } when eligibility check is indeterminate (e.g. uninstalled_allowed_account) and logs zero PII", async () => {
    mockCheckCustomerPreRedirectEligibility.mockResolvedValue({
      status: "indeterminate",
      reason: "uninstalled_allowed_account",
    });

    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({ eligible: true });
    expect("indeterminate" in body).toBe(false);

    const logs = getEligibilityWarnLogs();
    expect(logs).toHaveLength(1);
    expect(Object.keys(logs[0][0]).sort()).toEqual(["event", "outcome", "reason"]);
    expect(logs[0][0]).toEqual({
      event: "connect_eligibility_check",
      outcome: "indeterminate",
      reason: "uninstalled_allowed_account",
    });
    expect(JSON.stringify(logs[0][0])).not.toContain("synth-user");
    expect(JSON.stringify(logs[0][0])).not.toContain("00000000-0000-4000-8000");
  });
});
