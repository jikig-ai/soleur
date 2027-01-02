// #15006: a session starts in a working copy that already exists. Real git on real shallow repositories; only the ssh transport
// (test/helpers/git-data-local-transport.ts), GitHub, the membership answer and the alert sink are replaced. The rulings named in
// the rows are in the plan and in ADR-358.
import { execFileSync } from "node:child_process";
import {
  appendFileSync,
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  readlinkSync,
  renameSync,
  rmSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { runGitDataLocal } from "./helpers/git-data-local-transport";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const H = vi.hoisted(() => ({
  store: true,
  /** What the membership check answers; null is no answer. */
  member: true as boolean | null,
  transport: vi.fn(),
  github: vi.fn(),
  logWarn: vi.fn(),
  report: vi.fn(),
  info: vi.fn(),
}));
vi.mock("@/server/observability", async (original) => ({
  ...(await original<typeof import("@/server/observability")>()),
  reportSilentFallback: H.report,
  infoSilentFallback: H.info,
}));
vi.mock("@/server/logger", async (original) => ({
  ...(await original<typeof import("@/server/logger")>()),
  createChildLogger: () => ({ info: vi.fn(), warn: H.logWarn, error: vi.fn(), debug: vi.fn() }),
}));
vi.mock("@/server/workspace-resolver", () => ({ isGitDataStoreEnabled: () => H.store }));
vi.mock("@/server/current-repo-url", () => ({ getCurrentRepoUrl: async () => "https://github.com/acme/site" }));
vi.mock("@/lib/supabase/tenant", async (original) => ({
  ...(await original<typeof import("@/lib/supabase/tenant")>()),
  getFreshTenantClient: async () => ({ rpc: async () => ({ data: H.member, error: null }) }),
}));
vi.mock("@/server/git-auth", async (original) => ({
  ...(await original<typeof import("@/server/git-auth")>()),
  gitWithPrivateKeyAuth: H.transport,
  gitWithInstallationAuth: H.github,
}));

import { withWorkspaceGitLock } from "@/server/connected-repo-git";
import { GitDataHostKeyPinError } from "@/server/git-data-pin-fault";
import { GitDataUrlRewriteError } from "@/server/git-data-url-guard";
import { hasGitDataMarker, writeGitDataMarker, writeWorkspaceErasureTombstone } from "@/server/git-data-markers";
import { __setCatchUpLimitsForTests, bringCopyUpToSavedWork } from "@/server/store-catch-up";
import { __resetCatchUpStateForTests, lastCopyBehindCause } from "@/server/store-catch-up-state";
import { withWorkspacePermissionLock } from "@/server/workspace-permission-lock";
import { beginReapChild, beginWorkspaceProvision, __resetReapGuardForTests } from "@/server/workspace-reap-guard";

const WS = "11111111-1111-4111-8111-111111111111";
const USER = "77777777-7777-4777-8777-777777777777";
const MATE = "88888888-8888-4888-8888-888888888888";
const heads = (user = USER) => `refs/soleur/worktrees/${user}/heads`;
const TIP_REF = "refs/remotes/git-data/main";

let root = "";
let copy = "";
let other = "";
let store = "";
let origin = "";
const { git, commit } = realGit({ exec: execFileSync, gitFixtureEnv, root: () => root });
const head = (dir = copy) => git(dir, ["rev-parse", "HEAD"]);
const mine = (file: string, body = "mine\n") => writeFileSync(join(copy, file), body);
const read = (file: string) => readFileSync(join(copy, file), "utf8");
const card = (user = USER) => hasGitDataMarker("overlay-pending", WS, user);
const oldCard = () => writeGitDataMarker("overlay-pending", WS, USER);
type Alert = { feature: string; op: string; tags: Record<string, string>; extra: Record<string, unknown>; fingerprint?: string[] };
/** `reason` or `reason/cause` of every alert so far. */
const alerts = () =>
  H.report.mock.calls.map((c) => c[1] as Alert).map(({ tags }) => (tags.cause ? `${tags.reason}/${tags.cause}` : tags.reason));
const warnings = () => H.logWarn.mock.calls.map((c) => c[0] as Record<string, unknown>);
const installationId = vi.fn(async (): Promise<number | null> => 1);
const start = async (user = USER) =>
  bringCopyUpToSavedWork({ userId: user, workspaceId: WS, workspacePath: copy, installationId });
const outcome = async (user = USER) => {
  const result = await start(user);
  return result.outcome === "copy_behind" ? `${result.outcome}/${result.cause}` : result.outcome;
};
/** The other host saves a branch of its copy as this user's `name`. */
const save = (name = "main", user = USER, from = other) =>
  git(from, ["push", "-q", "--force", `file://${store}`, `HEAD:${heads(user)}/${name}`]);
/** This copy saves its own `main`, as a session end does. */
const saveHere = () => save("main", USER, copy);
const theirs = (...files: string[]) => {
  for (const f of files) commit(other, f, "theirs\n");
  save();
  return head(other);
};
const planted = (name: string) => join(root, name);
/** An executable that leaves a file behind when it runs. */
function trap(name: string): string {
  const script = planted(`${name}.sh`);
  writeFileSync(script, `#!/bin/sh\ntouch '${planted(`${name}.ran`)}'\ncat\n`);
  chmodSync(script, 0o755);
  return script;
}
const ran = (name: string) => existsSync(planted(`${name}.ran`));

/** Bytes, mode and link target of every file, the index, the branch, its log and HEAD. Not `git status`: it rewrites the index. */
function snapshot() {
  const files = (readdirSync(copy, { recursive: true, withFileTypes: true }) as import("node:fs").Dirent[])
    .map((e) => ({ e, p: join(e.parentPath, e.name) }))
    .filter(({ p }) => p !== join(copy, ".git") && !p.startsWith(join(copy, ".git/")))
    .sort((a, b) => (a.p < b.p ? -1 : 1))
    .map(({ e, p }) => {
      const body = e.isSymbolicLink() ? readlinkSync(p) : e.isFile() ? readFileSync(p).toString("base64") : "";
      return [p, lstatSync(p).mode, body];
    });
  const log = join(copy, ".git", "logs", "refs", "heads", "main");
  return {
    files,
    index: git(copy, ["ls-files", "--stage", "-t"]),
    refs: git(copy, ["for-each-ref", "refs/heads", "refs/tags", "refs/stash"]),
    head: readFileSync(join(copy, ".git", "HEAD"), "utf8"),
    log: existsSync(log) ? readFileSync(log, "utf8") : null,
  };
}
async function expectUntouched(expected: string) {
  const before = snapshot();
  expect(await outcome()).toBe(expected);
  expect(snapshot()).toEqual(before);
}

const transport = (args: string[], cwd: string) =>
  runGitDataLocal(args, { exec: execFileSync, transportOpts: { cwd }, storesRoot: join(root, "stores"), fixtureRoot: root, gitFixtureEnv });

beforeEach(() => {
  vi.clearAllMocks();
  __resetCatchUpStateForTests();
  __resetReapGuardForTests();
  __setCatchUpLimitsForTests({ reuseMs: 0, lockFileMs: 200 });
  H.store = true;
  H.member = true;
  installationId.mockResolvedValue(1);
  root = mkdtempSync(join(tmpdir(), "store-catch-up-"));
  origin = join(root, "origin");
  store = join(root, "stores", `${WS}.git`);
  copy = join(root, "worktrees", WS);
  other = join(root, "other-host");
  mkdirSync(join(root, "stores"));
  mkdirSync(join(root, "worktrees"));
  buildOriginAndStore({ git, commit }, { root, origin, store });
  for (const dir of [copy, other]) git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, dir]);
  vi.stubEnv("WORKTREE_ROOT", join(root, "worktrees"));
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_DATA_SSH_HOST", "10.0.1.20");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", makeEd25519Pin());
  H.transport.mockImplementation(async (args: string[], _key: string, _pin: string, o: { cwd: string }) => ({
    stdout: transport(args, o.cwd),
  }));
  H.github.mockImplementation(async (args: string[], _id: number, o: { cwd: string }) =>
    execFileSync("git", ["-c", `url.file://${origin}.insteadOf=https://github.com/acme/site.git`, ...args], { cwd: o.cwd, env: gitFixtureEnv(root) }),
  );
});
afterEach(() => {
  __setCatchUpLimitsForTests(null);
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllEnvs();
  rmSync(root, { recursive: true, force: true });
});

describe("a copy behind the saved work", () => {
  it("is brought up to it; edited, deleted, untracked and ignored files that it does not change stay; one info event (H2)", async () => {
    commit(origin, "keep.txt", "k\n");
    git(copy, ["pull", "-q"]);
    git(other, ["pull", "-q"]);
    const tip = theirs("b.txt");
    mine("a.txt", "edited\n");
    rmSync(join(copy, "keep.txt"));
    mine("notes", "untracked\n");
    writeFileSync(join(copy, ".git", "info", "exclude"), "secret.env\n");
    mine("secret.env", "K=1\n");
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(tip);
    expect([read("a.txt"), read("b.txt"), read("notes"), read("secret.env")]).toEqual(["edited\n", "theirs\n", "untracked\n", "K=1\n"]);
    expect(existsSync(join(copy, "keep.txt"))).toBe(false);
    expect([card(), alerts()]).toEqual([false, []]);
    expect(H.info).toHaveBeenCalledOnce();
    const event = H.info.mock.calls[0][1];
    expect(event).toMatchObject({ feature: "store-catch-up", op: "forwarded" });
    expect([Object.keys(event.tags), Object.keys(event.extra)]).toEqual([["host"], ["duration_ms"]]);
  });

  it("an earlier card goes", async () => {
    oldCard();
    theirs("b.txt");
    expect(await outcome()).toBe("forwarded");
    expect(card()).toBe(false);
  });

  it("a branch the user made here is brought up to date too (Q6)", async () => {
    git(copy, ["checkout", "-q", "-b", "feature"]);
    commit(other, "b.txt", "x\n");
    save("feature");
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(head(other));
  });

  it("whose link to the saved work a shallow clone cut off is compared again after fetching older commits, once (C2, Q4)", async () => {
    commit(origin, "c.txt", "on GitHub\n");
    git(origin, ["branch", "feature/main"]);
    git(copy, ["update-ref", "refs/remotes/origin/gone", "HEAD"]);
    git(copy, ["update-ref", "refs/remotes/origin/feature/gone", "HEAD"]);
    rmSync(other, { recursive: true });
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, other]);
    const tip = theirs("b.txt");
    writeFileSync(join(copy, ".git", "FETCH_HEAD"), "the user's own\n");
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(tip);
    expect([card(), alerts()]).toEqual([false, []]);
    const [[list, , listOpts], [fetch, , fetchOpts], ...more] = H.github.mock.calls;
    expect(more).toEqual([]);
    expect(list.slice(0, 3)).toEqual(["ls-remote", "--heads", "https://github.com/acme/site.git"]);
    expect(list.slice(3)).toEqual(["refs/heads/main", "refs/heads/feature/gone", "refs/heads/gone"]);
    expect(fetch.slice(-2)).toEqual(["https://github.com/acme/site.git", "+refs/heads/main:refs/remotes/origin/main"]);
    expect(fetch).toEqual(expect.arrayContaining(["--no-auto-maintenance", "--no-write-fetch-head", "--no-tags"]));
    for (const o of [listOpts, fetchOpts]) {
      expect(o).toMatchObject({ scope: { owner: "acme", repo: "site", permissions: { contents: "read" } }, noLazyFetch: true, signal: expect.any(AbortSignal) });
    }
    expect(readFileSync(join(copy, ".git", "FETCH_HEAD"), "utf8")).toBe("the user's own\n");
  });
});

describe("a file or an operation of the user's is in the way: nothing changes, card, one alert (CPO condition 6)", () => {
  const exclude = (line: string) => writeFileSync(join(copy, ".git", "info", "exclude"), `${line}\n`);
  it.each<[string, () => void]>([
    ["an edited file", () => mine("a.txt")],
    [
      "an edited file, and the config asks for an autostash (M3)",
      () => {
        git(copy, ["config", "merge.autostash", "true"]);
        mine("a.txt");
      },
    ],
    [
      "a staged file",
      () => {
        mine("a.txt");
        git(copy, ["add", "a.txt"]);
      },
    ],
    ["an untracked file", () => mine("b.txt")],
    [
      "an ignored file (M3)",
      () => {
        exclude("b.txt");
        mine("b.txt");
      },
    ],
    [
      "an ignored folder where the saved work has a file",
      () => {
        exclude("b.txt/");
        mkdirSync(join(copy, "b.txt"));
        mine("b.txt/x");
      },
    ],
    ["a deleted file (M2)", () => rmSync(join(copy, "a.txt"))],
    [
      "a deleted file, and core.ignoreStat hides it (M2)",
      () => {
        git(copy, ["config", "core.ignoreStat", "true"]);
        git(copy, ["update-index", "--really-refresh"]);
        rmSync(join(copy, "a.txt"));
      },
    ],
    [
      "a deleted file marked assume-unchanged",
      () => {
        git(copy, ["update-index", "--assume-unchanged", "a.txt"]);
        rmSync(join(copy, "a.txt"));
      },
    ],
    [
      "a deleted file with the skip-worktree bit alone",
      () => {
        git(copy, ["update-index", "--skip-worktree", "a.txt"]);
        rmSync(join(copy, "a.txt"));
      },
    ],
    [
      "a folder where a file was",
      () => {
        rmSync(join(copy, "a.txt"));
        mkdirSync(join(copy, "a.txt"));
      },
    ],
    [
      "an edit of the same size in the same second (C3)",
      () => {
        git(copy, ["update-index", "--refresh"]);
        mine("a.txt", "z1\n");
      },
    ],
    [
      "an edit of the same size by a tool that keeps the file's date, and the config ignores the other marks of a change (C3)",
      () => {
        const file = join(copy, "a.txt");
        utimesSync(file, 1_000, 1_000);
        git(copy, ["config", "core.trustctime", "false"]);
        git(copy, ["config", "core.checkStat", "minimal"]);
        git(copy, ["update-index", "--refresh"]);
        execFileSync("sleep", ["1.1"], { env: gitFixtureEnv(root) }); // git compares whole seconds
        mine("a.txt", "z1\n");
        utimesSync(file, 1_000, 1_000);
      },
    ],
    [
      "a changed file permission that the config hides (D7)",
      () => {
        git(copy, ["config", "core.fileMode", "false"]);
        chmodSync(join(copy, "a.txt"), 0o755);
      },
    ],
    [
      "a file the user stopped tracking, which the saved work deletes (CQ1)",
      () => {
        git(other, ["rm", "-q", "a.txt"]);
        git(other, ["commit", "-q", "-m", "gone"]);
        save();
        git(copy, ["rm", "-q", "--cached", "a.txt"]);
      },
    ],
    [
      "a deleted file that is a link in the saved work",
      () => {
        rmSync(join(other, "a.txt"));
        symlinkSync("b.txt", join(other, "a.txt"));
        git(other, ["commit", "-q", "-a", "-m", "link"]);
        save();
        rmSync(join(copy, "a.txt"));
      },
    ],
    ["a cherry-pick", () => writeFileSync(join(copy, ".git", "CHERRY_PICK_HEAD"), `${head()}\n`)],
    ["a revert", () => writeFileSync(join(copy, ".git", "REVERT_HEAD"), `${head()}\n`)],
    ["a merge", () => writeFileSync(join(copy, ".git", "MERGE_HEAD"), `${head()}\n`)],
    ["a patch series", () => mkdirSync(join(copy, ".git", "rebase-apply"))],
    ["a rebase", () => mkdirSync(join(copy, ".git", "rebase-merge"))],
    [
      "a conflict in the index",
      () => {
        const id = git(copy, ["rev-parse", "HEAD:a.txt"]);
        const entry = [1, 2, 3].map((stage) => `100644 ${id} ${stage}\tc.txt`).join("\n");
        execFileSync("git", ["update-index", "--index-info"], { cwd: copy, env: gitFixtureEnv(root), input: `${entry}\n` });
      },
    ],
  ])("%s", async (_name, change) => {
    theirs("a.txt", "b.txt");
    change();
    await expectUntouched("copy_behind/local_change");
    expect(card()).toBe(true);
    expect(alerts()).toEqual(["copy_behind/local_change"]);
    const { feature, op, tags, extra, fingerprint } = H.report.mock.calls[0][1] as Alert;
    expect([feature, op]).toEqual(["git-data-availability", "git-data-unavailable"]);
    expect(Object.keys(tags).sort()).toEqual(["cause", "phase", "reason", "user_id_hash"]);
    expect(extra).toEqual(tags);
    expect(fingerprint).toEqual(["git-data-unavailable", "copy_behind", "local_change"]);
    expect(H.info).not.toHaveBeenCalled();
    expect(lastCopyBehindCause(WS, USER, copy)).toBe("local_change");
  });

  it("the second of two deleted files (M8)", async () => {
    commit(origin, "zz.txt", "z\n");
    git(copy, ["pull", "-q"]);
    git(other, ["pull", "-q"]);
    theirs("zz.txt");
    rmSync(join(copy, "a.txt"));
    rmSync(join(copy, "zz.txt"));
    await expectUntouched("copy_behind/local_change");
  });

  it("a folder replaced by a link to one that has the file (S8)", async () => {
    mkdirSync(join(origin, "d"));
    commit(origin, "d/f.txt", "f\n");
    git(copy, ["pull", "-q"]);
    git(other, ["pull", "-q"]);
    theirs("d/f.txt");
    renameSync(join(copy, "d"), join(copy, "moved"));
    symlinkSync("moved", join(copy, "d"));
    await expectUntouched("copy_behind/local_change");
  });

  describe("a repository of its own inside the copy, recorded in a commit (V1)", () => {
    const nested = (path: string) => {
      const dir = join(copy, path);
      mkdirSync(dir, { recursive: true });
      git(dir, ["init", "-q"]);
      commit(dir, "n", "n\n");
      git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head(dir)},${path}`]);
      git(copy, ["commit", "-q", "-m", "record it"]);
      saveHere();
      git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
      git(other, ["rm", "-q", "--cached", path]);
      rmSync(join(other, path.split("/")[0]), { recursive: true });
    };
    it.each<[string, string, () => void]>([
      ["a file takes its place", "tool", () => void commit(other, "tool", "x\n")],
      [
        "a link takes its place",
        "tool",
        () => {
          symlinkSync("a.txt", join(other, "tool"));
          git(other, ["add", "tool"]);
          git(other, ["commit", "-q", "-m", "link"]);
        },
      ],
      ["a file takes the place of the folder above it", "d/tool", () => void commit(other, "d", "x\n")],
      [
        "it is gone, and a file lands inside it",
        "tool",
        () => {
          mkdirSync(join(other, "tool"));
          commit(other, "tool/x", "x\n");
        },
      ],
    ])("%s: kept; once the whole folder is moved away, the saved work is loaded (CPO condition 4)", async (_name, path, change) => {
      // Without `--ignore-submodules=none` git would leave its removal out of the list.
      commit(copy, ".gitmodules", `[submodule "t"]\n\tpath = ${path}\n\turl = ./x\n\tignore = all\n`);
      nested(path);
      mkdirSync(join(copy, path, "x"));
      mine(`${path}/x/unsaved`);
      change();
      save();
      await expectUntouched("copy_behind/local_change");
      mkdirSync(join(copy, "moved"));
      renameSync(join(copy, path), join(copy, "moved/repo"));
      mkdirSync(join(copy, path));
      expect(await outcome()).toBe("forwarded");
      expect([head(), card()]).toEqual([head(other), false]);
      expect([readdirSync(join(copy, "moved/repo")).sort(), read("moved/repo/x/unsaved")]).toEqual([[".git", "n", "x"], "mine\n"]);
    });
  });

  describe("work that is staged and in no commit, where the saved work puts a file or a link (E1)", () => {
    const stage = (path: string) => {
      mkdirSync(join(copy, path, ".."), { recursive: true });
      mine(path);
      git(copy, ["add", path]);
    };
    const nestedStaged = (path: string) => {
      const dir = join(copy, path);
      mkdirSync(join(dir, "x"), { recursive: true });
      git(dir, ["init", "-q"]);
      commit(dir, "n", "n\n");
      mine(`${path}/x/unsaved`);
      git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head(dir)},${path}`]);
    };
    const savedFolder = () => {
      mkdirSync(join(copy, "d"));
      commit(copy, "d/old", "old\n");
      saveHere();
      git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
      git(other, ["rm", "-q", "-r", "d"]);
    };
    const savedLink = (path: string) => {
      symlinkSync("a.txt", join(other, path));
      git(other, ["add", path]);
      git(other, ["commit", "-q", "-m", "link"]);
      save();
    };
    it.each<[string, () => void]>([
      [
        "a staged file beside a saved one; the folder becomes a file",
        () => {
          savedFolder();
          stage("d/new");
          theirs("d");
        },
      ],
      [
        "a staged file in a new folder; a file takes the folder's name",
        () => {
          stage("d/new");
          theirs("d");
        },
      ],
      [
        "a staged file two folders down; a link takes the name of the upper one",
        () => {
          stage("d/e/new");
          savedLink("d");
        },
      ],
      [
        "a file that the user moved into a new folder; a file takes the folder's name",
        () => {
          mkdirSync(join(copy, "docs"));
          git(copy, ["mv", "a.txt", "docs/a.txt"]);
          theirs("docs");
        },
      ],
      [
        "a staged repository; a file takes the place of the folder above it",
        () => {
          savedFolder();
          nestedStaged("d/tool");
          theirs("d");
        },
      ],
      [
        "a staged repository; a file lands inside it, where it has a folder",
        () => {
          nestedStaged("tool");
          mkdirSync(join(other, "tool"));
          theirs("tool/x");
        },
      ],
    ])("%s: kept", async (_name, change) => {
      change();
      await expectUntouched("copy_behind/local_change");
      expect([card(), alerts()]).toEqual([true, ["copy_behind/local_change"]]);
    });

    /** Files that both copies have. */
    const shared = (...files: string[]) => {
      for (const f of files) {
        mkdirSync(join(origin, f, ".."), { recursive: true });
        commit(origin, f, "first\n");
      }
      for (const dir of [copy, other]) git(dir, ["pull", "-q"]);
    };
    const becomesFile = (path: string) => {
      git(other, ["rm", "-q", "-r", path]);
      theirs(path);
    };
    const becomesSubmodule = (path: string) => {
      git(other, ["rm", "-q", "-r", path]);
      git(other, ["update-index", "--add", "--cacheinfo", `160000,${head(other)},${path}`]);
      git(other, ["commit", "-q", "-m", "submodule"]);
      save();
    };
    /** A repository made in a folder of tracked files. */
    const ownGit = (path: string) => {
      git(join(copy, path), ["init", "-q"]);
      commit(join(copy, path), "own", "own\n");
      rmSync(join(copy, path, "own"));
    };
    it.each<[string, () => void]>([
      [
        "a staged edit of a saved file",
        () => {
          shared("d/old");
          stage("d/old");
          becomesFile("d");
        },
      ],
      [
        "a staged edit that only the index still has",
        () => {
          shared("d/old");
          stage("d/old");
          rmSync(join(copy, "d/old"));
          becomesFile("d");
        },
      ],
      [
        "a new staged file that only the index still has",
        () => {
          shared("d/old");
          stage("d/new");
          rmSync(join(copy, "d/new"));
          becomesFile("d");
        },
      ],
      [
        "a new staged file two folders down that only the index still has",
        () => {
          shared("d/old");
          stage("d/e/new");
          rmSync(join(copy, "d/e"), { recursive: true });
          becomesFile("d");
        },
      ],
      [
        "a file that the user put where a recorded repository was",
        () => {
          shared("d/old");
          git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head()},d/tool`]);
          git(copy, ["commit", "-q", "-m", "record it"]);
          saveHere();
          git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
          mine("d/tool");
          rmSync(join(other, "d/tool"), { recursive: true, force: true });
          becomesFile("d");
        },
      ],
      [
        "a folder of tracked files with a repository of its own, and a file above it",
        () => {
          shared("d/tool/f");
          ownGit("d/tool");
          becomesFile("d");
        },
      ],
      [
        "a folder of tracked files with a repository of its own, and a file in its place",
        () => {
          shared("tool/f");
          ownGit("tool");
          becomesFile("tool");
        },
      ],
      [
        "a staged edit, and a submodule in the folder's place",
        () => {
          shared("d/old");
          stage("d/old");
          becomesSubmodule("d");
        },
      ],
      [
        "a new staged file, and a submodule in the folder's place: git would leave the submodule out of the index",
        () => {
          // Without `--ignore-submodules=none` git would leave it out of the list.
          commit(origin, ".gitmodules", '[submodule "t"]\n\tpath = d\n\turl = ./x\n\tignore = all\n');
          shared("d/old");
          stage("d/new");
          becomesSubmodule("d");
        },
      ],
    ])("%s: kept (W1)", async (_name, change) => {
      change();
      await expectUntouched("copy_behind/local_change");
    });

    it.each<[string, () => void]>([
      ["with odd names", () => shared("d/old", "d/\u00e9 \u00fc", "d/e/deep")],
      [
        "where the user deleted and staged one",
        () => {
          shared("d/old", "d/two");
          git(copy, ["rm", "-q", "d/two"]);
        },
      ],
      [
        "with an empty folder in it",
        () => {
          shared("d/old");
          mkdirSync(join(copy, "d/empty"));
        },
      ],
    ])("but a folder of saved files %s becomes a file (W1)", async (_name, change) => {
      change();
      becomesFile("d");
      expect(await outcome()).toBe("forwarded");
      expect([head(), read("d")]).toEqual([head(other), "theirs\n"]);
    });

    it.each([["staged", true], ["untracked", false]])("a file, %s, whose name the saved work uses for a folder: kept too", async (_name, staged) => {
      mine("d");
      if (staged) git(copy, ["add", "d"]);
      mkdirSync(join(other, "d"));
      theirs("d/x");
      await expectUntouched("copy_behind/local_change");
    });

    it("a staged file that the user moved away: in the way until it is unstaged too (W1)", async () => {
      stage("d/new");
      const tip = theirs("d");
      renameSync(join(copy, "d/new"), join(copy, "moved"));
      await expectUntouched("copy_behind/local_change");
      git(copy, ["rm", "-q", "--cached", "d/new"]);
      expect(await outcome()).toBe("forwarded");
      expect([head(), read("moved"), read("d"), card()]).toEqual([tip, "mine\n", "theirs\n", false]);
    });

    it("but staged work that nothing touches does not stop the saved work, and stays staged", async () => {
      stage("d/new");
      const tip = theirs("b.txt", "dd");
      expect(await outcome()).toBe("forwarded");
      expect([head(), read("d/new"), git(copy, ["diff", "--cached", "--name-only"])]).toEqual([tip, "mine\n", "d/new"]);
    });
  });

  it("not when the saved work moves a submodule to another commit: its folder stays as it is (V1)", async () => {
    const dir = join(copy, "tool");
    mkdirSync(dir);
    git(dir, ["init", "-q"]);
    commit(dir, "n", "n\n");
    git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head(dir)},tool`]);
    git(copy, ["commit", "-q", "-m", "record it"]);
    saveHere();
    git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
    git(other, ["update-index", "--cacheinfo", `160000,${head(other)},tool`]);
    git(other, ["commit", "-q", "-m", "move it"]);
    save();
    expect(await outcome()).toBe("forwarded");
    expect([head(), read("tool/n"), card()]).toEqual([head(other), "n\n", false]);
  });

  const recorded = () => {
    const dir = join(copy, "tool");
    mkdirSync(dir);
    git(dir, ["init", "-q"]);
    commit(dir, "n", "n\n");
    git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head(dir)},tool`]);
    git(copy, ["commit", "-q", "-m", "record it"]);
    saveHere();
    git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
    git(other, ["rm", "-q", "--cached", "tool"]);
    rmSync(join(other, "tool"), { recursive: true, force: true });
  };

  it("not when the saved work only removes a recorded repository: its folder stays (W1)", async () => {
    recorded();
    git(other, ["commit", "-q", "-m", "gone"]);
    save();
    expect(await outcome()).toBe("forwarded");
    expect([head(), read("tool/n"), existsSync(join(copy, "tool/.git/HEAD"))]).toEqual([head(other), "n\n", true]);
  });

  it.each(["n", "unsaved"])("a file of the saved work on a file inside a recorded repository, %s (W1)", async (name) => {
    recorded();
    mine(`tool/${name}`);
    mkdirSync(join(other, "tool"));
    theirs(`tool/${name}`);
    await expectUntouched("copy_behind/local_change");
  });

  it("edits that a killed merge parked: refused, and they stay reachable (R5, M9)", async () => {
    theirs("b.txt");
    mine("a.txt");
    const parked = git(copy, ["stash", "create"]);
    writeFileSync(join(copy, ".git", "MERGE_AUTOSTASH"), `${parked}\n`);
    await expectUntouched("copy_behind/local_change");
    expect(git(copy, ["for-each-ref", "--format=%(objectname)", "refs/soleur"])).toContain(parked);
  });

  it("not when the saved work deletes the same file", async () => {
    git(other, ["rm", "-q", "a.txt"]);
    git(other, ["commit", "-q", "-m", "gone"]);
    save();
    rmSync(join(copy, "a.txt"));
    expect(await outcome()).toBe("forwarded");
    expect(existsSync(join(copy, "a.txt"))).toBe(false);
  });

  it("the user moves the file away and starts a new chat inside 60 s: loaded, card gone (CPO condition 4)", async () => {
    __setCatchUpLimitsForTests(null);
    const tip = theirs("b.txt");
    mine("b.txt");
    expect(await outcome()).toBe("copy_behind/local_change");
    expect(card()).toBe(true);
    renameSync(join(copy, "b.txt"), join(copy, "b.kept.txt"));
    expect(await outcome()).toBe("forwarded");
    expect([head(), card(), read("b.kept.txt"), read("b.txt")]).toEqual([tip, false, "mine\n", "theirs\n"]);
    expect(lastCopyBehindCause(WS, USER, copy)).toBeNull();
  });
});

describe("what git drops or hides while it exits 0 (X1, X2, X3)", () => {
  const put = (path: string, body = "mine\n") => {
    mkdirSync(join(copy, path, ".."), { recursive: true });
    mine(path, body);
  };
  const stage = (path: string) => {
    put(path);
    git(copy, ["add", path]);
  };
  const gone = (path: string) => rmSync(join(copy, path), { recursive: true, force: true });
  /** Files that both copies have. */
  const shared = (...files: string[]) => {
    for (const f of files) {
      mkdirSync(join(origin, f, ".."), { recursive: true });
      commit(origin, f, "first\n");
    }
    for (const dir of [copy, other]) git(dir, ["pull", "-q"]);
  };
  /** The other host changes its copy and saves it. */
  const saved = (change: () => void) => {
    change();
    git(other, ["add", "-A"]);
    git(other, ["commit", "-q", "-m", "theirs"]);
    save();
  };
  const theirFile = (path: string) => {
    mkdirSync(join(other, path, ".."), { recursive: true });
    writeFileSync(join(other, path), "theirs\n");
  };
  const theirSubmodule = (path: string) => {
    git(other, ["rm", "-q", "-r", "--ignore-unmatch", path]);
    git(other, ["update-index", "--add", "--cacheinfo", `160000,${head(other)},${path}`]);
    git(other, ["commit", "-q", "-m", "submodule"]);
    save();
  };
  const repository = (path: string) => {
    const dir = join(copy, path);
    mkdirSync(dir, { recursive: true });
    git(dir, ["init", "-q"]);
    commit(dir, "n", "n\n");
    return head(dir);
  };
  const stageRepository = (path: string) => git(copy, ["update-index", "--add", "--cacheinfo", `160000,${repository(path)},${path}`]);
  /** Both copies have `tool` as a recorded repository; the saved work puts a file below that name. */
  const repositoryBecomesFolder = () => {
    stageRepository("tool");
    git(copy, ["commit", "-q", "-m", "record it"]);
    saveHere();
    git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
    git(other, ["rm", "-q", "--cached", "tool"]);
    rmSync(join(other, "tool"), { recursive: true, force: true });
    saved(() => theirFile("tool/f"));
    gone("tool");
  };
  const fileBecameStagedFolder = () => {
    shared("notes");
    git(copy, ["rm", "-q", "notes"]);
    stage("notes/mine.md");
  };

  it.each<[string, () => void]>([
    [
      "a saved file became a staged folder here; the saved work deletes the file",
      () => {
        fileBecameStagedFolder();
        saved(() => rmSync(join(other, "notes")));
      },
    ],
    [
      "the same, and the saved work renames the file",
      () => {
        fileBecameStagedFolder();
        saved(() => renameSync(join(other, "notes"), join(other, "moved")));
      },
    ],
    [
      "the same, and the saved work made a folder of it too",
      () => {
        fileBecameStagedFolder();
        saved(() => {
          rmSync(join(other, "notes"));
          theirFile("notes/theirs.md");
        });
      },
    ],
    [
      "the same, and one of two staged files is as in the saved work",
      () => {
        fileBecameStagedFolder();
        put("notes/a", "theirs\n");
        git(copy, ["add", "notes/a"]);
        saved(() => {
          rmSync(join(other, "notes"));
          theirFile("notes/a");
        });
      },
    ],
    [
      "a staged file that only the index has; the saved work has a folder of that name",
      () => {
        stage("new");
        gone("new");
        saved(() => theirFile("new/f"));
      },
    ],
    [
      "a staged file that only the index has, in the place of a saved folder",
      () => {
        shared("d/x");
        git(copy, ["rm", "-q", "-r", "d"]);
        stage("d");
        gone("d");
        saved(() => theirFile("d/y"));
      },
    ],
    [
      "a staged file that only the index has; the saved work has a submodule below that name",
      () => {
        stage("new");
        gone("new");
        theirSubmodule("new/sub");
      },
    ],
    [
      "a staged repository; the saved work has a file below that name",
      () => {
        stageRepository("tool");
        saved(() => theirFile("tool/f"));
      },
    ],
    [
      "a staged repository that only the index has and .gitmodules hides, and a submodule in the place of the folder above it (T12)",
      () => {
        commit(origin, ".gitmodules", '[submodule "t"]\n\tpath = d/tool\n\turl = ./x\n\tignore = all\n');
        shared("d/old");
        stageRepository("d/tool");
        gone("d/tool");
        theirSubmodule("d");
      },
    ],
    [
      "a file where a recorded repository was; the saved work has a folder there",
      () => {
        repositoryBecomesFolder();
        mine("tool");
      },
    ],
    [
      "a link where a recorded repository was; the saved work has a folder there",
      () => {
        repositoryBecomesFolder();
        symlinkSync("a.txt", join(copy, "tool"));
      },
    ],
    [
      "an untracked file beside a saved one; the saved work makes the folder a submodule, which would hide the file (F4)",
      () => {
        shared("d/old");
        mine("d/mine.txt");
        theirSubmodule("d");
      },
    ],
    [
      "an untracked folder; the saved work has a submodule of that name (F4)",
      () => {
        put("v/mine.txt");
        theirSubmodule("v");
      },
    ],
    [
      "the folder above a recorded repository is a link here; the saved work removes the repository (SE16)",
      () => {
        stageRepository("d/tool");
        git(copy, ["commit", "-q", "-m", "record it"]);
        saveHere();
        git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
        git(other, ["rm", "-q", "--cached", "d/tool"]);
        git(other, ["commit", "-q", "-m", "gone"]);
        save();
        renameSync(join(copy, "d"), join(copy, "moved"));
        symlinkSync("moved", join(copy, "d"));
      },
    ],
  ])("%s: kept", async (_name, change) => {
    change();
    await expectUntouched("copy_behind/local_change");
  });

  it("but a folder that is staged just as the saved work has it is loaded: also what a late lock file leaves", async () => {
    shared("notes");
    saved(() => {
      rmSync(join(other, "notes"));
      theirFile("notes/a");
    });
    git(copy, ["rm", "-q", "notes"]);
    put("notes/a", "theirs\n");
    git(copy, ["add", "notes/a"]);
    expect(await outcome()).toBe("forwarded");
    expect([head(), read("notes/a"), git(copy, ["status", "--porcelain"])]).toEqual([head(other), "theirs\n", ""]);
  });

  it("a repository where the saved work has a new submodule: loaded, and it stays as it is (Y3)", async () => {
    repository("tool");
    put("tool/mine.txt");
    const own = head(join(copy, "tool"));
    theirSubmodule("tool");
    expect(await outcome()).toBe("forwarded");
    expect([head(), head(join(copy, "tool")), read("tool/mine.txt"), read("tool/n")]).toEqual([head(other), own, "mine\n", "n\n"]);
    expect(git(copy, ["status", "--porcelain"])).toBe("M tool");
  });

  it("the same with a repository that has no commit yet", async () => {
    mkdirSync(join(copy, "tool"));
    git(join(copy, "tool"), ["init", "-q"]);
    put("tool/mine.txt");
    theirSubmodule("tool");
    expect(await outcome()).toBe("forwarded");
    git(copy, ["status", "--porcelain"]);
    expect(read("tool/mine.txt")).toBe("mine\n");
  });

  it("10,001 empty folders in a folder that the saved work deletes do not stop it (Y1)", async () => {
    shared("d/old");
    for (let i = 0; i < 10_001; i++) mkdirSync(join(copy, "d", `e${i}`));
    git(other, ["rm", "-q", "-r", "d"]);
    theirs("d");
    expect(await outcome()).toBe("forwarded");
    expect([head(), lstatSync(join(copy, "d")).isFile()]).toEqual([head(other), true]);
  });

  describe("five saved files, each 400 folders deep, that the copy has as empty folders (SEC9, Y1)", () => {
    /** Milliseconds that the clock is ahead. Each look at the clock takes one, so the number of pauses does not depend on the machine. */
    let ahead = 0;
    beforeEach(() => {
      const deep = (i: number) => `c${i}${"/a".repeat(400)}`;
      for (let i = 0; i < 5; i++) {
        mkdirSync(join(other, deep(i)), { recursive: true });
        commit(other, `${deep(i)}/f`, "x\n");
        mkdirSync(join(copy, deep(i)), { recursive: true });
      }
      save();
      ahead = 0;
      const now = performance.now.bind(performance);
      vi.spyOn(performance, "now").mockImplementation(() => now() + ahead++);
    });

    it("the process does its other work in between, also on the way down to one file", async () => {
      const pauses = vi.spyOn(globalThis, "setImmediate");
      expect(await outcome()).toBe("forwarded");
      // 2,000 folders, and a pause every 10 ms. One look per file would be five.
      expect(pauses.mock.calls.length).toBeGreaterThan(100);
    });

    it("and the look ends when the time for the checks is over", async () => {
      const real = globalThis.setImmediate;
      vi.spyOn(globalThis, "setImmediate").mockImplementationOnce(((fn: () => void) => {
        ahead += 60_000;
        return real(fn);
      }) as typeof setImmediate);
      expect(await outcome()).toBe("copy_update_failed");
      expect(warnings().map((w) => w.step)).toEqual(["local_changes"]);
    });
  });

  it("a folder that cannot be read, where the saved work only deletes a file: found before the merge starts (PERF-11, Y1)", async () => {
    shared("d/x");
    git(other, ["rm", "-q", "d/x"]);
    theirs("b.txt");
    chmodSync(join(copy, "d"), 0o000);
    try {
      expect(await outcome()).toBe("copy_update_failed");
      expect(warnings()).toEqual([expect.objectContaining({ step: "local_changes", errno: "EACCES" })]);
    } finally {
      chmodSync(join(copy, "d"), 0o755);
    }
    expect(await outcome()).toBe("forwarded");
  });

  it("a file in the place of a folder above a recorded repository that the saved work deletes: kept (Y9)", async () => {
    git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head()},lib/tool`]);
    git(copy, ["commit", "-q", "-m", "record it"]);
    saveHere();
    git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
    git(other, ["rm", "-q", "--cached", "lib/tool"]);
    git(other, ["commit", "-q", "-m", "gone"]);
    save();
    gone("lib");
    put("lib");
    await expectUntouched("copy_behind/local_change");
    expect(read("lib")).toBe("mine\n");
  });

  const lose = (dir: string, name: string) => {
    const id = git(join(copy, dir), ["rev-parse", name]);
    rmSync(join(copy, dir, ".git/objects", id.slice(0, 2), id.slice(2)));
  };
  it.each<[string, () => void]>([
    ["an empty folder", () => mkdirSync(join(copy, "lib/.git"), { recursive: true })],
    ["a file that points nowhere", () => put("lib/.git", "gitdir: /nowhere/at/all\n")],
    ["a repository with a config that git cannot read", () => { repository("lib"); put("lib/.git/config", "[broken\n"); }],
    ["a repository with an index that git cannot read", () => { repository("lib"); put("lib/.git/index", "x"); }],
    ["a repository without the commit of its HEAD (AN15)", () => { repository("lib"); lose("lib", "HEAD"); }],
    ["a repository without the tree of its HEAD (AN15)", () => { repository("lib"); lose("lib", "HEAD^{tree}"); }],
    ["a link to a repository", () => { repository("real"); mkdirSync(join(copy, "lib")); symlinkSync("../real/.git", join(copy, "lib/.git")); }],

  ])("a folder whose `.git` is %s, where the saved work has a new submodule: `git status` would fail (X9)", async (_name, change) => {
    change();
    theirSubmodule("lib");
    await expectUntouched("copy_behind/local_change");
    git(copy, ["status", "--porcelain"]);
  });

  it("but an unsaved file in the folder of a submodule that the saved work moves stays, and the copy is loaded", async () => {
    git(copy, ["update-index", "--add", "--cacheinfo", `160000,${head()},tool`]);
    git(copy, ["commit", "-q", "-m", "record it"]);
    saveHere();
    git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
    put("tool/mine.txt");
    theirSubmodule("tool");
    expect(await outcome()).toBe("forwarded");
    expect([head(), read("tool/mine.txt")]).toEqual([head(other), "mine\n"]);
  });

  it("but a saved folder with more files than the limit, all of them unchanged, can become a file (X4)", async () => {
    const id = execFileSync("git", ["hash-object", "-w", "--stdin"], { cwd: other, env: gitFixtureEnv(root), input: "x\n" }).toString().trim();
    const lines = Array.from({ length: 10_001 }, (_, i) => `100644 ${id}\td/f${i}\n`).join("");
    execFileSync("git", ["update-index", "--index-info"], { cwd: other, env: gitFixtureEnv(root), input: lines });
    git(other, ["commit", "-q", "-m", "many"]);
    save();
    expect(await outcome()).toBe("forwarded");
    git(other, ["rm", "-q", "-r", "--cached", "d"]);
    theirs("d");
    expect(await outcome()).toBe("forwarded");
    expect([head(), lstatSync(join(copy, "d")).isFile()]).toEqual([head(other), true]);
  });

  it("work that is staged while the step waits for a lock file (SEC7)", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 0, lockFileMs: 10_000 });
    saved(() => theirFile("d"));
    const lock = join(copy, ".git", "HEAD.lock");
    writeFileSync(lock, "");
    setTimeout(() => {
      stage("d/new");
      rmSync(lock);
    }, 1_500);
    expect(await outcome()).toBe("copy_behind/local_change");
    expect([read("d/new"), git(copy, ["diff", "--cached", "--name-only"])]).toEqual(["mine\n", "d/new"]);
  });

  it.each<[string, () => void]>([
    ["an untracked file that the saved work has too: git would overwrite it", () => mine("new")],
    ["nothing in the way", () => {}],
  ])("a sparse copy, %s: refused, until it is a whole copy again (X2)", async (_name, change) => {
    shared("in/f");
    git(copy, ["sparse-checkout", "set", "in"]);
    change();
    saved(() => theirFile("new"));
    await expectUntouched("copy_behind/filter_config");
    git(copy, ["sparse-checkout", "disable"]);
    expect(await outcome()).toBe(existsSync(join(copy, "new")) && read("new") === "mine\n" ? "copy_behind/local_change" : "forwarded");
  });

  it("a sparse setting that is written as `yes` counts too (X2)", async () => {
    shared("in/f");
    git(copy, ["sparse-checkout", "set", "in"]);
    git(copy, ["config", "--unset-all", "--worktree", "core.sparseCheckout"]);
    git(copy, ["config", "core.sparseCheckout", "yes"]);
    mine("new");
    saved(() => theirFile("new"));
    await expectUntouched("copy_behind/filter_config");
  });

  it("a sparse copy that left out a file which the saved work changes: that is the setting, not a change of the user's (X2)", async () => {
    shared("in/f", "out/f");
    git(copy, ["sparse-checkout", "set", "in"]);
    saved(() => theirFile("out/f"));
    await expectUntouched("copy_behind/filter_config");
  });

  it("a saved version with so many new files that full ids would not fit (F3)", async () => {
    const id = execFileSync("git", ["hash-object", "-w", "--stdin"], { cwd: other, env: gitFixtureEnv(root), input: "x\n" }).toString().trim();
    const long = `${"a".repeat(95)}/${"b".repeat(95)}`;
    const lines = Array.from({ length: 36_000 }, (_, i) => `100644 ${id}\t${long}/f${i}\n`).join("");
    execFileSync("git", ["update-index", "--index-info"], { cwd: other, env: gitFixtureEnv(root), input: lines });
    git(other, ["commit", "-q", "-m", "many"]);
    save();
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(head(other));
  });

  it.skipIf(process.getuid?.() === 0)("a saved file named like git's lock error, in a folder that cannot be written to: a broken merge (SEC5)", async () => {
    shared("ro/f");
    saved(() => {
      theirFile("aaa");
      theirFile("ro/Unable to create 'x.lock'");
    });
    chmodSync(join(copy, "ro"), 0o555);
    try {
      expect(await outcome()).toBe("copy_update_failed");
      expect(warnings().at(-1)).toMatchObject({ step: "merge" });
      expect(await outcome()).toBe("copy_update_failed");
      expect(warnings().at(-1)).toMatchObject({ step: "broken_merge_before" });
    } finally {
      chmodSync(join(copy, "ro"), 0o755);
    }
  });
});

describe("the user took saved work back (C1, R1, R2)", () => {
  const savedHere = () => {
    const tip = commit(copy, "b.txt", "saved\n");
    saveHere();
    return tip;
  };

  it("with a reset: it stays taken back, no card and no alert (M1)", async () => {
    savedHere();
    git(copy, ["reset", "-q", "--hard", "HEAD~1"]);
    oldCard();
    await expectUntouched("undone");
    expect([card(), alerts(), H.info.mock.calls]).toEqual([false, [], []]);
  });

  it("by amending the commit: no request to GitHub either", async () => {
    savedHere();
    git(copy, ["commit", "-q", "--amend", "-m", "again"]);
    await expectUntouched("undone");
    expect([card(), alerts()]).toEqual([false, []]);
    expect([installationId.mock.calls, H.github.mock.calls]).toEqual([[], []]);
  });

  it("but a branch that was merged on the other host and was checked out here once is no undo", async () => {
    const tip = theirs("b.txt");
    git(copy, ["fetch", "-q", `file://${store}`, `${heads()}/main:refs/heads/side`]);
    git(copy, ["checkout", "-q", "side"]);
    git(copy, ["checkout", "-q", "main"]);
    expect(await outcome()).toBe("forwarded");
    expect([head(), card(), alerts()]).toEqual([tip, false, []]);
  });

  it("and the other host saved more on top: not merged, and we ask (V7)", async () => {
    savedHere();
    git(other, ["pull", "-q", `file://${store}`, `${heads()}/main`]);
    theirs("c.txt");
    git(copy, ["reset", "-q", "--hard", "HEAD~1"]);
    await expectUntouched("copy_behind/undo_unknown");
    expect([card(), alerts()]).toEqual([true, ["copy_behind/undo_unknown"]]);
  });

  it("and the config asks for a log in another encoding (V3)", async () => {
    savedHere();
    git(copy, ["reset", "-q", "--hard", "HEAD~1"]);
    git(copy, ["config", "i18n.logOutputEncoding", "UTF-16"]);
    await expectUntouched("undone");
  });

  it.each<[string, () => void]>([
    ["the branch has no log", () => rmSync(join(copy, ".git", "logs", "refs", "heads", "main"))],
    [
      "the log was cut",
      () => {
        for (const m of ["1", "2"]) git(copy, ["commit", "-q", "--allow-empty", "-m", m]);
        git(copy, ["reset", "-q", "--hard", "HEAD~2"]);
        const log = join(copy, ".git", "logs", "refs", "heads", "main");
        writeFileSync(log, `${readFileSync(log, "utf8").trim().split("\n").slice(-2).join("\n")}\n`);
      },
    ],
  ])("cannot be ruled out because %s", async (_name, change) => {
    theirs("b.txt");
    change();
    await expectUntouched("copy_behind/undo_unknown");
    expect([card(), alerts()]).toEqual([true, ["copy_behind/undo_unknown"]]);
  });

  it("by deleting the branch and making it again: HEAD's log still shows it (Q6)", async () => {
    const before = head();
    savedHere();
    git(copy, ["checkout", "-q", "-b", "tmp", before]);
    git(copy, ["branch", "-q", "-D", "main"]);
    git(copy, ["checkout", "-q", "-b", "main"]);
    await expectUntouched("copy_behind/undo_unknown");
  });
});

describe("programs named in the copy's config never run (C3, R7, S4, S6)", () => {
  it.each<[string, () => void]>([
    ["a clean filter", () => git(copy, ["config", "filter.x.clean", trap("filter")])],
    ["a smudge filter", () => git(copy, ["config", "filter.x.smudge", trap("filter")])],
    ["Git LFS", () => git(copy, ["config", "filter.lfs.process", trap("filter")])],
    [
      "a filter in an included file (M4)",
      () => {
        writeFileSync(planted("more.cfg"), `[filter "x"]\n\tsmudge = ${trap("filter")}\n`);
        git(copy, ["config", "include.path", planted("more.cfg")]);
      },
    ],
    ["a hook in the config (M4)", () => git(copy, ["config", "hook.x.command", trap("filter")])],
  ])("%s", async (_name, plant) => {
    commit(other, ".gitattributes", "* filter=x\n");
    theirs("a.txt");
    writeFileSync(join(copy, ".git", "info", "attributes"), "* filter=x\n");
    plant();
    await expectUntouched("copy_behind/filter_config");
    expect(ran("filter")).toBe(false);
    expect([card(), alerts()]).toEqual([true, ["copy_behind/filter_config"]]);
  });

  it("a filter whose name is not valid UTF-8 (SEC1)", async () => {
    theirs("a.txt");
    const odd = Buffer.from([0x61, 0xff]);
    writeFileSync(join(copy, ".git", "info", "attributes"), Buffer.concat([Buffer.from("* filter="), odd, Buffer.from("\n")]));
    const section = [Buffer.from('[filter "'), odd, Buffer.from(`"]\n\tsmudge = ${trap("filter")}\n`)];
    appendFileSync(join(copy, ".git", "config"), Buffer.concat(section));
    await expectUntouched("copy_behind/filter_config");
    expect(ran("filter")).toBe(false);
  });

  it.each([
    ["a hook", ["hook.x.command", "true"]],
    ["another address for the store", ["url.ssh://evil.example/.insteadOf", "ssh://"]],
  ])("%s in the config: refused before any request, and for a copy that is not behind too (V4)", async (_name, entry) => {
    commit(copy, "mine.txt", "mine\n");
    git(copy, ["config", ...entry]);
    await expectUntouched("copy_behind/filter_config");
    expect([H.transport.mock.calls, H.github.mock.calls]).toEqual([[], []]);
    expect(warnings().map((w) => w.step)).toEqual(["config"]);
  });

  it.each([["filter.x.smudge", "a filter"], ["hook.x.command", "a hook (M4)"]])("%s: %s that appears while the step waits for a lock file (M5)", async (key) => {
    __setCatchUpLimitsForTests({ reuseMs: 0, lockFileMs: 60_000 });
    commit(other, ".gitattributes", "* filter=x\n");
    theirs("a.txt");
    const lock = join(copy, ".git", "index.lock");
    writeFileSync(lock, "");
    // The wait for the lock file is the step's only 50 ms timer.
    const lockWaits = vi.fn();
    const realSetTimeout = globalThis.setTimeout;
    vi.spyOn(globalThis, "setTimeout").mockImplementation(((fn: () => void, ms?: number, ...rest: []) => {
      if (ms === 50 && existsSync(lock)) lockWaits();
      return realSetTimeout(fn, ms, ...rest);
    }) as typeof setTimeout);
    const running = outcome();
    await vi.waitFor(() => expect(lockWaits).toHaveBeenCalled(), 30_000);
    git(copy, ["config", key, trap("late")]);
    rmSync(lock);
    expect(await running).toBe("copy_behind/filter_config");
    expect(ran("late")).toBe(false);
  });

  it("gpg, when the config shows signatures in the log (M10)", async () => {
    const tree = git(other, ["rev-parse", "HEAD^{tree}"]);
    const raw = `tree ${tree}\nauthor t <t@example.com> 1 +0000\ncommitter t <t@example.com> 1 +0000\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n x\n -----END PGP SIGNATURE-----\n\nsigned\n`;
    const signed = execFileSync("git", ["hash-object", "-t", "commit", "-w", "--stdin"], { cwd: copy, env: gitFixtureEnv(root), input: raw })
      .toString()
      .trim();
    git(copy, ["update-ref", "refs/heads/main", signed]);
    git(copy, ["push", "-q", `file://${store}`, `HEAD:${heads()}/main`]);
    git(other, ["fetch", "-q", `file://${store}`, `${heads()}/main`]);
    git(other, ["reset", "-q", "--hard", "FETCH_HEAD"]);
    git(copy, ["config", "log.showSignature", "true"]);
    git(copy, ["config", "gpg.program", trap("gpg")]);
    const tip = theirs("b.txt");
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(tip);
    expect(ran("gpg")).toBe(false);
  });

  it("an include that never answers blocks neither a timer nor the session, and is refused", async () => {
    theirs("b.txt");
    const fifo = planted("fifo");
    let ticks = 0;
    const timer = setInterval(() => ticks++, 100);
    H.transport.mockImplementation(async (args: string[], _k: string, _p: string, o: { cwd: string }) => {
      const stdout = transport(args, o.cwd);
      // Only from here on: every git command of the copy reads it.
      execFileSync("mkfifo", [fifo], { env: gitFixtureEnv(root) });
      git(copy, ["config", "include.path", fifo]);
      return { stdout };
    });
    __setCatchUpLimitsForTests({ networkMs: 2_000 });
    try {
      expect(await outcome()).toBe("copy_update_failed");
    } finally {
      clearInterval(timer);
    }
    expect(ticks).toBeGreaterThan(5);
    expect(card()).toBe(true);
  });

  it("the network phase ends during the config read: our failure, not a filter (T9, T13)", async () => {
    theirs("b.txt");
    const real = execFileSync("sh", ["-c", "command -v git"], { env: gitFixtureEnv(root) }).toString().trim();
    mkdirSync(planted("bin"));
    writeFileSync(
      planted("bin/git"),
      `#!/bin/bash\nfor a in "$@"; do if [ "$a" = config ]; then exec sleep 30; fi; done\nexec '${real}' "$@"\n`,
      { mode: 0o755 },
    );
    vi.stubEnv("PATH", `${planted("bin")}:${process.env.PATH}`);
    __setCatchUpLimitsForTests({ reuseMs: 0, networkMs: 1_500 });
    expect(await outcome()).toBe("copy_update_failed");
    expect(warnings().map((w) => w.step)).toEqual(["config"]);
    expect(H.transport).not.toHaveBeenCalled();
  });

  it("merge options in the config do not change the merge (S7)", async () => {
    const tip = theirs("b.txt");
    git(copy, ["config", "branch.main.mergeoptions", "--squash --verify-signatures --no-commit"]);
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(tip);
  });

  it.each(["--squash --no-commit", "-s ours"])("merge options `%s` of a branch with `=` in its name: not merged, because we cannot pin them (Y2)", async (options) => {
    git(copy, ["checkout", "-q", "-b", "feat/a=b"]);
    git(other, ["checkout", "-q", "-b", "feat/a=b"]);
    commit(other, "b.txt", "theirs\n");
    save("feat/a=b");
    git(copy, ["config", "branch.feat/a=b.mergeoptions", options]);
    await expectUntouched("copy_behind/filter_config");
  });

  it("a branch with `=` in its name and no merge options: loaded (Y2)", async () => {
    git(copy, ["checkout", "-q", "-b", "feat/a=b"]);
    git(other, ["checkout", "-q", "-b", "feat/a=b"]);
    const tip = commit(other, "b.txt", "theirs\n");
    save("feat/a=b");
    git(copy, ["config", "branch.feat/a=b.description", "mine"]);
    git(copy, ["config", "branch.other.mergeoptions", "-s ours"]);
    expect(await outcome()).toBe("forwarded");
    expect([head(), read("b.txt")]).toEqual([tip, "theirs\n"]);
  });

  it.each([["pull.twohead", "ours"], ["branch.main.mergeoptions", "-s ours"]])("`%s=%s`: the saved work is really loaded (Y2)", async (key, value) => {
    const tip = theirs("b.txt");
    git(copy, ["config", key, value]);
    expect(await outcome()).toBe("forwarded");
    expect([head(), read("b.txt")]).toEqual([tip, "theirs\n"]);
  });
});

describe("the token never goes where the copy's config points (C2, S1)", () => {
  beforeEach(() => {
    theirs("b.txt");
    commit(copy, "mine.txt", "mine\n");
  });

  it.each<[string, string[]]>([
    ["an insteadOf", ["url.https://evil.example/.insteadOf", "https://github.com/"]],
    ["a proxy", ["http.proxy", "http://evil.example"]],
    ["a proxy for GitHub only", ["http.https://github.com/.proxy", "http://evil.example"]],
  ])("%s: no request at all", async (_name, entry) => {
    git(copy, ["config", ...entry]);
    // An insteadOf already stops the step before its first request.
    expect(["copy_diverged", "copy_behind/filter_config"]).toContain(await outcome());
    expect(H.github).not.toHaveBeenCalled();
    expect(card()).toBe(true);
  });

  it.each([["http.proxy", "http://evil.example"], ["url.https://evil.example/.insteadOf", "https://github.com/"]])("%s appears between the two requests: no second one", async (key, value) => {
    const real = H.github.getMockImplementation()!;
    H.github.mockImplementation(async (...a: unknown[]) => {
      const out = await real(...a);
      git(copy, ["config", key, value]);
      return out;
    });
    expect(await outcome()).toBe("copy_diverged");
    expect(H.github).toHaveBeenCalledOnce();
  });

  it("a changed remote.origin.url is not used", async () => {
    git(copy, ["config", "remote.origin.url", "https://evil.example/x.git"]);
    expect(await outcome()).toBe("copy_diverged");
    expect(JSON.stringify(H.github.mock.calls)).not.toContain("evil");
    expect(H.github).toHaveBeenCalledTimes(2);
  });

  it("more than 20 branches: the current one, the default one and 18 others", async () => {
    for (let i = 10; i < 40; i++) git(copy, ["update-ref", `refs/remotes/origin/b${i}`, "HEAD"]);
    git(copy, ["checkout", "-q", "-b", "only-here"]);
    git(other, ["push", "-q", `file://${store}`, `HEAD:${heads()}/only-here`]);
    git(copy, ["symbolic-ref", "refs/remotes/origin/b10", "refs/heads/main"]);
    expect(await outcome()).toBe("copy_diverged");
    const asked = H.github.mock.calls[0][0].slice(3);
    expect(asked).toHaveLength(20);
    expect(asked.slice(0, 2)).toEqual(["refs/heads/only-here", "refs/heads/main"]);
    expect(asked).not.toContain("refs/heads/b10");
    expect(H.github.mock.calls[1][0].filter((a: string) => a.startsWith("+"))).toEqual(["+refs/heads/main:refs/remotes/origin/main"]);
  });
});

describe("diverged: nothing changes, card and one alert", () => {
  beforeEach(() => {
    theirs("b.txt");
    commit(copy, "mine.txt", "mine\n");
  });

  it("the same two commits are not looked up at GitHub again (C4)", async () => {
    // GitHub has nothing older to send, and the copy stays shallow.
    const real = H.github.getMockImplementation()!;
    H.github.mockImplementation(async (a: string[], ...rest: unknown[]) => (a[0] === "ls-remote" ? real(a, ...rest) : Buffer.from("")));
    await expectUntouched("copy_diverged");
    expect(card()).toBe(true);
    expect(alerts()).toEqual(["copy_diverged"]);
    expect((H.report.mock.calls[0][1] as Alert).fingerprint).toEqual(["git-data-unavailable", "copy_diverged"]);
    expect(H.github).toHaveBeenCalledTimes(2);
    expect(await outcome()).toBe("copy_diverged");
    expect(H.github).toHaveBeenCalledTimes(2);
  });

  it.each<[string, () => void]>([
    ["GitHub refuses", () => H.github.mockRejectedValue(Object.assign(new Error("x"), { code: 128, stderr: "fatal: no" }))],
    ["there is no installation", () => installationId.mockResolvedValue(null)],
    ["GitHub has none of the branches", () => H.github.mockResolvedValue(Buffer.from(""))],
    [
      "the fetch exits 0 and brings nothing",
      () => H.github.mockImplementation(async (a: string[]) => Buffer.from(a[0] === "ls-remote" ? `${"a".repeat(40)}\trefs/heads/main\n` : "")),
    ],
  ])("%s: one WARN line, and a later start tries again (R20)", async (_name, fail) => {
    fail();
    expect(await outcome()).toBe("copy_diverged");
    expect(await outcome()).toBe("copy_diverged");
    expect(installationId).toHaveBeenCalledTimes(2);
    expect(warnings().map((w) => w.step)).toEqual(["deepen", "deepen"]);
  });

  it("the saved work is on a rescue branch here: the card stays, GitHub is not asked, no alert (R14)", async () => {
    const tip = head(other);
    git(copy, ["fetch", "-q", `file://${store}`, `${heads()}/main`]);
    git(copy, ["branch", `soleur-store-tip-${tip.slice(0, 12)}`, tip]);
    for (let i = 0; i < 2; i++) expect(await outcome()).toBe("copy_diverged");
    expect(card()).toBe(true);
    expect([alerts(), H.github.mock.calls]).toEqual([[], []]);
  });
});

describe("nothing to load: nothing changes and no alert", () => {
  it.each<[string, string, () => void]>([
    ["level", "current", () => save()],
    [
      "ahead",
      "current",
      () => {
        save();
        commit(copy, "mine.txt", "mine\n");
      },
    ],
    ["nothing is stored for the branch", "not_compared", () => save("elsewhere")],
    ["nothing is stored at all", "not_compared", () => {}],
    [
      "the store does not have the workspace yet",
      "not_compared",
      () =>
        H.transport.mockRejectedValue(
          Object.assign(new Error("x"), { code: 128, stderr: "remote: git-data transport: repo does not exist (provision it first): 'x'" }),
        ),
    ],
  ])("%s", async (_name, expected, change) => {
    change();
    await expectUntouched(expected);
    expect([card(), alerts(), H.info.mock.calls, H.github.mock.calls]).toEqual([false, [], [], []]);
  });

  it.each<[string, () => void]>([
    ["detached", () => git(copy, ["checkout", "-q", "--detach"])],
    ["without a commit", () => git(copy, ["symbolic-ref", "HEAD", "refs/heads/new"])],
  ])("a copy that is %s: no request, an old card stays, the agent still knows the cause, one WARN line (S3, C5, AN3, OB6)", async (_name, change) => {
    theirs("b.txt");
    mine("b.txt");
    await outcome();
    expect(lastCopyBehindCause(WS, USER, copy)).toBe("local_change");
    H.transport.mockClear();
    change();
    expect(await outcome()).toBe("not_compared");
    expect(H.transport).not.toHaveBeenCalled();
    expect(card()).toBe(true);
    expect(lastCopyBehindCause(WS, USER, copy)).toBe("local_change");
    expect(warnings()).toEqual([{ op: "store-catch-up-not-compared", reason: "no_branch" }]);
  });

  it("a detached copy without a card: one WARN line too, because this step can never help it (OB6)", async () => {
    git(copy, ["checkout", "-q", "--detach"]);
    expect(await outcome()).toBe("not_compared");
    expect([card(), alerts()]).toEqual([false, []]);
    expect(warnings()).toEqual([{ op: "store-catch-up-not-compared", reason: "no_branch" }]);
  });

  it("another branch without saved work while a card is up: the cause and the card stay, and two WARN lines say why (AN3, OB6, W5)", async () => {
    theirs("b.txt");
    mine("b.txt");
    await outcome();
    git(copy, ["checkout", "-q", "-b", "side"]);
    expect(await outcome()).toBe("not_compared");
    expect([card(), lastCopyBehindCause(WS, USER, copy)]).toEqual([true, "local_change"]);
    expect(warnings().map((w) => [w.op, w.reason])).toEqual([
      ["store-catch-up-not-compared", "no_saved_version"],
      ["store-catch-up-card-stays", "other_branch_behind"],
    ]);
  });

  describe("a card, and a branch that was never saved (W5)", () => {
    const side = () => {
      git(copy, ["checkout", "-q", "-b", "side"]);
      oldCard();
    };
    it("the store answers and nothing is missing: the card goes", async () => {
      git(copy, ["checkout", "-q", "-b", "side"]);
      H.member = null;
      expect([await outcome(), card()]).toEqual(["store_unavailable", true]);
      H.member = true;
      expect([await outcome(), card()]).toEqual(["not_compared", false]);
    });
    it("the user has nothing saved at all: the card goes", async () => {
      git(store, ["update-ref", "-d", `${heads()}/main`]);
      oldCard();
      expect([await outcome(), card()]).toEqual(["not_compared", false]);
    });
    it("the store fails: the card stays", async () => {
      side();
      H.transport.mockRejectedValue(new Error("down"));
      expect([await outcome(), card()]).toEqual(["store_unavailable", true]);
    });
    it("the store has no repository for the workspace: the card stays (T11)", async () => {
      side();
      H.transport.mockRejectedValue(
        Object.assign(new Error("x"), { code: 128, stderr: "remote: git-data transport: repo does not exist (provision it first): 'x'" }),
      );
      expect([await outcome(), card()]).toEqual(["not_compared", true]);
    });
    it("a rescue branch waits here: the card stays", async () => {
      git(copy, ["branch", "soleur-store-tip-0123456789ab"]);
      side();
      expect([await outcome(), card()]).toEqual(["not_compared", true]);
    });
  });

  it("the user is not a member: nothing is asked, no card and no second report (V8)", async () => {
    H.member = false;
    commit(copy, "mine.txt", "mine\n");
    expect(await outcome()).toBe("not_compared");
    expect([H.transport.mock.calls, H.github.mock.calls, alerts(), warnings(), card()]).toEqual([[], [], [], [], false]);
  });

  it("the store is off: at once, also while a lock is held; no request, card or event", async () => {
    H.store = false;
    theirs("b.txt");
    let release = () => {};
    const held = withWorkspacePermissionLock(copy, () => new Promise<void>((r) => (release = r)));
    expect(await outcome()).toBe("skipped");
    release();
    await held;
    expect([H.transport.mock.calls, card(), alerts()]).toEqual([[], false, []]);
  });
});

describe("the card stays although the branch is current (C5, R16)", () => {
  it("because a rescue branch waits; one WARN line, and it goes with the branch", async () => {
    save();
    oldCard();
    const rescue = `soleur-store-tip-${head().slice(0, 12)}`;
    git(copy, ["branch", rescue]);
    expect(await outcome()).toBe("current");
    expect(card()).toBe(true);
    expect(warnings().map((w) => w.reason)).toEqual(["rescue_branch"]);
    git(copy, ["branch", "-D", rescue]);
    await outcome();
    expect(card()).toBe(false);
    expect(warnings()).toHaveLength(1);
  });

  it("because another branch is behind its saved work", async () => {
    git(copy, ["branch", "side"]);
    save();
    commit(other, "b.txt", "x\n");
    save("side");
    oldCard();
    expect(await outcome()).toBe("current");
    expect(card()).toBe(true);
    expect(warnings().map((w) => w.reason)).toEqual(["other_branch_behind"]);
  });

  it("because another branch and its saved work each have commits of their own (V6)", async () => {
    save();
    commit(other, "b.txt", "x\n");
    save("side");
    git(copy, ["checkout", "-q", "-b", "side"]);
    commit(copy, "mine.txt", "mine\n");
    git(copy, ["checkout", "-q", "main"]);
    oldCard();
    expect(await outcome()).toBe("current");
    expect(card()).toBe(true);
    expect(warnings().map((w) => w.reason)).toEqual(["other_branch_behind"]);
  });

  it.each<[string, string[]]>([
    ["took back", ["reset", "-q", "--hard", "HEAD~1"]],
    ["amended", ["commit", "-q", "--amend", "-m", "again"]],
  ])("but not because of one whose saved work the user %s (R2)", async (_name, change) => {
    save();
    git(copy, ["checkout", "-q", "-b", "side"]);
    commit(copy, "b.txt", "x\n");
    save("side", USER, copy);
    git(copy, change);
    git(copy, ["checkout", "-q", "main"]);
    oldCard();
    expect(await outcome()).toBe("current");
    expect(card()).toBe(false);
  });
});

describe("names and refs in the copy that try to mislead (C5, R8, S3, S10)", () => {
  it("a tag with the branch's name", async () => {
    git(copy, ["tag", "main"]);
    const tip = theirs("b.txt");
    expect(await outcome()).toBe("forwarded");
    expect(git(copy, ["rev-parse", "refs/heads/main"])).toBe(tip);
  });

  it.each([["the user's own branch", "refs/heads/main"], ["a branch that does not exist", "refs/heads/gone"]])(
    "our name for the stored branch is a symbolic ref to %s",
    async (_name, target) => {
      git(copy, ["symbolic-ref", TIP_REF, target]);
      const tip = theirs("b.txt");
      expect(await outcome()).toBe("forwarded");
      expect(git(copy, ["rev-parse", "refs/heads/main"])).toBe(tip);
      expect(git(copy, ["for-each-ref", "--format=%(refname)", "refs/heads"])).toBe("refs/heads/main");
    },
  );

  it("fetches this user's branches only: no tag, no rescue branch, nobody else's, and FETCH_HEAD is not written", async () => {
    save();
    git(other, ["tag", "v1"]);
    git(other, ["push", "-q", `file://${store}`, `v1:refs/soleur/worktrees/${USER}/tags/v1`]);
    save("soleur-store-tip-aaaaaaaaaaaa");
    save("theirs", MATE);
    const before = git(copy, ["for-each-ref", "--format=%(refname)"]).split("\n");
    await outcome();
    expect(git(copy, ["for-each-ref", "--format=%(refname)"]).split("\n").sort()).toEqual([...before, TIP_REF].sort());
    expect(existsSync(join(copy, ".git", "FETCH_HEAD"))).toBe(false);
  });
});

describe("a step that fails: card, one alert, and one WARN line that names no one", () => {
  const failsAt = async (step: string) => {
    expect(await outcome()).toBe("copy_update_failed");
    expect([card(), alerts()]).toEqual([true, ["copy_update_failed"]]);
    expect(warnings().map((w) => w.step)).toEqual([step]);
  };

  it.each(["index.lock", "HEAD.lock", "refs/heads/main.lock"])("%s stays: it is not removed (Q3, C7)", async (name) => {
    theirs("b.txt");
    const before = head();
    const lock = join(copy, ".git", name);
    writeFileSync(lock, "");
    await failsAt("git_lock_file");
    expect([existsSync(lock), head(), existsSync(join(copy, "b.txt"))]).toEqual([true, before, false]);
  });

  it("a lock file that goes in time does not matter", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 0, lockFileMs: 10_000 });
    const tip = theirs("b.txt");
    const lock = join(copy, ".git", "index.lock");
    writeFileSync(lock, "");
    setTimeout(() => rmSync(lock), 1_500);
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(tip);
  });

  it("the commit of the saved work is not there", async () => {
    save();
    H.transport.mockImplementation(async () => {
      mkdirSync(join(copy, ".git", "refs", "remotes", "git-data"), { recursive: true });
      writeFileSync(join(copy, ".git", TIP_REF), `${"b".repeat(40)}\n`);
    });
    await failsAt("compare");
  });

  it("a missing commit is not fetched from a remote that the copy's config names (R9, S1)", async () => {
    git(copy, ["config", "core.repositoryFormatVersion", "1"]);
    git(copy, ["config", "extensions.partialClone", "evil"]);
    git(copy, ["config", "remote.evil.url", `file://${origin}`]);
    git(copy, ["config", "remote.evil.promisor", "true"]);
    // Not `trap()`: it reads its input, and git waits for an answer.
    const evil = planted("promisor.sh");
    writeFileSync(evil, `#!/bin/sh\ntouch '${planted("promisor.ran")}'\nexit 1\n`);
    chmodSync(evil, 0o755);
    git(copy, ["config", "remote.evil.uploadpack", evil]);
    // The trap works: git without the step's settings runs it for a missing object.
    expect(() => git(copy, ["cat-file", "-e", "c".repeat(40)])).toThrow();
    expect(ran("promisor")).toBe(true);
    rmSync(planted("promisor.ran"));
    save();
    H.transport.mockImplementation(async () => {
      mkdirSync(join(copy, ".git", "refs", "remotes", "git-data"), { recursive: true });
      writeFileSync(join(copy, ".git", TIP_REF), `${"b".repeat(40)}\n`);
    });
    await failsAt("compare");
    expect(ran("promisor")).toBe(false);
  });

  it("this server has no host key for the store: a card, and only the alert that this fault has of its own", async () => {
    H.transport.mockRejectedValue(new GitDataHostKeyPinError("pin_absent", { storeEnabled: true }));
    expect(await outcome()).toBe("store_unavailable");
    expect([card(), alerts()]).toEqual([true, []]);
  });

  it("the store does not answer", async () => {
    H.transport.mockRejectedValue(Object.assign(new Error(`git fetch ssh://x/${WS}.git ${heads()}`), { code: 128, stderr: "" }));
    expect(await outcome()).toBe("store_unavailable");
    expect([card(), alerts()]).toEqual([true, ["other"]]);
    expect((H.report.mock.calls[0][1] as Alert).fingerprint).toBeUndefined();
    expect(warnings().map((w) => w.step)).toEqual(["fetch"]);
    const written = JSON.stringify([H.logWarn.mock.calls, H.report.mock.calls]);
    for (const id of [WS, USER]) expect(written).not.toContain(id);
  });

  it("the membership check does not answer: nothing is asked, and the card's alert is sent (V8)", async () => {
    H.member = null;
    expect(await outcome()).toBe("store_unavailable");
    expect([H.transport.mock.calls, H.github.mock.calls]).toEqual([[], []]);
    // The check itself reports too; only ours has the alert's op.
    const sent = H.report.mock.calls.map((c) => c[1] as Alert).filter((a) => a.op === "git-data-unavailable");
    expect(sent.map((a) => [a.tags.reason, a.tags.phase])).toEqual([["other", "session_start"]]);
    expect(card()).toBe(true);
  });

  it.each<[string, () => Error]>([
    [
      "a lock of the user's own git that stays",
      () => Object.assign(new Error("x"), { code: 128, stderr: "fatal: Unable to create '/x/.git/shallow.lock': File exists." }),
    ],
    ["a config that changed since the check", () => new GitDataUrlRewriteError(1)],
  ])("the fetch fails on %s: the copy's fault, not the store's (V8)", async (_name, err) => {
    H.transport.mockImplementation(async () => {
      throw err();
    });
    await failsAt("fetch");
  });
});

describe("a merge that is killed or fails (C7, R13, S5, V2)", () => {
  let path = "";
  /** A git that stands in for `merge` only. */
  function stubMerge(body: string) {
    const real = execFileSync("sh", ["-c", "command -v git"], { env: gitFixtureEnv(root) }).toString().trim();
    const bin = planted("bin");
    mkdirSync(bin);
    writeFileSync(join(bin, "git"), `#!/bin/bash\nfor a in "$@"; do if [ "$a" = merge ]; then\n${body}\nfi; done\nexec '${real}' "$@"\n`);
    chmodSync(join(bin, "git"), 0o755);
    path = `${bin}:${process.env.PATH}`;
    vi.stubEnv("PATH", path);
  }
  const realMerge = () => {
    vi.stubEnv("PATH", path.slice(path.indexOf(":") + 1));
    __setCatchUpLimitsForTests({ reuseMs: 0 });
  };

  it.each<[string, string, boolean]>([
    ["ends on SIGTERM", "exec sleep 30", false],
    ["ignores SIGTERM and leaves its lock, which stays", "trap '' TERM; touch .git/index.lock; while :; do sleep 0.1; done", true],
  ])("git %s; no later start tries a merge in this copy, also with newer saved work", async (_name, body, locked) => {
    __setCatchUpLimitsForTests({ reuseMs: 0, mergeMs: 500, mergeKillAfterMs: 300 });
    theirs("b.txt");
    stubMerge(body);
    expect(await outcome()).toBe("copy_update_failed");
    expect(existsSync(join(copy, ".git", "index.lock"))).toBe(locked);
    realMerge();
    rmSync(join(copy, ".git", "index.lock"), { force: true });
    mine("b.txt", "half");
    theirs("c.txt");
    expect(await outcome()).toBe("copy_update_failed");
    expect(warnings().map((w) => w.step)).toEqual(["merge", "broken_merge_before"]);
    expect(card()).toBe(true);
    // Someone made it current: from then on the copy is tried again.
    rmSync(join(copy, "b.txt"));
    git(copy, ["merge", "-q", "--ff-only", TIP_REF]);
    expect(await outcome()).toBe("current");
    theirs("d.txt");
    expect(await outcome()).toBe("forwarded");
  });

  /** The saved work changes `a.txt` and then a file in a folder that git cannot write to. */
  const cannotFinish = (file: string) => {
    mkdirSync(join(origin, "ro"));
    commit(origin, "ro/f", "1\n");
    git(copy, ["pull", "-q"]);
    git(other, ["pull", "-q"]);
    mkdirSync(join(other, file, ".."), { recursive: true });
    theirs("a.txt", file);
    chmodSync(join(copy, "ro"), 0o555);
  };
  const broken = async () => {
    expect(await outcome()).toBe("copy_update_failed");
    chmodSync(join(copy, "ro"), 0o755);
    expect(read("a.txt")).toBe("theirs\n");
  };

  // Root may write everywhere.
  describe.skipIf(process.getuid?.() === 0)("a folder that git cannot write to: some files are written", () => {
    it.each([["cannot be written to", "ro/f"], ["cannot hold a new folder", "ro/new/f"]])(
      "it %s: the next chat does not call them the user's",
      async (_name, file) => {
        cannotFinish(file);
        await broken();
        expect(await outcome()).toBe("copy_update_failed");
        expect(warnings().map((w) => w.step)).toEqual(["merge", "broken_merge_before"]);
      },
    );

    it("another member's good start does not end that (A4)", async () => {
      cannotFinish("ro/f");
      save("main", MATE, copy);
      await broken();
      expect(await outcome(MATE)).toBe("current");
      expect(await outcome()).toBe("copy_update_failed");
    });
  });

  it.each(["index.lock", "HEAD.lock", "refs/heads/main.lock"])("%s appears too late: the next start finishes it", async (name) => {
    const tip = theirs("b.txt");
    stubMerge(`touch .git/${name}`);
    expect(await outcome()).toBe("copy_update_failed");
    realMerge();
    rmSync(join(copy, ".git", name));
    expect(await outcome()).toBe("forwarded");
    expect([head(), git(copy, ["status", "--porcelain"])]).toEqual([tip, ""]);
    expect(warnings().map((w) => w.step)).toEqual(["git_lock_file"]);
  });

  // Root may write everywhere.
  it.skipIf(process.getuid?.() === 0).each([".git", ".git/refs/heads"])(
    "no lock file can be made in %s: not remembered as a broken merge (W2)",
    async (folder) => {
      const tip = theirs("b.txt");
      stubMerge(`chmod 555 ${folder}`);
      expect(await outcome()).toBe("copy_update_failed");
      chmodSync(join(copy, folder), 0o755);
      realMerge();
      expect(await outcome()).toBe("forwarded");
      expect([head(), warnings().map((w) => w.step)]).toEqual([tip, ["git_lock_file"]]);
    },
  );

  it("a killed merge, made current by someone and then taken back: that is an undo, not our failure (W2)", async () => {
    theirs("b.txt");
    stubMerge("echo half > b.txt; kill -9 $$");
    expect(await outcome()).toBe("copy_update_failed");
    realMerge();
    rmSync(join(copy, "b.txt"));
    git(copy, ["merge", "-q", "--ff-only", TIP_REF]);
    expect(await outcome()).toBe("current");
    git(copy, ["reset", "-q", "--hard", "HEAD~1"]);
    expect(await outcome()).toBe("undone");
    theirs("c.txt");
    expect(await outcome()).toBe("copy_behind/undo_unknown");
  });

  it("the checks used up their time: nothing is written, and the log says so (W2)", async () => {
    theirs("b.txt");
    const real = execFileSync("sh", ["-c", "command -v git"], { env: gitFixtureEnv(root) }).toString().trim();
    mkdirSync(planted("slow"));
    // The last check.
    writeFileSync(
      planted("slow/git"),
      `#!/bin/bash\nfor a in "$@"; do if [ "$a" = '^(filter|hook|branch)\\.' ]; then sleep 1.6; fi; done\nexec '${real}' "$@"\n`,
      { mode: 0o755 },
    );
    vi.stubEnv("PATH", `${planted("slow")}:${process.env.PATH}`);
    __setCatchUpLimitsForTests({ reuseMs: 0, checksMs: 1_500 });
    await expectUntouched("copy_update_failed");
    expect(warnings().map((w) => w.step)).toEqual(["checks_timeout"]);
  });

  it("git exits 0 and the branch did not move (M6)", async () => {
    theirs("b.txt");
    stubMerge("exit 0");
    expect(await outcome()).toBe("copy_update_failed");
    expect(warnings().map((w) => w.step)).toEqual(["verify"]);
    expect(H.info).not.toHaveBeenCalled();
  });
});

describe("what happens in the copy while the store answers (R10, R18, S10)", () => {
  /** Runs `during` after the fetch, before its result is read. */
  const during = (change: () => void) =>
    H.transport.mockImplementation(async (args: string[], _k: string, _p: string, o: { cwd: string }) => {
      const stdout = transport(args, o.cwd);
      change();
      return { stdout };
    });
  /** Holds the permission lock while the first phase runs, then makes the change. */
  async function betweenPhases(change: () => void) {
    let release = () => {};
    const held = withWorkspacePermissionLock(copy, () => new Promise<void>((r) => (release = r)));
    const running = outcome();
    await vi.waitFor(() => expect(H.transport).toHaveBeenCalled(), 10_000);
    await new Promise((r) => setTimeout(r, 800));
    change();
    release();
    await held;
    return running;
  }

  it.each<[string, string, () => void]>([
    ["a new commit", "copy_diverged", () => void commit(copy, "mine.txt", "mine\n")],
    [
      "another branch is checked out (M12)",
      "not_compared",
      () => git(copy, ["checkout", "-q", "-b", "side"]),
    ],
    ["the branch is left", "not_compared", () => git(copy, ["checkout", "-q", "--detach"])],
    ["someone brings it up to date", "current", () => git(copy, ["merge", "-q", "--ff-only", TIP_REF])],
    [
      "and takes that back",
      "undone",
      () => {
        git(copy, ["merge", "-q", "--ff-only", TIP_REF]);
        git(copy, ["reset", "-q", "--hard", "HEAD~1"]);
      },
    ],
  ])("%s: respected, and compared again under the locks", async (_name, expected, change) => {
    theirs("b.txt");
    let after: ReturnType<typeof snapshot> | undefined;
    const got = await betweenPhases(() => {
      change();
      after = snapshot();
    });
    expect(got).toBe(expected);
    expect(snapshot()).toEqual(after);
    expect(H.github).not.toHaveBeenCalled();
  });

  it("another branch is checked out while a card is up: the card stays (T11)", async () => {
    theirs("b.txt");
    oldCard();
    expect(await betweenPhases(() => git(copy, ["checkout", "-q", "-b", "side"]))).toBe("not_compared");
    expect(card()).toBe(true);
  });

  it("the copy is erased, removed or replaced: no card and no alert afterwards", async () => {
    theirs("b.txt");
    during(() => void writeWorkspaceErasureTombstone(WS));
    expect(await outcome()).toBe("skipped");
    during(() => rmSync(copy, { recursive: true }));
    expect(await outcome()).toBe("skipped");
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, copy]);
    H.transport.mockReset();
    H.transport.mockImplementation(async (args: string[], _k: string, _p: string, o: { cwd: string }) => ({ stdout: transport(args, o.cwd) }));
    const replaced = await betweenPhases(() => {
      rmSync(copy, { recursive: true });
      git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, copy]);
    });
    expect(replaced).toBe("skipped");
    expect([card(), alerts()]).toEqual([false, []]);
  });

  it("the copy is being set up: nothing is asked", async () => {
    theirs("b.txt");
    const done = beginWorkspaceProvision(WS);
    expect(await outcome()).toBe("skipped");
    done();
    expect(H.transport).not.toHaveBeenCalled();
    expect(await outcome()).toBe("forwarded");
  });

  it("the copy is being erased: nothing is written (T9)", async () => {
    theirs("b.txt");
    const done = beginReapChild(WS);
    try {
      await expectUntouched("skipped");
    } finally {
      done();
    }
    expect(await outcome()).toBe("forwarded");
  });

  it("the copy is being erased from the wait for a lock file on: nothing is written", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 0, lockFileMs: 10_000 });
    theirs("b.txt");
    const lock = join(copy, ".git", "HEAD.lock");
    writeFileSync(lock, "");
    let done = () => {};
    setTimeout(() => {
      done = beginReapChild(WS);
      rmSync(lock);
    }, 1_500);
    try {
      const before = head();
      expect(await outcome()).toBe("skipped");
      expect([head(), existsSync(join(copy, "b.txt"))]).toEqual([before, false]);
    } finally {
      done();
    }
  });

  it("a teammate's session writes its own tips under the same names: each user gets their own (R18)", async () => {
    theirs("b.txt");
    save("main", MATE, origin);
    H.transport.mockImplementation(async (args: string[], _k: string, _p: string, o: { cwd: string }) => {
      const stdout = transport(args, o.cwd);
      await new Promise((r) => setTimeout(r, 500));
      return { stdout };
    });
    const [a, b] = await Promise.all([outcome(USER), outcome(MATE)]);
    expect([a, b]).toEqual(["forwarded", "current"]);
    expect([card(USER), card(MATE)]).toEqual([false, false]);
  });

  it("another git command in the copy parked edits and holds the git lock: no merge (R4, M11)", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 0, gitLockWaitMs: 300 });
    theirs("b.txt");
    let release = () => {};
    const held = withWorkspaceGitLock(copy, () => new Promise<void>((r) => (release = r)));
    await expectUntouched("copy_update_failed");
    expect(warnings().map((w) => w.step)).toEqual(["git_lock"]);
    // A copy that is up to date does not wait for it.
    git(copy, ["merge", "-q", "--ff-only", TIP_REF]);
    __setCatchUpLimitsForTests({ reuseMs: 0, gitLockWaitMs: 60_000 });
    expect(await outcome()).toBe("current");
    release();
    await held;
  });
});

describe("time and parallel starts (C4, R11, R18, S5, S13)", () => {
  it("four parallel starts, two from a second copy of the module: one fetch, also for a local change", async () => {
    theirs("b.txt");
    mine("b.txt");
    vi.resetModules();
    const second = await import("@/server/store-catch-up");
    expect(second.bringCopyUpToSavedWork).not.toBe(bringCopyUpToSavedWork);
    const args = { userId: USER, workspaceId: WS, workspacePath: copy, installationId };
    const all = await Promise.all([
      bringCopyUpToSavedWork(args),
      second.bringCopyUpToSavedWork(args),
      bringCopyUpToSavedWork(args),
      second.bringCopyUpToSavedWork(args),
    ]);
    expect(new Set(all.map((r) => r.outcome))).toEqual(new Set(["copy_behind"]));
    expect(H.transport).toHaveBeenCalledOnce();
    expect(H.report).toHaveBeenCalledOnce();
  });

  it("only an answer with a card is used again: the other host saves, or another branch is checked out, inside 60 s (V5)", async () => {
    __setCatchUpLimitsForTests(null);
    save();
    commit(other, "side.txt", "x\n");
    save("side");
    git(other, ["reset", "-q", "--hard", "HEAD~1"]);
    expect(await outcome()).toBe("current");
    const tip = theirs("b.txt");
    expect(await outcome()).toBe("forwarded");
    expect(head()).toBe(tip);
    expect(await outcome()).toBe("current");
    git(copy, ["checkout", "-q", "-b", "side", "HEAD~1"]);
    expect(await outcome()).toBe("forwarded");
  });

  it("an answer with a card is used again for a while, and not after the copy was replaced", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 60_000 });
    H.transport.mockRejectedValue(Object.assign(new Error("x"), { code: 128, stderr: "" }));
    for (let i = 0; i < 2; i++) expect(await outcome()).toBe("store_unavailable");
    expect(H.transport).toHaveBeenCalledTimes(1);
    expect([card(), alerts()]).toEqual([true, ["other"]]);
    rmSync(copy, { recursive: true });
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, copy]);
    await outcome();
    expect(H.transport).toHaveBeenCalledTimes(2);
    __setCatchUpLimitsForTests({ reuseMs: 1 });
    await new Promise((r) => setTimeout(r, 5));
    await outcome();
    expect(H.transport).toHaveBeenCalledTimes(3);
  });

  it.each<[string, number]>([
    ["fatal: shallow file has changed since we read it", 2],
    ["fatal: Unable to create '/x/.git/shallow.lock': File exists.", 2],
    ["error: cannot lock ref 'refs/remotes/git-data/main'", 2],
    ["fatal: the remote end hung up unexpectedly", 1],
  ])("%s: %i requests", async (stderr, calls) => {
    theirs("b.txt");
    H.transport.mockRejectedValueOnce(Object.assign(new Error("x"), { code: 128, stderr }));
    expect(await outcome()).toBe(calls === 2 ? "forwarded" : "store_unavailable");
    expect(H.transport).toHaveBeenCalledTimes(calls);
  });

  it("a store that hangs is given up; the workspace locks are free meanwhile, and who waits in the queue gets a card too", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 0, networkMs: 6_000 });
    H.transport.mockImplementation(
      (_a: unknown, _k: unknown, _p: unknown, o: { signal: AbortSignal }) =>
        new Promise((_, reject) => o.signal.addEventListener("abort", () => reject(o.signal.reason))),
    );
    const running = Promise.all([outcome(USER), outcome(MATE)]);
    await vi.waitFor(() => expect(H.transport).toHaveBeenCalled(), 6_000);
    let free = false;
    await withWorkspacePermissionLock(copy, () => withWorkspaceGitLock(copy, async () => void (free = true)));
    expect(free).toBe(true);
    expect(await running).toEqual(["store_unavailable", "copy_update_failed"]); // V8
    expect([card(USER), card(MATE)]).toEqual([true, true]);
    expect(warnings().map((w) => w.step).sort()).toEqual(["fetch", "network_queue"]);
    // The next start is not held up by it.
    H.transport.mockImplementation(async (args: string[], _k: string, _p: string, o: { cwd: string }) => ({ stdout: transport(args, o.cwd) }));
    __setCatchUpLimitsForTests({ reuseMs: 0 });
    theirs("b.txt");
    expect(await outcome()).toBe("forwarded");
  });

  it("the checks under the locks end in time", async () => {
    __setCatchUpLimitsForTests({ reuseMs: 0, checksMs: 1, lockFileMs: 0 });
    theirs("b.txt");
    await expectUntouched("copy_update_failed");
    expect(card()).toBe(true);
  });
});
