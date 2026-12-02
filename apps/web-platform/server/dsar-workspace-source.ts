// Where a DSAR export reads the subject's workspace files from (#13366, plan Phase 4, Guard 7).
//
// Since the git-data store flip (2026-11-05) the working copy `<WORKTREE_ROOT>/<id>` exists only on the host that last
// ran a session for the workspace, and every redeploy removes it. The export used to read that path alone and returned
// NO workspace files, silently, whenever it was missing. Every completed export now carries exactly one verdict:
//
//   local_working_copy   this host holds the LIVE lease of every live worktree of the workspace (the copy is current,
//                        unsaved edits included), or the store is disabled on this host and the local path exists;
//   git_data_store       otherwise: every `refs/soleur/worktrees/<wt>/heads/*` tip (rescue tips included) is fetched into
//                        `<raw WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (0700) and materialized read-only;
//                        unsaved edits are not included;
//   none                 the subject has no workspace row, never had a lease, and has no local dir;
//   none_store_disabled  the store is disabled on this host and the local path is absent (a named skip).
//
// A store that cannot be read does NOT produce a completed archive (CTO R-retry): a transient failure (unreachable,
// timeout) is retried 3 times with jittered backoff, then the job fails with `workspace_source_unavailable`, one
// `reportSilentFallback` (op `dsar-workspace-source-unavailable`, host tag; Sentry rule dsar_workspace_source_unavailable)
// and the failure email for that reason. A non-transient failure (unauthorized, host key mismatch, missing key or pin,
// no repository) fails the same way without a retry.
//
// The temp dir (CLO L7): under the RAW worktree root, so it is inside the agent sandbox tenant deny
// (`workspaceTenantDenyRoots`), outside the orphan sweep (a dot entry, not a UUID) and outside `/workspaces` readers;
// named with the workspace id so the Art. 17 reap (`reapWorkspaceTenantArtifacts`) finds it by prefix; removed in a
// `finally`; and swept by the stale reaper below after 2 h. No log or Sentry line carries its path or any content: only
// its uuid and a workspace hash prefix.
//
// The subject scope is unchanged: the SOLO/N2 workspace (`workspace_id == user_id`, see `resolveDsarWorkspacePath`), so
// the store fetch is keyed on the same id and never on an active or shared workspace.
import { randomUUID } from "node:crypto";
import { chmod, lstat, mkdir, readdir, rm, stat } from "node:fs/promises";
import { join } from "node:path";

import { createChildLogger } from "./logger";
import { hashUserId, reportSilentFallback, warnSilentFallback } from "./observability";
import { describeHostIdentity, resolveHostId } from "./host-identity";
import { fetchWorkspaceForExport, type ExportFetchResult } from "./git-data-client";
import { isGitDataStoreEnabled, workspacePathForWorkspaceId } from "./workspace-resolver";
import { LEASE_LIVENESS_WINDOW_MS, assertSafeWorktreeId } from "./worktree-write-lease";
import { runWorkspaceLocalGit } from "./workspace-local-git";

const log = createChildLogger("dsar-workspace-source");

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

export type DsarWorkspaceSourceKind = "local_working_copy" | "git_data_store" | "none" | "none_store_disabled";

/** One directory fed to the export's file walk, and the archive prefix its files land under. */
export interface DsarWorkspaceRoot {
  dir: string;
  archivePrefix: string;
}

/** A store label whose tree is identical to an already materialized one (listed in the manifest, not duplicated). */
export interface DsarWorkspaceAlias {
  path: string;
  same_as: string;
}

/** The source verdict handed to the archive builder. `roots` is empty for `none` and `none_store_disabled`. */
export interface DsarWorkspaceInput {
  source: DsarWorkspaceSourceKind;
  roots: DsarWorkspaceRoot[];
  aliases: DsarWorkspaceAlias[];
}

export type DsarWorkspaceDecision =
  | { kind: "local"; path: string }
  | { kind: "store" }
  | { kind: "none" }
  | { kind: "none_store_disabled" };

/** The two reads the resolver makes, structurally (the export passes its service client; tests pass a fake). */
export interface DsarSourceDb {
  from(table: string): {
    select(columns: string): {
      eq(column: string, value: string): PromiseLike<{ data: unknown[] | null; error: unknown }>;
    };
  };
}

export interface DsarWorkspaceSourceDeps {
  db: DsarSourceDb;
  hostId?: () => string;
  fetchStore?: (p: { userId: string; workspaceId: string; destDir: string }) => Promise<ExportFetchResult>;
  sleep?: (ms: number, signal: AbortSignal) => Promise<void>;
  random?: () => number;
}

export type StoreFetchFailureClass = "transient" | "non_transient";

/**
 * The workspace source could not be read: the job fails with `failure_reason: workspace_source_unavailable` and no
 * archive. The message is fixed text (no path, no id, no stderr).
 */
export class WorkspaceSourceUnavailableError extends Error {
  readonly name = "WorkspaceSourceUnavailableError";
  constructor(
    readonly failureClass: StoreFetchFailureClass,
    readonly attempts: number,
  ) {
    super(`DSAR export: workspace source unavailable (${failureClass}, ${attempts} attempt(s))`);
  }
}

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

export const STORE_FETCH_ATTEMPTS = 3;
/** Base backoff before attempt 2 and 3; each is jittered to [0.5x, 1.5x). With the 30 s fetch bound: ~2 min total. */
export const STORE_FETCH_BACKOFF_BASE_MS = [10_000, 20_000] as const;
export const DSAR_EXPORT_TEMP_PREFIX = ".dsar-export-";
/** Stale bound for the reaper; longer than the export job's own hard timeout (asserted in the test). */
export const DSAR_EXPORT_TEMP_MAX_AGE_MS = 2 * 60 * 60 * 1000;
export const DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS = 60 * 60 * 1000;
const UNAVAILABLE_OP = "dsar-workspace-source-unavailable";
// The default of workspace-resolver.ts's WORKTREE_ROOT_DEFAULT (not exported there). The test pins that this root is a
// member of `workspaceTenantDenyRoots()`, so a drift between the two reddens.
const WORKTREE_ROOT_DEFAULT = "/var/lib/soleur/worktrees";

/** The RAW worktree root (flag-independent), where export temp dirs live. */
export function dsarExportTempRoot(): string {
  return process.env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT;
}

/** `.dsar-export-<workspace_id>-<uuid>` (CTO B-4): the reap finds a deleted account's dirs by this prefix. */
export function dsarExportTempDirName(workspaceId: string, uuid: string): string {
  return `${DSAR_EXPORT_TEMP_PREFIX}${workspaceId.toLowerCase()}-${uuid}`;
}

const workspaceHashPrefix = (workspaceId: string): string => hashUserId(workspaceId).slice(0, 12);

function safeHostKey(hostId: (() => string) | undefined): string {
  try {
    return (hostId ?? resolveHostId)();
  } catch {
    return "unresolved";
  }
}

async function isDirectory(p: string): Promise<boolean> {
  try {
    return (await stat(p)).isDirectory();
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------------
// The decision
// ---------------------------------------------------------------------------

interface LeaseRow {
  worktree_id: string;
  host_id: string;
  heartbeat_at: string;
}

/**
 * Decide where the subject's workspace files come from. Reads every lease row of the solo workspace in ONE query and
 * applies the same liveness rule as `readWorktreeLeaseHolder` (`LEASE_LIVENESS_WINDOW_MS`): a per-row read that failed
 * quietly to "no holder" could otherwise shrink the set and let a partial local copy pass as complete. A lease read
 * error never proves the local copy complete (the store is read instead).
 */
export async function resolveDsarWorkspaceSource(
  subjectUserId: string,
  deps: DsarWorkspaceSourceDeps,
): Promise<DsarWorkspaceDecision> {
  const workspaceId = subjectUserId;
  const localPath = workspacePathForWorkspaceId(workspaceId); // validates the id shape; flag-shaped root
  const localExists = await isDirectory(localPath);

  const leases = await deps.db.from("worktree_write_lease").select("worktree_id, host_id, heartbeat_at").eq("workspace_id", workspaceId);
  const leaseRows = leases.error ? null : ((leases.data ?? []) as LeaseRow[]);

  const workspaceExists = async (): Promise<boolean> => {
    if (leaseRows === null || leaseRows.length > 0) return true;
    const ws = await deps.db.from("workspaces").select("id").eq("id", workspaceId);
    // A read error cannot prove "no workspace": never answer `none` on it.
    if (ws.error) return true;
    return (ws.data ?? []).length > 0;
  };

  if (!isGitDataStoreEnabled()) {
    // Store disabled on this host (GIT_DATA_STORE_ENABLED is per host): the files live in the local path.
    if (localExists) return { kind: "local", path: localPath };
    return (await workspaceExists()) ? { kind: "none_store_disabled" } : { kind: "none" };
  }

  if (localExists && leaseRows !== null) {
    const now = Date.now();
    const liveRows = leaseRows.filter((r) => {
      const t = Date.parse(r.heartbeat_at);
      return !Number.isNaN(t) && now - t <= LEASE_LIVENESS_WINDOW_MS;
    });
    const thisHost = safeHostKey(deps.hostId);
    if (liveRows.length > 0 && liveRows.every((r) => r.host_id === thisHost)) {
      return { kind: "local", path: localPath };
    }
  }

  if (!localExists && !(await workspaceExists())) return { kind: "none" };
  return { kind: "store" };
}

// ---------------------------------------------------------------------------
// Store fetch, with retry
// ---------------------------------------------------------------------------

const TRANSIENT_RE =
  /Connection timed out|Operation timed out|timed out|Connection refused|Connection reset|Connection closed by|Could not resolve hostname|Network is unreachable|No route to host|kex_exchange_identification|early EOF|unexpected disconnect|remote end hung up unexpectedly/i;

const NON_TRANSIENT_RE =
  /Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED|Permission denied|does not appear to be a git repository|repository .* not found/i;

/** Transient = the store was unreachable or the fetch timed out; everything else does not get better by retrying. */
export function classifyStoreFetchError(err: unknown): StoreFetchFailureClass {
  const e = err as { killed?: boolean; signal?: string | null; code?: unknown; stderr?: unknown; message?: unknown } | null;
  if (!e || typeof e !== "object") return "non_transient";
  if (e.killed === true || e.signal === "SIGTERM" || e.signal === "SIGKILL" || e.code === "ETIMEDOUT") return "transient";
  const text = `${typeof e.stderr === "string" ? e.stderr : Buffer.isBuffer(e.stderr) ? e.stderr.toString() : ""}`;
  // Only git's stderr is classified; the error message also carries the argv, which names no network condition.
  // A refusal wins over any transport noise printed with it.
  if (NON_TRANSIENT_RE.test(text)) return "non_transient";
  if (TRANSIENT_RE.test(text)) return "transient";
  return "non_transient";
}

const defaultSleep = (ms: number, signal: AbortSignal): Promise<void> =>
  new Promise<void>((resolve, reject) => {
    if (signal.aborted) return reject(signal.reason ?? new Error("aborted"));
    const t = setTimeout(() => {
      signal.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    const onAbort = () => {
      clearTimeout(t);
      reject(signal.reason ?? new Error("aborted"));
    };
    signal.addEventListener("abort", onAbort, { once: true });
  });

function throwIfAborted(signal: AbortSignal): void {
  if (signal.aborted) throw signal.reason instanceof Error ? signal.reason : new Error("aborted");
}

/** Fixed-text Sentry event for a failed source read; never a path, an id or stderr. */
function reportUnavailable(
  failureClass: StoreFetchFailureClass,
  attempts: number,
  ctx: { workspaceId: string; exportTempId: string; hostKey: string; cause: unknown },
): WorkspaceSourceUnavailableError {
  const err = new WorkspaceSourceUnavailableError(failureClass, attempts);
  reportSilentFallback(err, {
    feature: "dsar-export",
    op: UNAVAILABLE_OP,
    tags: { host: ctx.hostKey, failure_class: failureClass },
    extra: {
      attempts,
      exportTempId: ctx.exportTempId,
      workspaceIdHashPrefix: workspaceHashPrefix(ctx.workspaceId),
      causeName: ctx.cause instanceof Error ? ctx.cause.name : typeof ctx.cause,
    },
    message:
      "DSAR export failed: the workspace files could not be read (the job ends failed with " +
      "workspace_source_unavailable, no archive)",
  });
  return err;
}

/**
 * A root of a source verdict vanished (or is not a directory) by the time the archive walk reached it: the export
 * walk throws this instead of returning no files. Mirrored on the same op as a failed store read.
 */
export function workspaceRootVanished(): WorkspaceSourceUnavailableError {
  const err = new WorkspaceSourceUnavailableError("non_transient", 1);
  reportSilentFallback(err, {
    feature: "dsar-export",
    op: UNAVAILABLE_OP,
    tags: { host: safeHostKey(undefined), failure_class: "non_transient" },
    extra: { reason: "root-vanished" },
    message: "DSAR export failed: a workspace source root vanished before the archive walk (no archive)",
  });
  return err;
}

// ---------------------------------------------------------------------------
// Materialization
// ---------------------------------------------------------------------------

const HEAD_REF_RE = /^refs\/export\/([^/]+)\/heads\/(.+)$/;

/**
 * Materialize every fetched `refs/export/<wt>/heads/<branch>` tip of `repoDir` read-only under `outDir`, deduped by
 * tree: a duplicate tree is written once, under the first label in sorted order, and the other labels are aliases.
 * Uses `read-tree` + `checkout-index --prefix` (no checkout of a branch, no hooks, no filters configured).
 */
export async function materializeExportTrees(
  repoDir: string,
  outDir: string,
  signal: AbortSignal,
): Promise<{ roots: DsarWorkspaceRoot[]; aliases: DsarWorkspaceAlias[] }> {
  const listing = (
    await runWorkspaceLocalGit(["for-each-ref", "--format=%(refname)%00%(objecttype)%00%(tree)", "refs/export/"], {
      cwd: repoDir,
      timeout: 60_000,
    })
  ).toString("utf8");
  const tips: { label: string; wt: string; enc: string; tree: string }[] = [];
  for (const line of listing.split("\n")) {
    if (line === "") continue;
    const [ref, type, tree] = line.split("\0");
    const m = HEAD_REF_RE.exec(ref);
    if (!m) continue; // tags and anything outside */heads/*
    const [, wt, branch] = m;
    assertSafeWorktreeId(wt);
    if (type !== "commit" || !/^[0-9a-f]{40,64}$/.test(tree ?? "")) {
      throw new Error("DSAR export: a fetched head is not a commit");
    }
    const enc = encodeURIComponent(branch);
    tips.push({ label: `${wt}/${enc}`, wt, enc, tree });
  }
  tips.sort((a, b) => (a.label < b.label ? -1 : a.label > b.label ? 1 : 0));

  await mkdir(outDir, { mode: 0o700 });
  const roots: DsarWorkspaceRoot[] = [];
  const aliases: DsarWorkspaceAlias[] = [];
  const firstLabelOfTree = new Map<string, string>();
  for (const t of tips) {
    throwIfAborted(signal);
    const first = firstLabelOfTree.get(t.tree);
    if (first !== undefined) {
      aliases.push({ path: `workspace/${t.label}/`, same_as: `workspace/${first}/` });
      continue;
    }
    firstLabelOfTree.set(t.tree, t.label);
    const dest = join(outDir, t.wt, t.enc);
    await mkdir(dest, { recursive: true, mode: 0o700 });
    await runWorkspaceLocalGit(["read-tree", t.tree], { cwd: repoDir, timeout: 120_000 });
    await runWorkspaceLocalGit(["checkout-index", "-a", "-f", `--prefix=${dest}/`], { cwd: repoDir, timeout: 600_000 });
    roots.push({ dir: dest, archivePrefix: `workspace/${t.label}/` });
  }
  return { roots, aliases };
}

// ---------------------------------------------------------------------------
// The scoped acquisition
// ---------------------------------------------------------------------------

/**
 * Resolve the subject's workspace source, materialize it if it is the store, hand it to `fn`, and remove the temp dir
 * in a `finally` (on success, on throw and on abort). Throws {@link WorkspaceSourceUnavailableError} (after the Sentry
 * mirror) when the store cannot be read; `fn` is then never called, so no archive is built.
 */
export async function withDsarWorkspaceSource<T>(
  subjectUserId: string,
  signal: AbortSignal,
  deps: DsarWorkspaceSourceDeps,
  fn: (ws: DsarWorkspaceInput) => Promise<T>,
): Promise<T> {
  throwIfAborted(signal);
  const decision = await resolveDsarWorkspaceSource(subjectUserId, deps);
  if (decision.kind === "local") {
    return fn({ source: "local_working_copy", roots: [{ dir: decision.path, archivePrefix: "workspace/" }], aliases: [] });
  }
  if (decision.kind === "none" || decision.kind === "none_store_disabled") {
    return fn({ source: decision.kind, roots: [], aliases: [] });
  }

  const workspaceId = subjectUserId.toLowerCase();
  const exportTempId = randomUUID();
  const tmp = join(dsarExportTempRoot(), dsarExportTempDirName(workspaceId, exportTempId));
  const hostKey = safeHostKey(deps.hostId);
  const fetchStore = deps.fetchStore ?? fetchWorkspaceForExport;
  const sleep = deps.sleep ?? defaultSleep;
  const random = deps.random ?? Math.random;
  const ctx = (cause: unknown) => ({ workspaceId, exportTempId, hostKey, cause });

  let created = false;
  try {
    let input: DsarWorkspaceInput;
    try {
      await mkdir(tmp, { mode: 0o700 });
      created = true;
      await chmod(tmp, 0o700);
    } catch (err) {
      throw reportUnavailable("non_transient", 0, ctx(err));
    }

    const repoDir = join(tmp, "repo");
    let fetched: ExportFetchResult | null = null;
    for (let attempt = 1; attempt <= STORE_FETCH_ATTEMPTS; attempt++) {
      throwIfAborted(signal);
      await rm(repoDir, { recursive: true, force: true });
      try {
        fetched = await fetchStore({ userId: subjectUserId, workspaceId, destDir: repoDir });
        break;
      } catch (err) {
        throwIfAborted(signal);
        const cls = classifyStoreFetchError(err);
        if (cls === "non_transient" || attempt === STORE_FETCH_ATTEMPTS) throw reportUnavailable(cls, attempt, ctx(err));
        const base = STORE_FETCH_BACKOFF_BASE_MS[attempt - 1] ?? STORE_FETCH_BACKOFF_BASE_MS[STORE_FETCH_BACKOFF_BASE_MS.length - 1];
        await sleep(Math.round(base * (0.5 + random())), signal);
      }
    }

    if (fetched === null || fetched.status === "store_disabled") {
      // The flag flipped between the decision and the fetch: read the local path if there is one, else the named skip.
      const localPath = workspacePathForWorkspaceId(workspaceId);
      input = (await isDirectory(localPath))
        ? { source: "local_working_copy", roots: [{ dir: localPath, archivePrefix: "workspace/" }], aliases: [] }
        : { source: "none_store_disabled", roots: [], aliases: [] };
    } else {
      try {
        const { roots, aliases } = await materializeExportTrees(repoDir, join(tmp, "out"), signal);
        input = { source: "git_data_store", roots, aliases };
      } catch (err) {
        throwIfAborted(signal);
        throw reportUnavailable("non_transient", 1, ctx(err));
      }
    }
    return await fn(input);
  } finally {
    if (created) {
      try {
        await rm(tmp, { recursive: true, force: true });
      } catch (err) {
        // The stale reaper removes it later; the line carries the uuid and a hash prefix only (CLO L7(d)).
        log.warn(
          { exportTempId, workspaceIdHashPrefix: workspaceHashPrefix(workspaceId), code: (err as NodeJS.ErrnoException)?.code },
          "DSAR export temp dir removal failed (the stale reaper will retry)",
        );
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Stale export temp reaper (CLO L7(b))
// ---------------------------------------------------------------------------

/** Remove `.dsar-export-*` entries of the raw worktree root older than {@link DSAR_EXPORT_TEMP_MAX_AGE_MS}. */
export async function reapStaleDsarExportTempDirs(
  opts: { root?: string; now?: number } = {},
): Promise<{ removed: number; errors: number }> {
  const root = opts.root ?? dsarExportTempRoot();
  const now = opts.now ?? Date.now();
  let entries;
  try {
    entries = await readdir(root, { withFileTypes: true });
  } catch (err) {
    if ((err as NodeJS.ErrnoException)?.code === "ENOENT") return { removed: 0, errors: 0 };
    return { removed: 0, errors: 1 };
  }
  let removed = 0;
  let errors = 0;
  for (const e of entries) {
    if (!e.name.startsWith(DSAR_EXPORT_TEMP_PREFIX)) continue;
    const p = join(root, e.name);
    try {
      const st = await lstat(p);
      if (now - st.mtimeMs <= DSAR_EXPORT_TEMP_MAX_AGE_MS) continue;
      // A symlink is removed as a link (rm does not follow it); a dir recursively.
      await rm(p, { recursive: !st.isSymbolicLink(), force: true });
      removed++;
    } catch {
      errors++;
    }
  }
  return { removed, errors };
}

/**
 * One reaper pass: the plain non-JSON count line (Better Stack keeps it; vector drops pino JSON below level 40), and a
 * Sentry warn when a stale dir was found (a crash left one behind).
 */
export async function runDsarExportTempReaperOnce(hostKey: string): Promise<{ removed: number; errors: number }> {
  const r = await reapStaleDsarExportTempDirs();
  const build = process.env.BUILD_SHA || "dev";
  process.stdout.write(`dsar_export_temp_reaper host=${hostKey} build=${build} removed=${r.removed} errors=${r.errors}\n`);
  if (r.removed > 0 || r.errors > 0) {
    warnSilentFallback(new Error("stale DSAR export temp dir found"), {
      feature: "dsar-export",
      op: "dsar-export-temp-reaper",
      tags: { host: hostKey },
      extra: { removed: r.removed, errors: r.errors },
      message: "DSAR export temp reaper removed stale dirs (an export crashed before its finally)",
    });
  }
  return r;
}

let reaperTimer: NodeJS.Timeout | null = null;

/**
 * Start the reaper: one pass at boot and one every hour. Only on a host whose identity source is `web-host-key` (the
 * deploy canary and an unkeyed process never sweep). Idempotent; returns whether it started.
 */
export function startDsarExportTempReaper(): boolean {
  if (reaperTimer) return true;
  let hostKey: string;
  try {
    const id = describeHostIdentity();
    if (id.source !== "web-host-key") return false;
    hostKey = id.id;
  } catch {
    return false;
  }
  const tick = () => {
    void runDsarExportTempReaperOnce(hostKey).catch((err: unknown) => {
      reportSilentFallback(new Error("DSAR export temp reaper pass threw"), {
        feature: "dsar-export",
        op: "dsar-export-temp-reaper",
        tags: { host: hostKey },
        extra: { code: (err as NodeJS.ErrnoException)?.code ?? null },
      });
    });
  };
  tick();
  reaperTimer = setInterval(tick, DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS);
  reaperTimer.unref?.();
  return true;
}

export function stopDsarExportTempReaper(): void {
  if (reaperTimer) clearInterval(reaperTimer);
  reaperTimer = null;
}
