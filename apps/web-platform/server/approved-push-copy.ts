/**
 * The copy of a workspace's object store into a directory of the server (#14597, ADR-309 9b). `fs` only: no git runs here and
 * nothing is parsed except the object count in a pack header.
 *
 * Every directory is opened relative to its parent's descriptor (`/proc/self/fd/<parent>/<name>`), without following a link,
 * and the parent stays open for as long as a child is opened from it. A name that is swapped in the workspace after its parent
 * was opened therefore changes nothing. Size, type and bytes of a file come from one descriptor. A host without
 * `/proc/self/fd` refuses; there is no fallback to joined paths.
 *
 * Only object names are copied: two hex digits plus 38 hex digits, and `<word>-<40 hex>` with `.pack` or `.idx`. The bytes are not
 * trusted afterwards either: the import names every object by the hash of its content.
 *
 * Order: packs, loose objects, then packs that are new since the first listing. A repack moves objects from loose files into
 * a new pack, or from one pack into another, before it deletes the old copy; one of the three passes sees each object.
 *
 * Calls are synchronous in slices of about 10 ms, with a yield in between: awaiting each call costs twenty times as much on a
 * store of many small files.
 */
import { closeSync, constants, existsSync, fstatSync, mkdirSync, opendirSync, openSync, readSync, writeSync } from "node:fs";
import { join } from "node:path";

import { HEX40, readSmallRegularFile, SmallFileError } from "./approval/workspace-head";
import { APPROVED_PUSH_LIMITS, ApprovedPushRefusal, type ApprovedPushRefusalReason } from "./approved-push-runs";
import { errnoCode } from "./errno-code";

const OPEN_DIR = constants.O_RDONLY | constants.O_DIRECTORY | constants.O_NOFOLLOW;
const OPEN_FILE = constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK;
const CREATE_FILE = constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW;
const FAN_OUT = /^[0-9a-f]{2}$/;
const LOOSE_NAME = /^[0-9a-f]{38}$/;
const PACK_NAME = /^[a-z]+-[0-9a-f]{40}\.(?:pack|idx)$/;
const SHALLOW_MAX_BYTES = 64 * 1024;
const READ_BYTES = 1024 * 1024;
/** What a file takes on disk beyond its bytes, at most. */
const BLOCK_BYTES = 4096;
const SLICE_MS = 10;

/** Test seam: called with the path below `.git` (or `.git` itself) after the parent was opened and before the child is. */
export type BeforeOpen = (what: string) => void;

/** The held descriptors of `<workspace>/.git` and its `objects`, and the validated lines of `shallow`. */
export interface WorkspaceStore {
  readonly objectsFd: number;
  /** `undefined` when the workspace is not shallow. */
  readonly shallow: readonly string[] | undefined;
  close(): void;
}

/** What was read from the store so far. When a limit refuses, it includes the entry or file that went over it, but not the objects of a refused pack. */
export interface CopyUse {
  readonly bytes: number;
  readonly entries: number;
  /** Object counts in the copied pack headers plus loose files. */
  readonly objects: number;
}

export interface CopyOptions {
  readonly signal: AbortSignal;
  readonly maxBytes: number;
  readonly maxEntries: number;
  /** Told the totals at every checkpoint, and once more when the copy fails or is stopped. */
  readonly onUse?: (use: CopyUse) => void;
  /** Asked after `onUse` at the start, every `checkpointBytes` of disk space and at the end. It refuses by throwing. */
  readonly checkSpace?: () => void;
  readonly checkpointBytes?: number;
  readonly beforeOpen?: BeforeOpen;
  /** Test seam: 0 yields after every step. */
  readonly sliceMs?: number;
}

const childOf = (fd: number, name: string): string => `/proc/self/fd/${fd}/${name}`;

/** The errnos of a name that is not what git would have written there. `ENXIO` is a socket. */
const REDIRECT_ERRNOS: ReadonlySet<string> = new Set(["ELOOP", "ENOTDIR", "ENXIO"]);
const FULL_ERRNOS: ReadonlySet<string> = new Set(["ENOSPC", "EDQUOT"]);

/** Maps an fs failure to its closed reason; the original error, which carries a path, stays here. */
function refusalOf(err: unknown, redirect: ApprovedPushRefusalReason = "object_store_redirect"): unknown {
  if (err instanceof ApprovedPushRefusal) return err;
  const code = errnoCode(err) ?? "unknown";
  if (REDIRECT_ERRNOS.has(code)) return new ApprovedPushRefusal(redirect);
  if (FULL_ERRNOS.has(code)) return new ApprovedPushRefusal("disk_reserve", code);
  return new ApprovedPushRefusal("setup_failed", code);
}

const isGone = (err: unknown): boolean => errnoCode(err) === "ENOENT";

function closeQuietly(fd: number): void {
  try {
    closeSync(fd);
  } catch {
    // The descriptor is gone either way.
  }
}

/** `shallow` of the held `.git`: at most 64 KiB of 40-hex lines, else `shallow_invalid`; a missing or empty file is `undefined`. */
function readShallowLines(gitFd: number): readonly string[] | undefined {
  let body: string;
  try {
    body = readSmallRegularFile(childOf(gitFd, "shallow"), SHALLOW_MAX_BYTES);
  } catch (err) {
    if (err instanceof SmallFileError && err.code === "ENOENT") return undefined;
    if (err instanceof SmallFileError && err.code === "IO") throw new ApprovedPushRefusal("setup_failed", "shallow_io");
    throw new ApprovedPushRefusal("shallow_invalid");
  }
  const lines = body.split("\n");
  if (lines.at(-1) === "") lines.pop();
  if (!lines.every((l) => HEX40.test(l))) throw new ApprovedPushRefusal("shallow_invalid");
  return lines.length === 0 ? undefined : lines;
}

/**
 * Opens the workspace, its `.git` and `objects`, each from the descriptor before it, and reads `shallow` through the held `.git`.
 * The caller closes the result.
 */
export function openWorkspaceStore(workspacePath: string, beforeOpen?: BeforeOpen): WorkspaceStore {
  const held: number[] = [];
  const close = (): void => {
    for (const fd of held.splice(0)) closeQuietly(fd);
  };
  const hold = (path: string, onMissing: ApprovedPushRefusalReason, onRedirect: ApprovedPushRefusalReason): number => {
    try {
      const fd = openSync(path, OPEN_DIR);
      held.push(fd);
      return fd;
    } catch (err) {
      if (isGone(err) && onMissing !== "setup_failed") throw new ApprovedPushRefusal(onMissing);
      throw refusalOf(err, onRedirect);
    }
  };
  try {
    // The workspace root is the server's own path: a missing one, or a link in its place, says nothing about its content.
    const wsFd = hold(workspacePath, "setup_failed", "setup_failed");
    if (!existsSync(`/proc/self/fd/${wsFd}`)) throw new ApprovedPushRefusal("setup_failed", "no_proc_fd");
    beforeOpen?.(".git");
    const gitFd = hold(childOf(wsFd, ".git"), "git_dir_not_plain", "git_dir_not_plain");
    const shallow = readShallowLines(gitFd);
    beforeOpen?.("objects");
    const objectsFd = hold(childOf(gitFd, "objects"), "git_dir_not_plain", "object_store_redirect");
    return { objectsFd, shallow, close };
  } catch (err) {
    close();
    throw err;
  }
}

/**
 * Copies the packs and loose objects of `store` into `destObjects`, a fresh directory of the server that already has `pack`.
 * Throws `ApprovedPushRefusal`, or the signal's reason when it is aborted.
 */
export async function copyWorkspaceObjects(store: WorkspaceStore, destObjects: string, opts: CopyOptions): Promise<CopyUse> {
  const sliceMs = opts.sliceMs ?? SLICE_MS;
  const checkpointBytes = opts.checkpointBytes ?? APPROVED_PUSH_LIMITS.checkpointBytes;
  const buf = Buffer.allocUnsafe(READ_BYTES);
  let bytes = 0;
  let entries = 0;
  let objects = 0;
  let sinceCheckpoint = 0;
  let sliceStart = performance.now();

  /** Gives the event loop a turn once the slice is used up; the abort signal is read there. */
  const pause = async (): Promise<void> => {
    if (performance.now() - sliceStart < sliceMs) return;
    await new Promise<void>((r) => setImmediate(r));
    opts.signal.throwIfAborted();
    sliceStart = performance.now();
  };

  const checkpoint = (): void => {
    sinceCheckpoint = 0;
    opts.onUse?.({ bytes, entries, objects });
    opts.checkSpace?.();
  };
  const charge = (diskBytes: number): void => {
    sinceCheckpoint += diskBytes;
    if (sinceCheckpoint >= checkpointBytes) checkpoint();
  };

  /** The names in the held directory `fd`, each charged against the one entry budget as it is read. */
  const list = async (fd: number): Promise<string[]> => {
    const names: string[] = [];
    const dir = opendirSync(`/proc/self/fd/${fd}`, { bufferSize: 256 });
    try {
      for (let e = dir.readSync(); e !== null; e = dir.readSync()) {
        if (++entries > opts.maxEntries) throw new ApprovedPushRefusal("object_store_too_large", "entries");
        names.push(e.name);
        await pause();
      }
    } finally {
      dir.closeSync();
    }
    return names;
  };

  /** One file, exclusive on the target side. `false` when it vanished since the listing. */
  const copyFile = async (dirFd: number, name: string, dest: string, isPack: boolean): Promise<boolean> => {
    let src: number;
    try {
      src = openSync(childOf(dirFd, name), OPEN_FILE);
    } catch (err) {
      if (isGone(err)) return false;
      throw err;
    }
    try {
      const st = fstatSync(src);
      if (!st.isFile()) throw new ApprovedPushRefusal("object_store_redirect");
      if (bytes + st.size > opts.maxBytes) {
        bytes += st.size;
        throw new ApprovedPushRefusal("object_store_too_large", "bytes");
      }
      const out = openSync(dest, CREATE_FILE, 0o600);
      try {
        let off = 0;
        while (off < st.size) {
          const n = readSync(src, buf, 0, Math.min(READ_BYTES, st.size - off), off);
          if (n === 0) break; // truncated meanwhile: the import refuses what is missing
          if (off === 0 && isPack && n >= 12) objects += buf.readUInt32BE(8);
          for (let w = 0; w < n; ) w += writeSync(out, buf, w, n - w);
          off += n;
          bytes += n;
          charge(n);
          await pause();
        }
      } finally {
        closeQuietly(out);
      }
      if (!isPack && !dest.endsWith(".idx")) objects++;
      charge(BLOCK_BYTES); // a store of many tiny files fills the disk long before its bytes add up
      return true;
    } finally {
      closeQuietly(src);
    }
  };

  /** Opens `objects/<name>` from the held `objects`; `undefined` when it is gone. */
  const openChildDir = (name: string): number | undefined => {
    opts.beforeOpen?.(`objects/${name}`);
    try {
      return openSync(childOf(store.objectsFd, name), OPEN_DIR);
    } catch (err) {
      if (isGone(err)) return undefined;
      throw err;
    }
  };

  const copied = new Set<string>();
  const copyDir = async (name: string, accept: RegExp): Promise<void> => {
    const fd = openChildDir(name);
    if (fd === undefined) return;
    try {
      for (const entry of await list(fd)) {
        const key = `${name}/${entry}`;
        if (!accept.test(entry) || copied.has(key)) continue;
        opts.beforeOpen?.(`objects/${key}`);
        if (await copyFile(fd, entry, join(destObjects, name, entry), entry.endsWith(".pack"))) copied.add(key);
        await pause();
      }
    } finally {
      closeQuietly(fd);
    }
  };

  try {
    opts.signal.throwIfAborted();
    checkpoint();
    await copyDir("pack", PACK_NAME);
    opts.beforeOpen?.("objects/*");
    for (const name of await list(store.objectsFd)) {
      if (!FAN_OUT.test(name)) continue;
      mkdirSync(join(destObjects, name), { mode: 0o700 });
      await copyDir(name, LOOSE_NAME);
    }
    opts.beforeOpen?.("objects/pack again");
    await copyDir("pack", PACK_NAME);
    checkpoint();
    opts.signal.throwIfAborted();
    return { bytes, entries, objects };
  } catch (err) {
    opts.onUse?.({ bytes, entries, objects });
    if (opts.signal.aborted) throw opts.signal.reason;
    throw refusalOf(err);
  }
}
