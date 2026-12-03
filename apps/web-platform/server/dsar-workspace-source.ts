// Where a DSAR export reads the subject's workspace files from (#13366, plan Phase 4, Guard 7).
//
// Since the git-data store flip (2026-11-05) the working copy `<WORKTREE_ROOT>/<id>` exists only on the host that last
// ran a session for the workspace, and every redeploy removes it. The export used to read that path alone and returned
// NO workspace files, silently, whenever it was missing. Every completed export now carries exactly one verdict:
//
//   local_working_copy   this host holds the LIVE lease of the subject's own worktree, no co-member has a lease row
//                        and the workspace has no other member (the copy is current, unsaved edits included); or the
//                        store is disabled on this host, the local path exists and the workspace has no other member;
//   git_data_store       otherwise: every `refs/soleur/worktrees/<subject id>/heads/*` tip (rescue tips included) is
//                        fetched into `<raw WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (0700) and materialized
//                        read-only; unsaved edits are not included;
//   none                 the subject has no workspace row, never had a lease, and has no local dir; or (reason
//                        `no_saved_workspace`) the transport wrapper answers that the store holds no repository, for a
//                        workspace with no lease row and no local dir: nothing was ever saved;
//   none_store_disabled  the store is disabled on this host and the local path is absent (reason `store_disabled`), or
//                        present but shared with another member (reason `shared_with_members`): a named skip.
//
// Co-members (CLO ruling of 2026-12-02): the export carries the subject's own files only. The store fetch names the
// subject's own namespace, never a co-member's, so no co-member ref or object is fetched; the local working copy is one
// directory shared by every member who ran a session on this host, so it is read only when nobody else can have
// written to it. The manifest records how many co-member worktrees were left out (`co_member_worktrees_excluded`,
// counted from the lease rows: a worktree that saved to the store held a lease), never their ids.
//
// A store that cannot be read does NOT produce a completed archive (CTO R-retry): a transient failure (unreachable,
// timeout) gets three attempts with jittered backoff between them, then the job fails with
// `workspace_source_unavailable`, one `reportSilentFallback` (op `dsar-workspace-source-unavailable`, host tag; Sentry
// rule dsar_workspace_source_unavailable) and the failure email for that reason. A non-transient failure (unauthorized,
// host key mismatch, missing key or pin, no repository for a workspace that had a lease or a local dir) fails the same
// way without a retry.
//
// The temp dir (CLO L7): under the RAW worktree root, so it is inside the agent sandbox tenant deny
// (`workspaceTenantDenyRoots`), outside the orphan sweep (a dot entry, not a UUID) and outside `/workspaces` readers;
// named with the workspace id so the Art. 17 reap (`reapWorkspaceTenantArtifacts`) finds it by prefix; removed in a
// `finally`; and swept by the stale reaper below, so no temp dir outlives 2 h (max age + one interval). No log or
// Sentry line carries its path or any content: only its uuid and a workspace hash prefix.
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

/** Why a `none` / `none_store_disabled` verdict holds no files (the manifest's `workspace_source_reason`). */
export type DsarWorkspaceSkipReason = "store_disabled" | "shared_with_members" | "no_saved_workspace";

/** The source verdict handed to the archive builder. `roots` is empty for `none` and `none_store_disabled`. */
export interface DsarWorkspaceInput {
  source: DsarWorkspaceSourceKind;
  roots: DsarWorkspaceRoot[];
  aliases: DsarWorkspaceAlias[];
  /** The named skip of a `none*` verdict; absent for a plain `none` (no workspace at all) and for a source with files. */
  reason?: DsarWorkspaceSkipReason;
  /**
   * Co-member worktrees left out of this export (CLO X1); a count, never an id. `null` when it could not be counted
   * (the lease read failed, or the shared local copy was skipped). Absent reads as 0.
   */
  coMemberWorktreesExcluded?: number | null;
}

export type DsarWorkspaceDecision =
  | { kind: "local"; path: string }
  | {
      kind: "store";
      /** Distinct co-member worktree ids among the lease rows; null when the lease read failed. */
      coMemberWorktrees: number | null;
      /** No lease row (read cleanly) and no local dir: a store without a repository means nothing was ever saved. */
      repoMissingMeansNoSavedWorkspace: boolean;
    }
  | { kind: "none" }
  | { kind: "none_store_disabled"; reason: "store_disabled" | "shared_with_members" }
  /** Store disabled, a local dir present, and the membership read failed: the copy cannot be scoped (fail closed). */
  | { kind: "membership_unreadable" };

/** The reads the resolver makes, structurally (the export passes its service client; tests pass a fake). */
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
  fetchStore?: (p: { userId: string; workspaceId: string; destDir: string; signal?: AbortSignal }) => Promise<ExportFetchResult>;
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
/**
 * Base backoff before attempt 2 and 3; each is jittered to [0.5x, 1.5x). With the 120 s fetch bound
 * (`EXPORT_FETCH_TIMEOUT_MS`): under 7 min in the worst case, far inside the job's 30 min hard timeout.
 */
export const STORE_FETCH_BACKOFF_BASE_MS = [10_000, 20_000] as const;
export const DSAR_EXPORT_TEMP_PREFIX = ".dsar-export-";
/**
 * Stale bound for the reaper; longer than the export job's own hard timeout. Max age plus one interval is at most 2 h,
 * the deletion bound the legal text states (both asserted in the test).
 */
export const DSAR_EXPORT_TEMP_MAX_AGE_MS = 105 * 60 * 1000;
export const DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS = 15 * 60 * 1000;
/** Bounds of the local git verbs that materialize the fetched tips (the export repo is server-created, no network). */
export const MATERIALIZE_LIST_TIMEOUT_MS = 60_000;
export const MATERIALIZE_READ_TREE_TIMEOUT_MS = 120_000;
export const MATERIALIZE_CHECKOUT_TIMEOUT_MS = 600_000;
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
 * Whether the workspace has a member other than the subject. `null` when the read failed: the caller must then treat
 * the shared local copy as unscoped.
 */
async function hasOtherMember(db: DsarSourceDb, workspaceId: string): Promise<boolean | null> {
  const r = await db.from("workspace_members").select("user_id").eq("workspace_id", workspaceId);
  if (r.error) return null;
  const subject = workspaceId.toLowerCase();
  return ((r.data ?? []) as { user_id?: unknown }[]).some(
    (m) => typeof m.user_id === "string" && m.user_id.toLowerCase() !== subject,
  );
}

/**
 * The verdict when the store is disabled on this host (GIT_DATA_STORE_ENABLED is per host) and the files can only come
 * from the local path. The local dir is one directory per workspace, shared by every member who ran a session here, so
 * it is read only when the workspace has no other member (CLO X1).
 */
async function storeDisabledVerdict(
  db: DsarSourceDb,
  workspaceId: string,
  localPath: string,
): Promise<Extract<DsarWorkspaceDecision, { kind: "local" | "none_store_disabled" | "membership_unreadable" }> | null> {
  if (!(await isDirectory(localPath))) return null;
  const other = await hasOtherMember(db, workspaceId);
  if (other === null) return { kind: "membership_unreadable" };
  return other ? { kind: "none_store_disabled", reason: "shared_with_members" } : { kind: "local", path: localPath };
}

/**
 * Decide where the subject's workspace files come from. Reads every lease row of the solo workspace in ONE query and
 * applies the same liveness rule as `readWorktreeLeaseHolder` (`LEASE_LIVENESS_WINDOW_MS`): a per-row read that failed
 * quietly to "no holder" could otherwise shrink the set and let a partial local copy pass as complete. A lease read
 * error never proves the local copy complete (the store is read instead).
 *
 * Co-members (CLO X1): the local copy is read only when no lease row names another worktree and the workspace has no
 * other member; otherwise the store, whose fetch is scoped to the subject's own namespace.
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
    const local = await storeDisabledVerdict(deps.db, workspaceId, localPath);
    if (local) return local;
    return (await workspaceExists()) ? { kind: "none_store_disabled", reason: "store_disabled" } : { kind: "none" };
  }

  const subject = workspaceId.toLowerCase();
  const isOwn = (r: LeaseRow) => typeof r.worktree_id === "string" && r.worktree_id.toLowerCase() === subject;
  const coMemberWorktrees =
    leaseRows === null ? null : new Set(leaseRows.filter((r) => !isOwn(r)).map((r) => String(r.worktree_id).toLowerCase())).size;

  if (localExists && leaseRows !== null && coMemberWorktrees === 0) {
    const now = Date.now();
    const liveOwn = leaseRows.filter((r) => {
      const t = Date.parse(r.heartbeat_at);
      return isOwn(r) && !Number.isNaN(t) && now - t <= LEASE_LIVENESS_WINDOW_MS;
    });
    const thisHost = safeHostKey(deps.hostId);
    if (
      liveOwn.length > 0 &&
      liveOwn.every((r) => r.host_id === thisHost) &&
      (await hasOtherMember(deps.db, workspaceId)) === false
    ) {
      return { kind: "local", path: localPath };
    }
  }

  if (!localExists && !(await workspaceExists())) return { kind: "none" };
  return {
    kind: "store",
    coMemberWorktrees,
    repoMissingMeansNoSavedWorkspace: leaseRows !== null && leaseRows.length === 0 && !localExists,
  };
}

// ---------------------------------------------------------------------------
// Store fetch, with retry
// ---------------------------------------------------------------------------

const TRANSIENT_RE =
  /Connection timed out|Operation timed out|timed out|Connection refused|Connection reset|Connection closed by|Could not resolve hostname|Network is unreachable|No route to host|kex_exchange_identification|early EOF|unexpected disconnect|remote end hung up unexpectedly/i;

const NON_TRANSIENT_RE =
  /Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED|Permission denied|does not appear to be a git repository|repository .* not found|repo does not exist/i;

/**
 * The store answered that the workspace has no repository: the production transport wrapper's refusal only
 * (`git-data-transport-wrapper.sh`: `remote: git-data transport: repo does not exist (provision it first): '<path>'`).
 * Behind that wrapper, stock git's `fatal: '<path>' does not appear to be a git repository` means the path EXISTS but
 * is not a valid repository (corrupt or half-provisioned); it is not "nothing saved" and stays fail-closed (security P3).
 */
const REPO_MISSING_RE = /git-data transport: repo does not exist \(provision it first\)/;
/** Any refusal other than "no repository": with one of these the answer is not trusted as "nothing saved". */
const OTHER_REFUSAL_RE = /Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED|Permission denied/i;

function stderrText(e: { stderr?: unknown }): string {
  return typeof e.stderr === "string" ? e.stderr : Buffer.isBuffer(e.stderr) ? e.stderr.toString() : "";
}

function isKilledOrTimedOut(e: { killed?: boolean; signal?: string | null; code?: unknown }): boolean {
  return e.killed === true || e.signal === "SIGTERM" || e.signal === "SIGKILL" || e.code === "ETIMEDOUT";
}

/** Transient = the store was unreachable or the fetch timed out; everything else does not get better by retrying. */
export function classifyStoreFetchError(err: unknown): StoreFetchFailureClass {
  const e = err as { killed?: boolean; signal?: string | null; code?: unknown; stderr?: unknown; message?: unknown } | null;
  if (!e || typeof e !== "object") return "non_transient";
  if (isKilledOrTimedOut(e)) return "transient";
  // Only git's stderr is classified; the error message also carries the argv, which names no network condition.
  // A refusal wins over any transport noise printed with it.
  const text = stderrText(e);
  if (NON_TRANSIENT_RE.test(text)) return "non_transient";
  if (TRANSIENT_RE.test(text)) return "transient";
  return "non_transient";
}

/**
 * True only when git's stderr says the store has no repository for the workspace, and says nothing else that refuses
 * (host key, permission), and the fetch was not killed. The caller maps it to the named skip `no_saved_workspace` only
 * when there is no lease row and no local dir (X2); every other case stays fail-closed.
 */
export function isStoreRepositoryMissing(err: unknown): boolean {
  const e = err as { killed?: boolean; signal?: string | null; code?: unknown; stderr?: unknown } | null;
  if (!e || typeof e !== "object" || isKilledOrTimedOut(e)) return false;
  const text = stderrText(e);
  return REPO_MISSING_RE.test(text) && !OTHER_REFUSAL_RE.test(text);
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
 * Uses `read-tree` + `checkout-index --prefix` (no checkout of a branch, no hooks, no filters configured). Every tip
 * must sit in `worktreeId`'s namespace (the subject's own, X1): a ref of any other worktree throws, so a widened fetch
 * can never put a co-member's files or id into the archive.
 */
export async function materializeExportTrees(
  repoDir: string,
  outDir: string,
  signal: AbortSignal,
  worktreeId: string,
): Promise<{ roots: DsarWorkspaceRoot[]; aliases: DsarWorkspaceAlias[] }> {
  const listing = (
    await runWorkspaceLocalGit(["for-each-ref", "--format=%(refname)%00%(objecttype)%00%(tree)", "refs/export/"], {
      cwd: repoDir,
      timeout: MATERIALIZE_LIST_TIMEOUT_MS,
      signal,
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
    if (wt.toLowerCase() !== worktreeId.toLowerCase()) {
      throw new Error("DSAR export: a fetched head is outside the subject's own namespace");
    }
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
    // Each verb is bounded by its timeout (SIGKILL) and by the job's AbortSignal.
    await runWorkspaceLocalGit(["read-tree", t.tree], { cwd: repoDir, timeout: MATERIALIZE_READ_TREE_TIMEOUT_MS, signal });
    throwIfAborted(signal);
    await runWorkspaceLocalGit(["checkout-index", "-a", "-f", `--prefix=${dest}/`], {
      cwd: repoDir,
      timeout: MATERIALIZE_CHECKOUT_TIMEOUT_MS,
      signal,
    });
    roots.push({ dir: dest, archivePrefix: `workspace/${t.label}/` });
  }
  return { roots, aliases };
}

// ---------------------------------------------------------------------------
// The scoped acquisition
// ---------------------------------------------------------------------------

/** The input of a verdict that reads no store: the local copy, a plain `none`, or a named skip. */
function inputWithoutStore(
  decision: Exclude<DsarWorkspaceDecision, { kind: "store" } | { kind: "membership_unreadable" }>,
): DsarWorkspaceInput {
  switch (decision.kind) {
    case "local":
      return {
        source: "local_working_copy",
        roots: [{ dir: decision.path, archivePrefix: "workspace/" }],
        aliases: [],
        coMemberWorktreesExcluded: 0,
      };
    case "none":
      return { source: "none", roots: [], aliases: [], coMemberWorktreesExcluded: 0 };
    case "none_store_disabled":
      return {
        source: "none_store_disabled",
        reason: decision.reason,
        roots: [],
        aliases: [],
        // The shared copy was skipped whole: its co-member content is not counted.
        coMemberWorktreesExcluded: decision.reason === "shared_with_members" ? null : 0,
      };
  }
}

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
  const workspaceId = subjectUserId.toLowerCase();
  const exportTempId = randomUUID();
  const hostKey = safeHostKey(deps.hostId);
  const ctx = (cause: unknown) => ({ workspaceId, exportTempId, hostKey, cause });

  const decision = await resolveDsarWorkspaceSource(subjectUserId, deps);
  if (decision.kind === "membership_unreadable") {
    throw reportUnavailable("transient", 1, ctx(new Error("workspace membership read failed")));
  }
  if (decision.kind !== "store") return fn(inputWithoutStore(decision));

  const tmp = join(dsarExportTempRoot(), dsarExportTempDirName(workspaceId, exportTempId));
  const fetchStore = deps.fetchStore ?? fetchWorkspaceForExport;
  const sleep = deps.sleep ?? defaultSleep;
  const random = deps.random ?? Math.random;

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
    let noSavedWorkspace = false;
    for (let attempt = 1; attempt <= STORE_FETCH_ATTEMPTS; attempt++) {
      throwIfAborted(signal);
      await rm(repoDir, { recursive: true, force: true });
      try {
        fetched = await fetchStore({ userId: subjectUserId, workspaceId, destDir: repoDir, signal });
        break;
      } catch (err) {
        throwIfAborted(signal);
        // X2: no lease row, no local dir, and the store has no repository: nothing was ever saved. A completed export
        // with a named skip, not a failure; any other refusal (and this one with a lease or a local dir) fails closed.
        if (decision.repoMissingMeansNoSavedWorkspace && isStoreRepositoryMissing(err)) {
          noSavedWorkspace = true;
          break;
        }
        const cls = classifyStoreFetchError(err);
        if (cls === "non_transient" || attempt === STORE_FETCH_ATTEMPTS) throw reportUnavailable(cls, attempt, ctx(err));
        const base = STORE_FETCH_BACKOFF_BASE_MS[attempt - 1] ?? STORE_FETCH_BACKOFF_BASE_MS[STORE_FETCH_BACKOFF_BASE_MS.length - 1];
        await sleep(Math.round(base * (0.5 + random())), signal);
      }
    }

    if (noSavedWorkspace) {
      log.info(
        { exportTempId, workspaceIdHashPrefix: workspaceHashPrefix(workspaceId) },
        "DSAR export: no saved workspace in the store (no lease row, no local copy); named skip no_saved_workspace",
      );
      input = { source: "none", reason: "no_saved_workspace", roots: [], aliases: [], coMemberWorktreesExcluded: 0 };
    } else if (fetched === null || fetched.status === "store_disabled") {
      // The flag flipped between the decision and the fetch: read the local path if there is one and nobody else can
      // have written to it, else the named skip.
      const local = await storeDisabledVerdict(deps.db, workspaceId, workspacePathForWorkspaceId(workspaceId));
      if (local !== null && local.kind === "membership_unreadable") {
        throw reportUnavailable("transient", 1, ctx(new Error("workspace membership read failed")));
      }
      input = inputWithoutStore(local ?? { kind: "none_store_disabled", reason: "store_disabled" });
    } else {
      try {
        const { roots, aliases } = await materializeExportTrees(repoDir, join(tmp, "out"), signal, workspaceId);
        input = { source: "git_data_store", roots, aliases, coMemberWorktreesExcluded: decision.coMemberWorktrees };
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
 * Start the reaper: one pass at boot and one every {@link DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS} (15 min). Only on a host whose identity source is `web-host-key` (the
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
