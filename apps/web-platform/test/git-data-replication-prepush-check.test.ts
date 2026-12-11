// The unconditional pre-push store check of replicateToGitData (#13891, CTO V2/V3, CPO C1/C10; Guard 3).
//
// Property: the main `--force` push never runs unless every store head and tag in the user's namespace
// that has a same-name local ref is an ancestor of (or equal to) the local ref, or is held by a
// `soleur-store-tip-<sha12>` rescue head pushed in step 1. Whether or not any marker exists.
//
// Real git on real SHALLOW repositories: the store accepts shallow updates (receive.shallowUpdate) and the
// workspace is a `--depth 1` clone, like production. Only the authenticated transport is replaced: every
// `gitWithPrivateKeyAuth` call (ls-remote, fetch, push) runs the production argv through real git against
// a local bare store (test/helpers/git-data-local-transport.ts; pushes go through the draining
// receive-pack that keeps the pipe open the way ssh does). The provision dial and the membership RPC are
// stubbed. Assertions read the bare store with `git for-each-ref`, never the fake.
//
// Fixtures are synthesized (cq-test-fixtures-synthesized-only).

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { runGitDataLocal } from "./helpers/git-data-local-transport";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

const H = vi.hoisted(() => ({
  transport: vi.fn(),
  provision: vi.fn(),
  report: vi.fn(),
  rpc: vi.fn(),
  execFileSync: vi.fn(),
}));

vi.mock("../server/git-auth", () => ({
  gitWithPrivateKeyAuth: (...a: unknown[]) => H.transport(...a),
  sshWithPrivateKeyAuth: (...a: unknown[]) => H.provision(...a),
}));
vi.mock("../server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/observability")>()),
  reportSilentFallback: (...a: unknown[]) => H.report(...a),
}));
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ rpc: H.rpc })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));
vi.mock("child_process", async (importOriginal) => ({
  ...(await importOriginal<typeof import("child_process")>()),
  execFileSync: (...a: unknown[]) => H.execFileSync(...a),
}));

import { GitDataPrePushCheckError, gitDataPushRefspecs, replicateToGitData } from "../server/git-data-replication";
import { hasGitDataMarker, writeGitDataMarker } from "../server/git-data-markers";

const WS = "11111111-1111-4111-8111-111111111111";
const WT = "55555555-5555-4555-8555-555555555555";
const USER = WT; // resolveWorktreeId(userId) === userId
const PIN = makeEd25519Pin();

let root = "";
let origin = "";
let store = "";
let ws = "";
let realExec: typeof import("node:child_process").execFileSync;
/** Every transport call, in order: the verb and the refspecs/patterns it carried. */
let calls: string[][] = [];

const git = (cwd: string, args: string[]): string =>
  realExec("git", args, { cwd, env: gitFixtureEnv(root), encoding: "utf8", stdio: "pipe" }).trim();
const storeHead = (b: string) => `refs/soleur/worktrees/${WT}/heads/${b}`;
const storeTag = (t: string) => `refs/soleur/worktrees/${WT}/tags/${t}`;
const rescueName = (sha: string) => `soleur-store-tip-${sha.slice(0, 12)}`;

function commit(dir: string, file: string, body: string): string {
  fs.writeFileSync(path.join(dir, file), body);
  git(dir, ["add", "--", file]);
  git(dir, ["commit", "-q", "-m", `add ${file}`]);
  return git(dir, ["rev-parse", "HEAD"]);
}

/** origin main: C0 <- C1; an empty shallow-accepting bare store; the workspace is a depth-1 clone at C1. */
function build(): string {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "prepush-check-"));
  origin = path.join(root, "origin");
  fs.mkdirSync(origin);
  fs.mkdirSync(path.join(root, "stores"));
  store = path.join(root, "stores", `${WS}.git`);
  ws = path.join(root, "ws");
  git(origin, ["init", "-q", "-b", "main"]);
  commit(origin, "a.txt", "a0\n");
  const c1 = commit(origin, "a.txt", "a1\n");
  git(root, ["init", "-q", "--bare", store]);
  git(store, ["config", "receive.shallowUpdate", "true"]);
  git(store, ["config", "receive.advertisePushOptions", "true"]);
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, ws]);
  return c1;
}

/** Another session (a different host's clone) put `refspec` into the store. One ref per push (see S4 of the ancestry suite). */
function otherSessionPushes(build: (dir: string) => void, refspecs: string[]): void {
  const other = path.join(root, `other-${Math.random().toString(36).slice(2)}`);
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, other]);
  build(other);
  for (const r of refspecs) git(other, ["push", "-q", "--force", `file://${store}`, r]);
}

const run = () =>
  replicateToGitData({ workspacePath: ws, workspaceId: WS, worktreeId: WT, leaseGeneration: 1, userId: USER });

const pushCalls = () => calls.filter((c) => c[0] === "push");
const storeRefs = () => git(store, ["for-each-ref", "--format=%(refname) %(objectname)"]);
const containing = (sha: string) => git(store, ["for-each-ref", "--contains", sha, "--format=%(refname)"]).split("\n").filter(Boolean);

beforeEach(async () => {
  realExec = (await vi.importActual<typeof import("node:child_process")>("node:child_process")).execFileSync;
  calls = [];
  H.report.mockReset();
  H.rpc.mockReset().mockResolvedValue({ data: true, error: null });
  H.provision.mockReset().mockResolvedValue(Buffer.from(""));
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", PIN);
  // local git of production (remote config, the check's local verbs, the rescue listing) runs for real
  H.execFileSync.mockReset().mockImplementation((...a: unknown[]) =>
    realExec(a[0] as string, a[1] as string[], { ...(a[2] as object), env: gitFixtureEnv(root) }),
  );
  // the authenticated transport: the production argv, run by real git against the local store
  H.transport.mockReset().mockImplementation(async (...a: unknown[]) => {
    const [args, , , opts] = a as [string[], string, string, { cwd: string }];
    calls.push(args.filter((x) => !x.startsWith("--push-option")));
    return runGitDataLocal(args, {
      exec: realExec,
      cwd: opts.cwd,
      storesRoot: path.join(root, "stores"),
      fixtureRoot: root,
      gitFixtureEnv,
    });
  });
});

afterEach(() => {
  vi.unstubAllEnvs();
  if (root) fs.rmSync(root, { recursive: true, force: true });
  root = "";
});

function useMarkerRoot(): void {
  vi.stubEnv("WORKTREE_ROOT", path.join(root, "worktrees"));
}

/** (#13891, CTO V4/U6) The paging events this run sent: [op, tags, extra]. */
const pages = () =>
  H.report.mock.calls
    .map((c) => c[1] as { feature?: string; op?: string; tags?: Record<string, string>; extra?: Record<string, unknown> })
    .filter((o) => o.feature === "git-data-availability")
    .map((o) => [o.op, o.tags, o.extra] as const);

describe("pre-push store check on real shallow repositories (Guard 3)", () => {
  it("must-PASS: a clean store (nothing to check) pushes main and creates no rescue head", async () => {
    build();
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(calls[0][0]).toBe("ls-remote"); // the check ran first ...
    expect(pushCalls()).toHaveLength(1); // ... and one main push followed
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(git(ws, ["rev-parse", "main"]));
    expect(storeRefs()).not.toContain("soleur-store-tip-");
    expect(pages()).toEqual([]); // nothing rescued, nothing failed: no page
  });

  it("store AHEAD and the tip is missing locally (the overlay-failed slice): fetched, rescued, rescue head pushed BEFORE main", async () => {
    const c1 = build();
    let u = "";
    otherSessionPushes((d) => {
      u = commit(d, "u.txt", "newer saved work\n");
      git(d, ["tag", "v1"]);
    }, [`+refs/heads/main:${storeHead("main")}`, `+refs/tags/v1:${storeTag("v1")}`]);
    git(ws, ["tag", "v1"]); // a live local tag of the same name, at C1
    expect(() => git(ws, ["cat-file", "-e", `${u}^{commit}`])).toThrow(); // genuinely missing locally

    await expect(run()).resolves.toEqual({ status: "replicated" });

    // the pre-outage tip is still referenced, by the rescue head, after main was forced
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
    expect(containing(u)).toEqual([storeHead(rescueName(u))]);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(git(ws, ["rev-parse", "main"]));
    // every push of the sequence: the rescue alone first (atomic), then the main heads+tags
    const pushes = pushCalls();
    expect(pushes).toHaveLength(2);
    expect(pushes[0]).toContain(gitDataPushRefspecs(WT).rescue);
    expect(pushes[0]).toContain("--atomic");
    expect(pushes[1]).toContain(gitDataPushRefspecs(WT).heads);
    expect(pushes[1]).not.toContain(gitDataPushRefspecs(WT).rescue);
    // the check fetched with --no-tags into its own namespace, and cleaned it up
    const fetch = calls.find((c) => c[0] === "fetch")!;
    expect(fetch).toContain("--no-tags");
    expect(fetch).toContain(`+${storeHead("main")}:refs/soleur-check/${WT}/heads/main`);
    expect(git(ws, ["for-each-ref", `refs/soleur-check/`])).toBe("");
    // the live local tag was never overwritten by the check's fetch (fetchFromGitData's tags refspec would)
    expect(git(ws, ["rev-parse", "refs/tags/v1"])).toBe(c1);
    // the local rescue branch was deleted after its confirmed push (F21)
    expect(git(ws, ["for-each-ref", "refs/heads/soleur-store-tip-*"])).toBe("");
    // (U6) exactly one rescue page: the count only, never a sha
    const p = pages();
    expect(p.map(([op]) => op)).toEqual(["git-data-store-tip-rescued"]);
    expect(p[0][1]).toMatchObject({ phase: "session_end" });
    expect(p[0][1]!.user_id_hash).toMatch(/^([0-9a-f]{16}|pepper_unset)$/);
    expect(p[0][2]).toEqual({ count: 2 }); // the main tip and the moved tag v1 (both at u)
    expect(JSON.stringify(p)).not.toContain(u);
  });

  it("DIVERGED with the store tip present locally (merge-base behind local HEAD): rescued, not reset", async () => {
    build();
    const u = commit(ws, "u.txt", "work replicated earlier\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    const v = commit(ws, "v.txt", "a different line\n");

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(ws, ["rev-parse", "main"])).toBe(v); // never reset
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(v);
    expect(calls.some((c) => c[0] === "fetch")).toBe(false); // present locally: no fetch
  });

  it("a SECOND diverged branch is checked too, not only the primary", async () => {
    build();
    git(ws, ["checkout", "-q", "-b", "feature"]);
    const f1 = commit(ws, "f.txt", "feature saved\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/feature:${storeHead("feature")}`]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    commit(ws, "g.txt", "feature redone\n");
    git(ws, ["checkout", "-q", "main"]);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead(rescueName(f1))])).toBe(f1);
  });

  it("must-PASS: FAST-FORWARD (store tip is an ancestor of the local ref): no rescue, one push", async () => {
    build();
    commit(ws, "u.txt", "saved\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    commit(ws, "v.txt", "more\n");

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(pushCalls()).toHaveLength(1);
    expect(storeRefs()).not.toContain("soleur-store-tip-");
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(git(ws, ["rev-parse", "main"]));
  });

  it("a MOVED TAG (store tag peels to a different commit than the same-name local tag): rescued at the store commit", async () => {
    build();
    const u = commit(ws, "u.txt", "tagged earlier\n");
    git(ws, ["tag", "-a", "-m", "v1", "v1"]);
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/tags/v1:${storeTag("v1")}`]);
    git(ws, ["tag", "-d", "v1"]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    const v = commit(ws, "v.txt", "retagged\n");
    git(ws, ["tag", "v1"]);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
    // the live local tag is untouched (the check never fetches into refs/tags/, unlike fetchFromGitData)
    expect(git(ws, ["rev-parse", "v1^{commit}"])).toBe(v);
  });

  it("a store ref with no same-name local ref, and an earlier rescue head, are skipped", async () => {
    build();
    otherSessionPushes((d) => {
      commit(d, "x.txt", "other\n");
      git(d, ["branch", "only-in-store"]);
      git(d, ["branch", "soleur-store-tip-aaaaaaaaaaaa"]);
    }, [
      `+refs/heads/only-in-store:${storeHead("only-in-store")}`,
      `+refs/heads/soleur-store-tip-aaaaaaaaaaaa:${storeHead("soleur-store-tip-aaaaaaaaaaaa")}`,
    ]);
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(calls.some((c) => c[0] === "fetch")).toBe(false);
    expect(pushCalls()).toHaveLength(1);
  });

  it("merge-base exit 128 (indeterminate) is treated as NOT an ancestor: rescue, never skip", async () => {
    build();
    const u = commit(ws, "u.txt", "saved\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    commit(ws, "v.txt", "more\n"); // a genuine fast-forward ...
    // ... whose ancestry answer is indeterminate (a shallow boundary / missing object exits 128)
    H.execFileSync.mockImplementation((...a: unknown[]) => {
      const args = a[1] as string[];
      if (args.includes("merge-base")) throw Object.assign(new Error("fatal: shallow"), { status: 128 });
      return realExec(a[0] as string, args, { ...(a[2] as object), env: gitFixtureEnv(root) });
    });
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
  });

  it("a fetch that lands nothing THROWS GitDataPrePushCheckError: no push at all, backup marker written, op git_data_prepush_check_failed", async () => {
    build();
    useMarkerRoot();
    otherSessionPushes((d) => {
      commit(d, "u.txt", "newer saved work\n");
    }, [`+refs/heads/main:${storeHead("main")}`]);
    const storeBefore = storeRefs();
    const real = H.transport.getMockImplementation()!;
    H.transport.mockImplementation(async (...a: unknown[]) => {
      const args = a[0] as string[];
      if (args[0] === "fetch") {
        calls.push(args);
        return Buffer.from(""); // the fetch "succeeds" but lands nothing
      }
      return real(...a);
    });

    const err = await run().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitDataPrePushCheckError);
    expect(pushCalls()).toHaveLength(0);
    expect(storeRefs()).toBe(storeBefore); // the store is byte-identical
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(true);
    const ops = H.report.mock.calls.map((c) => (c[1] as { op?: string }).op);
    expect(ops).toContain("git_data_prepush_check_failed");
    expect(ops).not.toContain("git_data_replication_push");
    // (V4) the backup-pending write paged exactly once; the check fault is not a store outage: reason other
    expect(pages().map(([op, tags]) => [op, tags?.reason, tags?.phase])).toEqual([
      ["git-data-unavailable", "other", "session_end"],
    ]);
  });

  it("markers: success clears backup-pending; overlay-pending is cleared only when the check made ZERO rescues", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("backup-pending", WS, WT);
    writeGitDataMarker("overlay-pending", WS, WT);
    otherSessionPushes((d) => {
      commit(d, "u.txt", "newer saved work\n");
    }, [`+refs/heads/main:${storeHead("main")}`]);

    await expect(run()).resolves.toEqual({ status: "replicated" }); // rescued
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(false);
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true); // one more session (V5)

    await expect(run()).resolves.toEqual({ status: "replicated" }); // nothing left to rescue
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(false);
  });

  it("two concurrent calls on one worktree are serialized: the second call's check starts after the first call's last push", async () => {
    build();
    commit(ws, "u.txt", "saved\n");
    // a provision dial that yields, so unserialized calls would interleave
    H.provision.mockImplementation(async () => {
      await new Promise((r) => setTimeout(r, 10));
      return Buffer.from("");
    });
    const [a, b] = await Promise.all([run(), run()]);
    expect(a).toEqual({ status: "replicated" });
    expect(b).toEqual({ status: "replicated" });
    expect(calls.map((c) => c[0])).toEqual(["ls-remote", "push", "ls-remote", "push"]);
  });
});
