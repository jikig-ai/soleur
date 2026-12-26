// The real path of a file that a session names, resolved by the kernel in one lookup.
//
// `fs.realpathSync` and `fs.realpathSync.native` both walk the path in user space, one link at a time. The kernel's own lookup
// allows 40 symlinks in all and texts of 4096 characters, and it is what every tool that opens the file uses. A check that
// needs the real path of something that a session or a repository can shape takes it from this module.
//
// `inngest/cron-bash-allowlist-hook.mjs` has a copy of everything below the imports, because that file must not load another one;
// test/kernel-realpath.test.ts keeps the two equal.

import { closeSync, constants, fstatSync, lstatSync, openSync, readlinkSync, realpathSync } from "node:fs";
import { join, sep } from "node:path";

const O_PATH = 0o10000000; // Linux; Node has no constant for it. The file is found but not opened, so a FIFO does not block.

/**
 * @param {string} path
 * @returns {string} the real path; otherwise throws the kernel's error (ENOENT, ELOOP, ENAMETOOLONG, EACCES, ENOTDIR, EMFILE),
 *   or ESTALE when the file has no path
 */
export function kernelRealpathSync(path) {
  if (process.platform !== "linux") return realpathSync.native(path);
  // A file that another process replaces by rename at this moment fails the check below, so look again before giving up.
  for (let tries = 3; tries > 0; tries--) {
    const fd = openSync(path, O_PATH | constants.O_RDONLY);
    try {
      let real;
      try {
        real = readlinkSync(`/proc/self/fd/${fd}`);
      } catch (err) {
        if (/** @type {NodeJS.ErrnoException} */ (err).code !== "ENOENT") throw err;
        return realpathSync.native(path); // no /proc here; the file itself was found
      }
      // The text must lead back to the same file: a pipe reads as `pipe:[1]`, a file removed meanwhile as `<path> (deleted)`.
      const here = fstatSync(fd);
      const there = lstatSync(real, { throwIfNoEntry: false });
      if (there?.ino === here.ino && there.dev === here.dev) return real;
    } finally {
      closeSync(fd);
    }
  }
  // Never ENOENT here: callers take that for a file that is yet to be written.
  throw Object.assign(new Error("ESTALE: the file has no path that leads back to it"), { code: "ESTALE" });
}

/**
 * As above, and for a path that does not exist yet: the real path of its deepest existing ancestor plus the missing rest.
 * Throws when an existing part cannot be resolved, a link without a target included, because a write would follow that link.
 *
 * @param {string} path absolute and normalised
 * @returns {string}
 */
export function kernelRealpathOfTargetSync(path) {
  try {
    return kernelRealpathSync(path);
  } catch (err) {
    if (/** @type {NodeJS.ErrnoException} */ (err).code !== "ENOENT") throw err;
  }
  // When a prefix exists, every shorter one does too, so the longest is found by halving.
  const parts = path.split(sep);
  let found = 1; // "/"
  let missing = parts.length + 1;
  while (missing - found > 1) {
    const mid = (found + missing) >> 1;
    try {
      lstatSync(parts.slice(0, mid).join(sep));
      found = mid;
    } catch (err) {
      if (/** @type {NodeJS.ErrnoException} */ (err).code !== "ENOENT") throw err;
      missing = mid;
    }
  }
  return join(kernelRealpathSync(parts.slice(0, found).join(sep) || sep), ...parts.slice(found));
}
