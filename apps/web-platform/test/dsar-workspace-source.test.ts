// #13366 (plan Phase 4, Guard 7): the DSAR export never silently omits workspace files.
//
// `resolveDsarWorkspaceSource` picks where the subject's workspace files come from, and `withDsarWorkspaceSource`
// materializes them (for the git-data store, into `<WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>`) and removes the
// temp dir in a `finally`. The store rows run REAL git: only the authenticated transport (`gitWithPrivateKeyAuth`) is
// replaced, by the shared fake that runs the production fetch argv against a local bare store
// (test/helpers/git-data-local-transport.ts). The retry rows inject the fetch.
//
// Scenario ids follow the plan: (a)-(g), (d2), (d3), (e2); Guard 7 rows 3, 4, 4b, 4c, 5 are named on the row that
// reddens under that mutation.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { runGitDataLocal, type GitDataTransportOpts } from "./helpers/git-data-local-transport";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";

const TEST_PIN = makeEd25519Pin();
const SUBJECT = "4a4a4a4a-4a4a-4a4a-8a4a-4a4a4a4a4a4a"; // solo workspace id == user id (N2)
const WT_OTHER = "5b5b5b5b-5b5b-4b5b-8b5b-5b5b5b5b5b5b";
const THIS_HOST = "web-3";

const gitTransport = vi.fn();
const reportSilentFallback = vi.fn();
const warnSilentFallback = vi.fn();
vi.mock("@/server/git-auth", () => ({
  gitWithPrivateKeyAuth: (...a: unknown[]) => gitTransport(...a),
  sshWithPrivateKeyAuth: vi.fn(async () => Buffer.from("")),
}));
/** Spy over the REAL local git runner (security P3): every materialize verb must carry the job's AbortSignal. */
const localGit = vi.fn();
vi.mock("@/server/workspace-local-git", async (importOriginal) => {
  const real = await importOriginal<typeof import("@/server/workspace-local-git")>();
  return { ...real, runWorkspaceLocalGit: (...a: unknown[]) => localGit(...a) };
});
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ rpc: vi.fn(async () => ({ data: true, error: null })) })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...a: unknown[]) => reportSilentFallback(...a),
  warnSilentFallback: (...a: unknown[]) => warnSilentFallback(...a),
}));

import {
  DSAR_EXPORT_TEMP_MAX_AGE_MS,
  DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS,
  STORE_FETCH_ATTEMPTS,
  WorkspaceSourceUnavailableError,
  classifyStoreFetchError,
  dsarExportTempRoot,
  isStoreRepositoryMissing,
  reapStaleDsarExportTempDirs,
  resolveDsarWorkspaceSource,
  runDsarExportTempReaperOnce,
  withDsarWorkspaceSource,
  type DsarSourceDb,
  type DsarWorkspaceInput,
  type DsarWorkspaceSourceDeps,
} from "@/server/dsar-workspace-source";
import { JOB_HARD_TIMEOUT_MS } from "@/server/dsar-export";
import { EXPORT_FETCH_TIMEOUT_MS, GitDataAuthorizationError, exportFetchRefspec } from "@/server/git-data-client";
import { workspaceTenantDenyRoots } from "@/server/workspace-resolver";

let root = "";
const git = (cwd: string, args: string[]): string =>
  execFileSync("git", args, { cwd, env: gitFixtureEnv(root), encoding: "utf8", stdio: "pipe" }).trim();

// ---- DB fake: the two reads the resolver makes ---------------------------------------------------------------------

interface LeaseRow {
  worktree_id: string;
  host_id: string;
  heartbeat_at: string;
}
let leaseRows: LeaseRow[] = [];
let workspaceRows: { id: string }[] = [];
let leaseError: unknown = null;
let workspaceError: unknown = null;
let memberRows: { user_id: string }[] = [];
let memberError: unknown = null;
/** Every read the fake answered or refused, as `<table>.<column>=<value>`. */
const dbReads: string[] = [];
/**
 * Strict (test-design P2): a read is answered only for the exact (table, select list, column, value) the resolver is
 * meant to make, keyed on the subject's workspace id. Any other argument set (a wrong or shortened select list, a wrong
 * column, a wrong id) gets a PostgREST error, so a resolver that read membership or leases wrongly lands on its
 * fail-closed arm and reddens a row. The select list matters: a lease read without `heartbeat_at` would parse as NaN,
 * and a membership read without `user_id` would count the subject as a co-member.
 */
const SELECT_LISTS: Record<string, string> = {
  worktree_write_lease: "worktree_id, host_id, heartbeat_at",
  workspace_members: "user_id",
  workspaces: "id",
};
const unmodelled = (table: string, column: string) => ({ data: null, error: { message: `fake: unmodelled read ${table}.${column}` } });
const db: DsarSourceDb = {
  from(table: string) {
    return {
      select(columns?: string) {
        return {
          eq: async (column: string, value: string) => {
            dbReads.push(`${table}.${column}=${value}`);
            if (columns !== SELECT_LISTS[table]) {
              return { data: null, error: { message: `fake: unmodelled select ${table}(${String(columns)})` } };
            }
            if (value !== SUBJECT) return unmodelled(table, column);
            if (table === "worktree_write_lease" && column === "workspace_id") {
              return { data: leaseError ? null : leaseRows, error: leaseError };
            }
            if (table === "workspaces" && column === "id") return { data: workspaceError ? null : workspaceRows, error: workspaceError };
            if (table === "workspace_members" && column === "workspace_id") {
              return { data: memberError ? null : memberRows, error: memberError };
            }
            return unmodelled(table, column);
          },
        };
      },
    };
  },
};
/** The fake with one table's select list rewritten: a resolver that dropped or renamed a selected column. */
const withWrongSelect = (target: string, wrongColumns: string): DsarSourceDb => ({
  from(table: string) {
    const sel = db.from(table);
    return { select: (columns: string) => sel.select(table === target ? wrongColumns : columns) };
  },
});
/** The fake with one table's filter column rewritten: a resolver that read that table on the wrong column. */
const withWrongColumn = (target: string, wrongColumn: string): DsarSourceDb => ({
  from(table: string) {
    const sel = db.from(table);
    return {
      select(columns: string) {
        const q = sel.select(columns);
        return { eq: (column: string, value: string) => q.eq(table === target ? wrongColumn : column, value) };
      },
    };
  },
});
const live = (worktree_id: string, host_id: string): LeaseRow => ({ worktree_id, host_id, heartbeat_at: new Date().toISOString() });
const tombstoned = (worktree_id: string, host_id: string): LeaseRow => ({
  worktree_id,
  host_id,
  heartbeat_at: new Date(Date.now() - 60 * 60 * 1000).toISOString(),
});

const noSleep = vi.fn(async () => {});
const deps = (over: Partial<DsarWorkspaceSourceDeps> = {}): DsarWorkspaceSourceDeps => ({
  db,
  hostId: () => THIS_HOST,
  sleep: noSleep,
  random: () => 0.5,
  ...over,
});

// ---- fixtures: roots, a local working copy, a bare store -----------------------------------------------------------

const worktreeRoot = () => path.join(root, "worktrees");
const workspacesRoot = () => path.join(root, "workspaces");
const storePath = () => path.join(root, "stores", `${SUBJECT}.git`);
const exportTempDirs = () => fs.readdirSync(worktreeRoot()).filter((n) => n.startsWith(".dsar-export-"));

function makeLocalCopy(base: string, files: Record<string, string>): string {
  const dir = path.join(base, SUBJECT);
  fs.mkdirSync(dir, { recursive: true });
  for (const [rel, body] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), body);
  }
  return dir;
}

/** Push `files` as one commit to `refs/soleur/worktrees/<wt>/heads/<branch>` of the bare store. */
function pushToStore(wt: string, branch: string, files: Record<string, string>): void {
  const src = path.join(root, `src-${wt}-${branch.replace(/\W/g, "_")}`);
  fs.rmSync(src, { recursive: true, force: true });
  fs.mkdirSync(src);
  git(src, ["init", "-q", "-b", "main"]);
  for (const [rel, body] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(src, rel)), { recursive: true });
    fs.writeFileSync(path.join(src, rel), body);
  }
  git(src, ["add", "-A"]);
  git(src, ["commit", "-q", "-m", "c"]);
  git(src, ["push", "-q", storePath(), `HEAD:refs/soleur/worktrees/${wt}/heads/${branch}`]);
}

/** Every file under each materialized root, as `<archivePrefix><rel>` -> content, read INSIDE the callback. */
function snapshot(ws: DsarWorkspaceInput): Record<string, string> {
  const out: Record<string, string> = {};
  const walk = (dir: string, prefix: string) => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      if (e.isDirectory()) walk(path.join(dir, e.name), `${prefix}${e.name}/`);
      else out[`${prefix}${e.name}`] = fs.readFileSync(path.join(dir, e.name), "utf8");
    }
  };
  for (const r of ws.roots) walk(r.dir, r.archivePrefix);
  return out;
}

beforeEach(() => {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "dsar-ws-source-"));
  fs.mkdirSync(worktreeRoot());
  fs.mkdirSync(workspacesRoot());
  fs.mkdirSync(path.join(root, "stores"));
  git(root, ["init", "-q", "--bare", storePath()]);
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("WORKTREE_ROOT", worktreeRoot());
  vi.stubEnv("WORKSPACES_ROOT", workspacesRoot());
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", TEST_PIN);
  vi.stubEnv("GIT_DATA_SSH_HOST", "");
  gitTransport.mockReset().mockImplementation(async (...a: unknown[]) => {
    const [args, , , opts] = a as [string[], string, string, GitDataTransportOpts];
    return runGitDataLocal(args, {
      exec: execFileSync,
      transportOpts: opts,
      storesRoot: path.join(root, "stores"),
      fixtureRoot: root,
      gitFixtureEnv,
    });
  });
  reportSilentFallback.mockClear();
  warnSilentFallback.mockClear();
  noSleep.mockClear();
  localGit.mockReset().mockImplementation(async (...a: unknown[]) => {
    const real = await vi.importActual<typeof import("@/server/workspace-local-git")>("@/server/workspace-local-git");
    return real.runWorkspaceLocalGit(...(a as Parameters<typeof real.runWorkspaceLocalGit>));
  });
  dbReads.length = 0;
  leaseRows = [];
  workspaceRows = [{ id: SUBJECT }];
  leaseError = null;
  workspaceError = null;
  memberRows = [{ user_id: SUBJECT }];
  memberError = null;
});

afterEach(() => {
  vi.unstubAllEnvs();
  fs.rmSync(root, { recursive: true, force: true });
});

const reportedOps = () => reportSilentFallback.mock.calls.map((c) => (c[1] as { op?: string }).op);

// ---- the decision --------------------------------------------------------------------------------------------------

/** The store verdict: `co` co-member worktrees excluded (null = unknown), `noSaved` = a missing repository is a named skip. */
const store = (co: number | null = 0, noSaved = false) => ({
  kind: "store",
  coMemberWorktrees: co,
  repoMissingMeansNoSavedWorkspace: noSaved,
});

describe("resolveDsarWorkspaceSource — which copy is complete", () => {
  it("(a) no local dir, store enabled → the store", async () => {
    leaseRows = [live(SUBJECT, "web-2")];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store());
  });

  it("(b) Guard 7 row 4: a local dir this host does NOT hold the live lease for → the store, not the stale local tree", async () => {
    makeLocalCopy(worktreeRoot(), { "stale.md": "old" });
    leaseRows = [live(SUBJECT, "web-2")];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store());
  });

  it("(b') a local dir whose only lease is tombstoned (no live owner) → the store", async () => {
    makeLocalCopy(worktreeRoot(), { "x.md": "x" });
    leaseRows = [tombstoned(SUBJECT, THIS_HOST)];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store());
  });

  it("(c) a local dir plus the live lease on this host → the local working copy", async () => {
    const dir = makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "local", path: dir });
  });

  it("(e2) Guard 7 row 4b: this host holds the live lease on one worktree but not the other → the store", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST), live(WT_OTHER, "web-2")];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(1));
    // order-independence: the non-held worktree first
    leaseRows = [live(WT_OTHER, "web-2"), live(SUBJECT, THIS_HOST)];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(1));
  });

  it("(X1) a co-member's lease row, even tombstoned and on this host, keeps the shared local copy out → the store", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST), tombstoned(WT_OTHER, THIS_HOST), tombstoned(WT_OTHER, "web-2")];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(1));
  });

  it("(X1) another member of the workspace keeps the shared local copy out → the store; a membership read error too", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    memberRows = [{ user_id: SUBJECT }, { user_id: WT_OTHER }];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(0));
    memberRows = [{ user_id: SUBJECT }];
    memberError = { message: "boom" };
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(0));
  });

  it("(test-design P2) the fake answers only the reads the resolver is meant to make (table, column, subject id)", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    await resolveDsarWorkspaceSource(SUBJECT, deps());
    expect(dbReads).toEqual([`worktree_write_lease.workspace_id=${SUBJECT}`, `workspace_members.workspace_id=${SUBJECT}`]);
    const r = await db.from("workspace_members").select("user_id").eq("user_id", SUBJECT);
    expect(r.error).toEqual({ message: "fake: unmodelled read workspace_members.user_id" });
    const s = await db.from("worktree_write_lease").select("worktree_id, host_id").eq("workspace_id", SUBJECT);
    expect(s.error).toEqual({ message: "fake: unmodelled select worktree_write_lease(worktree_id, host_id)" });
  });

  it("(test-design P3) a read with the wrong select list is caught: the local copy is not read", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "local", path: expect.any(String) });
    // A lease read without heartbeat_at: the lease set is unknown, so the store is read and the co-member count is unknown.
    expect(
      await resolveDsarWorkspaceSource(SUBJECT, deps({ db: withWrongSelect("worktree_write_lease", "worktree_id, host_id") })),
    ).toEqual(store(null));
    // A membership read without user_id: membership is unknown, so the local copy is not read.
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps({ db: withWrongSelect("workspace_members", "id") }))).toEqual(store(0));
  });

  it("(test-design P2) a membership read on the wrong column is caught: the local copy is not read", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "local", path: expect.any(String) });
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps({ db: withWrongColumn("workspace_members", "user_id") }))).toEqual(store(0));
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    makeLocalCopy(workspacesRoot(), { "keep.md": "k" });
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps({ db: withWrongColumn("workspace_members", "user_id") }))).toEqual({
      kind: "membership_unreadable",
    });
  });

  it("(test-design P2) a lease read on the wrong column is caught: the local copy is not read, the co-member count is unknown", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps({ db: withWrongColumn("worktree_write_lease", "worktree_id") }))).toEqual(
      store(null),
    );
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps({ db: withWrongColumn("worktree_write_lease", "host_id") }))).toEqual(
      store(null),
    );
  });

  it("a lease read error never proves the local copy complete → the store, co-member count unknown", async () => {
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    leaseError = { message: "boom" };
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(null));
  });

  it("(d3) Guard 7 row 4c: store disabled on this host and local files present → the local path is read", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    const dir = makeLocalCopy(workspacesRoot(), { "keep.md": "k" });
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "local", path: dir });
  });

  it("(X1) store disabled, local files present, another member → a named skip (the shared copy cannot be scoped)", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    makeLocalCopy(workspacesRoot(), { "keep.md": "k" });
    memberRows = [{ user_id: SUBJECT }, { user_id: WT_OTHER }];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "none_store_disabled", reason: "shared_with_members" });
    memberError = { message: "boom" };
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "membership_unreadable" });
  });

  it("(d3) store disabled and no local path, the workspace exists → none_store_disabled", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "none_store_disabled", reason: "store_disabled" });
  });

  it("(e) must-PASS: no workspace row, never a lease, no local dir → none (store enabled or not)", async () => {
    workspaceRows = [];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "none" });
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual({ kind: "none" });
    expect(reportSilentFallback).not.toHaveBeenCalled();
  });

  it("(e) a workspace row with no lease and no local dir is NOT none: the store is read (a missing repository = no saved workspace)", async () => {
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(0, true));
  });

  it("(X2) a workspaces read error is never none: the store is read", async () => {
    workspaceRows = [];
    workspaceError = { message: "boom" };
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(0, true));
  });

  it("(X2) a missing repository is a named skip only with no lease row and no local dir", async () => {
    leaseRows = [tombstoned(SUBJECT, "web-2")];
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(0, false));
    leaseRows = [];
    leaseError = { message: "boom" };
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(null, false));
    leaseError = null;
    makeLocalCopy(worktreeRoot(), { "a.md": "a" });
    expect(await resolveDsarWorkspaceSource(SUBJECT, deps())).toEqual(store(0, false));
  });
});

// ---- the store build (real git) ------------------------------------------------------------------------------------

describe("withDsarWorkspaceSource — store build, real git", () => {
  it("(a) Guard 7 row 3: every branch of the subject's own namespace is materialized, rescue tips included", async () => {
    pushToStore(SUBJECT, "main", { "notes/a.md": "subject main" });
    pushToStore(SUBJECT, "feat/x", { "b.md": "subject feat" });
    pushToStore(SUBJECT, "soleur-store-tip-aaaaaaaaaaaa", { "r.md": "rescued" });
    let seen: Record<string, string> = {};
    let source = "";
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async (ws) => {
      source = ws.source;
      seen = snapshot(ws);
    });
    expect(source).toBe("git_data_store");
    expect(seen).toEqual({
      [`workspace/${SUBJECT}/main/notes/a.md`]: "subject main",
      [`workspace/${SUBJECT}/soleur-store-tip-aaaaaaaaaaaa/r.md`]: "rescued",
      [`workspace/${SUBJECT}/feat%2Fx/b.md`]: "subject feat",
    });
    expect(exportTempDirs()).toEqual([]);
  });

  it("(X1, CLO) a co-member's namespace is never fetched or materialized; the count is recorded, no co-member id anywhere", async () => {
    pushToStore(SUBJECT, "main", { "mine.md": "subject" });
    pushToStore(WT_OTHER, "main", { "theirs.md": "co-member" });
    pushToStore(WT_OTHER, "soleur-store-tip-bbbbbbbbbbbb", { "theirs2.md": "co-member rescue" });
    const coMemberTip = git(root, ["--git-dir", storePath(), "rev-parse", `refs/soleur/worktrees/${WT_OTHER}/heads/main`]);
    leaseRows = [tombstoned(SUBJECT, "web-2"), live(WT_OTHER, "web-2")];
    let ws: DsarWorkspaceInput | null = null;
    let files: Record<string, string> = {};
    let exportRefs = "";
    let coMemberObjectFetched = true;
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async (w) => {
      ws = w;
      files = snapshot(w);
      const repo = path.join(worktreeRoot(), exportTempDirs()[0], "repo");
      exportRefs = git(repo, ["for-each-ref", "--format=%(refname)"]);
      try {
        git(repo, ["cat-file", "-e", coMemberTip]);
      } catch {
        coMemberObjectFetched = false;
      }
    });
    expect(files).toEqual({ [`workspace/${SUBJECT}/main/mine.md`]: "subject" });
    expect(ws!.coMemberWorktreesExcluded).toBe(1);
    expect(exportRefs).toBe(`refs/export/${SUBJECT}/heads/main`);
    expect(coMemberObjectFetched).toBe(false);
    // The fetch argv names the subject's namespace only: no worktree wildcard.
    const argv = gitTransport.mock.calls[0][0] as string[];
    expect(argv).toContain(exportFetchRefspec(SUBJECT));
    expect(argv.join(" ")).not.toContain("worktrees/*");
    expect(argv.join(" ")).not.toContain(WT_OTHER);
    const archiveText = JSON.stringify([Object.keys(files), ws!.roots.map((r) => r.archivePrefix), ws!.aliases]);
    expect(archiveText).not.toContain(WT_OTHER);
  });

  it("identical trees are materialized once, under the first label in sorted order; the rest are aliases", async () => {
    pushToStore(SUBJECT, "main", { "same.md": "same" });
    pushToStore(SUBJECT, "zeta", { "same.md": "same" });
    let ws: DsarWorkspaceInput | null = null;
    let files: Record<string, string> = {};
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async (w) => {
      ws = w;
      files = snapshot(w);
    });
    expect(files).toEqual({ [`workspace/${SUBJECT}/main/same.md`]: "same" });
    expect(ws!.aliases).toEqual([{ path: `workspace/${SUBJECT}/zeta/`, same_as: `workspace/${SUBJECT}/main/` }]);
  });

  it("the temp dir is <WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>, mode 0700, inside the tenant deny roots", async () => {
    pushToStore(SUBJECT, "main", { "a.md": "a" });
    let names: string[] = [];
    let mode = 0;
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async () => {
      names = exportTempDirs();
      mode = fs.statSync(path.join(worktreeRoot(), names[0])).mode & 0o777;
    });
    expect(names).toHaveLength(1);
    expect(names[0]).toMatch(new RegExp(`^\\.dsar-export-${SUBJECT}-[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`));
    expect(mode).toBe(0o700);
    expect(dsarExportTempRoot()).toBe(worktreeRoot());
    expect(workspaceTenantDenyRoots()).toContain(worktreeRoot());
  });

  it("(f) Guard 7 row 5: the temp dir is removed after a throw and after an abort", async () => {
    pushToStore(SUBJECT, "main", { "a.md": "a" });
    await expect(
      withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async () => {
        expect(exportTempDirs()).toHaveLength(1);
        throw new Error("archive blew up");
      }),
    ).rejects.toThrow("archive blew up");
    expect(exportTempDirs()).toEqual([]);

    const ac = new AbortController();
    await expect(
      withDsarWorkspaceSource(SUBJECT, ac.signal, deps(), async () => {
        ac.abort(new Error("job_timeout"));
        if (ac.signal.aborted) throw new Error("aborted");
      }),
    ).rejects.toThrow("aborted");
    expect(exportTempDirs()).toEqual([]);
  });

  it("(c) local working copy: the callback reads the local dir, no temp dir, no fetch", async () => {
    const dir = makeLocalCopy(worktreeRoot(), { "a.md": "local" });
    leaseRows = [live(SUBJECT, THIS_HOST)];
    let ws: DsarWorkspaceInput | null = null;
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async (w) => {
      ws = w;
    });
    expect(ws).toEqual({
      source: "local_working_copy",
      roots: [{ dir, archivePrefix: "workspace/" }],
      aliases: [],
      coMemberWorktreesExcluded: 0,
    });
    expect(gitTransport).not.toHaveBeenCalled();
  });

  it("(e) must-PASS: no workspace at all → source none, no Sentry, no fetch", async () => {
    workspaceRows = [];
    let ws: DsarWorkspaceInput | null = null;
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async (w) => {
      ws = w;
    });
    expect(ws).toEqual({ source: "none", roots: [], aliases: [], coMemberWorktreesExcluded: 0 });
    expect(reportSilentFallback).not.toHaveBeenCalled();
    expect(gitTransport).not.toHaveBeenCalled();
  });

  it("(e) a workspace that had a lease but whose store has no repository → workspace_source_unavailable, never none", async () => {
    fs.rmSync(storePath(), { recursive: true, force: true });
    leaseRows = [tombstoned(SUBJECT, "web-2")];
    const fn = vi.fn();
    await expect(withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), fn)).rejects.toBeInstanceOf(
      WorkspaceSourceUnavailableError,
    );
    expect(fn).not.toHaveBeenCalled();
    expect(reportedOps()).toEqual(["dsar-workspace-source-unavailable"]);
    expect(exportTempDirs()).toEqual([]);
  });

  it("(security P3) stock git's 'does not appear to be a git repository' fails closed, even with no lease row and no local dir", async () => {
    // Behind the production wrapper a missing repository always answers the wrapper's refusal; stock git's message there
    // means the path EXISTS but is not a valid repository (corrupt, half-provisioned). The real-git fake answers it here.
    fs.rmSync(storePath(), { recursive: true, force: true });
    const fn = vi.fn();
    await expect(withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), fn)).rejects.toBeInstanceOf(
      WorkspaceSourceUnavailableError,
    );
    expect(fn).not.toHaveBeenCalled();
    expect(gitTransport).toHaveBeenCalledTimes(1); // non_transient: no retry
    expect(reportedOps()).toEqual(["dsar-workspace-source-unavailable"]);
    expect(exportTempDirs()).toEqual([]);
  });

  it("(X2) the production wrapper's missing-repository refusal is the same named skip; any other refusal stays fail-closed", async () => {
    const wrapperMissing = () =>
      Object.assign(new Error("Command failed: git fetch"), {
        stderr:
          "remote: git-data transport: repo does not exist (provision it first): '/mnt/git-data/repositories/x.git'\n" +
          "fatal: Could not read from remote repository.",
      });
    let ws: DsarWorkspaceInput | null = null;
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps({ fetchStore: vi.fn(async () => { throw wrapperMissing(); }) }), async (w) => {
      ws = w;
    });
    expect(ws!.source).toBe("none");
    expect(ws!.reason).toBe("no_saved_workspace");

    const frozen = () =>
      Object.assign(new Error("Command failed: git fetch"), {
        stderr: "remote: git-data transport: store is frozen for cutover (x present) — retry after the cutover (fail-closed)",
      });
    const fn = vi.fn();
    for (const make of [frozen, () => new GitDataAuthorizationError("fetch", "not-member", "denied")]) {
      await expect(
        withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps({ fetchStore: vi.fn(async () => { throw make(); }) }), fn),
      ).rejects.toBeInstanceOf(WorkspaceSourceUnavailableError);
    }
    expect(fn).not.toHaveBeenCalled();
  });

  it("(security P3) the job's AbortSignal reaches all three local git verbs (for-each-ref, read-tree, checkout-index)", async () => {
    pushToStore(SUBJECT, "main", { "a.md": "a" });
    pushToStore(SUBJECT, "feat", { "b.md": "b" });
    const ac = new AbortController();
    await withDsarWorkspaceSource(SUBJECT, ac.signal, deps(), async () => {});
    const calls = localGit.mock.calls as [string[], { signal?: AbortSignal }][];
    const verbs = calls.map(([args]) => args[0]);
    expect(verbs).toEqual(["for-each-ref", "read-tree", "checkout-index", "read-tree", "checkout-index"]);
    for (const [, opts] of calls) expect(opts.signal).toBe(ac.signal);
  });

  it("(X3) the job's AbortSignal and the named fetch bound reach the store transport", async () => {
    pushToStore(SUBJECT, "main", { "a.md": "a" });
    const ac = new AbortController();
    await withDsarWorkspaceSource(SUBJECT, ac.signal, deps(), async () => {});
    const opts = gitTransport.mock.calls[0][3] as { timeout?: number; signal?: AbortSignal };
    expect(opts.signal).toBe(ac.signal);
    expect(opts.timeout).toBe(EXPORT_FETCH_TIMEOUT_MS);
    expect(EXPORT_FETCH_TIMEOUT_MS).toBe(120_000);
  });

  it("(X1) store disabled with another member: a named skip, nothing read; a membership read error fails closed", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    makeLocalCopy(workspacesRoot(), { "shared.md": "s" });
    memberRows = [{ user_id: SUBJECT }, { user_id: WT_OTHER }];
    let ws: DsarWorkspaceInput | null = null;
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), async (w) => {
      ws = w;
    });
    expect(ws).toEqual({ source: "none_store_disabled", reason: "shared_with_members", roots: [], aliases: [], coMemberWorktreesExcluded: null });
    memberError = { message: "boom" };
    const fn = vi.fn();
    await expect(withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), fn)).rejects.toBeInstanceOf(
      WorkspaceSourceUnavailableError,
    );
    expect(fn).not.toHaveBeenCalled();
  });
});

// ---- store failures: retry, fail the job, mirror ------------------------------------------------------------------

describe("withDsarWorkspaceSource — store failures (CTO R-retry)", () => {
  const transient = () =>
    Object.assign(new Error("Command failed: git fetch"), {
      stderr: "ssh: connect to host 10.0.1.20 port 22: Connection timed out\nfatal: Could not read from remote repository.",
    });

  it("(d) a transient failure is retried: 3 attempts, 2 jittered backoffs, then the job fails with no callback", async () => {
    const fetchStore = vi.fn(async () => {
      throw transient();
    });
    const fn = vi.fn();
    const err = await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps({ fetchStore }), fn).catch(
      (e: unknown) => e,
    );
    expect(err).toBeInstanceOf(WorkspaceSourceUnavailableError);
    expect((err as WorkspaceSourceUnavailableError).failureClass).toBe("transient");
    expect(STORE_FETCH_ATTEMPTS).toBe(3);
    expect(fetchStore).toHaveBeenCalledTimes(3);
    expect(noSleep).toHaveBeenCalledTimes(2);
    expect(fn).not.toHaveBeenCalled();
    expect(reportSilentFallback).toHaveBeenCalledTimes(1);
    const opts = reportSilentFallback.mock.calls[0][1] as { op: string; tags: Record<string, string>; extra: Record<string, unknown> };
    expect(opts.op).toBe("dsar-workspace-source-unavailable");
    expect(opts.tags.host).toBe(THIS_HOST);
    expect(opts.tags.failure_class).toBe("transient");
    expect(opts.extra.attempts).toBe(3);
    expect(exportTempDirs()).toEqual([]);
  });

  it("(d) the fetch bounds plus the backoffs stay under 7 minutes even at the widest jitter", async () => {
    const delays: number[] = [];
    const fetchStore = vi.fn(async () => {
      throw transient();
    });
    await withDsarWorkspaceSource(
      SUBJECT,
      new AbortController().signal,
      deps({ fetchStore, random: () => 0.999, sleep: async (ms: number) => void delays.push(ms) }),
      vi.fn(),
    ).catch(() => {});
    expect(delays).toHaveLength(2);
    // three fetch bounds + the backoffs: under 7 minutes in the worst case, far inside the job's own hard timeout
    const worst = STORE_FETCH_ATTEMPTS * EXPORT_FETCH_TIMEOUT_MS + delays.reduce((a, b) => a + b, 0);
    expect(worst).toBeLessThan(7 * 60_000);
    expect(worst).toBeLessThan(JOB_HARD_TIMEOUT_MS);
  });

  it("(d) a transient failure followed by a success builds the export", async () => {
    pushToStore(SUBJECT, "main", { "a.md": "a" });
    let calls = 0;
    const { fetchWorkspaceForExport } = await import("@/server/git-data-client");
    const fetchStore = vi.fn(async (p: Parameters<typeof fetchWorkspaceForExport>[0]) => {
      if (++calls === 1) throw transient();
      return fetchWorkspaceForExport(p);
    });
    let files: Record<string, string> = {};
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps({ fetchStore }), async (w) => {
      files = snapshot(w);
    });
    expect(fetchStore).toHaveBeenCalledTimes(2);
    expect(files).toEqual({ [`workspace/${SUBJECT}/main/a.md`]: "a" });
    expect(reportSilentFallback).not.toHaveBeenCalled();
  });

  for (const [label, make] of [
    ["unauthorized (membership denied)", () => new GitDataAuthorizationError("fetch", "not-member", "denied")],
    [
      "host key mismatch",
      () => Object.assign(new Error("Command failed: git fetch"), { stderr: "Host key verification failed.\nfatal: Could not read from remote repository." }),
    ],
    ["missing transport key", () => new Error("git-data: GIT_TRANSPORT_SSH_PRIVATE_KEY is unset — cannot fetch")],
  ] as const) {
    it(`(d2) non-transient: ${label} → one attempt, no retry, the same failure and Sentry event`, async () => {
      const fetchStore = vi.fn(async () => {
        throw make();
      });
      const err = await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps({ fetchStore }), vi.fn()).catch(
        (e: unknown) => e,
      );
      expect(err).toBeInstanceOf(WorkspaceSourceUnavailableError);
      expect((err as WorkspaceSourceUnavailableError).failureClass).toBe("non_transient");
      expect(fetchStore).toHaveBeenCalledTimes(1);
      expect(noSleep).not.toHaveBeenCalled();
      expect(reportedOps()).toEqual(["dsar-workspace-source-unavailable"]);
    });
  }

  it("no Sentry line carries a path or content from the temp dir (CLO L7(d))", async () => {
    fs.rmSync(storePath(), { recursive: true, force: true });
    leaseRows = [tombstoned(SUBJECT, "web-2")];
    await withDsarWorkspaceSource(SUBJECT, new AbortController().signal, deps(), vi.fn()).catch(() => {});
    const text =
      JSON.stringify(reportSilentFallback.mock.calls) +
      reportSilentFallback.mock.calls.map((c) => (c[0] instanceof Error ? `${c[0].message}\n${c[0].stack}` : "")).join("\n");
    expect(text).not.toContain(root);
    expect(text).not.toContain(".dsar-export-");
    expect(text).not.toContain(SUBJECT);
  });

  it("classifies timeouts and unreachable hosts as transient, everything else as non-transient", () => {
    expect(classifyStoreFetchError(transient())).toBe("transient");
    expect(classifyStoreFetchError(Object.assign(new Error("x"), { killed: true, signal: "SIGTERM" }))).toBe("transient");
    expect(classifyStoreFetchError(Object.assign(new Error("x"), { stderr: "Connection refused" }))).toBe("transient");
    expect(classifyStoreFetchError(Object.assign(new Error("x"), { stderr: "Permission denied (publickey)." }))).toBe("non_transient");
    expect(classifyStoreFetchError(new Error("anything else"))).toBe("non_transient");
  });

  it("(X7) mixed stderr: a refusal printed with transport noise is non-transient (the refusal wins)", () => {
    const mixed = Object.assign(new Error("x"), {
      stderr: "Connection reset by 10.0.1.20 port 22\nHost key verification failed.\nfatal: the remote end hung up unexpectedly",
    });
    expect(classifyStoreFetchError(mixed)).toBe("non_transient");
    const mixed2 = Object.assign(new Error("x"), { stderr: "Connection timed out\nPermission denied (publickey)." });
    expect(classifyStoreFetchError(mixed2)).toBe("non_transient");
  });

  it("(X2) isStoreRepositoryMissing: only a missing repository, never with a refusal, a timeout or no stderr", () => {
    const e = (stderr: string, extra: Record<string, unknown> = {}) => Object.assign(new Error("x"), { stderr, ...extra });
    expect(isStoreRepositoryMissing(e("remote: git-data transport: repo does not exist (provision it first): '/r/x.git'"))).toBe(true);
    // security P3: only the wrapper's refusal; stock git's message means a path that exists but is not a valid repository.
    expect(isStoreRepositoryMissing(e("fatal: '/s/x.git' does not appear to be a git repository"))).toBe(false);
    expect(
      isStoreRepositoryMissing(e("fatal: '/mnt/git-data/repositories/x.git' does not appear to be a git repository\nfatal: Could not read from remote repository.")),
    ).toBe(false);
    expect(classifyStoreFetchError(e("fatal: '/s/x.git' does not appear to be a git repository"))).toBe("non_transient");
    expect(isStoreRepositoryMissing(e("Host key verification failed.\nfatal: '/s/x.git' does not appear to be a git repository"))).toBe(false);
    expect(isStoreRepositoryMissing(e("Permission denied (publickey).\nrepo does not exist (provision it first)"))).toBe(false);
    expect(isStoreRepositoryMissing(e("does not appear to be a git repository", { killed: true, signal: "SIGTERM" }))).toBe(false);
    expect(isStoreRepositoryMissing(e("remote: git-data transport: store is frozen for cutover"))).toBe(false);
    expect(isStoreRepositoryMissing(new Error("does not appear to be a git repository"))).toBe(false);
    expect(isStoreRepositoryMissing(new GitDataAuthorizationError("fetch", "not-member", "denied"))).toBe(false);
  });
});

// ---- the stale temp reaper (CLO L7(b)) -----------------------------------------------------------------------------

describe("reapStaleDsarExportTempDirs", () => {
  it("(X4) a temp dir is gone within 2 h: max age 1 h 45 min plus a 15 min interval, and the age exceeds the job timeout", () => {
    expect(DSAR_EXPORT_TEMP_MAX_AGE_MS).toBe(105 * 60 * 1000);
    expect(DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS).toBe(15 * 60 * 1000);
    expect(DSAR_EXPORT_TEMP_MAX_AGE_MS + DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS).toBeLessThanOrEqual(2 * 60 * 60 * 1000);
    expect(DSAR_EXPORT_TEMP_MAX_AGE_MS).toBeGreaterThan(JOB_HARD_TIMEOUT_MS);
  });

  it("removes only .dsar-export-* dirs older than the max age and counts them", async () => {
    const mk = (name: string, ageMs: number) => {
      const p = path.join(worktreeRoot(), name);
      fs.mkdirSync(p);
      fs.writeFileSync(path.join(p, "f"), "x");
      const t = (Date.now() - ageMs) / 1000;
      fs.utimesSync(p, t, t);
      return p;
    };
    const old = mk(`.dsar-export-${SUBJECT}-11111111-1111-4111-8111-111111111111`, 3 * 60 * 60 * 1000);
    const fresh = mk(`.dsar-export-${SUBJECT}-22222222-2222-4222-8222-222222222222`, 10 * 60 * 1000);
    const unrelated = mk(SUBJECT, 30 * 60 * 60 * 1000);
    expect(await reapStaleDsarExportTempDirs()).toEqual({ removed: 1, errors: 0 });
    expect(fs.existsSync(old)).toBe(false);
    expect(fs.existsSync(fresh)).toBe(true);
    expect(fs.existsSync(unrelated)).toBe(true);
  });

  it("an absent root is an empty sweep, not an error", async () => {
    vi.stubEnv("WORKTREE_ROOT", path.join(root, "absent"));
    expect(await reapStaleDsarExportTempDirs()).toEqual({ removed: 0, errors: 0 });
  });

  it("emits one plain count line (Better Stack) and a Sentry warn only when something was removed", async () => {
    const lines: string[] = [];
    const write = vi.spyOn(process.stdout, "write").mockImplementation((chunk: string | Uint8Array) => {
      lines.push(String(chunk));
      return true;
    });
    try {
      await runDsarExportTempReaperOnce("web-3");
      const p = path.join(worktreeRoot(), `.dsar-export-${SUBJECT}-33333333-3333-4333-8333-333333333333`);
      fs.mkdirSync(p);
      const t = (Date.now() - 3 * 60 * 60 * 1000) / 1000;
      fs.utimesSync(p, t, t);
      await runDsarExportTempReaperOnce("web-3");
    } finally {
      write.mockRestore();
    }
    const counted = lines.filter((l) => l.startsWith("dsar_export_temp_reaper "));
    expect(counted).toHaveLength(2);
    expect(counted[0]).toMatch(/^dsar_export_temp_reaper host=web-3 build=\S+ removed=0 errors=0\n$/);
    expect(counted[1]).toMatch(/^dsar_export_temp_reaper host=web-3 build=\S+ removed=1 errors=0\n$/);
    expect(counted.join("")).not.toContain(root);
    expect(warnSilentFallback).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(warnSilentFallback.mock.calls)).not.toContain(root);
  });
});
