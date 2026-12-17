import { describe, test, expect, vi, beforeEach } from "vitest";

// ---------------------------------------------------------------------------
// Mock modules BEFORE importing the route handler
// ---------------------------------------------------------------------------

const mockGetUser = vi.fn();
const mockServiceFrom = vi.fn();
const mockAdminGetUserById = vi.fn();
const mockRpc = vi.fn();
const mockUsersUpdate = vi.fn();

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

vi.mock("@/server/logger", () => ({
  default: { warn: vi.fn(), error: vi.fn(), info: vi.fn() },
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/github-app", () => ({
  verifyInstallationOwnership: vi.fn(),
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

import { POST } from "../app/api/repo/install/route";
import { verifyInstallationOwnership as mockVerifyOwnership } from "../server/github-app";
import { reportSilentFallback as mockReportSilentFallback } from "../server/observability";
import { resolveActiveWorkspace as mockResolveActiveWorkspace } from "../server/workspace-resolver";
import { writeRepoColsToWorkspace as mockWriteRepoColsToWorkspace } from "../server/workspace-repo-mirror";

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

/** Mock the stored users.github_username (written only by the GitHub OAuth callback). */
function mockStoredGithubUsername(login: string | null) {
  mockServiceFrom.mockReturnValue({
    select: () => ({
      eq: () => ({
        single: async () => ({ data: { github_username: login }, error: null }),
      }),
    }),
    update: mockUsersUpdate,
  });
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
      { throwOnError: true },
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
    expect(mockVerifyOwnership).toHaveBeenCalledWith(100, "bob");
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-email-only",
      { github_installation_id: 100 },
      { throwOnError: true },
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
      error: "Installation does not belong to your GitHub account",
      status: 403,
    });

    const res = await POST(makeRequest({ installationId: 999 }));
    expect(res.status).toBe(403);
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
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
      expect.anything(),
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
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.objectContaining({ message: "GitHub identity lookup failed" }),
      expect.objectContaining({ feature: "repo-install", op: "read-github-identity" }),
    );
    expect(mockVerifyOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("empty provider user_name falls back to the stored github_username", async () => {
    mockIdentitiesQuery("user-empty", [{ provider: "github", identity_data: { user_name: "" } }]);
    mockStoredGithubUsername("bob");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockVerifyOwnership).toHaveBeenCalledWith(100, "bob");
  });

  test("getUserById fails but a stored github_username exists: verified against the stored login", async () => {
    mockAdminGetUserById.mockResolvedValue({ data: null, error: { message: "gotrue down" } });
    mockStoredGithubUsername("bob");

    const res = await POST(makeRequest({ installationId: 100 }));
    expect(res.status).toBe(200);
    expect(mockVerifyOwnership).toHaveBeenCalledWith(100, "bob");
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  test("missing users row is a broken invariant: 500 and Sentry, not an identity prompt", async () => {
    mockIdentitiesQuery("user-no-row", []);
    mockServiceFrom.mockReturnValue({
      select: () => ({
        eq: () => ({
          single: async () => ({ data: null, error: { code: "PGRST116", message: "0 rows" } }),
        }),
      }),
      update: mockUsersUpdate,
    });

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
    mockServiceFrom.mockReturnValue({
      select: () => ({
        eq: () => ({
          single: async () => ({ data: null, error: { code: "08006", message: "connection failure" } }),
        }),
      }),
      update: mockUsersUpdate,
    });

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
    expect(mockVerifyOwnership).toHaveBeenCalledWith(100, "carol");
    expect(mockVerifyOwnership).not.toHaveBeenCalledWith(100, "bob");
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
