/**
 * How many workspace copies under one root hold work that the git-data store cannot be shown to have (ADR-358, #12870).
 *
 * The property: `unflushed` is zero only when every tree under the root was read and each one's work was found in the store.
 * So a zero needs a proof of the mount, a class for every directory entry, and a fresh listing. A push that returned 0 is not
 * proof, and nothing here pushes.
 *
 *  - `clean`: nothing to save.
 *  - `flushed`: each unsaved working tree has an open snapshot, taken from this very copy, in the listing.
 *  - `settled`: its owner restored that snapshot elsewhere or discarded it.
 *  - `unflushed`: everything else, each failed read included, with a reason.
 *
 * A root that could not be read as a whole has no number at all: `CountResult` is then `unknown`, which carries no totals.
 */
import { lstatSync, readdirSync } from "node:fs";
import { join } from "node:path";

import { parseFlushRef, sameFlushCopy, type FlushCopy, type StoreListing, type StoreRef } from "./git-data-flush-refs";
import { GIT_DATA_ERASURE_TOMBSTONE_DIRNAME, GIT_DATA_MARKER_DIRNAME, GIT_DATA_MARKER_KINDS } from "./git-data-markers";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";
import { snapshotWorkspace, WorktreeUnreadableError, type SnapshotOptions, type UnreadableReason, type WorkspaceSnapshot } from "./worktree-snapshot";

export type OwnerRead = { readonly gone: true } | { readonly gone: false; readonly members: number };

export type UnflushedReason =
  | UnreadableReason
  | "not_in_store"
  | "expired"
  | "store_repo_absent"
  | Extract<StoreListing, { kind: "failed" }>["reason"]
  | "owner_unreadable"
  | "read_failed"
  | "tombstoned"
  | "changed_while_read"
  | "unowned"
  | "unrecognised";

export type TreeClass = "clean" | "flushed" | "settled" | "unflushed";
export type SizeBand = "none" | "<1MB" | "1MB-10MB" | "10MB-100MB" | "100MB-1GB" | ">1GB";

/** One log line per directory entry. Holds no id, path, name, sha or git text. */
export interface TreeRow {
  /** 8 hex characters of a keyed hash, or `none` for an entry that is not a workspace. */
  readonly workspace: string;
  readonly members: "one" | "many" | "none" | "unknown";
  readonly class: TreeClass;
  readonly reason: UnflushedReason | null;
  readonly checkouts: number;
  readonly unsaved_checkouts: number;
  readonly reflog_only_commits: number;
  readonly outside_worktrees: number;
  readonly ignored_entries: number;
  readonly size: SizeBand;
  readonly ms: number;
}

export interface CountTotals {
  /** Entries that are not known service folders: `clean + flushed + settled + unflushed`. */
  readonly listed: number;
  readonly system: number;
  readonly clean: number;
  readonly flushed: number;
  readonly settled: number;
  readonly unflushed: number;
  readonly reflog_only_commits: number;
  /** Linked worktrees recorded at a path that does not belong to their own copy, so reading the copy did not cover their files. */
  readonly outside_worktrees: number;
  readonly ignored_trees: number;
  readonly index_locks: number;
  readonly tmp_packs: number;
  readonly backup_pending: number;
  readonly overlay_pending: number;
  readonly bytes: number;
}

export type CountUnknownReason =
  | "root_not_mounted"
  | "root_proof_failed"
  | "root_unreadable"
  | "markers_unreadable"
  | "listing_unstable"
  | "host_unverified"
  | "store_disabled"
  | "config_missing";

export type CountResult =
  | { readonly status: "complete"; readonly copy: FlushCopy; readonly totals: CountTotals }
  | { readonly status: "unknown"; readonly copy: FlushCopy; readonly reason: CountUnknownReason };

export interface CountDeps {
  readonly copy: FlushCopy;
  readonly root: string;
  readonly scratchDir: string;
  /** `null` when the root is proven to be the encrypted volume, else why not. */
  readonly rootProof: () => CountUnknownReason | null;
  /** Throws when the database gave no answer. */
  readonly owner: (workspaceId: string) => Promise<OwnerRead>;
  readonly tombstoned: (workspaceId: string) => boolean | null;
  readonly listStore: (workspaceId: string) => Promise<StoreListing>;
  readonly emitRow: (row: TreeRow) => void;
  readonly snapshot?: (opts: SnapshotOptions) => Promise<WorkspaceSnapshot>;
}

const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
/** A workspace copy, or one that a repair moved aside (server/workspace.ts). */
const TREE_RE = new RegExp(`^(${UUID})(?:\\.orphaned-[0-9]+)?$`);
const EXPORT_TEMP_RE = new RegExp(`^\\.dsar-export-${UUID}-${UUID}$`);
const SAVED_REF_RE = /^refs\/soleur\/worktrees\/[^/]+\/(?:heads|tags)\//;
/** Passes over a root whose entries keep changing before the count gives up. */
const MAX_PASSES = 5;

/** `lost+found` is none: a root is a plain directory of the volume, so one in here holds what a disk check recovered. */
function isServiceEntry(name: string, copy: FlushCopy): boolean {
  if (name === GIT_DATA_MARKER_DIRNAME || EXPORT_TEMP_RE.test(name)) return true;
  if (name === ".soleur-push") return true; // approvedPushRoot(): private copies of commits that the workspace had when the push was approved
  return name === ".cron" && copy.generation === "workspaces"; // the cron jobs' own clones
}

type Proof = "flushed" | "settled" | "expired" | "none";

/** What the listing says about one snapshot of one copy. */
function proofFor(refs: readonly StoreRef[], copy: FlushCopy, sha: string): Proof {
  const snapshots = new Set<string>();
  const expired = new Set<string>();
  let settled = false;
  for (const r of refs) {
    const ref = parseFlushRef(r.name);
    if (ref === null || ref.sha !== sha || !sameFlushCopy(ref.source, copy)) continue;
    if (ref.kind === "snapshot") {
      if (r.sha === sha) snapshots.add(ref.ts);
    } else if (ref.outcome.kind === "restored" || ref.outcome.kind === "discarded") settled = true;
    else expired.add(ref.ts); // also a kind that this code does not know yet
  }
  if (settled) return "settled";
  if ([...snapshots].some((ts) => !expired.has(ts))) return "flushed";
  return expired.size > 0 ? "expired" : "none";
}

function sizeBand(bytes: number): SizeBand {
  if (bytes < 1e6) return "<1MB";
  if (bytes < 1e7) return "1MB-10MB";
  if (bytes < 1e8) return "10MB-100MB";
  return bytes < 1e9 ? "100MB-1GB" : ">1GB";
}

/** What the count finds out about one copy. */
export interface Verdict {
  readonly class: TreeClass;
  readonly reason: UnflushedReason | null;
  readonly members: TreeRow["members"];
  readonly read?: WorkspaceSnapshot;
}

function judge(read: WorkspaceSnapshot, listing: StoreListing, copy: FlushCopy): Pick<Verdict, "class" | "reason"> {
  if (read.units.length === 0) return { class: "unflushed", reason: "read_failed" };
  let result: TreeClass = "clean";
  for (const u of read.units) {
    if (u.state === "clean") continue;
    if (u.state === "unreadable") return { class: "unflushed", reason: u.reason };
    if (listing.kind !== "listed") return { class: "unflushed", reason: "store_repo_absent" };
    const proof = proofFor(listing.refs, copy, u.sha);
    if (proof === "none") return { class: "unflushed", reason: "not_in_store" };
    if (proof === "expired") return { class: "unflushed", reason: "expired" };
    if (result !== "flushed") result = proof;
  }
  return read.changedWhileRead ? { class: "unflushed", reason: "changed_while_read" } : { class: result, reason: null };
}

/** @param timeoutMs the limit for reading this copy, instead of the reader's own. */
export async function readTree(
  deps: Pick<CountDeps, "copy" | "root" | "scratchDir" | "owner" | "tombstoned" | "listStore" | "snapshot">,
  name: string,
  workspaceId: string,
  timeoutMs?: number,
): Promise<Verdict> {
  let owner: OwnerRead;
  try {
    owner = await deps.owner(workspaceId);
  } catch {
    return { class: "unflushed", reason: "owner_unreadable", members: "unknown" };
  }
  // The files of an erased account are not read again; the tree waits for its erasure.
  if (owner.gone) return { class: "unflushed", reason: deps.tombstoned(workspaceId) === true ? "tombstoned" : "unowned", members: "none" };
  const members = owner.members === 1 ? "one" : owner.members > 1 ? "many" : "none";
  let listing: StoreListing;
  try {
    listing = await deps.listStore(workspaceId);
  } catch {
    listing = { kind: "failed", reason: "store_unreadable" };
  }
  if (listing.kind === "failed") return { class: "unflushed", reason: listing.reason, members };
  const savedTips = listing.kind === "listed" ? listing.refs.filter((r) => SAVED_REF_RE.test(r.name)).map((r) => r.sha) : [];
  try {
    const read = await (deps.snapshot ?? snapshotWorkspace)({ treeDir: join(deps.root, name), scratchDir: deps.scratchDir, savedTips, timeoutMs });
    return { ...judge(read, listing, deps.copy), members, read };
  } catch (err) {
    return { class: "unflushed", reason: err instanceof WorktreeUnreadableError ? err.reason : "read_failed", members };
  }
}

/** Saves that failed or still wait, by kind (server/git-data-markers.ts). */
function countMarkers(root: string): Record<(typeof GIT_DATA_MARKER_KINDS)[number], number> {
  const out = { "overlay-pending": 0, "backup-pending": 0 };
  const dir = join(root, GIT_DATA_MARKER_DIRNAME);
  let workspaces: string[];
  try {
    workspaces = readdirSync(dir);
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code === "ENOENT") return out;
    throw err;
  }
  for (const w of workspaces) {
    if (w === GIT_DATA_ERASURE_TOMBSTONE_DIRNAME) continue;
    for (const f of readdirSync(join(dir, w))) for (const k of GIT_DATA_MARKER_KINDS) if (f.startsWith(`${k}-`)) out[k] += 1;
  }
  return out;
}

/** Never throws for a tree or a root it cannot read; what `emitRow` or `tombstoned` throw goes to the caller. */
export async function countRoot(deps: CountDeps): Promise<CountResult> {
  const { copy, root } = deps;
  const unknown = (reason: CountUnknownReason): CountResult => ({ status: "unknown", copy, reason });
  try {
    const unproven = deps.rootProof();
    if (unproven !== null) return unknown(unproven);
  } catch {
    return unknown("root_proof_failed");
  }

  const seen = new Set<string>();
  const classes: Record<TreeClass, number> = { clean: 0, flushed: 0, settled: 0, unflushed: 0 };
  let system = 0;
  let listed = 0;
  const sums = { reflog_only_commits: 0, outside_worktrees: 0, ignored_trees: 0, index_locks: 0, tmp_packs: 0, bytes: 0 };

  // The app may be running: read until a fresh listing holds nothing new.
  for (let pass = 0; ; pass++) {
    let fresh: string[];
    try {
      fresh = readdirSync(root).filter((n) => !seen.has(n)).sort();
    } catch {
      return unknown("root_unreadable");
    }
    if (fresh.length === 0) break;
    if (pass === MAX_PASSES) return unknown("listing_unstable");
    for (const name of fresh) {
      seen.add(name);
      if (isServiceEntry(name, copy)) {
        system += 1;
        continue;
      }
      const started = Date.now();
      const workspaceId = TREE_RE.exec(name)?.[1];
      let isDir = false;
      try {
        isDir = lstatSync(join(root, name)).isDirectory();
      } catch {
        /* not a readable directory: unrecognised below */
      }
      const v: Verdict =
        workspaceId !== undefined && isDir
          ? await readTree(deps, name, workspaceId)
          : { class: "unflushed", reason: "unrecognised", members: "unknown" };
      listed += 1;
      classes[v.class] += 1;
      sums.reflog_only_commits += v.read?.reflogOnlyCommits ?? 0;
      sums.outside_worktrees += v.read?.outsideWorktrees ?? 0;
      sums.ignored_trees += (v.read?.ignoredEntries ?? 0) > 0 ? 1 : 0;
      sums.index_locks += v.read?.indexLocks ?? 0;
      sums.tmp_packs += v.read?.tmpPacks ?? 0;
      sums.bytes += v.read?.bytes ?? 0;
      deps.emitRow({
        workspace: workspaceId === undefined ? "none" : idHashPrefix(workspaceId),
        members: v.members,
        class: v.class,
        reason: v.reason,
        checkouts: v.read?.units.length ?? 0,
        unsaved_checkouts: v.read?.units.filter((u) => u.state !== "clean").length ?? 0,
        reflog_only_commits: v.read?.reflogOnlyCommits ?? 0,
        outside_worktrees: v.read?.outsideWorktrees ?? 0,
        ignored_entries: v.read?.ignoredEntries ?? 0,
        size: v.read === undefined ? "none" : sizeBand(v.read.bytes),
        ms: Date.now() - started,
      });
    }
  }
  let markers: ReturnType<typeof countMarkers>;
  try {
    markers = countMarkers(root);
  } catch {
    return unknown("markers_unreadable");
  }
  return {
    status: "complete",
    copy,
    totals: { listed, system, ...classes, ...sums, backup_pending: markers["backup-pending"], overlay_pending: markers["overlay-pending"] },
  };
}
