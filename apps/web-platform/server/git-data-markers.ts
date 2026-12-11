// Host-only, per-user git-data state markers (#13891, CTO V1, CLO L1).
//
// Two kinds, both empty files:
//   - `overlay-pending`: a fresh graft could not load the user's latest saved work from the git-data
//     store (written BEFORE the overlay fetch, cleared on a clean overlay outcome, or once a later
//     session end made zero rescues and its main push succeeded);
//   - `backup-pending`: a session-end replication did not complete (written on any throw or shed,
//     cleared when the main push succeeds).
//
// They drive ONLY the in-chat `workspace_storage_notice` card and the agent's prompt directive. Data
// safety does NOT rest on them: the pre-push check in git-data-replication.ts runs on every push
// (CTO V2), so deleting a marker can never switch it off (CLO L1).
//
// WHERE: `<raw WORKTREE_ROOT>/.soleur-markers/<workspaceId lowercased>/<kind>-<keyed hash of the
// worktree id>`. Outside every workspace tree, so neither the agent nor a teammate's agent can write,
// fake or hide another user's marker (the sandbox denies the whole WORKTREE_ROOT). A plain join: no git
// call. The dot directory is skipped by the orphan sweep (dot names never match its UUID filter) and
// removed by `reapWorkspace` (server/workspace.ts), by account erasure and by member removal.
//
// The file name carries `hashUserId(worktreeId)` (a peppered HMAC; the worktree id IS the user id,
// resolveWorktreeId), never a raw id: it is pseudonymous personal data (CLO L1), erased with the user.

import { mkdirSync, readdirSync, rmSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { isAbsolute, join } from "node:path";
import { hashUserId, reportSilentFallback } from "./observability";

export const GIT_DATA_MARKER_KINDS = ["overlay-pending", "backup-pending"] as const;
export type GitDataMarkerKind = (typeof GIT_DATA_MARKER_KINDS)[number];

/** The marker directory's name directly under the raw WORKTREE_ROOT. */
export const GIT_DATA_MARKER_DIRNAME = ".soleur-markers";

// The default of workspace-resolver.ts's WORKTREE_ROOT_DEFAULT (not exported there).
const WORKTREE_ROOT_DEFAULT = "/var/lib/soleur/worktrees";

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
export function gitDataMarkerUserKey(worktreeId: string): string {
  const keyed = hashUserId(worktreeId);
  if (keyed !== "pepper_unset") return keyed;
  return createHash("sha256").update(`soleur-git-data-marker:${worktreeId}`).digest("hex");
}

/** The marker's path. Plain join, no I/O. Throws on a non-absolute root or an unsafe workspace id. */
export function gitDataMarkerPath(kind: GitDataMarkerKind, workspaceId: string, worktreeId: string): string {
  return join(gitDataMarkerRoot(), workspaceSegment(workspaceId), `${kind}-${gitDataMarkerUserKey(worktreeId)}`);
}

function reportMarkerIo(op: string, kind: GitDataMarkerKind | "all", err: unknown): void {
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
    mkdirSync(join(path, ".."), { recursive: true, mode: 0o700 });
    writeFileSync(path, "", { mode: 0o600 });
    return true;
  } catch (err) {
    reportMarkerIo("marker-write", kind, err);
    return false;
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
 * Remove `<marker root>/<workspaceId>` (every user's markers for the workspace). Throws on a failure
 * other than "absent", so the reap records it. Used by `reapWorkspace`.
 */
export function removeWorkspaceGitDataMarkers(workspaceId: string): void {
  rmSync(join(gitDataMarkerRoot(), workspaceSegment(workspaceId)), { recursive: true, force: true });
}

/**
 * Remove one user's markers on THIS host (CLO L1): in `workspaceId` only, or, without it, in every
 * workspace directory under the marker root (account erasure: every workspace the user belongs to,
 * including a retained one). Never throws; returns how many removals failed.
 */
export function removeUserGitDataMarkers(worktreeId: string, workspaceId?: string): { failed: number } {
  let failed = 0;
  let workspaces: string[];
  try {
    if (workspaceId !== undefined) {
      workspaces = [workspaceSegment(workspaceId)];
    } else {
      workspaces = readdirSync(gitDataMarkerRoot()).filter((n) => SAFE_SEGMENT_RE.test(n) && n !== "." && n !== "..");
    }
  } catch (err) {
    if ((err as NodeJS.ErrnoException | null)?.code === "ENOENT") return { failed: 0 };
    return { failed: 1 };
  }
  const key = gitDataMarkerUserKey(worktreeId);
  for (const ws of workspaces) {
    for (const kind of GIT_DATA_MARKER_KINDS) {
      try {
        unlinkSync(join(gitDataMarkerRoot(), ws, `${kind}-${key}`));
      } catch (err) {
        if ((err as NodeJS.ErrnoException | null)?.code !== "ENOENT") failed += 1;
      }
    }
  }
  return { failed };
}
