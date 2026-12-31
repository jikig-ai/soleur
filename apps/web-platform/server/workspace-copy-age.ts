import { lstatSync } from "node:fs";

/**
 * #14806 — is a workspace's working copy on this host older than its last repository disconnect or change? Rule S1 to S3
 * of the CLO ruling of 2026-12-29 and Q1 of cto-ruling-pr-1b-1.md. No other server module is imported here, so a container
 * that only reads the volume can use the same rule.
 *
 * It holds only while a new copy always gets a new folder: a tool that copies the volume must not reuse a workspace's folder
 * across a repository change (ADR-358, "A copy that outlived its repository", also for the leftovers that it cannot see).
 */

/**
 * A copy counts as a leftover only when it is older than the recorded time by more than this. The folder's time comes from
 * the host and the recorded time from the database: with a slow host clock a copy made just AFTER the disconnect looks
 * older than it, and deleting that one would lose live work.
 */
export const COPY_CLOCK_MARGIN_MS = 10 * 60_000;

/** `stale`: a leftover, delete it. `unsure` and `unreadable`: delete nothing, report. `current`: nothing to do. */
export type CopyAge = "current" | "stale" | "unsure" | "unreadable";

export function classifyCopyAge(birthMs: number, disconnectedAtMs: number | null): CopyAge {
  if (disconnectedAtMs === null) return "current";
  // Some filesystems report 0 for a creation time they do not keep.
  if (!(birthMs > 0) || !Number.isFinite(disconnectedAtMs)) return "unreadable";
  if (birthMs >= disconnectedAtMs) return "current";
  return birthMs < disconnectedAtMs - COPY_CLOCK_MARGIN_MS ? "stale" : "unsure";
}

/**
 * `<creation time in seconds>.<inode>` of the folder at `path` when it is `stale`, else `null`. The age and both numbers come from one
 * look, so a caller that finds the same numbers again (`stat -c %W.%i`) has the folder that was judged, and not one made since.
 */
export function leftoverFolderId(path: string, disconnectedAtMs: number | null): string | null {
  try {
    const st = lstatSync(path, { bigint: true });
    if (!st.isDirectory() || classifyCopyAge(Number(st.birthtimeMs), disconnectedAtMs) !== "stale") return null;
    return `${st.birthtimeNs / 1_000_000_000n}.${st.ino}`;
  } catch {
    return null;
  }
}

/** {@link classifyCopyAge} for the folder at `path`. Synchronous, so that a caller can act on the answer in the same tick. */
export function probeCopyAge(path: string, disconnectedAtMs: number | null): CopyAge {
  if (disconnectedAtMs === null) return "current";
  try {
    const st = lstatSync(path);
    return st.isDirectory() ? classifyCopyAge(st.birthtimeMs, disconnectedAtMs) : "unreadable";
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === "ENOENT" ? "current" : "unreadable";
  }
}
