// What a session start remembers about bringing a copy up to the saved work (#15006; server/store-catch-up.ts writes it). In
// memory only, so a restart forgets it. Apart from the step itself, so that the agent text can read the cause without loading git.

import { lstatSync } from "node:fs";
import { join } from "node:path";

/** Why a copy that is behind was left alone; an alert tag, and it selects the agent's text. */
export type CopyBehindCause = "local_change" | "filter_config" | "undo_unknown";

export type CatchUpResult =
  | { readonly outcome: "copy_behind"; readonly cause: CopyBehindCause }
  | {
      readonly outcome:
        | "current"
        | "forwarded"
        /** The user took the saved work back in this copy, so it stays taken back. */
        | "undone"
        /** Nothing to compare: no branch, no commit, or no saved work for the branch. */
        | "not_compared"
        | "copy_diverged"
        | "copy_update_failed"
        | "store_unavailable"
        /** The store is off, or the copy was erased, replaced or set up while the step ran. */
        | "skipped";
    };

/**
 * `reuse`: a start within a minute takes over the result. Only for results that show the card: behind a silent one the other host
 * can have saved since. A `copy_behind` with `local_change` is never taken over, because the user may have dealt with the file.
 * `pull`: whether the server may change files of the copy on its own, above all with a pull from GitHub.
 */
export const CATCH_UP_OUTCOMES = {
  current: { reuse: false, pull: true },
  forwarded: { reuse: false, pull: true },
  undone: { reuse: false, pull: true },
  not_compared: { reuse: false, pull: true },
  skipped: { reuse: false, pull: true },
  store_unavailable: { reuse: true, pull: true },
  copy_behind: { reuse: true, pull: false },
  copy_diverged: { reuse: true, pull: false },
  copy_update_failed: { reuse: true, pull: false },
} as const satisfies Record<CatchUpResult["outcome"], { reuse: boolean; pull: boolean }>;

interface MemberState {
  running?: Promise<CatchUpResult>;
  /** The last result that compared something: a start on a branch without saved work does not replace it. */
  last?: { readonly result: CatchUpResult; readonly endedAt: number; readonly copyId: string };
  /** Two commits that did not compare although more history was fetched. */
  uncomparable?: string;
}

interface CatchUpState {
  /** By workspace and user. */
  members: Map<string, MemberState>;
  /** The saved version whose merge was killed or failed and can have left files, by copy. */
  brokenMerges: Map<string, string>;
  /** The tail of each copy's network queue, by real path. */
  networkQueues: Map<string, Promise<void>>;
}

// On `globalThis`: the server bundle and the Next bundle each load this module in one process (as workspace-permission-lock.ts).
const STATE_KEY = Symbol.for("soleur.storeCatchUp");
const stateGlobal = globalThis as typeof globalThis & { [STATE_KEY]?: CatchUpState };
const newState = (): CatchUpState => ({ members: new Map(), brokenMerges: new Map(), networkQueues: new Map() });
export const catchUpState = (): CatchUpState => (stateGlobal[STATE_KEY] ??= newState());

/** @internal The state survives `vi.resetModules()`. */
export function __resetCatchUpStateForTests(): void {
  delete stateGlobal[STATE_KEY];
}

const memberKey = (workspaceId: string, userId: string) => JSON.stringify([workspaceId, userId]);

export function memberState(workspaceId: string, userId: string): MemberState {
  const { members } = catchUpState();
  const key = memberKey(workspaceId, userId);
  let state = members.get(key);
  if (state === undefined) members.set(key, (state = {}));
  return state;
}

/** Names one clone: a copy that was removed and cloned again at the same path has another id. Null without a `.git`. */
export function copyIdOf(workspacePath: string): string | null {
  try {
    const { ino, birthtimeNs } = lstatSync(join(workspacePath, ".git"), { bigint: true });
    return `${ino}.${birthtimeNs}`;
  } catch {
    return null;
  }
}

/** Why the last start left this copy behind the saved work, or null: another outcome, another clone, or not known. */
export function lastCopyBehindCause(workspaceId: string, userId: string, workspacePath: string): CopyBehindCause | null {
  const last = catchUpState().members.get(memberKey(workspaceId, userId))?.last;
  if (last?.result.outcome !== "copy_behind" || last.copyId !== copyIdOf(workspacePath)) return null;
  return last.result.cause;
}
