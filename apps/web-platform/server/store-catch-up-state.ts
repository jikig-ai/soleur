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

interface MemberState {
  running?: Promise<CatchUpResult>;
  last?: { readonly result: CatchUpResult; readonly endedAt: number; readonly copyId: string };
  /** Two commits that did not compare although more history was fetched. */
  uncomparable?: string;
}

interface CatchUpState {
  /** By workspace and user. */
  members: Map<string, MemberState>;
  /** The copy in which a merge was killed, by workspace. */
  killedMerges: Map<string, string>;
  /** The tail of each copy's network queue, by real path. */
  networkQueues: Map<string, Promise<void>>;
}

// On `globalThis`: the server bundle and the Next bundle each load this module in one process (as workspace-permission-lock.ts).
const STATE_KEY = Symbol.for("soleur.storeCatchUp");
const stateGlobal = globalThis as typeof globalThis & { [STATE_KEY]?: CatchUpState };
const newState = (): CatchUpState => ({ members: new Map(), killedMerges: new Map(), networkQueues: new Map() });
export const catchUpState = (): CatchUpState => (stateGlobal[STATE_KEY] ??= newState());

/** @internal The state survives `vi.resetModules()`. */
export function __resetCatchUpStateForTests(): void {
  delete stateGlobal[STATE_KEY];
}

export function memberState(workspaceId: string, userId: string): MemberState {
  const { members } = catchUpState();
  const key = JSON.stringify([workspaceId, userId]);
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

/** The next start runs the step again, instead of taking over this one's result. */
export function forgetCatchUpResult(workspaceId: string, userId: string): void {
  delete memberState(workspaceId, userId).last;
}

/** Why the last start left this copy behind the saved work, or null: another outcome, another clone, or not known. */
export function lastCopyBehindCause(workspaceId: string, userId: string, workspacePath: string): CopyBehindCause | null {
  const { last } = memberState(workspaceId, userId);
  if (last?.result.outcome !== "copy_behind" || last.copyId !== copyIdOf(workspacePath)) return null;
  return last.result.cause;
}
