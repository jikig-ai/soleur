---
title: CTO ruling on the 16-seat review of PR #15091 (V1 to V12)
date: 2027-01-01
type: ruling
issue: 15006
---

# CTO ruling, review at ce51dd61c1 (binding)
By the CTO agent. Where they differ, V1 to V12 win over C1 to C7, Q1 to Q8, R1 to R21 and S1 to S16. `SCU` is `server/store-catch-up.ts`.

**Measured by me (git 2.56.1, throwaway repositories, the merge flags of `SCU`).** The lead repeats these on 2.47.3 (`debian:trixie-slim`) before the fixes are committed:

| State | Result |
|---|---|
| Gitlink `tool` with a populated folder; tip has `tool` as a file | exit 0, folder deleted |
| Gitlink `d/tool`, populated; tip has `d` as a file (`tool` shows as `D`, not `T`) | exit 0, `d` with the nested repository deleted |
| Gitlink `tool`, removed in the tip, which adds the file `tool/x`; `tool/x` is a folder here | exit 0, `tool/x` with its content deleted |
| Gitlink only removed in the tip | exit 0, folder stays |
| Ignored files, untracked files or an untracked nested repository where the tip puts a file | refused, kept |
| `index.lock` or `ORIG_HEAD.lock` appears late | exit 1 or 128, nothing written |
| `HEAD.lock` or the branch's lock appears late | exit 128, files and index written, branch not moved; the next merge finishes |
| A folder that is not writable | exit 1, or **exit 128** (`cannot create directory`), some files written |

## V1. Deleted nested repository (D1). Fix now, wider than proposed

The proposed fix covers row 1 only. Rows 2 and 3 delete content in the same way, and there the gitlink is a `D` entry, which `--diff-filter=MT` does not list.
- **Rule:** if an entry of `head..tip` was a gitlink and does not stay one, and its folder here is not empty: `copy_behind/local_change`.
- **Where:** `deletionInTheWay`. Filter `MTD`. Old mode `160000`, new mode not `160000`, folder not empty: return true. Skip every other `D` entry. An empty folder stays allowed. A folder that cannot be read throws.
- This also refuses "only removed in the tip", where git would do no harm. Accepted: it is rare, and a rule about parent and child paths is easier to get wrong. The way out is to move the folder.
- Other shapes that I checked: a folder of ignored or untracked files, and a nested repository that is not a gitlink, are refused by git. A new gitlink leaves the folder alone.
- **Red tests:** the first three table rows, with a file and with a link for row 1. Also: an empty submodule folder is still forwarded.
- **Changes:** R6 (its filter and its sentence about files that the tip deletes too). The comment on `merge()` names this case. The agent text needs one more sentence, see "For the CPO".

## V2. A merge that fails leaves files (D2, UI1, SE1, with CQ1, SE7, D4). Fix now

- **First** the refusal texts: add `would be removed by merge`. They return `local_change`.
- **Then** remember the copy after every other failure in which git ran: killed, a signal, or a numeric exit code. One exception: stderr has `.lock': File exists`. Table rows 6 and 7 show why: nothing is written, or the next merge finishes.
- Do not limit this to exit 1, as UI1 proposes: exit 128 can leave files too.
- **The memory** becomes `Map<copy id, tip>` (name `brokenMerges`). `forward` reads it where it does today: if HEAD contains that tip, delete the entry and go on; otherwise `StepFailed("broken_merge_before")`. Remove the delete in `finish`. This closes A4: another member or another branch no longer clears it. It also gives F6 a smaller shape.
- **Is memory in this process enough? Yes.** A marker file would be a new state carrier. The CPO accepted the same residual for a kill (R13). The whole version is in the store or on a rescue branch. R3 keeps the end-of-turn save, because without it a deploy deletes real work. A deploy also replaces the copy while the carry setting is absent.
- **F5:** keep the order in the code. The ADR says: "until the copy contains that saved version, has diverged, or is replaced".
- **Text:** the comment on `StepFailed`; the ADR sentence "If it is not safe, no file and no branch changes" gets "A merge that starts and then fails can leave files of the saved version"; the runbook row `merge` covers every line with step `merge`, not only one with a signal.
- **Red tests:** a folder without write permission (exit 1) and a folder that cannot be created (exit 128), each followed by a new chat with the permission back: never `local_change`. `git rm --cached` with a deletion in the tip: `local_change`. A late branch lock: the next start is `forwarded`. Member X's merge fails and member Y is `current`: X still gets `copy_update_failed`.
- **Changes:** Q2 (list of texts), R13 and S5c (every failed write, and the exit).

## V3. An undo that is not seen (SE2, D3)

- **SE2: fix now.** Add `--encoding=UTF-8` to the one `git log -g` call (measured: it beats the config key). If an id is not 40 hex, throw. That is where `HEX40` goes, see F1. Do not read the log file: git also handles other ref storage and locks.
- **Red test:** undo, `i18n.logOutputEncoding=UTF-16`, new chat: `undone`.
- **D3: text and #15102.** Refuse the config key and the `refs/soleur/undone/*` ref: both are new state in the user's copy. It needs a copy that lives more than 30 days, and today each deploy deletes the older ones. The undone work also comes back in every fresh copy, which #15102 has to solve anyway.
- **But:** with `WORKTREE_CARRY_UNSAVED=true` copies live longer. Add to the conditions for `true` in the runbook: "D3 of #15102 is solved". Evidence that would flip this: a copy older than 30 days in production.
- **ADR, replaces the line on old log entries:** "git deletes old entries of a branch's log. Then a copy can stay `undo_unknown`, or, if only the entries of the undo went (after 30 days), the work that was taken back returns without a notice (#15102)."

## V4. Programs from the config (SEC1, SEC2, SE3, SEC3)

- **SEC1: fix now.** Ask git for `^(filter|hook)\.` and test the last part of the name in JavaScript: `clean`, `smudge`, `process`, or any `hook.` key. **Red test:** a filter name with the byte `0xff` does not run.
- **SEC2, SE3: fix now, in the check that exists.** `assertNoUrlRewriteAsync` also refuses any `hook.` key. It already runs directly before the store fetch and each GitHub call. In addition call it once at the start of `fetchAndCompare`, after the branch is read and before `symbolic-ref --delete`. A refusal or a config that cannot be read there is `copy_behind/filter_config`, WARN step `config`.
- **Not** in the synchronous `assertNoUrlRewrite`: that would stop saves. The other callers stay with #15057. The image's git (2.47.3, measured in ADR-050) does not run such hooks.
- **Red test:** a `hook.x.command` key: no transport call, no GitHub call, `filter_config`. A `url.*` key gives the same outcome (today `store_unavailable`).
- **SEC3: separate issue, as a comment on #15057.** S3 stays. The image is pinned to trixie, so a newer git needs a visible change of the base image. #15057 should put an upper bound beside the 2.38 floor in the Dockerfile as its first step.
- **Changes:** S6 (earlier, and with the prefix), S4 (one more reader).

## V5. One rule for stale results (A1, A2, A7, UI3). Fix now

**Rule 1: only a result that shows the card is used again.** `current`, `forwarded`, `undone`, `not_compared` and `local_change` are shared only between runs that overlap. `copy_diverged`, `copy_update_failed`, `store_unavailable` and the other causes of `copy_behind` keep the 60 s.
- This closes UI3, A2 and A7, and removes code: `forgetCatchUpResult` and its call go, because no silent result outlives its run.
- **Cost:** each leader turn makes one membership check and one fetch, not one per minute. Accepted, one ADR line.
- **Where:** one table beside the union in `store-catch-up-state.ts`, `as const satisfies Record<outcome, { reuse, pull }>`. `agent-runner.ts` reads `pull` from it (TypeScript T1).
- **Red tests:** UI3: `current`, the other host saves, a start inside 60 s is `forwarded`. A7: `current` on `main`, then a branch that is behind. Leader: a refused lease, then a retry inside 60 s fetches again.

**Rule 2, for A1: ask who holds the lease before the fetch.** In `cc-dispatcher.ts`, directly before `bringCopyUpToSavedWork` and only while the store is on, call the existing `readWorktreeLeaseHolder`. If it says `live` and another host: throw `ERR_WORKTREE_LEASE_UNAVAILABLE`, as the later refusal does. `cold`, our own host or `error`: go on, the later request decides.
- **Why it works:** the other host releases the lease after its save. If nobody else holds it before the fetch, no save is under way. No new state, no second fetch, and the lease stays last.
- **Cost:** during a move a user can get the "another host" message a few seconds earlier than today. The session router reads the same row, so this is rare.
- **Left, ADR-068 line:** another host that takes the lease, saves and releases it within our session setup is not seen.
- **Red test:** holder live on another host: no fetch, the lease error. `error`: the step runs.
- **Changes:** C4 and Q8 (which results are reused), R11 (by rule 1, not by forgetting).

## V6. When the card goes (CQ2, UI5, A5, SE8)

- **A5: fix now.** In `anotherBranchIsBehind`, skip only `ahead`. `neither` counts like `behind` unless the branch's log holds the saved tip. The next save makes the rescue branch, so the card does not stay for good. The reason value `other_branch_behind` stays. **Red test:** another branch has diverged, no rescue branch: the card stays. An amended other branch: the card goes. **Changes:** C5 (strict ancestor only).
- **CQ2, UI5: text, and one separate issue.** The names of merged rescue branches stay in the store for good, so the step cannot tell a merged one from one that never arrived, and the card would never go. The failed fetch already alerted us. The end-of-session save has the same gap. Say "a rescue branch in this copy" in `git-data-markers.ts`, the ADR and the register. Issue: "The card can go while a rescue branch exists only in the store" (both places that clear it).
- **SE8: reject.** It needs a ref that somebody planted, no work changes, and only the planter's own card is wrong. S3 accepts the same. One ADR clause.

## V7. A part was taken back (UI2). Fix now

`partly` becomes `copy_behind/undo_unknown`. The copy is strictly behind, so the next save makes no rescue branch and "the next save keeps both" is false. The action in the `undo_unknown` row is the right one. In the code `if (undo !== "no") return behind("undo_unknown")` replaces two lines.
- **Red test:** the row "and the other host saved more on top" expects `copy_behind/undo_unknown`.
- **Changes:** C1 (its `copy_diverged`). ADR: the two table rows, and "After the first turn such a copy has diverged" becomes "If the turn adds a commit, the copy has diverged".

## V8. Reasons of the alert (OB1, OB2). Fix now, no Terraform change

The rule filters on the op only, and the op stays.

| State | Outcome | Alert |
|---|---|---|
| The membership check did not answer | `store_unavailable`, card | `reason=other`, `phase=session_start`, as the session end already does |
| A confirmed non-member | `not_compared`, no new card | none from here; `git-data-authz` reports it |
| `url.`, `remote.<address>` or `hook.` key, or a config that cannot be read | `copy_behind` | `cause=filter_config` (V4) |
| The lock pattern after the one retry, `GitDataUrlRewriteError` or `HostGitRefusedError` from the fetch itself | `copy_update_failed` | that reason, WARN step `fetch` |
| Time ran out in step `fetch` (CQ3) | `store_unavailable` | `other` |
| Time ran out in `network_queue` | `copy_update_failed`, as S5b | that reason |

- **How:** `authorizedStoreAccess` calls `checkGitDataMembership` and puts `not-member` or `indeterminate` on the error, as `git-data-replication.ts` does. In `finish` only the pin fault counts as reported already.
- **The fresh clone has the same false sentence.** In `ensure-workspace-repo.ts`: unanswered: alert and keep the marker; confirmed non-member: clear the marker. This changes review D4 of #13891, which could not tell the two apart.
- **Runbook:** the outage flow's sentence on the membership check says "at session start or end"; add the search `--grep 'store-catch-up'` to the `other` list.
- **Red tests:** the non-member row in two: confirmed (no card, no alert) and unanswered (card, `other`). A `shallow.lock` that stays: `copy_update_failed`. The first member of "a store that hangs": `store_unavailable`. Both answers for a fresh clone.
- **Changes:** R17 is untouched; S13 (the class after the retry); the plan's rows for membership and for a budget that ran out.

## V9. Waiting in an outage (PERF-1, PERF-2). Text only

- **PERF-1:** no store-wide memory. It is a new state carrier, and one copy that hangs would show the card to everyone. C4 stays. ADR, Accepted: "While the store does not answer, each user waits again about once a minute: 8 s if it drops packets, up to 25 s if it is slow." Flip: a real outage in which waiting is reported by users.
- **PERF-2:** mostly solved by V8 (step `fetch`). Runbook row `network_queue`: "can also be a slow store: look for an alert with `reason=other` or an outage reason at the same time".

## V10. A warm Concierge chat (AN1). Text only, #14011

The gap is ADR-348's own, with one more input. A fix closes and restarts a live Query, and the arm that exists skips the save, so it needs its own review. Work is not lost by the gap. Record it in ADR-358 and ADR-348, and comment on #14011 that the key is now (variant, rescue branch, cause) and that another chat can write the marker. It misses CPO condition 1 for this case, so the CPO has to accept it before merge.

## V11. How to stop the step (UI4). Runbook text; C8 stays (points 1 and 2 amended by V13)

There is a stop without a deploy, which UI4 missed: the flag `new-sessions-paused`. Both start paths check it before the step (read: `agent-runner.ts` near "refuse a NEW agent session", `cc-dispatcher.ts` the same). The text states:
1. **Stop now:** the owner turns on `new-sessions-paused` (link to "Quiet window before the flip"). No new session starts, so no further merge. It stops all new chats, not only this step. An open Concierge chat goes on; the next turn of a department leader is refused.
2. **Take it out:** revert the PR and deploy both hosts. Like every deploy while the carry setting is absent, this deletes unsaved changes, except in copies with `backup-pending` (read: `reap_worktrees_generations except` in `ci-deploy.sh`). So first ask active testers to have their changes committed in an open chat, wait for `agent_sessions_live=0` on both hosts, deploy, then end the pause.
3. **Not the lever:** `GIT_DATA_STORE_ENABLED`. It also ends every save.
4. **We get no alert for a wrong merge.** It reports `forwarded`. The sign is a user who writes.
5. **Repair for one user, in their chat, never on the host:** the branch's log (`git log -g <branch>`) has the commit before the merge, until the copy is replaced. Work that came back is removed with a new commit, not with a reset, because a reset holds in this copy only (#15102). Content that was never committed or staged cannot be brought back.

Read: a merge to `main` deploys both hosts (`web-platform-release.yml`, "2-host deploy fan-out"). To check before this is written: that the flag exists in Flagsmith `prd`.

## V12. The remaining P3

| Id | Decision |
|---|---|
| A3 | Text: ADR-068 also names `refs/soleur/autostash/*` |
| A4 | Fixed by V2 |
| A6 | Text: the ADR's line on the 120 s kill adds "or by a shutdown of the process". A deploy replaces the copy, so only a restart without a deploy is affected |
| AN2 | Text, ADR: after a teammate's fetch the agent can name the wrong files. Nothing is discarded without the user's word and the offer of a copy |
| AN3 | Fix: `not_compared` does not replace the remembered result, so the agent still knows of the local change. Test: `local_change` on `main`, new branch, new chat: the cause stays |
| AN4 | Fix: no `tryCreateVision` when the table says `pull: false`. Test: no `vision.md` in a copy that is not current |
| AN5 | Reject: the user approves one command, the agent can answer, and the allow list needs its own review. No residual line |
| CQ3, OB3 | Fixed by V8; the runbook row `fetch` has both reasons |
| CQ4, TS T3 | Fix: `gitWithPrivateKeyAuth` takes `Omit<GitExecOptions, "onlyRepository">`; the doc of `noLazyFetch` says "legacy form only" |
| F1 | Fix in part: delete the `HEX40` line; keep `cat-file`, which a commit-graph can make necessary |
| F2, F3, F4 | Fix as proposed. `warn(err)` always uses `this.step` |
| F5, F6 | See V2; delete the type `Outcome` (TS T4) |
| F7 | Fix: delete both guards, and the "NO-OP" test line of `fetchStoreHeads` |
| F8 | Fix: delete the source-text row. Its lease half is gone with V5; T5 adds the behaviour row |
| F9 | Fix: attach the two patches to #15102, then delete them here and correct Q1 and `undo-issue-body.md`. Use `DIRECTIVE_COMMON` again in the stale text, no word changes. Leave the plan's table |
| D5 | Text, ADR: a branch that exists only in the saved work is fetched but not announced. The session-end save has the same rule |
| D6 | Text, ADR: the folder of a submodule is not moved with its commit |
| D7, SE6 | Fix: pin `core.fileMode=true`. Measured: git then refuses. Test: `chmod +x` with the key false is `local_change` |
| SE4 | Text, ADR: the merge overwrites `ORIG_HEAD` and removes a prepared commit message. A stale `MERGE_MSG` in the list would block copies |
| SE5 | Text: correct the comment, and the ADR says that in a sparse copy a deleted file with the skip bit inside the pattern can return. R6 stays: a stricter rule blocks sparse copies for good |
| OB4, OB5 | Text: add `--grep 'was not brought up'`, "one mail can stand for several users", and a row `config` that points to `filter_config` |
| OB6 | Fix: one WARN in `finish`, op `store-catch-up-not-compared`, reason `no_branch`, or `no_saved_version` if the card is up. No ids. Test: a detached copy gives one line |
| PERF-3 | Text, runbook row `local_changes`: more than about 67,000 changed files cannot be loaded; a fresh copy does it |
| PERF-4 | Fix: `lastCopyBehindCause` reads without creating an entry. The map stays until the process ends, as the register says |
| PERF-5 | Text, ADR: while this step waits up to 15 s for the git lock, other turns in the copy wait too. A first wait outside the lock has a race of its own |
| UI6 | Text, ADR: "during the merge" becomes "during or after the merge" |
| GH-2 | Reject: the comment is about ssh limits, not the lock queue; it is still there, with 25 s as the new lowest caller |
| GH-3 | Reject: the merge is outside both budgets on purpose (C4, Q6c) |
| GH-4 | Reject: the old function also returned on exit 1 |
| TS T1 | Fixed by V5 |
| TS T2 | Fix: type both mocks, full `CatchUpResult` values, `performance.now()` |
| Tests T1, T2 | Fix: both rows as proposed |
| Tests T3 | Fix: replace the copy inside `betweenPhases`, expect `skipped` |
| Tests T4 | Fix all three: restore the limits, wait for a sign and not 700 ms, and no `networkMs` that the local commands can use up. Never a longer limit to hide it |
| Tests T5, T6 | Fix as proposed |

## For the CPO

1. **Agent text, local change (V1).** A clean nested repository has no unsaved change, so the text finds nothing and the user is stuck (condition 4). Proposed, after the sentence on untracked files: "Also name a folder that is a git repository of its own and that the saved work replaces or removes."
2. **Condition 1 is not met in a warm Concierge chat (V10):** accept as a residual with #14011.
3. **Runbook cells in the CPO's words:** `local_change` (nested repository), `undo_unknown` (a part was taken back, V7), `other_branch_behind` (also diverged, V6). And the new part "How to stop it" (V11).
4. **R13's residual now covers every merge that fails while writing (V2).** The card's text does not change. Condition 6 now holds for an unanswered membership check (V8).

## For the CLO (register, amendment of 2027-01-01)

1. **Refusals:** add the nested repository and a changed file mode (V1, SE6); a config that rewrites an address, or defines a hook, now stops before the fetch (V4).
2. **Alerts:** an unanswered membership check now sends `git-data-unavailable`. A confirmed non-member gets no marker, which narrows the qualification of Exception 3 (#14696); the same for a fresh clone (V8).
3. **Note in memory:** per copy, the commit id of a merge that failed, not only "stopped partway" (V2).
4. **Part (f):** a rescue branch "in this copy"; another branch that is behind or has diverged (V6). The two limits: "stopped partway" becomes "stopped or failed partway". An undo whose log entries expired can return (V3).

## Order of work

| Group | Files | Items |
|---|---|---|
| 1 | `git-data-url-guard.ts`, `git-data-client.ts`, `git-auth.ts`, `ensure-workspace-repo.ts`, comment in `git-data-markers.ts` | V4 (guard), V8 (membership), CQ4, F7, V6 text |
| 2 | `store-catch-up-state.ts`, then the entry of `SCU` | V5 rule 1 (table, no `forgetCatchUpResult`), F4, F6, PERF-4 |
| 3 | `SCU`, network phase | V4 (early check), V8 (classes), F1 |
| 4 | `SCU`, under the locks | V1, V2, V3, V7, V4 (prefix), SE6, comment for SE5 |
| 5 | `SCU`, `finish` and helpers | V6 (A5), AN3, OB6, F2, F3 |
| 6 | `agent-runner.ts`, `cc-dispatcher.ts`, `workspace-storage-notice.ts` | V5 rule 2 and `pull`, AN4, F9 text constant, CPO sentence once approved |
| 7 | Test files only | Tests T1 to T6, TS T2, F8, the registry list |
| 8 | ADR-068, ADR-348, ADR-358, runbooks, register, issues | All text, after CPO and CLO |

Groups 2 and 6 are one commit for the type check, because group 2 removes an export that group 6 uses. Each fix brings its own red test.

**Issues:** one new (V6). Comments on #15102 (D3, patches), #15057 (SEC3, upper bound), #14011 (AN1).

**Not verified:** git 2.47.3 for the table above, a full disk, a production image build, Flagsmith. I ran no test suite.

## V13. Ending the pause, and the order (amends V11 points 1 and 2; answers CPO section 3)

**13a. The named cause.** Append this after the 2026-12-02 (#12983) note in "Quiet window before the flip"; change nothing above it:

> **Superseded 2027-01-01 (#15006, CTO ruling), as to the named causes of the second exception in the first 2026-11-01 note above:** the named causes include a pause that the owner started to stop the session-start step that loads newer saved work (#15006; `unsaved-copies-at-a-redeploy.md`, "How to stop it"). It is a re-pause under that exception while `GIT_DATA_STORE_ENABLED` is true. When a release that takes the step out or repairs it ran, the cause is cleared by the deploy criteria of that exception (green run, both hosts on that release and `enabled`, heartbeats alive, `deploy_in_flight` clear, zero data-integrity rows since the release start). When nothing is released, the cause is cleared only by a CTO ruling on #15006 that the step did not load the wrong work; until then the pause stays. In both cases the fresh RF2 pair and the cause in the owner's own typed words still apply before `off`. A wrong load is not by itself a data-integrity row; a data-integrity row since the pause began means `off` waits for a CTO ruling. The release is a deploy under "After RF6, before a rollback or any deploy while the flag is true": the fresh RF2 re-read and the owner's typed "deploy and accept the loss of N sessions" apply immediately before the merge that starts it. For this cause N also counts each active tester who says that they would lose changes, or who does not answer; such a tester does not make N unknown. After `off`, confirm that the mirror reads 0; a host deployed during the pause can still refuse a new chat when Flagsmith does not answer, until the next deploy (RF6). This survives RF9.

**13b. The order: pause first. CPO step 3 is confirmed, with four changes.** There is no way to commit during the pause without an open Concierge chat: the exemption is disabled (`quiet-window.ts`, `exemptionConfigured` always returns `false`).

| Order | Cost |
|---|---|
| Ask first, then pause | To commit, a tester without an open chat starts one, and that start runs the faulty step again, on every user's copy, with no alert. Rejected |
| End the pause for a short time so that they can commit | The same fault, and a forbidden `off`. Rejected |
| **Pause, ask at once, drain, deploy** | Testers without an open chat can lose unsaved changes. Every release does that today while the carry setting is absent; here the owner knows N first. **Chosen** |

Changes to the CPO's text (the CPO may reword, not reorder):
1. **Step 1, last lines, replace "A Concierge chat that is already open goes on":** "A Concierge chat goes on only while it is in use: it closes about 10 to 15 minutes after the last message, or 30 seconds after the user closes the page. So ask the active testers at once, in the same minutes, to keep the page open and have their changes committed there."
2. **Step 3, first bullet** becomes the follow-up: who answered, what they would lose, and N. No answer counts as a loss.
3. **Step 3, merging is the deploy.** Prepare the revert and let its checks pass during the pause, but merge it last, after the RF2 pair reads `agent_sessions_live=0` on both hosts (a commit in a Concierge chat is sent to the store just after the chat closes, so one single 0 row is too early; a failed save marks the copy `backup-pending`, and the deploy keeps it) and after the owner's typed words. Until then hold every other merge that starts a release (RF8).
4. **Step 2 stays before the deploy.** If the affected user has no open chat, their branch log cannot be read during the pause and the deploy removes it: tell them, and count them in N.

**Read, not run:** `soleur-go-runner.ts` `DEFAULT_IDLE_REAP_MS` (10 min), `cc-dispatcher.ts` `CC_IDLE_REAPER_INTERVAL_MS` (5 min) and `replicateAndReleaseCcWorktreeLease`, `ws-handler.ts` `DISCONNECT_GRACE_MS` (30 s), runbook RF2, RF6 to RF8. **Flip:** once `WORKTREE_CARRY_UNSAVED=true`, step 3's asking and the N rule for testers go back to the CTO.
