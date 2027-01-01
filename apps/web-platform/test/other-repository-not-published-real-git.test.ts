// #15006 (Y12; CLO E50, E53): another git repository of the user's lies below knowledge-base/, and this repository gets one file
// below that folder. From then on git lists every file of the other repository as a new file of this one, also those that only its
// own .git/info/exclude names. The automatic commit leaves them out, so the push does not publish them. Real git and the real
// catch-up, pull and push; only the transports, GitHub, the database answers and the alert sink are replaced. Synthesized data only.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { SupabaseClient } from "@supabase/supabase-js";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { runGitDataLocal } from "./helpers/git-data-local-transport";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const H = vi.hoisted(() => ({ transport: vi.fn(), warn: vi.fn(), report: vi.fn(), github: "" }));
vi.mock("@/server/observability", async (original) => ({
  ...(await original<typeof import("@/server/observability")>()),
  reportSilentFallback: H.report,
  infoSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: H.warn,
}));
vi.mock("@/server/logger", async (original) => {
  const quiet = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn(), child: () => quiet };
  return { ...(await original<typeof import("@/server/logger")>()), default: quiet, createChildLogger: () => quiet };
});
vi.mock("@/lib/supabase/tenant", async (original) => {
  const chain = { eq: () => chain, maybeSingle: async () => ({ data: { id: "u" }, error: null }) };
  return {
    ...(await original<typeof import("@/lib/supabase/tenant")>()),
    getFreshTenantClient: async () => ({ from: () => ({ select: () => chain }), rpc: async () => ({ data: true, error: null }) }),
  };
});
vi.mock("@/server/workspace-repo-mirror", () => ({
  writeRepoColsToWorkspace: async () => undefined,
  writeKbSyncHeldCols: async () => undefined,
  writeKbSyncPullBlocked: async () => undefined,
}));
vi.mock("@/server/resolve-installation-id", () => ({ resolveInstallationId: async () => 1 }));
vi.mock("@/server/github/customer-bindings", () => ({ assertCustomerInstallationBound: async () => undefined }));
vi.mock("@/server/current-repo-url", () => ({ getCurrentRepoUrl: async () => "https://github.com/acme/widget" }));
vi.mock("@/server/github-app", () => ({
  generateInstallationToken: async () => ["ghs", "_", "o".repeat(40)].join(""),
  findOpenPullRequest: async () => null,
  createPullRequest: async () => ({ htmlUrl: "https://github.com/acme/widget/pull/1" }),
  listPullRequestsForHead: async () => [],
}));
vi.mock("@/server/kb-semantic-service", () => ({ pruneDeletedKbSemanticDocs: async () => undefined }));
vi.mock("@/server/git-auth", async (original) => {
  const actual = await original<typeof import("@/server/git-auth")>();
  const here = (a: string) => (a === "https://github.com/acme/widget.git" ? `file://${H.github}` : a);
  return {
    ...actual,
    gitWithPrivateKeyAuth: H.transport,
    gitWithInstallationAuth: (args: string[], id: number, opts?: import("@/server/git-auth").GitExecOptions) =>
      actual.gitWithInstallationAuth(args.map(here), id, opts),
  };
});
// The stand-in for GitHub is a file:// repository.
vi.mock("@/server/git-hardened-env", async (original) => {
  const actual = await original<typeof import("@/server/git-hardened-env")>();
  return {
    ...actual,
    buildIsolatedGitEnv: (...args: Parameters<typeof actual.buildIsolatedGitEnv>) => ({
      ...actual.buildIsolatedGitEnv(...args),
      GIT_ALLOW_PROTOCOL: "https:file",
    }),
  };
});

import { syncPull, syncPush } from "@/server/session-sync";
import { bringCopyUpToSavedWork } from "@/server/store-catch-up";
import { __resetCatchUpStateForTests } from "@/server/store-catch-up-state";

const WS = "11111111-1111-4111-8111-111111111111";
const USER = "77777777-7777-4777-8777-777777777777";
const PROJ = "knowledge-base/proj";

let root = "";
let origin = "";
let copy = "";
let other = "";
let store = "";
const { git, commit } = realGit({ exec: execFileSync, gitFixtureEnv, root: () => root });
const put = (dir: string, file: string, body: string) => {
  mkdirSync(join(dir, file, ".."), { recursive: true });
  writeFileSync(join(dir, file), body);
};
const pull = () => syncPull(USER, copy, {} as SupabaseClient, WS);
const push = () => syncPush(USER, copy, {} as SupabaseClient, WS);
/** What GitHub has below `knowledge-base/` after the push. */
const published = () => git(H.github, ["ls-tree", "-r", "--name-only", "main", "--", "knowledge-base/"]).split("\n");
const leftOut = () => H.warn.mock.calls.filter(([, o]) => o.op === "kb-sync.other-repository-left-out").map(([, o]) => o);
/** Another repository: one file it has committed, one that only its own exclude file names, and one it does not have yet. */
function repositoryAt(dir: string) {
  mkdirSync(dir, { recursive: true });
  git(dir, ["init", "-q", "-b", "main"]);
  commit(dir, "own.md", "of the other repository\n");
  put(dir, ".git/info/exclude", "secret.env\n");
  put(dir, "secret.env", "KEY=not-for-github\n");
  put(dir, "draft.md", "draft\n");
}
/** Every file of it is still there, and nothing of it is in any object that GitHub has. */
function expectKept(dir: string) {
  expect(["own.md", "secret.env", "draft.md"].map((f) => existsSync(join(dir, f)))).toEqual([true, true, true]);
  expect(readFileSync(join(dir, "secret.env"), "utf8")).toBe("KEY=not-for-github\n");
  const secret = git(dir, ["hash-object", "secret.env"]);
  const objects = git(H.github, ["cat-file", "--batch-all-objects", "--batch-check=%(objectname)"]);
  expect(objects).not.toContain(secret);
}

beforeEach(() => {
  vi.clearAllMocks();
  __resetCatchUpStateForTests();
  root = realpathSync(mkdtempSync(join(tmpdir(), "other-repository-")));
  origin = join(root, "origin");
  store = join(root, "stores", `${WS}.git`);
  copy = join(root, "worktrees", WS);
  other = join(root, "other-host");
  H.github = join(root, "github.git");
  for (const dir of ["stores", "worktrees", "home", "tmp"]) mkdirSync(join(root, dir));
  buildOriginAndStore({ git, commit }, { root, origin, store });
  mkdirSync(join(origin, "knowledge-base"));
  commit(origin, "knowledge-base/plan.md", "plan\n");
  vi.stubEnv("HOME", join(root, "home"));
  vi.stubEnv("TMPDIR", join(root, "tmp"));
  vi.stubEnv("WORKTREE_ROOT", join(root, "worktrees"));
  vi.stubEnv("WORKSPACES_ROOT", join(root, "worktrees"));
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_DATA_SSH_HOST", "10.0.1.20");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", makeEd25519Pin());
  H.transport.mockImplementation(async (args: string[], _key: string, _pin: string, o: { cwd: string }) => {
    const out = runGitDataLocal(args, { exec: execFileSync, cwd: o.cwd, storesRoot: join(root, "stores"), fixtureRoot: root, gitFixtureEnv });
    return Object.assign(out, { stdout: out });
  });
});
afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(root, { recursive: true, force: true });
});

function clones() {
  git(root, ["clone", "-q", "--bare", `file://${origin}`, H.github]);
  for (const dir of [copy, other]) git(root, ["clone", "-q", "--depth", "1", `file://${H.github}`, dir]);
  git(copy, ["config", "user.name", "A User"]);
  git(copy, ["config", "user.email", "user@example.com"]);
}
/** The other host puts a file of this repository below the folder. */
function savedBelow(recorded: boolean) {
  if (recorded) git(other, ["rm", "-q", "--cached", PROJ]);
  mkdirSync(join(other, PROJ), { recursive: true });
  commit(other, `${PROJ}/saved.md`, "saved\n");
}

describe.each([
  { way: "the saved work", recorded: true },
  { way: "the saved work", recorded: false },
  { way: "GitHub", recorded: true },
])("a file below another repository comes from $way; the folder is recorded as a submodule: $recorded", ({ way, recorded }) => {
  it("what the other repository has, its excluded files too, does not reach GitHub, and the server says how many files", async () => {
    if (recorded) {
      repositoryAt(join(origin, PROJ));
      git(origin, ["add", "--", PROJ]);
      git(origin, ["commit", "-q", "-m", "a submodule"]);
    }
    clones();
    repositoryAt(join(copy, PROJ));
    savedBelow(recorded);
    const target = way === "GitHub" ? [`file://${H.github}`, "HEAD:main"] : [`file://${store}`, `HEAD:refs/soleur/worktrees/${USER}/heads/main`];
    git(other, ["push", "-q", ...target]);

    if (way !== "GitHub") {
      const start = { userId: USER, workspaceId: WS, workspacePath: copy, installationId: async () => 1 };
      expect(await bringCopyUpToSavedWork(start)).toMatchObject({ outcome: "forwarded" });
    }
    await pull();
    expect(existsSync(join(copy, PROJ, "saved.md"))).toBe(true);
    // The turn: a note of the user's, and a change of the file that this repository has below that folder.
    put(copy, "knowledge-base/note.md", "note\n");
    put(copy, `${PROJ}/saved.md`, "saved, and changed here\n");
    await push();

    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md", `${PROJ}/saved.md`]);
    expect(git(H.github, ["show", `main:${PROJ}/saved.md`])).toBe("saved, and changed here");
    expectKept(join(copy, PROJ));
    expect(leftOut().at(-1)).toMatchObject({ feature: "session-sync", extra: { stage: "push", userId: USER, files: 3 } });
    expect(JSON.stringify(leftOut())).not.toContain("proj");
  });
});

it("the same from GitHub with a folder that was not recorded: the pull records it first, so the merge conflicts and the push waits", async () => {
  clones();
  repositoryAt(join(copy, PROJ));
  savedBelow(false);
  git(other, ["push", "-q", `file://${H.github}`, "HEAD:main"]);
  await pull();
  expect(git(copy, ["ls-tree", "HEAD", "--", PROJ])).toMatch(/^160000 commit /);
  await push();
  expect(published()).toEqual(["knowledge-base/plan.md", `${PROJ}/saved.md`]);
  expect(H.warn.mock.calls.map(([, o]) => [o.op, o.tags.reason])).toEqual([["kb-sync.pull-held", "merge_conflict"], ["kb-sync.push-held", "merge_in_progress"]]);
  expectKept(join(copy, PROJ));
});

it("a new folder with a `.git` of each kind in it: only the files outside those are published, and a name is not a pattern", async () => {
  clones();
  const box = join(copy, "knowledge-base/box");
  put(box, "a/deep/note.md", "note\n");
  put(box, "*", "a file with this name\n");
  for (const kind of ["folder", "file", "link"]) put(box, `${kind}/secret.env`, "KEY=not-for-github\n");
  mkdirSync(join(box, "folder/.git"));
  writeFileSync(join(box, "file/.git"), "gitdir: /nowhere\n");
  symlinkSync("/nowhere", join(box, "link/.git"));
  put(copy, "knowledge-base/plain/n.md", "n\n");
  await push();
  expect(published()).toEqual(["knowledge-base/box/*", "knowledge-base/box/a/deep/note.md", "knowledge-base/plain/n.md", "knowledge-base/plan.md"]);
  expect(leftOut()).toMatchObject([{ extra: { files: 3 } }]);
});

it("nothing but files of another repository: no commit", async () => {
  clones();
  put(copy, "knowledge-base/box/x.env", "KEY=not-for-github\n");
  writeFileSync(join(copy, "knowledge-base/box/.git"), "");
  const before = git(copy, ["rev-parse", "HEAD"]);
  await push();
  expect(git(copy, ["rev-parse", "HEAD"])).toBe(before);
  expect(H.report).not.toHaveBeenCalled();
});

it("no other repository: nothing is left out, and nothing is said", async () => {
  clones();
  put(copy, "knowledge-base/new/a.md", "a\n");
  rmSync(join(copy, "knowledge-base/plan.md"));
  await push();
  expect(published()).toEqual(["knowledge-base/new/a.md"]);
  expect(leftOut()).toEqual([]);
});
