---
title: "WS workspace state notice: server-state frame re-sent on session start"
status: active
date: 2026-12-11
issue: 13891
related_adrs: [ADR-025-ws-lifecycle-notice-event-family, ADR-059-stream-since-disconnect-replay-buffer, ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator, ADR-341-off-provider-authenticated-key-release-for-git-data-luks]
---

# ADR-348: WS workspace state notice: server-state frame re-sent on session start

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
   `ensureWorkspaceRepoCloned`, from the warm re-clone path (`coldStartAfterWarmReclone`, see the D7 amendment
   below: directly when the warm Query is kept, otherwise from the cold factory of the same turn), and at session
   end when a save changed it. It is live-only: no `seq`, not in
   `BUFFERED_FRAME_TYPE_MAP` (ADR-059), no server dedupe map. Re-sending the state is what makes it correct after a
   reconnect, a new tab or a cleared marker.
3. **Ordered after the session frame.** It goes out only after `session_started` / `session_resumed` for that
   conversation: the client binds `realConversationIdRef` there and drops an earlier or foreign frame in its own
   `ws-client.ts` arm (the `approval_request` guard).
4. **One slot per conversation on the client.** Not a `ChatMessage`, not persisted: the reducer keeps one slot,
   replaced by each frame and removed by `null`. It never routes through `stream_event`, never dispatches
   `clear_streams` and never changes `streamState`, so the working indicator stays.
5. **The frame has no data-safety role; the `backup-pending` marker does.** The frame is informational: the pre-push
   check in `replicateToGitData` runs on every save whether or not a card was shown. The markers are not purely
   informational. Since CTO ruling D1, `backup-pending` is what makes a redeploy keep the generation holding the only
   copy of unsaved work (and, since R4, the only working copies kept in it), and on a warm turn whose workspace was just
   re-cloned a present marker drives the SDK Query's lifecycle (D7 amendment below). (Corrected in fix round 2: an
   earlier wording said data safety did not depend on the markers.)

Delivery lives in `server/workspace-storage-notice.ts`; a census test (`test/workspace-storage-notice-dispatch.test.ts`)
pins the call sites and their order.

## Amendment (D7, CTO rulings D7 and R3 of the #13975 review)

A warm turn does not run the cold factory, so it neither sends the card nor rebuilds the system prompt that carries
the "## Project history notice" directive. When that turn's per-dispatch re-provision actually re-cloned the
workspace and a marker is present, `coldStartAfterWarmReclone` (`server/cc-dispatcher.ts`) picks one of three arms:

- **Idle warm Query: close it.** The runner's `isWarmQueryIdle` is true (not awaiting the user, no parked cost-cap
  message, no pending cost-cap prompt, no armed turn ceiling). The Query is closed with reason `workspace-recloned`,
  which detaches the worktree lease without releasing it and skips the git-data save (the tree was just re-cloned,
  so there is no session delta). The same turn then starts cold, and the factory sends the card and appends the
  directive.
- **Quiet window on: keep it warm.** A cold start would be a new session the window refuses, so the card is sent
  directly.
- **Busy warm Query: keep it warm.** Closing it would drop the parked message or the pending prompt and reset the
  Query's cost total to 0, so the card is sent directly.

The quiet-window and busy arms send the card WITHOUT the directive: the agent's system prompt still predates the
re-clone. This is an accepted gap. Injecting the directive into the kept-warm turn, and keying the close on a change
of the `(variant, hasLocalStoreTipBranch)` pair the prompt was built from instead of on the re-clone, is deferred to
the CTO ruling R6 follow-up issue (#14011). No work is lost meanwhile: the pre-push check still rescues diverging store tips,
and the card is re-sent on reattach.

This amendment corrects Decision 2 (the warm path is a third delivery site) and Decision 5 (the markers now drive
Query lifecycle on that path).

## Amendment (2027-01-01, #15006): an existing copy can show the stale card too

- **When.** A session start in an existing copy now fetches the saved work (ADR-358, "An existing copy is brought up to the saved work"). It writes
  `overlay-pending` if it could not load it, and removes the marker once the copy has it. This runs before the frame is sent. It corrects the consequence
  below that such a user learns of an outage only at session end.
- **One card, several texts for the agent.** The frame still has no reason. The card tells the user to ask in the chat whether an unsaved change is in the
  way, so the agent has to know. Its text depends on the cause that the last start found, kept in the server's memory: one text for a local change, one
  for everything else, also when the cause is not known. If a rescue branch exists too, a third text says that the agent may offer to merge it. None of them
  names a file, a branch or a person.
- **In a Concierge chat that was already open, the agent may not know why the card shows. A new chat does.** The text is set when a chat starts, and the start
  of another chat in the same copy can write the marker. This is the gap that #14011 tracks, with the cause as one more input.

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
  disk, unreachable by the app (no card, no directive), and paged as `generation_retained_backup_pending`. Inside it
  only the marked workspaces and their marker directories are kept, erasure tombstones are applied on every redeploy
  (a generation whose marker directory cannot be read, `probe_failed`, keeps every working copy except tombstoned
  workspaces, and its marker directory, but loses `<gen>/claude` and every `.dsar-export-*` the reap can list, CLO G1;
  a workspace whose own marker directory cannot be read, `ws_probe_failed`, is kept as if marked; a failed delete stops
  that generation only, which is kept as `delete_failed` and counted in `delete_failed_count`),
  and the page is at error level from 30 days, at 3 or more retained generations, on a probe failure, on any failed
  delete, or when the reap container exits non-zero (CTO R4, CLO M1-M3). Deleting a
  retained generation destroys the only copy of those changes and is `Operator-reserved:`. A follow-up
  (#13997) adds a merge-pipeline workflow that backs up the marked trees of a retained generation (CTO
  ruling D1, amending V5).
