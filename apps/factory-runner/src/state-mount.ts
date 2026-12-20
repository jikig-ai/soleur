/**
 * LUKS mount check (ADR-352 D8). The host's `luks-open.sh` writes the sentinel file
 * `<stateDir>/.luks-mapper` onto the mounted mapper filesystem only after a successful open and
 * mount, so the sentinel is present only when the state dir is the encrypted volume. The runner
 * opens SQLite only when the sentinel is present and never creates a database on the root
 * filesystem; every request re-checks it, so an unmount underneath a live process also answers
 * `503 state_store_unavailable`.
 */

import { lstatSync } from "node:fs";
import { join } from "node:path";

import { MOUNT_SENTINEL_NAME, STORE_FILE_NAME } from "./config.ts";

/** Mount state reported on `/health`. */
export type MountState = "mounted" | "unmounted";

/**
 * The sentinel path for a state dir.
 *
 * @param stateDir - Absolute state dir (`/var/lib/factory-runner`).
 * @returns `<stateDir>/.luks-mapper`.
 */
export function sentinelPath(stateDir: string): string {
  return join(stateDir, MOUNT_SENTINEL_NAME);
}

/**
 * The SQLite path for a state dir.
 *
 * @param stateDir - Absolute state dir.
 * @returns `<stateDir>/runner.sqlite`.
 */
export function storePath(stateDir: string): string {
  return join(stateDir, STORE_FILE_NAME);
}

/** A sentinel check: a {@link MountState}, or `check_failed` when `lstat` failed for another reason. */
export type MountCheck = MountState | "check_failed";

/**
 * Reports whether the sentinel is a regular file (a symlink or directory does not count).
 *
 * Only `ENOENT` and `ENOTDIR` mean the sentinel is absent. Any other `lstat` error (`EIO`,
 * `ELOOP`, `EACCES` ...) is `check_failed`: the caller refuses that one request but does not
 * treat a transient error as an unmount.
 *
 * @param stateDir - Absolute state dir.
 * @param onCheckFailed - Called with the error code when the result is `check_failed`.
 * @returns `mounted` when the sentinel is a regular file, `unmounted` when it is absent or not a
 *   regular file, else `check_failed`.
 */
export function checkStateMount(stateDir: string, onCheckFailed?: (code: string) => void): MountCheck {
  try {
    return lstatSync(sentinelPath(stateDir)).isFile() ? "mounted" : "unmounted";
  } catch (err) {
    const code = err instanceof Error && "code" in err ? err.code : undefined;
    if (code === "ENOENT" || code === "ENOTDIR") return "unmounted";
    onCheckFailed?.(typeof code === "string" ? code : "unknown");
    return "check_failed";
  }
}
