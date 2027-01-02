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
//     store). The overlay's own local git ops (`realLocalGit`) run unmocked. S6b chains the production
//     session-end `replicateToGitData` after the set-aside (CTO F6), with only its transport, provision dial and
//     membership RPC replaced.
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
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { cp, mkdir, readdir, rename, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { buildOriginAndStore, fixtureStorePushRefspecs, realGit } from "./helpers/git-data-real-git-fixture";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { isValidGitWorkTree } from "@/server/git-worktree-validity";

const execFileAsync = promisify(execFile);

const H = vi.hoisted(() => ({
  WT: "55555555-5555-4555-8555-555555555555",
  fetchImpl: (async (_a: { workspacePath: string }) => true) as (a: {
    workspacePath: string;
  }) => Promise<boolean>,
  logInfo: vi.fn(),
  logWarn: vi.fn(),
  reportSilentFallback: vi.fn(),
  // (CTO F6) set only by the chained session-end row: the replication's transport and provision dial (and, while set,
  // the membership RPC answers "member")
  sessionEnd: null as null | {
    transport: (...a: unknown[]) => unknown;
    provision: (...a: unknown[]) => unknown;
  },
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
// The membership RPC answers "member" for the chained session-end row (F6) only.
vi.mock("@/lib/supabase/tenant", async (importOriginal) => {
  const orig = await importOriginal<typeof import("@/lib/supabase/tenant")>();
  return {
    ...orig,
    getFreshTenantClient: (...a: Parameters<typeof orig.getFreshTenantClient>) =>
      H.sessionEnd
        ? Promise.resolve({ rpc: async () => ({ data: true, error: null }) } as unknown as Awaited<
            ReturnType<typeof orig.getFreshTenantClient>
          >)
        : orig.getFreshTenantClient(...a),
  };
});
// The real transport everywhere except the chained session-end row (F6), which runs the production push argv by real
// git against the fixture store (test/helpers/git-data-local-transport.ts).
vi.mock("@/server/git-auth", async (importOriginal) => {
  const orig = await importOriginal<typeof import("@/server/git-auth")>();
  return {
    ...orig,
    gitWithPrivateKeyAuth: (...a: Parameters<typeof orig.gitWithPrivateKeyAuth>) =>
      H.sessionEnd ? H.sessionEnd.transport(...a) : orig.gitWithPrivateKeyAuth(...a),
    sshWithPrivateKeyAuth: (...a: Parameters<typeof orig.sshWithPrivateKeyAuth>) =>
      H.sessionEnd ? H.sessionEnd.provision(...a) : orig.sshWithPrivateKeyAuth(...a),
  };
});
vi.mock("@/server/worktree-write-lease", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/worktree-write-lease")>()),
  resolveWorktreeId: () => H.WT,
}));
vi.mock("@/server/worktree-config-seed", () => ({ seedWorktreeConfig: vi.fn() }));

import {
  ensureWorkspaceRepoCloned,
  __setGraftForTests,
  __setLocalGitForTests,
  __setOverlayDeepenForTests,
  GIT_DATA_OVERLAY_DEEPEN_COMMITS,
} from "@/server/ensure-workspace-repo";
import { isFirstSessionStoreMiss } from "@/server/git-data-rescue";
import { runWorkspaceLocalGit } from "@/server/workspace-local-git";
import { gitWithPrivateKeyAuth } from "@/server/git-auth";
import { hasGitDataMarker } from "@/server/git-data-markers";
import { GitDataAuthorizationError } from "@/server/git-data-client";
import { GitDataHostKeyPinError } from "@/server/git-data-pin-fault";
import { gitDataFetchRefspecs } from "@/server/git-data-client";
import {
  gitDataLeasedPushArgv,
  gitDataRescuePushArgv,
  replicateToGitData,
  type GitDataPushRef,
} from "@/server/git-data-replication";
import { runGitDataLocal, type GitDataTransportOpts } from "./helpers/git-data-local-transport";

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

// The store namespace mapping (the fixture helper's): a local head `b` lands on the store ref the `heads` mapping's
// destination names.
const PUSH = fixtureStorePushRefspecs(H.WT);
const storeHead = (b: string) => PUSH.heads.slice(PUSH.heads.indexOf(":") + 1).replaceAll("*", () => b);

/**
 * One store ref of a session-end push, as production's pre-push check plans it (git-data-replication.ts, review D2):
 * the local sha, the store ref, and (step 2 only) the sha the check's listing saw ("" = the store had none). The two
 * steps push with production's own argv builders: step 1 `gitDataRescuePushArgv` (the new rescue heads alone,
 * `--atomic`, NON-force), step 2 `gitDataLeasedPushArgv` (per-ref `--force-with-lease`, no `--force`, no `--atomic`).
 */
type PushRef = GitDataPushRef;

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
  git(user, gitDataLeasedPushArgv(`file://${store}`, [{ sha: tip, storeRef: storeHead("main"), expect: "" }]));
  return tip;
}

function advanceOrigin(): string {
  return commit(origin, "c.txt", "origin moved on\n");
}

/** The deepen production runs (`fetch --deepen=<n> --no-tags origin`), by real git against the fixture origin. */
function useRealDeepen(_n: number) {
  return {
    fn: async (workspacePath: string, _installationId: number, commits: number) => {
      git(workspacePath, ["fetch", "-q", `--deepen=${commits}`, "--no-tags", "origin"]);
    },
  };
}
const rescueRefs = () => git(ws, ["for-each-ref", "refs/heads/soleur-store-tip-*"]);
const overlayMarkerHeld = () => hasGitDataMarker("overlay-pending", WS_ID, H.WT);
/** The availability pages sent, by op. */
const pageOps = () =>
  H.reportSilentFallback.mock.calls
    .map((c) => c[1] as { feature?: string; op?: string; tags?: Record<string, string> })
    .filter((o) => o.feature === "git-data-availability")
    .map((o) => [o.op, o.tags?.phase]);

let headAfterGraft = "";
async function drive(inClone: (workspacePath: string) => void = () => {}) {
  __setGraftForTests(async (workspacePath) => {
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, workspacePath]);
    inClone(workspacePath);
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
    return true;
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
  // (CTO R7) the overlay's bounded deepen, over the fixture origin the graft cloned from (production: the authed origin)
  __setOverlayDeepenForTests(useRealDeepen(GIT_DATA_OVERLAY_DEEPEN_COMMITS).fn, GIT_DATA_OVERLAY_DEEPEN_COMMITS);
});
afterEach(() => {
  H.sessionEnd = null;
  __setOverlayDeepenForTests(null);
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

  it("S1b a tag named like the branch does not hide the saved work (#15006, C5)", async () => {
    buildBase();
    const storeTip = replicate(true);
    await drive((clone) => {
      git(clone, ["tag", "main"]);
      // the reason: git's short form is no longer the branch's name
      expect(git(clone, ["rev-parse", "--abbrev-ref", "HEAD"])).toBe("heads/main");
    });
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(storeTip);
    expect(overlayMarkerHeld()).toBe(false);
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
    // one warn with the op token, no fallback to Sentry beyond the set-aside page (review B3), no identifiers in any
    // log line
    expect(H.logWarn).toHaveBeenCalledTimes(1);
    expect(H.logWarn.mock.calls[0][0]).toEqual({ op: "git-data-overlay-not-descendant" });
    expect(H.reportSilentFallback.mock.calls.map((c) => (c[1] as { op?: string }).op)).toEqual(["git-data-store-tip-rescued"]);
    expect(overlayMarkerHeld()).toBe(true);
    const logged = JSON.stringify([H.logInfo.mock.calls, H.logWarn.mock.calls]);
    expect(logged).not.toContain(USER);
    expect(logged).not.toContain(WS_ID);
    expect(logged).not.toContain(storeTip.slice(0, 12));
  });

  // CTO R7: the store is only behind the clone (the user's GitHub branch moved on). The bounded deepen lets the clone see
  // that the store tip is an ancestor of HEAD: nothing is set aside, no warn, no page, and the card clears.
  it("S3 store BEHIND the clone within N commits: the deepened clone proves it → kept as cloned, no rescue, no warn, no page, marker cleared", async () => {
    buildBase();
    replicate(false); // store tip == C1, which is C2's parent
    const c2 = advanceOrigin();
    const out = await drive();

    expect(out).toBe("ok");
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(c2);
    expect(git(ws, ["status", "--porcelain"])).toBe("");
    expect(rescueRefs()).toBe("");
    expect(H.logWarn).not.toHaveBeenCalled();
    expect(H.logInfo).toHaveBeenCalledWith(
      { action: "git-data-overlay-store-behind", deepen: GIT_DATA_OVERLAY_DEEPEN_COMMITS },
      expect.any(String),
    );
    expect(H.reportSilentFallback).not.toHaveBeenCalled();
    expect(overlayMarkerHeld()).toBe(false);
  });

  it("S3b store behind by MORE than N commits: the deepen cannot reach it → set aside, one page, marker kept", async () => {
    const c1 = buildBase();
    replicate(false); // store tip == C1
    advanceOrigin();
    const c3 = commit(origin, "d.txt", "origin moved on again\n"); // C1 <- C2 <- C3
    __setOverlayDeepenForTests(useRealDeepen(1).fn, 1); // the clone sees C3 and C2 only
    const out = await drive();

    expect(out).toBe("ok");
    expect(git(ws, ["rev-parse", "HEAD"])).toBe(c3);
    expect(git(ws, ["rev-parse", `refs/heads/soleur-store-tip-${c1.slice(0, 12)}`])).toBe(c1);
    expect(H.logWarn.mock.calls.map((c) => (c[0] as { op?: string }).op)).toEqual(["git-data-overlay-not-descendant"]);
    expect(pageOps()).toEqual([["git-data-store-tip-rescued", "session_start"]]);
    expect(overlayMarkerHeld()).toBe(true);
  });

  it("S5 the deepen rejects: path-free warn, then set aside as before (one page, marker kept), result ok", async () => {
    const c1 = buildBase();
    replicate(false);
    advanceOrigin();
    __setOverlayDeepenForTests(async () => {
      throw Object.assign(new Error(`Command failed: git fetch --deepen=200 origin (${ws}) ${WS_ID}`), { code: 128 });
    });
    const out = await drive();

    expect(out).toBe("ok");
    expect(git(ws, ["rev-parse", `refs/heads/soleur-store-tip-${c1.slice(0, 12)}`])).toBe(c1);
    expect(H.logWarn.mock.calls.map((c) => c[0])).toEqual([
      { op: "git-data-overlay-deepen-failed", errName: "Error", exitStatus: 128 },
      { op: "git-data-overlay-not-descendant" },
    ]);
    expect(JSON.stringify(H.logWarn.mock.calls)).not.toContain(WS_ID);
    expect(pageOps()).toEqual([["git-data-store-tip-rescued", "session_start"]]);
    // the deepen failure is not a level-50 overlay failure
    expect(H.reportSilentFallback.mock.calls.some((c) => (c[1] as { op?: string }).op === "git-data-overlay")).toBe(false);
    expect(overlayMarkerHeld()).toBe(true);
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
    pushStep([{ sha: storeTip, storeRef: rescueHead }], gitDataRescuePushArgv);
    // after step 1 alone: the old tip is held by main AND the rescue head
    expect(git(store, ["rev-parse", rescueHead])).toBe(storeTip);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(storeTip);
    const localMain = git(ws, ["rev-parse", "refs/heads/main"]);
    pushStep([{ sha: localMain, storeRef: storeHead("main"), expect: listedMain }], gitDataLeasedPushArgv);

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

  // CTO F6: the chain S2 then the first session-end save. The session-start set-aside already kept the store tip on a
  // local rescue branch and paged; the session-end check finds the same store main diverged, and its rescue is that
  // same branch, so it is not counted again: one set-aside page in all, and this save clears overlay-pending.
  it("S6b set aside at session start, then the session-end save (production replicateToGitData): one set-aside page, overlay-pending cleared", async () => {
    buildBase();
    const storeTip = replicate(true);
    advanceOrigin();
    await drive();
    const rescue = `soleur-store-tip-${storeTip.slice(0, 12)}`;
    expect(git(ws, ["rev-parse", `refs/heads/${rescue}`])).toBe(storeTip);
    expect(overlayMarkerHeld()).toBe(true);

    // The session-end save: production replicateToGitData; only the transport (real git against the fixture store,
    // routed to `<stores>/<workspace id>.git`), the provision dial and the membership RPC are replaced.
    git(store, ["config", "receive.advertisePushOptions", "true"]);
    mkdirSync(join(root, "stores"));
    symlinkSync(store, join(root, "stores", `${WS_ID}.git`));
    vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
    vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
    vi.stubEnv("GIT_DATA_SSH_HOST_KEY", makeEd25519Pin());
    H.sessionEnd = {
      provision: async () => Buffer.from(""),
      transport: async (...a: unknown[]) => {
        const [args, , , opts] = a as [string[], string, string, GitDataTransportOpts];
        return runGitDataLocal(args, {
          exec: execFileSync,
          transportOpts: opts,
          storesRoot: join(root, "stores"),
          fixtureRoot: root,
          gitFixtureEnv,
        });
      },
    };
    await expect(
      replicateToGitData({ workspacePath: ws, workspaceId: WS_ID, worktreeId: H.WT, leaseGeneration: 1, userId: USER }),
    ).resolves.toEqual({ status: "replicated" });

    // exactly one set-aside page across both phases (plan.rescued === 0 at session end)
    expect(pageOps().filter(([op]) => op === "git-data-store-tip-rescued")).toEqual([
      ["git-data-store-tip-rescued", "session_start"],
    ]);
    expect(git(store, ["rev-parse", storeHead(rescue)])).toBe(storeTip);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(git(ws, ["rev-parse", "refs/heads/main"]));
    expect(overlayMarkerHeld()).toBe(false);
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
    fetchBehaviour:
      | "store"
      | "store-rescue-heads-incomplete"
      | "throw-offline"
      | "throw-first-miss"
      | "throw-not-member" | "throw-indeterminate"
      | "throw-pin-fault",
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
      if (fetchBehaviour === "throw-not-member") throw new GitDataAuthorizationError("fetch", "not-member", "denied");
      if (fetchBehaviour === "throw-indeterminate") throw new GitDataAuthorizationError("fetch", "indeterminate", "denied");
      if (fetchBehaviour === "throw-pin-fault") throw new GitDataHostKeyPinError("pin_absent", { storeEnabled: true });
      const fetch = gitDataFetchRefspecs(H.WT);
      git(workspacePath, ["fetch", "-q", "--update-shallow", `file://${store}`, fetch.heads, fetch.negativeRescue, fetch.tags]);
      // fetchFromGitData's answer: false when its rescue-heads fetch failed or was over the cap (it paged already)
      return fetchBehaviour !== "store-rescue-heads-incomplete";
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

  // Review B3 (user-impact): the latest saved work sits on a rescue branch, off the checked-out branch, so the tree is
  // stale for the user: the card stays (cleared by the next clean session-end save, as after a pre-push rescue) and
  // the set-aside page is sent, so the card's "We've been alerted" holds and the runbook's set-aside lookup sees it.
  it("M2 an overlay that RESCUED a non-descendant store tip KEEPS the marker and sends the set-aside page", async () => {
    buildBase();
    replicate(true);
    advanceOrigin();
    await expect(driveWith("store")).resolves.toBe("ok");
    expect(overlayMarker()).toBe(true);
    expect(pages()).toEqual([["git-data-store-tip-rescued", undefined, "session_start"]]);
  });

  // Review F2 (structural): the store's rescue heads did not land locally (fetch failed or over the cap), so set-aside
  // work is not visible here. fetchFromGitData already paged; the marker stays.
  it("M7 a clean overlay whose rescue-heads fetch did not complete KEEPS the marker (no second page here)", async () => {
    buildBase();
    replicate(true);
    await expect(driveWith("store-rescue-heads-incomplete")).resolves.toBe("ok");
    expect(overlayMarker()).toBe(true);
    expect(pages()).toEqual([]);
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

  // #15006 (V8), which amends review D4: a check that did not answer cannot prove that there is no saved history, so the card
  // shows, and it says "We've been alerted".
  it("M5 a membership check that did not answer KEEPS the marker and pages once", async () => {
    buildBase();
    await expect(driveWith("throw-indeterminate")).resolves.toBe("ok");
    expect(seenBeforeFetch).toBe(true);
    expect(overlayMarker()).toBe(true);
    expect(pages()).toEqual([["git-data-unavailable", "other", "session_start"]]);
  });

  it("M9 git gave no answer to `is there saved work for this branch`: the card stays, one page, and no reset (#15006)", async () => {
    buildBase();
    replicate(true);
    const asked: string[][] = [];
    __setLocalGitForTests(async (args) => {
      asked.push(args);
      if (args[0] === "symbolic-ref") return { stdout: "refs/heads/main\n" };
      throw Object.assign(new Error("git did not answer in time"), { killed: true, signal: "SIGKILL" });
    });
    try {
      await expect(driveWith("store")).resolves.toBe("ok");
    } finally {
      __setLocalGitForTests(async (args, cwd) => ({ stdout: (await runWorkspaceLocalGit(args, { cwd, timeout: 30_000 })).toString() }));
    }
    expect(asked.map((args) => args[0])).toEqual(["symbolic-ref", "show-ref"]);
    expect(overlayMarker()).toBe(true);
    expect(pages()).toEqual([["git-data-unavailable", "other", "session_start"]]);
  });

  it("M8 a confirmed non-member has no saved work to load: no card and no page (#15006, V8)", async () => {
    buildBase();
    await expect(driveWith("throw-not-member")).resolves.toBe("ok");
    expect(seenBeforeFetch).toBe(true);
    expect(overlayMarker()).toBe(false);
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
      return true; // every store rescue head landed (fetchFromGitData returns boolean since #13891)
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
    // Exactly one page: the winner set the store tip aside (#13891 review B3); the queued caller adds none.
    expect(H.reportSilentFallback.mock.calls.map((c) => (c[1] as { op?: string }).op)).toEqual(["git-data-store-tip-rescued"]);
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
      return true;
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
