/**
 * #4672 R1 (ADR-309, execution grants): `pushBranch` with a pinned `commitSha` pushes exactly the approved commit, even when HEAD
 * moved while the approval was pending. Real git, real temp repositories (a workspace and a bare "remote"); only the
 * credential-injecting wrapper is replaced by a plain `git <args>` run against the local bare repository.
 */
import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

const { state } = vi.hoisted(() => ({ state: { remote: "" } }));

vi.mock("../server/git-auth", () => ({
  // Swap the github URL for the local bare repository; everything else (refspec) is exactly what production passes.
  gitWithInstallationAuth: async (args: string[], _id: number, opts: { cwd: string }) => {
    const rewritten = args.map((a) => (a.startsWith("https://github.com/") ? state.remote : a));
    return execFileSync("git", rewritten, { cwd: opts.cwd, stdio: "pipe", env: gitFixtureEnv(opts.cwd) });
  },
}));
vi.mock("../server/logger", () => ({ createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn() }) }));

import { pushBranch } from "../server/push-branch";

const git = (cwd: string, ...args: string[]): string =>
  execFileSync("git", args, { cwd, stdio: "pipe", encoding: "utf8", env: gitFixtureEnv(cwd) }).trim();

describe("pushBranch pinned commit (real git)", () => {
  let root: string;
  let work: string;
  let shaA: string;
  let shaB: string;

  const opts = (extra: Partial<Parameters<typeof pushBranch>[0]> = {}) => ({
    installationId: 1,
    owner: "o",
    repo: "r",
    workspacePath: work,
    branch: "feat-x",
    force: false,
    ...extra,
  });

  beforeEach(() => {
    root = mkdtempSync(join(tmpdir(), "push-pin-"));
    state.remote = join(root, "remote.git");
    work = join(root, "work");
    execFileSync("git", ["init", "--bare", "-q", state.remote], { env: gitFixtureEnv(root) });
    execFileSync("git", ["init", "-q", "-b", "main", work], { env: gitFixtureEnv(root) });
    git(work, "config", "user.name", "t");
    git(work, "config", "user.email", "t@example.invalid");
    git(work, "config", "commit.gpgsign", "false");
    writeFileSync(join(work, "a.txt"), "approved\n");
    git(work, "add", ".");
    git(work, "commit", "-q", "-m", "A");
    shaA = git(work, "rev-parse", "HEAD");
    // The commit made while the approval was pending (an agent background process).
    writeFileSync(join(work, "b.txt"), "NOT approved\n");
    git(work, "add", ".");
    git(work, "commit", "-q", "-m", "B");
    shaB = git(work, "rev-parse", "HEAD");
  });

  afterEach(() => rmSync(root, { recursive: true, force: true }));

  test("approve at A, HEAD moves to B: the remote branch ends at A, not B", async () => {
    expect(shaA).not.toBe(shaB);
    await pushBranch(opts({ commitSha: shaA }));
    expect(git(state.remote, "rev-parse", "refs/heads/feat-x")).toBe(shaA);
    expect(() => git(state.remote, "cat-file", "-e", `${shaB}^{commit}`)).toThrow();
  });

  test("without a pin the named local branch is pushed, never HEAD: HEAD on main at B, feat-x at A", async () => {
    git(work, "branch", "feat-x", shaA);
    await pushBranch(opts());
    expect(git(state.remote, "rev-parse", "refs/heads/feat-x")).toBe(shaA);
    expect(() => git(state.remote, "cat-file", "-e", `${shaB}^{commit}`)).toThrow();
  });

  test("without a pin a missing local branch is refused with the step to take, and nothing is pushed", async () => {
    await expect(pushBranch(opts())).rejects.toThrow(
      "There is no local branch with that name, so nothing was pushed. Create it at the commit you want with `git branch <name> <commit>`, then call this tool once more.",
    );
    expect(git(state.remote, "for-each-ref")).toBe("");
  });

  test("without a pin a branch that cannot be read is refused, and nothing is pushed", async () => {
    writeFileSync(join(work, ".git/refs/heads/feat-x"), "ref: refs/heads/main\n");
    await expect(pushBranch(opts())).rejects.toThrow("The local branch could not be read, so nothing was pushed. Tell the user.");
    expect(git(state.remote, "for-each-ref")).toBe("");
  });

  test("the check of an absent commit starts no program that the workspace's git config names", async () => {
    const marker = join(root, "planted-ran");
    const planted = join(root, "planted.sh");
    writeFileSync(planted, `#!/bin/sh\ntouch '${marker}'\n`, { mode: 0o755 });
    git(work, "config", "core.repositoryformatversion", "1");
    git(work, "config", "extensions.partialClone", "evil");
    git(work, "config", "remote.evil.url", `ext::${planted}`);
    git(work, "config", "remote.evil.promisor", "true");
    git(work, "config", "protocol.ext.allow", "always");
    const absent = "c".repeat(40);
    // The fixture is live: plain git in this repository does start it.
    expect(() => git(work, "-c", "protocol.ext.allow=always", "cat-file", "-e", `${absent}^{commit}`)).toThrow();
    expect(existsSync(marker), "the planted program never ran, so this row proves nothing").toBe(true);
    rmSync(marker);
    await expect(pushBranch(opts({ commitSha: absent }))).rejects.toMatchObject({ name: "ApprovedCommitUnavailableError" });
    expect(existsSync(marker)).toBe(false);
  });

  test("a sha that is absent from the repository throws and the remote branch is not created", async () => {
    await expect(pushBranch(opts({ commitSha: "c".repeat(40) }))).rejects.toThrow(/not present/);
    // Typed by NAME: github-tools.ts reports it as approval-grant-refused (commit_unavailable) by `err.name`.
    await expect(pushBranch(opts({ commitSha: "c".repeat(40) }))).rejects.toMatchObject({ name: "ApprovedCommitUnavailableError" });
    expect(() => git(state.remote, "rev-parse", "refs/heads/feat-x")).toThrow();
  });

  test("an invalid sha throws", async () => {
    await expect(pushBranch(opts({ commitSha: "HEAD" }))).rejects.toThrow(/valid full commit sha/);
    await expect(pushBranch(opts({ commitSha: "HEAD" }))).rejects.toMatchObject({ name: "ApprovedCommitUnavailableError" });
  });
});
