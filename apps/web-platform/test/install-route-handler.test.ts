import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

// ---------------------------------------------------------------------------
// Mock modules BEFORE importing the route handler
// ---------------------------------------------------------------------------

const mockGetUser = vi.fn();
const mockServiceFrom = vi.fn();
const mockAdminGetUserById = vi.fn();
const mockRpc = vi.fn();
const mockUsersUpdate = vi.fn();
const { mockAssertCustomerInstallationBound } = vi.hoisted(() => ({
  mockAssertCustomerInstallationBound: vi.fn(),
}));
afterEach(() => {
  mockAssertCustomerInstallationBound.mockReset();
});

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({
    auth: { getUser: mockGetUser },
    rpc: mockRpc,
  }),
  createServiceClient: () => ({
    from: mockServiceFrom,
    auth: { admin: { getUserById: mockAdminGetUserById } },
  }),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: () => ({ valid: true, origin: "https://app.soleur.ai" }),
  rejectCsrf: vi.fn(),
}));

vi.mock("@/server/logger", () => {
  const log = { warn: vi.fn(), error: vi.fn(), info: vi.fn(), debug: vi.fn() };
  return { default: log, createChildLogger: () => log };
});

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/github-app", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github-app")>()),
  verifyInstallationOwnership: vi.fn(),
}));
vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: mockAssertCustomerInstallationBound,
}));


vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => `hash:${id}`,
}));

// ADR-044 PR-2: the install write lands on the active `workspaces` row via the
// service client. resolveActiveWorkspace defaults to the solo identity
// (workspaceId === user.id); writeRepoColsToWorkspace is the authoritative write.
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: vi.fn(),
}));
vi.mock("@/server/workspace-repo-mirror", () => ({
  writeRepoColsToWorkspace: vi.fn(),
}));
// The binding authority, used when the active workspace already has a
// repository (G1). Its logic is covered in test/reachable-installations.test.ts.
vi.mock("@/server/reachable-installations", () => ({
  BINDING_AUTHORITY_DEADLINE_MS: 20_000,
  checkBindingAuthority: vi.fn(),
}));

import { POST } from "../app/api/repo/install/route";
import {
  _resetRepoBindRateLimitsForTesting,
  recordRepoConnectRefusal,
} from "@/server/repo-bind-rate-limit";
import {
  INSTALLATION_FAULT_ERROR,
  INSTALLATION_REFUSAL_ERROR,
  verifyInstallationOwnership as mockVerifyOwnership,
} from "../server/github-app";
import { reportSilentFallback as mockReportSilentFallback } from "../server/observability";
import { InstallationNotBoundError } from "../server/github/installation-errors";
import { INSTALLATION_NOT_BOUND_CODE } from "../lib/repo-connect-codes";
import { resolveActiveWorkspace as mockResolveActiveWorkspace } from "../server/workspace-resolver";
import { writeRepoColsToWorkspace as mockWriteRepoColsToWorkspace } from "../server/workspace-repo-mirror";
import { checkBindingAuthority as mockCheckBindingAuthority } from "../server/reachable-installations";

beforeEach(() => {
  _resetRepoBindRateLimitsForTesting();
});

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function makeRequest(body: Record<string, unknown>) {
  return new Request("https://app.soleur.ai/api/repo/install", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Origin: "https://app.soleur.ai",
    },
    body: JSON.stringify(body),
  });
}

// The active workspace's repo_url (null: no repository connected yet).
let workspaceRepoUrl: string | null = null;
let workspaceRepoUrlError: { message: string } | null = null;

/** The `workspaces.repo_url` read the route makes before writing the installation. */
function workspacesTable() {
  return {
    select: () => ({
      eq: () => ({
        maybeSingle: async () => ({
          data: workspaceRepoUrlError ? null : { repo_url: workspaceRepoUrl },
          error: workspaceRepoUrlError,
        }),
      }),
    }),
  };
}

/** Mock the stored users.github_username (written only by the GitHub OAuth callback). */
function mockStoredGithubUsername(login: string | null) {
  mockServiceFrom.mockImplementation((table: string) =>
    table === "workspaces"
      ? workspacesTable()
      : {
          select: () => ({
            eq: () => ({
              single: async () => ({ data: { github_username: login }, error: null }),
            }),
          }),
          update: mockUsersUpdate,
        },
  );
}

/** Mock the admin getUserById response with the given identities list. */
function mockIdentitiesQuery(
  userId: string,
  identities: Array<{ provider: string; identity_data: Record<string, unknown> }> | null,
) {
  mockAdminGetUserById.mockResolvedValue({
    data: {
      user: identities === null ? null : { id: userId, identities },
    },
  });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("POST /api/repo/install — identity resolution", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    workspaceRepoUrl = null;
    workspaceRepoUrlError = null;
    (mockVerifyOwnership as ReturnType<typeof vi.fn>).mockResolvedValue({
      verified: true,
    });
    // Active workspace resolves to the solo identity by default.
    vi.mocked(mockResolveActiveWorkspace).mockImplementation(
      async (userId: string) => ({ ok: true, workspaceId: userId }) as never,
    );
    // Owner-gate rpc("is_workspace_owner") passes by default.
    mockRpc.mockResolvedValue({ data: true, error: null });
    // Authoritative workspaces write succeeds by default.
    vi.mocked(mockWriteRepoColsToWorkspace).mockResolvedValue(undefined as never);
    // No stored github_username by default.
    mockStoredGithubUsername(null);
  });

  test("succeeds when user.identities is null but admin API has GitHub record", async () => {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id: "user-abc",
          identities: null,
          app_metadata: { providers: ["email", "github"] },
        },
      },
    });

    mockIdentitiesQuery("user-abc", [
      { provider: "email", identity_data: {} },
      { provider: "github", identity_data: { user_name: "deruelle" } },
    ]);

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);

    // ADR-044 PR-2: the installation lands on the active workspaces row, keyed
    // on the resolved solo id (=== user.id) — NOT via users.update.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-abc",
      { github_installation_id: 100 },
      { throwOnError: true, match: { repo_url: null } },
    );
  });

  test("email-only user with no verified GitHub login: 403 github_identity_required, no ownership call, no write", async () => {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id: "user-xyz",
          identities: null,
          app_metadata: { providers: ["email"] },
        },
      },
    });

    mockIdentitiesQuery("user-xyz", [
      { provider: "email", identity_data: {} },
    ]);

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(403);
    expect((await res.json()).code).toBe("github_identity_required");
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("succeeds when admin API returns GitHub identity (standard flow)", async () => {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id: "user-def",
          identities: [
            { provider: "github", identity_data: { user_name: "alice" } },
          ],
          app_metadata: { providers: ["github"] },
        },
      },
    });

    mockIdentitiesQuery("user-def", [
      { provider: "github", identity_data: { user_name: "alice" } },
    ]);

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);
  });

  test("email-first user with a stored github_username: ownership verified against that login", async () => {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id: "user-email-only",
          identities: null,
          app_metadata: { providers: ["email"] },
        },
      },
    });

    mockIdentitiesQuery("user-email-only", null);
    mockStoredGithubUsername("bob");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockVerifyOwnership).toHaveBeenCalledWith(
      "customer",
      100,
      "bob",
      expect.any(AbortSignal),
    );
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-email-only",
      { github_installation_id: 100 },
      { throwOnError: true, match: { repo_url: null } },
    );
  });

  test("email-first user whose stored login does not own the installation: refused, no write", async () => {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id: "user-email-only-2",
          identities: null,
          app_metadata: { providers: ["email"] },
        },
      },
    });

    mockIdentitiesQuery("user-email-only-2", null);
    mockStoredGithubUsername("bob");
    (mockVerifyOwnership as ReturnType<typeof vi.fn>).mockResolvedValue({
      verified: false,
      error: INSTALLATION_REFUSAL_ERROR,
      status: 403,
    });

    const res = await POST(makeRequest({ installationId: 999 }));
    expect(res.status).toBe(403);
    // The one shared refusal body, whatever the reason.
    expect(await res.json()).toEqual({
      error: INSTALLATION_REFUSAL_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("an upstream fault while verifying the installation: the shared 502 body with Retry-After 30, no write, no refusal charge (CTO T1)", async () => {
    for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal("user-email-only-2");
    mockGetUser.mockResolvedValue({
      data: { user: { id: "user-email-only-2" } },
    });
    mockIdentitiesQuery("user-email-only-2", [
      { provider: "github", identity_data: { user_name: "synthetic-caller" } },
    ]);
    (mockVerifyOwnership as ReturnType<typeof vi.fn>).mockResolvedValue({
      verified: false,
      error: INSTALLATION_FAULT_ERROR,
      status: 502,
    });

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(502);
    expect(res.headers.get("Retry-After")).toBe("30");
    expect(await res.json()).toEqual({ error: INSTALLATION_FAULT_ERROR });
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();

    // Upstream 502 fault does not increment the refusal cap
    const next = await POST(makeRequest({ installationId: 100 }));
    expect(next.status).toBe(502);
  });

  test("blocks with 429 before any identity/DB/GitHub work once the cross-route refusal budget is exhausted (#14373)", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: "user-capped" } } });
    for (let i = 0; i < 10; i += 1) recordRepoConnectRefusal("user-capped");

    // Repeated calls past the 5/min burst limit still return refusal Retry-After (> 60s),
    // proving refusal limiter runs before the consuming burst limiter.
    for (let i = 0; i < 6; i += 1) {
      const res = await POST(makeRequest({ installationId: 100 }));
      expect(res.status).toBe(429);
      expect(Number(res.headers.get("Retry-After"))).toBeGreaterThan(60);
    }
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("records refusal quota on every security refusal branch (binding-code, verify-403, authority-refuse, write InstallationNotBoundError) (#14373)", async () => {
    const { InstallationNotBoundError } = await import("@/server/github/installation-errors");
    const setupCaller = (id: string) => {
      _resetRepoBindRateLimitsForTesting();
      for (let i = 0; i < 9; i += 1) recordRepoConnectRefusal(id);
      mockGetUser.mockResolvedValue({ data: { user: { id } } });
      mockIdentitiesQuery(id, [
        { provider: "github", identity_data: { user_name: "synthetic-caller" } },
      ]);
    };

    // 1. customerBindingErrorCode refusal
    setupCaller("user-ref-1");
    mockAssertCustomerInstallationBound.mockRejectedValueOnce(new InstallationNotBoundError(100));
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(403);
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(429);

    // 2. verifyInstallationOwnership 403 refusal
    setupCaller("user-ref-2");
    (mockVerifyOwnership as ReturnType<typeof vi.fn>).mockResolvedValueOnce({
      verified: false,
      error: INSTALLATION_REFUSAL_ERROR,
      status: 403,
    });
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(403);
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(429);

    // 3. decideInstallationWriteForWorkspace security refusal
    setupCaller("user-ref-3");
    workspaceRepoUrl = "https://github.com/synthetic-org/synthetic-repo";
    vi.mocked(mockCheckBindingAuthority).mockResolvedValueOnce({ outcome: "not-visible" });
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(403);
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(429);

    // 4. write-boundary InstallationNotBoundError
    setupCaller("user-ref-4");
    workspaceRepoUrl = null;
    vi.mocked(mockWriteRepoColsToWorkspace).mockRejectedValueOnce(new InstallationNotBoundError(100));
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(403);
    expect((await POST(makeRequest({ installationId: 100 }))).status).toBe(429);
  });

  test("fails closed with no write when getUserById throws and no login is stored", async () => {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id: "user-crash",
          identities: null,
          app_metadata: { providers: ["email", "github"] },
        },
      },
    });

    mockAdminGetUserById.mockRejectedValue(
      new Error("localStorage is not defined"),
    );

    const res = await POST(makeRequest({ installationId: 100 }));
    // A failed identity lookup is an outage, not "no GitHub identity".
    expect(res.status).toBe(500);
    expect((await res.json()).code).toBeUndefined();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "repo-install", op: "read-github-identity" }),
    );
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("getUserById returns an error and no login is stored: 500 outage, not an identity prompt", async () => {
    mockAdminGetUserById.mockResolvedValue({ data: null, error: { message: "gotrue down" } });

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(500);
    expect((await res.json()).code).toBeUndefined();
    // Message path (null first argument) so the feature/op tags survive on
    // the Sentry event.
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "repo-install",
        op: "read-github-identity",
        message: expect.stringContaining("auth.admin.getUserById failed"),
      }),
    );
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("empty provider user_name falls back to the stored github_username", async () => {
    mockIdentitiesQuery("user-empty", [{ provider: "github", identity_data: { user_name: "" } }]);
    mockStoredGithubUsername("bob");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockVerifyOwnership).toHaveBeenCalledWith("customer", 100, "bob", expect.any(AbortSignal));
  });

  test("getUserById fails but a stored github_username exists: verified against the stored login", async () => {
    mockAdminGetUserById.mockResolvedValue({ data: null, error: { message: "gotrue down" } });
    mockStoredGithubUsername("bob");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockVerifyOwnership).toHaveBeenCalledWith("customer", 100, "bob", expect.any(AbortSignal));
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  test("missing users row is a broken invariant: 500 and Sentry, not an identity prompt", async () => {
    mockIdentitiesQuery("user-no-row", []);
    mockServiceFrom.mockImplementation((table: string) =>
      table === "workspaces"
        ? workspacesTable()
        : {
            select: () => ({
              eq: () => ({
                single: async () => ({ data: null, error: { code: "PGRST116", message: "0 rows" } }),
              }),
            }),
            update: mockUsersUpdate,
          },
    );

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(500);
    expect((await res.json()).code).toBeUndefined();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ code: "PGRST116" }),
      expect.objectContaining({ op: "read-github-username" }),
    );
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("users read error: 500, mirrored to Sentry, no GitHub identity prompt, no ownership call, no write", async () => {
    mockIdentitiesQuery("user-db-down", [
      { provider: "github", identity_data: { user_name: "carol" } },
    ]);
    mockServiceFrom.mockImplementation((table: string) =>
      table === "workspaces"
        ? workspacesTable()
        : {
            select: () => ({
              eq: () => ({
                single: async () => ({ data: null, error: { code: "08006", message: "connection failure" } }),
              }),
            }),
            update: mockUsersUpdate,
          },
    );

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(500);
    const body = await res.json();
    expect(body.code).toBeUndefined();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ code: "08006" }),
      expect.objectContaining({ feature: "repo-install", op: "read-github-username" }),
    );
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("provider GitHub identity takes precedence over a stored github_username", async () => {
    mockIdentitiesQuery("user-both", [
      { provider: "github", identity_data: { user_name: "carol" } },
    ]);
    mockStoredGithubUsername("bob");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockVerifyOwnership).toHaveBeenCalledWith("customer", 100, "carol", expect.any(AbortSignal));
    expect(mockVerifyOwnership).not.toHaveBeenCalledWith("customer", 100, "bob", expect.any(AbortSignal));
  });

  test("an unbound installation is refused before ownership verification or any write", async () => {
    mockIdentitiesQuery("user-unbound", [
      { provider: "github", identity_data: { user_name: "carol" } },
    ]);
    mockAssertCustomerInstallationBound.mockRejectedValue(
      new InstallationNotBoundError(100),
    );

    const res = await POST(makeRequest({ installationId: 100 }));

    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_REFUSAL_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  // --- ADR-044 PR-2: active-workspace resolution + owner-gate + write cutover ---

  function mockGithubUser(id: string) {
    mockGetUser.mockResolvedValue({
      data: {
        user: {
          id,
          identities: [
            { provider: "github", identity_data: { user_name: "alice" } },
          ],
          app_metadata: { providers: ["github"] },
        },
      },
    });
    mockIdentitiesQuery(id, [
      { provider: "github", identity_data: { user_name: "alice" } },
    ]);
  }

  test("returns 503 when the active workspace cannot be resolved (db-error)", async () => {
    mockGithubUser("user-503");
    vi.mocked(mockResolveActiveWorkspace).mockResolvedValue({
      ok: false,
      reason: "db-error",
    } as never);

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(503);
    // Fail-closed before any credential write.
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("returns 403 when the caller is not the workspace owner (owner-gate)", async () => {
    mockGithubUser("user-403");
    mockRpc.mockResolvedValue({ data: false, error: null });

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(403);
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("returns 500 when the workspaces write fails (fail-closed)", async () => {
    mockGithubUser("user-write-fail");
    vi.mocked(mockWriteRepoColsToWorkspace).mockRejectedValue(
      new Error("0-row no-op"),
    );

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(500);
    const body = await res.json();
    expect(body.error).toMatch(/failed to store/i);
  });

  test("never performs a users.update({ github_installation_id }) write", async () => {
    mockGithubUser("user-no-users-update");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    // The legacy users-row write must be gone — the only write goes through the
    // workspaces mirror. The users row is only READ (github_username), never updated.
    expect(mockUsersUpdate).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledTimes(1);
  });

  test("owner-gate rpc is invoked on the tenant client keyed on the active workspace", async () => {
    mockGithubUser("user-rpc-args");

    await POST(makeRequest({ installationId: 100 }));
    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: "user-rpc-args",
      p_user_id: "user-rpc-args",
    });
  });
});

describe("POST /api/repo/install — workspace that already has a repository (G1)", () => {
  const REPO_URL = "https://github.com/synthetic-org/synthetic-repo";

  beforeEach(() => {
    vi.clearAllMocks();
    workspaceRepoUrl = REPO_URL;
    workspaceRepoUrlError = null;
    mockGetUser.mockResolvedValue({ data: { user: { id: "user-g1" } } });
    mockIdentitiesQuery("user-g1", [
      { provider: "github", identity_data: { user_name: "synthetic-caller" } },
    ]);
    mockStoredGithubUsername(null);
    (mockVerifyOwnership as ReturnType<typeof vi.fn>).mockResolvedValue({ verified: true });
    vi.mocked(mockResolveActiveWorkspace).mockImplementation(
      async (userId: string) => ({ ok: true, workspaceId: userId }) as never,
    );
    mockRpc.mockResolvedValue({ data: true, error: null });
    vi.mocked(mockWriteRepoColsToWorkspace).mockResolvedValue({ written: true } as never);
    vi.mocked(mockCheckBindingAuthority).mockResolvedValue({ outcome: "owned", installId: 100 });
  });

  test("owned with the same installation id: a conditional write keyed on the unchanged repo_url and one shared deadline", async () => {
    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-g1",
      { github_installation_id: 100 },
      { throwOnError: true, match: { repo_url: REPO_URL } },
    );
    const verifySignal = (mockVerifyOwnership as ReturnType<typeof vi.fn>).mock.calls[0][3];
    const authorityArgs = vi.mocked(mockCheckBindingAuthority).mock.calls[0][1];
    expect(verifySignal).toBeInstanceOf(AbortSignal);
    expect(authorityArgs.signal).toBe(verifySignal);
    expect(authorityArgs).toMatchObject({
      owner: "synthetic-org",
      repo: "synthetic-repo",
      identity: { ok: true, login: "synthetic-caller" },
    });
  });

  test.each([
    ["no-write", { outcome: "no-write" }],
    ["not-visible", { outcome: "not-visible" }],
    ["owned by another installation", { outcome: "owned", installId: 77 }],
  ] as const)("%s: 403 installation_not_bound and no write", async (_label, result) => {
    vi.mocked(mockCheckBindingAuthority).mockResolvedValue(result as never);

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({
      error: INSTALLATION_REFUSAL_ERROR,
      code: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("a repo_url that does not parse strictly: 200 { ok: true }, no binding check, no write", async () => {
    workspaceRepoUrl = "https://github.com/synthetic-org/synthetic-repo/extra";

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockCheckBindingAuthority).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("inconclusive: 503 with Retry-After 30, one tagged report and no write", async () => {
    vi.mocked(mockCheckBindingAuthority).mockResolvedValue({ outcome: "indeterminate", stage: "lookup" });

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(503);
    expect(res.headers.get("Retry-After")).toBe("30");
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "repo-install",
        op: "caller-write-indeterminate",
        tags: { stage: "lookup" },
      }),
    );
  });

  test("the workspace repo_url read failing: 503 and no write", async () => {
    workspaceRepoUrlError = { message: "synthetic read failure" };

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(503);
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("a null repo_url writes only while repo_url is still NULL", async () => {
    workspaceRepoUrl = null;

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockCheckBindingAuthority).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-g1",
      { github_installation_id: 100 },
      { throwOnError: true, match: { repo_url: null } },
    );
  });
});
