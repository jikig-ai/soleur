import fs from "node:fs";
import path from "node:path";
import { kernelRealpathOfTargetSync, kernelRealpathSync } from "./kernel-realpath.mjs";
import { hashUserId, reportSilentFallback } from "./observability";

const MAX_OPEN_DIRS = 50;

/** Where the notes of this workspace are: its own `knowledge-base` directory, never what a link there points to. */
const realKbRoot = (kbRoot: string): string => path.join(kernelRealpathOfTargetSync(path.dirname(kbRoot)), path.basename(kbRoot));

const inside = (root: string, real: string): boolean => real === root || real.startsWith(root + path.sep);

const refused = (): Error => Object.assign(new Error("ELOOP: not in the knowledge base"), { code: "ELOOP" });

/**
 * Opens a file of a knowledge base for reading. Fails with ELOOP, as O_NOFOLLOW does, when a link on the way leads out of it,
 * `kbRoot` itself included. With O_DIRECTORY a link as the last part fails with ENOTDIR. On Linux the check is on the open file,
 * so a path that changes meanwhile does not matter.
 */
export async function openInKb(kbRoot: string, relativePath: string, flags = 0): Promise<fs.promises.FileHandle> {
  const fullPath = path.join(kbRoot, relativePath);
  const { O_RDONLY, O_NOFOLLOW, O_NONBLOCK } = fs.constants;
  const handle = await fs.promises.open(fullPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | flags);
  try {
    const root = realKbRoot(kbRoot);
    const real = process.platform === "linux" ? fs.readlinkSync(`/proc/self/fd/${handle.fd}`) : kernelRealpathSync(fullPath);
    if (!inside(root, real)) throw refused();
    return handle;
  } catch (err) {
    await handle.close().catch(() => {});
    throw err;
  }
}

/** The content of a file of a knowledge base, opened with the same check. */
export async function readKbFile(kbRoot: string, relativePath: string): Promise<Buffer> {
  const handle = await openInKb(kbRoot, relativePath);
  try {
    return await handle.readFile();
  } finally {
    await handle.close().catch(() => {});
  }
}

const reported = new Set<string>();

/** Tells us, once per process, about a knowledge base that is refused as a whole: its founder sees an empty one. */
export function reportRefusedRoot(kbRoot: string, err: unknown): void {
  const { code } = err as NodeJS.ErrnoException;
  if ((code !== "ELOOP" && code !== "ENOTDIR") || reported.has(kbRoot)) return;
  if (reported.size >= 1000) reported.clear();
  reported.add(kbRoot);
  // Neither the path nor the id: for a founder's own workspace the id is the user id.
  reportSilentFallback(Object.assign(new Error(`knowledge base refused: ${code}`), { code }), {
    feature: "kb-open",
    op: "root-refused",
    extra: { workspaceIdHash: hashUserId(path.basename(path.dirname(kbRoot))) },
  });
}

let openDirs = 0;
const waiting: (() => void)[] = [];

/** The entries of a directory of a knowledge base, with the same check. At most MAX_OPEN_DIRS are open at one time. */
export async function readKbDir(kbRoot: string, relativePath: string): Promise<fs.Dirent[]> {
  if (openDirs >= MAX_OPEN_DIRS) await new Promise<void>((resolve) => waiting.push(resolve));
  else openDirs++;
  try {
    const handle = await openInKb(kbRoot, relativePath, fs.constants.O_DIRECTORY);
    try {
      const dir = process.platform === "linux" ? `/proc/self/fd/${handle.fd}` : path.join(kbRoot, relativePath);
      return await fs.promises.readdir(dir, { withFileTypes: true });
    } finally {
      await handle.close().catch(() => {});
    }
  } finally {
    const next = waiting.shift();
    if (next) next();
    else openDirs--;
  }
}

/** Throws ELOOP when a write to this path, which need not exist yet, would land outside the knowledge base. */
export function assertWritesInKb(kbRoot: string, relativePath: string): void {
  if (!inside(realKbRoot(kbRoot), kernelRealpathOfTargetSync(path.join(kbRoot, relativePath)))) throw refused();
}
