// #13891 (keyward B-3, CTO V7/V8/U4; ADR-344) — delivery of the in-chat workspace storage card and the agent directive.
//
// The `workspace_storage_notice` frame is a STATE SNAPSHOT of this user's host-only git-data markers
// (server/git-data-markers.ts), resolved by `resolveWorkspaceStorageNoticeVariant`: `stale_workspace` over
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
import { resolveWorkspaceStorageNoticeVariant, WORKSPACE_STORAGE_PROMPT_DIRECTIVES } from "./git-data-availability";
import { isGitDataStoreEnabled } from "./workspace-resolver";
import { resolveWorktreeId } from "./worktree-write-lease";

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

function frame(conversationId: string, variant: WorkspaceStorageNoticeVariant | null): WSMessage {
  return { type: "workspace_storage_notice", variant, conversationId };
}

/**
 * Sends the current state for this user's worktree. Call only after `session_started` / `session_resumed` for
 * `conversationId` has gone out on the socket (the client drops an earlier frame). No-op when the store is disabled.
 */
export function sendWorkspaceStorageNotice(send: WorkspaceStorageNoticeSend, ids: WorkspaceStorageNoticeIds): void {
  const variant = currentVariant(ids.userId, ids.workspaceId);
  if (variant === undefined) return;
  send(ids.userId, frame(ids.conversationId, variant));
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
    if (after !== undefined && after !== before) send(ids.userId, frame(ids.conversationId, after));
  }
}

/**
 * The fixed system-prompt section for the current state, or `null` (no marker, or the store disabled). Appended by
 * both runners on every prompt they build, so the agent never says the work is saved while the card says otherwise.
 */
export function workspaceStoragePromptDirective(userId: string, workspaceId: string): string | null {
  const variant = currentVariant(userId, workspaceId);
  return variant ? WORKSPACE_STORAGE_PROMPT_DIRECTIVES[variant] : null;
}
