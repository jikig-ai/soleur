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
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ rpc: H.rpc })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

import { gitDataLeasedPushArgv, gitDataRemoteUrl, replicateToGitData } from "../server/git-data-replication";

const WS = "11111111-1111-4111-8111-111111111111";
const WT = "55555555-5555-4555-8555-555555555555";
const NS = `refs/soleur/worktrees/${WT}/`;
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
function build(opts: { unpackLimit?: number; extra?: Step[] } = {}): void {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "old-fork-"));
  vi.stubEnv("WORKTREE_ROOT", path.join(root, "worktrees"));
  origin = path.join(root, "origin");
  store = path.join(root, "stores", `${WS}.git`);
  ws = path.join(root, "ws");
  fs.mkdirSync(path.join(root, "stores"));
  git(root, "init", "-q", "-b", "main", origin);
  C = history(origin, [...BASE, ...(opts.extra ?? [])]);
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

type Call = { args: string[]; cut: readonly string[] | undefined; opts: GitDataTransportOpts };
let calls: Call[] = [];

const local = (args: string[], transportOpts: GitDataTransportOpts): Buffer =>
  runGitDataLocal(args, { exec: execFileSync, transportOpts, storesRoot: path.join(root, "stores"), fixtureRoot: root, gitFixtureEnv });

const run = () => replicateToGitData({ workspacePath: ws, workspaceId: WS, worktreeId: WT, leaseGeneration: 1, userId: WT });

beforeEach(() => {
  calls = [];
  H.report.mockReset();
  H.rpc.mockReset().mockResolvedValue({ data: true, error: null });
  H.provision.mockReset().mockResolvedValue(Buffer.from(""));
  H.transport.mockReset().mockImplementation(async (...a: unknown[]) => {
    const [args, , , opts] = a as [string[], string, string, GitDataTransportOpts];
    calls.push({ args, cut: opts.shallowBoundaries, opts });
    return local(args, opts);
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
    fsckStore();
    expect(shallowOf(store)).toEqual([C.C1, C.C5].sort());
  });
});
