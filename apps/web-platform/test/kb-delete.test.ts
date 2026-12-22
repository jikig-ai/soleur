import { describe, test, expect, vi, beforeEach } from "vitest";

// ---------------------------------------------------------------------------
// Mocks — vi.hoisted ensures these are available when vi.mock factories run
// ---------------------------------------------------------------------------

const {
  mockGetUser,
  mockFrom,
  mockResolveKbRoot,
  mockResolveRepoMeta,
  mockGithubApiGet,
  mockGithubApiDelete,
  mockGitWithAuth,
  mockIsPathInWorkspace,
  mockLstat,
  MockGitHubApiError,
} = vi.hoisted(() => {
  class MockGitHubApiError extends Error {
    statusCode: number;
    constructor(message: string, statusCode: number) {
      super(message);
      this.name = "GitHubApiError";
      this.statusCode = statusCode;
    }
  }
  return {
    mockGetUser: vi.fn(),
    mockFrom: vi.fn(),
    mockResolveKbRoot: vi.fn(),
    mockResolveRepoMeta: vi.fn(),
    mockGithubApiGet: vi.fn(),
    mockGithubApiDelete: vi.fn(),
    mockGitWithAuth: vi.fn(),
    mockIsPathInWorkspace: vi.fn(),
    mockLstat: vi.fn(),
    MockGitHubApiError,
  };
});

vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(async () => ({
    auth: { getUser: mockGetUser },
  })),
  createServiceClient: vi.fn(() => ({
    from: mockFrom,
  })),
}));

// #4956 ADR-044: authenticateAndResolveKbPath now resolves the active
// workspace's kbRoot + repo metadata via the membership-scoped service-role
// resolvers (replacing the legacy tenant `users` read). `setupUserData` drives
// these mocks below.
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspaceKbRoot: mockResolveKbRoot,
  resolveActiveWorkspaceRepoMeta: mockResolveRepoMeta,
}));

vi.mock("@/lib/auth/validate-origin", () => ({
  validateOrigin: vi.fn(() => ({ valid: true, origin: "https://app.soleur.ai" })),
  rejectCsrf: vi.fn(
    (_route: string, _origin: string | null) =>
      new Response(JSON.stringify({ error: "Forbidden" }), { status: 403 }),
  ),
}));

vi.mock("@/server/github-api", () => ({
  githubApiGet: mockGithubApiGet,
  githubApiDelete: mockGithubApiDelete,
  GitHubApiError: MockGitHubApiError,
}));

vi.mock("@/server/git-auth", () => ({
  gitWithInstallationAuth: mockGitWithAuth,
}));

// #12600 (CTO ruling D16): pass-through spy on the real syncWorkspace, so a row can script a designed hold (`held`).
vi.mock("@/server/workspace-sync", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/workspace-sync")>();
  return { ...actual, syncWorkspace: vi.fn(actual.syncWorkspace) };
});

vi.mock("@/server/sandbox", () => ({
  isPathInWorkspace: mockIsPathInWorkspace,
}));

vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
  // R2-B: syncWorkspace now loads server/connected-repo-git (the workspace lock), whose module scope makes a child logger
  createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() }),
}));

vi.mock("@sentry/nextjs", () => ({
  captureException: vi.fn(),
  addBreadcrumb: vi.fn(),
}));

vi.mock("node:fs", () => ({
  promises: { lstat: mockLstat },
}));

// ---------------------------------------------------------------------------
// Import route handler AFTER mocks
// ---------------------------------------------------------------------------

import { DELETE } from "@/app/api/kb/file/[...path]/route";
import { validateOrigin } from "@/lib/auth/validate-origin";
import { syncWorkspace } from "@/server/workspace-sync";
import * as Sentry from "@sentry/nextjs";
const HELD = { ok: false as const, error: new Error("held"), errorClass: "non_fast_forward" as const, held: "dirty_tracked" as const };
const NFF_ABORT = { ok: false as const, error: new Error("aborted"), errorClass: "non_fast_forward" as const };

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const TEST_USER_ID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
const TEST_INSTALLATION_ID = 12345;
const TEST_WORKSPACE_PATH = "/workspaces/test-user";
const TEST_REPO_URL = "https://github.com/test-owner/test-repo";

function createRequest(pathSegments: string[], origin?: string): Request {
  const headers = new Headers();
  if (origin) headers.set("Origin", origin);
  const url = `http://localhost:3000/api/kb/file/${pathSegments.join("/")}`;
  return new Request(url, { method: "DELETE", headers });
}

function createParams(pathSegments: string[]): Promise<{ path: string[] }> {
  return Promise.resolve({ path: pathSegments });
}

function setupAuthenticatedUser() {
  mockGetUser.mockResolvedValue({
    data: { user: { id: TEST_USER_ID } },
  });
}

// Translate the legacy `users`-row override shape into the #4956 resolver
// returns so existing call sites keep working:
//   - workspace_status !== "ready" → resolveActiveWorkspaceKbRoot 503;
//   - repo_url/installation absent → resolveActiveWorkspaceRepoMeta 404
//     ("No repository connected"; status moves 400→404, message preserved —
//     clients render body.error, not the code, per AC10).
function setupUserData(overrides: Record<string, unknown> = {}) {
  const workspaceStatus =
    "workspace_status" in overrides
      ? (overrides.workspace_status as string | null)
      : "ready";
  const repoUrl =
    "repo_url" in overrides ? (overrides.repo_url as string | null) : TEST_REPO_URL;
  const installationId =
    "github_installation_id" in overrides
      ? (overrides.github_installation_id as number | null)
      : TEST_INSTALLATION_ID;

  if (workspaceStatus !== "ready") {
    mockResolveKbRoot.mockResolvedValue({ ok: false, status: 503 });
  } else {
    mockResolveKbRoot.mockResolvedValue({
      ok: true,
      activeWorkspaceId: TEST_USER_ID,
      workspacePath: TEST_WORKSPACE_PATH,
      kbRoot: `${TEST_WORKSPACE_PATH}/knowledge-base`,
      repoStatus: "ready",
    });
  }

  if (!repoUrl || !installationId) {
    mockResolveRepoMeta.mockResolvedValue({ ok: false, status: 404 });
  } else {
    mockResolveRepoMeta.mockResolvedValue({
      ok: true,
      repoUrl,
      githubInstallationId: installationId,
    });
  }
}

function setupFullMocks() {
  setupAuthenticatedUser();
  setupUserData();
  mockIsPathInWorkspace.mockReturnValue(true);
  // File is not a symlink
  mockLstat.mockResolvedValue({
    isSymbolicLink: () => false,
    isFile: () => true,
    isDirectory: () => false,
  });
  // File exists on GitHub with a SHA
  mockGithubApiGet.mockResolvedValue({
    sha: "filesha123",
    name: "test.png",
    path: "knowledge-base/overview/test.png",
    type: "file",
  });
  // Successful DELETE
  mockGithubApiDelete.mockResolvedValue({
    commit: { sha: "commitsha456" },
  });
  // Successful git pull via authenticated helper
  mockGitWithAuth.mockResolvedValue(Buffer.from(""));
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("DELETE /api/kb/file/[...path]", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  // 1. CSRF validation
  test("returns 403 when CSRF validation fails", async () => {
    vi.mocked(validateOrigin).mockReturnValueOnce({
      valid: false,
      origin: "https://evil.com",
    });

    const req = createRequest(["overview", "test.png"], "https://evil.com");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(403);
  });

  // 2. Auth
  test("returns 401 when unauthenticated", async () => {
    mockGetUser.mockResolvedValue({ data: { user: null } });

    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(401);

    const body = await res.json();
    expect(body.error).toMatch(/unauthorized/i);
  });

  // 3. Workspace not ready
  test("returns 503 when workspace is not ready", async () => {
    setupAuthenticatedUser();
    setupUserData({ workspace_status: "provisioning" });

    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(503);
  });

  // 4. Null byte in path
  test("returns 400 for null byte in path", async () => {
    setupFullMocks();

    const req = createRequest(["overview", "test\0evil.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test\0evil.png"]) });
    expect(res.status).toBe(400);

    const body = await res.json();
    expect(body.error).toMatch(/null byte/i);
  });

  // 5. Path traversal
  test("returns 400 for path traversal", async () => {
    setupFullMocks();
    mockIsPathInWorkspace.mockReturnValue(false);

    const req = createRequest(["..", "..", "etc", "passwd"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["..", "..", "etc", "passwd"]) });
    expect(res.status).toBe(400);

    const body = await res.json();
    expect(body.error).toMatch(/invalid path/i);
  });

  // 5b. Traversal the filesystem check cannot see: `path.join` treats `%2e%2e`
  // as a literal name, but fetch's URL parser resolves it as `..`, so the
  // GitHub DELETE would land outside knowledge-base/. The mocked filesystem
  // check PASSES here on purpose.
  test.each([
    [["x", "%2e%2e", "%2e%2e", "victim.png"]],
    [["x", ".%2E", "victim.png"]],
    [["x", ".", "victim.png"]],
  ])("returns 400 with zero GitHub calls for URL-level traversal %j", async (segments) => {
    setupFullMocks();

    const req = createRequest(segments, "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(segments) });
    expect(res.status).toBe(400);
    expect(mockGithubApiGet).not.toHaveBeenCalled();
    expect(mockGithubApiDelete).not.toHaveBeenCalled();
  });

  // 5c. URL-meta characters in a legitimate name are encoded, not
  // interpolated raw (a raw `#` truncated the path; a raw `?` injected a query).
  test("encodes each path segment into the GitHub URL", async () => {
    setupFullMocks();

    const segments = ["My Docs", "C# notes?.png"];
    const req = createRequest(segments, "https://app.soleur.ai");
    await DELETE(req, { params: createParams(segments) });
    const urls = [
      ...mockGithubApiGet.mock.calls.map((c) => c[1] as string),
      ...mockGithubApiDelete.mock.calls.map((c) => c[1] as string),
    ];
    expect(urls.length).toBeGreaterThan(0);
    for (const u of urls) {
      expect(u).toBe("/repos/test-owner/test-repo/contents/knowledge-base/My%20Docs/C%23%20notes%3F.png");
    }
  });

  // 6. Symlink target
  test("returns 403 for symlink target", async () => {
    setupFullMocks();
    mockLstat.mockResolvedValue({
      isSymbolicLink: () => true,
      isFile: () => false,
      isDirectory: () => false,
    });

    const req = createRequest(["overview", "link.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "link.png"]) });
    expect(res.status).toBe(403);
  });

  // 7. Non-existent file (GitHub returns 404)
  test("returns 404 when file does not exist on GitHub", async () => {
    setupFullMocks();
    mockGithubApiGet.mockRejectedValue(
      new MockGitHubApiError("GitHub API request failed: 404 /repos/test-owner/test-repo/contents/knowledge-base/overview/missing.png", 404),
    );

    const req = createRequest(["overview", "missing.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "missing.png"]) });
    expect(res.status).toBe(404);
  });

  // 8. .md file rejection
  test("returns 400 for .md file deletion attempt", async () => {
    setupFullMocks();

    const req = createRequest(["overview", "readme.md"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "readme.md"]) });
    expect(res.status).toBe(400);

    const body = await res.json();
    expect(body.error).toMatch(/markdown/i);
  });

  // 9. Happy path — successful deletion
  test("returns 200 with commitSha on successful deletion", async () => {
    setupFullMocks();

    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(200);

    const body = await res.json();
    expect(body.commitSha).toBe("commitsha456");

    // Verify GitHub API calls
    expect(mockGithubApiGet).toHaveBeenCalledWith(
      TEST_INSTALLATION_ID,
      "/repos/test-owner/test-repo/contents/knowledge-base/overview/test.png",
    );
    expect(mockGithubApiDelete).toHaveBeenCalledWith(
      TEST_INSTALLATION_ID,
      "/repos/test-owner/test-repo/contents/knowledge-base/overview/test.png",
      expect.objectContaining({ sha: "filesha123" }),
    );
  });

  // 10. Workspace sync failure
  test("returns 500 with SYNC_FAILED when git pull fails", async () => {
    setupFullMocks();
    mockGitWithAuth.mockRejectedValue(new Error("git pull failed: merge conflict"));

    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(500);

    const body = await res.json();
    expect(body.code).toBe("SYNC_FAILED");
  });

  // 11. SHA mismatch (concurrent modification)
  test("returns 409 when GitHub returns SHA mismatch", async () => {
    setupFullMocks();
    mockGithubApiDelete.mockRejectedValue(
      new MockGitHubApiError("GitHub API request failed: 409 /repos/test-owner/test-repo/contents/knowledge-base/overview/test.png", 409),
    );

    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(409);

    const body = await res.json();
    expect(body.error).toMatch(/modified/i);
  });

  // 12. Directory path (not a file)
  test("returns 400 when path points to a directory on GitHub", async () => {
    setupFullMocks();
    // GitHub returns an array for directories
    mockGithubApiGet.mockResolvedValue([
      { name: "file1.png", type: "file" },
      { name: "file2.png", type: "file" },
    ]);

    const req = createRequest(["overview"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview"]) });
    expect(res.status).toBe(400);

    const body = await res.json();
    expect(body.error).toMatch(/directory/i);
  });

  // 13. File exists on GitHub but not locally — skip symlink check
  test("skips symlink check when file does not exist locally", async () => {
    setupFullMocks();
    // lstat throws ENOENT (file not on disk)
    const enoent = new Error("ENOENT: no such file or directory") as NodeJS.ErrnoException;
    enoent.code = "ENOENT";
    mockLstat.mockRejectedValue(enoent);

    const req = createRequest(["overview", "remote-only.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "remote-only.png"]) });
    expect(res.status).toBe(200);

    // GitHub API should still have been called
    expect(mockGithubApiDelete).toHaveBeenCalled();
  });

  // 14. Git auth delegation (content + mode covered in test/git-auth.test.ts).
  test("delegates workspace pull to gitWithInstallationAuth", async () => {
    setupFullMocks();

    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(200);

    expect(mockGitWithAuth).toHaveBeenCalledWith(
      ["pull", "--ff-only"],
      TEST_INSTALLATION_ID,
      expect.objectContaining({ cwd: TEST_WORKSPACE_PATH, timeout: 30_000 }),
    );
  });
});

describe("DELETE /api/kb/file/[...path]: a designed workspace hold after the GitHub delete (D16)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  test("held -> 200 with the normal body plus workspace_sync pending, and no route-level Sentry capture", async () => {
    setupFullMocks();
    vi.mocked(syncWorkspace).mockResolvedValueOnce(HELD);
    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ commitSha: "commitsha456", workspace_sync: "pending" });
    expect(Sentry.captureException).not.toHaveBeenCalled();
  });

  test("a non_fast_forward abort with no hold stays 500 SYNC_FAILED, but the route does not capture it (the self-heal emitted it)", async () => {
    setupFullMocks();
    vi.mocked(syncWorkspace).mockResolvedValueOnce(NFF_ABORT);
    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(500);
    expect((await res.json()).code).toBe("SYNC_FAILED");
    expect(Sentry.captureException).not.toHaveBeenCalled();
  });

  test("an installation_not_bound refusal stays 500 SYNC_FAILED without a duplicate route-level Sentry capture", async () => {
    setupFullMocks();
    vi.mocked(syncWorkspace).mockResolvedValueOnce({
      ok: false,
      error: new Error("not bound"),
      errorClass: "installation_not_bound",
    });
    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(500);
    expect((await res.json()).code).toBe("SYNC_FAILED");
    expect(Sentry.captureException).not.toHaveBeenCalled();
  });

  test("a sync_failed is still captured at the route", async () => {
    setupFullMocks();
    vi.mocked(syncWorkspace).mockResolvedValueOnce({ ok: false, error: new Error("boom"), errorClass: "sync_failed" });
    const req = createRequest(["overview", "test.png"], "https://app.soleur.ai");
    const res = await DELETE(req, { params: createParams(["overview", "test.png"]) });
    expect(res.status).toBe(500);
    expect(Sentry.captureException).toHaveBeenCalledTimes(1);
  });
});
