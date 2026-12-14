// Shared real-git fixture for the git-data suites (#13891 review, simplicity P3): the `git` / `commit` helpers and the
// "origin with two commits + an empty shallow-accepting bare store" builder that the session-start overlay suite
// (ensure-workspace-repo-ancestry-real-git.test.ts) and the session-end pre-push suite
// (git-data-replication-prepush-check.test.ts) both need. Fixtures are synthesized (cq-test-fixtures-synthesized-only).
//
// The exec and the fixture-env builder are INJECTED, as in test/helpers/git-data-local-transport.ts: a suite that mocks
// child_process passes the actual execFileSync, and the env builder (`plugins/soleur/test/lib/git-fixture-env`) is
// imported by the suite, so this helper imports nothing outside the app (only the leaf git-data-rescue.ts).
import fs from "node:fs";
import path from "node:path";
import { RESCUE_BRANCH_PREFIX } from "@/server/git-data-rescue";

/** The one shape of `execFileSync` the fixture calls (utf8 output). */
export type SyncGitExec = (
  file: string,
  args: string[],
  options: { cwd: string; env: NodeJS.ProcessEnv; encoding: "utf8"; stdio: "pipe" },
) => string | Buffer;

export interface RealGit {
  /** Run real git in `cwd` with the hermetic fixture env; returns trimmed stdout. Throws on a non-zero exit. */
  git(cwd: string, args: string[]): string;
  /** Write `file` with `body`, commit it, and return the new HEAD. */
  commit(dir: string, file: string, body: string): string;
}

/**
 * `root()` is read at call time, so a suite can create its temp root in `beforeEach` and still build the helper once.
 */
export function realGit(opts: {
  exec: SyncGitExec;
  gitFixtureEnv: (root: string) => NodeJS.ProcessEnv;
  root: () => string;
}): RealGit {
  const git = (cwd: string, args: string[]): string =>
    // `opts.exec("git", [` style call kept on ONE line: fixture-env-adoption reads spawn sites line by line.
    String(opts.exec("git", args, { cwd, env: opts.gitFixtureEnv(opts.root()), encoding: "utf8", stdio: "pipe" })).trim();
  const commit = (dir: string, file: string, body: string): string => {
    fs.writeFileSync(path.join(dir, file), body);
    git(dir, ["add", "--", file]);
    git(dir, ["commit", "-q", "-m", `add ${file}`]);
    return git(dir, ["rev-parse", "HEAD"]);
  };
  return { git, commit };
}

/**
 * origin `main`: C0 <- C1, and an EMPTY bare store that accepts shallow updates (receive.shallowUpdate), like the
 * git-data host. `advertisePushOptions` for suites whose pushes carry the production push options. Returns C1.
 */
export function buildOriginAndStore(
  g: RealGit,
  opts: { root: string; origin: string; store: string; advertisePushOptions?: boolean },
): string {
  fs.mkdirSync(opts.origin, { recursive: true });
  g.git(opts.origin, ["init", "-q", "-b", "main"]);
  g.commit(opts.origin, "a.txt", "a0\n");
  const c1 = g.commit(opts.origin, "a.txt", "a1\n");
  g.git(opts.root, ["init", "-q", "--bare", opts.store]);
  g.git(opts.store, ["config", "receive.shallowUpdate", "true"]);
  if (opts.advertisePushOptions) g.git(opts.store, ["config", "receive.advertisePushOptions", "true"]);
  return c1;
}

/**
 * FIXTURE-ONLY glob mappings of the user's store namespace `refs/soleur/worktrees/<worktreeId>/`, for seeding a store
 * or a control push in one command. Production never pushes globs: its session-end push sends one explicit
 * `<sha>:<store ref>` per differing ref (git-data-replication.ts `gitDataRescuePushArgv` / `gitDataLeasedPushArgv`).
 * The rescue glob is built from the writer's own prefix (pinned in git-data-rescue-prefix-parity.test.ts).
 */
export function fixtureStorePushRefspecs(worktreeId: string): { heads: string; tags: string; rescue: string } {
  const ns = `refs/soleur/worktrees/${worktreeId}/`;
  return {
    heads: `refs/heads/*:${ns}heads/*`,
    tags: `refs/tags/*:${ns}tags/*`,
    rescue: `refs/heads/${RESCUE_BRANCH_PREFIX}*:${ns}heads/${RESCUE_BRANCH_PREFIX}*`,
  };
}
