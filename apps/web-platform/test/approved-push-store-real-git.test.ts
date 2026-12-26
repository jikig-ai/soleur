/**
 * #14597, with the real git binary and local bare remotes: what an approved push sends is fixed before the token is requested.
 * Each property has a control arm that runs the PREVIOUS form (`createIsolatedPushDir`, the workspace store as an alternate) on the
 * same fixture and must show the difference, or a control that the undamaged fixture pushes.
 *
 * Synthesized data only. Every git child of the code under test is async; the fixture's own git calls are synchronous.
 */
import { execFile, execFileSync } from "node:child_process";
import {
  chmodSync,
  cpSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { randomBytes } from "node:crypto";
import { basename, join } from "node:path";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { gitFixtureEnv } from "./helpers/git-fixture-env";
import { HAS_PROC_FD, makeApprovedPushFixture, openDescriptorsUnder, type ApprovedPushFixture } from "./helpers/approved-push-fixture";

const h = vi.hoisted(() => ({ mint: vi.fn(async () => ["ghs", "_", "a".repeat(40)].join("")) }));
vi.mock("../server/github-app", () => ({ generateInstallationToken: h.mint }));
vi.mock("../server/logger", () => ({ createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn() }) }));
// The production clamp is `https`. The local bare remotes need the file transport, so it is widened on the RESULT of the real builders.
vi.mock("../server/git-hardened-env", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/git-hardened-env")>();
  const widen = (env: NodeJS.ProcessEnv): NodeJS.ProcessEnv => ({ ...env, GIT_ALLOW_PROTOCOL: "https:file" });
  return {
    ...actual,
    buildSealedPushEnv: (...a: Parameters<typeof actual.buildSealedPushEnv>) => widen(actual.buildSealedPushEnv(...a)),
    buildIsolatedGitEnv: (...a: Parameters<typeof actual.buildIsolatedGitEnv>) => widen(actual.buildIsolatedGitEnv(...a)),
  };
});

import { __resetApprovedPushRunsForTests, beginApprovedPushRun } from "../server/approved-push-runs";
import { prepareApprovedPushStore, removeApprovedPushRunDir, type PrepareOverrides } from "../server/approved-push-store";
import { gitWithInstallationAuth } from "../server/git-auth";
import { createIsolatedPushDir } from "../server/git-isolated-push-dir";

const git = (cwd: string, ...args: string[]): string =>
  execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.test", "-c", "commit.gpgsign=false", ...args], {
    cwd,
    stdio: "pipe",
    encoding: "utf8",
    env: gitFixtureEnv(cwd),
    maxBuffer: 64 * 1024 * 1024,
  }).trim();

interface Outcome {
  readonly ok: boolean;
  readonly reason?: string;
}

describe.skipIf(!HAS_PROC_FD)("approved push from the private store (real git)", () => {
  let fx: ApprovedPushFixture;
  let ws: string;
  let objects: string;
  let remote: string;
  let sha: string;
  let savedHome: string | undefined;
  /** What the last failing `pushSealed` threw, for the tests that look further than the reason. */
  let lastError: { detail?: string; stderr?: unknown } | undefined;

  const commit = (name: string, body: string | Buffer = name): string => {
    writeFileSync(join(ws, name), body);
    git(ws, "add", ".");
    git(ws, "commit", "-q", "-m", name);
    return git(ws, "rev-parse", "HEAD");
  };
  const bareRemote = (name: string): string => {
    const at = join(fx.base, name);
    git(fx.base, "init", "-q", "--bare", at);
    return at;
  };
  const idsOf = (repo: string): string[] =>
    git(repo, "cat-file", "--batch-all-objects", "--batch-check=%(objectname)").split("\n").filter(Boolean).sort();
  /** Everything `rev` refers to in `repo`. */
  const closureOf = (repo: string, rev: string): string[] =>
    git(repo, "rev-list", "--objects", "--no-object-names", rev).split("\n").sort();
  /** The steps of the `object_closure_incomplete` text that follow its fetch: commit what is open, then move the commits. */
  const moveOnto = (how: "rebase" | "cherry-pick"): string => {
    writeFileSync(join(ws, "one.txt"), "an edit that was not committed yet");
    const mine = commit("late.txt");
    if (how === "rebase") git(ws, "rebase", "-q", "FETCH_HEAD");
    else {
      git(ws, "switch", "-q", "-c", "again", "FETCH_HEAD");
      git(ws, "cherry-pick", `${mine}~1`, mine);
    }
    return git(ws, "rev-parse", "HEAD");
  };
  /** Somebody else's commit on `main` of `repo`, after the workspace was cloned. */
  const upstreamMoves = (repo: string): void => {
    const other = join(fx.base, "other");
    git(repo, "config", "receive.denyCurrentBranch", "ignore");
    git(fx.base, "clone", "-q", "-b", "main", repo, other);
    writeFileSync(join(other, "upstream.txt"), "changed upstream");
    git(other, "add", ".");
    git(other, "commit", "-q", "-m", "upstream");
    git(other, "push", "-q", "origin", "HEAD:refs/heads/main");
  };
  /** The work of both sides is in the pushed branch. */
  const expectBothSides = (repo: string, mine: string): void => {
    const show = (f: string) => git(repo, "show", `refs/heads/feat-x:${f}`);
    expect([show("upstream.txt"), show(mine), show("late.txt"), show("one.txt")]).toEqual([
      "changed upstream", mine, "late.txt", "an edit that was not committed yet",
    ]);
  };
  const looseFile = (id: string): string => join(objects, id.slice(0, 2), id.slice(2));

  /** The new form: prepare, `between`, push. */
  async function pushSealed(
    opts: { sha?: string; to?: string; from?: string; overrides?: PrepareOverrides; between?: (gitDir: string) => void | Promise<void> } = {},
  ): Promise<Outcome> {
    const commitSha = opts.sha ?? sha;
    const run = beginApprovedPushRun({ userId: "u", conversationId: "c", workspaceId: fx.workspaceId });
    try {
      await run.waitForPlace();
      const store = await prepareApprovedPushStore(run, { workspacePath: opts.from ?? ws, commitSha }, opts.overrides);
      await opts.between?.(store.gitDir);
      await gitWithInstallationAuth(["push", opts.to ?? remote, `${store.commitSha}:refs/heads/feat-x`], 1, {
        timeout: 60_000,
        sealed: { store, signal: run.signal, onStart: () => run.markPushStarted() },
      });
      return { ok: true };
    } catch (err) {
      lastError = err as typeof lastError;
      return { ok: false, reason: (err as { reason?: string }).reason ?? "push" };
    } finally {
      await removeApprovedPushRunDir(run);
      run.finish();
      expect(fx.runDirs() ?? []).toEqual([]);
    }
  }

  /** The previous form, for the control arms. */
  async function pushPrevious(opts: { to?: string; from?: string; between?: () => void } = {}): Promise<Outcome> {
    let dir;
    try {
      dir = createIsolatedPushDir(opts.from ?? ws);
      opts.between?.();
      await gitWithInstallationAuth(["push", opts.to ?? remote, `${sha}:refs/heads/feat-x`], 1, { hardened: dir, timeout: 60_000 });
      return { ok: true };
    } catch (err) {
      return { ok: false, reason: (err as { reason?: string }).reason ?? "push" };
    } finally {
      dir?.dispose();
    }
  }

  beforeEach(() => {
    __resetApprovedPushRunsForTests();
    h.mint.mockClear();
    fx = makeApprovedPushFixture();
    savedHome = process.env.HOME;
    mkdirSync(join(fx.base, "home"));
    process.env.HOME = join(fx.base, "home"); // the previous form puts its directory there
    ws = fx.ws;
    objects = join(ws, ".git", "objects");
    git(fx.base, "init", "-q", "-b", "main", ws);
    commit("one.txt");
    sha = commit("two.txt");
    remote = bareRemote("remote.git");
  });
  afterEach(() => {
    if (savedHome === undefined) delete process.env.HOME;
    else process.env.HOME = savedHome;
    fx.cleanup();
  });

  describe("AC1: the workspace store changes after the store was sealed", () => {
    /** The workspace store replaced by one in which an object of the approved commit has other bytes. */
    const replaceStore = (): void => {
      const blob = git(ws, "rev-parse", `${sha}:two.txt`);
      const other = git(ws, "hash-object", "-w", "--no-filters", join(ws, "one.txt"));
      renameSync(objects, `${objects}-old`);
      cpSync(`${objects}-old`, objects, { recursive: true });
      chmodSync(looseFile(blob), 0o600);
      cpSync(looseFile(other), looseFile(blob));
    };
    const removeStore = (): void => rmSync(objects, { recursive: true });

    test.each([
      ["replaced", replaceStore],
      ["removed", removeStore],
    ])("%s: the push sends exactly the objects of the approved commit", async (_n, change) => {
      const want = closureOf(ws, sha);
      expect(await pushSealed({ between: change })).toEqual({ ok: true });
      expect(git(remote, "rev-parse", "refs/heads/feat-x")).toBe(sha);
      expect(idsOf(remote)).toEqual(want);
      git(remote, "fsck", "--full", "--strict");
    }, 60_000);

    test.each([
      ["replaced", replaceStore],
      ["removed", removeStore],
    ])("control, %s: the previous form does not survive it, and without the change it pushes", async (_n, change) => {
      expect(await pushPrevious({ to: bareRemote("control.git") })).toEqual({ ok: true });
      expect((await pushPrevious({ between: change })).ok).toBe(false);
    }, 60_000);
  });

  test("AC3: the token-bearing child sees no workspace path, raw or resolved: arguments, environment, cwd and files of push.git", async () => {
    const linked = join(fx.base, "linked"); // the workspaces root behind a link, so that the two spellings differ
    symlinkSync(fx.workspacesRoot, linked);
    const from = join(linked, basename(ws));
    const wrapperDir = join(fx.base, "bin");
    const record = join(fx.base, "seen.json");
    const real = execFileSync("sh", ["-c", "command -v git"], { encoding: "utf8", env: { PATH: process.env.PATH ?? "" } as never }).trim();
    mkdirSync(wrapperDir);
    writeFileSync(
      join(wrapperDir, "git"),
      `#!/bin/sh\nif [ -n "$GIT_INSTALLATION_TOKEN" ]; then { printf '%s\\n' "$@"; env; pwd; ls -R .; grep -rhF -e '${linked}' -e '${fx.workspacesRoot}' .; } >> '${record}'; fi\nexec '${real}' "$@"\n`,
    );
    chmodSync(join(wrapperDir, "git"), 0o755);
    const savedPath = process.env.PATH;
    process.env.PATH = `${wrapperDir}:${savedPath}`;
    const recorded = async (push: () => Promise<Outcome>): Promise<string> => {
      rmSync(record, { force: true });
      expect(await push()).toEqual({ ok: true });
      const seen = readFileSync(record, "utf8");
      expect(seen).toContain("GIT_INSTALLATION_TOKEN="); // it is the token-bearing child that was recorded
      return seen;
    };
    try {
      const seen = await recorded(() => pushSealed({ from }));
      expect(seen).not.toContain(linked);
      expect(seen).not.toContain(fx.workspacesRoot);
      expect(seen).not.toContain("GIT_ALTERNATE_OBJECT_DIRECTORIES");
      // Controls: the recorder finds the path in the previous form, and in a file of the store.
      expect(await recorded(() => pushPrevious({ from, to: bareRemote("control.git") }))).toContain(fx.workspacesRoot);
      const between = (gitDir: string) => writeFileSync(join(gitDir, "objects", "info", "alternates"), `${linked}/${basename(ws)}/.git/objects\n`);
      expect(await recorded(() => pushSealed({ from, to: bareRemote("control2.git"), between }))).toContain(linked);
    } finally {
      process.env.PATH = savedPath;
    }
  }, 60_000);

  describe("AC4: damaged content ends before the token", () => {
    const expectRefused = async (reason: string): Promise<void> => {
      expect(await pushSealed()).toEqual({ ok: false, reason });
      expect(h.mint).not.toHaveBeenCalled();
      expect(idsOf(remote)).toEqual([]);
    };
    test("a blob whose bytes do not match its name is object_closure_incomplete", async () => {
      const [victim, other] = [git(ws, "rev-parse", `${sha}:two.txt`), git(ws, "rev-parse", `${sha}:one.txt`)];
      chmodSync(looseFile(victim), 0o600);
      cpSync(looseFile(other), looseFile(victim));
      await expectRefused("object_closure_incomplete");
    }, 60_000);
    test("a blob that cannot be read is object_import_failed", async () => {
      const victim = looseFile(git(ws, "rev-parse", `${sha}:two.txt`));
      chmodSync(victim, 0o600);
      writeFileSync(victim, "not zlib");
      await expectRefused("object_import_failed");
    }, 60_000);
    test("a referenced blob that is absent is object_closure_incomplete", async () => {
      rmSync(looseFile(git(ws, "rev-parse", `${sha}:two.txt`)));
      await expectRefused("object_closure_incomplete");
    }, 60_000);
    test("the remedy that the chat names works on a damaged depth-1 clone, where a plain fetch does not", async () => {
      const origin = join(fx.base, "origin");
      git(fx.base, "clone", "-q", ws, origin);
      rmSync(ws, { recursive: true });
      git(fx.base, "clone", "-q", "--depth", "1", `file://${origin}`, ws);
      const packs = join(objects, "pack");
      const pack = readdirSync(packs).find((f) => f.endsWith(".pack")) as string;
      renameSync(join(packs, pack), join(fx.base, "whole.pack"));
      rmSync(packs, { recursive: true });
      mkdirSync(packs);
      execFileSync("git", ["unpack-objects", "-q"], { cwd: ws, input: readFileSync(join(fx.base, "whole.pack")), env: gitFixtureEnv(ws) });
      sha = commit("three.txt");
      // As old as in a real workspace: `git add` writes the content of a file again that changed just before the index did.
      utimesSync(join(ws, "two.txt"), new Date(0), new Date(0));
      git(ws, "update-index", "--refresh");
      const lost = looseFile(git(ws, "rev-parse", `${sha}:two.txt`));
      rmSync(lost);
      const target = join(fx.base, "target.git");
      git(fx.base, "clone", "-q", "--bare", origin, target);
      const refused = { ok: false, reason: "object_closure_incomplete" };
      expect(await pushSealed({ to: target })).toEqual(refused);
      git(ws, "fetch", "-q", "origin", "main");
      expect(await pushSealed({ to: target })).toEqual(refused);
      expect(existsSync(lost)).toBe(false);
      upstreamMoves(origin);
      // Why the fetch comes first: git does not write the tree of a new commit while a file in it is missing from the store.
      writeFileSync(join(ws, "one.txt"), "an open edit");
      git(ws, "add", ".");
      expect(() => git(ws, "commit", "-q", "-m", "too early")).toThrow(/invalid object|error building trees/i);
      expect(existsSync(lost)).toBe(false);
      git(ws, "fetch", "-q", "--refetch", "--no-filter", "origin", "main");
      expect(existsSync(lost)).toBe(true); // the fetch brought it back, not the new commit
      const again = moveOnto("rebase");
      expect(existsSync(join(ws, ".git", "shallow"))).toBe(true);
      expect(await pushSealed({ to: target, sha: again })).toEqual({ ok: true });
      expectBothSides(target, "three.txt");
    }, 60_000);
    test("the remedy that the chat names works: fetch the current branch, move the commits onto it, push; a change made upstream meanwhile survives", async () => {
      git(ws, "push", "-q", remote, `${sha}~1:refs/heads/main`);
      rmSync(looseFile(git(ws, "rev-parse", `${sha}:one.txt`)));
      expect(await pushSealed()).toEqual({ ok: false, reason: "object_closure_incomplete" });
      upstreamMoves(remote);
      git(ws, "fetch", "-q", "--refetch", "--no-filter", remote, "main");
      expect(await pushSealed({ sha: moveOnto("cherry-pick") })).toEqual({ ok: true });
      expectBothSides(remote, "two.txt");
    }, 60_000);
    test("the remedy that the chat names works in a partial clone, whose stored filter a plain --refetch would apply again", async () => {
      commit("one.txt", "a second version, so that the first one is in no checkout");
      const origin = join(fx.base, "origin");
      git(fx.base, "clone", "-q", ws, origin);
      git(origin, "config", "uploadpack.allowFilter", "true");
      rmSync(ws, { recursive: true });
      git(fx.base, "clone", "-q", "--filter=blob:none", `file://${origin}`, ws);
      sha = commit("three.txt");
      const target = join(fx.base, "target.git");
      git(fx.base, "clone", "-q", "--bare", origin, target);
      const refused = { ok: false, reason: "object_closure_incomplete" };
      expect(await pushSealed({ to: target })).toEqual(refused);
      upstreamMoves(origin);
      git(ws, "fetch", "-q", "--refetch", "origin", "main");
      expect(await pushSealed({ to: target, sha: moveOnto("rebase") })).toEqual(refused);
      git(ws, "fetch", "-q", "--refetch", "--no-filter", "origin", "main");
      expect(await pushSealed({ to: target, sha: git(ws, "rev-parse", "HEAD") })).toEqual({ ok: true });
      expectBothSides(target, "three.txt");
    }, 60_000);
    test("the remedy that the chat names works for a branch that is already on GitHub: its own branch is fetched, not the one it is based on", async () => {
      git(ws, "push", "-q", remote, `${sha}~1:refs/heads/main`, `${sha}:refs/heads/feat-x`);
      const lost = looseFile(git(ws, "rev-parse", `${sha}:two.txt`)); // only the pushed branch refers to it
      sha = commit("three.txt");
      utimesSync(join(ws, "two.txt"), new Date(0), new Date(0));
      git(ws, "update-index", "--refresh");
      rmSync(lost);
      const refused = { ok: false, reason: "object_closure_incomplete" };
      expect(await pushSealed()).toEqual(refused);
      upstreamMoves(remote);
      writeFileSync(join(ws, "one.txt"), "an edit that does not belong to the work");
      const openEdit = () => [git(ws, "status", "--porcelain"), readFileSync(join(ws, "one.txt"), "utf8")];
      const before = openEdit();
      git(ws, "fetch", "-q", "--refetch", "--no-filter", remote, "main");
      expect(await pushSealed()).toEqual(refused);
      git(ws, "fetch", "-q", "--refetch", "--no-filter", remote, "feat-x");
      git(ws, "rebase", "-q", "--autostash", "FETCH_HEAD");
      expect([git(ws, "rev-parse", "HEAD"), openEdit()]).toEqual([sha, before]);
      // Control: moved onto the branch it is based on, the same work is no longer ahead of what GitHub has.
      git(ws, "switch", "-q", "-c", "onto-main");
      git(ws, "fetch", "-q", remote, "main");
      git(ws, "rebase", "-q", "--autostash", "FETCH_HEAD");
      expect(openEdit()).toEqual(before);
      expect(await pushSealed({ sha: git(ws, "rev-parse", "HEAD") })).toEqual({ ok: false, reason: "push" });
      expect(String(lastError?.stderr)).toMatch(/rejected/);
      expect(await pushSealed()).toEqual({ ok: true });
      expect(git(remote, "rev-parse", "refs/heads/feat-x")).toBe(sha);
    }, 60_000);
    test("a parent commit that is absent is object_closure_incomplete", async () => {
      rmSync(looseFile(git(ws, "rev-parse", `${sha}~1`)));
      await expectRefused("object_closure_incomplete");
    }, 60_000);
    test("a planted shallow file does not hide the absent parent of the approved commit from the remote", async () => {
      rmSync(looseFile(git(ws, "rev-parse", `${sha}~1`)));
      writeFileSync(join(ws, ".git", "shallow"), `${sha}\n`);
      // The store is complete down to the recorded boundary; the remote, which lacks the parent, refuses it.
      expect(await pushSealed()).toEqual({ ok: false, reason: "push" });
      expect(h.mint).toHaveBeenCalledTimes(1);
      expect(String(lastError?.stderr)).toMatch(/shallow update not allowed/);
      expect(() => git(remote, "rev-parse", "--verify", "refs/heads/feat-x")).toThrow();
    }, 60_000);
    test("a tag object instead of a commit is commit_absent", async () => {
      git(ws, "tag", "-a", "-m", "t", "v1");
      expect(await pushSealed({ sha: git(ws, "rev-parse", "v1") })).toEqual({ ok: false, reason: "commit_absent" });
    }, 60_000);
    test("control: the same fixture without damage pushes", async () => {
      expect(await pushSealed()).toEqual({ ok: true });
    }, 60_000);
  });

  describe("AC2: a change while the copy runs", () => {
    test("`.git` replaced by another repository: the original content is pushed, and nothing of the other", async () => {
      const want = closureOf(ws, sha);
      const other = join(fx.base, "other");
      git(fx.base, "init", "-q", "-b", "main", other);
      writeFileSync(join(other, "secret.txt"), "from the other repository");
      git(other, "add", ".");
      git(other, "commit", "-q", "-m", "other");
      let done = false;
      const beforeOpen = (what: string): void => {
        if (what !== "objects" || done) return;
        done = true;
        renameSync(join(ws, ".git"), join(ws, ".git-old"));
        cpSync(join(other, ".git"), join(ws, ".git"), { recursive: true });
      };
      expect(await pushSealed({ overrides: { beforeOpen } })).toEqual({ ok: true });
      expect(done).toBe(true);
      expect(idsOf(remote)).toEqual(want);
    }, 60_000);

    test.each([
      ["objects", "objects"],
      ["a two-digit directory", "loose"],
      ["pack", "objects/pack"],
    ])("%s replaced by a link to the same content is object_store_redirect", async (_n, which) => {
      const what = which === "loose" ? `objects/${sha.slice(0, 2)}` : which;
      let done = false;
      const beforeOpen = (w: string): void => {
        if (w !== what || done) return;
        done = true;
        const at = join(ws, ".git", what);
        renameSync(at, join(ws, "moved"));
        symlinkSync(join(ws, "moved"), at);
      };
      expect(await pushSealed({ overrides: { beforeOpen } })).toEqual({ ok: false, reason: "object_store_redirect" });
      expect(done).toBe(true);
      expect(h.mint).not.toHaveBeenCalled();
    }, 60_000);
  });

  describe("AC5: what could be pushed before still pushes", () => {
    test("a shallow clone with new loose commits, while the remote moved ahead", async () => {
      const origin = join(fx.base, "origin");
      git(fx.base, "clone", "-q", ws, origin);
      rmSync(ws, { recursive: true });
      git(fx.base, "clone", "-q", "--depth", "1", `file://${origin}`, ws);
      const boundary = git(ws, "rev-parse", "HEAD");
      expect(existsSync(join(ws, ".git", "shallow"))).toBe(true);
      sha = commit("three.txt");
      writeFileSync(join(origin, "ahead.txt"), "ahead");
      git(origin, "add", ".");
      git(origin, "commit", "-q", "-m", "ahead");
      const target = join(fx.base, "target.git");
      git(fx.base, "clone", "-q", "--bare", origin, target);
      expect(await pushSealed({ to: target })).toEqual({ ok: true });
      expect(git(target, "rev-parse", "refs/heads/feat-x~1")).toBe(boundary);
      git(target, "fsck", "--full", "--strict");
    }, 60_000);

    test("a shallow file with a line that is not in the store does not stop the push", async () => {
      writeFileSync(join(ws, ".git", "shallow"), `${"1".repeat(40)}\n`);
      expect(await pushSealed()).toEqual({ ok: true });
    }, 60_000);

    test("a fully packed store with unreachable leftovers sends only the approved commit's objects", async () => {
      const want = closureOf(ws, sha);
      git(ws, "checkout", "-q", "-b", "left");
      commit("leftover.txt");
      git(ws, "checkout", "-q", "main");
      git(ws, "branch", "-q", "-D", "left");
      git(ws, "repack", "-q", "-a", "-d", "-k");
      expect(await pushSealed()).toEqual({ ok: true });
      expect(idsOf(remote)).toEqual(want);
    }, 60_000);

    test.each([
      ["objects/pack", "nothing"],
      ["objects/*", "nothing"],
      ["objects/pack again", "nothing"],
      ["objects/*", "the reflog"],
    ])(
      "a repack at %s, when only %s still points to the approved commit",
      async (point, holder) => {
        git(ws, "repack", "-q", "-a", "-d");
        git(ws, "checkout", "-q", "--detach", `${sha}~1`);
        git(ws, "branch", "-q", "-D", "main");
        writeFileSync(join(ws, "x.txt"), "x");
        git(ws, "add", ".");
        git(ws, "commit", "-q", "-m", "elsewhere");
        if (holder === "nothing") git(ws, "reflog", "expire", "--expire=now", "--all");
        expect(existsSync(looseFile(sha))).toBe(false);
        let done = false;
        const beforeOpen = (w: string): void => {
          if (w !== point || done) return;
          done = true;
          git(ws, "repack", "-q", "-A", "-d");
          // What `-A` left out of the pack stays loose; the loose copies of what it packed go, as a gc would do.
          git(ws, "prune-packed", "-q");
          expect(existsSync(looseFile(sha))).toBe(holder === "nothing"); // it really moved from the pack to a loose file
        };
        expect(await pushSealed({ overrides: { beforeOpen } })).toEqual({ ok: true });
        expect(done).toBe(true);
        expect(git(remote, "rev-parse", "refs/heads/feat-x")).toBe(sha);
        git(remote, "fsck", "--full", "--strict");
      },
      60_000,
    );

    test("a store whose objects are deltas imports at the normal memory limit, and at a small one the import is what fails", async () => {
      const body = randomBytes(12 * 1024 * 1024);
      commit("big.bin", body);
      sha = commit("big.bin", Buffer.concat([body, Buffer.from("one more line\n")]));
      git(ws, "repack", "-q", "-a", "-d", "-f", "--depth=10", "--window=10");
      const limits = { childDataBytes: 12 * 1024 * 1024 }; // enough for the commit check, not for one of the two blobs
      expect(await pushSealed({ overrides: { limits } })).toEqual({ ok: false, reason: "object_import_failed" });
      expect(lastError?.detail).toMatch(/^(pack|index):/);
      expect(await pushSealed()).toEqual({ ok: true });
    }, 60_000);
  });

  test("AC8: after success and after a refusal no descriptor into the fixture stays open", async () => {
    expect(await pushSealed()).toEqual({ ok: true });
    rmSync(looseFile(git(ws, "rev-parse", `${sha}:two.txt`)));
    expect((await pushSealed()).ok).toBe(false);
    expect(await openDescriptorsUnder(fx.base)).toEqual([]);
    expect(readdirSync(fx.pushRoot)).toEqual([]);
  }, 60_000);

  test("the children of the preparation really run under the memory limit", async () => {
    const seen: string[] = [];
    const { spawn } = await import("node:child_process");
    const probe = await new Promise<string>((resolve, reject) => {
      const launch = ["-n", "1000", "--", "/usr/bin/prlimit", "--data=536870912", "sh", "-c", "cat /proc/self/limits /proc/self/oom_score_adj"];
      execFile("/usr/bin/choom", launch, (e, out) => (e ? reject(e) : resolve(out)));
    });
    expect(probe).toMatch(/^1000$/m);
    expect(probe).toMatch(/Max data size\s+536870912\s+536870912/);
    const spy = ((cmd: string, args: readonly string[], o: object) => {
      seen.push([cmd, ...args.slice(0, 6)].join(" "));
      return spawn(cmd, args as string[], o);
    }) as never;
    expect(await pushSealed({ overrides: { spawn: spy } })).toEqual({ ok: true });
    expect(new Set(seen)).toEqual(new Set(["/usr/bin/choom -n 1000 -- /usr/bin/prlimit --data=536870912 git"]));
  }, 60_000);
});
