---
title: "WS workspace state notice: server-state frame re-sent on session start"
status: active
date: 2026-12-11
issue: 13891
related_adrs: [ADR-025-ws-lifecycle-notice-event-family, ADR-059-stream-since-disconnect-replay-buffer, ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator, ADR-341-off-provider-authenticated-key-release-for-git-data-luks]
---

# ADR-344: WS workspace state notice: server-state frame re-sent on session start

## Context

Keyward slice B-3 (#13891) makes a git-data store outage visible in the chat. Today the outage is silent: the
session-start overlay fetch and the session-end replication both fail soft and only report to Sentry. The user needs
a calm card saying the latest saved version was not loaded (`stale_workspace`) or that recent changes are not backed
up yet (`backup_failed`), and the card must go away once storage answers again.

The evidence lives in two host-only, per-user marker files (`server/git-data-markers.ts`). That evidence persists
across turns and sessions, a new tab must learn it, and it clears when a later save succeeds. ADR-025's
lifecycle-notice family does not fit: its notices fire once per trigger (rule 2), last one turn (rule 3), carry a
`reason` (rule 4) and change no client state (rule 5). This frame breaks rules 2 to 4 (CTO ruling V9).

## Decision

`workspace_storage_notice` is a **server-state frame**, not a lifecycle notice:

1. **A snapshot, not an event.** `{ type: "workspace_storage_notice", variant: "stale_workspace" | "backup_failed" | null, conversationId }`.
   `variant` is the strongest marker present (`stale_workspace` over `backup_failed`); `null` is the explicit "no card"
   state. There is no `reason` field: the cause lives only in the Sentry tag.
2. **Re-sent, never replayed.** The server sends the current state on every session start and reattach (after
   `session_started` / `session_resumed`, and on the `resume_stream` reattach), from both dispatch runners after
   `ensureWorkspaceRepoCloned`, and at session end when a save changed it. It is live-only: no `seq`, not in
   `BUFFERED_FRAME_TYPE_MAP` (ADR-059), no server dedupe map. Re-sending the state is what makes it correct after a
   reconnect, a new tab or a cleared marker.
3. **Ordered after the session frame.** It goes out only after `session_started` / `session_resumed` for that
   conversation: the client binds `realConversationIdRef` there and drops an earlier or foreign frame in its own
   `ws-client.ts` arm (the `approval_request` guard).
4. **One slot per conversation on the client.** Not a `ChatMessage`, not persisted: the reducer keeps one slot,
   replaced by each frame and removed by `null`. It never routes through `stream_event`, never dispatches
   `clear_streams` and never changes `streamState`, so the working indicator stays.
5. **Informational only.** Data safety does not depend on the frame or the markers: the pre-push check in
   `replicateToGitData` runs on every save.

Delivery lives in `server/workspace-storage-notice.ts`; a census test (`test/workspace-storage-notice-dispatch.test.ts`)
pins the call sites and their order.

## Consequences

- A fifth implicit `WSMessage` category exists: server-state frames that are re-sent rather than replayed. A future
  frame of that shape (for example a quota or plan banner) follows this ADR, not ADR-025.
- The server sends one small frame per session start, reattach and cold dispatch while the store is enabled, `null`
  in the usual case. The client's identical-state check makes repeats free.
- A user whose worktree is already on the web host's disk learns of an outage only at session end (V8 dissent), and
  markers are host-local: a session routed to another web host shows that host's state.
- An old client during a rolling deploy drops the unknown frame at the zod boundary, and `ws-client.ts` reports it to
  Sentry as `ws-unknown-event`. With the store enabled every session start sends the frame (`null` included), so an
  old browser bundle reports one `ws-unknown-event` per session start until the tab is refreshed. Not paged.
- Surfaces without a chat socket (KB browser, scheduled runs, support chat) show no card; the pre-push check still
  applies to every save. The support chat also gets no agent directive: `cc-dispatcher.ts` appends it only when the
  persona runs the repo lifecycle (`runRepoLifecycle`), and support does not. Tracked in #13993; the multi-host marker
  erasure residual in #13992.
- Markers live inside a worktree generation, and each web deploy mounts a fresh generation. A redeploy discards
  unmarked trees and every `overlay-pending` card. A generation holding any `backup-pending` marker is retained on
  disk, unreachable by the app (no card, no directive), and paged as `generation_retained_backup_pending`. Deleting a
  retained generation destroys the only copy of those changes and is `Operator-reserved:`. A follow-up
  (#TBD-D1-FOLLOWUP) adds a merge-pipeline workflow that backs up the marked trees of a retained generation (CTO
  ruling D1, amending V5).
