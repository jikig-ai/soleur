import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

// ---------------------------------------------------------------------------
// Mock modules BEFORE importing the route handler
// ---------------------------------------------------------------------------

const mockGetUser = vi.fn();
const mockCreateClient = vi.fn();
const mockRpc = vi.fn();
const mockResolveActiveWorkspace = vi.fn();
const mockLoggerInfo = vi.fn();
const mockLoggerWarn = vi.fn();
const mockLoggerError = vi.fn();
const mockServiceFrom = vi.fn();
const mockAdminGetUserById = vi.fn();
const mockFindInstallationForLogin = vi.fn();
const mockVerifyInstallationOwnership = vi.fn();
const mockListInstallationRepos = vi.fn();
const mockResolveReachable = vi.fn();
const mockWriteRepoColsToWorkspace = vi.fn();
// ADR-044 / #14515: the stored-install short-circuit reads the caller's ACTIVE
// workspace via this resolver.
const mockResolveInstallationIdForWorkspace = vi.fn();
// The binding authority, used when the active workspace already has a
// repository (G1). Its logic is covered in test/reachable-installations.test.ts.
const mockResolveReachableDetailed = vi.fn();
const mockResolveOwningDetailed = vi.fn();
const { mockAssertCustomerInstallationBound, mockFilterBoundInstallationIds } =
  vi.hoisted(() => ({
    mockAssertCustomerInstallationBound: vi.fn(),
    mockFilterBoundInstallationIds: vi.fn(),
  }));
afterEach(() => {
  mockAssertCustomerInstallationBound.mockReset();
  mockFilterBoundInstallationIds.mockReset();
});
const mockReportSilentFallback = vi.fn();
const mockCreateServiceClient = vi.fn();

// createServiceClient intentionally omits `.rpc` so calling is_workspace_owner
// on the service_role client (which lacks EXECUTE per mig 098) fails structurally.
vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => {
    mockCreateClient();
    return {
      auth: { getUser: mockGetUser },
      rpc: mockRpc,
    };
  },
  createServiceClient: () => {
    mockCreateServiceClient();
    return {
      from: mockServiceFrom,
      auth: { admin: { getUserById: mockAdminGetUserById } },
    };
  },
}));

vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: (...args: unknown[]) =>
    mockResolveActiveWorkspace(...args),
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: () => ({ valid: true, origin: "https://app.soleur.ai" }),
  rejectCsrf: vi.fn(),
}));

vi.mock("@/server/logger", () => ({
  default: {
    warn: (...args: unknown[]) => mockLoggerWarn(...args),
    error: (...args: unknown[]) => mockLoggerError(...args),
    info: (...args: unknown[]) => mockLoggerInfo(...args),
  },
  createChildLogger: () => ({
    warn: (...args: unknown[]) => mockLoggerWarn(...args),
    error: (...args: unknown[]) => mockLoggerError(...args),
    info: (...args: unknown[]) => mockLoggerInfo(...args),
  }),
}));

vi.mock("@/server/github-app", () => ({
  findInstallationForLogin: (...args: unknown[]) =>
    mockFindInstallationForLogin(...args),
  verifyInstallationOwnership: (...args: unknown[]) =>
    mockVerifyInstallationOwnership(...args),
  listInstallationRepos: (...args: unknown[]) =>
    mockListInstallationRepos(...args),
}));

// Repo aggregation now flows through resolveReachableInstallationIds. By
// default we mirror the legacy single-install behavior: return the
// login-matched install so the existing listInstallationRepos mock drives the
// repo list. T14 overrides this to inject an org-membership install.
vi.mock("@/server/reachable-installations", () => ({
  resolveReachableInstallationIds: (...args: unknown[]) =>
    mockResolveReachable(...args),
  resolveReachableInstallationIdsDetailed: (...args: unknown[]) =>
    mockResolveReachableDetailed(...args),
  resolveOwningInstallationForRepoDetailed: (...args: unknown[]) =>
    mockResolveOwningDetailed(...args),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: (...args: unknown[]) => mockReportSilentFallback(...args),
}));
vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: mockAssertCustomerInstallationBound,
  filterBoundInstallationIds: mockFilterBoundInstallationIds,
}));


vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => `hash:${id}`,
}));

// writeRepoColsToWorkspace is dynamically imported by the route to persist the
// login-matched personal install onto the caller's SOLO workspace (ADR-044 PR-2).
vi.mock("@/server/workspace-repo-mirror", () => ({
  writeRepoColsToWorkspace: (...args: unknown[]) =>
    mockWriteRepoColsToWorkspace(...args),
}));

vi.mock("@/server/resolve-installation-id-for-workspace", () => ({
  resolveInstallationIdForWorkspace: (...args: unknown[]) =>
    mockResolveInstallationIdForWorkspace(...args),
}));

import { POST } from "../app/api/repo/detect-installation/route";
import { _resetRepoBindRateLimitsForTesting } from "@/server/repo-bind-rate-limit";
import { InstallationNotBoundError } from "../server/github/installation-errors";
import { INSTALLATION_NOT_BOUND_CODE } from "../lib/repo-connect-codes";

beforeEach(() => {
  _resetRepoBindRateLimitsForTesting();
});

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function makeRequest(extraHeaders?: Record<string, string>) {
  return new Request("https://app.soleur.ai/api/repo/detect-installation", {
    method: "POST",
    headers: { Origin: "https://app.soleur.ai", ...extraHeaders },
  });
}

// ADR-044 PR-2: the route READS `users` (`github_username`) and never WRITES
// it — the install write lives on `workspaces` via the mocked
// writeRepoColsToWorkspace helper. We therefore wire ONLY `.select` and
// deliberately omit `.update`: any residual `users.update({github_installation_id})`
// would throw `mock.update is not a function`, failing the test structurally.
type TableMockConfig = Record<string, { select?: unknown }>;

// Per-workspace repo_url map read before the installation write (G1), keyed on
// `.eq("id", workspaceId)` so active-workspace assertions cannot pass vacuously.
let workspaceRepoUrls: Record<string, string | null> = { "user-123": null };
let queriedWorkspaceIds: string[] = [];

function resetDefaultWorkspaceMocks() {
  workspaceRepoUrls = { "user-123": null };
  queriedWorkspaceIds = [];
  mockGetUser.mockResolvedValue({ data: { user: { id: "user-123" } } });
  mockResolveActiveWorkspace.mockResolvedValue({
    ok: true,
    workspaceId: "user-123",
  });
  mockRpc.mockResolvedValue({ data: true, error: null });
  mockResolveInstallationIdForWorkspace.mockResolvedValue(null);
  mockAssertCustomerInstallationBound.mockResolvedValue(undefined);
  mockFilterBoundInstallationIds.mockImplementation(async (ids: number[]) => ids);
}

function setupTableRoutes(config: TableMockConfig) {
  mockServiceFrom.mockImplementation((table: string) => {
    if (table === "workspaces") {
      return {
        select: () => ({
          eq: (col: string, val: string) => ({
            maybeSingle: async () => {
              if (col === "id") queriedWorkspaceIds.push(val);
              const repoUrl = Object.prototype.hasOwnProperty.call(
                workspaceRepoUrls,
                val,
              )
                ? workspaceRepoUrls[val]
                : null;
              return { data: { repo_url: repoUrl }, error: null };
            },
          }),
        }),
      };
    }
    const tableConfig = config[table];
    if (!tableConfig) {
      throw new Error(
        `Unexpected .from("${table}") call — add it to setupTableRoutes`,
      );
    }
    const mock: Record<string, unknown> = {};
    if (tableConfig.select !== undefined) {
      mock.select = vi.fn().mockReturnValue({
        eq: vi.fn().mockReturnValue({
          single: vi.fn().mockResolvedValue({ data: tableConfig.select }),
        }),
      });
    }
    return mock;
  });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("POST /api/repo/detect-installation — github_username fallback", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    resetDefaultWorkspaceMocks();
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: true });
    // Default: reachable set is the single login-matched install (legacy shape).
    mockResolveReachable.mockImplementation(
      async (_kind: string, _svc: unknown, _uid: string, login: string | null) =>
        login ? [1234] : [],
    );
  });

  test("T15: uses stored github_username when no Supabase GitHub identity exists", async () => {
    setupTableRoutes({
      users: {
        select: { github_installation_id: null, github_username: "synthetic-caller" },
      },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [{ provider: "email", identity_data: {} }],
        },
      },
    });
    mockFindInstallationForLogin.mockResolvedValue(1234);
    mockVerifyInstallationOwnership.mockResolvedValue({ verified: true });
    mockResolveReachable.mockResolvedValue([1234]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "my-repo", fullName: "synthetic-caller/my-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data.installed).toBe(true);
    expect(data.repos).toHaveLength(1);
    expect(mockFindInstallationForLogin).toHaveBeenCalledWith("customer", "synthetic-caller");
    // ADR-044 PR-2: the login-matched install is persisted to the caller's SOLO
    // workspace via writeRepoColsToWorkspace (svc client, uid, install cols) —
    // NOT users.update.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.objectContaining({ from: mockServiceFrom }),
      "user-123",
      { github_installation_id: 1234 },
      { match: { repo_url: null } },
    );
  });

  test("an unbound installation returns the typed reason without ownership verification or a write", async () => {
    setupTableRoutes({
      users: {
        select: { github_installation_id: null, github_username: "synthetic-caller" },
      },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [{ provider: "email", identity_data: {} }],
        },
      },
    });
    mockFindInstallationForLogin.mockResolvedValue(1234);
    mockVerifyInstallationOwnership.mockResolvedValue({ verified: true });
    mockResolveReachable.mockResolvedValue([1234]);
    mockListInstallationRepos.mockResolvedValue([]);
    mockAssertCustomerInstallationBound.mockRejectedValue(
      new InstallationNotBoundError(1234),
    );

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data).toEqual({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockVerifyInstallationOwnership).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("an entirely unbound reachable set returns the typed reason without listing or writing", async () => {
    setupTableRoutes({
      users: {
        select: { github_installation_id: null, github_username: "synthetic-caller" },
      },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [{ provider: "email", identity_data: {} }],
        },
      },
    });
    mockFindInstallationForLogin.mockResolvedValue(null);
    mockResolveReachable.mockResolvedValue([4242]);
    mockFilterBoundInstallationIds.mockResolvedValue([]);

    const response = await POST(makeRequest());

    expect(await response.json()).toEqual({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockListInstallationRepos).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("returns no_github_identity when neither Supabase identity nor github_username exists", async () => {
    setupTableRoutes({
      users: {
        select: { github_installation_id: null, github_username: null },
      },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [{ provider: "email", identity_data: {} }],
        },
      },
    });

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data.installed).toBe(false);
    expect(data.reason).toBe("no_github_identity");
  });

  test("prefers Supabase GitHub identity over stored github_username", async () => {
    setupTableRoutes({
      users: {
        select: { github_installation_id: null },
      },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [
            { provider: "github", identity_data: { user_name: "supabase-user" } },
          ],
        },
      },
    });
    mockFindInstallationForLogin.mockResolvedValue(9999);
    mockVerifyInstallationOwnership.mockResolvedValue({ verified: true });
    mockResolveReachable.mockResolvedValue([9999]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "repo", fullName: "supabase-user/repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data.installed).toBe(true);
    expect(mockFindInstallationForLogin).toHaveBeenCalledWith("customer", "supabase-user");
    // The verified install is persisted to the SOLO workspace, not users.
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.objectContaining({ from: mockServiceFrom }),
      "user-123",
      { github_installation_id: 9999 },
      { match: { repo_url: null } },
    );
  });

  test("T14: org member (login != org login) sees the org repo on first call", async () => {
    // No personal install matches the login...
    setupTableRoutes({
      users: {
        select: { github_installation_id: null, github_username: "synthetic-caller" },
      },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [{ provider: "email", identity_data: {} }],
        },
      },
    });
    mockFindInstallationForLogin.mockResolvedValue(null);
    // ...but a workspace-membership install owns the org repo.
    mockResolveReachable.mockResolvedValue([4242]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "synthetic-repo", fullName: "synthetic-org/synthetic-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data.installed).toBe(true);
    expect(data.repos.map((r: { fullName: string }) => r.fullName)).toEqual([
      "synthetic-org/synthetic-repo",
    ]);
    // The membership-only install is NOT persisted to any workspace — no
    // personal install matched the login, so the write path never runs.
    expect(mockFindInstallationForLogin).toHaveBeenCalledWith("customer", "synthetic-caller");
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("rate limit: five requests pass the limiter to detection; the sixth returns 429 after auth before service, GitHub or writes", async () => {
    setupTableRoutes({
      users: { select: { github_username: null } },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: { user: { id: "user-123", identities: [] } },
      error: null,
    });

    for (let index = 0; index < 5; index += 1) {
      const response = await POST(makeRequest());
      expect(response.status).toBe(200);
      expect(await response.json()).toEqual({
        installed: false,
        reason: "no_github_identity",
      });
    }
    expect(mockCreateServiceClient).toHaveBeenCalledTimes(5);

    vi.clearAllMocks();
    const sixth = await POST(makeRequest());

    expect(sixth.status).toBe(429);
    expect(await sixth.json()).toEqual({
      error: "Too many requests. Please wait before trying again.",
    });
    expect(mockGetUser).toHaveBeenCalledTimes(1);
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalled();
    expect(mockServiceFrom).not.toHaveBeenCalled();
    expect(mockFindInstallationForLogin).not.toHaveBeenCalled();
    expect(mockVerifyInstallationOwnership).not.toHaveBeenCalled();
    expect(mockListInstallationRepos).not.toHaveBeenCalled();
    expect(mockResolveReachable).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });
});

describe("POST /api/repo/detect-installation — installation verification refusals", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    resetDefaultWorkspaceMocks();
    setupTableRoutes({ users: { select: { github_username: "synthetic-caller" } } });
    mockAdminGetUserById.mockResolvedValue({
      data: { user: { id: "user-123", identities: [] } },
      error: null,
    });
    mockFindInstallationForLogin.mockResolvedValue(1234);
  });

  test.each([
    ["a refusal", 403, "This GitHub installation can't be connected to your account."],
    ["an upstream fault", 502, "Couldn't verify the GitHub installation right now. Please retry."],
  ])("%s answers not-installed without echoing the verification body, and writes nothing", async (_label, status, error) => {
    mockVerifyInstallationOwnership.mockResolvedValue({ verified: false, status, error });

    const data = await (await POST(makeRequest())).json();
    expect(data).toEqual({
      installed: false,
      reason: status === 403 ? INSTALLATION_NOT_BOUND_CODE : "ownership_verification_failed",
    });
    expect(JSON.stringify(data)).not.toContain(error);
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });
});

describe("POST /api/repo/detect-installation — solo workspace that already has a repository (G1)", () => {
  const REPO_URL = "https://github.com/synthetic-caller/my-repo";

  beforeEach(() => {
    vi.resetAllMocks();
    resetDefaultWorkspaceMocks();
    workspaceRepoUrls = { "user-123": REPO_URL };
    setupTableRoutes({ users: { select: { github_username: "synthetic-caller" } } });
    mockAdminGetUserById.mockResolvedValue({
      data: { user: { id: "user-123", identities: [] } },
      error: null,
    });
    mockFindInstallationForLogin.mockResolvedValue(1234);
    mockVerifyInstallationOwnership.mockResolvedValue({ verified: true });
    mockResolveReachable.mockResolvedValue([1234]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "my-repo", fullName: "synthetic-caller/my-repo" },
    ]);
    mockResolveReachableDetailed.mockResolvedValue({
      ids: [1234],
      membershipIds: [],
      membershipDegraded: false,
      loginLookupDegraded: false,
    });
    mockResolveOwningDetailed.mockResolvedValue({ outcome: "owned", installId: 1234 });
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: true });
  });

  test("owned with the same installation id: a conditional write keyed on the unchanged repo_url", async () => {
    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data).toEqual({
      installed: true,
      repos: [{ name: "my-repo", fullName: "synthetic-caller/my-repo" }],
    });
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.objectContaining({ from: mockServiceFrom }),
      "user-123",
      { github_installation_id: 1234 },
      { match: { repo_url: REPO_URL } },
    );
    expect(mockResolveOwningDetailed.mock.calls[0][1]).toMatchObject({
      owner: "synthetic-caller",
      repo: "my-repo",
      callerLogin: "synthetic-caller",
    });
  });

  test.each([
    ["no-write", { outcome: "no-write" }],
    ["not-visible", { outcome: "not-visible" }],
    ["owned by another installation", { outcome: "owned", installId: 77 }],
  ] as const)("%s: no write; installed:false with the typed reason", async (_label, result) => {
    mockResolveOwningDetailed.mockResolvedValue(result);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data).toEqual({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("an inconclusive write check keeps the repos and bound:false without a write", async () => {
    mockResolveOwningDetailed.mockResolvedValue({ outcome: "indeterminate", stage: "write-check" });

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(data).toEqual({
      installed: true,
      repos: [{ name: "my-repo", fullName: "synthetic-caller/my-repo" }],
      bound: false,
    });
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("inconclusive: one tagged message-path report under repo-detect", async () => {
    mockResolveOwningDetailed.mockResolvedValue({ outcome: "indeterminate", stage: "lookup" });

    await POST(makeRequest());
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "repo-detect",
        op: "caller-write-indeterminate",
        tags: { stage: "lookup" },
      }),
    );
  });

  test("a repo_url that does not parse strictly: no binding check, no write, bound:false", async () => {
    workspaceRepoUrls = { "user-123": "https://example.com/synthetic-caller/my-repo" };

    const data = await (await POST(makeRequest())).json();
    expect(data.bound).toBe(false);
    expect(mockResolveOwningDetailed).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("a degraded identity read: no write, bound:false", async () => {
    setupTableRoutes({ users: { select: null } });
    mockServiceFrom.mockImplementation((table: string) =>
      table === "workspaces"
        ? {
            select: () => ({
              eq: (_col: string, val: string) => ({
                maybeSingle: async () => ({
                  data: { repo_url: workspaceRepoUrls[val] ?? null },
                  error: null,
                }),
              }),
            }),
          }
        : {
            select: () => ({
              eq: () => ({
                single: async () => ({
                  data: { github_username: "synthetic-caller" },
                  error: null,
                }),
              }),
            }),
          },
    );
    // The login read for the binding check fails (users read error).
    let usersReads = 0;
    const base = mockServiceFrom.getMockImplementation()!;
    mockServiceFrom.mockImplementation((table: string) => {
      if (table !== "users") return base(table);
      usersReads += 1;
      if (usersReads === 1) return base(table);
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: null, error: { message: "synthetic read failure" } }),
          }),
        }),
      };
    });

    const data = await (await POST(makeRequest())).json();
    expect(data.bound).toBe(false);
    expect(mockResolveOwningDetailed).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("the conditional write losing a race (repo_url changed): bound:false", async () => {
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: false });

    const data = await (await POST(makeRequest())).json();
    expect(data.bound).toBe(false);
  });

  test("a null repo_url that a concurrent setup fills is not written over: bound false", async () => {
    workspaceRepoUrls = { "user-123": null };
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: false });

    const data = await (await POST(makeRequest())).json();
    expect(data.bound).toBe(false);
    expect(mockResolveOwningDetailed).not.toHaveBeenCalled();
  });

  test("a null repo_url writes only while repo_url is still NULL, with no bound field", async () => {
    workspaceRepoUrls = { "user-123": null };

    const data = await (await POST(makeRequest())).json();
    expect(data).not.toHaveProperty("bound");
    expect(mockResolveOwningDetailed).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.objectContaining({ from: mockServiceFrom }),
      "user-123",
      { github_installation_id: 1234 },
      { match: { repo_url: null } },
    );
  });
});

describe("POST /api/repo/detect-installation — active workspace resolution & owner gate (#14515)", () => {
  const TEAM_WS_ID = "00000000-0000-4000-8000-000000000456";
  const STALE_WS_ID = "00000000-0000-4000-8000-000000000999";

  beforeEach(() => {
    vi.resetAllMocks();
    resetDefaultWorkspaceMocks();
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WS_ID,
    });
    setupTableRoutes({
      users: { select: { github_username: "synthetic-caller" } },
    });
    mockAdminGetUserById.mockResolvedValue({
      data: {
        user: {
          id: "user-123",
          identities: [{ provider: "email", identity_data: {} }],
        },
      },
      error: null,
    });
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: true });
    mockVerifyInstallationOwnership.mockResolvedValue({ verified: true });
    mockResolveReachableDetailed.mockResolvedValue({
      ids: [5555],
      membershipIds: [],
      membershipDegraded: false,
      loginLookupDegraded: false,
    });
  });

  test("Scenario 1: disconnected non-solo active workspace succeeds even when solo holds an unbound install and repo_url", async () => {
    workspaceRepoUrls = {
      "user-123": "https://github.com/other/solo-repo",
      [TEAM_WS_ID]: null,
    };
    mockResolveInstallationIdForWorkspace.mockImplementation(
      async (wsId: string) => (wsId === "user-123" ? 9001 : null),
    );
    mockAssertCustomerInstallationBound.mockImplementation(async (id: number) => {
      if (id === 9001) throw new InstallationNotBoundError(9001);
    });
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockResolveReachable.mockResolvedValue([5555]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "team-repo", fullName: "synthetic-org/team-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: true,
      repos: [{ name: "team-repo", fullName: "synthetic-org/team-repo" }],
    });
    expect(mockResolveInstallationIdForWorkspace).toHaveBeenCalledWith(
      TEAM_WS_ID,
      expect.objectContaining({ from: mockServiceFrom }),
    );
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
    );
    expect(queriedWorkspaceIds).toEqual([TEAM_WS_ID]);
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.objectContaining({ from: mockServiceFrom }),
      TEAM_WS_ID,
      { github_installation_id: 5555 },
      { match: { repo_url: null } },
    );
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalledWith(
      expect.anything(),
      "user-123",
      expect.anything(),
      expect.anything(),
    );
  });

  test("Scenario 2: active non-solo workspace with unbound stored installation still refuses fail-closed", async () => {
    mockResolveInstallationIdForWorkspace.mockImplementation(
      async (wsId: string) => (wsId === TEAM_WS_ID ? 9001 : null),
    );
    mockAssertCustomerInstallationBound.mockRejectedValue(
      new InstallationNotBoundError(9001),
    );

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockListInstallationRepos).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("Scenario 3: G1 existing-repo check and conditional write target active non-solo workspace, not solo", async () => {
    const TEAM_REPO = "https://github.com/synthetic-org/team-repo";
    workspaceRepoUrls = {
      "user-123": "https://github.com/other/solo-repo",
      [TEAM_WS_ID]: TEAM_REPO,
    };
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockResolveOwningDetailed.mockResolvedValue({ outcome: "owned", installId: 5555 });
    mockResolveReachable.mockResolvedValue([5555]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "team-repo", fullName: "synthetic-org/team-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: true,
      repos: [{ name: "team-repo", fullName: "synthetic-org/team-repo" }],
    });
    expect(queriedWorkspaceIds).toEqual([TEAM_WS_ID]);
    expect(mockResolveOwningDetailed).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        owner: "synthetic-org",
        repo: "team-repo",
        callerLogin: "synthetic-caller",
      }),
    );
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.objectContaining({ from: mockServiceFrom }),
      TEAM_WS_ID,
      { github_installation_id: 5555 },
      { match: { repo_url: TEAM_REPO } },
    );
  });

  test("Scenario 4: non-owner member is rejected upfront with 403 before serviceClient, GitHub, or writes", async () => {
    mockRpc.mockResolvedValue({ data: false, error: null });

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(403);
    expect(data).toEqual({
      error: "Only the workspace owner can connect a repository.",
    });
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalled();
    expect(mockFindInstallationForLogin).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("Scenario 5: resolveActiveWorkspace db-error returns 503 before is_workspace_owner or serviceClient", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: false, reason: "db-error" });

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(503);
    expect(data).toEqual({
      error: "Could not resolve your active workspace. Please retry.",
    });
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("Scenario 6: is_workspace_owner RPC error returns 500 with single reportSilentFallback and no duplicate logger.error", async () => {
    const rpcError = { code: "42501", message: "permission denied" };
    mockRpc.mockResolvedValue({ data: null, error: rpcError });

    const response = await POST(makeRequest());

    expect(response.status).toBe(500);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      rpcError,
      expect.objectContaining({
        feature: "repo-detect",
        op: "is-workspace-owner",
        extra: { userId: "user-123", workspaceId: TEAM_WS_ID },
      }),
    );
    expect(mockLoggerError).not.toHaveBeenCalled();
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalled();
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("Scenario 7: stale team claim reset to solo logs reset and targets solo workspace only", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "user-123",
      resetFromClaim: STALE_WS_ID,
    });
    workspaceRepoUrls = { "user-123": null, [STALE_WS_ID]: "https://github.com/stale/repo" };
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockResolveReachable.mockResolvedValue([5555]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "solo-repo", fullName: "synthetic-caller/solo-repo" },
    ]);

    const response = await POST(makeRequest());

    expect(response.status).toBe(200);
    expect(mockLoggerInfo).toHaveBeenCalledWith(
      { userId: "user-123", staleClaim: STALE_WS_ID },
      expect.stringContaining("stale team claim reset"),
    );
    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: "user-123",
      p_user_id: "user-123",
    });
    expect(mockResolveInstallationIdForWorkspace).toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
    );
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      "user-123",
      { github_installation_id: 5555 },
      { match: { repo_url: null } },
    );
    expect(queriedWorkspaceIds).toEqual(["user-123"]);
  });

  test("Scenario 12: active non-solo workspace with BOUND stored install succeeds even when solo holds UNBOUND install", async () => {
    mockResolveInstallationIdForWorkspace.mockImplementation(
      async (wsId: string) => (wsId === TEAM_WS_ID ? 5555 : 9001),
    );
    mockAssertCustomerInstallationBound.mockImplementation(async (id: number) => {
      if (id === 9001) throw new InstallationNotBoundError(9001);
    });
    mockResolveReachable.mockResolvedValue([9001, 5555]);
    mockFilterBoundInstallationIds.mockResolvedValue([5555]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "team-repo", fullName: "synthetic-org/team-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: true,
      repos: [{ name: "team-repo", fullName: "synthetic-org/team-repo" }],
    });
    expect(mockResolveInstallationIdForWorkspace).toHaveBeenCalledWith(
      TEAM_WS_ID,
      expect.anything(),
    );
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
    );
  });

  test("Scenario 13a: concurrent setup race on active non-solo workspace (no-repo arm) returns bound:false", async () => {
    workspaceRepoUrls = { [TEAM_WS_ID]: null };
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: false });
    mockResolveReachable.mockResolvedValue([5555]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "team-repo", fullName: "synthetic-org/team-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: true,
      repos: [{ name: "team-repo", fullName: "synthetic-org/team-repo" }],
      bound: false,
    });
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      TEAM_WS_ID,
      { github_installation_id: 5555 },
      { match: { repo_url: null } },
    );
  });

  test("Scenario 13b: concurrent setup race on active non-solo workspace (write arm) returns bound:false", async () => {
    const TEAM_REPO = "https://github.com/synthetic-org/team-repo";
    workspaceRepoUrls = { [TEAM_WS_ID]: TEAM_REPO };
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockResolveOwningDetailed.mockResolvedValue({ outcome: "owned", installId: 5555 });
    mockWriteRepoColsToWorkspace.mockResolvedValue({ written: false });
    mockResolveReachable.mockResolvedValue([5555]);
    mockListInstallationRepos.mockResolvedValue([
      { name: "team-repo", fullName: "synthetic-org/team-repo" },
    ]);

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: true,
      repos: [{ name: "team-repo", fullName: "synthetic-org/team-repo" }],
      bound: false,
    });
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      TEAM_WS_ID,
      { github_installation_id: 5555 },
      { match: { repo_url: TEAM_REPO } },
    );
  });

  test("Scenario 14a: InstallationNotBoundError thrown on write targeting active non-solo workspace returns installation_not_bound", async () => {
    workspaceRepoUrls = { [TEAM_WS_ID]: null };
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockWriteRepoColsToWorkspace.mockRejectedValue(
      new InstallationNotBoundError(5555),
    );

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(mockWriteRepoColsToWorkspace).toHaveBeenCalledWith(
      expect.anything(),
      TEAM_WS_ID,
      { github_installation_id: 5555 },
      { match: { repo_url: null } },
    );
  });

  test("Scenario 14b: G1 refusal on active non-solo workspace repo returns installation_not_bound with zero writes", async () => {
    const TEAM_REPO = "https://github.com/synthetic-org/team-repo";
    workspaceRepoUrls = {
      "user-123": null,
      [TEAM_WS_ID]: TEAM_REPO,
    };
    mockFindInstallationForLogin.mockResolvedValue(5555);
    mockResolveOwningDetailed.mockResolvedValue({ outcome: "no-write" });

    const response = await POST(makeRequest());
    const data = await response.json();

    expect(response.status).toBe(200);
    expect(data).toEqual({
      installed: false,
      reason: INSTALLATION_NOT_BOUND_CODE,
    });
    expect(queriedWorkspaceIds).toEqual([TEAM_WS_ID]);
    expect(mockWriteRepoColsToWorkspace).not.toHaveBeenCalled();
  });

  test("Scenario 15: is_workspace_owner is invoked on cookie-scoped authenticated createClient(), not serviceClient", async () => {
    workspaceRepoUrls = { [TEAM_WS_ID]: null };
    mockFindInstallationForLogin.mockResolvedValue(null);
    mockResolveReachable.mockResolvedValue([]);

    await POST(makeRequest());

    expect(mockRpc).toHaveBeenCalledWith("is_workspace_owner", {
      p_workspace_id: TEAM_WS_ID,
      p_user_id: "user-123",
    });
  });

  test("Scenario 16: rate limit 429 with x-soleur-auth-user-id header returns Retry-After and performs zero client/DB/GitHub work", async () => {
    setupTableRoutes({ users: { select: { github_username: null } } });
    mockAdminGetUserById.mockResolvedValue({
      data: { user: { id: "user-123", identities: [] } },
      error: null,
    });

    for (let i = 0; i < 5; i += 1) {
      const res = await POST(makeRequest({ "x-soleur-auth-user-id": "user-123" }));
      expect(res.status).toBe(200);
    }

    vi.clearAllMocks();
    const sixth = await POST(makeRequest({ "x-soleur-auth-user-id": "user-123" }));

    expect(sixth.status).toBe(429);
    expect(sixth.headers.get("Retry-After")).toBe("60");
    expect(mockCreateClient).not.toHaveBeenCalled();
    expect(mockResolveActiveWorkspace).not.toHaveBeenCalled();
    expect(mockRpc).not.toHaveBeenCalled();
    expect(mockCreateServiceClient).not.toHaveBeenCalled();
    expect(mockResolveInstallationIdForWorkspace).not.toHaveBeenCalled();
  });
});
