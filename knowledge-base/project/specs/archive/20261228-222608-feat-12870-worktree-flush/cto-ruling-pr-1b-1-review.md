---
title: CTO ruling, review ledger of PR 1b-1 (D1 to D8, D11, D12, L3)
date: 2026-12-29
type: ruling
issue: 14806
---

By the CTO agent, 2026-12-29, on PR #14945 at 1390cb36a8. It amends `cto-ruling-pr-1b-1.md`; where they differ, this file wins.

# CTO ruling: review of PR 1b-1 (binding)

> **Amended 2026-12-30** by `cto-ruling-pr-1b-2-review.md`; its last table names the changed items.

| Item | Decision |
|---|---|
| D1 | Fix here: one retry, and an in-process mark per workspace holding the time of the last unverified opening |
| D2 | Fix here: messages with attachments run the step once before the download, without registering |
| D3 | Fix here: a new runner event ends the stopped answer, for the Concierge; a new abort kind does it for leaders |
| D4 | Fix here: one fixed directive in both runners, when the disconnect is later than the conversation's creation |
| D5 | Fix here: new text |
| D6 | No clock comparison. Remember which disconnect the copy was already checked against, and correct the ADR |
| D7 | Fix here: two guards in the leader's result branch |
| D8 | Follow-up, with three named readers |
| D11 | Fix here: setup releases its hold before the first sync. The setup clone itself is a follow-up, before web-2 takes traffic |
| D12 | Follow-up, before web-2 takes traffic |
| L3 | **Corrected:** the lead's plan misses a case. The `stop` must become a no-op once its own session has closed |

Paths are under `apps/web-platform/`. D9 and D10 belong to the CLO (`soleur:legal:clo`) and are not ruled here.

**Shared state for D1 and D6.** One map in `server/stale-workspace-copy.ts`, on `globalThis` like the session registry, because two bundles load the module. Key: the lowercased workspace id. Value: `{ openedUnverifiedAt?: number; checkedAgainst?: number }`. Add a `__reset...ForTests`.

`age()` becomes, in this order:

1. The read failed: `current`, as today.
2. `read.atMs` is not null and equals `checkedAgainst`: `current` (D6).
3. Otherwise probe the folder.
4. The probe says `stale`, and `openedUnverifiedAt` is set, and `classifyCopyAge(openedUnverifiedAt, read.atMs)` is not `stale`: `unsure` (D1).

## D1. A failed read opens the leftover, the next read deletes the work

**Decision:** keep "a failed read continues", and add two things.

- **Retry.** `readRepoDisconnectedAt` tries twice, 250 ms apart, each attempt with a 2 s deadline (this also settles P-3). It reports only after the second failure.
- **Mark.** When the read still fails, the step sets `openedUnverifiedAt = Date.now()` before it takes the lock. This applies to every caller, warm turns and the D2 call included. A later failed read overwrites it.
- **What a later `stale` does.** The copy counts as if it had been created at the marked time:

| Disconnect time against the mark | Result |
|---|---|
| Earlier than the mark, or up to 10 min after it | `unsure`: keep, report with its own op `copy-opened-unverified`, continue |
| More than 10 min after the mark | `stale`: delete, as normal |

- **When it is cleared.** Never explicitly, and no inode is needed. A new folder is created after the mark, so its own creation time decides. The mark ends with the process.

**Does this let a real leftover be used forever?** No. It ends at the next real disconnect or change (after the 10 min margin), at the next redeploy, or when the process ends. Before this PR every leftover was used until the redeploy, so the marked case is no worse than today.

**Rationale:** `age()` returns `current` on a failed read and the folder keeps its old creation time, so the trace in DI-1 holds. That includes the branch where the new repository is cloned into the old folder (`realGraftRepoClone` does `mkdir` and then renames `.git` into it).

**Rejected alternatives:**
- Refusing the session after a failed read. It closes the hole without state, but one broken grant would block every user, including those who never disconnected.
- Keying on the inode: file systems reuse inodes, and the time rule makes it unnecessary.
- A marker file on the volume: more parts for a double fault.

**Dissent:** the mark does not survive a process restart without a redeploy. The next successful read then deletes the copy. This needs two failed reads, a leftover and a restart. Also, the PR 1b-2 deploy helper cannot see the mark; its verdict deletes such a copy, as every redeploy does today.

**Failing tests** (`test/stale-workspace-copy.test.ts`, `test/workspace-disconnect-record.test.ts`)
1. Leftover, read fails, then succeeds: the folder and a file written in between survive; one `copy-opened-unverified` report.
2. The same with a second session on the later read: the first session is not stopped.
3. After the mark, a disconnect more than 10 min later: deleted.
4. The mark is set while another session waits to delete: nothing is deleted.
5. First attempt fails, second succeeds: a leftover is deleted, no report. Both hang: `ok: false` within about 4.5 s, one report.

## D2. Attachments are deleted with the leftover

**Decision:** when the message has attachments, run the step once, directly before `persistAndDownloadAttachments`. Do not move the download or the existing steps.

Add `replaceStaleCopyBeforeAttachments({ userId, tenant, feature, ownKey?, refuse? })` in `server/stale-workspace-copy.ts`:
- It resolves the active workspace once. If that fails (`ok: false`), it returns `kept`; a cold start then refuses by itself.
- It calls `replaceStaleWorkspaceCopy` **without `enter`**, so nothing is registered. It returns the outcome.

| Path | Call | Then |
|---|---|---|
| Concierge, cold | No `ownKey`, no `refuse` | The factory's step finds a current folder and only registers |
| Concierge, warm (`hasWarmCcQuery`) | `ownKey` and `refuse`, as in `cc-reprovision.ts` | `replaced`: the own Query is closed, so the later check goes cold by itself. `refused`: log, send `QUIET_WINDOW_MESSAGE`, return |
| Leader (`sendUserMessage`) | No `ownKey`, no `refuse` (the quiet window is checked at the top) | Once per message, before routing and fan-out. Each leader then runs its own step and registers itself |

Only where `runRepoLifecycle` is true.

**Errors** (`RepoNotReadyError`, `WorkspaceNotReadyError`):
- Concierge: `reportDispatchSoleurGoError`, drop the kept lease if no warm Query is left, return. Same as the warm gate.
- Leader: WARN with op `workspace-not-ready-gate`, send `err.message`, return. No status write: the row is not `active` yet. Do not let it reach the `ws-handler.ts` catch, which captures it and shows a generic text.

**If the download itself throws after `replaced`** on a warm turn: call `releaseCcWorktreeLease` when no warm Query is left, then rethrow. Otherwise the lease stays held for a cold start that never comes.

**Rationale:** both dispatchers download before any step runs (`cc-dispatcher.ts` and `agent-runner.ts`, `persistAndDownloadAttachments`). The later step cannot delete the new files: the folder is new, and `checkedAgainst` holds. The clone keeps them, because it grafts into an existing folder.

**Rejected alternatives:**
- Downloading again after `replaced`: the paths are already in the prompt text, and the cold factory runs too late to change it.
- Moving the whole warm gate up: it changes ordering for every warm turn, not only for these messages.
- Doing it inside `attachment-pipeline.ts`: the helper would need the warm key, the refusal and two error policies.

**Dissent:** a second read of the record per message with attachments. A new disconnect between the download and the registration can still delete the files; that window is seconds.

**Failing tests**
1. Concierge cold, Concierge warm, leader: leftover plus attachment, and every path named in the prompt exists when the query is built.
2. Three leaders, one attachment: the folder is deleted once, all three run, three registrations.
3. Warm and quiet window: nothing deleted, nothing downloaded, one message.
4. Leader refusal: the user reads the real text, no Sentry capture from `ws-handler.ts`, status unchanged.
5. Warm, `replaced`, then the download fails: the lease record is gone.
6. No attachments: the extra step does not run.

## D3. A turn stopped by another session ends without a word

**Decision, Concierge:** a new optional event on `DispatchEvents`, `onStoppedByWorkspaceChange(textSoFar: string)`. No new `WorkflowEnd` status and no new frame type.

- **Where the runner calls it** (only for the reason `workspace-stale`, wrapped in try/catch like the other events):
  1. In `closeConversation`, before `closeQuery`, when an answer is pending: `state.unanswered.size > 0 || state.parkedUserMessage !== null`. Pass `state.turnTracker.bubble()`.
  2. In the `startEntry.cancelled` branch, after `onCloseQuery`, when `cancelReason` is `workspace-stale`. Always pending; pass `""`.
- **Idle warm conversation:** neither condition holds, so nothing is sent, saved or written.
- **`workspace-recloned` never calls it:** the same turn continues.

**What the dispatcher does, in this order:**
1. `state.setText(withStoppedTurnCopy(textSoFar, WORKSPACE_CHANGED_STOP_COPY))`, then `consumeForAbort()`, then save the row (`kind: "aborted"`). The reason is then in the history, also after a reload.
2. `writeTurnEndStatus("failed")`. It writes only over `active`, and only for the newest dispatch. A row in `waiting_for_user` stays.
3. Only if `isConversationViewed(userId, conversationId)`: send the text as a `stream` frame and then `stream_end`. Without this check, a user who has just opened another conversation would read the text there: these frames carry no conversation id.

Do **not** use `onTextTurnEnd` or an `error` frame. The first clears `_toolOrphanResetPending`, which must hold until a real turn completes. The second is not saved and clears the streams of whatever is on screen.

**Decision, leaders:** a new abort kind `workspace_stale` in `abort-classifier.ts`, used only by the `stop` in `agent-runner.ts`. This replaces "same abort kind as disconnect" in Q4.
- In the abort branch, for this kind and when `messagePersisted` is false: append the same text to `fullText` before the existing save. If `streamStartSent` and the conversation is viewed, also send it as a `stream` frame. The existing `stream_end`, `failed` and slot release follow.
- The loop's `if (controller.signal.aborted) break;` leaves without an error, so the abort branch never runs. After the loop, for this kind and an unsaved answer: `throw controller.signal.reason`.

**Exact text** (`WORKSPACE_CHANGED_STOP_COPY`, next to the text of D5):

> This answer was stopped because this workspace's repository was disconnected or changed. Changes that were not saved to the earlier repository are not carried over. Send your message again to continue.

**Rationale:** `closeConversation` sets `state.closed` and never emits an end, and the cancelled-start branch returns without an event. The #14551 pattern already puts our own text into the saved answer.

**Rejected alternatives:** a new `WorkflowEnd` status (eight places and the client schema must change); `onWorkflowEnded` with an existing status (wrong text).
**Dissent:** if the user's own next message replaces the copy while an earlier answer still runs, that partial answer is not saved. This is how `workspace-recloned` already works.

**Failing tests**
1. Mid-turn, stopped by another session: one saved `aborted` row with the partial text plus our text, one `stream`, one `stream_end`, status `failed`.
2. The same without any text yet: the row holds only our text.
3. Cold start in progress, cancelled with `workspace-stale`: the same single end.
4. Idle warm conversation: no frame, no row, no status write.
5. The user views another conversation: row and status written, no frame.
6. `workspace-recloned`, `disconnected` and no reason: the event is not called.
7. A pending `_toolOrphanResetPending` survives.
8. Leader, both when the iterator throws and when the loop breaks: text saved, status `failed`. Two leaders: one line in each bubble.

## D4. The agent is not told that its files were replaced

**Decision:** do it here, in both runners, with one shared helper in a new file `server/workspace-files-notice.ts`.

- `StaleCopyResult` gains `disconnectedAtMs: number | null` (null when there is none or the read failed).
- **Condition:** `disconnectedAtMs !== null` and the conversation's `created_at` is earlier. Both times come from the database, so no margin is needed.
- `created_at` is read by the helper with the tenant client the runner already holds, and only when `disconnectedAtMs` is not null. If that read fails: one debounced warning, no directive.
- **Not** keyed on `replaced`, and not on resume. A rebuilt history needs it as much as a resumed session.
- **Place:** directly after the storage directive, in both runners. In the Concierge only when `runRepoLifecycle` is true.

**Exact text** (fixed, no id, time or name):

> ## Workspace files notice
> The repository of this workspace was disconnected or changed after this conversation began. The files here may be a fresh copy, so files, edits and branches from earlier turns may no longer exist. Check that something exists before you refer to it or build on it. Do not say that an earlier change is in place unless you have checked. Do not recreate earlier files or changes without asking the user first.

**Rationale:** this PR adds a deletion in the middle of a living conversation. An agent that then writes old code from memory into a new repository is real harm, and the fix is small. "May be" keeps the text true for a copy that was kept (D1, `unsure`).
**Rejected alternatives:** a follow-up; keying on the outcome (it misses the cold start after a warm replacement, and conversations stopped by another one).
**Dissent:** the directive repeats at every cold start of that conversation, also long after the change.

**Failing tests:** for each runner: conversation older than the disconnect gives the text exactly once; newer, no record, or failed read gives none; warm replacement followed by the cold start in the same turn gives it; support never does.

## D5. `WORKSPACE_OLD_COPY_MSG`

**Decision**, exact text:

> Files from this workspace's earlier repository have not been cleared yet, so your message was not answered. Send it again in a minute. If this keeps happening, contact support.

**Rationale:** true for all four cases in UI-3 (another session still running, a teammate reading it, a replaced repository, an undeletable copy). It says that the message must be sent again.
**Rejected alternatives:** the AN-4 text ("still removing", which is untrue when nothing is being removed); one text per case.
**Dissent:** none.
**Failing test:** pin the text, and pin that it contains neither "you disconnected" nor "still removing".

## D6. A live folder on a host with a slow clock

**Decision:** no clock comparison. Remember the disconnect time that this host's copy has already passed.

- At the end of the step, under the lock, when the read succeeded, `read.atMs` is not null and `age()` is `current`: set `checkedAgainst = read.atMs`.
- `age()` then returns `current` for that same value. Only a **new** disconnect value brings the folder time back into play.
- Not set for `unsure`, `unreadable` or a failed read.

**Why it is safe:** the copy at the path was absent or current at that moment, and nothing puts an older copy back. So a leftover of that same disconnect cannot appear later.

**What stays a residual:** the first step after a process restart, on a host more than 10 min slow, for a folder made since the disconnect.

**ADR-358**, replace the sentence "A host whose clock is more than ten minutes behind ... cannot make a clone" with:

> A host whose clock is more than ten minutes behind can make a new folder look older than the disconnect. It normally cannot clone, because GitHub refuses its token request, but it can still create an empty folder for a workspace without a repository. Once a session start has found the copy current, or has replaced it, the running process does not judge it against that disconnect again. Accepted: after a restart, such a host can still delete a folder made since the disconnect.

**Rationale:** ARCH-2 is right that `ensureWorkspaceDirExists` needs no token, so my Q1 rationale covers clones only. Without this memory such a host would delete the user's files at every warm turn. With it, the cost is one field in the map D1 needs anyway.
**Rejected alternatives:** comparing clocks with the database (another round trip or an RPC on every start, and the client does not expose the `Date` header); accepting it with only an ADR change.
**Dissent:** likelihood is very low, and I did not check whether anything watches clock drift.

**Failing tests**
1. Folder absent, step passes, folder created with a time 30 min before the record, next step: kept.
2. The same, then a newer record: judged by its folder time again.
3. After `unsure` or a failed read, the value is not remembered.
4. A real leftover found first is still deleted.

## D7. A leader stopped just after its result still saves the leftover

**Decision:** fix here. In the result branch, skip `syncPush`, and separately skip the store save, when the controller is aborted with kind `workspace_stale` or `workspace_membership_revoked`. Check again before the second call, because the stop can arrive during the first. Everything else in the branch still runs: the answer is complete.

Keep both saves for every other kind. After `disconnected` or `superseded` the copy stays, and the save protects the user's work.

**Rationale:** nothing in that branch reads the abort signal, and Q4 test 10 demands that no save runs from a leftover. `workspace_membership_revoked` is what the disconnect route uses for the same effect on its own host.
**Rejected alternatives:** the seat's plain `aborted` check, which would drop a save after a lost connection.
**Dissent:** none.
**Failing tests:** stop between result and push: neither runs. Stop during the push: the store save does not run. `disconnected` at the same moment: both run.

## D8. Other readers of a leftover

**Decision:** no code here. Extend the recorded follow-up (knowledge-base pages and the push reconciler) with:
1. The document read before a cold Concierge start (`resolveConciergeDocumentContext` in `ws-handler.ts`).
2. `cron-workspace-sync-health.ts`, which calls `syncWorkspace` on the copy.
3. The knowledge-base pages after a deletion that failed or was refused, with no time limit.

It keeps its gate: closed before web-2 takes traffic. Point 3 can happen on one host too, but it is not new, and the deletion failure now alerts us once L1 is fixed.

**Rationale:** these read paths existed before this PR and none of them deletes anything. They need one shared check in the resolver, not three patches here.
**Rejected alternatives:** moving the step into `ws-handler.ts` for point 1 only.
**Dissent:** until then, a cold start opened from a document can quote the earlier repository once.

## D11. The setup clone (COV-1)

**Decision:** two parts.

1. **Fix here:** setup releases its hold before it starts the first sync. In `app/api/repo/setup/route.ts`, call `releaseProvision()` directly before `await triggerHeadlessSync(...)`. The release is idempotent, so the `.finally` stays.
2. **Recorded follow-up**, closed before web-2 takes traffic: the leftover setup clone in `/workspaces/<id>`. No probe per folder and no deletion of the setup clone in this PR.

**The facts, checked in code** (with `GIT_DATA_STORE_ENABLED` on):

| Question | Answer |
|---|---|
| Who uses the setup clone after setup? | No session and no page. Only the health scan inside setup reads it. But `/internal/readyz` counts the folders in `/workspaces`, and a host with none reports `ready: false` (`workspaces_populated`) |
| Does setup's own replacement leave the old session copy on its host? | **Yes.** `provisionWorkspaceWithRepo` removes only `/workspaces/<id>`. The next session start finds the old session copy stale and deletes it |
| Can a stale setup clone cause a live session copy to be deleted? | Not today: the step probes only the session folder. It must stay so |
| What removes a setup clone? | A disconnect or account deletion handled on that host, the peer clean-up after an account deletion, a new setup there, or a session start there that deletes a stale **session** copy, because `deleteWorkspace` clears both folders. No redeploy and no scheduled clean-up does |

**Why part 1 is needed (a new fault of this PR).** The hold ends in `.finally`, and the first sync is awaited before it. When the old session copy is still on the host, the sync's own step finds it stale and `assertNoSetup` throws. That error is not retried, so the first sync after a repository change fails. During a long sync, other sessions that find the leftover also read "still being set up". The clone is finished at that point, which is what the hold's own comment promises to wait for.

This happens when the repository is changed without a disconnect on this host, or was disconnected through another host. It can happen on one host.

**Rationale for part 2:**
- With one serving host the leftover does not arise from a disconnect: that host clears both folders, and a failed deletion is reported.
- Nobody opens the old clone while the store setting is on, so the harm is retention, not loss.
- Removing clones after setup would empty `/workspaces` over time and turn `readyz` to not ready.

**What the follow-up must contain:**
- A decision for each folder on its own. A stale setup clone may delete only `/workspaces/<id>`, never through `deleteWorkspace(id)`, which clears both.
- Clones that already exist, not only new ones.
- Nothing is deleted while the store setting is off, because `/workspaces/<id>` is then the live copy. Trees from before the switch can hold unsaved work, which the flush count reports.
- `workspaces_populated` is changed first.

**For the CLO, true after this decision:** a setup clone on a web server other than the one that handled the disconnect has no time limit; a redeploy does not remove it, and it stays until one of the events in the last table row happens on that server. "Until that server is next redeployed" is therefore not true for this copy. The CLO (`soleur:legal:clo`) rules on the published sentence. The register sentence in PA-17 is affected too if it uses the same limit.

**Rejected alternatives:**
- Probing and deleting per folder here. It adds a second deletion path to the most dangerous step, for a case that cannot arise from a disconnect while one host serves.
- Removing the setup clone after setup here: see `readyz`. It also misses every clone that exists today.
- Treating the workspace as stale when either folder is stale: this is the live-copy deletion the brief forbids.

**Dissent:** if web-2 takes traffic before the follow-up closes, old repository files stay on a server without a limit. If the store setting is switched off, sessions use `/workspaces/<id>` again; the step then judges that clone correctly, because it probes the folder in use.

**Failing tests**
1. Store on, old session copy present, setup with another repository: the first sync starts and works in a new copy.
2. The hold is released before `startAgentSession` is called, and once more in `.finally` without effect.
3. While the clone itself runs, a session start still deletes nothing (existing test 13 stays green).
4. Store on, setup clone older than the disconnect, session copy newer: the session copy and a file in it survive. This pins the constraint for the follow-up.

## D12. A warm turn checks the active workspace (COV-2)

**Decision:** recorded follow-up, closed before web-2 takes traffic. No code here. The per-start object from L3 is the right place for the workspace id and path later; do not add unused fields now.

**Rationale:** the trace holds. The switch is a database call from the browser, only `resume_session` sets the workspace again, and `reprovisionWorkspaceOnDispatch` resolves the active one. But the small fix is incomplete:
- After `replaced`, the closed conversation starts cold, and the cold factory also uses the active workspace. A conversation of W1 would then run in W2's copy. Today it keeps running in W1.
- The re-clone in the same function and the attachment folder have the same mismatch, and both are older than this PR.

The follow-up is one change: a turn uses its conversation's workspace for the step, the re-clone, the attachments and the cold start, or is refused with the existing "switch workspace" message.

**It deletes no live copy directly.** The step for W2 stops and waits for W2's registered sessions as usual, and nothing in W1 is touched.

**Rejected alternatives:** passing the registered workspace to the warm step only, for the first reason above.

**Dissent:** until then, a warm turn can add work to W1's leftover, and the next session start in W1 deletes it. This needs two workspaces, two tabs, a W1 leftover (so a disconnect through another host, or a failed deletion) and a session that is still warm. The same turn can also be refused because of a leftover in W2 that it never uses.

**Failing tests** (for the follow-up): registered workspace differs from the active one, with the leftover in either; the conversation never runs in the other workspace's copy.

## L3. A Concierge cold start can cancel itself

**The lead's plan (skip an entry whose key is `enter.key`, still wait for it) is not enough.** It fixes the caller but not this case:

1. Conversation X has closed and is still saving, so its old entry is registered. X starts again and has not entered yet.
2. Conversation Y runs its step and calls X's **old** entry's `stop`.
3. That calls `closeCcConversation(X)`, which cancels X's **new** start.

**Decision:** fix it at the source. The `stop` must belong to one session, as the leader's already does.
- Keep an object per start, `{ closing: false, leave }`, in `_ccTreeLeaves` instead of the bare function.
- `takeCcTreeLeave` sets `closing = true` in the same tick. The close hook and the factory's `catch` both call it.
- `stop` returns at once when `closing` is true. Otherwise it calls `closeCcConversation` as today.
- The step still waits for every entry, so nothing is deleted while the old session saves.
- No skip in the step, and no Concierge-only condition: the loop stays the same for both.

**Rejected alternatives:** the skip on `enter.key`.
**Dissent:** a save longer than 5 s refuses the new turn with the D5 text. Nothing is lost.

**Failing tests:** X closing and X starting again: X's new start is not cancelled and is answered. The same with Y running the step. An entry that is not closing is still stopped.

## Order of work
1. L3 and the shared map (D1, D6), because D2 and D3 build on them.
2. D11 part 1 (one line in the setup route, independent of the rest).
3. D2, D3 with D7, D4, D5.
4. The ADR sentence, together with the three wording fixes of ARCH-3.

## Verified and assumed

**Verified in code:**
- Failed read gives `current`; the clone grafts into an existing folder.
- Both downloads run before any step.
- `closeConversation` and the cancelled start emit no end; `unanswered` is filled when a message is sent and emptied by its result.
- `closeConversation` cancels a pending start by conversation id.
- The leader's loop breaks without an error, and its result branch never reads the abort signal.
- `isConversationViewed` exists and `session-registry.ts` imports only a type from `ws-handler.ts`.
- D11: setup's clone path and removal, the hold's release after the awaited sync, the sync's retry rule, the volume mounts in `ci-deploy.sh`, the prefix rule of `cron-workspace-gc`, and `workspaces_populated` in `readiness.ts`.
- D12: the browser's workspace switch, the `chat` and `resume_session` cases, and the warm gate.
- `test/stale-workspace-copy.test.ts`: 34 of 34 pass at this head.

**Assumed, not checked:**
- web-2 takes no traffic (the default weight in `variables.tf` is 0; the live value was not read), the store setting is on in production, and the production volume reports creation times.
- Nothing here was reproduced by a new test; the traces are by reading.

## Addendum, 2026-12-29: both web servers serve users

By the CTO agent, at 0978f7c867. **My assumption that web-2 takes no traffic was wrong.** I had read only the default in `variables.tf`. Where this addendum differs from the text above, from `cto-ruling-pr-1b-1.md` or from `cto-ruling-phase-1b.md`, it wins. Every "before web-2 takes traffic" in the three files is void.

| Item | Ruling now |
|---|---|
| D8 | **Confirmed as a follow-up**, new deadline. It must also cover share links and the false sync error |
| D11 part 1 | Unchanged, already built |
| D11 part 2 | **Confirmed as a follow-up**, new deadline, scope as extended by the CLO (F2, F3) |
| D12 | **Changed: the leftover check is fixed in this PR.** The cold start in the wrong workspace is its own issue |
| Task 3 of PR 1b-2 | **Changed:** it applies to every existing copy, not only to carried ones |
| Switch-on gates of PR 1b-2 | **Changed:** each one must be met on each serving host |

**Deadline for D8 and D11 part 2:** 2027-01-12, or earlier at the first arms-length account or before `WORKTREE_CARRY_UNSAVED` is set to `true`. This is the CLO's E1; PR #14945 may merge before them.

**How requests are spread.** The pool uses random steering with equal weights and no session affinity. An ordinary page or API request therefore reaches either host about half the time. A chat goes to the host that holds the user's write lease, and to either host when no lease is live.

### D8. Pages and syncs that read a leftover

**For a user today:** right after a disconnect the pages answer "not connected", so nothing old is shown. After connecting **another** repository, the host that still has an old session copy shows the old files on about half the page loads, until a session starts there or that host is redeployed.
- A person invited after the change can see files of the earlier repository, and a share link can be made from one.
- A sync on that host works against the old clone and can report a failed sync.
- No file is deleted by this.

**Likelihood:** it needs a repository change between two deploys, by a user with a session copy on both hosts. With only internal accounts (the CLO's count of 2026-12-09) this is rare. It is not new with this PR, which shortens it.

**Decision:** follow-up. One check in `resolveActiveWorkspaceKbRoot`: a `stale` copy answers 503, which the pages already turn into a screen. That screen says "This usually takes a moment", which is not true here, because no page starts a session. So this case needs its own code and a text that tells the user to start a chat. The check deletes nothing. The two sync jobs skip a `stale` copy, and the document read before a cold start uses the same check. `unsure` and `unreadable` are served as today.

**Why not here:** ten routes share that resolver, and each page would gain a database read. That deserves its own review and does not touch the deletion step.

### D11 part 2. The setup clone

**For a user today:** nothing visible and no lost work. It is retention: files of a disconnected repository stay on our server.

**Likelihood:** not rare per event. Setup and disconnect are ordinary requests, so **about half of all disconnects and repository changes are handled by the other host and leave the clone behind**. Only the small number of such events keeps the count low. I could not count them: the setup and deletion lines are not in Better Stack, so a search that finds none proves nothing.

**Decision:** follow-up. My earlier reasons that rest on one serving host are withdrawn. Two still hold: deleting these clones needs its own path, because `deleteWorkspace` also clears the session copy, and `workspaces_populated` must change first. Web-2 holds only 2 such folders, so removing them would make its `readyz` report not ready again.

The four requirements in D11 stand, with the CLO's two additions. For clones from before migration 215, "the remote is no longer the workspace's repository" is enough to delete a **setup** clone while the store setting is on, because no session uses it. Never use that test for a session copy: a user can change the remote.

### D12. The warm turn in another workspace

**Is refusing whenever the two workspaces differ small and safe? Small, but not safe.** It would stop every user who has two workspaces open in two tabs, although nothing is wrong with their copies. It would block a common case to protect a rare one.

**Decision: fix here, and stop the turn only when its own copy is a leftover.** The dispatcher already follows this rule for web access: it checks the workspace the session was started for, "not the user's current active workspace".

1. `CcTreePlace` gains `workspaceId`, set in the factory.
2. The warm gate passes it on, and the step checks **that** workspace and its path (`workspacePathForWorkspaceId`) instead of the active one. Without a place it uses the active one, as today. The D2 call before an attachment download does the same.
3. By outcome:

| Outcome | Then |
|---|---|
| `kept` | Continue exactly as today |
| `replaced`, same workspace | Cold start, as today |
| `replaced`, other workspace | **No cold start**, because it would run in the active workspace. Drop the kept lease (`releaseCcWorktreeLease`), send the message below, return |
| `refused`, or an error | As today |

4. Message, with the existing `errorCode: "workspace_switch_required"` and `switchToWorkspaceId` set to the session's workspace: "This conversation belongs to another workspace, and that workspace's repository was disconnected or changed. Switch to that workspace, then send your message again."

A leftover in the active workspace no longer blocks a turn that does not use it.

**For a user without this fix:** work goes into the old copy and is deleted at the next session start. It needs two workspaces, a repository change handled by the other host, and a session still warm. Rare, but it is the loss this PR exists to prevent, and the fix is a few lines on the object already built.

**Rejected alternatives:** refusing on every difference; a follow-up, because my reason for it (the cold start in the wrong workspace) is met by not starting one.

**Dissent:** if the active workspace cannot be read, the step is skipped, as today.

**Separate issue, no gate:** a conversation that starts **cold** after a workspace switch runs in the active workspace's copy, so an agent can edit the wrong project. This is older than the PR and has nothing to do with leftovers. File it as P2.

**Failing tests**
1. Session in W1, active W2, leftover in W1: deleted, no Query is built, one message with the switch code, no lease record left.
2. The same with an attachment: nothing is downloaded.
3. Leftover in W2 only: the W1 turn runs, W2's copy is untouched.
4. Neither is a leftover: the turn runs as today.
5. Same workspace: `replaced` still starts cold.

### Order

1. **This PR:** D12 with D2 to D5 and D7.
2. **Right after merge:** the CLO's count of leftover setup clones per host. Counts only.
3. **D8**, because it shows old content to people.
4. **D11 part 2.** Its number goes in the register. If only one can be done by the date, do this one: the CLO's legal deadline rests on it.

File D8 and D11 part 2 as two issues. **Neither has to close before PR 1b-2 merges**, because that ships switched off. **Both must close before `true`.** `report` does not wait for them.

### What else rested on the assumption

**Changes**

| Where | Change |
|---|---|
| Phase 1b, item 8, and Q11 (task 3) | "Cannot arise from another host today" is false. A valid copy on one host can be behind the store because the user worked on the other. Committed work is not lost, but the user sees old files. Session start now runs the Q11 fast-forward for **every** existing valid copy while the store is on, not only with a `carried-*` marker. It stays in PR 1b-2; if that PR is not merged by 2027-01-12, ship task 3 alone |
| Phase 1b, item 5 | One completed deploy with the setting off, after migration 215, is needed on web-1 **and** web-2, with evidence for each |
| Phase 1b, item 10 | `report` must be seen on at least one real deploy of **each** host before `true` |
| Phase 1b, item 9 | "A user whose session lands on the other host does not see the kept copy" is an everyday case, not an edge. Carry still prevents the loss, but no text or screen may promise that the next session shows the files |
| Creation times (Q1, D9-2) | Must be confirmed on both hosts' volumes, not on one |
| `cto-ruling-pr-1b-1.md`, follow-up 1 | A disconnect also does not stop sessions on the **other** host. A turn that is running there finishes in the old copy and saves; the next turn stops it (Q5). Add this to that follow-up |
| `cto-ruling-pr-1b-1.md`, follow-up 2 | Same as D8, new deadline |
| #14946 | A warning about unsaved files must not count only the host that answers |

**Checked, no change**
- **Q3 (setup hold), Q4 (session registry), D1, D6, L3:** they protect a folder on one host, and each host has its own process and disk. They matter more now, because leftovers do occur.
- **Q1, Q2, Q5 to Q9:** built for two hosts from the start.
- **D2, D4, D5, D7:** the turn, its download and its folder are on the same host; D4 reads the database.
- **D3:** a relayed chat ends on the host that runs the session, and the text is saved in the database either way.

### Verified and assumed

**Verified:** run 48387775795 succeeded on 2026-12-09 with `serve`, and no later run exists; the pool's steering; the routing by lease; the shared page resolver and its 503 screen; the cold factory's use of the active workspace; the lead's commit 0978f7c867 for D11 part 1 and L3.
**Taken from the CLO:** the sessions and folder counts per host, and the number of arms-length accounts.
**Not verified:** whether any leftover exists now, and the live state of the load balancer itself. No new test reproduces D8 or D12; both are by reading.

## Fix round 1, 2026-12-29

By the CTO agent, on PR #14945 at 3c875d38f5. Findings: `.soleur/runs/14806/seats/<seat>-r1.md`. Where this section differs from the text above, it wins. All of it is by reading; no test was run.

| Item | Ruling |
|---|---|
| 1. DI-R1-1 | **Upheld.** One flag on the session |
| 2. DI-R1-2 | **Upheld**, with the same flag and no new abort kind |
| 3. TS-R1-2 | **Upheld.** My premise "the row is not `active` yet" was wrong for a first message |
| 4. SEC-R1-1, SEC-R1-2, UIR-3 | **Amended.** Compare with the conversation's workspace, and name that one. The membership check goes to #14952 |
| 5a. UIR-1 | **Amended.** Not `superseded`: a shorter stop text |
| 5b. UIR-2 | **Accepted** |
| 6. UIR-4, UIR-6 | **Both accepted** |

### 1 and 2. When a leader's push and save are skipped (amends D7)

**Decision:** add `copyIsGoing?: boolean` to `AgentSession` (`server/review-gate.ts`). Two places set it to true, each **before** its `abort()`:
- the `stop` that the leader registers with the stale step;
- `abortAllSessionsForWorkspace` (disconnect and erasure).

The result branch reads only `session.copyIsGoing`, before the push and again before the save. It no longer looks at the abort kind.

**Why:** an abort keeps its first reason, so the kind cannot say what happened later. The flag can, and it also covers a disconnect that arrives after `superseded`. `abortAllWorkspaceMemberSessions` does not set it, so after a member removal or an ownership transfer both steps run as before this PR.

**Rejected:** a new abort kind for disconnect. It would still lose to an earlier reason, and every reader of the kinds would need a change.

**Dissent:** a session in a leftover that ends normally *before* any stop still saves. That is the recorded follow-up on disconnects handled by the other host.

**Failing tests:**
1. `superseded` before the push, the registered `stop` during it: push 1, save 0. The same with `disconnected` first.
2. `abortAllSessionsForWorkspace` after `superseded`: push 0, save 0.
3. `abortAllWorkspaceMemberSessions` after the result: push 1, save 1.

### 3. A refused first message keeps its slot (amends D2)

**Decision:** in the refusal branch of `sendUserMessageInner`, before `return`: when no session of the conversation is still running, await `updateConversationStatusIfActive(userId, conversationId, "failed")` with a logged `.catch`, then `releaseSlot(userId, conversationId)`.

"Still running" means registered **and not aborted**. An aborted session is on its way out and must not keep the row active.

**Failing tests:** a first message with a file, refused as `old-copy` and as `cloning`: status `failed`, slot released once, one error frame. The same while another leader of the conversation still answers: neither is touched.

### 4. Which workspace the user is sent to (amends the D12 table)

**Decision:**
1. `CcWarmTurn` gains a required `conversationWorkspaceId`, which the dispatcher has already read.
2. After `replaced`, compare the **active** workspace with the **conversation's**, not with the session's. Same: start cold. Different: throw `changed-elsewhere` with `workspaceId` set to the conversation's.
3. On a warm turn, return `replaced` whenever a leftover was found and the sessions were stopped, also when the copy was kept in the end (UIR-3). The own session is closed by then, so the check in point 2 must run.
4. New text, true in every one of these cases: "This conversation belongs to another workspace. The files it was working with were removed because a repository was disconnected or changed. Switch to that workspace, then send your message again."

| Conversation | Session | Active | After `replaced` |
|---|---|---|---|
| W1 | W1 | W1 | Cold start |
| W1 | W1 | W2 | Switch to W1 |
| W1 | W2 | W1 | Cold start |
| W1 | W2 | W2 | Switch to W1. Before this section it started cold in W2, the wrong place |

**Membership of the session's workspace: part of #14952, not this PR.** The step deletes only a copy that the owner's own change has already made due, any member's next session start would do the same, and with point 2 the former member is told nothing about that workspace. The real exposure is that the session itself keeps running there, which is older. Now: correct the three "membership-verified" comments to "verified when the session started", and add the case to #14952.

**Dissent:** in point 3's rare case the text says "were removed" although the copy was kept.

**Failing tests:** the four rows above, with the workspace id in the frame; and a read that fails while the step waits, session W1, active W2: no Query is built.

### 5a. A follow-up tells the user to send again (amends D3)

**Decision:** keep the abort kind `workspace_stale`, so the partial answer is still saved. Only the text changes. When the session belongs to the conversation whose message causes the stop, leave out the last sentence, "Send your message again to continue."
- Both leader calls of the step, the attachment call and the one at the session start, pass the conversation's key. The step then calls `stop(true)` for every leader session of that conversation.
- The leader's `stop` stores `own`, and the abort branch picks the text.

**Why not `superseded`:** that path saves no partial text. A follow-up can go to a different leader than the one that is answering, so that answer would be cut without a trace. Aborting before the step would also stop leaders when there is no leftover at all.

**Why also at the session start:** without a file, only the same leader is superseded. Another leader of the conversation gets the same wrong sentence today.

**Dissent:** the stopped session sets the row to `failed` and releases the slot. The follow-up sets it to `active` again and runs without a slot, as resumed turns already do.

**Failing tests:** a leftover, leaders A and B answering, a follow-up to A with a file and without one: B's saved answer has the reason and not the last sentence; with a file, A's too. A stop caused by another conversation keeps the full text.

### 5b. The Concierge's own cut answer (amends the reasoning of D3)

**Accepted.** It needs two overlapping messages in one conversation, a leftover, and a refusal of the second. The user reads why the second was refused, both messages stay in the history, and only the partial text is lost. Saving it would need a second meaning for the close reason `workspace-recloned`, which another path also uses.

D3 gave "the same turn continues" as the reason. In these three cases no turn continues, so this acceptance replaces it. Change the plan sentence "A stopped answer is saved with the reason" to add: "except the conversation's own Concierge answer, when its next message replaces the copy".

### 6. Two small losses

- **UIR-4, accepted.** A refused message shows without its file in the history. The user still has the file, the refusal is rare, and the uploaded object is still erased and exported by its storage prefix. Writing the rows first would split a pipeline that both dispatchers share.
- **UIR-6, accepted.** A finished answer can report changes that are then dropped. The window is seconds, after a change of repository by the workspace's owner. The conversation's next turn tells the agent through the files notice (D4). A second saved line would also appear when nothing was lost. **Dissent:** until that next turn, the user has an untrue "done".

### Correction to D11

DI-R1-3 is right: with the store on, the first sync's step also deletes the setup clone that was just made, because `deleteWorkspace` clears both folders. No work is lost. Add this to #14949 and correct the comment in the setup route. No code change here.

## Fix round 2, 2026-12-29

By the CTO agent, on PR #14945 at 416a6da357. Findings: `.soleur/runs/14806/seats/<seat>-r2.md`. Where this section differs from the text above, it wins. All of it is by reading; no test was run.

| Point | Ruling |
|---|---|
| 1. DI-R2-1, AR2-1 | **Upheld.** A session removes only its own entry |
| 2. TS-R2-1, PF-3, UIR2-1, DI-R2-3 | **Amended.** Free only when no turn and no session of the conversation is running, checked twice |
| 3. DI-R2-2, AR2-2 | **Upheld, with one addition:** the disconnect also waits for the sessions it stops this way |
| 4. TS-R2-2 | **Accept 240 s.** Correct the comment and the two test handles |
| OBS-R2-1 | **Confirmed**, with four additions for the runbook |

### 1. Whose registry entry is removed

**Decision:** in the `finally` of `startAgentSessionInner`: `if (getSession(userId, conversationId, leaderId) === session) unregisterSession(userId, conversationId, leaderId);`.

Skipping the call is safe for `activeTurnConversations`: the successor has the same user and conversation and has already set the binding, and its own `finally` recomputes it. The Stop button and the disconnect then find the successor too.

**Failing test:** leader session S1, then a real follow-up S2 to the same leader; S1 ends while S2 answers; leftover, setup held, message with a file. Expect no status write and no release, and `abortSession` returns 1. Do not use `abortSession(..., "superseded")` for the follow-up: that leaves S1's entry in place and hides the fault.

### 2. When a refused message frees the row and the slot (amends "Fix round 1", item 3)

**Decision:** in the refusal branch:

```ts
const idle = () => !runningTurns.has(conversationId) && !hasRunningSessionForConversation(userId, conversationId);
if (idle()) {
  await updateConversationStatusIfActive(userId, conversationId, "failed").catch(/* as now */);
  if (idle()) await releaseSlot(userId, conversationId);
}
```

**Why not the proposed form:** "a turn is running while none of the conversation's sessions is registered" misses the trace of PF-3. There, a stopped session of the same conversation is still registered, because it did not leave within 5 s, while the next message is being routed. The condition is then false, and the slot is freed under that next message.

**Why a turn whose sessions were aborted may now keep the row.** My reason for not counting aborted sessions was that they must not hold the row active. They do not: the abort branch of a session stopped as `workspace_stale` writes `failed` and frees the slot itself, and the refused message has no turn that could prevent it. An aborted session without a turn is still not counted, so the existing test for that case stays green.

**Why both conditions:** some sessions start without a turn (`ws-handler.ts`, the automatic sync). **Why twice:** a message can begin during the status write.

**Rejected:** `newerTurn()` alone, because in UIR2-1 the turn being routed is the *older* one. Accepting the gap (DI-R2-3): the fix is one line.

**Dissent:** when the routed message is then refused by the repository readiness gate, that gate returns without touching the row or the slot. That is how it behaves today for a message sent alone (#5399), so it is not this PR's.

**Failing tests:**
1. Message 1 waits in `routeMessage`; message 2 with a file is refused: no status write, no release; message 1 then answers.
2. The same with a stopped leader of the same conversation that has not left yet.
3. Message B begins during the refused message's status write: no release.

### 3. Where a disconnect sets the flag (amends "Fix round 1", items 1 and 2)

**Decision:** in `abortAllSessionsForWorkspace`, remove `session.copyIsGoing = true` from the loop. After the loop: `for (const s of workspaceTreeSessions(workspaceId)) if (s.key.startsWith("leader:")) s.stop(false);`.

**Addition:** `hasRegisteredSessionForWorkspace` also returns true while such a leader entry exists. Without it the disconnect stops a session of a user who has switched away and then deletes the folder without waiting for it. The bound of 5 s stays. Concierge entries stay out of both, because nothing stops them here (#14951); waiting for them would cost 5 s on every disconnect with an open Concierge.

**Why this and not a workspace id on `AgentSession`:** the working-copy registration already records exactly this fact, per session and not per key. It also finds a superseded session that is still saving, which `activeSessions` no longer holds. A second record of the workspace would miss that one.

**Order matters:** the loop runs first, in the same tick, so a session that it reaches keeps its reason `workspace_membership_revoked`.

**Account deletion stays right:**
- `abortAllUserSessions` runs first, so the user's own sessions keep `account_deleted` and get no stop text. Those in the erased workspace are flagged, so nothing is pushed or saved from it.
- The user's session in a *team* workspace is no longer flagged. Its copy stays, and its push and save run as before this PR.
- With members remaining, `abortAllSessionsForWorkspace` is not called at all.
- The reconciler calls it only after it has proved that the owner is gone.

**The stop text is acceptable.** After a disconnect it is true. After an erasure, only a leader session of somebody who is no longer a member, and who has switched away, can get it, and there "disconnected or changed" is imprecise. No separate text for that.

**Dissent:** the loop still aborts a session that works in another workspace, because it goes by the user's connection. That is older than this PR and no longer costs the push or the save. Add it to #14951.

**Failing tests:**
1. User bound to W2, leader in W1, W2 disconnected after the result: push 1, save 1 (today 0, 0).
2. User bound to W2, leader in W1, W1 disconnected after the result: push 0, save 0 (today 1, 1). `waitForWorkspaceSessionsToDeregister(W1)` does not report `drained` before the session has left.
3. S1 is pushing, a real follow-up S2 to the same leader, then the disconnect: S1's save 0.
4. `abortAllUserSessions`, then `abortAllSessionsForWorkspace(userId, "workspace_erased")`: push 0, save 0, no stop text.
5. A Concierge entry is not stopped, and the wait does not include it.

### 4. The kept lease (amends the D12 table)

**Decision:** accept the 240 s and change no lease code. In the D12 table, "Drop the kept lease" means: drop the kept in-memory record; the row expires by itself within 240 s.

**Why:**
- **The row does no harm in the normal case.** `resolveSessionRoute` sends a new connection to the host that holds a live row, so after a switch or a reload the user reaches this host, where the lease is granted again. A freed row only makes the next connection start wherever it lands.
- **What remains is small:** a connection that is already open on the other host can be refused for up to 240 s, and so can the user if this host goes down in that time. The refusal is retryable.
- **The change has a risk of its own.** The lease row belongs to the user and the workspace, not to the conversation, and a re-acquire on the same host keeps its generation. A `release()` after a detach that runs while another conversation's acquire is under way would not see that lease in `holdsSameLease` yet and would end it. The comment at the detach in `replicateAndReleaseCcWorktreeLease` warns of the same thing.
- `releaseCcWorktreeLease` has two more callers after a detach (a factory that throws, and a refused credential lease). The comment at the second one already says that release does nothing after a detach.

**Exact change:** the comment on `dropKeptCcLease` says that it drops the record, that the detached row is not freed, and that it expires within 240 s. No code.

**Test to write:** with the real `acquireAndHoldWorktreeLease`: `detach()`, then `release()`: no `release_worktree_lease` call. It passes today and pins what the comment says. In `cc-dispatcher.test.ts` and `cc-dispatcher-warm-reclone-await.test.ts`, assert that the *record* is gone, because the independent `release` and `detach` mocks suggest that the row is freed.

**What would flip it:** `ERR_WORKTREE_LEASE_UNAVAILABLE` reports that follow a refused warm turn within 240 s.

### Runbook fact (OBS-R2-1): confirmed

With the store on, each deploy mounts a new, empty generation at `WORKTREE_ROOT`. The next start finds no leftover, so the refusals for `root: worktree` end. The cleanup after the swap deletes the older generations except the copies of workspaces with a `backup-pending` marker, and what it could not read or delete. So other users' unsaved copies without a marker are lost.

Add to the runbook:
1. **Only after a completed deploy of that host.** One that stops before the swap changes nothing.
2. **The go has a fixed form.** While the store is on, `git-data-luks-cutover-5274.md` ("After RF6, before a rollback or any deploy while the flag is true") requires a fresh reading and the owner's typed "deploy and accept the loss of N sessions"; an unknown N goes to the CTO. Link to it instead of writing "on the operator's go". A release restarts both hosts, so the loss is on both.
3. **The end of the refusals is not the deletion.** If the cleanup cannot delete the old folder either (`delete_failed`), or it has a `backup-pending` marker, it stays on the disk in the old generation. File the P1 issue in either case; deleting a kept generation is reserved to the operator.
4. **With `root: workspaces` a deploy ends nothing:** that folder is mounted unchanged. This is the case for every copy while the store is off.

The carry step (#14944) moves copies into the new generation. Its PR must check statement 1 again.

**Not verified:** whether the store is on in production today.

## After the escalated panel, 2026-12-30

Panel of 13 seats at `55da2b1724`: no P1, no P2. **Decision:** one last commit, then the full panel once more. After that round only a P1 holds the merge; P2 and P3 are filed.

**In this PR**
1. Breach-register row: the start is 2026-11-08 (wording by the CLO agent).
2. `replaceStaleCopyBeforeAttachments` throws `db-error` when the workspace cannot be resolved. A later lookup in the same message can succeed, and the files would then be deleted with the leftover. On a warm turn only this message is refused.
3. The stored count of held files: the Concierge `stop` drops the refresh at close, inside the `place.closing` guard, because outside it the next start's entry could be dropped. A cold start that replaced a leftover treats the stored count as absent. A `workspace-recloned` close for another reason still refreshes: `coldStartAfterWarmReclone` needs that. The older check for `workspace-stale` at close is removed: only this `stop` sends that reason.
4. Runbook row `moved-aside` and the definition of `workspace_stale`: corrected.
5. Tests: the arguments of `isConversationViewed` in both lineages; both `globalThis` memories, each with a second module copy.

**Not in this PR**
- A disconnect that deletes what arrived during its own wait: #14951. The proposed guard (skip the deletion while a setup runs) is not safe: a copy made less than 10 minutes before the disconnect reads as `unsure`, so it would be kept and opened under the new repository.
- `handleSessionError` writes `failed` without the idle test: its own issue. A bare `idle()` is wrong there, because three callers run the handler before `endTurn`.

**Dissent, upheld ruling:** `copyIsGoing` stays out of the loop of `abortAllSessionsForWorkspace`. A leader that is aborted between its registration and its entry into the copy cannot reach the push or the save: both sit in the result branch, and the message loop ends first on an aborted signal. Setting it in the loop would again cost a leader in another workspace its push and save.

## After the second escalated panel, 2026-12-30

Panel of 13 seats at `a8d08cbba1`: no P1. By the CTO agent. The test of A was run on a scratch copy of the head; the rest, with the order of events in A, is by reading. Where this section differs from the text above, it wins.

**Decision:** one commit that only puts back what the last commit took away (A), together with this section, and one capped seat. Everything else is filed. After that seat only a P1 holds the merge.

**In this PR: A. Item 3 of the section above is amended**
- **My reason was wrong.** Only `stop` sends `workspace-stale`, but the entry can be missing when it does: a start that is still being built sets its entry after the `stop`, and the runner then closes it with that reason. The check at close is needed.
- **Change:** `handleCcCloseQuery` tests `heldRefresh && reason !== "workspace-stale"` again, and the comment above it is corrected. The deletion of the entry in `stop` stays: it covers `workspace-recloned`, which the check does not.
- **Failing test:** the one that was removed from `cc-dispatcher-held-line.test.ts`, unchanged. At the head it fails with 1 refresh; with the check it passes, and so do the other tests of that file and of `cc-dispatcher-real-factory.test.ts`.
- **Why now, although it is a P3:** the rule "only a P1 holds the merge" ends the rounds of new code. This is not new code: the full panel has already read the check, and its removal rested on my error. The cost is one seat. The full test battery does not run on a draft; it is owed once when the PR is marked ready, with or without this commit.

**Not in this PR.** B, C and D are new behaviour that no panel has read, and C changes how long approvals live.

| Point | Where | Reason |
|---|---|---|
| B. Old count after another step deleted the leftover | #12946 | Display only. Direction: `clearKbSyncHeldCols` after a successful `deleteLeftover`; keep the reset in the factory. A right count of the other server's copy is then missing until its next refresh, which is better than a false one |
| C. A refused message ends the open session's approvals | New issue, P2 | Fails closed, and a new session clears it. Direction: skip the cleanup in `reportDispatchSoleurGoError` for `RepoNotReadyError` and `WorkspaceNotReadyError` while the Query is open, and for no other error |
| D. The `db-error` refusal is INFO | The same issue as C | The cause is in Sentry; the line that names the conversation is not |
| E. Step and download resolve the workspace separately | #14952 | Same cause: the turn has to carry one workspace id. The upload stays in storage |
| F. `/api/vision` writes into a leftover | #14950 | Same check, for a writer. The text is also the first chat message |
| G. The refused message has no file in the history | Dropped | Accepted as UIR-4; nothing new |

**Item 2 of the section above is corrected:** "On a warm turn only this message is refused" does not hold when an approval is waiting, see C.

**Before `WORKTREE_CARRY_UNSAVED` is set to `true`:** none of these on its own account. F comes with #14950, which has that deadline already.

**Dissent:** the last commit also made C easier to reach, so by the same argument it could be fixed here. It is left out because its fix is new code in a boundary that five callers share, and the last commit added two faults (A and C) in just that way.
