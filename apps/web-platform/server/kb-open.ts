import fs from "node:fs";
import path from "node:path";
import { kernelRealpathOfTargetSync, kernelRealpathSync } from "./kernel-realpath.mjs";

const MAX_OPEN_DIRS = 50;

/** Where the notes of this workspace are: its own `knowledge-base` directory, never what a link there points to. */
const realKbRoot = (kbRoot: string): string => path.join(kernelRealpathOfTargetSync(path.dirname(kbRoot)), path.basename(kbRoot));

const refused = (): Error => Object.assign(new Error("ELOOP: not in the knowledge base"), { code: "ELOOP" });

/**
 * Opens a file of a knowledge base for reading. Fails with ELOOP, as O_NOFOLLOW does, when a link on the way leads out of it,
 * `kbRoot` itself included. The check is on the open file, so a path that changes meanwhile does not matter.
 */
export async function openInKb(kbRoot: string, relativePath: string, flags = 0): Promise<fs.promises.FileHandle> {
  const fullPath = path.join(kbRoot, relativePath);
  const { O_RDONLY, O_NOFOLLOW, O_NONBLOCK } = fs.constants;
  const handle = await fs.promises.open(fullPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | flags);
  try {
    const root = realKbRoot(kbRoot);
    const real = process.platform === "linux" ? fs.readlinkSync(`/proc/self/fd/${handle.fd}`) : kernelRealpathSync(fullPath);
    if (real !== root && !real.startsWith(root + path.sep)) throw refused();
    return handle;
  } catch (err) {
    await handle.close().catch(() => {});
    throw err;
  }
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

/** Throws ELOOP when a write to this path, which need not exist yet, would land anywhere else than at this path. */
export function assertWritesInKb(kbRoot: string, relativePath: string): void {
  if (kernelRealpathOfTargetSync(path.join(kbRoot, relativePath)) !== path.join(realKbRoot(kbRoot), relativePath)) throw refused();
}
