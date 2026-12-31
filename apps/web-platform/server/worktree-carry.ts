/**
 * Which workspace copies of an older generation a deploy may delete, and which it has to carry over (#14806, ADR-358).
 *
 * `checkCopies` runs while the old app still serves, and writes one line per copy as soon as it is known, so that a run which is
 * stopped keeps what it found out. `recheckCopies` runs after that app has stopped, and names the saved copies that nothing changed
 * in the meantime. The root helper in infra/ci-deploy.sh reads both. Without a line of exactly this form it keeps a copy, so
 * every failure here can only keep more. Only `saved`, `gone` and `disconnected` let a deploy delete one.
 *
 * The lines hold workspace ids: they go to the file of this deploy and to no log.
 */
import { lstatSync, readdirSync } from "node:fs";
import { join } from "node:path";

import { leftoverFolderId } from "./workspace-copy-age";
import { readTree, type CountDeps, type CountUnknownReason, type TreeClass, type Verdict } from "./worktree-flush-count";
import { copyMark } from "./worktree-snapshot";

const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const COPY_RE = new RegExp(`^${UUID}$`);
const SAVED_RE = new RegExp(`^(${UUID}) saved ([0-9a-f]{64})$`);
/** The grammar that the root helper accepts. After `disconnected`: which folder was judged, see {@link leftoverFolderId}. */
export const CARRY_LINE_RE = new RegExp(`^${UUID} (?:saved [0-9a-f]{64}|move live (?:edits|no-entry|unread)|move unproven|gone|disconnected [0-9]+\\.[0-9]+)$`);

const COPY_TIMEOUT_MS = 60_000;

export type CarryCheckDeps = Pick<CountDeps, "copy" | "root" | "scratchDir" | "rootProof" | "owner" | "listStore" | "snapshot"> & {
  /** When the workspace's repository was last disconnected or changed, `null` for never. Throws when the database gave no answer. */
  readonly disconnectedAt: (workspaceId: string) => Promise<number | null>;
  /** No copy is started after this time (epoch, ms). */
  readonly deadline: number;
  readonly write: (line: string) => void;
  readonly now?: () => number;
};

/** For the log's totals only: users can edit the refs it rests on, so it never decides anything. */
function classOf({ reason, read }: Verdict): "edits" | "no-entry" | "unread" {
  if (read === undefined || reason === "changed_while_read" || read.units.some((u) => u.state === "unreadable")) return "unread";
  return read.edits ? "edits" : "no-entry";
}

/** What may be deleted. A record, so that a class added later does not compile until somebody has decided. */
const SAVED: Record<TreeClass, boolean> = { clean: true, flushed: true, settled: true, unflushed: false };

async function verdictOf(deps: CarryCheckDeps, id: string, timeoutMs: number): Promise<string> {
  let owner: Awaited<ReturnType<CountDeps["owner"]>>;
  try {
    owner = await deps.owner(id);
  } catch {
    return "move unproven";
  }
  if (owner.gone) return "gone";
  try {
    // Only a certain leftover: in doubt, the ordinary finding decides (CLO rules S1 and S2, CTO ruling Q10).
    const leftover = leftoverFolderId(join(deps.root, id), await deps.disconnectedAt(id));
    if (leftover !== null) return `disconnected ${leftover}`;
  } catch {
    /* unknown, so not a proven leftover */
  }
  const v = await readTree({ ...deps, owner: async () => owner, tombstoned: () => null }, id, id, timeoutMs);
  return SAVED[v.class] && v.read !== undefined ? `saved ${v.read.mark}` : `move live ${classOf(v)}`;
}

/** Returns why the check is not complete, or `null`. The copies without a line then count as unproven. */
export async function checkCopies(deps: CarryCheckDeps): Promise<CountUnknownReason | "timed_out" | null> {
  const now = deps.now ?? Date.now;
  let names: string[];
  try {
    const unproven = deps.rootProof();
    if (unproven !== null) return unproven;
  } catch {
    return "root_proof_failed";
  }
  try {
    names = readdirSync(deps.root).filter((n) => COPY_RE.test(n) && lstatSync(join(deps.root, n)).isDirectory()).sort();
  } catch {
    return "root_unreadable";
  }
  for (const id of names) {
    const left = deps.deadline - now();
    if (left <= 0) return "timed_out";
    deps.write(`${id} ${await verdictOf(deps, id, Math.min(COPY_TIMEOUT_MS, left))}`);
  }
  return null;
}

/** Writes the id of every copy that `verdicts` calls saved and that is still as it was then. File metadata only: no git, no network. */
export function recheckCopies(o: { readonly root: string; readonly verdicts: string; readonly deadline: number; readonly write: (id: string) => void }): void {
  const lines = o.verdicts.split("\n");
  for (const line of lines) {
    const m = SAVED_RE.exec(line);
    if (m === null || lines.filter((l) => l.startsWith(`${m[1]} `)).length !== 1) continue;
    try {
      if (copyMark(join(o.root, m[1]), o.deadline) === m[2]) o.write(m[1]);
    } catch {
      /* gone, unreadable or out of time: not named, so it is kept */
    }
  }
}
