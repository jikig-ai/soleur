/**
 * Push Branch Tool Tests (Phase 4, #1929)
 *
 * Tests the github_push_branch handler function:
 * - Branch name validation (rejects main/master/default)
 * - Force-push blocking
 * - Branch format validation (git ref format rules)
 * - Delegates authenticated push to `gitWithInstallationAuth` (git-auth.ts)
 * - Git author configuration
 */
import { describe, test, expect, vi, beforeEach } from "vitest";

// The token-free local git, the branch reader and the push itself are doubles: each has its own suite
// (host-git-consumers-real-git, approval/workspace-head, git-auth), and push-branch-pinned.test.ts runs them on real git.
const { mockLocalGit, mockBranchSha, mockGitWithAuth } = vi.hoisted(() => ({
  mockLocalGit: vi.fn(),
  mockBranchSha: vi.fn(),
  mockGitWithAuth: vi.fn(),
}));
const TIP = "d".repeat(40);

vi.mock("../server/workspace-local-git", () => ({ runWorkspaceLocalGit: mockLocalGit }));
vi.mock("../server/approval/workspace-head", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/approval/workspace-head")>()),
  readWorkspaceBranchSha: mockBranchSha,
}));

vi.mock("../server/git-auth", () => ({
  gitWithInstallationAuth: mockGitWithAuth,
}));

vi.mock("../server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/observability")>()),
  warnSilentFallback: vi.fn(),
}));

vi.mock("../server/logger", () => ({
  createChildLogger: () => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
  }),
}));

import { PROTECTED_BRANCHES, rejectProtectedBranch } from "../server/branch-validation";
import { pushBranch } from "../server/push-branch";

describe("rejectProtectedBranch", () => {
  test("rejects 'main'", () => {
    expect(() => rejectProtectedBranch("main")).toThrow(/protected/i);
  });

  test("rejects 'master'", () => {
    expect(() => rejectProtectedBranch("master")).toThrow(/protected/i);
  });

  test("rejects custom default branch", () => {
    expect(() => rejectProtectedBranch("develop", "develop")).toThrow(/protected/i);
  });

  test("allows feature branches", () => {
    expect(() => rejectProtectedBranch("feat-ci-cd")).not.toThrow();
  });

  test("allows branches with slashes", () => {
    expect(() => rejectProtectedBranch("fix/bug-123")).not.toThrow();
  });

  test("PROTECTED_BRANCHES includes main and master", () => {
    expect(PROTECTED_BRANCHES).toContain("main");
    expect(PROTECTED_BRANCHES).toContain("master");
  });
});

describe("pushBranch", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockLocalGit.mockResolvedValue(Buffer.from(""));
    mockBranchSha.mockReturnValue(TIP);
    mockGitWithAuth.mockResolvedValue(Buffer.from(""));
  });

  test("rejects force-push unconditionally", async () => {
    await expect(
      pushBranch({
        installationId: 12345,
        owner: "alice",
        repo: "my-repo",
        workspacePath: "/tmp/workspace",
        branch: "feat-x",
        force: true,
      }),
    ).rejects.toThrow(/force.push.*not allowed/i);
  });

  test("rejects push to protected branches", async () => {
    await expect(
      pushBranch({
        installationId: 12345,
        owner: "alice",
        repo: "my-repo",
        workspacePath: "/tmp/workspace",
        branch: "main",
        force: false,
      }),
    ).rejects.toThrow(/protected/i);
  });

  test("rejects push to custom default branch", async () => {
    await expect(
      pushBranch({
        installationId: 12345,
        owner: "alice",
        repo: "my-repo",
        workspacePath: "/tmp/workspace",
        branch: "develop",
        force: false,
        defaultBranch: "develop",
      }),
    ).rejects.toThrow(/protected/i);
  });

  test("rejects branch with invalid format (double dots)", async () => {
    await expect(
      pushBranch({
        installationId: 12345,
        owner: "alice",
        repo: "my-repo",
        workspacePath: "/tmp/workspace",
        branch: "feat..branch",
        force: false,
      }),
    ).rejects.toThrow(/\.\./);
  });

  test("successful push delegates to gitWithInstallationAuth with correct args", async () => {
    const result = await pushBranch({
      installationId: 12345,
      owner: "alice",
      repo: "my-repo",
      workspacePath: "/tmp/workspace",
      branch: "feat-new-feature",
      force: false,
    });

    expect(result).toEqual({ branch: "feat-new-feature", pushed: true, commit: TIP });

    // The authenticated push goes through gitWithInstallationAuth — not
    // via a hand-rolled credential.helper=! pattern.
    expect(mockGitWithAuth).toHaveBeenCalledTimes(1);
    const [args, installationId, opts] = mockGitWithAuth.mock.calls[0];
    expect(args).toEqual([
      "push",
      "https://github.com/alice/my-repo.git",
      `${TIP}:refs/heads/feat-new-feature`,
    ]);
    expect(mockBranchSha).toHaveBeenCalledWith("/tmp/workspace", "feat-new-feature");
    expect(installationId).toBe(12345);
    expect(opts).toMatchObject({
      cwd: "/tmp/workspace",
      timeout: 120_000,
    });
  });

  test("sets git author to Soleur Agent identity", async () => {
    await pushBranch({
      installationId: 12345,
      owner: "alice",
      repo: "my-repo",
      workspacePath: "/tmp/workspace",
      branch: "feat-x",
      force: false,
    });

    expect(mockLocalGit.mock.calls).toEqual([
      [["config", "user.name", "Soleur Agent"], { cwd: "/tmp/workspace", timeout: 30_000 }],
      [["config", "user.email", "agent@soleur.ai"], { cwd: "/tmp/workspace", timeout: 30_000 }],
    ]);
  });

  test("wraps push failure stderr in user-safe error", async () => {
    const err = new Error("push failed") as Error & { stderr?: Buffer };
    err.stderr = Buffer.from("remote: error: permission denied /home/soleur/askpass-abc.sh");
    mockGitWithAuth.mockRejectedValueOnce(err);

    await expect(
      pushBranch({
        installationId: 12345,
        owner: "alice",
        repo: "my-repo",
        workspacePath: "/tmp/workspace",
        branch: "feat-x",
        force: false,
      }),
    ).rejects.toThrow(/Git push failed/);
  });

  test("with a pinned commitSha the refspec is <sha>:refs/heads/<branch> after a cat-file check", async () => {
    const sha = "a".repeat(40);
    await pushBranch({
      installationId: 1,
      owner: "alice",
      repo: "my-repo",
      workspacePath: "/tmp/workspace",
      branch: "feat-x",
      force: false,
      commitSha: sha,
    });
    const verify = mockLocalGit.mock.calls.find((c: unknown[]) => (c[0] as string[]).includes("cat-file"));
    expect(verify).toEqual([["cat-file", "-e", `${sha}^{commit}`], { cwd: "/tmp/workspace", timeout: 30_000 }]);
    expect(mockBranchSha).not.toHaveBeenCalled();
    expect(mockGitWithAuth.mock.calls[0][0]).toEqual(["push", "https://github.com/alice/my-repo.git", `${sha}:refs/heads/feat-x`]);
  });

  test("a pinned commitSha that is not a full sha throws before any git call", async () => {
    for (const bad of ["HEAD", "abc123", "A".repeat(40), `${"a".repeat(40)} `, "-f"]) {
      await expect(
        pushBranch({ installationId: 1, owner: "a", repo: "r", workspacePath: "/tmp/w", branch: "feat-x", force: false, commitSha: bad }),
      ).rejects.toThrow(/valid full commit sha/);
    }
    expect(mockGitWithAuth).not.toHaveBeenCalled();
  });

  test("a pinned commitSha absent from the repository throws and nothing is pushed", async () => {
    mockLocalGit.mockImplementation(async (args: string[]) => {
      if (args.includes("cat-file")) throw Object.assign(new Error("fatal: Not a valid object name"), { code: 128 });
      return Buffer.from("");
    });
    await expect(
      pushBranch({ installationId: 1, owner: "a", repo: "r", workspacePath: "/tmp/w", branch: "feat-x", force: false, commitSha: "b".repeat(40) }),
    ).rejects.toThrow(/not present/);
    expect(mockGitWithAuth).not.toHaveBeenCalled();
  });

  test.each([
    ["was killed at the time limit", { killed: true, code: null }],
    ["could not be started", { code: "ENOENT" }],
  ])("a pinned commitSha that git never answered for (git %s) is not called absent; the cause is kept, nothing is pushed", async (_n, fields) => {
    const cause = Object.assign(new Error("Command failed: git cat-file"), fields);
    mockLocalGit.mockImplementation(async (args: string[]) => {
      if (args.includes("cat-file")) throw cause;
      return Buffer.from("");
    });
    const err = await pushBranch({ installationId: 1, owner: "a", repo: "r", workspacePath: "/tmp/w", branch: "feat-x", force: false, commitSha: "b".repeat(40) })
      .then(() => null, (e: unknown) => e as Error);
    expect(err?.message).toBe("The workspace repository could not be read, so nothing was pushed. Tell the user.");
    expect(err?.name).not.toBe("ApprovedCommitUnavailableError");
    expect(err?.cause).toBe(cause);
    expect(mockGitWithAuth).not.toHaveBeenCalled();
  });
});
