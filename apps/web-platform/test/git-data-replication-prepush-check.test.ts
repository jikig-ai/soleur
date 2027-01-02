// The unconditional pre-push store check of replicateToGitData (#13891, CTO V2/V3, CPO C1/C10; Guard 3) and its
// compare-and-swap push (review D2/D3/D5/D6).
//
// Property: no store head or tag in the user's namespace is replaced unless it is an ancestor of (or equal to) what
// replaces it, or is held by a `soleur-store-tip-<hex>` rescue head pushed in step 1. Whether or not any marker exists,
// and even when the store ref moves after the check listed it (the per-ref lease rejects the push).
//
// Real git on real SHALLOW repositories: the store accepts shallow updates (receive.shallowUpdate) and the
// workspace is a `--depth 1` clone, like production. Only the authenticated transport is replaced: every
// `gitWithPrivateKeyAuth` call (ls-remote, fetch, push) runs the production argv through real git against
// a local bare store (test/helpers/git-data-local-transport.ts; pushes go through the draining
// receive-pack that keeps the pipe open the way ssh does). The check's local git runs through the production
// `runWorkspaceLocalGit`, wrapped only so a row can inject a failure. The provision dial and the membership RPC are
// stubbed. Assertions read the bare store with `git for-each-ref`, never the fake.
//
// Fixtures are synthesized (cq-test-fixtures-synthesized-only).

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { runGitDataLocal, type GitDataTransportOpts } from "./helpers/git-data-local-transport";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

const H = vi.hoisted(() => ({
  transport: vi.fn(),
  provision: vi.fn(),
  report: vi.fn(),
  rpc: vi.fn(),
  execFileSyncMock: vi.fn(),
  localGit: vi.fn(),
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
  execFileSync: (...a: unknown[]) => H.execFileSyncMock(...a),
}));
vi.mock("../server/workspace-local-git", () => ({
  runWorkspaceLocalGit: (...a: unknown[]) => H.localGit(...a),
}));

import {
  GIT_DATA_MAX_DIFFERING_REFS,
  GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE,
  GitDataPrePushCheckError,
  replicateToGitData,
} from "../server/git-data-replication";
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
let realLocalGit: typeof import("../server/workspace-local-git").runWorkspaceLocalGit;
/** Every transport call, in order: the verb and the refspecs/patterns it carried (push options dropped). */
let calls: string[][] = [];

const fx = realGit({ exec: (file, args, options) => realExec(file, args, options), gitFixtureEnv, root: () => root });
const { git, commit } = fx;
const storeHead = (b: string) => `refs/soleur/worktrees/${WT}/heads/${b}`;
const storeTag = (t: string) => `refs/soleur/worktrees/${WT}/tags/${t}`;
const rescueName = (sha: string) => `soleur-store-tip-${sha.slice(0, 12)}`;
const localRescues = () => git(ws, ["branch", "--list", "soleur-store-tip-*", "--format=%(refname:short)"]);

/** origin main: C0 <- C1; an empty shallow-accepting bare store; the workspace is a depth-1 clone at C1. */
function build(): string {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "prepush-check-"));
  origin = path.join(root, "origin");
  fs.mkdirSync(path.join(root, "stores"));
  store = path.join(root, "stores", `${WS}.git`);
  ws = path.join(root, "ws");
  const c1 = buildOriginAndStore(fx, { root, origin, store, advertisePushOptions: true });
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, ws]);
  return c1;
}

/** Another session (a different host's clone) put `refspec` into the store. One ref per push (see S4 of the ancestry suite). */
function otherSessionPushes(prepare: (dir: string) => void, refspecs: string[]): void {
  const other = path.join(root, `other-${Math.random().toString(36).slice(2)}`);
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, other]);
  prepare(other);
  for (const r of refspecs) git(other, ["push", "-q", "--force", `file://${store}`, r]);
}

const run = () =>
  replicateToGitData({ workspacePath: ws, workspaceId: WS, worktreeId: WT, leaseGeneration: 1, userId: USER });

const isHelper = (c: string[]) => c.some((a) => a.endsWith(`:refs/soleur/worktrees/${WT}/carry`));
/** The pushes of heads and tags. The helper commit's push and its delete (#15060) are in {@link helperCalls}. */
const pushCalls = () => calls.filter((c) => c[0] === "push" && !isHelper(c));
const helperCalls = () => calls.filter((c) => c[0] === "push" && isHelper(c));
const fetchCalls = () => calls.filter((c) => c[0] === "fetch");
const storeRefs = () => git(store, ["for-each-ref", "--format=%(refname) %(objectname)"]);
const containing = (sha: string) => git(store, ["for-each-ref", "--contains", sha, "--format=%(refname)"]).split("\n").filter(Boolean);
const prepushReports = () =>
  H.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git_data_prepush_check_failed");

beforeEach(async () => {
  const cp = await vi.importActual<typeof import("node:child_process")>("node:child_process");
  realExec = cp.execFileSync;
  realLocalGit = (await vi.importActual<typeof import("../server/workspace-local-git")>("../server/workspace-local-git"))
    .runWorkspaceLocalGit;
  calls = [];
  H.report.mockReset();
  H.rpc.mockReset().mockResolvedValue({ data: true, error: null });
  H.provision.mockReset().mockResolvedValue(Buffer.from(""));
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", PIN);
  // local git of production outside the check (remote config, the url guard) runs for real
  H.execFileSyncMock.mockReset().mockImplementation((...a: unknown[]) =>
    realExec(a[0] as string, a[1] as string[], { ...(a[2] as object), env: gitFixtureEnv(root) }),
  );
  // the check's local git: the production runner, unchanged unless a row injects a failure
  H.localGit.mockReset().mockImplementation((...a: unknown[]) =>
    realLocalGit(...(a as Parameters<typeof realLocalGit>)),
  );
  // the authenticated transport: the production argv, run by real git against the local store
  H.transport.mockReset().mockImplementation(async (...a: unknown[]) => {
    const [args, , , opts] = a as [string[], string, string, GitDataTransportOpts];
    calls.push(args.filter((x) => !x.startsWith("--push-option")));
    return runGitDataLocal(args, {
      exec: realExec,
      transportOpts: opts,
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

/** A local-git failure the way `execFile` reports one, injected for the first local git call whose argv matches. */
function failLocalGit(match: (args: string[]) => boolean, err: object): void {
  H.localGit.mockImplementation((...a: unknown[]) => {
    const [args] = a as Parameters<typeof realLocalGit>;
    if (match(args)) return Promise.reject(Object.assign(new Error("Command failed: git"), err));
    return realLocalGit(...(a as Parameters<typeof realLocalGit>));
  });
}

describe("pre-push store check on real shallow repositories (Guard 3)", () => {
  it("must-PASS: a clean store (nothing to check) pushes main under an 'absent' lease, no --force, no rescue head", async () => {
    build();
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(calls[0][0]).toBe("ls-remote"); // the check ran first ...
    expect(pushCalls()).toHaveLength(1); // ... and one push followed
    expect(helperCalls()).toEqual([]);
    const push = pushCalls()[0];
    const main = git(ws, ["rev-parse", "main"]);
    // (D2) explicit sha, per-ref lease, never --force and never a '+' refspec
    expect(push).toContain(`--force-with-lease=${storeHead("main")}:`);
    expect(push).toContain(`${main}:${storeHead("main")}`);
    expect(push).not.toContain("--force");
    expect(push.some((a) => a.startsWith("+"))).toBe(false);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(main);
    expect(storeRefs()).not.toContain("soleur-store-tip-");
    expect(pages()).toEqual([]); // nothing rescued, nothing failed: no page
  });

  it("a second save with nothing changed pushes nothing (only refs that differ are pushed)", async () => {
    build();
    await expect(run()).resolves.toEqual({ status: "replicated" });
    calls = [];
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(calls.map((c) => c[0])).toEqual(["ls-remote"]);
  });

  it("store AHEAD and the tip is missing locally (the overlay-failed slice): ONE fetch, rescued, rescue head pushed non-force BEFORE main, local rescue branch KEPT", async () => {
    const c1 = build();
    let u = "";
    otherSessionPushes((d) => {
      u = commit(d, "u.txt", "newer saved work\n");
      git(d, ["tag", "v1"]);
    }, [`+refs/heads/main:${storeHead("main")}`, `+refs/tags/v1:${storeTag("v1")}`]);
    git(ws, ["tag", "v1"]); // a live local tag of the same name, at C1
    // this session's own work: main DIVERGED from the store (a clone merely behind the store is skipped, CTO R2)
    commit(ws, "w.txt", "this session's work\n");
    expect(() => git(ws, ["cat-file", "-e", `${u}^{commit}`])).toThrow(); // genuinely missing locally

    await expect(run()).resolves.toEqual({ status: "replicated" });

    // the pre-outage tip is still referenced, by the rescue head, after main was replaced
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
    expect(containing(u)).toEqual([storeHead(rescueName(u))]);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(git(ws, ["rev-parse", "main"]));
    // every push of the sequence: the rescue alone first (atomic, NON-force), then the leased heads+tags
    const pushes = pushCalls();
    expect(pushes).toHaveLength(2);
    expect(helperCalls()).toHaveLength(2); // (#15060) the fork point lies under the store's start: a helper, and its delete
    expect(pushes[0]).toContain(`${u}:${storeHead(rescueName(u))}`);
    expect(pushes[0]).toContain("--atomic");
    expect(pushes[0].some((a) => a.startsWith("--force"))).toBe(false);
    expect(pushes[1]).toContain(`--force-with-lease=${storeHead("main")}:${u}`);
    expect(pushes[1].some((a) => a.includes("soleur-store-tip-"))).toBe(false);
    // ONE fetch (A5) for both missing refs, --no-tags, into the check's own namespace, cleaned up after
    expect(fetchCalls()).toHaveLength(1);
    expect(fetchCalls()[0]).not.toContain("--refetch"); // a full refetch is for a damaged tag only
    expect(fetchCalls()[0]).toContain("--no-tags");
    expect(fetchCalls()[0]).toContain(`+${storeHead("main")}:refs/soleur-check/${WT}/heads/main`);
    expect(fetchCalls()[0]).toContain(`+${storeTag("v1")}:refs/soleur-check/${WT}/tags/v1`);
    expect(git(ws, ["for-each-ref", `refs/soleur-check/`])).toBe("");
    expect(fs.existsSync(path.join(ws, ".git", "FETCH_HEAD")), "the user's own git pull reads this file (#15006, S12)").toBe(false);
    // the live local tag was never overwritten by the check's fetch (fetchFromGitData's tags refspec would)
    expect(git(ws, ["rev-parse", "refs/tags/v1"])).toBe(c1);
    // (D3) the local rescue branch survives the session end, so the next session's agent can still see it
    expect(localRescues()).toBe(rescueName(u));
    // (U6) exactly one rescue page: the count only, never a sha
    const p = pages();
    expect(p.map(([op]) => op)).toEqual(["git-data-store-tip-rescued"]);
    expect(p[0][1]).toMatchObject({ phase: "session_end" });
    expect(p[0][1]!.user_id_hash).toMatch(/^([0-9a-f]{16}|pepper_unset)$/);
    expect(p[0][2]).toMatchObject({ count: 2 }); // the main tip and the moved tag v1 (both at u)
    expect(JSON.stringify(p)).not.toContain(u);

    // the NEXT session: the rescue branch is still there, already in the store, so nothing is pushed again
    calls = [];
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(localRescues()).toBe(rescueName(u));
    expect(pushCalls()).toEqual([]);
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
    expect(fetchCalls()).toEqual([]); // present locally: no fetch
  });

  it("MIXED refs, the clean one sorting FIRST: the equal ref is skipped and the stale one after it is still rescued", async () => {
    build();
    git(ws, ["branch", "aaa"]); // sorts before main; equal in the store below
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/aaa:${storeHead("aaa")}`]);
    const u = commit(ws, "u.txt", "work replicated earlier\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    const v = commit(ws, "v.txt", "a different line\n");

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(v);
    // and the clean ref was not pushed at all
    expect(pushCalls().flat().some((a) => a.includes(storeHead("aaa")))).toBe(false);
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
    expect(git(store, ["rev-parse", `${storeTag("v1")}^{commit}`])).toBe(v);
  });

  it("(A6) a store tag on a BLOB is not rescued and does not wedge: the push replaces it under its lease", async () => {
    build();
    let blob = "";
    otherSessionPushes((d) => {
      fs.writeFileSync(path.join(d, "blob.txt"), "a tagged blob\n");
      blob = git(d, ["hash-object", "-w", "blob.txt"]);
      git(d, ["tag", "blobtag", blob]);
    }, [`+refs/tags/blobtag:${storeTag("blobtag")}`]);
    git(ws, ["tag", "blobtag"]); // a same-name local tag on a commit

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(storeRefs()).not.toContain("soleur-store-tip-");
    expect(git(store, ["rev-parse", storeTag("blobtag")])).toBe(git(ws, ["rev-parse", "main"]));
    expect(pushCalls()[0]).toContain(`--force-with-lease=${storeTag("blobtag")}:${blob}`);
  });

  const looseObject = (sha: string) => path.join(ws, ".git", "objects", sha.slice(0, 2), sha.slice(2));

  /** The store and the workspace each hold an annotated tag v1 on their own commit; the store's tag object is also here. */
  function twoTagsNamedV1(): { u: string; tag: string } {
    const u = commit(ws, "u.txt", "tagged earlier\n");
    git(ws, ["tag", "-a", "-m", "v1", "v1"]);
    const tag = git(ws, ["rev-parse", "refs/tags/v1"]);
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/tags/v1:${storeTag("v1")}`]);
    git(ws, ["tag", "-d", "v1"]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    return { u, tag };
  }

  for (const promisor of [false, true]) {
    it(`a store tag whose object is here but whose COMMIT is missing (${promisor ? "promisor pack" : "no promisor remote"}) is fetched again, rescued and then replaced`, async () => {
      build();
      const { u, tag } = twoTagsNamedV1();
      const v = commit(ws, "v.txt", "retagged\n");
      git(ws, ["tag", "v1"]);
      if (promisor) {
        const packs = path.join(ws, ".git", "objects", "pack");
        const name = String(realExec("git", ["pack-objects", "-q", path.join(packs, "pack")], { cwd: ws, env: gitFixtureEnv(root), input: `${tag}\n` })).trim();
        fs.writeFileSync(path.join(packs, `pack-${name}.promisor`), "");
        fs.rmSync(looseObject(tag));
        git(ws, ["config", "core.repositoryformatversion", "1"]);
        git(ws, ["config", "extensions.partialClone", "origin"]);
        git(ws, ["config", "remote.origin.promisor", "true"]);
      }
      fs.rmSync(looseObject(u));

      await expect(run()).resolves.toEqual({ status: "replicated" });
      expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
      expect(git(store, ["rev-parse", storeTag("v1")])).toBe(v);
      expect(fetchCalls()).toHaveLength(1);
      expect(fetchCalls()[0]).toEqual(expect.arrayContaining(["--refetch", "--no-auto-maintenance"]));
    });
  }

  it("a store tag whose commit is still missing after the fetch stops the save: tag_target_missing, nothing pushed", async () => {
    build();
    useMarkerRoot();
    const { u } = twoTagsNamedV1();
    commit(ws, "v.txt", "retagged\n");
    git(ws, ["tag", "v1"]);
    fs.rmSync(looseObject(u));
    const before = storeRefs();
    // the fetch reports success and lands the ref, but not the commit
    const real = H.transport.getMockImplementation()!;
    H.transport.mockImplementation(async (...a: unknown[]) => {
      const args = a[0] as string[];
      if (args[0] !== "fetch") return real(...a);
      for (const r of args.filter((x) => x.startsWith("+"))) {
        const dest = r.slice(r.indexOf(":") + 1);
        fs.mkdirSync(path.dirname(path.join(ws, ".git", dest)), { recursive: true });
        fs.writeFileSync(path.join(ws, ".git", dest), `${git(store, ["rev-parse", storeTag("v1")])}\n`);
      }
      return Buffer.from("");
    });

    const err = await run().catch((e: unknown) => e);
    expect((err as GitDataPrePushCheckError).reason).toBe("tag_target_missing");
    expect(prepushReports()[0][1]).toMatchObject({ extra: { reason: "tag_target_missing", exitStatus: 128 } });
    expect(pushCalls()).toEqual([]);
    expect(storeRefs()).toBe(before);
  });

  it("a LOCAL tag whose commit is missing stops the save at the listing (git refuses to list it): local_git_failed, nothing pushed", async () => {
    build();
    useMarkerRoot();
    otherSessionPushes((d) => {
      commit(d, "u.txt", "tagged elsewhere\n");
      git(d, ["tag", "v1"]);
    }, [`+refs/tags/v1:${storeTag("v1")}`]);
    const gone = commit(ws, "v.txt", "tagged here\n");
    git(ws, ["tag", "-a", "-m", "v1", "v1"]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    fs.rmSync(looseObject(gone));
    const before = storeRefs();

    const err = await run().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitDataPrePushCheckError);
    expect(prepushReports()[0][1]).toMatchObject({ extra: { reason: "local_git_failed", exitStatus: 128 } });
    expect(pushCalls()).toEqual([]);
    expect(storeRefs()).toBe(before);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(true);
  });

  it("a check of the tag's target that TIMES OUT is not read as missing: local_git_failed, no fetch, nothing pushed", async () => {
    build();
    useMarkerRoot();
    twoTagsNamedV1();
    commit(ws, "v.txt", "retagged\n");
    git(ws, ["tag", "v1"]);
    failLocalGit((args) => args.includes("cat-file") && args.some((x) => x.endsWith("^{}")), { code: null, killed: true, signal: "SIGKILL" });

    const err = await run().catch((e: unknown) => e);
    expect((err as GitDataPrePushCheckError).reason).toBe("local_git_failed");
    expect(fetchCalls()).toEqual([]);
    expect(pushCalls()).toEqual([]);
  });

  it("(A6) a LOCAL tag on a blob over a store tag on a commit: the store commit is rescued", async () => {
    build();
    let u = "";
    otherSessionPushes((d) => {
      u = commit(d, "u.txt", "tagged elsewhere\n");
      git(d, ["tag", "t2"]);
    }, [`+refs/tags/t2:${storeTag("t2")}`]);
    fs.writeFileSync(path.join(ws, "b.txt"), "a local blob\n");
    git(ws, ["tag", "t2", git(ws, ["hash-object", "-w", "b.txt"])]);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
  });

  it("(A6) a rescue name HELD by a moved local branch: the tip gets a fresh, longer name; the moved branch stays local and unpushed", async () => {
    build();
    const u = commit(ws, "u.txt", "work replicated earlier\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    const v = commit(ws, "v.txt", "a different line\n");
    // the session-start rescue branch for u, which the agent then committed on (it now holds another commit)
    git(ws, ["branch", rescueName(u), v]);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    const fresh = `soleur-store-tip-${u.slice(0, 16)}`;
    expect(git(store, ["rev-parse", storeHead(fresh)])).toBe(u);
    expect(git(ws, ["rev-parse", `refs/heads/${rescueName(u)}`])).toBe(v); // left alone ...
    // ... and never pushed (its name disagrees with its tip)
    expect(storeRefs().split("\n").map((l) => l.split(" ")[0])).not.toContain(storeHead(rescueName(u)));
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(v);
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
    expect(fetchCalls()).toEqual([]);
    expect(pushCalls()).toHaveLength(1);
  });

  it("merge-base exit 128 (indeterminate) is treated as NOT an ancestor: rescue, never skip", async () => {
    build();
    const u = commit(ws, "u.txt", "saved\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    commit(ws, "v.txt", "more\n"); // a genuine fast-forward ...
    // ... whose ancestry answer is indeterminate (a shallow boundary / missing object exits 128)
    failLocalGit((args) => args.includes("merge-base"), { code: 128 });
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead(rescueName(u))])).toBe(u);
  });

  it("(A1) a rev-parse that TIMES OUT fails closed: GitDataPrePushCheckError local_git_failed, nothing pushed, store unchanged", async () => {
    build();
    useMarkerRoot();
    commit(ws, "u.txt", "work replicated earlier\n");
    git(ws, ["push", "-q", "--force", `file://${store}`, `+refs/heads/main:${storeHead("main")}`]);
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    commit(ws, "v.txt", "a different line\n");
    const before = storeRefs();
    // what execFile reports when the bound kills git: no exit status, a signal
    failLocalGit((args) => args.includes("rev-parse"), { code: null, killed: true, signal: "SIGKILL" });

    const err = await run().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitDataPrePushCheckError);
    expect((err as GitDataPrePushCheckError).reason).toBe("local_git_failed");
    expect(pushCalls()).toEqual([]);
    expect(storeRefs()).toBe(before);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(true);
    // (A7) the op report is on the message path, with the reason and a path-free cause in extra
    const [rep] = prepushReports();
    expect(rep[0]).toBeNull();
    expect(rep[1]).toMatchObject({ extra: { reason: "local_git_failed", signal: "SIGKILL" } });
  });

  it("a fetch that lands nothing THROWS GitDataPrePushCheckError fetch_mismatch: no push at all, backup marker written, op git_data_prepush_check_failed", async () => {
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
    expect((err as GitDataPrePushCheckError).reason).toBe("fetch_mismatch");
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

  it("(D2) CAS race: the store ref moves AFTER the listing and BEFORE the push → push rejected, store tip intact, store_moved, backup-pending", async () => {
    build();
    useMarkerRoot();
    commit(ws, "v.txt", "this session's work\n");
    let late = "";
    const real = H.transport.getMockImplementation()!;
    H.transport.mockImplementation(async (...a: unknown[]) => {
      const args = a[0] as string[];
      if (args[0] === "push" && late === "") {
        // a previous lease holder's late push lands between our ls-remote and our push
        otherSessionPushes((d) => {
          late = commit(d, "late.txt", "a late push from another host\n");
        }, [`+refs/heads/main:${storeHead("main")}`]);
      }
      return real(...a);
    });

    const err = await run().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitDataPrePushCheckError);
    expect((err as GitDataPrePushCheckError).reason).toBe("store_moved");
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(late); // NOT overwritten
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(true);
    expect(pages().map(([op]) => op)).toEqual(["git-data-unavailable"]);
    expect(prepushReports()[0][1]).toMatchObject({ extra: { reason: "store_moved", exitStatus: 1 } });
  });

  // CTO R1: the cap bounds the refs that cost per-ref git (the store holds them at another sha) plus the rescue refs.
  it(`(D6/R1) more than ${GIT_DATA_MAX_DIFFERING_REFS} refs the store holds at OTHER shas: too_many_refs, nothing pushed, backup-pending`, async () => {
    build();
    useMarkerRoot();
    let u = "";
    otherSessionPushes((d) => {
      u = commit(d, "u.txt", "saved elsewhere\n");
    }, [`+refs/heads/main:${storeHead("main")}`]);
    // the store holds b0..b256 at u; the clone holds the same names at C1: 257 + main = 258 refs to check
    const n = GIT_DATA_MAX_DIFFERING_REFS + 1;
    const storeIn = Array.from({ length: n }, (_, i) => `create ${storeHead(`b${i}`)} ${u}\n`).join("");
    realExec("git", ["update-ref", "--stdin"], { cwd: store, env: gitFixtureEnv(root), input: storeIn, stdio: "pipe" });
    const head = git(ws, ["rev-parse", "HEAD"]);
    const localIn = Array.from({ length: n }, (_, i) => `create refs/heads/b${i} ${head}\n`).join("");
    realExec("git", ["update-ref", "--stdin"], { cwd: ws, env: gitFixtureEnv(root), input: localIn, stdio: "pipe" });
    const before = storeRefs();

    const err = await run().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitDataPrePushCheckError);
    expect((err as GitDataPrePushCheckError).reason).toBe("too_many_refs");
    expect(pushCalls()).toEqual([]);
    expect(fetchCalls()).toEqual([]); // the cap stops the check before any per-ref work
    expect(storeRefs()).toBe(before);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(true);
  });

  // CTO R1: refs the store lacks cost no per-ref check, so they do not count toward the cap; step 2 lands the whole
  // backlog in ONE save, heads before tags, in pushes of at most 256 leases each.
  it("(R1) 300 new local tags against an empty store: replicated in one save, >= 2 pushes of <= 256 leases, backup-pending cleared", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("backup-pending", WS, WT);
    const head = git(ws, ["rev-parse", "HEAD"]);
    const stdin = Array.from({ length: 300 }, (_, i) => `create refs/tags/t${i} ${head}\n`).join("");
    realExec("git", ["update-ref", "--stdin"], { cwd: ws, env: gitFixtureEnv(root), input: stdin, stdio: "pipe" });

    await expect(run()).resolves.toEqual({ status: "replicated" });
    const pushes = pushCalls();
    expect(pushes.length).toBeGreaterThanOrEqual(2);
    const leases = (p: string[]) => p.filter((a) => a.startsWith("--force-with-lease=")).length;
    for (const p of pushes) {
      expect(leases(p)).toBeGreaterThan(0);
      expect(leases(p)).toBeLessThanOrEqual(GIT_DATA_MAX_DIFFERING_REFS);
      expect(p).not.toContain("--force");
    }
    // every ref carried exactly once per attempt (a transient retry resends only what did not land)
    const leased = new Set(pushes.flatMap((p) => p.filter((a) => a.startsWith("--force-with-lease="))));
    expect(leased.size).toBe(301);
    expect(pushes[0]).toContain(`--force-with-lease=${storeHead("main")}:`); // heads before tags
    const held = storeRefs().split("\n").map((l) => l.split(" ")[0]);
    expect(held).toContain(storeHead("main"));
    expect(held.filter((r) => r.startsWith(storeTag("t")))).toHaveLength(300);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(false);
  });

  // CTO F1: one save makes at most GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE leased pushes, so its slot hold is bounded. A larger
  // backlog throws push_backlog after them (backup-pending + one page); the next save compares again and sends the rest.
  it(`(F1) main + 1099 new tags against an empty store: ${GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE} pushes then push_backlog, the next save pushes the last 76`, async () => {
    build();
    useMarkerRoot();
    const head = git(ws, ["rev-parse", "HEAD"]);
    const stdin = Array.from({ length: 1099 }, (_, i) => `create refs/tags/t${i} ${head}\n`).join("");
    realExec("git", ["update-ref", "--stdin"], { cwd: ws, env: gitFixtureEnv(root), input: stdin, stdio: "pipe" });
    const leases = (p: string[]) => p.filter((a) => a.startsWith("--force-with-lease="));
    /**
     * The push STEPS: a push after `push, ls-remote` is that step's one transient retry (it resends only the refs that
     * did not land), not a step of its own. A first multi-ref push from a shallow clone can take that retry (#8211).
     */
    const pushSteps = () =>
      calls.filter((c, i) => c[0] === "push" && !isHelper(c) && !(calls[i - 1]?.[0] === "ls-remote" && calls[i - 2]?.[0] === "push"));

    const err = await run().catch((e: unknown) => e);
    expect(err).toBeInstanceOf(GitDataPrePushCheckError);
    expect((err as GitDataPrePushCheckError).reason).toBe("push_backlog");
    const first = pushSteps();
    expect(first).toHaveLength(GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE);
    for (const p of pushCalls()) expect(leases(p).length).toBeLessThanOrEqual(GIT_DATA_MAX_DIFFERING_REFS);
    expect(first[0]).toContain(`--force-with-lease=${storeHead("main")}:`); // heads land first
    expect(new Set(pushCalls().flatMap(leases)).size).toBe(GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE * GIT_DATA_MAX_DIFFERING_REFS);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(true);
    expect(pages()).toHaveLength(1);
    // Its own op and message: the check passed and 1024 refs landed, so it must not read "NOT replicated".
    expect(prepushReports()).toHaveLength(0);
    const backlog = H.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git_data_push_backlog");
    expect(backlog).toHaveLength(1);
    expect(backlog[0][0]).toBeNull();
    const landed = GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE * GIT_DATA_MAX_DIFFERING_REFS;
    expect(backlog[0][1]).toMatchObject({
      feature: "worktree_lease",
      extra: { reason: "push_backlog", landed, remaining: 1100 - landed },
    });
    const message = (backlog[0][1] as { message: string }).message;
    expect(message).toMatch(/^git-data push backlog: .*the rest go out on the next save/);
    expect(message).not.toMatch(/NOT replicated|check failed/);

    calls = [];
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(pushSteps()).toHaveLength(1);
    expect(new Set(pushCalls().flatMap(leases)).size).toBe(1100 - GIT_DATA_MAX_PUSH_CHUNKS_PER_SAVE * GIT_DATA_MAX_DIFFERING_REFS);
    const held = storeRefs().split("\n").map((l) => l.split(" ")[0]);
    expect(held).toContain(storeHead("main"));
    expect(held.filter((r) => r.startsWith(storeTag("t")))).toHaveLength(1099);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(false);
  });

  // CTO R2: a local head strictly BEHIND the store (a stale clone that never moved) is not a divergence: pushing it would
  // only rewind the store branch. It is skipped: no rescue, no push, and the stale-workspace notice stays.
  it("(R2) local main strictly behind store main: no push, no rescue branch, store main unchanged, overlay-pending kept", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("overlay-pending", WS, WT);
    writeGitDataMarker("backup-pending", WS, WT);
    let u = "";
    otherSessionPushes((d) => {
      u = commit(d, "u.txt", "newer saved work\n");
    }, [`+refs/heads/main:${storeHead("main")}`]);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(pushCalls()).toEqual([]);
    expect(localRescues()).toBe("");
    expect(storeRefs()).not.toContain("soleur-store-tip-");
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(u);
    expect(pages()).toEqual([]); // nothing rescued: no set-aside page
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true);
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(false); // the save itself succeeded
  });

  it("markers: success clears backup-pending; overlay-pending is cleared only when the check made ZERO rescues", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("backup-pending", WS, WT);
    writeGitDataMarker("overlay-pending", WS, WT);
    otherSessionPushes((d) => {
      commit(d, "u.txt", "newer saved work\n");
    }, [`+refs/heads/main:${storeHead("main")}`]);
    commit(ws, "w.txt", "this session's work\n"); // diverged, not merely behind (CTO R2)

    await expect(run()).resolves.toEqual({ status: "replicated" }); // rescued
    expect(hasGitDataMarker("backup-pending", WS, WT)).toBe(false);
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true); // one more session (V5)

    await expect(run()).resolves.toEqual({ status: "replicated" }); // nothing left to rescue
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(false);
  });

  it("(D5) overlay-pending with a store-only head: it is fetched into refs/remotes/git-data/<b> at its sha, then the marker clears", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("overlay-pending", WS, WT);
    let f = "";
    otherSessionPushes((d) => {
      f = commit(d, "f.txt", "a branch only the store has\n");
      git(d, ["branch", "feature"]);
    }, [`+refs/heads/feature:${storeHead("feature")}`]);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(ws, ["rev-parse", "refs/remotes/git-data/feature"])).toBe(f);
    const fetch = fetchCalls().at(-1)!;
    expect(fetch).toContain("--no-tags");
    expect(fetch).toContain(`+${storeHead("feature")}:refs/remotes/git-data/feature`);
    expect(fs.existsSync(path.join(ws, ".git", "FETCH_HEAD"))).toBe(false);
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(false);
  });

  it("(D5) overlay-pending and the store-only fetch FAILS: the save still succeeds, the marker stays", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("overlay-pending", WS, WT);
    otherSessionPushes((d) => {
      commit(d, "f.txt", "a branch only the store has\n");
      git(d, ["branch", "feature"]);
    }, [`+refs/heads/feature:${storeHead("feature")}`]);
    const real = H.transport.getMockImplementation()!;
    H.transport.mockImplementation(async (...a: unknown[]) => {
      if ((a[0] as string[])[0] === "fetch") throw Object.assign(new Error("Command failed: git fetch"), { code: 128 });
      return real(...a);
    });

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(git(ws, ["rev-parse", "main"]));
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true);
    const ops = H.report.mock.calls.map((c) => (c[1] as { op?: string }).op);
    expect(ops).toContain("git_data_store_heads_fetch");
  });

  // Review (test-design P3): EVERY store-only head must land at its LISTED sha. Two heads; the second moves in the store
  // between the check's listing and the D5 fetch, so it lands at another sha: the marker stays.
  it("(D5) two store-only heads, one moved after the listing: the marker stays", async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("overlay-pending", WS, WT);
    otherSessionPushes((d) => {
      commit(d, "f.txt", "two branches only the store has\n");
      git(d, ["branch", "f1"]);
      git(d, ["branch", "f2"]);
    }, [`+refs/heads/f1:${storeHead("f1")}`, `+refs/heads/f2:${storeHead("f2")}`]);
    const real = H.transport.getMockImplementation()!;
    let moved = "";
    H.transport.mockImplementation(async (...a: unknown[]) => {
      const args = a[0] as string[];
      if (args[0] === "fetch" && moved === "" && args.some((x) => x.includes(":refs/remotes/git-data/"))) {
        otherSessionPushes((d) => {
          moved = commit(d, "g.txt", "f2 moved on another host\n");
          git(d, ["branch", "f2"]);
        }, [`+refs/heads/f2:${storeHead("f2")}`]);
      }
      return real(...a);
    });

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(moved).not.toBe("");
    expect(git(ws, ["rev-parse", "refs/remotes/git-data/f2"])).toBe(moved); // landed, but not at the listed sha
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true);
  });

  // Review (observability P3): above the cap nothing is fetched and the card stays, so the operator must see it: a
  // message-path report with counts and hashed ids, plus the page, so the all-clear's `lastSeen` read is not fooled.
  it(`(D5) overlay-pending with more than ${GIT_DATA_MAX_DIFFERING_REFS} store-only heads: none fetched, reported and paged, the marker stays`, async () => {
    build();
    useMarkerRoot();
    writeGitDataMarker("overlay-pending", WS, WT);
    let f = "";
    otherSessionPushes((d) => {
      f = commit(d, "f.txt", "a branch only the store has\n");
      git(d, ["branch", "feature"]);
    }, [`+refs/heads/feature:${storeHead("feature")}`]);
    // 256 more store-only heads at the same commit, written into the store directly (one ref transaction)
    const stdin = Array.from({ length: GIT_DATA_MAX_DIFFERING_REFS }, (_, i) => `create ${storeHead(`s${i}`)} ${f}\n`).join("");
    realExec("git", ["update-ref", "--stdin"], { cwd: store, env: gitFixtureEnv(root), input: stdin, stdio: "pipe" });

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(fetchCalls().some((c) => c.some((a) => a.includes(":refs/remotes/git-data/")))).toBe(false);
    expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true);
    const reports = H.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git_data_store_heads_over_cap");
    expect(reports).toHaveLength(1);
    expect(reports[0][0]).toBeNull();
    expect((reports[0][1] as { extra: Record<string, unknown> }).extra).toMatchObject({
      count: GIT_DATA_MAX_DIFFERING_REFS + 1,
      max: GIT_DATA_MAX_DIFFERING_REFS,
    });
    expect(String((reports[0][1] as { message?: string }).message)).toContain("too many store-only heads");
    expect(JSON.stringify(reports)).not.toContain(WS);
    expect(JSON.stringify(reports)).not.toContain(WT);
    expect(pages().map(([op, tags]) => [op, tags?.reason, tags?.phase])).toEqual([
      ["git-data-unavailable", "other", "session_end"],
    ]);
  });

  // CTO R7 S6: after the session-start overlay found the store merely BEHIND the clone (ensure-workspace-repo deepened
  // the fresh clone and kept it, no rescue branch), the session-end check sees the same ancestry: rescued === 0, so no
  // set-aside page, the store moves forward, and overlay-pending clears. The undeepened row shows what the deepen buys.
  it.each([
    ["deepened (the R7 overlay outcome)", true],
    ["not deepened (depth 1: the shallow limit)", false],
  ])("(R7 S6) store behind a fresh clone, %s", async (_n, deepened) => {
    build();
    useMarkerRoot();
    otherSessionPushes(() => {}, [`+refs/heads/main:${storeHead("main")}`]); // the store holds C1
    const c2 = commit(origin, "c.txt", "merged on GitHub\n");
    fs.rmSync(ws, { recursive: true, force: true });
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, ws]); // the fresh clone at C2
    if (deepened) git(ws, ["fetch", "-q", "--deepen=200", "--no-tags", "origin"]);
    writeGitDataMarker("overlay-pending", WS, WT);

    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(git(store, ["rev-parse", storeHead("main")])).toBe(c2);
    const rescuedPages = pages().filter(([op]) => op === "git-data-store-tip-rescued");
    if (deepened) {
      expect(localRescues()).toBe("");
      expect(rescuedPages).toEqual([]);
      expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(false);
    } else {
      expect(localRescues()).not.toBe("");
      expect(rescuedPages).toHaveLength(1);
      expect(hasGitDataMarker("overlay-pending", WS, WT)).toBe(true);
    }
  });

  it("two concurrent calls on one worktree are serialized: while the first call's push is held, the second has not started its check", async () => {
    build();
    commit(ws, "u.txt", "saved\n");
    let releasePush: () => void = () => {};
    const gate = new Promise<void>((r) => {
      releasePush = r;
    });
    const real = H.transport.getMockImplementation()!;
    let held = 0;
    H.transport.mockImplementation(async (...a: unknown[]) => {
      if ((a[0] as string[])[0] === "push") {
        held += 1;
        await gate;
      }
      return real(...a);
    });

    const first = run();
    await vi.waitFor(() => expect(held).toBe(1)); // the first call is held inside its push
    const second = run();
    await vi.waitFor(() => expect(H.rpc).toHaveBeenCalledTimes(2)); // the second call passed authorization ...
    await new Promise((r) => setTimeout(r, 50)); // ... and had ample time to reach its provision dial and check
    expect(H.provision).toHaveBeenCalledTimes(1); // it is waiting in the chain, not running
    expect(calls.filter((c) => c[0] === "ls-remote")).toHaveLength(1);

    releasePush();
    await expect(first).resolves.toEqual({ status: "replicated" });
    await expect(second).resolves.toEqual({ status: "replicated" });
    // the second check saw the first push: nothing left to push
    expect(calls.map((c) => c[0])).toEqual(["ls-remote", "push", "ls-remote"]);
  });
});
