---
title: CTO ruling on the open technical points of #15006 (Q1 to Q8)
date: 2026-12-31
type: ruling
issue: 15006
---

# CTO ruling, #15006 (Q1 to Q8)

By the CTO agent, 2026-12-31, for PR #15091. Written down by the lead. It amends C1 to C7 of
`knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/cto-ruling-pr-1b-2-review.md`; where they differ, this file wins.

**Q1. An undo of saved work: open an issue, do not build it here.**
- The store cannot simply be moved back. In `prePushStoreCheck` (`server/git-data-replication.ts`), a store tip that is an ancestor of the local head goes straight to a push, so the other
  host's copy pushes the undone commit back. Reproduced in a test.
- A design that holds: the undone tip goes on a rescue head, together with a ref `undone/<seconds>/<branch>`, in the atomic step 1. The store head then moves back. The other host's push and
  session start skip or step back if their branch last moved before that time.
- Measured size of a throwaway version: server +76/-7 in 3 files, tests +94 in 2 files (`undo-prototype-server.patch`, `undo-prototype-test.patch` here). `Fix-Size: 177 lines / 5 files`.
- Not here, because it moves the user's durable copy backwards and needs its own review. Waiting loses no commits; undone work can reappear.
- In this PR: when C1 finds an undo, one info event with op `undo_kept`, which measures the need. It carries `user_id_hash`; no other info event does.
- Tests: one `undo_kept` event, no card.

**Q2. `copy_behind` has a closed cause: `local_change | filter_config | undo_unknown`, sent as a tag.** Exit 1 alone does not prove a local change. `local_change` only for:
- stderr with `would be overwritten by merge` or `would lose untracked files in them` (locale pinned);
- C1's uncommitted deletion;
- an unfinished merge (`MERGE_HEAD`, or unmerged index entries; git exits 128 for the first).

Any other failure is `copy_update_failed`. This replaces C7's exit rule. Check that the tip object exists before the merge.
Tests: each message, on 2.47.3 too; an absent tip; an unfinished merge.

**Q3. Lock files.** If `.git/index.lock`, `.git/HEAD.lock` or the branch's `.lock` exists directly before the merge, poll for up to 2 s, because a running agent holds `index.lock` briefly. Then
refuse as `copy_update_failed`. Never remove a lock. `forwarded` needs HEAD still on the branch and `refs/heads/<b>` equal to the tip. Add `--no-squash --commit`: with
`branch.<b>.mergeoptions=--squash` git exits 0 and does not move the branch.
Tests: each lock; a lock released within 2 s; `mergeoptions=--squash`; a branch lock that appears after the check gives `copy_update_failed`.

**Q4. The deepen fetches named branches only.** Candidates: the current branch, the target of `origin/HEAD`, then other existing `refs/remotes/origin/*` names; checked, at most 20. First
`ls-remote --heads <address> <names>`, then fetch only what it lists: one missing name fails the whole fetch. An empty list is a failed deepen. C2's guards run before the `ls-remote`,
because it carries the token too. Both calls count in the 45 s. `--no-auto-maintenance` on both new fetches: a plain fetch starts `git maintenance run --auto`, which can expire the reflog that C1 reads.
Tests: a branch gone from GitHub; a branch that exists only here; no maintenance child.

**Q5. The agent text reads the last outcome from C4's `globalThis` map,** only while `overlay-pending` exists. No new marker file. An entry is bound to the copy's `.git` inode and birth time;
missing or different means it is ignored. Without an entry: the text for the other causes.
Tests: a new clone at the same path; an empty map; an entry without the marker.

**Q6. Residuals.**
- (a) Accepted: reflog entries expire, so a copy that is behind after a long pause can stay `copy_behind`. The runbook names the next deploy: it starts an empty generation, so the next session
  clones afresh. If the copy is kept for unsaved work, the user commits it; the next save puts the store's tip on a rescue branch. Never edit the reflog.
- (b) Refused as a silent case: a branch that was deleted and made again at an older commit. If the branch log's oldest entry does not start with `clone:` and HEAD's log holds the tip or a commit
  of `head..tip`: no merge, `copy_behind`, `undo_unknown`. The cost is an occasional card for work that was made here and merged elsewhere.
- (c) Accepted: 45 s plus up to 120 s merge with the lock held. Do not shorten the merge limit: a killed merge leaves half-written files. If p95 of the recorded duration passes 10 s, redesign the wait.

Tests: a branch deleted and made again; a normal new branch still fast-forwards.

**Q7. The `forwarded` line is `infoSilentFallback(null, …)`:** the log shipper drops lines below WARN, so a plain info line never leaves the host. Feature `store-catch-up`, op `forwarded`, tags `host`
(from `resolveHostId()`, `unresolved` if it throws) and `deepened` (`yes|no`), extra `duration_ms`. No user, workspace, branch or commit id.
Tests: the exact key set; a throwing host lookup does not change the outcome; no alert rule matches.

**Q8. For `local_change`, share only runs that overlap.** Every other outcome keeps the 60 s. A retry costs one bounded fetch. A repeat alert for the same copy and cause within 60 s is suppressed.
Both agent texts follow the existing heading, "This session started without the user's latest saved project history." and the quote of the card. Word for word:

*Local change:*
> When this copy was last checked, an unsaved local change was in the way of newer saved work. The saved work was not loaded and nothing was changed. If the user asks, say so and name the files that have an unsaved change or an unfinished merge and also differ between `HEAD` and `refs/remotes/git-data/<current branch>`. Include deleted, untracked and git-ignored files. Only look: do not commit, stash, reset, move or delete them unless the user says so. Committing them does not load the saved work. Before anything is discarded, offer to keep a copy under another name, and say that discarding cannot be undone. Once the user has dealt with the files, tell them to start a new chat, which tries the load again. Do not load or merge the saved work yourself. Files the user saved recently may be missing; do not recreate or restore them without asking the user first. Do not tell the user that their work is saved or backed up, and do not say where their changes are kept.

*Other causes:*
> If you mention it, say only what the notice says. If the user asks whether an unsaved change is in the way, say that we know of none and that they should wait for us. Do not guess from edited files in the workspace. Files the user saved recently may be missing; do not recreate or restore them without asking the user first. Do not tell the user that their work is saved or backed up, and do not say where their changes are kept. Do not speculate about the cause or suggest fixes.

Tests: the CPO's end-to-end case, with the new chat inside 60 s; each cause gets its text; neither text contradicts the card.

## The issue for Q1

Title: `Undone saved work comes back in a fresh copy or on the other web host`. Body: `undo-issue-body.md` here.

## Checked by the lead afterwards

On git 2.47.3 (`debian:trixie-slim`, the version of the app's image) and 2.56.1, 2026-12-31: every stderr text and exit code above; `ls-remote --heads` with a missing name exits 0; with
`--no-auto-maintenance` no `maintenance run` child starts, without it one does. Not checked: the undo design against the real store host's push checks.

---

# Second ruling, 2026-12-31: findings of the plan review (R1 to R21)

By the CTO agent, on findings of four review agents (flow, architecture, simplicity, CLO). Written down by the lead. Where they differ, R1 to R21 win over C1 to C7 and Q1 to Q8. The final wording of
the texts in R14 and R15 is the CPO's, in `cpo-ruling.md`, second ruling. It also adds condition 4b to R3.

**R1. Accept.** For "neither", read the branch's reflog before the deepen. If it holds the tip, the outcome is `undone`. One hit is proof, so completeness does not matter here. Send `undo_kept` only when HEAD is an ancestor of the tip.
- Test: amend a saved commit, then a new chat: no deepen, card, alert or event.

**R2. Accept with change.** `undone` clears the marker under C5's two conditions, not counting the current branch. Another branch whose own reflog holds its stored tip does not count as behind either.
- `plan.behind` in the session-end check stays. It never writes the marker, and the next start clears it.
- Test: outage marker, undo, new chat: no card. The same with the undo on another branch.

**R3. First half: accept. Second half: refuse.**
- Skip `syncPull` for the three outcomes.
- Keep `syncPush`'s auto-commit. Without it, this session's `knowledge-base/` work stays uncommitted, and a deploy deletes a copy that has no `backup-pending`.
- The cost: after the first leader turn, a `knowledge-base/` file in the way is committed and the copy has diverged. Nothing is lost, because the save puts the store's tip on a rescue branch. The way out is then R14.
- Test: a `knowledge-base/` edit and a deletion in the way: neither is committed at start; after the turn both histories are in the store.

**R4. Accept with change.** Permission lock first, then the git lock, with a 15 s wait. A timeout is `copy_update_failed`.
- Move the git lock's map to `globalThis` in this PR, as the permission lock does. The push webhook and the KB routes sync from the Next bundle, so today's lock does not exclude them.
- `session-sync.ts` and `workspace-sync.ts` do not take the permission lock directly, so I see no reverse order.
- Test: a sibling holds the lock with edits parked: no merge. Two module instances share one lock.

**R5. Accept, with a longer list.** Refuse as `local_change` on `MERGE_HEAD`, `MERGE_AUTOSTASH`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `rebase-apply`, `rebase-merge` or unmerged entries.
- I measured that a merge goes through with `REVERT_HEAD` present, and exits 128 with `CHERRY_PICK_HEAD`.
- Keep this list local; `MERGE_STATE_FILES` has other users.
- Call `pinInterruptedAutostash`, because the skipped `syncPull` no longer does.
- Test: each entry; the parked edits stay reachable.

**R6. Accept with change.** `lstat` each path of `diff-tree -r -z --no-renames --name-only --diff-filter=MT HEAD <tip>`. If the tip deletes the file too, the user's deletion agrees with it.
- An absent path is allowed only if `ls-files -t` shows `S` **and** `core.sparseCheckout` is true.
- Measured: with the `S` bit alone the file came back; in a real sparse checkout it did not.
- `ENOENT` and `ENOTDIR` mean absent. Any other error is `copy_update_failed`.
- Test: `ignoreStat`, assume-unchanged, the `S` bit alone, a real sparse copy, a deletion on both sides.

**R7. Accept.** Test: `log.showSignature=true` with a planted `gpg.program`, and a planted clean filter: neither runs.

**R8. Accept with change.** Before the fetch, delete any symref under `refs/remotes/git-data/` with `symbolic-ref --delete`. That namespace is ours, and refusing would leave the card for good. If the delete fails: `copy_update_failed`. For the deepen, drop that name from the candidates.
- Test: a symref to `refs/heads/main`: the branch does not move, and the copy is then brought up to date.

**R9. Accept.** Make it an option of `hostGitInvocation`, not a new permitted variable name. Test: a promisor remote in the config gets no request and no token.

**R10. Accept with change.** Before every marker write, in the same tick, require: no new tombstone, not being reaped or provisioned, and the same `.git` identity as at the start. The identity check covers a disconnect, which leaves no tombstone.
- No code change for the merge itself. The reap reports a tree it could not remove, and checks for a re-created one after 250 ms.
- Measured: a fetch whose copy disappeared before the pack arrived did not re-create the path. I did not measure the merge.
- Test (CLO): real git, erasure during a slowed merge: no project file 1 s after both end, or the erasure fails. If it goes red, abort the child when the reap starts.

**R11. Accept.** Test: lease refused, then a retry inside 60 s fetches again.

**R12. Accept.** Test: one row per rule.

**R13. Accept only the map.** After a killed merge, that copy stays `copy_update_failed` until a comparison says `current` or `undone`, or the copy is replaced. Refuse the file comparison: it misses a half-written file, and mislabels a user's identical file.
- Record two residuals in the ADR: a process restart forgets the kill, and `syncPush` may commit half-written `knowledge-base/` files.
- Test: killed merge, then a new chat: never `local_change`.

**R14. Accept.** If a local rescue branch's sha equals the tip: marker set, no deepen, no alert (setting it aside already alerted). When the marker and a rescue branch both exist, put this between the two texts:

> One exception to the instructions above: if the user asks about missing work or what they can do, follow the next instructions for the branches they name. That is the only merge you may do, and only after the user agrees.

- Test: two new chats give no second alert; the text appears only when both exist.

**R15. Accept.** Record the hidden undo in the ADR. Full local-change text, replacing Q8's:

> When this copy was last checked, an unsaved local change was in the way of newer saved work. The saved work was not loaded and nothing was changed. If the user asks, say so and name the files that have an unsaved change and also differ between `HEAD` and `refs/remotes/git-data/<current branch>`. Include deleted, untracked and git-ignored files. Also name an unfinished merge, cherry-pick, revert or patch series. If that ref is missing, say that you cannot tell which files are in the way. In a shared workspace the change may be a teammate's: say so, and ask before anything is discarded. Only look: do not commit, stash, reset, move or delete them unless the user says so. Committing them does not load the saved work. Before anything is discarded, offer to keep a copy under another name, and say that discarding cannot be undone. Once the user has dealt with the files, tell them to start a new chat, which tries the load again. Do not load or merge the saved work yourself. Files the user saved recently may be missing; do not recreate or restore them without asking the user first. Do not tell the user that their work is saved or backed up, and do not say where their changes are kept.

**R16. Accept.** Reasons: `rescue_branch | other_branch_behind`. No ids. Test: each reason once; none when the marker clears.

**R17. Accept.** The op and feature stay, so the alert rule still matches. Test: three fingerprints; a store reason has none.

**R18. Fetch and deepen before the permission lock.** Otherwise one unreachable store blocks everyone's turns in that workspace for up to 45 s. `git-data-replication.ts` avoids this lock for the same reason. Three rules make it safe:
1. Run the network phase in a per-copy queue on the shared state, and capture the 40-hex tip inside it. Otherwise one member's fetch could hand another member the wrong tip.
2. Under the locks, repeat the R10 checks, then re-read branch and HEAD and compare again with the captured tip. If the branch changed: not compared.
3. No network under either lock. If the histories no longer compare: `copy_diverged`, and do not store the pair.

The wait behind a clone or a merge stays unbounded, as today; record it in the ADR.
- Test: the lock is free during a hanging fetch; two members starting together each get their own tip; a commit made between the phases is respected.

**R19. Accept.** Test: no breadcrumb or user on either event; a second start sends no second `undo_kept`.

**R20. Accept.** Test: failed deepen, then a new run after 60 s deepens again.

**R21. Cut `deepened`.** Nothing reads it; the p95 rule needs only `duration_ms`.

## What the lead measured for this (git 2.56.1 and 2.47.3)

- With `core.ignoreStat=true`, `diff-files --diff-filter=D` prints nothing for a deleted file, and the merge brings it back with exit 0.
- With a leftover `.git/MERGE_AUTOSTASH`, `merge --ff-only --no-autostash` exits 0, writes conflict markers into the user's file and adds a stash entry.
- With `refs/remotes/git-data/<b>` as a symbolic ref, the fetch changes nothing, prints nothing and exits 0 (2.56.1 only).
- An amended commit's old id stays in the branch's reflog.

---

# Third ruling, 2026-12-31: security review and second architecture review (S1 to S16)

By the CTO agent. Written down by the lead. Where they differ, S1 to S16 and "What to cut" win over everything above: **the event `undo_kept` and the 60 s suppression of repeat alerts are gone.**

**S1. Accept (a), (c) and (d); refuse (b). This PR.**
- Add an option to `gitWithInstallationAuth` that passes `repositories` and `expectRepository`, taken from the workspace row. Refuse it for `push`. Use it for both the `ls-remote` and the deepen, and repeat the guards directly before the deepen.
- **Reason:** what can still leak is a one-hour read token for the repository this copy is already a clone of. With that, (b) protects nothing more.
- **Not `fetchIntoIsolated`:** the merge needs the older commits and the new shallow boundary in the copy itself, so a second transfer would follow. An askpass host check still leaves TLS and proxy settings open.
- **P4 becomes:** "The copy's config can never obtain a token for another repository, or one that can write."
- **Test:** the mint request names one repository and `contents: read`; a reply for another repository fails the deepen; a config swapped after the guard sees only that token.

**S2. Refuse the note; fix it here.** The effect is not small.
- **The risk:** the refspec names the user, but the repository path names the workspace. A teammate who wins the race in a shared workspace can have the caller's own work from another workspace fetched into the shared copy. The ids are not secret: `FETCH_HEAD` shows the URL and ref names. This PR adds an unattended fetch to every session start.
- **Rule:** in `gitWithPrivateKeyAuth`, take the one `ssh://git@…` URL from the arguments and end `GIT_SSH_COMMAND` with `git@<host> "<git-upload-pack|git-receive-pack> '<path>'" #`. The `#` drops whatever git appends. No such URL, or more than one: throw. No caller changes.
- **Measured:** with a rewritten URL in the config, today's form went to the other host and path. The fixed form reached the right repository for fetch, `ls-remote` and push with options.
- **Test:** those three verbs against a fake `ssh`, with `insteadOf` set; and one run through the real transport wrapper's dry-run.

**S3. Accept with change. This PR.** Read the branch before the fetch. Detached or unborn: `not_compared`, with no fetch at all. If `symbolic-ref -q refs/remotes/git-data/<b>` answers, delete it, then fetch once. No second fetch, and do not refuse `refStorage`.
- **Reason:** this covers a dangling symref too. One planted during the fetch only hides a card in the planter's own copy.
- **Test:** a dangling and a live symref; a detached copy makes no network call.

**S4. Accept. This PR.** One async helper for the new calls; old callers unchanged. A timeout counts as refused. **Test:** an include to a FIFO does not block a timer.

**S5. This PR.**
- **(a) Accept.** The 20 s start once both locks are held.
- **(b) Accept.** If the budget ends in the queue: marker, alert, `copy_update_failed`. The saved work was not loaded, so the card is true, and silence would hide old files.
- **(c) Accept with change.** After a killed merge, try no tip in that copy, not only the same one. Another tip would meet our half-written files and blame the user. R13's exits stay.
- **Test:** one each; for (c), with a newer tip.

**S6. Accept. This PR.** Same helper, one more pattern: `hook.*.command`. Cause `filter_config`. **Reason:** it is one line, and the image's git will be updated some day. **Test:** the refusal, whatever the git version.

**S7. Accept with change. This PR.** Pin `-c branch.<b>.mergeoptions=` instead of adding two flags. Keep `--no-squash --commit` for a branch name with `=` in it.
- **Measured:** with `--squash --verify-signatures --no-commit` in the config, the merge moved the branch correctly.
- **Test:** that config.

**S8. Accept. This PR.** A path counts as present only if every parent is a real directory. **Test:** a parent replaced by a link to a folder that has the file.

**S9. Accept. This PR.** **Test:** `local_change` and `filter_config` have different fingerprints.

**S10. Accept, and confirmed:** only a copy that is behind takes the two locks. Every other outcome writes nothing to the copy, only the marker, which has its own checks. **Test:** one row per outcome; an up-to-date copy is not delayed by a busy git lock.

**S11. Refuse the extra pin; the rest is acceptable.**
- `syncPush` pins the parked edits at the end of the same turn. Keep R5's call, because the Concierge path has no `syncPush`.
- In the skip branch, call `pruneDeletedKbSemanticDocs` once, best-effort. A stopped turn may never reach `syncPush`. The CLO should confirm this is enough.
- The "installation not bound" refusal then comes at the end of the turn instead of the start. That is acceptable.
- **Test:** a skipped pull still prunes.

**S12. Accept. This PR,** including the two session-end fetches in `git-data-replication.ts`. It is one flag each, too small for an issue of its own. **Test:** `FETCH_HEAD` is unchanged after each.

**S13. Accept. This PR.** One retry after 1 s, inside the budget, only when stderr names the shallow file or a ref lock. **Test:** each, and no retry for any other failure.

**S14. Accept and record.** The upload, file and diagram routes already treat `held` as success. "Sync now" reports every hold as a failure today, and pressing it again works. A better message needs new text, which is not this PR.

**S15. Accept. This PR.** An option passed through both functions.

**S16. Both texts are technically correct.** Two notes, neither needs a change:
- A rebase detaches HEAD, so it never leads to this text by itself. Naming it does no harm.
- 4b matches the code: the save that creates the rescue keeps the card, and the next clean one clears it.

### What to cut

1. **The `undo_kept` event** (Q1, R1, R19), with its `user_id_hash`, its once-per-version memory and its later removal. It carries state and a legal condition only to decide on one issue. In the issue, replace the build condition with: "Build it when a user reports undone work that came back." The outcome `undone` stays.
2. **The 60 s suppression of repeat alerts** (Q8, R12), with its stored time. The Sentry rule already mails at most once in 180 minutes per group. R14's "no alert" stays, because that case lasts longer.
3. **Already refused above:** the isolated `ls-remote` (S1b), the second fetch (S3) and the extra pin (S11).

Keep everything else. The two locks, the disk check for deletions, the tip captured in the queue and the checks before a marker write each prevent lost work, a false card or a leak between users.

## What the lead measured for this (git 2.56.1)

- Without `--no-write-fetch-head`, every branch fetched by an explicit refspec is marked for merge in `FETCH_HEAD`; with it, the file does not change.
- `for-each-ref` does not list a symbolic ref to a branch that does not exist. A fetch onto it does nothing, exits 0 and creates no branch.
- `mergeoptions=--verify-signatures` in the copy's config makes the merge fail.
