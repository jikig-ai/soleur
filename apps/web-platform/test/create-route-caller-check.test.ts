import { describe, test, expect, vi, beforeEach } from "vitest";

// POST /api/repo/create — Start Fresh only creates a repository the caller can
// then connect (authorization hardening on the repo-setup path). Checks run in
// order: quiet window → workspace-owner gate → installation (400 when none) →
// caller's GitHub login → create check. The create check itself is covered in
// test/github-app-repo-authz.test.ts; here it is mocked.

const {
  mockGetUser,
  mockRpc,
  mockServiceFrom,
  mockResolveActiveWorkspace,
  mockResolveInstallationIdForWorkspace,
  mockResolveGithubLoginForUser,
  mockCheckCallerCanCreateRepoUnder,
  mockCreateRepo,
  mockQuietWindowRefusal,
  mockReportSilentFallback,
  mockLoggerWarn,
  mockAssertCustomerInstallationBound,
  calls,
} = vi.hoisted(() => ({
  mockGetUser: vi.fn(),
  mockRpc: vi.fn(),
  mockServiceFrom: vi.fn(),
  mockResolveActiveWorkspace: vi.fn(),
  mockResolveInstallationIdForWorkspace: vi.fn(),
  mockResolveGithubLoginForUser: vi.fn(),
  mockCheckCallerCanCreateRepoUnder: vi.fn(),
  mockCreateRepo: vi.fn(),
  mockQuietWindowRefusal: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockLoggerWarn: vi.fn(),
  mockAssertCustomerInstallationBound: vi.fn(),
  calls: [] as string[],
}));

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({
    auth: { getUser: mockGetUser },
    rpc: (...a: unknown[]) => {
      calls.push("owner-gate");
      return mockRpc(...a);
    },
  }),
  createServiceClient: () => ({
    from: mockServiceFrom,
    auth: { admin: { getUserById: vi.fn() } },
  }),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: () => ({ valid: true, origin: "https://app.soleur.ai" }),
  rejectCsrf: vi.fn(),
}));

vi.mock("@/server/quiet-window-http", () => ({
  quietWindowRefusal: (...a: unknown[]) => {
    calls.push("quiet-window");
    return mockQuietWindowRefusal(...a);
  },
}));

vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: (...a: unknown[]) => {
    calls.push("active-workspace");
    return mockResolveActiveWorkspace(...a);
  },
}));

vi.mock("@/server/resolve-installation-id-for-workspace", () => ({
  resolveInstallationIdForWorkspace: (...a: unknown[]) => {
    calls.push("installation");
    return mockResolveInstallationIdForWorkspace(...a);
  },
}));

vi.mock("@/server/github-login", () => ({
  resolveGithubLoginForUser: (...a: unknown[]) => {
    calls.push("identity");
    return mockResolveGithubLoginForUser(...a);
  },
}));

vi.mock("@/server/github-app", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github-app")>()),
  checkCallerCanCreateRepoUnder: (...a: unknown[]) => {
    calls.push("create-check");
    return mockCheckCallerCanCreateRepoUnder(...a);
  },
  createRepo: (...a: unknown[]) => {
    calls.push("create");
    return mockCreateRepo(...a);
  },
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));
vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: (...a: unknown[]) => {
    calls.push("binding");
    return mockAssertCustomerInstallationBound(...a);
  },
}));


vi.mock("@/server/logger", () => {
  const log = { warn: mockLoggerWarn, error: vi.fn(), info: vi.fn(), debug: vi.fn() };
  return { default: log, createChildLogger: () => ({ ...log, warn: vi.fn() }) };
});

vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => `hash:${id}`,
}));

vi.mock("@sentry/nextjs", () => ({
  addBreadcrumb: vi.fn(),
  captureException: vi.fn(),
}));

import { POST } from "../app/api/repo/create/route";
import {
  _resetRepoBindRateLimitsForTesting,
  recordRepoConnectRefusal,
} from "@/server/repo-bind-rate-limit";
import { InstallationNotBoundError } from "../server/github/installation-errors";
import {
  INSTALLATION_NOT_BOUND_CODE,
  INSTALLATION_NOT_BOUND_ERROR,
} from "../lib/repo-connect-codes";

beforeEach(() => {
  _resetRepoBindRateLimitsForTesting();
});

const CALLER_LOGIN = "synthetic-caller";

function makeRequest(body: Record<string, unknown> = { name: "synthetic-repo", private: true }) {
  return new Request("https://app.soleur.ai/api/repo/create", {
    method: "POST",
    headers: { "Content-Type": "application/json", Origin: "https://app.soleur.ai" },
    body: JSON.stringify(body),
  });
}

describe("POST /api/repo/create — caller check", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    calls.length = 0;
    mockGetUser.mockResolvedValue({ data: { user: { id: "user-1" } } });
    mockQuietWindowRefusal.mockResolvedValue(null);
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: "user-1" });
    mockRpc.mockResolvedValue({ data: true, error: null });
    mockResolveInstallationIdForWorkspace.mockResolvedValue(42);
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: true, login: CALLER_LOGIN });
    mockAssertCustomerInstallationBound.mockResolvedValue(undefined);
    mockCheckCallerCanCreateRepoUnder.mockResolvedValue({
      status: "allowed",
      reasonClass: "personal-owner",
    });
    mockCreateRepo.mockResolvedValue({
      repoUrl: "https://github.com/synthetic-caller/synthetic-repo",
      fullName: "synthetic-caller/synthetic-repo",
    });
  });

  test("checks run in order: quiet window, owner gate, installation, identity, create check, create", async () => {
    const res = await POST(makeRequest());
    expect(res.status).toBe(200);
    expect(calls).toEqual([
      "quiet-window",
      "active-workspace",
      "owner-gate",
      "installation",
      "identity",
      "binding",
      "create-check",
      "create",
    ]);
  });

  test("an unbound installation stops after identity and before the create check", async () => {
    mockAssertCustomerInstallationBound.mockRejectedValue(
      new InstallationNotBoundError(42),
    );

    const res = await POST(makeRequest());

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_NOT_BOUND_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(calls).toEqual([
      "quiet-window",
      "active-workspace",
      "owner-gate",
      "installation",
      "identity",
      "binding",
    ]);
    expect(mockCheckCallerCanCreateRepoUnder).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("the owner gate and the installation refer to the same resolved workspace", async () => {
    const TEAM_WORKSPACE_ID = "11111111-2222-3333-4444-555555555555";
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: TEAM_WORKSPACE_ID });

    await POST(makeRequest());
    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: TEAM_WORKSPACE_ID,
      p_user_id: "user-1",
    });
    expect(mockResolveInstallationIdForWorkspace.mock.calls[0][0]).toBe(TEAM_WORKSPACE_ID);
  });

  test("allowed: the create check gets the workspace installation, the caller's login and a 20 s signal, then createRepo runs", async () => {
    const timeoutSpy = vi.spyOn(AbortSignal, "timeout");
    try {
      const res = await POST(makeRequest());
      expect(res.status).toBe(200);
      expect(mockCheckCallerCanCreateRepoUnder).toHaveBeenCalledWith("customer", {
        installationId: 42,
        callerLogin: CALLER_LOGIN,
        signal: expect.any(AbortSignal),
      });
      expect(timeoutSpy).toHaveBeenCalledWith(20_000);
      expect(mockCreateRepo).toHaveBeenCalledWith("customer", 42, "synthetic-repo", true);
    } finally {
      timeoutSpy.mockRestore();
    }
  });

  test("a non-owner of the active workspace gets setup's 403 and nothing is created", async () => {
    mockRpc.mockResolvedValue({ data: false, error: null });

    const res = await POST(makeRequest());
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: "Only the workspace owner can connect a repository.",
    });
    expect(mockCreateRepo).not.toHaveBeenCalled();
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalled();
    expect(mockCheckCallerCanCreateRepoUnder).not.toHaveBeenCalled();
  });

  test("the owner-gate RPC failing answers 500 and nothing is created", async () => {
    mockRpc.mockResolvedValue({ data: null, error: { message: "synthetic rpc failure" } });

    const res = await POST(makeRequest());
    expect(res.status).toBe(500);
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("blocks with 429 before quiet-window or DB checks once cross-route refusal budget is exhausted (#14373)", async () => {
    for (let i = 0; i < 10; i += 1) recordRepoConnectRefusal("user-1");

    for (let i = 0; i < 6; i += 1) {
      const res = await POST(makeRequest());
      expect(res.status).toBe(429);
      expect(Number(res.headers.get("Retry-After"))).toBeGreaterThan(60);
    }
    expect(calls).toEqual([]);
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("records create-denied, customerBindingErrorCode, and InstallationNotBoundError toward the refusal cap without charging identity-required (#14373)", async () => {
    const { InstallationNotBoundError } = await import("@/server/github/installation-errors");

    // 1. identity-required does NOT charge; create-denied DOES charge
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockResolveGithubLoginForUser.mockResolvedValueOnce({ ok: true, login: null });
    expect((await POST(makeRequest())).status).toBe(403);

    mockCheckCallerCanCreateRepoUnder.mockResolvedValueOnce({
      status: "denied",
      reasonClass: "not-admin",
    });
    expect((await POST(makeRequest())).status).toBe(403);

    calls.length = 0;
    expect((await POST(makeRequest())).status).toBe(429);
    expect(calls).toEqual([]);

    // 2. customerBindingErrorCode charges refusal cap
    _resetRepoBindRateLimitsForTesting();
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockAssertCustomerInstallationBound.mockRejectedValueOnce(new InstallationNotBoundError(42));
    expect((await POST(makeRequest())).status).toBe(403);
    expect((await POST(makeRequest())).status).toBe(429);

    // 3. InstallationNotBoundError thrown by checkCallerCanCreateRepoUnder charges refusal cap
    _resetRepoBindRateLimitsForTesting();
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockCheckCallerCanCreateRepoUnder.mockRejectedValueOnce(new InstallationNotBoundError(42));
    expect((await POST(makeRequest())).status).toBe(403);
    expect((await POST(makeRequest())).status).toBe(429);

    // 4. InstallationNotBoundError thrown by createRepo charges refusal cap
    _resetRepoBindRateLimitsForTesting();
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-1");
    mockCreateRepo.mockRejectedValueOnce(new InstallationNotBoundError(42));
    expect((await POST(makeRequest())).status).toBe(403);
    expect((await POST(makeRequest())).status).toBe(429);
  });

  test("the active workspace failing to resolve answers 503 before the owner gate", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: false, reason: "db-error" });

    const res = await POST(makeRequest());
    expect(res.status).toBe(503);
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("an email-only user with no installation keeps the 400 not-installed answer before any identity read", async () => {
    mockResolveInstallationIdForWorkspace.mockResolvedValue(null);
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: true, login: null });

    const res = await POST(makeRequest());
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({
      error: "GitHub App not installed. Please install the app first.",
    });
    expect(mockResolveGithubLoginForUser).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("a degraded identity read answers 500 and nothing is created", async () => {
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: false });

    const res = await POST(makeRequest());
    expect(res.status).toBe(500);
    expect(await res.json()).toEqual({ error: "Failed to resolve GitHub identity" });
    expect(mockCheckCallerCanCreateRepoUnder).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("the login is read through the shared resolver under the repo-create feature", async () => {
    await POST(makeRequest());
    expect(mockResolveGithubLoginForUser).toHaveBeenCalledWith(
      expect.anything(),
      "user-1",
      "repo-create",
    );
  });

  test("a caller with no GitHub login gets 403 github_identity_required and nothing is created", async () => {
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: true, login: null });

    const res = await POST(makeRequest());
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: "Connect your GitHub account before connecting a repository.",
      code: "github_identity_required",
    });
    expect(mockCheckCallerCanCreateRepoUnder).not.toHaveBeenCalled();
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("denied: 403 repo_access_denied, one warn line with the reason class, nothing created", async () => {
    mockCheckCallerCanCreateRepoUnder.mockResolvedValue({
      status: "denied",
      reasonClass: "org-not-admin",
    });

    const res = await POST(makeRequest());
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error:
        "Your GitHub account can't create a repository where the Soleur GitHub App is installed. Nothing was created. Connect an existing repository you can make changes to instead.",
      code: "repo_access_denied",
    });
    expect(mockCreateRepo).not.toHaveBeenCalled();
    expect(mockLoggerWarn).toHaveBeenCalledTimes(1);
    expect(mockLoggerWarn.mock.calls[0][0]).toMatchObject({
      outcome: "create-denied",
      reasonClass: "org-not-admin",
      userIdHash: "hash:user-1",
    });
    expect(JSON.stringify(mockLoggerWarn.mock.calls[0])).not.toContain(CALLER_LOGIN);
  });

  test("indeterminate: 503 with Retry-After 30 and one tagged message-path report, nothing created", async () => {
    mockCheckCallerCanCreateRepoUnder.mockResolvedValue({
      status: "indeterminate",
      reasonClass: "org-check-fault",
    });

    const res = await POST(makeRequest());
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("30");
    expect(await res.json()).toEqual({
      error:
        "We couldn't check with GitHub whether your account can create a repository here. Nothing was created. Try again in a minute.",
    });
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback.mock.calls[0][0]).toBeNull();
    expect(mockReportSilentFallback.mock.calls[0][1]).toMatchObject({
      feature: "repo-create",
      op: "caller-create-indeterminate",
      tags: { stage: "org-check-fault" },
    });
    expect(mockCreateRepo).not.toHaveBeenCalled();
  });

  test("a quiet-window refusal answers before the owner gate", async () => {
    mockQuietWindowRefusal.mockResolvedValue(
      new Response(JSON.stringify({ code: "quiet_window" }), { status: 503 }),
    );

    const res = await POST(makeRequest());
    expect(res.status).toBe(503);
    expect(calls).toEqual(["quiet-window"]);
  });
});
