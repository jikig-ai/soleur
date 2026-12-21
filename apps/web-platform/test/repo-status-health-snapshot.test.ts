import { describe, it, expect, vi, beforeEach } from "vitest";

// ---------------------------------------------------------------------------
// Mock Supabase before importing the route
// ---------------------------------------------------------------------------

// ADR-044 PR-2 / #14515: the repo-connection columns are authoritative on the
// ACTIVE `workspaces` row. The route resolves `activeWorkspaceId` via
// membership-verified `resolveActiveWorkspace`, reads `workspaces` via
// `workspaces.select(...).eq("id", activeWorkspaceId).maybeSingle()`
// (`mockWorkspaceMaybeSingle`), reads `health_snapshot` via
// `users.select("health_snapshot").eq("id", user.id).maybeSingle()`
// (`mockUserMaybeSingle`), and threads `activeWorkspaceId` into
// `resolveActiveWorkspacePath`.
const {
  mockResolveActiveWorkspacePath,
  mockResolveActiveWorkspace,
  mockExistsSync,
  mockWorkspaceMaybeSingle,
  mockUserMaybeSingle,
  mockConvMaybeSingle,
  mockWsEq,
  mockFrom,
  mockLoggerInfo,
} = vi.hoisted(() => ({
  mockResolveActiveWorkspacePath: vi.fn(),
  mockResolveActiveWorkspace: vi.fn(),
  mockExistsSync: vi.fn((_p?: unknown) => false),
  mockWorkspaceMaybeSingle: vi.fn(),
  mockUserMaybeSingle: vi.fn(),
  mockConvMaybeSingle: vi.fn(),
  mockWsEq: vi.fn(),
  mockFrom: vi.fn(),
  mockLoggerInfo: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => {
  // conversations: select → eq → eq → eq → order → limit → maybeSingle
  const convChain = {
    select: vi.fn(() => convChain),
    eq: vi.fn(() => convChain),
    order: vi.fn(() => convChain),
    limit: vi.fn(() => convChain),
    maybeSingle: mockConvMaybeSingle,
  };
  // workspaces: select → eq("id", …) → maybeSingle (repo cols)
  const wsChain = {
    select: vi.fn(() => wsChain),
    eq: mockWsEq.mockImplementation(() => wsChain),
    maybeSingle: mockWorkspaceMaybeSingle,
  };
  // users: select("health_snapshot") → eq("id", …) → maybeSingle
  const userChain = {
    select: vi.fn(() => userChain),
    eq: vi.fn(() => userChain),
    maybeSingle: mockUserMaybeSingle,
  };

  mockFrom.mockImplementation((table: string) => {
    if (table === "conversations") return convChain;
    if (table === "workspaces") return wsChain;
    if (table === "users") return userChain;
    throw new Error(`unexpected service-role table ${table}`);
  });

  return {
    createClient: vi.fn(async () => ({
      auth: {
        getUser: vi.fn(async () => ({
          data: { user: { id: "user-123" } },
        })),
      },
    })),
    createServiceClient: vi.fn(() => ({
      from: mockFrom,
    })),
  };
});

// #5005 / #14515 — `hasKnowledgeBase` is computed from the resolver's ACTIVE
// workspace path using the pre-resolved membership-verified activeWorkspaceId.
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspacePath: mockResolveActiveWorkspacePath,
  resolveActiveWorkspace: mockResolveActiveWorkspace,
}));

vi.mock("@/server/logger", () => ({
  default: { info: mockLoggerInfo, warn: vi.fn(), error: vi.fn() },
  createChildLogger: () => ({ info: mockLoggerInfo, warn: vi.fn(), error: vi.fn() }),
}));

vi.mock("fs", async () => {
  const actual = await vi.importActual<typeof import("fs")>("fs");
  return { ...actual, existsSync: mockExistsSync };
});

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("GET /api/repo/status — health_snapshot", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockExistsSync.mockReturnValue(false);
    mockResolveActiveWorkspacePath.mockResolvedValue("/workspaces/user-123");
    // Active workspace defaults to the caller's own id (solo).
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "user-123",
    });
  });

  it("includes healthSnapshot and syncConversationId in response when stored", async () => {
    const snapshot = {
      scannedAt: "2026-04-10T00:00:00.000Z",
      category: "developing",
      signals: {
        detected: [{ id: "tests", label: "Test suite" }],
        missing: [{ id: "ci", label: "CI/CD" }],
      },
      recommendations: ["Set up CI/CD."],
      kbExists: false,
    };

    // Repo cols live on the active `workspaces` row (ADR-044 PR-2).
    mockWorkspaceMaybeSingle.mockResolvedValue({
      data: {
        repo_url: "https://github.com/user/repo",
        repo_status: "ready",
        repo_last_synced_at: "2026-04-10T00:00:00.000Z",
        repo_error: null,
      },
      error: null,
    });
    // health_snapshot stays on `users`.
    mockUserMaybeSingle.mockResolvedValue({
      data: { health_snapshot: snapshot },
      error: null,
    });

    // Active sync conversation exists
    mockConvMaybeSingle.mockResolvedValue({
      data: { id: "conv-abc" },
      error: null,
    });

    const { GET } = await import(
      "@/app/api/repo/status/route"
    );

    const res = await GET(new Request("http://localhost/test"));
    const body = await res.json();

    expect(body.healthSnapshot).toEqual(snapshot);
    expect(body.syncConversationId).toBe("conv-abc");
    expect(body.status).toBe("ready");
    expect(body.repoUrl).toBe("https://github.com/user/repo");
    expect(body.lastSyncedAt).toBe("2026-04-10T00:00:00.000Z");
    expect(mockResolveActiveWorkspace).toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
    );
  });

  it("returns syncConversationId as null when no active sync conversation (#1816)", async () => {
    mockWorkspaceMaybeSingle.mockResolvedValue({
      data: {
        repo_url: "https://github.com/user/repo",
        repo_status: "ready",
        repo_last_synced_at: "2026-04-10T00:00:00.000Z",
        repo_error: null,
      },
      error: null,
    });
    mockUserMaybeSingle.mockResolvedValue({
      data: { health_snapshot: null },
      error: null,
    });

    // No active sync conversation
    mockConvMaybeSingle.mockResolvedValue({
      data: null,
      error: null,
    });

    const { GET } = await import(
      "@/app/api/repo/status/route"
    );

    const res = await GET(new Request("http://localhost/test"));
    const body = await res.json();

    expect(body.healthSnapshot).toBeNull();
    expect(body.syncConversationId).toBeNull();
  });

  it("computes hasKnowledgeBase from the resolver's ACTIVE path for a stale-own-row caller (#5005)", async () => {
    // Post-ADR-044 account: the `users` row has NO `workspace_path`, but the
    // active workspace exists on disk with a knowledge-base/ dir. The flag must
    // be true — computed from the resolver, not the (absent) own-row column.
    const ACTIVE_PATH = "/workspaces/active-ws-divergent";
    mockResolveActiveWorkspacePath.mockResolvedValue(ACTIVE_PATH);
    mockExistsSync.mockImplementation((p: unknown) =>
      String(p) === `${ACTIVE_PATH}/knowledge-base`,
    );

    mockWorkspaceMaybeSingle.mockResolvedValue({
      data: {
        repo_url: "https://github.com/user/repo",
        repo_status: "ready",
        repo_last_synced_at: null,
        repo_error: null,
      },
      error: null,
    });
    mockUserMaybeSingle.mockResolvedValue({
      data: { health_snapshot: null },
      error: null,
    });
    mockConvMaybeSingle.mockResolvedValue({ data: null, error: null });

    const { GET } = await import("@/app/api/repo/status/route");
    const res = await GET(new Request("http://localhost/test"));
    const body = await res.json();

    expect(body.hasKnowledgeBase).toBe(true);
    expect(mockResolveActiveWorkspacePath).toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
      "user-123",
    );
  });

  it("Scenario 9: queries non-solo active workspace and threads activeWorkspaceId into resolveActiveWorkspacePath", async () => {
    const TEAM_WS_ID = "00000000-0000-4000-8000-000000000456";
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WS_ID,
    });
    mockResolveActiveWorkspacePath.mockResolvedValue(`/workspaces/${TEAM_WS_ID}`);
    mockExistsSync.mockImplementation(
      (p: unknown) => String(p) === `/workspaces/${TEAM_WS_ID}/knowledge-base`,
    );
    mockWorkspaceMaybeSingle.mockResolvedValue({
      data: {
        repo_url: "https://github.com/synthetic-org/team-repo",
        repo_status: "ready",
        repo_last_synced_at: "2026-12-21T00:00:00.000Z",
        repo_error: null,
      },
      error: null,
    });
    mockUserMaybeSingle.mockResolvedValue({
      data: { health_snapshot: null },
      error: null,
    });
    mockConvMaybeSingle.mockResolvedValue({ data: null, error: null });

    const { GET } = await import("@/app/api/repo/status/route");
    const res = await GET(new Request("http://localhost/test"));
    const body = await res.json();

    expect(res.status).toBe(200);
    expect(body.status).toBe("ready");
    expect(body.repoName).toBe("synthetic-org/team-repo");
    expect(body.hasKnowledgeBase).toBe(true);
    expect(mockWsEq).toHaveBeenCalledWith("id", TEAM_WS_ID);
    expect(mockResolveActiveWorkspacePath).toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
      TEAM_WS_ID,
    );
  });

  it("Scenario 10: returns 503 on resolveActiveWorkspace db-error with zero workspaces or users queries", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: false,
      reason: "db-error",
    });

    const { GET } = await import("@/app/api/repo/status/route");
    const res = await GET(new Request("http://localhost/test"));
    const body = await res.json();

    expect(res.status).toBe(503);
    expect(body).toEqual({
      error: "Could not resolve your active workspace. Please retry.",
    });
    expect(mockFrom).not.toHaveBeenCalled();
    expect(mockResolveActiveWorkspacePath).not.toHaveBeenCalled();
  });

  it("Scenario 11: stale team claim reset to solo logs reset, reads solo workspace, and threads solo id", async () => {
    const STALE_WS_ID = "00000000-0000-4000-8000-000000000999";
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: "user-123",
      resetFromClaim: STALE_WS_ID,
    });
    mockWorkspaceMaybeSingle.mockResolvedValue({
      data: {
        repo_url: "https://github.com/synthetic-caller/solo-repo",
        repo_status: "ready",
        repo_last_synced_at: null,
        repo_error: null,
      },
      error: null,
    });
    mockUserMaybeSingle.mockResolvedValue({
      data: { health_snapshot: null },
      error: null,
    });
    mockConvMaybeSingle.mockResolvedValue({ data: null, error: null });

    const { GET } = await import("@/app/api/repo/status/route");
    const res = await GET(new Request("http://localhost/test"));

    expect(res.status).toBe(200);
    expect(mockLoggerInfo).toHaveBeenCalledWith(
      { userId: "user-123", staleClaim: STALE_WS_ID },
      expect.stringContaining("stale team claim reset"),
    );
    expect(mockWsEq).toHaveBeenCalledWith("id", "user-123");
    expect(mockWsEq).not.toHaveBeenCalledWith("id", STALE_WS_ID);
    expect(mockResolveActiveWorkspacePath).toHaveBeenCalledWith(
      "user-123",
      expect.anything(),
      "user-123",
    );
  });

  it("Scenario 17: non-ready error status on non-solo active workspace parses repo_error without calling resolveActiveWorkspacePath", async () => {
    const TEAM_WS_ID = "00000000-0000-4000-8000-000000000456";
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: TEAM_WS_ID,
    });
    mockWorkspaceMaybeSingle.mockResolvedValue({
      data: {
        repo_url: "https://github.com/synthetic-org/team-repo",
        repo_status: "error",
        repo_last_synced_at: null,
        repo_error: JSON.stringify({ code: "CLONE_TIMEOUT", message: "clone timed out" }),
      },
      error: null,
    });
    mockUserMaybeSingle.mockResolvedValue({
      data: { health_snapshot: null },
      error: null,
    });

    const { GET } = await import("@/app/api/repo/status/route");
    const res = await GET(new Request("http://localhost/test"));
    const body = await res.json();

    expect(res.status).toBe(200);
    expect(mockWsEq).toHaveBeenCalledWith("id", TEAM_WS_ID);
    expect(body.status).toBe("error");
    expect(body.errorMessage).toBe("clone timed out");
    expect(body.errorCode).toBe("CLONE_TIMEOUT");
    expect(body.hasKnowledgeBase).toBe(false);
    expect(mockResolveActiveWorkspacePath).not.toHaveBeenCalled();
  });
});
