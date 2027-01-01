// A save that merges a branch older than the store's oldest commit (#15060). Plan and measurements:
// knowledge-base/project/specs/feat-one-shot-15060-store-shallow-push/measurements.md.
//
// The git-data store is shallow on purpose. git believes that whoever holds a commit holds its whole history, so a push
// of a merge whose other parent forked below the store's start leaves out objects the store never had, and the store
// refuses it ("unresolved deltas"). The save then first pushes one helper commit that has every commit of the save as a
// parent, alone, with a temporary shallow file that says where the store's history ends.
//
// Real git on real repositories. Replaced are only the authenticated transport (production's argv and options, run by
// real git against a local store: test/helpers/git-data-local-transport.ts), the provision dial and the membership RPC.
// Each row makes the STORE shallow, not a ref deep. Fixtures are synthesized (cq-test-fixtures-synthesized-only).

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { runGitDataLocal, type GitDataTransportOpts } from "./helpers/git-data-local-transport";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

const H = vi.hoisted(() => ({
  transport: vi.fn(),
  provision: vi.fn(),
  report: vi.fn(),
  rpc: vi.fn(),
  warn: vi.fn(),
  localGit: vi.fn(),
}));

vi.mock("../server/git-auth", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/git-auth")>()),
  gitWithPrivateKeyAuth: (...a: unknown[]) => H.transport(...a),
  sshWithPrivateKeyAuth: (...a: unknown[]) => H.provision(...a),
}));
vi.mock("../server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/observability")>()),
  reportSilentFallback: (...a: unknown[]) => H.report(...a),
}));
vi.mock("../server/logger", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/logger")>()),
  createChildLogger: () => ({ info: vi.fn(), debug: vi.fn(), error: vi.fn(), warn: H.warn }),
}));
// production's own runner; a row may make one call fail
vi.mock("../server/workspace-local-git", async (importOriginal) => {
  const real = await importOriginal<typeof import("../server/workspace-local-git")>();
  return { ...real, runWorkspaceLocalGit: (...a: Parameters<typeof real.runWorkspaceLocalGit>) => H.localGit(...a) ?? real.runWorkspaceLocalGit(...a) };
});
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ rpc: H.rpc })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

import { hasGitDataMarker, writeWorkspaceErasureTombstone } from "../server/git-data-markers";
import { HostGitRefusedError } from "../server/host-git";
import {
  __resetSaveShutdownForTest,
  failWaitingSavesForShutdown,
  gitDataLeasedPushArgv,
  gitDataRemoteUrl,
  GitDataPrePushCheckError,
  replicateToGitData,
} from "../server/git-data-replication";

const WS = "11111111-1111-4111-8111-111111111111";
const WT = "55555555-5555-4555-8555-555555555555";
const NS = `refs/soleur/worktrees/${WT}/`;
const CARRY = `${NS}carry`;
const MAIN = `${NS}heads/main`;
const PEER_MAIN = "refs/soleur/worktrees/66666666-6666-4666-8666-666666666666/heads/main";
const PIN = makeEd25519Pin();

let root = "";
let origin = "";
let store = "";
let ws = "";

const gitRaw = (cwd: string, args: string[], input?: string): string =>
  String(execFileSync("git", args, { cwd, input, env: gitFixtureEnv(root), encoding: "utf8", stdio: "pipe" }));
const git = (cwd: string, ...args: string[]): string => gitRaw(cwd, args).trim();

/** About `bytes` of fixed text that does not compress, so a changed copy is sent as a delta. */
function noise(seed: string, bytes = 8_192): string {
  let out = "";
  for (let i = 0; out.length < bytes; i++) out += `${createHash("sha256").update(`${seed}-${i}`).digest("hex")}\n`;
  return out;
}

/** One commit of a history: `parents[0]` gives the tree, the others are merged with `-s ours`. */
type Step = { id: string; parents?: string[]; files?: Record<string, string> };

/** Builds `steps` with one `git fast-import` and answers each commit id by name. Dates are fixed, so ids are too. */
function history(dir: string, steps: Step[]): Record<string, string> {
  const mark = new Map(steps.map((s, i) => [s.id, i + 1]));
  const body = steps.map((s, i) => {
    const [from, ...merged] = s.parents ?? [];
    return [
      `commit refs/heads/h/${s.id}`,
      `mark :${i + 1}`,
      `committer t <t@example.invalid> ${1_700_000_000 + i * 100} +0000`,
      `data ${s.id.length}`,
      s.id,
      ...(from === undefined ? [] : [`from :${mark.get(from)}`]),
      ...merged.map((m) => `merge :${mark.get(m)}`),
      ...Object.entries(s.files ?? {}).flatMap(([f, c]) => [`M 100644 inline ${f}`, `data ${Buffer.byteLength(c)}`, c]),
      "",
    ].join("\n");
  });
  const marks = path.join(root, "marks");
  gitRaw(dir, ["fast-import", "--quiet", "--force", `--export-marks=${marks}`], body.join("\n"));
  const sha = new Map(fs.readFileSync(marks, "utf8").trim().split("\n").map((l) => l.split(" ") as [string, string]));
  return Object.fromEntries(steps.map((s, i) => [s.id, sha.get(`:${i + 1}`)!]));
}

const LIB = noise("lib");
/** The C1 version with a few bytes changed: against the C1 blob it is a tiny delta. */
const edited = (tag: string): string => `${LIB.slice(0, 4_000)}${tag}${LIB.slice(4_000 + tag.length)}`;

/** main: C1 .. C9; `lib.txt` is replaced at C3. F forks at C1, M merges it on top of C9. */
const BASE: Step[] = [
  { id: "C1", files: { "lib.txt": LIB, "a.txt": "1\n" } },
  { id: "C2", parents: ["C1"], files: { "a.txt": "2\n" } },
  { id: "C3", parents: ["C2"], files: { "lib.txt": noise("replaced"), "a.txt": "3\n" } },
  ...[4, 5, 6, 7, 8, 9].map((n) => ({ id: `C${n}`, parents: [`C${n - 1}`], files: { "a.txt": `${n}\n` } })),
  { id: "F", parents: ["C1"], files: { "lib.txt": edited("fork") } },
  { id: "M", parents: ["C9", "F"] },
];

let C: Record<string, string> = {};

/** The origin, an empty store, and a workspace that holds all of the history. No ref of the save exists yet. */
function build(opts: { unpackLimit?: number; extra?: Step[]; steps?: Step[] } = {}): void {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "old-fork-"));
  vi.stubEnv("WORKTREE_ROOT", path.join(root, "worktrees"));
  origin = path.join(root, "origin");
  store = path.join(root, "stores", `${WS}.git`);
  ws = path.join(root, "ws");
  fs.mkdirSync(path.join(root, "stores"));
  git(root, "init", "-q", "-b", "main", origin);
  C = history(origin, [...(opts.steps ?? BASE), ...(opts.extra ?? [])]);
  git(root, "init", "-q", "--bare", store);
  for (const [k, v] of [["receive.shallowUpdate", "true"], ["receive.advertisePushOptions", "true"], ["gc.auto", "0"]]) {
    git(store, "config", k, v);
  }
  if (opts.unpackLimit !== undefined) git(store, "config", "receive.unpackLimit", String(opts.unpackLimit));
  git(root, "init", "-q", "-b", "main", ws);
  git(ws, "fetch", "-q", `file://${origin}`, "+refs/heads/h/*:refs/remotes/h/*");
}

/** An earlier save: `sha` into `storeRef` from a clone that holds `depth` commits of it. */
function seedStore(sha: string, storeRef: string, depth: number): void {
  const dir = fs.mkdtempSync(path.join(root, "seed-"));
  git(origin, "update-ref", "refs/heads/seed", sha);
  git(root, "clone", "-q", "--bare", "--depth", String(depth), "--branch", "seed", `file://${origin}`, path.join(dir, "c"));
  git(path.join(dir, "c"), "push", "-q", "--force", `file://${store}`, `${sha}:${storeRef}`);
}

const setHead = (name: string, sha: string): string => git(ws, "update-ref", `refs/heads/${name}`, sha);
const shallowOf = (gitDir: string): string[] => {
  const f = path.join(gitDir, "shallow");
  return fs.existsSync(f) ? fs.readFileSync(f, "utf8").split("\n").filter(Boolean).sort() : [];
};
const has = (dir: string, obj: string): boolean => {
  try {
    git(dir, "cat-file", "-e", obj);
    return true;
  } catch {
    return false;
  }
};
const storeRefs = (): Record<string, string> =>
  Object.fromEntries(
    git(store, "for-each-ref", "--format=%(refname) %(objectname)")
      .split("\n")
      .filter(Boolean)
      .map((l) => l.split(" ") as [string, string]),
  );
/** Throws when the store is damaged. */
const fsckStore = (): string => git(store, "fsck", "--full", "--strict", "--no-dangling");

/** A workspace that holds only `depth` commits of each `[commit, depth]`, instead of the full one of `build`. */
function shallowWs(tips: Array<[sha: string, depth: number]>): void {
  fs.rmSync(ws, { recursive: true });
  git(root, "init", "-q", "-b", "main", ws);
  git(origin, "config", "uploadpack.allowAnySHA1InWant", "true");
  tips.forEach(([sha, depth], i) =>
    git(ws, "fetch", "-q", "--depth", String(depth), `file://${origin}`, `+${sha}:refs/remotes/s/${i}`),
  );
}

type Call = { args: string[]; cut: readonly string[] | undefined; opts: GitDataTransportOpts; kind: string };
let calls: Call[] = [];
/** A row's stand-in for one transport call. `real` runs it; `undefined` means: run it as usual. */
let hook: ((c: Call, real: () => Buffer) => Buffer | undefined) | undefined;

/** One word per call: `ls-remote`, `fetch`, `helper`, `delete`, `rescue`, or `push <refs>`. */
function kindOf(args: string[]): string {
  if (args[0] !== "push") return args[0];
  const specs = args.filter((a) => !a.startsWith("-") && a.includes(`:${NS}`));
  if (specs.length === 1 && specs[0] === `:${CARRY}`) return "delete";
  if (specs.length === 1 && specs[0].endsWith(`:${CARRY}`)) return "helper";
  if (args.includes("--atomic")) return "rescue";
  return `push ${specs.map((a) => a.slice(a.indexOf(NS) + NS.length)).join(" ")}`;
}
const kinds = () => calls.map((c) => c.kind);
const cuts = () => calls.filter((c) => c.kind === "helper").map((c) => c.cut && [...c.cut].sort());

/** How git's refusal reaches the code: an error with git's stderr and no more. */
const gitError = (stderr: string, more: object = {}) => Object.assign(new Error("Command failed: git push"), { stderr, code: 1, ...more });
const TIMED_OUT = { code: null, killed: true, signal: "SIGTERM" };
const LOCKED = "remote: fatal: shallow file has changed since we read it\n";

const reportsOf = (op: string) =>
  H.report.mock.calls.filter((c) => (c[1] as { op?: string }).op === op).map((c) => ({ err: c[0], extra: (c[1] as { extra: object }).extra }));
const confirmed = () => H.warn.mock.calls.filter((c) => c[1] === "git-data store save confirmed").map((c) => c[0]);
const TWO_HASHES = { workspaceIdHash: expect.any(String), worktreeIdHash: expect.any(String) };

/**
 * A save that used the helper as intended: exactly this cut, today's pushes without a file, one delete with an empty one,
 * no second listing, no retry, no report. A repair would hide a broken first helper, so the whole sequence is compared.
 */
function expectOneHelper(cut: string[] | undefined, pushes: string[]): void {
  expect(kinds()).toEqual(["ls-remote", "helper", ...pushes, "delete"]);
  expect(cuts()).toEqual([cut && [...cut].sort()]);
  expect(calls.at(-1)!.cut).toEqual([]);
  for (const c of calls) if (c.kind !== "helper" && c.kind !== "delete") expect(c.opts).not.toHaveProperty("shallowBoundaries");
  expect(H.report.mock.calls).toEqual([]);
  expect(storeRefs()).not.toHaveProperty(CARRY);
  fsckStore();
  const other = H.warn.mock.calls.filter((c) => !/^(git-data store save confirmed|git_data_replication_success=1 transient_retried=0)$/.test(c[1]));
  expect(other).toEqual([]);
  expect(confirmed()).toEqual(cut === undefined ? [] : [TWO_HASHES]);
}

const local = (args: string[], transportOpts: GitDataTransportOpts): Buffer =>
  runGitDataLocal(args, { exec: execFileSync, transportOpts, storesRoot: path.join(root, "stores"), fixtureRoot: root, gitFixtureEnv });

const run = () => replicateToGitData({ workspacePath: ws, workspaceId: WS, worktreeId: WT, leaseGeneration: 1, userId: WT });

beforeEach(() => {
  calls = [];
  hook = undefined;
  __resetSaveShutdownForTest();
  H.warn.mockReset();
  H.localGit.mockReset();
  H.report.mockReset();
  H.rpc.mockReset().mockResolvedValue({ data: true, error: null });
  H.provision.mockReset().mockResolvedValue(Buffer.from(""));
  H.transport.mockReset().mockImplementation(async (...a: unknown[]) => {
    const [args, , , opts] = a as [string[], string, string, GitDataTransportOpts];
    const c: Call = { args, cut: opts.shallowBoundaries, opts, kind: kindOf(args) };
    calls.push(c);
    const real = () => local(args, opts);
    return hook?.(c, real) ?? real();
  });
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", PIN);
  vi.stubEnv("GIT_DATA_SSH_HOST", "");
});

afterEach(() => {
  vi.unstubAllEnvs();
  if (root) fs.rmSync(root, { recursive: true, force: true });
  root = "";
});

// Small packs are unpacked loose, larger ones go through index-pack (production's had 7,082 objects): two paths in git.
describe.each([
  { path: "unpack-objects", unpackLimit: undefined },
  { path: "index-pack", unpackLimit: 1 },
])("a merge from a fork below the store's start, through $path", ({ unpackLimit }) => {
  beforeEach(() => {
    build({ unpackLimit });
    seedStore(C.C9, `${NS}heads/main`, 5);
    setHead("main", C.M);
    // the fixture itself: the store starts at C5 and lacks the fork point, the workspace holds everything
    expect(shallowOf(store)).toEqual([C.C5]);
    expect(has(store, C.C1)).toBe(false);
    expect(has(store, git(ws, "rev-parse", `${C.C1}:lib.txt`))).toBe(false);
    expect(shallowOf(path.join(ws, ".git"))).toEqual([]);
  });

  it("(a) control: git alone cannot do it, the store refuses the push and no ref moves", () => {
    const before = storeRefs();
    const argv = gitDataLeasedPushArgv(gitDataRemoteUrl(WS), [{ sha: C.M, storeRef: `${NS}heads/main`, expect: C.C9 }]);
    expect(() => local(argv, { cwd: ws })).toThrow(/unresolved delta/);
    expect(storeRefs()).toEqual(before);
  });

  it("(b) the save lands", async () => {
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(storeRefs()).toEqual({ [`${NS}heads/main`]: C.M });
    expect(shallowOf(store)).toEqual([C.C1, C.C5].sort()); // one new boundary, the fork point
    expectOneHelper([C.C9, C.C1], ["push heads/main"]);
  });
});

/** Forks at C2 and C3, a commit on C9, and merges of the forks. */
const MORE: Step[] = [
  { id: "F2", parents: ["C2"], files: { "lib.txt": edited("two") } },
  { id: "F3", parents: ["C3"], files: { "b.txt": "3\n" } },
  { id: "F1top", parents: ["F"], files: { "b.txt": "top\n" } },
  { id: "L", parents: ["C9"], files: { "a.txt": "10\n" } },
  { id: "M2", parents: ["C9", "F2"] },
];
/** Store: own main at C9, starting at C5. Workspace: everything. */
const usual = (): void => {
  build({ extra: MORE });
  seedStore(C.C9, MAIN, 5);
};

describe("which saves need the helper, and with which cut", () => {
  it("three heads with a fork point each, a branch on top of one, a linear one and a tag on a blob: all land at once", async () => {
    usual();
    for (const [n, c] of [["main", "C9"], ["f1", "F"], ["f2", "F2"], ["f3", "F3"], ["top", "F1top"], ["lin", "L"]]) setHead(n, C[c]);
    const blob = git(ws, "rev-parse", `${C.C1}:a.txt`);
    git(ws, "update-ref", "refs/tags/blob", blob);
    await run();
    expect(storeRefs()).toEqual({
      [MAIN]: C.C9,
      ...Object.fromEntries(Object.entries({ f1: C.F, f2: C.F2, f3: C.F3, top: C.F1top, lin: C.L }).map(([n, c]) => [`${NS}heads/${n}`, c])),
      [`${NS}tags/blob`]: blob,
    });
    expect(shallowOf(store)).toEqual([C.C1, C.C2, C.C3, C.C5].sort());
    expectOneHelper([C.C9, C.C1, C.C2, C.C3], ["push heads/f1 heads/f2 heads/f3 heads/lin heads/top tags/blob"]);
  });

  it("a head forked below the store's start that is not merged with the store's tip: the tip is in the cut too", async () => {
    usual();
    setHead("main", C.C9);
    setHead("x", C.F);
    await run();
    expect(storeRefs()).toEqual({ [MAIN]: C.C9, [`${NS}heads/x`]: C.F });
    expectOneHelper([C.C9, C.C1], ["push heads/x"]);
  });

  it.each([
    { how: "a peer's branch, full store", depth: 99, tag: false },
    { how: "a peer's branch, shallow store", depth: 5, tag: false },
    { how: "a peer's annotated tag that the workspace lacks", depth: 5, tag: true },
  ])("the edge is the tip of $how, and that ref moves before the push", async ({ depth, tag }) => {
    build({ extra: MORE });
    seedStore(C.C9, PEER_MAIN, depth);
    const peerRef = tag ? PEER_MAIN.replace("heads/main", "tags/t") : PEER_MAIN;
    if (tag) {
      git(origin, "tag", "-a", "-m", "t", "t", C.C9);
      git(origin, "push", "-q", `file://${store}`, `refs/tags/t:${peerRef}`);
      git(store, "update-ref", "-d", PEER_MAIN);
    }
    const peerCommit = git(origin, "commit-tree", `${C.C9}^{tree}`, "-p", C.C9, "-m", "peer");
    setHead("main", C.L);
    hook = (c) => {
      if (c.kind === "helper") git(origin, "push", "-q", "--force", `file://${store}`, `${peerCommit}:${peerRef}`);
      return undefined;
    };
    await run();
    expect(has(ws, peerCommit)).toBe(false);
    expect(storeRefs()).toEqual({ [peerRef]: peerCommit, [MAIN]: C.L });
    expect(shallowOf(store)).toEqual(depth === 99 ? [] : [C.C5]);
    expectOneHelper([C.C9], ["push heads/main"]);
  });

  it("a store with full history keeps every commit", async () => {
    build({ extra: MORE });
    seedStore(C.C9, MAIN, 99);
    setHead("main", C.M);
    await run();
    expect(shallowOf(store)).toEqual([]);
    expect(git(store, "rev-list", "--count", C.M)).toBe("11");
    expectOneHelper([C.C9, C.C1], ["push heads/main"]);
  });

  it("a fork inside the store's range adds no boundary", async () => {
    build({ extra: [{ id: "I", parents: ["C7"], files: { "b.txt": "i\n" } }, { id: "MI", parents: ["C9", "I"] }] });
    seedStore(C.C9, MAIN, 5);
    setHead("main", C.MI);
    await run();
    expect(shallowOf(store)).toEqual([C.C5]);
    expectOneHelper([C.C9, C.C7], ["push heads/main"]);
  });

  it("boundaries of the workspace itself are in the cut, and its own shallow file does not change", async () => {
    usual();
    shallowWs([[C.L, 3], [C.F1top, 2]]); // starts at C8 and at F
    setHead("main", C.L);
    setHead("top", C.F1top);
    const own = path.join(ws, ".git", "shallow");
    const before = fs.readFileSync(own);
    expect(shallowOf(path.join(ws, ".git"))).toEqual([C.C8, C.F].sort());
    await run();
    expect(fs.readFileSync(own).equals(before)).toBe(true);
    expect(storeRefs()).toEqual({ [MAIN]: C.L, [`${NS}heads/top`]: C.F1top });
    expectOneHelper([C.C9, C.C8, C.F], ["push heads/main heads/top"]);
  });

  it("a first save of five branches with a boundary each lands in one save: a helper without a file", async () => {
    usual();
    git(store, "update-ref", "-d", MAIN);
    fs.rmSync(path.join(store, "shallow"));
    const tips = { b1: C.C9, b2: C.F, b3: C.F2, b4: C.F3, b5: C.C4 };
    shallowWs(Object.values(tips).map((c) => [c, 1]));
    for (const [n, c] of Object.entries(tips)) setHead(n, c);
    const before = shallowOf(path.join(ws, ".git"));
    expect(before).toHaveLength(5);
    await run();
    expect(storeRefs()).toEqual(Object.fromEntries(Object.entries(tips).map(([n, c]) => [`${NS}heads/${n}`, c])));
    expect(shallowOf(path.join(ws, ".git"))).toEqual(before);
    expectOneHelper(undefined, ["push heads/b1 heads/b2 heads/b3 heads/b4 heads/b5"]);
  });

  it("the first save of a second member whose workspace holds only a peer's tip", async () => {
    usual();
    git(store, "update-ref", PEER_MAIN, C.C9);
    git(store, "update-ref", "-d", MAIN);
    shallowWs([[C.L, 2]]);
    setHead("main", C.L);
    await run();
    expect(storeRefs()).toEqual({ [PEER_MAIN]: C.C9, [MAIN]: C.L });
    expectOneHelper([C.C9], ["push heads/main"]);
  });

  it("a linear save is today's save: the same push arguments, only `cwd` and `timeout`, no helper, no proof line", async () => {
    usual();
    setHead("main", C.L);
    await run();
    const options = ["--push-option=lease-gen=1", `--push-option=worktree-id=${WT}`];
    const url = gitDataRemoteUrl(WS);
    expect(calls.map((c) => c.args)).toEqual([
      ["ls-remote", url],
      gitDataLeasedPushArgv(url, [{ sha: C.L, storeRef: MAIN, expect: C.C9 }], options),
    ]);
    for (const c of calls) expect(Object.keys(c.opts).sort()).toEqual(["cwd", "timeout"]);
    expect(confirmed()).toEqual([]);
    expect(storeRefs()).toEqual({ [MAIN]: C.L });
  });
});

describe("tags on commits older than the store", () => {
  const LONG: Step[] = Array.from({ length: 306 }, (_, i) => ({
    id: `D${i}`,
    ...(i === 0 ? {} : { parents: [`D${i - 1}`] }),
    files: { "a.txt": `${i}\n`, "lib.txt": noise(`d${i}`, 200) },
  }));
  const tagged = (depth: number): void => {
    build({ steps: LONG });
    seedStore(C.D304, MAIN, depth);
    setHead("main", C.D305);
    gitRaw(ws, ["update-ref", "--stdin"], Array.from({ length: 300 }, (_, i) => `create refs/tags/t${i} ${C[`D${i}`]}\n`).join(""));
  };
  const landedTags = () => Object.keys(storeRefs()).filter((r) => r.startsWith(`${NS}tags/`)).length;
  const backlog = { err: null, extra: expect.objectContaining({ reason: "push_backlog", carrier: "landed_with_cut", refusal: "missing_objects" }) };

  it("300 of them: the head and 100 tags per save, and the third save is complete", async () => {
    tagged(5);
    for (const landed of [100, 200]) {
      await expect(run()).rejects.toMatchObject({ reason: "push_backlog", backlog: { remaining: 300 - landed } });
      expect(storeRefs()[MAIN]).toBe(C.D305);
      expect(landedTags()).toBe(landed);
    }
    expect(reportsOf("git_data_push_backlog")).toEqual([backlog, backlog]);
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(landedTags()).toBe(300);
    expect(storeRefs()).not.toHaveProperty(CARRY);
    fsckStore();
  });

  it("a store with full history takes them all, with no helper", async () => {
    tagged(999);
    await run();
    expect(landedTags()).toBe(300);
    expect(kinds().map((k) => k.split(" ")[0])).toEqual(["ls-remote", "push", "push"]);
  });

  it("a non-backlog fatal error after a curable overflow refusal reports the fatal refusal, not stale backlogRefusal", async () => {
    tagged(5);
    // Add 60 extra old tags pointing at D200..D259 (all after the first 100 carried commits in lexicographic order),
    // so leftOut has 260 tags (> GIT_DATA_MAX_DIFFERING_REFS=256 -> 2 plain overflow chunks of 256 and 4).
    gitRaw(ws, ["update-ref", "--stdin"], Array.from({ length: 60 }, (_, i) => `create refs/tags/u${String(i).padStart(2, "0")} ${C[`D${200 + i}`]}\n`).join(""));
    let postHelperTagCalls = 0;
    let firstOverflowThrewMissing = false;
    hook = (c, real) => {
      if (!c.kind.startsWith("push tags/") || !calls.some((x) => x.kind === "helper")) return undefined;
      postHelperTagCalls += 1;
      // Call 1 after helper is the Step 2 retry of the 100 carried tags (succeeds);
      // Call 2 is plain overflow chunk 1 (256 leftOut tags -> fails with real missing_objects, setting backlogRefusal);
      // Call 3 is plain overflow chunk 2 (4 leftOut tags -> fails with connection error).
      if (postHelperTagCalls === 2) {
        try {
          real();
        } catch (err) {
          firstOverflowThrewMissing = /unresolved delta|missing necessary objects|Could not read/i.test(String((err as { stderr?: unknown }).stderr ?? ""));
          throw err;
        }
        throw new Error("expected first plain overflow chunk to fail with missing_objects");
      }
      if (postHelperTagCalls === 3) {
        throw gitError("ssh: connect to host 10.0.1.20 port 22: Connection refused\nfatal: Could not read from remote repository.\n", { code: 128 });
      }
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    expect(postHelperTagCalls).toBe(3);
    expect(firstOverflowThrewMissing).toBe(true);
    expect(reportsOf("git_data_replication_push")).toEqual([
      { err: expect.anything(), extra: expect.objectContaining({ refusal: "connection" }) },
    ]);
  });

  it("the 100 snapshots time out: the head has still landed", async () => {
    tagged(5);
    hook = (c) => {
      if (c.kind === "helper") throw gitError("", TIMED_OUT);
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    expect(storeRefs()).toEqual({ [MAIN]: C.D305 });
    expect(reportsOf("git_data_push_cut_failed")).toEqual([{ err: null, extra: expect.objectContaining({ reason: "push_failed" }) }]);
    expect(reportsOf("git_data_replication_push")).toEqual([
      { err: expect.anything(), extra: expect.objectContaining({ carrier: "failed", refusal: "missing_objects" }) },
    ]);
  });
});

describe("when a push fails", () => {
  it("a lock in the store that goes away before the retry: the same helper once more, and the save lands", async () => {
    usual();
    setHead("main", C.M);
    const lock = path.join(store, "shallow.lock");
    hook = (c) => {
      if (c.kind === "helper" && calls.length === 2) fs.writeFileSync(lock, "");
      if (c.kind === "ls-remote" && calls.length === 3) fs.rmSync(lock);
      return undefined;
    };
    await run();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "helper", "push heads/main", "delete"]);
    expect(calls[3].args).toEqual(calls[1].args);
    expect(storeRefs()).toEqual({ [MAIN]: C.M });
    expect(H.report.mock.calls).toEqual([]);
  });

  it("a lock that stays: the save ends as today, and the report says store_shallow_locked", async () => {
    usual();
    // M2 forks at C2 (non-root): even though receive-pack unpacks the failed helper's pack before locking `shallow`,
    // C2's parent C1 is still missing from the store, so the fallback plain push is refused too.
    setHead("main", C.M2);
    fs.writeFileSync(path.join(store, "shallow.lock"), "");
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "helper", "push heads/main"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.C9 });
    expect(reportsOf("git_data_push_cut_failed")).toEqual([{ err: null, extra: expect.objectContaining({ reason: "store_shallow_locked" }) }]);
    expect(confirmed()).toEqual([]);
  });

  it("`shallow file has changed` on a push of a head: one helper, then that push once more", async () => {
    usual();
    setHead("main", C.L);
    hook = (c) => {
      if (c.kind.startsWith("push") && calls.length === 2) throw gitError(LOCKED);
      return undefined;
    };
    await run();
    expect(kinds()).toEqual(["ls-remote", "push heads/main", "ls-remote", "helper", "push heads/main", "delete"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.L });
  });

  it("another session moves the head while the repair runs: its tip survives", async () => {
    usual();
    setHead("main", C.L);
    const other = git(origin, "commit-tree", `${C.C9}^{tree}`, "-p", C.C9, "-m", "other");
    hook = (c) => {
      if (!c.kind.startsWith("push") || calls.length !== 2) return undefined;
      git(origin, "push", "-q", "--force", `file://${store}`, `${other}:${MAIN}`);
      throw gitError(LOCKED);
    };
    await expect(run()).rejects.toMatchObject({ reason: "store_moved" });
    expect(storeRefs()[MAIN]).toBe(other);
  });

  it("one repair per save: a second refusal ends it", async () => {
    usual();
    setHead("main", C.M);
    gitRaw(ws, ["update-ref", "--stdin"], Array.from({ length: 300 }, (_, i) => `create refs/tags/t${i} ${C.C9}\n`).join(""));
    let groups = 0;
    hook = (c) => {
      if (c.kind.startsWith("push") && [1, 3].includes(++groups)) throw gitError(LOCKED); // the first try of each group
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    expect(kinds().map((k) => k.split(" ")[0])).toEqual(["ls-remote", "helper", "push", "ls-remote", "helper", "push", "push"]);
  });

  it.each(["helper", "push heads/main"])("no connection on `%s`: the save stops there", async (at) => {
    usual();
    setHead("main", at === "helper" ? C.M : C.L);
    hook = (c) => {
      if (c.kind === at) throw gitError("ssh: connect to host 10.0.1.20 port 22: Connection refused\r\nfatal: Could not read from remote repository.\n", { code: 128 });
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", at]);
    expect(reportsOf("git_data_push_cut_failed")).toEqual([]);
    expect(reportsOf("git_data_replication_push")).toEqual([
      { err: expect.anything(), extra: expect.objectContaining({ carrier: "none", refusal: "connection" }) },
    ]);
  });

  /** Two heads that each need a helper; the branch names must reach no report. */
  const twoForks = (): void => {
    usual();
    setHead("main", C.M);
    setHead("planted-name", C.M2);
  };
  const failOnce = (match: (args: string[]) => boolean, more: object) => {
    let left = 1;
    H.localGit.mockImplementation((args: string[]) => (match(args) && left-- > 0 ? Promise.reject(gitError("", more)) : undefined));
  };
  const oneReport = (reason: string) => {
    const r = reportsOf("git_data_push_cut_failed");
    expect(r).toEqual([{ err: null, extra: expect.objectContaining({ reason }) }]);
    expect(JSON.stringify(H.report.mock.calls.filter((c) => c[0] === null))).not.toMatch(/planted-name|old-fork-|refs\//);
  };

  it.each([
    { how: "its planning times out", reason: "plan_failed", fail: () => failOnce((a) => a.includes("--boundary"), TIMED_OUT) },
    { how: "its planning prints too much", reason: "plan_failed", fail: () => failOnce((a) => a.includes("--boundary"), { code: "ERR_CHILD_PROCESS_STDIO_MAXBUFFER" }) },
    { how: "it cannot be built", reason: "plan_failed", fail: () => failOnce((a) => a.includes("commit-tree"), { code: 128 }) },
  ])("the helper fails because $how: a helper for one head, and that head lands alone", async ({ reason, fail }) => {
    twoForks();
    fail();
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", "ls-remote", "helper", "push heads/main", "push heads/planted-name"]);
    expect(storeRefs()).toMatchObject({ [MAIN]: C.M });
    expect(storeRefs()).not.toHaveProperty(`${NS}heads/planted-name`);
    oneReport(reason);
    expect(reportsOf("git_data_replication_push")).toEqual([{ err: expect.anything(), extra: expect.objectContaining({ carrier: "failed" }) }]);
    calls = [];
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(storeRefs()).toEqual({ [MAIN]: C.M, [`${NS}heads/planted-name`]: C.M2 });
  });

  it("the helper push is refused for another reason: the same, with one report", async () => {
    twoForks();
    hook = (c) => {
      if (c.kind === "helper" && calls.length === 2) throw gitError("remote: fatal: something else\n");
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "helper", "push heads/main", "push heads/planted-name"]);
    expect(storeRefs()).toMatchObject({ [MAIN]: C.M });
    oneReport("push_failed");
  });

  it("a `.git/shallow` line that git accepts and we refuse: no helper at all, and a linear head still lands", async () => {
    usual();
    setHead("main", C.L);
    setHead("planted-name", C.M2);
    fs.writeFileSync(path.join(ws, ".git", "shallow"), `${C.C1.toUpperCase()}\n`);
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", "ls-remote", "push heads/main", "push heads/planted-name"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.L });
    oneReport("plan_failed");
  });

  it("the helper landed although our side timed out: it is used, and nothing is reported", async () => {
    usual();
    setHead("main", C.M);
    hook = (c, real) => {
      if (c.kind !== "helper") return undefined;
      real();
      throw gitError("", TIMED_OUT);
    };
    await run();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "push heads/main", "delete"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.M });
    expect(H.report.mock.calls).toEqual([]);
    expect(confirmed()).toEqual([TWO_HASHES]);
  });

  it("another session moved the helper ref: a failed helper, never `store_moved`", async () => {
    usual();
    setHead("main", C.M);
    hook = (c) => {
      if (c.kind === "helper" && calls.length === 2) git(store, "update-ref", CARRY, C.C9);
      return undefined;
    };
    await run();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "helper", "push heads/main", "delete"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.M });
    oneReport("push_failed");
  });

  it("a checked-out head that always fails: rescue heads go first, and the second head lands on the next save", async () => {
    build({ extra: [...MORE, { id: "U", parents: ["C9"], files: { "u.txt": "saved elsewhere\n" } }] });
    seedStore(C.U, MAIN, 6);
    setHead("main", C.M);
    setHead("x", C.M2);
    hook = (c) => {
      const hasM = c.kind === "helper" && git(ws, "rev-list", "--parents", "-n1", c.args.find((a) => a.endsWith(`:${CARRY}`) && !a.startsWith("-"))!.split(":")[0]).includes(C.M);
      if (hasM || c.kind.includes("heads/main")) throw gitError("remote: fatal: always\n");
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "helper", "rescue", "push heads/main"]);
    calls = [];
    await expect(run()).rejects.toThrow();
    expect(kinds()).toEqual(["ls-remote", "helper", "ls-remote", "helper", "push heads/x", "push heads/main"]);
    expect(storeRefs()).toMatchObject({ [MAIN]: C.U, [`${NS}heads/x`]: C.M2 });
  });

  it("a HostGitRefusedError during helper planning or push stops the save without falling back to a plain push", async () => {
    usual();
    setHead("main", C.M);
    H.localGit.mockImplementation((args: string[]) =>
      args.includes("--boundary") ? Promise.reject(new HostGitRefusedError("git-dir-shape", "symlink")) : undefined,
    );
    await expect(run()).rejects.toBeInstanceOf(HostGitRefusedError);
    expect(kinds()).toEqual(["ls-remote"]);
    expect(reportsOf("git_data_push_cut_failed")).toEqual([]);
  });

  it("the store has too many refs to list: a linear save lands with today's listing (including carry), deletes leftover carry, and does not retry unfiltered listing on transient retry", async () => {
    usual();
    git(origin, "push", "-q", `file://${store}`, `${C.C9}:${CARRY}`);
    setHead("main", C.L);
    let transientOnce = true;
    hook = (c) => {
      if (c.kind === "ls-remote" && c.args.length === 2) throw gitError("", { code: "ERR_CHILD_PROCESS_STDIO_MAXBUFFER" });
      if (c.kind === "push heads/main" && transientOnce) {
        transientOnce = false;
        throw gitError("error: remote failure\n");
      }
      return undefined;
    };
    await run();
    expect(kinds()).toEqual(["ls-remote", "ls-remote", "push heads/main", "ls-remote", "push heads/main", "delete"]);
    expect(calls[1].args.slice(2)).toEqual([`${NS}heads/*`, `${NS}tags/*`, CARRY]);
    expect(calls[3].args.slice(2)).toEqual([`${NS}heads/*`, `${NS}tags/*`, CARRY]);
    expect(storeRefs()).toEqual({ [MAIN]: C.L });
    oneReport("plan_failed");
  });
});

describe("the life of the helper ref", () => {
  /** A save that stops right after its helper landed. */
  const stopped = async (): Promise<string> => {
    usual();
    setHead("main", C.M);
    hook = (c) => {
      if (c.kind.startsWith("push")) throw gitError("fatal: Could not read from remote repository.\n", { code: 128 });
      return undefined;
    };
    await expect(run()).rejects.toThrow();
    hook = undefined;
    calls = [];
    H.report.mockClear();
    const left = storeRefs()[CARRY];
    expect(left).toMatch(/^[0-9a-f]{40}$/);
    return left;
  };

  it("left by a stopped save: the next save lands, removes it and is confirmed", async () => {
    await stopped();
    await run();
    expect(kinds()).toEqual(["ls-remote", "push heads/main", "delete"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.M });
    expect(confirmed()).toEqual([TWO_HASHES]);
    fsckStore();
  });

  it("left, and the next save needs a new helper with other parents", async () => {
    const left = await stopped();
    git(ws, "update-ref", "refs/heads/main", C.M2);
    await run();
    expect(kinds()).toEqual(["ls-remote", "helper", "push heads/main", "delete"]);
    expect(calls[1].args).toContain(`--force-with-lease=${CARRY}:${left}`);
    expect(storeRefs()).toEqual({ [MAIN]: C.M2 });
  });

  it("left, and nothing else needs pushing", async () => {
    await stopped();
    git(ws, "update-ref", "refs/heads/main", C.C9);
    await run();
    expect(kinds()).toEqual(["ls-remote", "delete"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.C9 });
  });

  it("left by another host's copy: deleted, with no proof line", async () => {
    usual();
    const foreign = git(origin, "commit-tree", `${C.C9}^{tree}`, "-p", C.C9, "-m", "foreign");
    git(origin, "push", "-q", `file://${store}`, `${foreign}:${CARRY}`);
    setHead("main", C.L);
    await run();
    expect(storeRefs()).toEqual({ [MAIN]: C.L });
    expect(confirmed()).toEqual([]);
  });

  it("a failed delete keeps the save successful, with one warning", async () => {
    usual();
    setHead("main", C.M);
    hook = (c) => {
      if (c.kind === "delete") throw gitError("", TIMED_OUT);
      return undefined;
    };
    await expect(run()).resolves.toEqual({ status: "replicated" });
    const warned = H.warn.mock.calls.filter((c) => (c[0] as { op?: string }).op === "git_data_helper_ref_delete_failed");
    expect(warned.map((c) => c[0])).toEqual([{ ...TWO_HASHES, op: "git_data_helper_ref_delete_failed", reason: "timeout" }]);
    expect(H.report.mock.calls).toEqual([]);
  });

  it("a delete from a shallow workspace into a store with full history works", async () => {
    usual();
    git(store, "update-ref", "-d", MAIN);
    fs.rmSync(path.join(store, "shallow"));
    git(origin, "push", "-q", `file://${store}`, `${C.C9}:${MAIN}`, `${C.C9}:${CARRY}`);
    expect(shallowOf(store)).toEqual([]);
    shallowWs([[C.L, 2]]);
    setHead("main", C.L);
    await run();
    expect(kinds()).toEqual(["ls-remote", "push heads/main", "delete"]);
    expect(storeRefs()).toEqual({ [MAIN]: C.L });
    expect(shallowOf(store)).toEqual([]);
    expect(H.warn.mock.calls.filter((c) => (c[0] as { op?: string }).op === "git_data_helper_ref_delete_failed")).toEqual([]);
  });
});

describe("reading back from a store that gained a boundary", () => {
  it.each([[[]], [["--refetch", "--no-auto-maintenance"]]])("the check's fetch %j leaves a workspace with full history full", async (more) => {
    usual();
    setHead("main", C.M);
    await run();
    const full = path.join(root, "full");
    git(root, "init", "-q", full);
    git(full, "fetch", "-q", `file://${origin}`, `${C.C9}:refs/heads/main`);
    local(["fetch", ...more, "--no-tags", "--update-shallow", gitDataRemoteUrl(WS), `+${MAIN}:refs/soleur-check/main`], { cwd: full });
    expect(git(full, "rev-parse", "refs/soleur-check/main")).toBe(C.M);
    expect(fs.existsSync(path.join(full, ".git", "shallow"))).toBe(false);
    expect(git(full, "rev-list", "--count", C.M)).toBe("11");
  });

  it("a fresh clone with the overlay and the deepen step has the same tree and can save again", async () => {
    usual();
    setHead("main", C.M);
    await run();
    fs.rmSync(ws, { recursive: true });
    git(root, "clone", "-q", "--depth", "1", "--branch", "h/C9", `file://${origin}`, ws);
    local(["fetch", "--no-tags", "--update-shallow", gitDataRemoteUrl(WS), `+${NS}heads/*:refs/remotes/git-data/*`], { cwd: ws });
    git(ws, "fetch", "-q", "--deepen=50", "origin");
    git(ws, "checkout", "-q", "-B", "main", C.M);
    git(ws, "branch", "-q", "-D", "h/C9");
    expect(git(ws, "rev-parse", "HEAD^{tree}")).toBe(git(origin, "rev-parse", `${C.M}^{tree}`));
    expect(git(ws, "status", "--porcelain")).toBe("");
    const next = git(ws, "commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "next");
    setHead("main", next);
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(storeRefs()).toEqual({ [MAIN]: next });
    fsckStore();
  });
});

describe("a shutdown while a save uses the helper", () => {
  const marked = () => hasGitDataMarker("backup-pending", WS, WT);
  const pages = () => H.report.mock.calls.filter((c) => (c[1] as { feature?: string }).feature === "git-data-availability").length;
  const shutdownAt = (kind: string, before: () => void = () => {}): { count: number } => {
    const seen = { count: -1 };
    hook = (c) => {
      if (c.kind === kind && seen.count < 0) {
        before();
        seen.count = failWaitingSavesForShutdown();
      }
      return undefined;
    };
    usual();
    setHead("main", C.M);
    return seen;
  };

  it("during the helper push: the marker and one page, and the marker stays when the save completes", async () => {
    const seen = shutdownAt("helper");
    await expect(run()).resolves.toEqual({ status: "replicated" });
    expect(seen.count).toBe(1);
    expect(marked()).toBe(true);
    expect(pages()).toBe(1);
  });

  it("before the first helper push: the save is marked at once", async () => {
    const seen = shutdownAt("ls-remote");
    let atHelper = false;
    const shut = hook!;
    hook = (c, real) => {
      if (c.kind === "helper") atHelper = marked();
      return shut(c, real);
    };
    await run();
    expect(seen.count).toBe(0); // a save that is only checking the store is not waiting
    expect(atHelper).toBe(true);
    expect(marked()).toBe(true);
    expect(pages()).toBe(1);
  });

  it("during the delete: the save has landed, so there is no marker and no page", async () => {
    const seen = shutdownAt("delete");
    await run();
    expect(seen.count).toBe(0);
    expect(marked()).toBe(false);
    expect(pages()).toBe(0);
  });

  it("a second save that starts during the shutdown keeps its protection while it runs", async () => {
    shutdownAt("helper");
    const shut = hook!;
    let second: ReturnType<typeof run> | undefined;
    const atListing: boolean[] = [];
    hook = (c, real) => {
      const r = shut(c, real);
      if (c.kind === "helper") second ??= run();
      if (c.kind === "ls-remote") atListing.push(marked());
      return r;
    };
    await run();
    await second;
    expect(atListing).toEqual([false, true]);
  });

  it("an erased workspace gets no marker", async () => {
    const seen = shutdownAt("helper", () => writeWorkspaceErasureTombstone(WS));
    await run();
    expect(seen.count).toBe(0);
    expect(marked()).toBe(false);
  });
});

describe("through the real gitWithPrivateKeyAuth, with an `ssh` that runs git-receive-pack on the local store", () => {
  beforeEach(async () => {
    usual();
    const bin = path.join(root, "bin");
    fs.mkdirSync(bin);
    // like sshd: the remote command runs on the store's side, and the far side keeps reading after git has gone
    const script = `#!/bin/sh
if [ "$1" = -Q ]; then printf '%s\\n' mlkem768x25519-sha256 curve25519-sha256; exit 0; fi
for cmd; do :; done
sh -c "$(printf %s "$cmd" | sed "s#/mnt/git-data/repositories/#${root}/stores/#")"; s=$?
exec >/dev/null; cat; exit $s
`;
    fs.writeFileSync(path.join(bin, "ssh"), script, { mode: 0o755 });
    vi.stubEnv("PATH", `${bin}:${process.env.PATH}`);
    vi.stubEnv("HOME", root);
    const real = await vi.importActual<typeof import("../server/git-auth")>("../server/git-auth");
    H.transport.mockImplementation((...a: Parameters<typeof real.gitWithPrivateKeyAuth>) => {
      calls.push({ args: a[0], cut: a[3]?.shallowBoundaries, opts: a[3] ?? {}, kind: kindOf(a[0]) });
      return real.gitWithPrivateKeyAuth(...a);
    });
  });

  it("the save lands, and no temporary file stays", async () => {
    setHead("main", C.M);
    await run();
    expect(storeRefs()).toEqual({ [MAIN]: C.M });
    expectOneHelper([C.C9, C.C1], ["push heads/main"]);
    expect(fs.readdirSync(root).filter((f) => f.startsWith(".git-transport-"))).toEqual([]);
  });

  it("the store refuses the same push without a helper, and the reason is read from git's own text", async () => {
    setHead("main", C.M);
    H.localGit.mockImplementation((args: string[]) => (args.includes("commit-tree") ? Promise.reject(gitError("", { code: 128 })) : undefined));
    await expect(run()).rejects.toThrow();
    expect(reportsOf("git_data_replication_push")).toEqual([
      { err: expect.anything(), extra: expect.objectContaining({ carrier: "failed", refusal: "missing_objects" }) },
    ]);
  });

  it.each([
    ["push.recurseSubmodules", "only"],
    ["push.followTags", "true"],
    ["push.gpgSign", "true"],
  ])("a workspace with %s=%s: the refs are in the store", async (key, value) => {
    git(ws, "config", key, value);
    git(ws, "tag", "-a", "-m", "v", "v", C.M);
    setHead("main", C.M);
    await run();
    expect(storeRefs()).toEqual({ [MAIN]: C.M, [`${NS}tags/v`]: git(ws, "rev-parse", "refs/tags/v") });
  });

  it("a planted identity, commit encoding and commit-graph do not reach the helper commit", async () => {
    for (const [k, v] of [["committer.name", "planted"], ["author.name", "planted"], ["user.name", "planted"], ["i18n.commitEncoding", "latin1"]]) git(ws, "config", k, v);
    // a commit-graph that says F's parent is C9, with a valid checksum: read, it hides the fork point
    git(ws, "commit-graph", "write", "--reachable", "--no-progress");
    const file = path.join(ws, ".git", "objects", "info", "commit-graph");
    const graph = fs.readFileSync(file);
    const ids = Object.values(C).sort();
    let at = 8;
    while (graph.toString("latin1", at, at + 4) !== "CDAT") at += 12;
    const data = Number(graph.readBigUInt64BE(at + 4));
    graph.writeUInt32BE(ids.indexOf(C.C9), data + ids.indexOf(C.F) * 36 + 20);
    createHash("sha1").update(graph.subarray(0, -20)).digest().copy(graph, graph.length - 20);
    fs.chmodSync(file, 0o644);
    fs.writeFileSync(file, graph);
    expect(git(ws, "rev-parse", `${C.F}^`)).toBe(C.C9); // the lie works

    setHead("main", C.M);
    await run();
    expectOneHelper([C.C9, C.C1], ["push heads/main"]);
    const helper = calls[1].args.find((a) => a.endsWith(`:${CARRY}`) && !a.startsWith("-"))!.split(":")[0];
    const raw = git(ws, "cat-file", "commit", helper);
    expect(raw).toMatch(/^author soleur <noreply@localhost> /m);
    expect(raw).toMatch(/^committer soleur <noreply@localhost> /m);
    expect(raw).not.toMatch(/planted|^encoding/m);
  });
});

describe("random histories, pushed for real", () => {
  /** mulberry32: a fixed seed gives a fixed history. */
  const random = (seed: number) => () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4_294_967_296;
  };

  it("25 of them: every ref lands, the store stays valid, no retry, no report", { timeout: 600_000 }, async () => {
    let helped = 0;
    for (let seed = 1; seed <= 25; seed++) {
      const r = random(seed);
      const int = (n: number) => Math.floor(r() * n);
      const n = 5 + int(12);
      const states: string[][] = [];
      const steps: Step[] = [];
      for (let i = 0; i < n; i++) {
        const parents = i === 0 || r() < 0.06 ? [] : [Math.max(0, i - 1 - Math.floor(-Math.log(1 - r()) / 0.6))];
        if (parents.length > 0 && i > 2 && r() < 0.35) {
          const second = Math.max(0, i - 1 - int(9));
          if (second !== parents[0]) parents.push(second);
        }
        const state = parents.length > 0 ? [...states[parents[0]]] : [0, 1, 2, 3].map((k) => noise(`${seed}-${k}`, 2_400));
        const k = int(4);
        state[k] = r() < 0.85 ? `${state[k].slice(0, 900)}e${i}${state[k].slice(900)}` : noise(`${seed}-${i}`, 2_400);
        states.push(state);
        steps.push({ id: `N${i}`, parents: parents.map((p) => `N${p}`), files: Object.fromEntries(state.map((c, f) => [`f${f}`, c])) });
      }
      build({ steps, ...(r() < 0.5 ? { unpackLimit: 1 } : {}) });
      // the store: one to three earlier saves of some depth, the member's own or a peer's
      for (let j = 0; j <= int(3); j++) {
        seedStore(C[`N${int(n)}`], `${r() < 0.5 ? NS : PEER_MAIN.replace("heads/main", "")}heads/r${j}`, [1, 1, 2, 3, 99][int(5)]);
      }
      const why = `seed ${seed}`;
      fsckStore();
      const full = shallowOf(store).length === 0;
      if (r() < 0.35) shallowWs([[C[`N${int(n)}`], 1 + int(5)], [C[`N${int(n)}`], 1 + int(5)]]);
      const wsFull = shallowOf(path.join(ws, ".git")).length === 0;
      const here = Object.values(C).filter((c) => has(ws, c));
      const wanted: Record<string, string> = {};
      for (let i = 0; i <= int(3); i++) setHead(`x${i}`, (wanted[`${NS}heads/x${i}`] = here[int(here.length)]));
      const before = git(store, "rev-list", "--all").split("\n");
      const storeTipsHere = Object.values(storeRefs()).filter((c) => has(ws, c));
      const hasOldAbsent =
        storeTipsHere.length > 0 &&
        Object.values(wanted).some(
          (c) => !has(store, c) && git(ws, "rev-list", c, "--not", ...storeTipsHere) === "",
        );
      calls = [];
      H.warn.mockClear();

      await expect(run(), why).resolves.toEqual({ status: "replicated" });
      expect(storeRefs(), why).toMatchObject(wanted);
      expect(storeRefs(), why).not.toHaveProperty(CARRY);
      fsckStore();
      const after = new Set(git(store, "rev-list", "--all").split("\n"));
      expect(before.filter((c) => !after.has(c)), why).toEqual([]);
      if (full && wsFull) expect(shallowOf(store), why).toEqual([]);
      // An old ref (ancestor of a store tip, absent below the store's shallow boundary) tries plain first by design (D3)
      // and lands on the single repair; every other save needs no second listing. Neither case takes a transient retry.
      expect(kinds().filter((k) => k === "ls-remote").length, why).toBeLessThanOrEqual(hasOldAbsent ? 2 : 1);
      expect(H.warn.mock.calls.some((c) => c[1] === "git-data replication push transient — retrying once"), why).toBe(false);
      expect(H.report.mock.calls, why).toEqual([]);
      if (kinds().includes("helper")) helped++;
      fs.rmSync(root, { recursive: true, force: true });
    }
    expect(helped).toBeGreaterThan(5); // the histories do reach the case
  });
});
