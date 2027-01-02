// #15006 (Y12; CLO E50, E53): another git repository of the user's lies below knowledge-base/, and this repository gets one file
// below that folder. From then on git lists every file of the other repository as a new file of this one, also those that only its
// own .git/info/exclude names. The automatic commit leaves them out, so the push does not publish them. Real git and the real
// catch-up, pull and push; only the transports, GitHub, the database answers and the alert sink are replaced. Synthesized data only.
import { execFileSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { SupabaseClient } from "@supabase/supabase-js";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { runGitDataLocal, type GitDataTransportOpts } from "./helpers/git-data-local-transport";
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

import { stageKnowledgeBase } from "@/server/connected-repo-git";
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
const SECRET = "KEY=not-for-github\n";
/**
 * Another repository: one file it has committed, two that only its own exclude file names, and one it does not have yet. `from`:
 * a clone, as of a recorded submodule. The one subfolder matters: `git status` names it as one entry.
 */
function repositoryAt(dir: string, from?: string) {
  mkdirSync(dir, { recursive: true });
  if (from) git(root, ["clone", "-q", `file://${from}`, dir]);
  else {
    git(dir, ["init", "-q", "-b", "main"]);
    commit(dir, "own.md", "of the other repository\n");
  }
  put(dir, ".git/info/exclude", "secret.env\nconfig/\n");
  put(dir, "secret.env", SECRET);
  put(dir, "config/prod.env", SECRET);
  put(dir, "draft.md", "draft\n");
}
/** Nobody can work with this one, for example a copied submodule. */
const brokenGit = (dir: string) => put(dir, ".git", "gitdir: /nowhere\n");
/** Every file of it is still there, and nothing of it is in any object that GitHub has. */
function expectKept(dir: string) {
  expect(["own.md", "secret.env", "draft.md"].map((f) => existsSync(join(dir, f)))).toEqual([true, true, true]);
  expect(readFileSync(join(dir, "secret.env"), "utf8")).toBe("KEY=not-for-github\n");
  expectNoSecret();
}
function expectNoSecret() {
  put(root, "secret", SECRET);
  const objects = git(H.github, ["cat-file", "--batch-all-objects", "--batch-check=%(objectname)"]);
  expect(objects).not.toContain(git(root, ["hash-object", "secret"]));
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
  H.transport.mockImplementation(async (args: string[], _key: string, _pin: string, o: GitDataTransportOpts) => {
    const out = runGitDataLocal(args, { exec: execFileSync, transportOpts: o, storesRoot: join(root, "stores"), fixtureRoot: root, gitFixtureEnv });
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
    repositoryAt(join(copy, PROJ), recorded ? join(origin, PROJ) : undefined);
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
    expect(leftOut().at(-1)).toMatchObject({ feature: "session-sync", extra: { stage: "push", userId: USER, files: 4, deletionsHeld: 0 } });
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
  for (const kind of ["folder", "file", "link"]) put(box, `${kind}/secret.env`, SECRET);
  put(box, "folder/.git/config", "");
  brokenGit(join(box, "file"));
  symlinkSync("/nowhere", join(box, "link/.git"));
  // Two folders down, and in a second new folder.
  put(box, "file/deep/er/secret.env", SECRET);
  put(copy, "knowledge-base/box2/file/secret.env", SECRET);
  brokenGit(join(copy, "knowledge-base/box2/file"));
  put(copy, "knowledge-base/plain/n.md", "n\n");
  await push();
  expect(published()).toEqual(["knowledge-base/box/*", "knowledge-base/box/a/deep/note.md", "knowledge-base/plain/n.md", "knowledge-base/plan.md"]);
  expect(leftOut()).toMatchObject([{ extra: { files: 5 } }]);
  expectNoSecret();
});

it("nothing but files of another repository: no commit", async () => {
  clones();
  put(copy, "knowledge-base/box/x.env", SECRET);
  brokenGit(join(copy, "knowledge-base/box"));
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

/** One note, saved before the turn. */
function savedNote(file: string, body: string) {
  put(origin, file, body);
  commit(origin, file, body);
}

describe("something of this repository is in the place of a folder of the other one (Z1)", () => {
  it.each(["a file", "a link"])("%s that is a folder now, with a broken `.git` in it or below it: nothing of the folder is published", async (kind) => {
    if (kind === "a file") savedNote("knowledge-base/x", "x\n");
    else {
      symlinkSync("plan.md", join(origin, "knowledge-base/x"));
      git(origin, ["add", "--", "knowledge-base/x"]);
      git(origin, ["commit", "-q", "-m", "a link"]);
    }
    clones();
    rmSync(join(copy, "knowledge-base/x"));
    put(copy, "knowledge-base/x/deep/secret.env", SECRET);
    put(copy, "knowledge-base/x/n.md", "n\n");
    brokenGit(join(copy, kind === "a file" ? "knowledge-base/x" : "knowledge-base/x/deep"));
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    // While something is left out, `x` is not taken off GitHub, so nothing can be saved in its place.
    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md", "knowledge-base/x"]);
    expectNoSecret();
    expect(leftOut()).toMatchObject([{ extra: { files: 2, deletionsHeld: 1 } }]);
  });

  it("the same with a working repository: the saved file stays on GitHub, and the folder is not recorded in its place", async () => {
    savedNote("knowledge-base/x", "x\n");
    clones();
    rmSync(join(copy, "knowledge-base/x"));
    repositoryAt(join(copy, "knowledge-base/x"));
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md", "knowledge-base/x"]);
    expect(git(H.github, ["show", "main:knowledge-base/x"])).toBe("x");
    expect(leftOut()).toMatchObject([{ extra: { files: 1, deletionsHeld: 1 } }]);
  });

  it("a submodule whose entry was removed while one file of this repository was staged below it", async () => {
    repositoryAt(join(origin, PROJ));
    git(origin, ["add", "--", PROJ]);
    git(origin, ["commit", "-q", "-m", "a submodule"]);
    clones();
    repositoryAt(join(copy, PROJ), join(origin, PROJ));
    savedBelow(true);
    git(other, ["push", "-q", `file://${H.github}`, "HEAD:main"]);
    git(copy, ["fetch", "-q", "origin", "main"]);
    git(copy, ["checkout", "-q", "FETCH_HEAD", "--", `${PROJ}/saved.md`]);
    git(copy, ["reset", "-q", "--soft", "HEAD"]);
    expect(git(copy, ["status", "--porcelain"])).toContain(`D  ${PROJ}`);
    await push();
    expect(git(copy, ["ls-tree", "-r", "--name-only", "HEAD", "--", PROJ])).toBe(`${PROJ}/saved.md`);
    expectKept(join(copy, PROJ));
  });
});

it("`knowledge-base/` itself is a working repository: a new folder in it is left out like a new file", async () => {
  clones();
  repositoryAt(join(copy, "knowledge-base"));
  put(copy, "knowledge-base/plan.md", "plan, changed\n");
  for (const name of ["secret.env", "draft.md", "own.md"]) rmSync(join(copy, "knowledge-base", name));
  await push();
  expect(published()).toEqual(["knowledge-base/plan.md"]);
  expect(git(H.github, ["show", "main:knowledge-base/plan.md"])).toBe("plan, changed");
  expectNoSecret();
  expect(leftOut()).toMatchObject([{ extra: { files: 1 } }]);
});

describe("a saved note moves to where the automatic commit leaves files out (Z2)", () => {
  const moves = [
    ["renamed there", `${PROJ}/a.md`, `${PROJ}/renamed.md`],
    ["moved into it", "knowledge-base/plan.md", `${PROJ}/plan.md`],
  ];
  it.each(moves)("%s: GitHub keeps it, and the deletion is saved when nothing is left out any more", async (_name, from, to) => {
    savedNote(`${PROJ}/a.md`, "a\n");
    clones();
    brokenGit(join(copy, PROJ));
    renameSync(join(copy, from), join(copy, to));
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md", `${PROJ}/a.md`]);
    expect(leftOut()).toMatchObject([{ extra: { files: 1, deletionsHeld: 1 } }]);

    rmSync(join(copy, PROJ, ".git"));
    await push();
    expect(published()).toContain(to);
    expect(published()).not.toContain(from);
  });

  it("into a folder in its own place, and nothing else changed: git's status shows the deletion only", async () => {
    clones();
    renameSync(join(copy, "knowledge-base/plan.md"), join(copy, "moving"));
    brokenGit(join(copy, "knowledge-base/plan.md"));
    renameSync(join(copy, "moving"), join(copy, "knowledge-base/plan.md/plan.md"));
    expect(git(copy, ["status", "--porcelain"])).toBe("D knowledge-base/plan.md");
    await push();
    expect(published()).toEqual(["knowledge-base/plan.md"]);
    expect(leftOut()).toMatchObject([{ extra: { files: 1, deletionsHeld: 1 } }]);
  });

  it("into an unborn repository in its own place (DI4-2): GitHub keeps the note and warns", async () => {
    savedNote("knowledge-base/other.md", "other\n");
    clones();
    renameSync(join(copy, "knowledge-base/plan.md"), join(copy, "moving"));
    mkdirSync(join(copy, "knowledge-base/plan.md"), { recursive: true });
    git(join(copy, "knowledge-base/plan.md"), ["init", "-q"]);
    renameSync(join(copy, "moving"), join(copy, "knowledge-base/plan.md/plan.md"));
    expect(git(copy, ["status", "--porcelain"])).toBe("D knowledge-base/plan.md");
    await push();
    expect(published()).toEqual(["knowledge-base/other.md", "knowledge-base/plan.md"]);
    expect(leftOut()).toMatchObject([{ extra: { files: 1, deletionsHeld: 1 } }]);
  });

  it("into an unreadable folder in its own place (DI4-2): GitHub keeps the note and warns", async () => {
    savedNote("knowledge-base/other.md", "other\n");
    clones();
    rmSync(join(copy, "knowledge-base/plan.md"));
    mkdirSync(join(copy, "knowledge-base/plan.md"), { recursive: true });
    chmodSync(join(copy, "knowledge-base/plan.md"), 0o444);
    await push().finally(() => chmodSync(join(copy, "knowledge-base/plan.md"), 0o755));
    expect(published()).toEqual(["knowledge-base/other.md", "knowledge-base/plan.md"]);
    expect(leftOut()).toMatchObject([{ extra: { files: 1, deletionsHeld: 1 } }]);
  });

  it("a working repository below a deleted note beside another left-out repository does not evict the note (DI4-1)", async () => {
    clones();
    rmSync(join(copy, "knowledge-base/plan.md"));
    repositoryAt(join(copy, "knowledge-base/plan.md/sub"));
    put(copy, `${PROJ}/secret.env`, SECRET);
    brokenGit(join(copy, PROJ));
    await push();
    expect(published()).toEqual(["knowledge-base/plan.md"]);
    expectNoSecret();
    expect(leftOut()).toMatchObject([{ extra: { files: 2, deletionsHeld: 1 } }]);
  });

  it("a working repository and a sibling unborn repository below a deleted note leave the note intact (DI4-1)", async () => {
    clones();
    rmSync(join(copy, "knowledge-base/plan.md"));
    repositoryAt(join(copy, "knowledge-base/plan.md/a_sub"));
    mkdirSync(join(copy, "knowledge-base/plan.md/z_unborn"), { recursive: true });
    git(join(copy, "knowledge-base/plan.md/z_unborn"), ["init", "-q"]);
    put(copy, "knowledge-base/plan.md/z_unborn/plan.md", "moved\n");
    await push();
    expect(published()).toEqual(["knowledge-base/plan.md"]);
    expect(leftOut()).toMatchObject([{ extra: { files: 2, deletionsHeld: 1 } }]);
  });

  it("a new file in the place of the moved note, or of its folder, waits with it", async () => {
    savedNote("knowledge-base/old/b.md", "b\n");
    clones();
    brokenGit(join(copy, PROJ));
    for (const name of ["plan.md", "old/b.md"]) renameSync(join(copy, "knowledge-base", name), join(copy, PROJ, name.replace("/", "-")));
    put(copy, "knowledge-base/plan.md/n.md", "n\n");
    rmSync(join(copy, "knowledge-base/old"), { recursive: true });
    put(copy, "knowledge-base/old", "a file now\n");
    await push();
    expect(published()).toEqual(["knowledge-base/old/b.md", "knowledge-base/plan.md"]);
    expect(leftOut()).toMatchObject([{ extra: { files: 4, deletionsHeld: 2 } }]);
  });

  it("a file that was staged and then removed is not published, also while something is left out", async () => {
    clones();
    put(copy, "knowledge-base/oops.env", SECRET);
    git(copy, ["add", "--", "knowledge-base/oops.env"]);
    rmSync(join(copy, "knowledge-base/oops.env"));
    put(copy, `${PROJ}/draft.md`, "draft\n");
    brokenGit(join(copy, PROJ));
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md"]);
    expectNoSecret();
  });
});

describe("what is no other repository is saved (Z3)", () => {
  it.each(["file", "folder"])("an empty `.git` %s in `knowledge-base/` and in a new folder", async (kind) => {
    clones();
    for (const dir of ["knowledge-base", "knowledge-base/new"]) {
      put(copy, `${dir}/n.md`, "n\n");
      if (kind === "file") put(copy, `${dir}/.git`, "");
      else mkdirSync(join(copy, dir, ".git"));
    }
    await push();
    expect(published()).toEqual(["knowledge-base/n.md", "knowledge-base/new/n.md", "knowledge-base/plan.md"]);
    expect(leftOut()).toEqual([]);
  });
});

/** A name in an old encoding: no valid UTF-8. */
const latin1 = (...path: string[]) => Buffer.from(join(...path), "latin1");

it("names that are not UTF-8: a `.git` below one counts, and a note with such a name is saved beside it (Z3)", async () => {
  clones();
  mkdirSync(latin1(copy, "knowledge-base/box/caf\xe9"), { recursive: true });
  writeFileSync(latin1(copy, "knowledge-base/box/caf\xe9/.git"), "gitdir: /nowhere\n");
  writeFileSync(latin1(copy, "knowledge-base/box/caf\xe9/secret.env"), SECRET);
  writeFileSync(latin1(copy, "knowledge-base/box/caf\xe9.md"), "note\n");
  await push();
  expect(published()).toEqual(['"knowledge-base/box/caf\\351.md"', "knowledge-base/plan.md"]);
  expectNoSecret();
  expect(leftOut()).toMatchObject([{ extra: { files: 1 } }]);

  writeFileSync(latin1(copy, "knowledge-base/box/caf\xe9.md"), "changed\n");
  await push();
  expect(git(copy, ["show", "HEAD", "--format=", "--name-only"])).toBe('"knowledge-base/box/caf\\351.md"');
  expect(git(copy, ["status", "--porcelain", "--untracked-files=no"])).toBe("");
});

it("a bare repository has no `.git`, and is another repository too (Z3)", async () => {
  clones();
  git(root, ["init", "-q", "--bare", join(copy, "knowledge-base/mirror.git")]);
  put(copy, "knowledge-base/mirror.git/secret.env", SECRET);
  put(copy, "knowledge-base/note.md", "note\n");
  await push();
  expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md"]);
  expectNoSecret();
  expect(leftOut()).toHaveLength(1);
});

it("a folder that git lists and that we cannot look into counts as another repository", async () => {
  clones();
  put(copy, "knowledge-base/closed/n.md", "n\n");
  put(copy, "knowledge-base/note.md", "note\n");
  chmodSync(join(copy, "knowledge-base/closed"), 0o444);
  await push().finally(() => chmodSync(join(copy, "knowledge-base/closed"), 0o755));
  expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md"]);
});

describe("one state does not stop the save of the other notes (Z4)", () => {
  // Names of 3,000 bytes, so that few files fill the limits.
  const longFolder = Array.from({ length: 12 }, (_, i) => String(i % 10).repeat(240)).join("/");
  it.each([
    ["the names of its files are too long together for one command", 2_200],
    ["the list of its files is over 16 MB", 5_800],
  ])("a large new folder beside a broken `.git`: %s", async (_name, count) => {
    clones();
    put(copy, `knowledge-base/big/repo/secret.env`, SECRET);
    brokenGit(join(copy, "knowledge-base/big/repo"));
    mkdirSync(join(copy, "knowledge-base/big", longFolder), { recursive: true });
    for (let i = 0; i < count; i++) writeFileSync(join(copy, "knowledge-base/big", longFolder, `${i}.md`), "");
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    expect(H.report).not.toHaveBeenCalled();
    const names = git(H.github, ["ls-tree", "--name-only", `main:knowledge-base/big/${longFolder}`]).split("\n");
    expect([names.length, git(H.github, ["show", "main:knowledge-base/note.md"])]).toEqual([count, "note"]);
    expectNoSecret();
  }, 30_000);

  it("a note that was removed with `git rm`", async () => {
    savedNote("knowledge-base/gone.md", "gone\n");
    clones();
    git(copy, ["rm", "-q", "--", "knowledge-base/gone.md"]);
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md"]);
  });

  it("a repository without a commit", async () => {
    clones();
    put(copy, `${PROJ}/draft.md`, "draft\n");
    git(join(copy, PROJ), ["init", "-q"]);
    put(copy, "knowledge-base/note.md", "note\n");
    await push();
    expect(published()).toEqual(["knowledge-base/note.md", "knowledge-base/plan.md"]);
    expect(H.report).not.toHaveBeenCalled();
    expect(leftOut()).toMatchObject([{ extra: { files: 1 } }]);
  });
});

it("the look at the files lets other work of the process run (Z1)", async () => {
  clones();
  for (let i = 0; i < 200; i++) put(copy, `knowledge-base/new/${i}.md`, "n\n");
  brokenGit(join(copy, "knowledge-base/new"));
  let now = 0;
  const clock = vi.spyOn(performance, "now").mockImplementation(() => (now += 11));
  const pause = vi.spyOn(globalThis, "setImmediate");
  await stageKnowledgeBase(copy, [{ xy: "??", path: "knowledge-base/new/" }]);
  const pauses = pause.mock.calls.length;
  clock.mockRestore();
  pause.mockRestore();
  expect(pauses).toBeGreaterThanOrEqual(200);
});
