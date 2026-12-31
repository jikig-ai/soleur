---
title: CTO ruling, PR 1b-1 questions Q1 to Q11
date: 2026-12-29
type: ruling
issue: 14806
---

By the CTO agent, 2026-12-29. It amends `cto-ruling-phase-1b.md`; where they differ, this file wins.

# CTO ruling: PR 1b-1 questions Q1 to Q11 (binding)

> **Amended 2026-12-30** by `cto-ruling-pr-1b-2-review.md`; its last table names the changed items.

**Build PR 1b-1 now, as tasks 1 and 2 only. Task 3 moves to PR 1b-2.**

- **CPO conditions:** none is overridden. Conditions 6 and 7 move with task 3 and gate PR 1b-2 instead.
- **Correction:** the CPO is right about the fast-forward. My item 8 claim that it "never overwrites local changes" is wrong (Q11).
- **Two sentences go to the CLO** (end of this document). Neither blocks PR 1b-1.

## Rulings

### Q1. Clock margin
**Decision:** the margin is **10 minutes**, in one pure function, `classifyCopyAge(birthMs, stampMs)`, used by session start and by PR 1b-2's verdict.

| Folder creation time | Result | Action |
|---|---|---|
| Before stamp − 10 min | `stale` | Delete |
| From stamp − 10 min up to the stamp | `unsure` | Delete nothing, report (debounced), session continues in it |
| At or after the stamp, or no stamp | `current` | Nothing, no report |
| `birthtimeMs` not above 0, not a real directory, or `lstat` fails other than ENOENT | `unreadable` | Delete nothing, report, continue |

**Rationale:**
- The GitHub token request expires at host time + 9 min (`app-private-key.ts:186`). A host more than 9 min behind cannot request a new token, so it normally cannot make a fresh clone to misjudge.
- This covers the CPO's 5 s case with room to spare.
- A normal repository change gives `current`, so it causes no report noise.

**Rejected alternatives:** seconds or 1 minute (saves little, risks a live copy); a symmetric margin (would report every normal change).
**Dissent:** a copy made on another host less than 10 min before the disconnect stays until the next redeploy.

### Q2. Same repository, different spelling
**Decision:** a `BEFORE UPDATE OF repo_url` trigger compares a *repository identity*, not the stored text:
1. Trim whitespace.
2. Strip any trailing mix of `/`, `.git` and whitespace.
3. Lowercase everything.
4. Drop `http(s)://` and `www.`.
5. Treat an empty result as NULL.

It stamps `now()` only when the old identity is not null and differs from the new one. So a change to NULL or `''` stamps; NULL to a URL does not.

**Rename or transfer:** no code path writes one. Only `repo/setup` and `repo/disconnect` write `repo_url`. The other `writeRepoColsToWorkspace` callers I read use it only as a filter. Reconnecting under a new name counts as a real change. Add a census test that pins the two writers, so a future rename handler has to revisit the trigger.

**Rationale:** I ran this rule on a throwaway Postgres 17.6: 13 of 13 cases were right, and a `repo_status`-only update set nothing.
**Rejected alternatives:** migration 163's expression as it stands (keeps owner/repo case, returns NULL for odd rows); the TypeScript rule (also keeps case).
**Dissent:** a different repository later created under the same name is not detected.

### Q3. Race with setup
**Decision:** do not key on `repo_status`. Use an in-process hold in `workspace-reap-guard.ts`, which is already shared across both bundles.
- `setup` takes `beginWorkspaceProvision(id)` in the same tick as its `isWorkspaceBeingReaped` check, before the flip. It releases the hold on every early return and in the background `.finally`.
- The stale step checks the hold synchronously, right before `deleteWorkspace`. If the hold is set, it deletes nothing and the session gets the existing "still being set up" message.

**Rationale:**
- The harmful race is only between a setup and a session in the same process. Trees and reaps are local to a host.
- A row stuck in `cloning` has no hold, so its leftover is deleted. With your proposal, the Concierge self-heal would find the old `.git` valid and open the old copy.
- If the reap registers first, setup answers its existing 409 before the flip, so nothing is undone.

**Rejected alternatives:** skipping while `cloning` (stale read, and stuck rows keep the old copy).
**Dissent:** none.

### Q4. Which sessions stop, and where the call sits
**Decision:** do not use `abortAllSessionsForWorkspace`. Add a small registry shared through `globalThis`, `workspace-tree-sessions.ts`. A session enters it only after its own stale step passes, and leaves when it ends.

**The step, in order** (`server/stale-workspace-copy.ts`, called by both dispatchers):
1. Read the stamp and classify. If not `stale`, go to step 5.
2. Stop every *entered* session of this workspace on this host, and call `endApprovedPushRuns({ workspaceId }, { endedBy: "repo_disconnected" })`.
3. Wait up to 5 s for them to leave. If any remains, delete nothing and stop the new session with a retry message.
4. Take `withWorkspacePermissionLock`. Check the setup hold, classify again, then call `deleteWorkspace` in the same tick.
5. Enter the registry, inside that lock.

**Who is stopped**

| Session | Treatment |
|---|---|
| The caller | Never stopped: it has not entered yet |
| Sibling leaders starting in the same turn | Never stopped, for the same reason. Excluding only the caller would let them abort each other. |
| Older legacy sessions in the leftover | `controller.abort`, same abort kind as disconnect; leave in the `finally`, after the lease release |
| Other Concierge sessions in the leftover | `closeCcConversation` with a new reason `workspace-stale`: release the lease, skip the store save |
| This conversation's own warm Concierge query | Closed with `workspace-recloned`; the same turn then starts cold on the new clone |

- A Concierge session leaves when `replicateAndReleaseCcWorktreeLease` settles, or in the factory's `catch`.
- **Position:** after `workspacePath` is resolved and immediately before `ensureWorkspaceDirExists`, in both dispatchers, so the folder always exists again. This is before the write lease. The lease guards writes between hosts and is not needed to delete a local folder.
- In the Concierge factory it runs only when `mode.runRepoLifecycle` is true.

**Rationale:** the second check under the lock stops one session from deleting the clone another has just made.
**Rejected alternatives:** excluding the caller by identity; going ahead when the wait runs out (breaks CPO condition 4).
**Dissent:** I did not verify that the SDK child process has exited when `close()` returns. The reap's existing 250 ms re-check catches a late writer, and Q9 then stops the session.

### Q5. Warm turns
**Decision:** yes, run it on every warm turn, inside `reprovisionWorkspaceOnDispatch`, before the ready-tree shortcut.
- Pass an explicit flag from the awaited warm call only. The cold path also fires this function unawaited, and that call must not run the step.
- Before stopping anything, check the quiet window. If new sessions are refused, delete nothing and end the turn with the existing quiet-window message.

**Rationale:** otherwise an open session keeps working in the old repository for as long as it stays warm. The cost is one primary-key read per turn and no database write.
**Rejected alternatives:** cold start only.
**Dissent:** a prompt pending in that warm session is lost.

### Q6. Not-connected workspaces
**Decision:** accepted. The step runs whether or not a repository is connected.
**Rationale:** "Start Fresh" workspaces have no stamp, so they are never touched.
**Rejected alternatives:** connected workspaces only.
**Dissent:** the user gets an empty folder without `.git`, as already happens on the first host.

### Q7. Reading the column
**Decision:** a new allowlisted module, `server/workspace-disconnect-record.ts`, that reads only `repo_disconnected_at` for a membership-verified id. Drop `repo_status`; Q3 no longer needs it. On a read error, including a missing column: delete nothing, report (debounced), continue.
**Rationale:** it matches the CLO's "service role only", and `cc-dispatcher.ts` stays off the allowlist. Migration 174 grants `authenticated` a fixed column list, so a new column is not readable. Add no GRANT.
**Rejected alternatives:** a member-checked RPC, which would let members read the value and make the register text false.
**Dissent:** during a read error the old copy can be opened. S3 and CPO condition 3 accept that.

### Q8. Account deletion
**Decision:** migration **081** holds the live definition of `anonymise_organization_membership`; no later file redefines it. Replace it, keep the body verbatim, and add a second UPDATE inside the loop:

```sql
UPDATE public.workspaces w
   SET repo_disconnected_at = NULL
 WHERE w.organization_id = v_org_rec.org_id
   AND w.repo_disconnected_at IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM public.workspace_members m
                    WHERE m.workspace_id = w.id);
```

**Rationale:** it is separate from the installation filter, so disconnected rows are reached. It tests members per workspace, so a workspace that still has members keeps its stamp. Step 3.91 deletes the memberships before this runs (3.92).
**Rejected alternatives:** adding the column to the existing UPDATE; using the per-organisation count.
**Dissent:** none.

### Q9. Deletion fails
**Decision:** after any reported failure, continue only if the path is **absent** and `isWorkspaceBeingReaped` is false. Otherwise stop the session with a retry message.
- Report it with op `workspace-tree-erasure` and feature `stale-copy-after-disconnect`. That op already pages.
- Both dispatchers need a typed error that is not reported a second time and does not surface as a generic failure.

**Rationale:** a tree that was moved aside is gone from the path, so the session can start clean. The next start tries again.
**No conflict between CPO 5 and S2/S3:** those apply when nothing was attempted. This applies only after an attempt.
**Rejected alternatives:** continuing in the old or half-deleted copy.
**Dissent:** a permanently undeletable copy blocks that workspace on that host until someone acts on the page.

### Q10. The CLO's changes to PR 1b-2

| Change | Ruling |
|---|---|
| 1. Stale `carry-pending*` | **Accepted.** The name carries this deploy's random id, and the reap honours only the current one. Old ones are also deleted, but safety does not depend on that. |
| 2. Leftover with `backup-pending` | **Accepted**, in `true` only. For a finished `disconnected` verdict, the helper removes that workspace's `backup-pending` markers in that generation, and the reap then deletes the copy. |
| 3. `overlay-pending-*` | **Accepted: do not copy them.** Task 3 sets the marker again at each user's next session start when it is needed. |
| 4. Verdict files (R2) | **Accepted.** Delete the whole folder at the end, on success or failure, and at the next start. If a crash leaves it behind, any later deploy removes it, also in `false`. Without a leftover folder, `false` makes identical docker calls. |
| 5. S1 and S2 for the verdict | **Accepted**, using the Q1 function. `unsure` or `unreadable` only removes the `disconnected` verdict; the ordinary finding then decides. Unsaved or unproven copies move. |
| Owner-gone check in the 6-hourly loop | **Accepted**, through `reapIfOwnerGone`. |

**My reading of change 5:** the CLO wrote "in doubt, the copy moves". A doubtful copy that is *proven saved* is still deleted under my ruling. Otherwise it would move at every deploy forever and break A11.

**CPO additions for PR 1b-2**
- **Log split.** `move live` gains a class, and the line shows totals only:
  - `edits`: files differ from the last commit, or a commit is not on any `origin/*` ref.
  - `no-entry`: everything else that only lacks a store entry.
  - `unread`: the copy could not be read.
  - The class never affects the verdict, because users can edit those refs.
- **Setting dropped.** The host records locally that it ran `true`. If a later deploy finds the setting absent or `false`, `carry_setting_dropped` fires **before** the reap. A host that never ran `true` makes no extra call.
- **Finding the workspace without SSH.** The two rules can be reconciled:
  - Host alerts carry the reason, host key, generation and count, and no id or hash. That keeps A9 intact.
  - For each failed move, the helper leaves an empty `carry-stranded` marker in the new generation's marker folder.
  - The app sends one alert per marked copy, at startup and then at most daily, with the 8-character prefix. This is the shape A10 already allows.
  - For `carry_generation_kept`, the affected copies are all those in the named generation. The next deploy moves them or marks them.
  - The register allows the prefix only for overdue alerts, so the CLO must widen one sentence first. Until then this CPO condition is not met and PR 1b-2 does not merge.

**Rejected alternative:** using the manual count to find the copy. It holds the deploy lock for up to about 40 min and needs the owner's go each time.

### Q11. Task 3
**Decision:** move it to PR 1b-2, together with the code that writes `carried-*`. CPO conditions 6 and 7 move with it and must pass before PR 1b-2 merges.

The command becomes `git merge --ff-only --no-overwrite-ignore --no-autostash <full sha>`. I ran it on git 2.56.1 and on 2.47.3 (local app image v0.478.7), with the same results:

| Local state | Plain `--ff-only` | With both extra flags |
|---|---|---|
| Git-ignored file (three layouts) | **Overwritten or lost, exit 0** | Refused, intact |
| Edited, with `merge.autostash=true` in the repo's config | **Conflict markers written, exit 0** | Refused, intact |
| Edited, staged, untracked, assume-unchanged, skip-worktree | Refused, intact | Refused, intact |
| Unrelated local changes | Fast-forwarded, intact | Fast-forwarded, intact |

**Card:** compare before merging.
- Level, ahead, or nothing stored: no card and no alert.
- Behind and refused, or diverged: `overlay-pending` plus an alert.

**Rationale:** inert code in PR 1b-1 could not be tested against its real writer.
**Rejected alternatives:** shipping it inert.
**Dissent:** none.

## Failing tests for PR 1b-1

| # | Test | Covers |
|---|---|---|
| 1 | Real Postgres: case, trailing `/`, `.git`, whitespace, scheme, same value, NULL→URL and `''`→URL do not stamp; URL→NULL, URL→`''`, another repo or another owner do | S1, CPO 1 |
| 2 | Re-running 163's UPDATE on denormalised rows stamps nothing | S1 |
| 3 | Census: only setup and disconnect write `repo_url` | Q2 |
| 4 | Account deletion clears the stamp on an already disconnected workspace with no members; keeps it where members remain, also in the same organisation; the rest of 081 is unchanged | CLO |
| 5 | `authenticated` cannot select the column; the down file restores 081 | Q7 |
| 6 | Classifier: −10 min ± 1 ms, −5 s, 0, +1 s, no stamp, creation time 0, symlink, missing folder | S2, S3, CPO 2, 3 |
| 7 | Setup changes the repository with the host clock 5 s behind: the fresh clone survives the next session start | CPO 2 |
| 8 | Both dispatchers: a leftover is deleted for the same repo, another repo and no repo; the folder exists before the sandbox is built | A4, Q6 |
| 9 | The caller is not aborted and runs on the new clone; three leaders starting together all survive | CPO 4 |
| 10 | An older legacy session and an older Concierge session, including one still starting, are stopped before the delete; no store save runs from the leftover | CPO 4 |
| 11 | A session that does not stop within 5 s: nothing deleted, the new session stops | CPO 4 |
| 12 | Two sessions find the same leftover: the second does not delete the first one's clone | Q4 |
| 13 | Setup hold active: nothing deleted, setup ends `ready`; the hold is released on every exit | Q3 |
| 14 | Row stuck in `cloning`, no hold: the leftover is deleted and a fresh clone is made | Q3 |
| 15 | Warm turn: leftover replaced and the turn starts cold; quiet window deletes nothing; the unawaited cold call never runs the step | Q5 |
| 16 | Read error, missing column, `unsure` and `unreadable`: nothing deleted, one debounced report, session continues | S2, S3, CPO 3 |
| 17 | Deletion fails with the path still there, or an `rm` still running: session stops and it pages; moved aside: session continues | CPO 5 |
| 18 | Support persona never runs the step; `cc-dispatcher.ts` stays off the allowlist; reports carry no raw id or path | Q4, Q7 |

## Amended rows for PR 1b-2

**Tasks**

| # | Change |
|---|---|
| 3 (moved here) | Before task 12. Tests: every row of the Q11 table stays byte-identical or is refused; level, ahead and nothing stored show no card; refused or diverged shows the card and alerts |
| 7 | Add the `edits`, `no-entry` and `unread` classes, and the Q1 function for `disconnected` |
| 8 | Add `carry-stranded`, removal of `backup-pending` for a proven leftover, and no copying of `overlay-pending-*` |
| 9 | `carry-pending*` counts only with this deploy's id. Test: failed move, account deleted, next deploy, copy gone |
| 10 | `carry_setting_dropped` fires before the reap; a host that never ran `true` makes identical docker calls |
| 12 | The loop also checks for a gone owner and sends the stranded-copy alert |
| 13 | The verdict folder is gone after success, failure, and a crash followed by any later deploy |

**Guard contract**

| # | Mutation | Expected |
|---|---|---|
| 17 | Honour a `carry-pending-live` from an earlier deploy | RED |
| 18 | Let `backup-pending` protect a proven leftover in `true` | RED |
| 19 | Give a copy inside the 10 min margin the verdict `disconnected` | RED |
| 20 | Copy `overlay-pending-*` | RED |
| 21 | Leave the verdict folder after a failed step | RED |
| 22 | Drop `--no-overwrite-ignore` or `--no-autostash` | RED |
| 23 | Put a hash or id in a host alert | RED |
| 24 | Drop `true` without an alert, or alert after the reap | RED |

## Verified and assumed

**Verified in code:**
- Session registration order, and the unawaited cold reprovision call.
- Setup's undo path, and that `deleteWorkspace` registers its reap synchronously.
- The self-heal's `.git`-valid no-op, and the 081 and 174 definitions.
- The `repo_url` writers.
- The Sentry rule on `workspace-tree-erasure`.

**Verified by running:** the trigger rule, the fast-forward table, and that Node 24 in the app image returns 0 when a filesystem reports no creation time.

**Assumed:**
- The production volume reports creation times.
- web-2 takes no traffic.
- The SDK child exits promptly on close.
- The state of #14924 was not checked, so choose the migration number at merge.

## Follow-ups to file (not blocking)
1. `repo/disconnect` still does not stop Concierge sessions. The new registry makes that a small fix.
2. The knowledge-base pages and the push reconciler can still read a leftover on a second host before any session starts there. Close this before web-2 takes traffic.

## Hand-offs
- **CLO (`soleur:legal:clo`), before PR 1b-2 merges:**
  1. Confirm my reading of change 5: a doubtful copy that is proven saved may be deleted.
  2. Widen the register sentence to "An overdue-review or failed-move alert carries at most the 8-character hash prefix".
  3. Optional: should a setting that *vanishes* after `true` keep copies instead of deleting them? I would prefer that, but A1 says absent behaves as today, so I have not ruled it.
- **CPO:** conditions 6 and 7 now gate PR 1b-2, because their code ships there.
- **Owner:** nothing new.
