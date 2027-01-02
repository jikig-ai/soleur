// Host-only, per-user git-data state markers (#13891, CTO V1, CLO L1).
//
// Two kinds, both empty files:
//   - `overlay-pending`: the user's latest saved work is not, or not fully, in this copy. Written by a
//     fresh graft BEFORE its overlay fetch, and by a session start that could not bring an existing copy
//     up to the saved work (store-catch-up.ts, #15006). Cleared on a clean overlay outcome, by a session
//     start that found the copy current, brought it up, or found no saved version of its branch in a fetch that
//     succeeded, unless a rescue branch or another branch of this copy has saved work that is not loaded, or once a later
//     session end made zero rescues and its main push succeeded. A rescue branch that exists only in the store does not keep it;
//   - `backup-pending`: a session-end replication did not complete (written on any throw or shed,
//     cleared when the main push succeeds).
//
// Both drive the in-chat `workspace_storage_notice` card and the agent's prompt directive. The
// pre-push check in git-data-replication.ts does not read them: it runs on every push (CTO V2), so
// deleting a marker can never switch it off (CLO L1). But data safety across a REDEPLOY does rest on
// `backup-pending`: the redeploy reap (`reap_worktrees_generations` in infra/ci-deploy.sh) keeps a
// workspace's working copy, the only copy of its unsaved work, only when it finds that marker (CTO D1,
// CLO ruling of 2026-12-11). So the replication writes it on every failure unless the user is a DEFINITE
// non-member (an indeterminate membership answer writes it: review A8, CLO F2), and nothing but a
// successful save, erasure or workspace reap removes it, or a redeploy that finds the owner gone or the
// copy left over from a repository disconnect (#14806).
//
// WHERE: `<raw WORKTREE_ROOT>/.soleur-markers/<workspaceId lowercased>/<kind>-<keyed hash of the
// worktree id>`. Outside every workspace tree, so neither the agent nor a teammate's agent can write,
// fake or hide another user's marker (the sandbox denies the whole WORKTREE_ROOT). A plain join: no git
// call. The dot directory is skipped by the orphan sweep (dot names never match its UUID filter) and
// removed by `reapWorkspace` (server/workspace.ts), by account erasure and by member removal.
//
// The file name carries `hashUserId(worktreeId)` (a peppered HMAC; the worktree id IS the user id,
// resolveWorktreeId), never a raw id: it is pseudonymous personal data (CLO L1), erased with the user.

import { closeSync, futimesSync, mkdirSync, openSync, readdirSync, rmSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { dirname, isAbsolute, join } from "node:path";
import { hashUserId, reportSilentFallback } from "./observability";
import { WORKTREE_ROOT_DEFAULT } from "./worktree-root-default";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";
import { resolveWorktreeId } from "./worktree-write-lease";

// The kinds, the directory names below and WORKTREE_ROOT_DEFAULT are copied as literals into the redeploy reap
// (`reap_worktrees_generations`, apps/web-platform/infra/ci-deploy.sh); test/ci-deploy-marker-literal-parity.test.ts
// fails if the two drift.
export const GIT_DATA_MARKER_KINDS = ["overlay-pending", "backup-pending"] as const;
export type GitDataMarkerKind = (typeof GIT_DATA_MARKER_KINDS)[number];

/** The marker directory's name directly under the raw WORKTREE_ROOT. */
export const GIT_DATA_MARKER_DIRNAME = ".soleur-markers";

/** The erasure tombstone directory, directly under the marker directory (CLO M2, #13975). */
export const GIT_DATA_ERASURE_TOMBSTONE_DIRNAME = ".erased";

/**
 * The files of the carry step (#14806, ADR-358), next to the per-user markers. All empty; no name holds a user id. The deploy
 * writes `carried-<UTC time>`, `carry-stranded`, `carry-pending*` and `carry-older`, the application only `last-session`.
 */
export const CARRIED_MARKER_PREFIX = "carried-";
export const LAST_SESSION_MARKER = "last-session";
export const CARRY_STRANDED_MARKER = "carry-stranded";
export const CARRY_PENDING_MARKER_PREFIX = "carry-pending-";
export const CARRY_PENDING_LIVE_MARKER_PREFIX = "carry-pending-live-";

const SAFE_SEGMENT_RE = /^[a-z0-9._-]+$/;

/** `<raw WORKTREE_ROOT>/.soleur-markers`. Throws when the root is not an absolute path. */
export function gitDataMarkerRoot(env: NodeJS.ProcessEnv = process.env): string {
  const root = (env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT).replace(/\/+$/, "");
  if (root === "" || !isAbsolute(root) || root.split("/").includes("..")) {
    throw new Error("git-data markers: WORKTREE_ROOT is not an absolute normalized path");
  }
  return join(root, GIT_DATA_MARKER_DIRNAME);
}

function workspaceSegment(workspaceId: string): string {
  const seg = workspaceId.toLowerCase();
  if (seg === "" || seg === "." || seg === ".." || !SAFE_SEGMENT_RE.test(seg)) {
    throw new Error("git-data markers: unsafe workspace id");
  }
  return seg;
}

/**
 * The per-user part of a marker name. `hashUserId` returns the fixed `pepper_unset` sentinel when the
 * pepper is absent (dev/test only; prd boots with it), which would make every user of one workspace
 * share one marker. Fall back to a plain digest there so markers stay per user.
 */
function gitDataMarkerUserKey(worktreeId: string): string {
  const keyed = hashUserId(worktreeId);
  if (keyed !== "pepper_unset") return keyed;
  return createHash("sha256").update(`soleur-git-data-marker:${worktreeId}`).digest("hex");
}

/** The marker's path. Plain join, no I/O. Throws on a non-absolute root or an unsafe workspace id. */
export function gitDataMarkerPath(kind: GitDataMarkerKind, workspaceId: string, worktreeId: string): string {
  return join(gitDataMarkerRoot(), workspaceSegment(workspaceId), `${kind}-${gitDataMarkerUserKey(worktreeId)}`);
}

function reportMarkerIo(op: string, kind: GitDataMarkerKind | "all" | typeof LAST_SESSION_MARKER, err: unknown): void {
  try {
    // Path-free: only the kind and the errno code travel (the path embeds the workspace id).
    reportSilentFallback(null, {
      feature: "git-data-markers",
      op,
      message: `git-data marker ${op} failed`,
      extra: {
        kind,
        errorCode: (err as NodeJS.ErrnoException | null)?.code ?? (err instanceof Error ? err.name : "unknown"),
      },
    });
  } catch {
    // review: swallowed — a marker is best-effort UI state; reporting must never throw into replication.
  }
}

/** Write (create or touch) a marker. Best-effort: returns false (and reports) on any failure. */
export function writeGitDataMarker(kind: GitDataMarkerKind, workspaceId: string, worktreeId: string): boolean {
  try {
    const path = gitDataMarkerPath(kind, workspaceId, worktreeId);
    mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
    writeFileSync(path, "", { mode: 0o600 });
    return true;
  } catch (err) {
    reportMarkerIo("marker-write", kind, err);
    return false;
  }
}

/**
 * Record that a session starts in the working copy at `workspacePath` (#14806): the file's time is the date. Only for a copy under
 * WORKTREE_ROOT: no other copy is ever carried. Best-effort: a failure is reported.
 */
export function touchLastSession(workspaceId: string, workspacePath: string, now: Date = new Date()): void {
  try {
    const root = gitDataMarkerRoot();
    if (dirname(workspacePath) !== dirname(root)) return;
    const dir = join(root, workspaceSegment(workspaceId));
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    const fd = openSync(join(dir, LAST_SESSION_MARKER), "a", 0o600);
    try {
      futimesSync(fd, now, now);
    } finally {
      closeSync(fd);
    }
  } catch (err) {
    reportMarkerIo("last-session-write", LAST_SESSION_MARKER, err);
  }
}

/** Remove a marker. Returns true only when a marker existed and was removed. Best-effort. */
export function clearGitDataMarker(kind: GitDataMarkerKind, workspaceId: string, worktreeId: string): boolean {
  try {
    unlinkSync(gitDataMarkerPath(kind, workspaceId, worktreeId));
    return true;
  } catch (err) {
    if ((err as NodeJS.ErrnoException | null)?.code !== "ENOENT") reportMarkerIo("marker-clear", kind, err);
    return false;
  }
}

/** Whether the marker is present. Any failure reads as absent (the card is advisory). */
export function hasGitDataMarker(kind: GitDataMarkerKind, workspaceId: string, worktreeId: string): boolean {
  try {
    return statSync(gitDataMarkerPath(kind, workspaceId, worktreeId)).isFile();
  } catch {
    return false;
  }
}

/**
 * The tombstone's file name: the sha256 hex of the lowercased workspace id. Unkeyed on purpose: the redeploy reap
 * (`reap_worktrees_generations` in ci-deploy.sh) recomputes it from a retained working copy's directory name with
 * `sha256sum`, and no raw id stays on disk after the erasure.
 */
export function workspaceErasureTombstoneName(workspaceId: string): string {
  return createHash("sha256").update(workspaceSegment(workspaceId)).digest("hex");
}

/**
 * Record that a workspace was erased on THIS host (CLO M2, #13975): an empty file at
 * `<raw WORKTREE_ROOT>/.soleur-markers/.erased/<workspaceErasureTombstoneName(id)>`. A redeploy keeps an earlier
 * generation's working copy of a workspace that holds a backup-pending marker; the reap collects the tombstones of
 * every generation and deletes each retained copy whose name matches, marker or not, so the erasure reaches it at
 * the next redeploy at the latest. Called by the tenant-artifact reap (account deletion, the per-host reconciler),
 * never by a tree-only delete of a live workspace (its id lives on, and a later retained copy must stay).
 * Never throws and never blocks the erasure: a failure is reported once, on the message path, path-free.
 */
export function writeWorkspaceErasureTombstone(workspaceId: string): boolean {
  try {
    const dir = join(gitDataMarkerRoot(), GIT_DATA_ERASURE_TOMBSTONE_DIRNAME);
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    writeFileSync(join(dir, workspaceErasureTombstoneName(workspaceId)), "", { mode: 0o600 });
    return true;
  } catch (err) {
    try {
      reportSilentFallback(null, {
        feature: "git-data-markers",
        op: "workspace-erasure-tombstone-write",
        message: "workspace erasure tombstone write failed; a retained redeploy copy may outlive the erasure",
        extra: {
          workspaceIdHashPrefix: idHashPrefix(workspaceId),
          errorCode: (err as NodeJS.ErrnoException | null)?.code ?? (err instanceof Error ? err.name : "unknown"),
        },
      });
    } catch {
      // review: swallowed — reporting must never fail an erasure.
    }
    return false;
  }
}

/**
 * Whether this host holds an erasure tombstone for the workspace. A tombstone alone does NOT mean the workspace is gone:
 * the account deletion writes it early, a later step can fail, and nothing removes it, so a live user can have one. A
 * save therefore stops only on a tombstone that appeared while it ran (#14696, git-data-replication.ts). Even that can be
 * an old one, which the redeploy reap copied into this generation just then (#14712). Answers null
 * when the read failed with anything but "absent": reported, path-free, and the caller decides. Never throws.
 */
export function hasWorkspaceErasureTombstone(workspaceId: string): boolean | null {
  try {
    return statSync(
      join(gitDataMarkerRoot(), GIT_DATA_ERASURE_TOMBSTONE_DIRNAME, workspaceErasureTombstoneName(workspaceId)),
    ).isFile();
  } catch (err) {
    if ((err as NodeJS.ErrnoException | null)?.code === "ENOENT") return false;
    reportMarkerIo("workspace-erasure-tombstone-read", "all", err);
    return null;
  }
}

/**
 * Remove `<marker root>/<workspaceId>` (every user's markers for the workspace). Throws on a failure
 * other than "absent", so the reap records it. Used by `reapWorkspace`.
 */
export function removeWorkspaceGitDataMarkers(workspaceId: string): void {
  rmSync(join(gitDataMarkerRoot(), workspaceSegment(workspaceId)), { recursive: true, force: true });
}

/**
 * Remove one user's markers on THIS host (CLO L1): in `workspaceId` only (member removal), or, without it, in every
 * workspace directory under the marker root (account erasure: every workspace the user belongs to, including a
 * retained one). `userId` is resolved to its worktree id here, so the callers never depend on the two being equal.
 * Never throws: a failure is counted, returned and reported ONCE here, on the message path, with the 8-hex id prefix
 * and the count only (never the id or the path, which embeds the workspace id). Both erasure callers rely on this.
 */
export function removeUserGitDataMarkers(userId: string, workspaceId?: string): { failed: number } {
  let failed = 0;
  try {
    const key = gitDataMarkerUserKey(resolveWorktreeId(userId));
    const root = gitDataMarkerRoot();
    let workspaces: string[];
    try {
      workspaces =
        workspaceId !== undefined
          ? [workspaceSegment(workspaceId)]
          : readdirSync(root).filter((n) => SAFE_SEGMENT_RE.test(n) && n !== "." && n !== "..");
    } catch (err) {
      if ((err as NodeJS.ErrnoException | null)?.code !== "ENOENT") throw err;
      workspaces = [];
    }
    for (const ws of workspaces) {
      for (const kind of GIT_DATA_MARKER_KINDS) {
        try {
          unlinkSync(join(root, ws, `${kind}-${key}`));
        } catch (err) {
          if ((err as NodeJS.ErrnoException | null)?.code !== "ENOENT") failed += 1;
        }
      }
    }
  } catch {
    // review: swallowed — an unsafe id, a bad root or an unreadable marker root is one counted failure, reported below.
    failed += 1;
  }
  if (failed > 0) reportMarkerRemovalIncomplete(userId, workspaceId === undefined ? "account" : "workspace", failed);
  return { failed };
}

function reportMarkerRemovalIncomplete(userId: string, scope: "account" | "workspace", failed: number): void {
  try {
    reportSilentFallback(null, {
      feature: "git-data-markers",
      op: "git-data-marker-removal-incomplete",
      message: "git-data marker removal incomplete during erasure; the caller continued",
      extra: { scope, userIdHashPrefix: idHashPrefix(userId), failed },
    });
  } catch {
    // review: swallowed — reporting must never fail an erasure.
  }
}
