// Single source of truth for copywriter-approved chat-surface strings.
// Tests import these consts directly so render and assertion cannot drift
// silently. New variants land here, not inline at the render site.

import type { ContextResetReason, WorkspaceStorageNoticeVariant } from "@/lib/types";

/**
 * #3269 — copy variants for the WS `context_reset` lifecycle notice.
 * Keyed by `reason` from the wire event. The render in
 * `chat-surface.tsx` reads `CONTEXT_RESET_COPY[msg.reason]`; tests assert
 * against this const verbatim. See plan §4.5.
 *
 * The `Record<ContextResetReason, string>` constraint forces this map to
 * stay exhaustive when `CONTEXT_RESET_REASONS` widens — `tsc --noEmit`
 * fails compilation if a new reason lands without copy.
 */
export const CONTEXT_RESET_COPY: Record<ContextResetReason, string> = {
  "prefill-guard":
    "Context was lost. Re-state your request if it built on earlier turns.",
  "tool_use_orphan":
    "Context was lost before the last proposed action ran — name the action and re-state it to continue.",
};

/**
 * #13891 (keyward B-3) — the in-chat workspace storage card, one entry per `WorkspaceStorageNoticeVariant`.
 * Copywriter-approved 2026-12-11 (CPO sign-off C2/C4); verbatim, ASCII apostrophes, no prefix. The stale body is the CPO's of
 * 2026-12-31 (#15006): it also has to be true when an unsaved change of the user's is in the way.
 * "we won't overwrite newer saved work" is true only because the pre-push check in
 * `server/git-data-replication.ts` ships with it (CPO C1/C10): never split the copy from that check.
 * `test/chat-surface-workspace-storage-notice.test.tsx` pins these strings and the banned-word list.
 */
export const WORKSPACE_STORAGE_NOTICE_COPY: Record<WorkspaceStorageNoticeVariant, { title: string; body: string }> = {
  stale_workspace: {
    title: "Latest version not loaded",
    body: "We couldn't load the latest saved version of this project, so recent changes may be missing here. Before redoing them, ask in this chat if an unsaved change here is in the way. If not, wait for us; we won't overwrite newer saved work. We've been alerted.",
  },
  backup_failed: {
    title: "Not backed up yet",
    body: "Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.",
  },
};

/**
 * #13891 (CPO C9) — the reconnect strip's whole text while the `stale_workspace` card shows: never "workspace restored"
 * next to a card saying the latest version was not loaded. Moved here from the render site (no wording change).
 */
export const RECONNECT_STRIP_STALE_WORKSPACE_COPY = "Continuing…";
