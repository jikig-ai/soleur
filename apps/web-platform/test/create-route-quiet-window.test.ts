import { describe, test, expect, vi, beforeEach } from "vitest";
import type { NewAgentSessionsPausedRead } from "@/lib/feature-flags/server";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";

// Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// POST /api/repo/create must register `trackSessionStart()` strictly BEFORE
// `quietWindowRefusal`, release it in `finally` on refusal/success/throw, and
// fail closed (503) on authoritative paused:true, unknown flag, or synthetic exemption.

const {
  mockReadPausedDetailed,
  mockVerifiedUserId,
  mockValidateOrigin,
  mockRpc,
  mockResolveActiveWorkspace,
  mockResolveInstallationId,
  mockResolveGithubLogin,
  mockCustomerBindingErrorCode,
  mockCheckCallerCanCreateRepoUnder,
  mockCreateRepo,
} = vi.hoisted(() => ({
  mockReadPausedDetailed: vi.fn<() => Promise<NewAgentSessionsPausedRead>>(),
  mockVerifiedUserId: vi.fn(),
  mockValidateOrigin: vi.fn(),
  mockRpc: vi.fn(),
  mockResolveActiveWorkspace: vi.fn(),
  mockResolveInstallationId: vi.fn(),
  mockResolveGithubLogin: vi.fn(),
  mockCustomerBindingErrorCode: vi.fn(),
  mockCheckCallerCanCreateRepoUnder: vi.fn(),
  mockCreateRepo: vi.fn(),
}));

vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  readNewAgentSessionsPausedDetailed: mockReadPausedDetailed,
}));
vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: (...a: unknown[]) => mockValidateOrigin(...a),
  rejectCsrf: () => new Response(JSON.stringify({ error: "forbidden" }), { status: 403 }),
}));
vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({ rpc: mockRpc }),
  createServiceClient: () => ({}),
}));
vi.mock("@/server/request-auth", () => ({
  verifiedUserId: (...a: unknown[]) => mockVerifiedUserId(...a),
}));
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: (...a: unknown[]) => mockResolveActiveWorkspace(...a),
}));
vi.mock("@/server/resolve-installation-id-for-workspace", () => ({
  resolveInstallationIdForWorkspace: (...a: unknown[]) => mockResolveInstallationId(...a),
}));
vi.mock("@/server/github-login", () => ({
  resolveGithubLoginForUser: (...a: unknown[]) => mockResolveGithubLogin(...a),
}));
vi.mock("@/server/repo-connect-responses", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/repo-connect-responses")>()),
  customerBindingErrorCode: (...a: unknown[]) => mockCustomerBindingErrorCode(...a),
}));
vi.mock("@/server/github-app", () => ({
  checkCallerCanCreateRepoUnder: (...a: unknown[]) => mockCheckCallerCanCreateRepoUnder(...a),
  createRepo: (...a: unknown[]) => mockCreateRepo(...a),
  GitHubApiError: class extends Error {
    statusCode: number;
    constructor(msg: string, statusCode: number) {
      super(msg);
      this.statusCode = statusCode;
    }
  },
}));
vi.mock("@/server/logger", () => {
  const noop = { warn: vi.fn(), error: vi.fn(), info: vi.fn(), debug: vi.fn() };
  return { default: noop, createChildLogger: vi.fn(() => noop) };
});
vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
  warnSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: vi.fn(),
  infoSilentFallback: vi.fn(),
}));
vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => `h:${id}`,
}));
vi.mock("@sentry/nextjs", () => ({
  captureException: vi.fn(),
}));

import { POST } from "../app/api/repo/create/route";
import {
  QUIET_WINDOW_MESSAGE,
  inFlightStartCount,
  __resetQuietWindowCountersForTests,
} from "@/server/quiet-window";

function makeRequest(body: unknown) {
  return new Request("https://app.soleur.ai/api/repo/create", {
    method: "POST",
    headers: { Origin: "https://app.soleur.ai" },
    body: JSON.stringify(body),
  });
}

describe("POST /api/repo/create — fail-closed quiet-window & in-flight tracking (Ref #14081)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    _resetRepoBindRateLimitsForTesting();
    __resetQuietWindowCountersForTests();
    mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: false });
    mockValidateOrigin.mockReturnValue({ valid: true, origin: "https://app.soleur.ai" });
    mockVerifiedUserId.mockResolvedValue("11111111-1111-4111-8111-111111111111");
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "11111111-1111-4111-8111-111111111111",
    });
    mockRpc.mockResolvedValue({ data: true, error: null });
    mockResolveInstallationId.mockResolvedValue(42);
    mockResolveGithubLogin.mockResolvedValue({ ok: true, login: "synthetic-owner" });
    mockCustomerBindingErrorCode.mockResolvedValue(null);
    mockCheckCallerCanCreateRepoUnder.mockResolvedValue({ status: "allowed" });
    mockCreateRepo.mockResolvedValue({ url: "https://github.com/acme/new-repo", name: "new-repo" });
  });

  test("authoritative paused:true -> 503; tracks in-flight start BEFORE gate and releases in finally", async () => {
    let seenDuringGate = -1;
    mockReadPausedDetailed.mockImplementation(async () => {
      seenDuringGate = inFlightStartCount();
      return { status: "authoritative", paused: true };
    });

    const res = await POST(makeRequest({ name: "new-repo", private: true }));

    expect(seenDuringGate).toBeGreaterThanOrEqual(1);
    expect(inFlightStartCount()).toBe(0);
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("300");
    expect(await res.json()).toEqual({ error: QUIET_WINDOW_MESSAGE, code: "quiet_window" });
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("unknown flag fails CLOSED (503) and releases in-flight count", async () => {
    mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason: "no-client" });

    const res = await POST(makeRequest({ name: "new-repo", private: true }));

    expect(res.status).toBe(503);
    expect(inFlightStartCount()).toBe(0);
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("authoritative paused:false -> 200; tracks in-flight start during createRepo and releases on completion", async () => {
    let seenDuringCreate = -1;
    mockCreateRepo.mockImplementation(async () => {
      seenDuringCreate = inFlightStartCount();
      return { url: "https://github.com/acme/new-repo", name: "new-repo" };
    });

    const res = await POST(makeRequest({ name: "new-repo", private: true }));

    expect(res.status).toBe(200);
    expect(seenDuringCreate).toBeGreaterThanOrEqual(1);
    expect(inFlightStartCount()).toBe(0);
  });

  test("unexpected throw inside handler still releases in-flight start in finally", async () => {
    mockCheckCallerCanCreateRepoUnder.mockRejectedValue(new Error("unexpected boom"));

    await expect(POST(makeRequest({ name: "new-repo", private: true }))).rejects.toThrow(
      "unexpected boom",
    );
    expect(inFlightStartCount()).toBe(0);
  });

  test("synthetic exemption is disabled: QUIET_WINDOW_EXEMPT_USER_ID still returns 503 and releases in-flight count", async () => {
    const exempt = "11111111-1111-4111-8111-111111111111";
    const original = process.env.QUIET_WINDOW_EXEMPT_USER_ID;
    process.env.QUIET_WINDOW_EXEMPT_USER_ID = exempt;
    try {
      mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: true });
      const res = await POST(makeRequest({ name: "new-repo", private: true }));
      expect(res.status).toBe(503);
      expect(inFlightStartCount()).toBe(0);
      expect(mockCreateRepo).not.toHaveBeenCalled();
    } finally {
      if (original === undefined) delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
      else process.env.QUIET_WINDOW_EXEMPT_USER_ID = original;
    }
  });

  test("unauthenticated still returns 401 before tracking", async () => {
    mockVerifiedUserId.mockResolvedValue(null);
    const res = await POST(makeRequest({ name: "new-repo", private: true }));
    expect(res.status).toBe(401);
    expect(inFlightStartCount()).toBe(0);
  });
});
