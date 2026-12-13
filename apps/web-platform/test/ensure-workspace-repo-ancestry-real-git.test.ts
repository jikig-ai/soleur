// Real-git coverage for the session-start overlay of ensure-workspace-repo.ts (#11704, ADR-068).
//
// Two properties the mocked rows in ensure-workspace-repo.test.ts cannot establish:
//
//  1. ANCESTRY GATE + RESCUE BRANCH (S1..S4). The workspace clone is `--depth 1` and the store is
//     shallow (receive.shallowUpdate), so a shallow boundary cuts the parent link and
//     `--is-ancestor` exit codes are only meaningful when produced by real git on real shallow
//     repositories. The system under test is the real `ensureWorkspaceRepoCloned`; only the clone
//     (graft) and the authenticated fetch are replaced by real local git (a real `git clone
//     --depth 1` of a fixture origin and a real `git fetch --update-shallow` of a fixture bare
//     store). The overlay's own local git ops (`realLocalGit`) run unmocked.
//
//  2. THE REAL THROWN SHAPE (classifier rows). `isFirstSessionStoreMiss` is proven against the
//     error `gitWithPrivateKeyAuth` really throws when the transport refuses with the bound
//     wrapper's wording, produced by a fake `ssh` first on PATH. A row greps the (bound,
//     read-only) wrapper source for the phrase, so a wording change fails here instead of the
//     classifier silently never matching.
//
// Hermeticity: fixture git calls use `gitFixtureEnv(root)`. The system under test's `realLocalGit`
// inherits `process.env`; the vitest `globalSetup` tripwire (test/global-setup-git-tripwire.ts)
// already aborts a runner that started holding a GIT_* location variable, so no extra scrub is
// needed here. Fixtures are synthesized (cq-test-fixtures-synthesized-only).

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { execFile, execFileSync } from "node:child_process";
import { promisify } from "node:util";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { cp, mkdir, readdir, rename, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { isValidGitWorkTree } from "@/server/git-worktree-validity";

const execFileAsync = promisify(execFile);

const H = vi.hoisted(() => ({
  WT: "55555555-5555-4555-8555-555555555555",
  fetchImpl: (async (_a: { workspacePath: string }) => {}) as (a: {
    workspacePath: string;
  }) => Promise<void>,
  logInfo: vi.fn(),
  logWarn: vi.fn(),
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/observability", () => ({ reportSilentFallback: H.reportSilentFallback }));
vi.mock("@/server/repo-resolver-divergence", () => ({ reportRepoCloneFailed: vi.fn() }));
vi.mock("@/server/logger", () => ({
  createChildLogger: () => ({
    info: H.logInfo,
    warn: H.logWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));
vi.mock("@/server/workspace-resolver", () => ({ isGitDataStoreEnabled: () => true }));
// Only the authenticated fetch is replaced; the refspec builder stays the PRODUCTION one, so the rows
// below fetch and push with the strings git-data-client.ts / git-data-replication.ts really use.
vi.mock("@/server/git-data-client", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/git-data-client")>()),
  fetchFromGitData: (a: { workspacePath: string }) => H.fetchImpl(a),
}));
vi.mock("@/server/worktree-write-lease", () => ({ resolveWorktreeId: () => H.WT }));
vi.mock("@/server/worktree-config-seed", () => ({ seedWorktreeConfig: vi.fn() }));

import {
  ensureWorkspaceRepoCloned,
  isFirstSessionStoreMiss,
  __setGraftForTests,
} from "@/server/ensure-workspace-repo";
import { gitWithPrivateKeyAuth } from "@/server/git-auth";
import { gitDataFetchRefspecs } from "@/server/git-data-client";
import { gitDataPushRefspecs } from "@/server/git-data-replication";

const REPO = "https://github.com/acme/widget";
const WS_ID = "11111111-1111-4111-8111-111111111111";
const USER = "77777777-7777-4777-8777-777777777777";
const WRAPPER = resolve(__dirname, "..", "infra", "git-data-transport-wrapper.sh");

let root = "";
let origin = "";
let store = "";
let ws = "";

const git = (cwd: string, args: string[]): string =>
  execFileSync("git", args, { cwd, env: gitFixtureEnv(root), encoding: "utf8" }).trim();

function commit(dir: string, file: string, body: string): string {
  writeFileSync(join(dir, file), body);
  git(dir, ["add", "--", file]);
  git(dir, ["commit", "-q", "-m", `add ${file}`]);
  return git(dir, ["rev-parse", "HEAD"]);
}

// The production replication refspecs (git-data-replication.ts), not private copies.
const PUSH = gitDataPushRefspecs(H.WT);
const storeHead = (b: string) => `refs/soleur/worktrees/${H.WT}/heads/${b}`;

/** origin (main: C0 <- C1), an EMPTY shallow-accepting bare store. Returns C1. */
function buildBase(): string {
  root = mkdtempSync(join(tmpdir(), "ancestry-real-git-"));
  origin = join(root, "origin");
  store = join(root, "store.git");
  ws = join(root, "workspaces", WS_ID);
  mkdirSync(origin);
  mkdirSync(join(root, "workspaces"));
  git(origin, ["init", "-q", "-b", "main"]);
  commit(origin, "a.txt", "a0\n");
  const c1 = commit(origin, "a.txt", "a1\n");
  git(root, ["init", "-q", "--bare", store]);
  git(store, ["config", "receive.shallowUpdate", "true"]);
  return c1;
}

/** A user clone (depth 1 at the origin tip) that replicates `main` into the store, like a session end. */
function replicate(extraLocalCommit: boolean): string {
  const user = join(root, "user");
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, user]);
  const tip = extraLocalCommit ? commit(user, "b.txt", "user work\n") : git(user, ["rev-parse", "HEAD"]);
  git(user, ["push", "-q", "--force", `file://${store}`, PUSH.heads]);
  return tip;
}

function advanceOrigin(): string {
  return commit(origin, "c.txt", "origin moved on\n");
}

let headAfterGraft = "";
async function drive() {
  __setGraftForTests(async (workspacePath) => {
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, workspacePath]);
    headAfterGraft = git(workspacePath, ["rev-parse", "HEAD"]);
  });
  H.fetchImpl = async ({ workspacePath }) => {
    // the production overlay-fetch refspecs (git-data-client.ts), including the CTO F13 negative
    // refspec: rescue heads are never pulled back at a graft
    const fetch = gitDataFetchRefspecs(H.WT);
    git(workspacePath, [
      "fetch",
      "-q",
      "--update-shallow",
      `file://${store}`,
      fetch.heads,
      fetch.negativeRescue,
      fetch.tags,
    ]);
  };
  return ensureWorkspaceRepoCloned({
    userId: USER,
    workspacePath: ws,
    installationId: 1,
    repoUrl: REPO,
  });
}

beforeEach(() => {
  vi.clearAllMocks();
  headAfterGraft = "";
});
afterEach(() => {
  if (root) rmSync(root, { recursive: true, force: true });
  root = "";
});

describe("overlay ancestry gate on real shallow repositories", () => {
  it("S1 origin unmoved: the store tip descends from the shallow clone tip → HEAD moves to the store tip", async () => {
    buildBase();
    const storeTip = replicate(true);
    const out = await drive();

    expect(out).toBe("ok");
    // self-check: the graft really left HEAD somewhere else, so "HEAD == store tip" proves a reset ran
    expect(headAfterGraft).not.toBe(storeTip);
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(storeTip);
    expect(readFileSync(join(ws, "b.txt"), "utf8")).toBe("user work\n");
    // both sides are genuinely shallow
    expect(git(ws, ["rev-parse", "--is-shallow-repository"])).toBe("true");
    expect(git(store, ["rev-parse", "--is-shallow-repository"])).toBe("true");
    expect(H.logWarn).not.toHaveBeenCalled();
    expect(H.reportSilentFallback).not.toHaveBeenCalled();
    // no rescue branch on the benign path
    expect(git(ws, ["for-each-ref", "refs/heads/soleur-store-tip-*"])).toBe("");
  });

  it("S2 origin advanced: not a descendant → HEAD, tree and store ref unchanged; store tip preserved on the rescue branch", async () => {
    buildBase();
    const storeTip = replicate(true);
    const storeRefBefore = git(store, ["rev-parse", storeHead("main")]);
    const c2 = advanceOrigin();
    const out = await drive();

    expect(out).toBe("ok");
    expect(headAfterGraft).toBe(c2);
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(c2);
    expect(git(ws, ["status", "--porcelain"])).toBe("");
    expect(existsSync(join(ws, "b.txt"))).toBe(false);
    expect(readFileSync(join(ws, "c.txt"), "utf8")).toBe("origin moved on\n");
    // the store is byte-identical
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(storeRefBefore);
    expect(storeRefBefore).toBe(storeTip);
    // the rescue branch exists at the store tip and is not the checked-out branch
    const rescue = `soleur-store-tip-${storeTip.slice(0, 12)}`;
    expect(git(ws, ["rev-parse", `refs/heads/${rescue}`])).toBe(storeTip);
    expect(git(ws, ["rev-parse", "--abbrev-ref", "HEAD"])).toBe("main");
    // one warn with the op token, no fallback to Sentry, no identifiers in any log line
    expect(H.logWarn).toHaveBeenCalledTimes(1);
    expect(H.logWarn.mock.calls[0][0]).toEqual({ op: "git-data-overlay-not-descendant" });
    expect(H.reportSilentFallback).not.toHaveBeenCalled();
    const logged = JSON.stringify([H.logInfo.mock.calls, H.logWarn.mock.calls]);
    expect(logged).not.toContain(USER);
    expect(logged).not.toContain(WS_ID);
    expect(logged).not.toContain(storeTip.slice(0, 12));
  });

  it("S3 store BEHIND the clone (store tip is an ancestor of the shallow clone tip): depth 1 cannot prove it → same skip, also rescued", async () => {
    const c1 = buildBase();
    replicate(false); // store tip == C1, which is C2's parent
    const c2 = advanceOrigin();
    const out = await drive();

    expect(out).toBe("ok");
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(c2);
    expect(git(ws, ["status", "--porcelain"])).toBe("");
    expect(git(ws, ["rev-parse", `refs/heads/soleur-store-tip-${c1.slice(0, 12)}`])).toBe(c1);
    expect(H.logWarn).toHaveBeenCalledTimes(1);
    expect(H.reportSilentFallback).not.toHaveBeenCalled();
  });

  it("S4 the two-step replication after a skip (rescue head first, then heads/tags) leaves the old store tip reachable", async () => {
    buildBase();
    const storeTip = replicate(true);
    advanceOrigin();
    await drive();
    const rescueHead = storeHead(`soleur-store-tip-${storeTip.slice(0, 12)}`);

    // before the push the store tip is held by exactly the user's main head
    expect(git(store, ["for-each-ref", "--contains", storeTip, "--format=%(refname)"])).toBe(storeHead("main"));

    // The session-end replication, in production's two steps (git-data-replication.ts, F12/F19/F20):
    // step 1 pushes the rescue refs alone (`--force --atomic`), step 2 pushes heads and tags per-ref
    // (`--force`, no --atomic). A multi-ref first push from a shallow clone can hit git's
    // `remote failure` / `failed to report status` (seen here against a file:// store, cause not
    // established); production resends each step ONCE on that class and so does this row. The point
    // of rescue-first is asserted below: once step 1 has landed, the old store tip is already held by
    // a rescue head BEFORE step 2 forces `main`.
    const pushStep = (extra: string[], specs: string[]) => {
      const run = () => git(ws, ["push", "-q", "--force", ...extra, `file://${store}`, ...specs]);
      try {
        run();
      } catch (err) {
        const text = String((err as { stderr?: unknown }).stderr ?? "") +
          String((err as { message?: unknown }).message ?? "");
        if (!/remote failure|failed to report status/.test(text)) throw err;
        run();
      }
    };
    pushStep(["--atomic"], [PUSH.rescue]);
    // after step 1 alone: the old tip is held by main AND the rescue head
    expect(git(store, ["rev-parse", rescueHead])).toBe(storeTip);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(storeTip);
    pushStep([], [PUSH.heads, PUSH.tags]);

    // main was force-overwritten with the clone line ...
    expect(git(store, ["rev-parse", storeHead("main")])).not.toBe(storeTip);
    // ... and the old store tip is still reachable, as a head, so gc cannot reap it
    expect(git(store, ["rev-parse", rescueHead])).toBe(storeTip);
    expect(git(store, ["for-each-ref", "--contains", storeTip, "--format=%(refname)"])).toBe(rescueHead);
    expect(git(store, ["cat-file", "-t", storeTip])).toBe("commit");
  });
});

describe("overlay fetch refspec on real shallow repositories (CTO F13)", () => {
  it("S5 a rescue head in the store is NOT pulled back by the negative refspec; ordinary heads still are", async () => {
    buildBase();
    // the store holds: main (user work) plus an earlier rescue head and a feature head
    const user = join(root, "user");
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, user]);
    const tip = commit(user, "b.txt", "user work\n");
    git(user, ["branch", "soleur-store-tip-aaaaaaaaaaaa"]);
    git(user, ["branch", "feature-x"]);
    // one ref per push: a multi-ref first push from a shallow clone can hit `remote failure`
    // (see S4), which is about the fixture, not about the fetch under test
    for (const b of ["main", "soleur-store-tip-aaaaaaaaaaaa", "feature-x"]) {
      git(user, ["push", "-q", "--force", `file://${store}`, `+refs/heads/${b}:${storeHead(b)}`]);
    }
    expect(git(store, ["for-each-ref", "--format=%(refname)", `refs/soleur/worktrees/${H.WT}/heads/`])).toContain(
      "soleur-store-tip-aaaaaaaaaaaa",
    );

    const out = await drive();
    expect(out).toBe("ok");
    const fetched = git(ws, ["for-each-ref", "--format=%(refname)", "refs/remotes/git-data/"]).split("\n");
    expect(fetched).toContain("refs/remotes/git-data/main");
    expect(fetched).toContain("refs/remotes/git-data/feature-x");
    expect(fetched.some((r) => r.includes("soleur-store-tip-"))).toBe(false);
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(tip); // the overlay itself still works
  });
});

describe("isFirstSessionStoreMiss against the real thrown shape", () => {
  const PHRASE = "repo does not exist (provision it first)";
  let bin = "";
  let marker = "";
  let savedPath: string | undefined;

  beforeEach(() => {
    savedPath = process.env.PATH;
    root = mkdtempSync(join(tmpdir(), "ancestry-real-shape-"));
    bin = join(root, "bin");
    marker = join(root, "ssh-was-used");
    mkdirSync(bin);
    // A fake `ssh`: answers git's `ssh -G` capability probe, otherwise prints the bound wrapper's
    // refusal exactly as `reject` writes it and exits 1, like a refused forced command.
    writeFileSync(
      join(bin, "ssh"),
      [
        "#!/usr/bin/env bash",
        'for a in "$@"; do [ "$a" = "-G" ] && exit 0; done',
        `printf 'used\\n' >> '${marker}'`,
        `echo "remote: git-data transport: ${PHRASE}: '/mnt/git-data/repositories/${WS_ID}.git'" >&2`,
        "exit 1",
        "",
      ].join("\n"),
    );
    chmodSync(join(bin, "ssh"), 0o755);
    process.env.PATH = `${bin}:${savedPath ?? ""}`;
  });
  afterEach(() => {
    process.env.PATH = savedPath;
  });

  async function realThrown(): Promise<Error & { code?: unknown; stderr?: unknown }> {
    const cwd = join(root, "clone");
    mkdirSync(cwd);
    git(cwd, ["init", "-q", "-b", "main"]);
    try {
      await gitWithPrivateKeyAuth(
        [
          "fetch",
          "--update-shallow",
          `ssh://git@git-data/mnt/git-data/repositories/${WS_ID}.git`,
          `+refs/soleur/worktrees/${H.WT}/heads/*:refs/remotes/git-data/*`,
        ],
        "synthesized-test-key-material",
        makeEd25519Pin(),
        { cwd, timeout: 30_000 },
      );
    } catch (err) {
      return err as Error & { code?: unknown; stderr?: unknown };
    }
    throw new Error("expected the fake transport to refuse the fetch");
  }

  it("the real error is code 128 with the wrapper phrase on stderr, the fake ssh was the transport, and the classifier accepts it", async () => {
    const err = await realThrown();
    expect(existsSync(marker)).toBe(true); // the fake ssh (not a real dial) produced this error
    expect(err.code).toBe(128);
    expect(typeof err.stderr).toBe("string");
    expect(err.stderr as string).toContain(PHRASE);
    expect(isFirstSessionStoreMiss(err)).toBe(true);
  });

  it("variants of the real shape: wrong code, no code, a different 128, phrase only on message", async () => {
    const err = await realThrown();
    const stderr = err.stderr as string;
    const base = { message: err.message, stderr };
    expect(isFirstSessionStoreMiss({ ...base, code: 1 })).toBe(false);
    expect(isFirstSessionStoreMiss({ ...base, code: undefined })).toBe(false);
    expect(isFirstSessionStoreMiss({ ...base, code: "128" })).toBe(false);
    expect(
      isFirstSessionStoreMiss({
        code: 128,
        message: "Command failed: git fetch",
        stderr: "git@git-data: Permission denied (publickey).\nfatal: Could not read from remote repository.",
      }),
    ).toBe(false);
    // stderr only: a classifier that read only `message` would fail this row
    expect(isFirstSessionStoreMiss({ code: 128, message: "Command failed: git fetch", stderr })).toBe(true);
    // message only (no stderr captured)
    expect(isFirstSessionStoreMiss({ code: 128, message: err.message, stderr: "" })).toBe(true);
  });

  it("the bound transport wrapper still emits the phrase the classifier matches (read-only grep)", () => {
    const src = readFileSync(WRAPPER, "utf8");
    expect(src).toMatch(/reject "repo does not exist \(provision it first\): '\$path'"/);
    expect(src).toMatch(/echo "remote: git-data transport: \$1" >&2/);
  });
});

describe("concurrent cold-dispatch serialization (#14085)", () => {
  it("serializes simultaneous ensureWorkspaceRepoCloned calls so fetchFromGitData never races on .git/shallow and Caller 2 blocks mid-overlay", async () => {
    buildBase();
    const storeTip = replicate(true);
    const c2 = advanceOrigin();
    mkdirSync(ws, { recursive: true });

    let graftCalls = 0;
    let fetchCalls = 0;
    const events: string[] = [];

    let enterFetch!: () => void;
    let releaseFetch!: () => void;
    const inFetch = new Promise<void>((r) => {
      enterFetch = r;
    });
    const fetchGate = new Promise<void>((r) => {
      releaseFetch = r;
    });

    __setGraftForTests(async (workspacePath) => {
      graftCalls++;
      events.push(`graft-${graftCalls}-start`);
      const tmpClone = join(workspacePath, `.test-graft-${graftCalls}-${Date.now()}`);
      await execFileAsync("git", ["clone", "-q", "--depth", "1", `file://${origin}`, tmpClone], {
        cwd: root,
        env: gitFixtureEnv(root),
      });
      if (!isValidGitWorkTree(workspacePath)) {
        const entries = await readdir(tmpClone);
        for (const entry of entries) {
          if (entry === ".git") continue;
          await cp(join(tmpClone, entry), join(workspacePath, entry), { recursive: true, force: true });
        }
        if (!isValidGitWorkTree(workspacePath)) {
          await rename(join(tmpClone, ".git"), join(workspacePath, ".git"));
        }
      }
      await rm(tmpClone, { recursive: true, force: true });
      events.push(`graft-${graftCalls}-end`);
    });

    H.fetchImpl = async ({ workspacePath }) => {
      fetchCalls++;
      events.push(`fetch-${fetchCalls}-start`);
      // Pause Caller 1 AFTER graftFn has already landed `.git` on disk, so Caller 2
      // would short-circuit on an unlocked `isValidGitWorkTree` fast path if the lock were missing.
      enterFetch();
      await fetchGate;
      const fetch = gitDataFetchRefspecs(H.WT);
      await execFileAsync(
        "git",
        [
          "fetch",
          "-q",
          "--update-shallow",
          `file://${store}`,
          fetch.heads,
          fetch.negativeRescue,
          fetch.tags,
        ],
        { cwd: workspacePath, env: gitFixtureEnv(root) },
      );
      events.push(`fetch-${fetchCalls}-end`);
    };

    const p1 = ensureWorkspaceRepoCloned({
      userId: USER,
      workspacePath: ws,
      installationId: 1,
      repoUrl: REPO,
    }).then((res) => {
      events.push("caller1-resolved");
      return res;
    });

    // Wait deterministically until Caller 1 has landed `.git` and entered fetchFromGitData.
    await inFetch;
    expect(isValidGitWorkTree(ws)).toBe(true);

    // Now launch Caller 2 while Caller 1 is still mid-overlay (no fixed sleeps).
    let caller2Settled = false;
    const p2 = ensureWorkspaceRepoCloned({
      userId: USER,
      workspacePath: ws,
      installationId: 1,
      repoUrl: REPO,
    }).then((res) => {
      caller2Settled = true;
      events.push("caller2-resolved");
      return res;
    });

    await Promise.resolve();
    await Promise.resolve();
    expect(caller2Settled).toBe(false);

    releaseFetch();
    const [r1, r2] = await Promise.all([p1, p2]);
    expect(r1).toBe("ok");
    expect(r2).toBe("ok");
    expect(graftCalls).toBe(1);
    expect(fetchCalls).toBe(1);
    expect(H.reportSilentFallback).not.toHaveBeenCalled();
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(c2);
    expect(git(ws, ["rev-parse", `refs/heads/soleur-store-tip-${storeTip.slice(0, 12)}`])).toBe(storeTip);
    // Ordering witness: Caller 2 must NOT resolve until Caller 1's fetch+overlay has completed.
    expect(events.indexOf("fetch-1-end")).toBeGreaterThan(-1);
    expect(events.indexOf("caller2-resolved")).toBeGreaterThan(events.indexOf("fetch-1-end"));
  });

  it("releases the workspace lock if Caller 1 fails in graftFn so queued Caller 2 retries cleanly and succeeds", async () => {
    buildBase();
    const storeTip = replicate(true);
    await mkdir(ws, { recursive: true });

    let graftAttempt = 0;
    const events: string[] = [];
    let enterGraft1!: () => void;
    let releaseGraft1!: () => void;
    const inGraft1 = new Promise<void>((r) => {
      enterGraft1 = r;
    });
    const graft1Gate = new Promise<void>((r) => {
      releaseGraft1 = r;
    });

    __setGraftForTests(async (workspacePath) => {
      graftAttempt++;
      events.push(`graft-${graftAttempt}-start`);
      if (graftAttempt === 1) {
        enterGraft1();
        await graft1Gate;
        events.push("graft-1-throw");
        throw new Error("transient network error on attempt 1");
      }
      const tmpClone = join(workspacePath, `.test-graft-${graftAttempt}`);
      await execFileAsync("git", ["clone", "-q", "--depth", "1", `file://${origin}`, tmpClone], {
        cwd: root,
        env: gitFixtureEnv(root),
      });
      const entries = await readdir(tmpClone);
      for (const entry of entries) {
        if (entry === ".git") continue;
        await cp(join(tmpClone, entry), join(workspacePath, entry), { recursive: true, force: true });
      }
      await rename(join(tmpClone, ".git"), join(workspacePath, ".git"));
      await rm(tmpClone, { recursive: true, force: true });
      events.push("graft-2-end");
    });

    H.fetchImpl = async ({ workspacePath }) => {
      const fetch = gitDataFetchRefspecs(H.WT);
      await execFileAsync(
        "git",
        ["fetch", "-q", "--update-shallow", `file://${store}`, fetch.heads, fetch.negativeRescue, fetch.tags],
        { cwd: workspacePath, env: gitFixtureEnv(root) },
      );
    };

    const p1 = ensureWorkspaceRepoCloned({ userId: USER, workspacePath: ws, installationId: 1, repoUrl: REPO });
    await inGraft1;
    const p2 = ensureWorkspaceRepoCloned({ userId: USER, workspacePath: ws, installationId: 1, repoUrl: REPO });
    await Promise.resolve();
    expect(events).toEqual(["graft-1-start"]);

    releaseGraft1();
    const [r1, r2] = await Promise.all([p1, p2]);

    expect(r1).toBe("failed");
    expect(r2).toBe("ok");
    expect(graftAttempt).toBe(2);
    expect(events).toEqual(["graft-1-start", "graft-1-throw", "graft-2-start", "graft-2-end"]);
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(storeTip);
  });
});
