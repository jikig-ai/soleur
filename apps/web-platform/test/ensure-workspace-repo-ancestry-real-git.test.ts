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
import { execFileSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

const H = vi.hoisted(() => ({
  WT: "55555555-5555-4555-8555-555555555555",
  fetchImpl: (async (_a: { workspacePath: string }) => {}) as (a: {
    workspacePath: string;
  }) => Promise<void>,
  logInfo: vi.fn(),
  logWarn: vi.fn(),
  reportSilentFallback: vi.fn(),
}));

vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: H.reportSilentFallback,
}));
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
  __setGraftForTests,
} from "@/server/ensure-workspace-repo";
import { isFirstSessionStoreMiss } from "@/server/git-data-rescue";
import { gitWithPrivateKeyAuth } from "@/server/git-auth";
import { hasGitDataMarker } from "@/server/git-data-markers";
import { GitDataAuthorizationError } from "@/server/git-data-client";
import { GitDataHostKeyPinError } from "@/server/git-data-pin-fault";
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

// The shared real-git fixture (test/helpers/git-data-real-git-fixture.ts), also used by the session-end pre-push suite.
const fx = realGit({ exec: execFileSync, gitFixtureEnv, root: () => root });
const { git, commit } = fx;

// The production namespace mapping (git-data-replication.ts), not a private copy: a local head `b` lands on the store
// ref the `heads` mapping's destination names.
const PUSH = gitDataPushRefspecs(H.WT);
const storeHead = (b: string) => PUSH.heads.slice(PUSH.heads.indexOf(":") + 1).replace("*", b);

/**
 * One store ref of a session-end push, as production's pre-push check plans it (git-data-replication.ts, review D2):
 * the local sha, the store ref, and (step 2 only) the sha the check's listing saw ("" = the store had none).
 */
type PushRef = { sha: string; storeRef: string; expect?: string };
/** Production's step 1: the new rescue heads alone, `--atomic`, NON-force, one explicit `<sha>:<store ref>` each. */
const step1Argv = (target: string, refs: PushRef[]) => [
  "push",
  "-q",
  "--atomic",
  target,
  ...refs.map((r) => `${r.sha}:${r.storeRef}`),
];
/** Production's step 2: per-ref `--force-with-lease=<store ref>:<listed sha>`, no `--force`, no `+`, no `--atomic`. */
const step2Argv = (target: string, refs: PushRef[]) => [
  "push",
  "-q",
  ...refs.map((r) => `--force-with-lease=${r.storeRef}:${r.expect ?? ""}`),
  target,
  ...refs.map((r) => `${r.sha}:${r.storeRef}`),
];

/** origin (main: C0 <- C1), an EMPTY shallow-accepting bare store. Returns C1. */
function buildBase(): string {
  root = mkdtempSync(join(tmpdir(), "ancestry-real-git-"));
  origin = join(root, "origin");
  store = join(root, "store.git");
  ws = join(root, "workspaces", WS_ID);
  mkdirSync(join(root, "workspaces"));
  return buildOriginAndStore(fx, { root, origin, store });
}

/**
 * A user clone (depth 1 at the origin tip) that replicates `main` into the EMPTY store, like a first session end:
 * production's step 2 with an absent-expected lease (`<store ref>:`), since the store had no such ref.
 */
function replicate(extraLocalCommit: boolean): string {
  const user = join(root, "user");
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, user]);
  const tip = extraLocalCommit ? commit(user, "b.txt", "user work\n") : git(user, ["rev-parse", "HEAD"]);
  git(user, step2Argv(`file://${store}`, [{ sha: tip, storeRef: storeHead("main"), expect: "" }]));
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

let markerRootDir = "";
beforeEach(() => {
  vi.clearAllMocks();
  headAfterGraft = "";
  // (#13891) the overlay writes a host-only marker: a writable marker root keeps marker I/O off the fallback stream
  markerRootDir = mkdtempSync(join(tmpdir(), "ancestry-markers-"));
  vi.stubEnv("WORKTREE_ROOT", markerRootDir);
});
afterEach(() => {
  vi.unstubAllEnvs();
  if (root) rmSync(root, { recursive: true, force: true });
  root = "";
  rmSync(markerRootDir, { recursive: true, force: true });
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

    // The session-end replication, in production's two steps (git-data-replication.ts, F12/F20, review D2),
    // each ref an explicit `<sha>:<store ref>` from the pre-push check's listing: step 1 pushes the new
    // rescue head alone (`--atomic`, non-force), step 2 pushes each differing head and tag per-ref under
    // `--force-with-lease=<store ref>:<listed sha>` (no --force, no --atomic). A first push from a shallow
    // clone can hit git's `remote failure` / `failed to report status` (seen here against a file:// store,
    // cause not established); production lists the store again and resends ONCE only the refs not yet at
    // their new sha, and so does this row. The point of rescue-first is asserted below: once step 1 has
    // landed, the old store tip is already held by a rescue head BEFORE step 2 moves `main`.
    const target = `file://${store}`;
    const listed = (ref: string) => git(ws, ["ls-remote", target, ref]).split("\t")[0];
    const pushStep = (refs: PushRef[], build: (t: string, refs: PushRef[]) => string[]) => {
      try {
        git(ws, build(target, refs));
        return;
      } catch (err) {
        const text = String((err as { stderr?: unknown }).stderr ?? "") +
          String((err as { message?: unknown }).message ?? "");
        if (!/remote failure|failed to report status/.test(text)) throw err;
      }
      const remaining = refs.filter((r) => listed(r.storeRef) !== r.sha);
      if (remaining.length > 0) git(ws, build(target, remaining));
    };
    // the check's listing, taken before either step: what step 2's lease compares against
    const listedMain = listed(storeHead("main"));
    expect(listedMain).toBe(storeTip);
    pushStep([{ sha: storeTip, storeRef: rescueHead }], step1Argv);
    // after step 1 alone: the old tip is held by main AND the rescue head
    expect(git(store, ["rev-parse", rescueHead])).toBe(storeTip);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(storeTip);
    const localMain = git(ws, ["rev-parse", "refs/heads/main"]);
    pushStep([{ sha: localMain, storeRef: storeHead("main"), expect: listedMain }], step2Argv);

    // main was compare-and-swapped onto the clone line (the lease held: nothing moved it since the listing) ...
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(localMain);
    expect(git(store, ["rev-parse", storeHead("main")])).not.toBe(storeTip);
    // ... the local rescue branch is kept after the push (review D3: the next session's agent still sees it) ...
    expect(git(ws, ["rev-parse", `refs/heads/soleur-store-tip-${storeTip.slice(0, 12)}`])).toBe(storeTip);
    // ... and the old store tip is still reachable, as a head, so gc cannot reap it
    expect(git(store, ["rev-parse", rescueHead])).toBe(storeTip);
    expect(git(store, ["for-each-ref", "--contains", storeTip, "--format=%(refname)"])).toBe(rescueHead);
    expect(git(store, ["cat-file", "-t", storeTip])).toBe("commit");
  });
});

describe("overlay-pending marker (#13891, CTO V1): written BEFORE the fetch, kept only when the overlay failed", () => {
  const overlayMarker = () => hasGitDataMarker("overlay-pending", WS_ID, H.WT);
  let seenBeforeFetch: boolean | null = null;
  /** (#13891, V4) The availability pages sent: [op, reason, phase]. */
  const pages = () =>
    H.reportSilentFallback.mock.calls
      .map((c) => c[1] as { feature?: string; op?: string; tags?: Record<string, string> })
      .filter((o) => o.feature === "git-data-availability")
      .map((o) => [o.op, o.tags?.reason, o.tags?.phase]);
  async function driveWith(
    fetchBehaviour: "store" | "throw-offline" | "throw-first-miss" | "throw-authz" | "throw-pin-fault",
  ) {
    seenBeforeFetch = null;
    __setGraftForTests(async (workspacePath) => {
      git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, workspacePath]);
    });
    H.fetchImpl = async ({ workspacePath }) => {
      seenBeforeFetch = overlayMarker();
      if (fetchBehaviour === "throw-offline") {
        throw Object.assign(new Error("Command failed: git fetch"), {
          code: 128,
          stderr:
            "remote: git-data transport: git-data store is not mounted at /mnt/git-data — refusing transport on an " +
            "unmounted store (fail-closed)\nfatal: Could not read from remote repository.\n",
        });
      }
      if (fetchBehaviour === "throw-first-miss") {
        throw Object.assign(new Error("Command failed: git fetch"), {
          code: 128,
          stderr: "remote: git-data transport: repo does not exist (provision it first): '/mnt/git-data/repositories/x.git'\n",
        });
      }
      if (fetchBehaviour === "throw-authz") throw new GitDataAuthorizationError("fetch", "not-member", "denied");
      if (fetchBehaviour === "throw-pin-fault") throw new GitDataHostKeyPinError("pin_absent", { storeEnabled: true });
      const fetch = gitDataFetchRefspecs(H.WT);
      git(workspacePath, ["fetch", "-q", "--update-shallow", `file://${store}`, fetch.heads, fetch.negativeRescue, fetch.tags]);
    };
    return ensureWorkspaceRepoCloned({ userId: USER, workspacePath: ws, installationId: 1, repoUrl: REPO });
  }
  it("M1 a clean overlay (store tip adopted) clears the marker it wrote before the fetch", async () => {
    buildBase();
    replicate(true);
    await expect(driveWith("store")).resolves.toBe("ok");
    expect(seenBeforeFetch).toBe(true);
    expect(overlayMarker()).toBe(false);
    expect(pages()).toEqual([]);
  });

  it("M2 a clean overlay that RESCUED a non-descendant store tip also clears it", async () => {
    buildBase();
    replicate(true);
    advanceOrigin();
    await expect(driveWith("store")).resolves.toBe("ok");
    expect(overlayMarker()).toBe(false);
  });

  it("M3 an empty store (ref absent) and the first-session miss clear it", async () => {
    buildBase();
    await expect(driveWith("store")).resolves.toBe("ok");
    expect(overlayMarker()).toBe(false);
    rmSync(ws, { recursive: true, force: true });
    await expect(driveWith("throw-first-miss")).resolves.toBe("ok");
    expect(overlayMarker()).toBe(false);
    expect(pages()).toEqual([]);
  });

  it("M4 a store that cannot be reached KEEPS the marker; the GitHub clone still stands (fail-soft)", async () => {
    buildBase();
    await expect(driveWith("throw-offline")).resolves.toBe("ok");
    expect(seenBeforeFetch).toBe(true);
    expect(overlayMarker()).toBe(true);
    expect(existsSync(join(ws, ".git"))).toBe(true);
    // (V4) the retained marker paged once, reason from the wrapper's own refusal line
    expect(pages()).toEqual([["git-data-unavailable", "store_offline", "session_start"]]);
  });

  it("M6 a pin fault KEEPS the marker but sends no availability page (git_data_host_key_pin_fault already pages)", async () => {
    buildBase();
    await expect(driveWith("throw-pin-fault")).resolves.toBe("ok");
    expect(overlayMarker()).toBe(true);
    expect(pages()).toEqual([]);
  });

  // Review D4: authorizeGitDataAccess refuses on an INDETERMINATE membership check too, so a refusal cannot prove
  // there is no saved history: the tree may be stale and the card must show. Not paged (git-data-authz reports it).
  it("M5 an authorization refusal (incl. an indeterminate check) KEEPS the marker and sends no availability page", async () => {
    buildBase();
    await expect(driveWith("throw-authz")).resolves.toBe("ok");
    expect(seenBeforeFetch).toBe(true);
    expect(overlayMarker()).toBe(true);
    expect(pages()).toEqual([]);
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
