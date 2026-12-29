/**
 * Is a directory the mount point of the encrypted `workspaces` volume? Read from the kernel, never from the directory: a failed
 * mount leaves an ordinary empty directory behind. A leaf, so the erasure reconciler and the unflushed-work count
 * (server/worktree-flush.ts) share one proof without sharing the reconciler's imports.
 */
import { readFileSync } from "node:fs";

/** The dm-crypt mapper name the workspaces volume is opened under (cloud-init `cryptsetup open ... workspaces`). */
export const WORKSPACES_DM_NAME = "workspaces";

/** The kernel views the root proof reads, injectable for tests. */
export interface RootProofSys {
  /** /proc/self/mountinfo of THIS process (the container's own mount namespace). */
  mountinfo: () => string;
  /** /sys/dev/block/<maj:min>/dm/name for a device-mapper device. */
  dmName: (majMin: string) => string;
}

export const defaultRootProofSys: RootProofSys = {
  mountinfo: () => readFileSync("/proc/self/mountinfo", "utf8"),
  dmName: (majMin) => readFileSync(`/sys/dev/block/${majMin}/dm/name`, "utf8"),
};

/** mountinfo escapes space, tab, newline and backslash as \ooo octal. */
function unescapeMountField(f: string): string {
  return f.replace(/\\([0-7]{3})/g, (_, o: string) => String.fromCharCode(parseInt(o, 8)));
}

/**
 * Is `root` the mount point of a filesystem backed by the `workspaces` dm mapper, in THIS process's mount
 * namespace? The LAST mountinfo entry for the mount point wins (stacked mounts). The source is either
 * `/dev/mapper/workspaces` or a `/dev/dm-N` whose sysfs dm name is `workspaces` (CTO D2, deployment seat).
 * Throws when mountinfo is unreadable.
 */
export function mountedOnWorkspacesMapper(root: string, sys: RootProofSys): boolean {
  const text = sys.mountinfo();
  let hit: { majMin: string; source: string } | null = null;
  for (const line of text.split("\n")) {
    const fields = line.split(" ");
    const sep = fields.indexOf("-");
    if (fields.length < 7 || sep < 6 || fields.length < sep + 3) continue;
    if (unescapeMountField(fields[4]) !== root) continue;
    hit = { majMin: fields[2], source: unescapeMountField(fields[sep + 2]) };
  }
  if (!hit) return false;
  if (hit.source === `/dev/mapper/${WORKSPACES_DM_NAME}`) return true;
  if (/^\/dev\/dm-[0-9]+$/.test(hit.source) && /^[0-9]+:[0-9]+$/.test(hit.majMin)) {
    try {
      return sys.dmName(hit.majMin).trim() === WORKSPACES_DM_NAME;
    } catch {
      return false;
    }
  }
  return false;
}
