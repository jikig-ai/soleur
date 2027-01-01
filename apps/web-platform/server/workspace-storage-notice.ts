// #13891 (keyward B-3, CTO V7/V8/U4; ADR-348) — delivery of the in-chat workspace storage card and the agent directive.
//
// The `workspace_storage_notice` frame is a STATE SNAPSHOT of this user's host-only git-data markers
// (server/git-data-markers.ts), resolved by `resolveWorkspaceStorageNoticeVariant` below: `stale_workspace` over
// `backup_failed`, else `null`. It is sent:
//   - on every session start and reattach (ws-handler.ts, right after `session_started` / `session_resumed` and on the
//     `resume_stream` reattach), `null` included, so a stale card clears and a fresh tab learns the state;
//   - by the two dispatch runners right after `ensureWorkspaceRepoCloned` (a fresh graft may have just written the
//     overlay marker; `session_started` has necessarily gone out before a turn dispatches);
//   - at session end, only when the save changed the state (`backup_failed` on a failed save, `null` when it cleared
//     the last marker).
// It is live-only: never buffered, no `seq`, no dedupe map (the client slot is idempotent). Nothing runs unless
// `GIT_DATA_STORE_ENABLED=true` (no markers are written otherwise, and a leftover marker shows nothing).
//
// Data safety does NOT rest on any of this: the pre-push check inside `replicateToGitData` runs on every push (V2).

import type { WSMessage, WorkspaceStorageNoticeVariant } from "@/lib/types";
import { WORKSPACE_STORAGE_NOTICE_COPY } from "@/components/chat/chat-copy";
import { hasGitDataMarker } from "./git-data-markers";
import { reportSilentFallback } from "./observability";
import { RESCUE_BRANCH_PREFIX } from "./git-data-rescue";
import { hasLocalStoreTipBranch } from "./kb-sync-held";
import { type CopyBehindCause, lastCopyBehindCause } from "./store-catch-up-state";
import { isGitDataStoreEnabled } from "./workspace-resolver";
import { resolveWorktreeId } from "./worktree-write-lease";

/** The card for this user's worktree: the strongest marker present (V7), else null. Never throws. */
export function resolveWorkspaceStorageNoticeVariant(
  workspaceId: string,
  worktreeId: string,
): WorkspaceStorageNoticeVariant | null {
  try {
    if (hasGitDataMarker("overlay-pending", workspaceId, worktreeId)) return "stale_workspace";
    if (hasGitDataMarker("backup-pending", workspaceId, worktreeId)) return "backup_failed";
    return null;
  } catch {
    // review: swallowed — an unreadable marker root shows no card; data safety rests on the pre-push check (V2).
    return null;
  }
}

const DIRECTIVE_HEADING = "## Project history notice\n";

/** The card the user sees, quoted verbatim from chat-copy.ts, so the agent never contradicts it (B2). */
function cardQuote(variant: WorkspaceStorageNoticeVariant): string {
  const { title, body } = WORKSPACE_STORAGE_NOTICE_COPY[variant];
  return `The user sees this notice in this chat: "${title}. ${body}" `;
}

// Never a reassurance about where the changes are or a promise of a retry (approved-copy note 3 and its never-say list):
// the changes sit on one machine and can be discarded.
const DIRECTIVE_COMMON =
  "Do not tell the user that their work is saved or backed up, and do not say where their changes are kept. " +
  "Do not speculate about the cause or suggest fixes.";

const STALE_INTRO =
  DIRECTIVE_HEADING +
  "This session started without the user's latest saved project history. " +
  cardQuote("stale_workspace");

/**
 * Appended to the system prompt on every prompt built while the variant's marker holds, in both runners (U4, V5, V8).
 * Fixed text, built once at module load: no reason code, id or dynamic value.
 */
export const WORKSPACE_STORAGE_PROMPT_DIRECTIVES: Readonly<Record<WorkspaceStorageNoticeVariant, string>> = {
  stale_workspace: STALE_INTRO +
    "If you mention it, say only what the notice says. If the user asks whether an unsaved change is in the way, " +
    "say that this start did not find one, but that it may not have been able to look, and that they should wait for us. " +
    "If an earlier answer named a file that is in the way, do not take it back: it can still be in the way, and the " +
    "user can deal with it and then start a new chat. Do not guess from edited files in the workspace. " +
    "Files the user saved recently may be missing; do not recreate or restore them without asking the user first. " +
    DIRECTIVE_COMMON,
  backup_failed:
    DIRECTIVE_HEADING +
    "The last save of this workspace to the user's project history did not complete. " +
    cardQuote("backup_failed") +
    "If you mention it, describe the user's recent changes only as not saved on our side yet. " +
    DIRECTIVE_COMMON,
};

/**
 * (#15006) In place of the stale text above when the start of this session found that only the user can clear the way (CPO
 * conditions 1, 3 and 4): there "wait for us" would be a dead end. The CPO's wording, 2026-12-31.
 */
export const WORKSPACE_LOCAL_CHANGE_DIRECTIVE =
  STALE_INTRO +
  "When this copy was last checked, an unsaved local change, a folder that is a git repository of its own, or an " +
  "unfinished git operation was in the way of newer saved work. The saved work was not loaded and nothing was changed. If the user asks, say so and name the files " +
  "that have an unsaved change and also differ between `HEAD` and `refs/remotes/git-data/<current branch>`. " +
  "Include deleted, untracked and git-ignored files. Also name an unsaved file in a folder whose name the saved work " +
  "uses for a file or a link, a staged file in a folder whose name it uses for a git repository, and an unsaved file " +
  "whose name it uses for a folder. A changed file permission counts as an unsaved change, even if " +
  "git is set to ignore it: `git -c core.fileMode=true status` shows it. Also name a folder with a `.git` of its own " +
  "that is in the way, even if nothing in it has changed. To find it, run `git diff --raw --no-renames " +
  "--ignore-submodules=none HEAD refs/remotes/git-data/<current branch>` and look at each path with the new mode " +
  "`100644`, `100755` or `120000`. If a folder stands there, look for a `.git` in it and in every folder below it. If " +
  "the path lies in a git repository that already has a file there, that repository is in the way too. " +
  "Also name an unfinished merge, rebase, cherry-pick, revert or " +
  "patch series. If that ref is missing, or you find nothing of this kind, say that you cannot tell what is in the " +
  "way now, and that a new chat checks again if the copy is then on a branch that has saved work. In a shared " +
  "workspace the change may be a teammate's: say so, and " +
  "ask the user to check with them before anything is discarded. If nobody recognises a change, say that an update " +
  "of ours that was cut short or failed can also leave such files. Only look: do not commit, stash, reset, move or delete " +
  "the files, and do not continue or abort an unfinished operation, unless the user says so. Committing them does " +
  "not load the saved work. Before anything is discarded, offer to keep a copy under another name, outside any folder " +
  "that the saved work replaces, and say that " +
  "discarding cannot be undone. If a folder that is a git repository of its own is in the way, offer to move " +
  "everything in it, hidden files included, to a folder with another name, also outside any such folder, and to leave " +
  "the empty folder in place. A staged file that was moved away stays in the way until it is unstaged too. " +
  "Once the user has dealt with what is in the way, tell them to start a new chat, " +
  "which tries the load again. Do not load or merge the saved work yourself. Files the user saved recently may be " +
  "missing; do not recreate or restore them without asking the user first. Do not tell the user that their work is " +
  "saved or backed up, and do not say where their changes are kept.";

/** A new cause does not compile without a text. Only a local change is the user's to clear; the others wait for us. */
const DIRECTIVE_BY_CAUSE = {
  local_change: WORKSPACE_LOCAL_CHANGE_DIRECTIVE,
  filter_config: WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace,
  undo_unknown: WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace,
} as const satisfies Record<CopyBehindCause, string>;

/**
 * (#15006) Between a stale text and the rescue-branch text: the first allows no fix, the second offers one. The CPO's wording,
 * 2026-12-31.
 */
export const WORKSPACE_SET_ASIDE_BRIDGE =
  "One exception to the instructions above. Newer work may have been set aside on the branches that the next " +
  "instructions name, and a new chat does not load it. Mention this once in this chat without being asked, and " +
  "offer to check. If the user asks about it, about missing work, about an unsaved change in the way, or about " +
  "what they can do, do not only tell them to wait for us: check those branches as the next instructions say. If " +
  "both sides changed the same file, show both versions and ask which to keep. That is the only merge you may do, " +
  "and only after the user agrees.";

/**
 * (#13891 review, CTO D3) Appended while this workspace holds at least one local `soleur-store-tip-*` branch, with or
 * without a marker: the overlay at a fresh clone and the pre-push check both keep newer store history there. Keyed on
 * the branch, not the marker, so the agent can still point at it after the marker clears. Fixed text.
 */
export const WORKSPACE_RESCUE_BRANCH_DIRECTIVE =
  `Local branches named \`${RESCUE_BRANCH_PREFIX}*\` may hold work a workspace move set aside; it may not be on the ` +
  "current branch. This workspace is a shallow clone. If the user asks about missing work, check each such branch in " +
  "this order. (1) Run `git merge-base HEAD <branch>`. If it prints nothing, run " +
  "`git fetch --deepen=200 --no-tags origin` and try again. If there is still no merge base, tell the user you cannot " +
  "compare that branch with the current one: do not merge it, never use `--allow-unrelated-histories`, and do not say " +
  "its work is missing or set aside. If the user asks to see that branch, you may show `git log -n 20 <branch>` " +
  "(read-only); still do not merge it. (2) If " +
  "`git merge-tree --write-tree HEAD <branch>` exits 0 and its first line equals `git rev-parse HEAD^{tree}`, the " +
  "branch's work is already on the current branch (squash and rebase merges included): tell the user so. (3) " +
  "Otherwise show the user `git log HEAD..<branch>` (its commits that the current branch lacks) and " +
  "`git diff HEAD...<branch>` (its changes since the two split), merge only after the user agrees, and then delete " +
  "that local branch. A deleted branch can reappear after the workspace is cloned again; check it the same way.";

/** The socket send the caller already uses (`sendToClient` from ws-handler.ts). Its boolean is ignored: live-only. */
export type WorkspaceStorageNoticeSend = (userId: string, message: WSMessage) => boolean | void;

export interface WorkspaceStorageNoticeIds {
  userId: string;
  conversationId: string;
  /** The workspace whose markers apply: the one the session replicates (its active workspace). */
  workspaceId: string;
}

/** `undefined` = the store is disabled (send nothing); otherwise the current state, `null` = no card. Never throws. */
function currentVariant(userId: string, workspaceId: string): WorkspaceStorageNoticeVariant | null | undefined {
  if (!isGitDataStoreEnabled()) return undefined;
  try {
    return resolveWorkspaceStorageNoticeVariant(workspaceId, resolveWorktreeId(userId));
  } catch {
    // review: swallowed — a non-UUID user id builds no marker path; the card is advisory, so show none.
    return null;
  }
}

/**
 * Sends one state frame. Never throws: a throwing socket send is reported and dropped (the frame is live-only), so it
 * can never replace a save's result or error in the `finally` below, nor fail an attach.
 */
function sendFrame(
  send: WorkspaceStorageNoticeSend,
  ids: WorkspaceStorageNoticeIds,
  variant: WorkspaceStorageNoticeVariant | null,
): void {
  try {
    send(ids.userId, { type: "workspace_storage_notice", variant, conversationId: ids.conversationId });
  } catch (err) {
    reportSilentFallback(err, {
      feature: "git-data-availability",
      op: "storage-notice-send-failed",
      extra: { conversationId: ids.conversationId },
    });
  }
}

/**
 * Sends the current state for this user's worktree. Call only after `session_started` / `session_resumed` for
 * `conversationId` has gone out on the socket (the client drops an earlier frame). No-op when the store is disabled.
 */
export function sendWorkspaceStorageNotice(send: WorkspaceStorageNoticeSend, ids: WorkspaceStorageNoticeIds): void {
  const variant = currentVariant(ids.userId, ids.workspaceId);
  if (variant === undefined) return;
  sendFrame(send, ids, variant);
}

/**
 * Runs a session-end save (`replicateToGitData`) and, when it changed the card's state, sends the new state live:
 * `backup_failed` after a failed save wrote the backup-pending marker, `null` after a save cleared the last marker.
 * An unchanged state sends nothing (the card already says it). Rethrows the save's error unchanged.
 */
export async function replicateWithWorkspaceStorageNotice<T>(
  send: WorkspaceStorageNoticeSend,
  ids: WorkspaceStorageNoticeIds,
  replicate: () => Promise<T>,
): Promise<T> {
  const before = currentVariant(ids.userId, ids.workspaceId);
  try {
    return await replicate();
  } finally {
    const after = currentVariant(ids.userId, ids.workspaceId);
    if (after !== undefined && after !== before) sendFrame(send, ids, after);
  }
}

/**
 * The fixed system-prompt section for the current state, or `null` (no marker and no local rescue branch, or the store
 * disabled). Appended by both runners on every prompt they build, so the agent never says the work is saved while the
 * card says otherwise. `workspacePath` is the workspace the agent works in: a local rescue branch there adds the
 * rescue-branch sentence (`hasLocalStoreTipBranch`: one bounded ref walk, no spawn, never throws). It errs toward
 * showing the sentence: refs the walk cannot read safely still count when a loose rescue branch name is listed under
 * real `.git/refs/heads/` directories. A symlinked `.git`, `refs` or `refs/heads`, or a reftable repository, counts as
 * none. A missing one counts as none only when the walk refuses (as `hasLocalStoreTipBranch` documents): a missing
 * `refs/heads` alone does not refuse the walk, so a packed rescue branch still counts.
 */
export function workspaceStoragePromptDirective(userId: string, workspaceId: string, workspacePath: string): string | null {
  const variant = currentVariant(userId, workspaceId);
  if (variant === undefined) return null;
  const rescue = hasLocalStoreTipBranch(workspacePath);
  if (variant) {
    const stale = variant === "stale_workspace";
    const cause = stale ? lastCopyBehindCause(workspaceId, userId, workspacePath) : null;
    const base = cause === null ? WORKSPACE_STORAGE_PROMPT_DIRECTIVES[variant] : DIRECTIVE_BY_CAUSE[cause];
    if (!rescue) return base;
    return [base, ...(stale ? [WORKSPACE_SET_ASIDE_BRIDGE] : []), WORKSPACE_RESCUE_BRANCH_DIRECTIVE].join(" ");
  }
  return rescue ? `${DIRECTIVE_HEADING}${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}` : null;
}
