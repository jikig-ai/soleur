/**
 * The one safe writer for the files the dispatcher (uid soleur, no sandbox) puts in a tenant's workspace: the askpass helper
 * and the broker session's CA bundle (#11637 PR-3b2 review B2; security F-1/F-2). Their directory, `<workspace>/.git` or the
 * workspace root, is writable by the agent's sandbox, so a prompt-injected agent can plant a symlink at any name it can guess.
 * A plain `writeFileSync` follows it and truncates the link's target, outside the sandbox.
 *
 * So the writer never writes through an existing file, and never opens a name an agent could have planted:
 *   - the bytes go to a fresh tmp name with 128 random bits, opened `O_CREAT | O_EXCL | O_NOFOLLOW` (an existing name of any
 *     kind, a dangling symlink included, fails instead of being followed);
 *   - `rename(2)` then publishes it. A rename replaces whatever is at the final name (a symlink is replaced, never followed);
 *   - the directory is chosen with `lstat`: `.git` must be a real directory, not a link or a file (`sessionFileDir`).
 * Residual (security S-N1): `.git` is checked once, and every later path still goes through it. An agent that swaps `.git` for
 * a symlink after the `lstat` makes the open, the rename, the old-bundle sweep and a later teardown unlink follow it as a
 * directory, into any directory the dispatcher's uid can write. There the dispatcher can create the tmp file and its final
 * file; the rename can replace an existing `.soleur-askpass.sh` (with the same bytes and mode: the only file of that name is
 * another workspace's askpass); the sweep and the unlink can remove a CA bundle (a random name only the dispatcher creates).
 * No existing file is ever opened, truncated or written through. Node has no `openat`, so the window is not closed further.
 */
import { closeSync, constants, fchmodSync, lstatSync, openSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { join } from "node:path";

/** `.git` exists but is not a real directory. `code` is an errno name (CLO L22: only the errno name is ever reported). */
export class SessionFileDirError extends Error {
  readonly code: "ELOOP" | "ENOTDIR";
  constructor(code: "ELOOP" | "ENOTDIR") {
    super(`session file directory refused (${code})`);
    this.name = "SessionFileDirError";
    this.code = code;
  }
}

/** `<workspace>/.git` when it is a real directory (`lstat`, never followed); the workspace root when `.git` is absent. */
export function sessionFileDir(workspacePath: string): string {
  // nosemgrep: path-join-resolve-traversal -- workspacePath is server-resolved (fetchUserWorkspacePath, ADR-044), never user-tainted input.
  const gitDir = join(workspacePath, ".git");
  let st;
  try {
    st = lstatSync(gitDir);
  } catch (err) {
    if ((err as NodeJS.ErrnoException)?.code === "ENOENT") return workspacePath;
    throw err;
  }
  if (st.isSymbolicLink()) throw new SessionFileDirError("ELOOP");
  if (!st.isDirectory()) throw new SessionFileDirError("ENOTDIR");
  return gitDir;
}

const SAFE_NAME = /^[A-Za-z0-9._-]+$/;

/**
 * Write `body` to `<dir>/<name>` with exactly `mode`, through an exclusive, no-follow tmp file and a rename. Returns the final
 * path. Throws on any failure, after removing its tmp file.
 */
export function writeSessionFileSafely(dir: string, name: string, body: string, mode: number): string {
  if (!SAFE_NAME.test(name) || name === "." || name === "..") throw new Error("session file name is not a plain file name");
  const finalPath = join(dir, name);
  const tmpPath = join(dir, `${name}.${randomBytes(16).toString("hex")}.tmp`);
  const fd = openSync(tmpPath, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW, mode);
  try {
    try {
      fchmodSync(fd, mode); // the umask never changes the mode
      writeFileSync(fd, body);
    } finally {
      closeSync(fd);
    }
    renameSync(tmpPath, finalPath);
  } catch (err) {
    removeSessionFile(tmpPath);
    throw err;
  }
  return finalPath;
}

/** Best-effort unlink (a symlink is removed itself, never its target); a missing file is fine. Never throws. */
export function removeSessionFile(path: string): void {
  try {
    unlinkSync(path);
  } catch {
    // ENOENT (already gone) or the directory went away with the workspace: nothing to clean.
  }
}
