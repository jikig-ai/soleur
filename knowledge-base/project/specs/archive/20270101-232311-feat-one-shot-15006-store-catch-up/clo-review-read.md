---
title: CLO read of the register text after the 16-seat review of PR #15091
date: 2027-01-01
type: ruling
issue: 15006
---

# CLO review read, #15006

By the CLO agent. **Approved with the edits below, under the conditions in section 5.** I read the code at `ce51dd61c1`, which does not have the fixes yet, so the new text rests on `cto-ruling-review.md` and `cpo-ruling-review.md`. Internal draft review, not legal advice.

`OLD:` is the text to replace and `NEW:` is its replacement, each on one line, without the label. Each old text occurs once in its file. No other text changes.

## 1. Register, PA-2, amendment of 2027-01-01
```text
E1 (V5).
OLD: Before this change only a fresh clone did so.
NEW: Before this change only a fresh clone did so. In a chat with a department leader each turn is such a start, and normally makes one membership check and one fetch.
E2 (V1, SE6).
OLD: if the fast-forward would change an edited, staged, untracked or git-ignored file, or bring back a file whose deletion was not committed.
NEW: if the fast-forward would change a file that is edited (also only in its file mode), staged, untracked or git-ignored, bring back a file whose deletion was not committed, or replace or remove a nested git repository whose folder is not empty.
E3 (V4).
OLD: if the copy's git configuration defines a filter program or a hook or cannot be read in time, or if the branch's log is incomplete, or if that log or the log of HEAD shows that commits it would bring back had already been in this copy.
NEW: if the copy's git configuration defines a filter program or a hook, rewrites an address or cannot be read in time, or if the branch's log is incomplete, or if that log or the log of HEAD shows that commits it would bring back had already been in this copy. The configuration is also read before the fetch: if it then defines a hook, rewrites an address or cannot be read, nothing is fetched.
E4 (V2, UI6, SE5). The third limit is new: without it, E2's sentence on deleted files is too absolute for a sparse copy.
OLD: Two limits: a change that another session makes in the same copy while the fast-forward runs is not protected, and a fast-forward that is stopped partway, or cannot move the branch at its end, can leave files in the saved version or half-written. The notice and the alert then follow;
NEW: Three limits: a change that another session makes in the same copy during or after the fast-forward is not protected by this step; in a sparse copy, a deleted file that git has marked as left out can come back; and a fast-forward that is stopped or fails partway, or cannot move the branch at its end, can leave files in the saved version or half-written. After such a stop or failure the notice and the alert follow;
E5 (L2).
OLD: and removes entries of deleted `knowledge-base/` files from the search index as that pull would have done.
NEW: and removes entries of deleted `knowledge-base/` files from the search index as that pull would have done. Files that were deleted only in the newer saved work, or only on GitHub, stay in the copy and in the search index until that work is loaded into the copy or the copy is deleted.
E6 (L3).
OLD: with the workspace's existing GitHub installation and a token that can only read this one repository.
NEW: with the GitHub installation that a clone of this workspace would use (the one stored for the workspace, or the repository owner's if the user is entitled to it) and a token that can only read this one repository.
E7 (V4). The address and hook check now refuses before the versions are compared, so "the copy was behind" is no longer always true.
OLD: and, where the copy was behind and the step refused, `cause` (PA-8).
NEW: and, where the step refused for one of three reasons, `cause` (PA-8).
E8 (L1). Your sentence, in the words that the amendment uses already. The marker is still set.
OLD: No alert is sent if a `soleur-store-tip-*` branch in the copy already holds the saved version, because setting it aside was reported.
NEW: If the step cannot show that one version contains the other, and a `soleur-store-tip-*` branch in the copy already holds the saved version, the marker is set but no alert is sent, because setting it aside was reported.
E9 (V8).
OLD: A refused or failed membership check, or a host-key fault, is reported as before instead, with the keyed user and workspace hashes those reports can hold (PA-8).
NEW: If the membership check gives no answer, nothing is fetched, the marker is set and this alert is sent with `reason` `other`, beside the report that the check makes as before; a fresh clone, which until now kept the marker without this alert, does the same. If the check confirms that the user is not a member or no longer exists, nothing is fetched, no alert is sent from here and no new marker is left: a fresh clone removes the one that it set before the check. The check reports or logs that refusal as before. A host-key fault sets the marker and is reported as before instead of by this alert. Those reports can hold the keyed user and workspace hashes (PA-8).
E10 (CPO text 1a).
OLD: the agent in the chat is told by a fixed text whether an unsaved local change was in the way or not, and in a shared workspace that the change may be a teammate's;
NEW: the agent in the chat is told by a fixed text whether something in the copy was in the way or not (an unsaved local change, a nested git repository or an unfinished git operation), and in a shared workspace that the change may be a teammate's;
E11 (V2, AN3).
OLD: the last outcome with its time and cause, the creation time and inode number of the copy's git folder, and the commit ids of the last two versions that could not be compared; and per workspace id, that a fast-forward was stopped partway in this copy.
NEW: the last outcome with its time and cause (a start with nothing to compare does not replace it), the creation time and inode number of the copy's git folder, and the commit ids of the last two versions that could not be compared; and per copy, named by that creation time and inode number, the commit id of the saved version if a fast-forward to it was stopped or failed partway.
E12 (V6).
OLD: has found that the user took the saved version back, or has loaded it, unless a `soleur-store-tip-*` branch is present or another branch of the copy is behind its saved version and its log does not show that this version was taken back.
NEW: has found that the saved version was taken back in this copy, or has loaded it, unless a `soleur-store-tip-*` branch is present in this copy, or another branch of the copy is behind its saved version or has diverged from it and its log does not show that this version had already been in this copy. A `soleur-store-tip-*` branch that exists only in the store does not keep the marker.
E13 (V8).
OLD: can write that marker after its user was removed or deleted. The residual and its cure (#14711) are unchanged.
NEW: can write that marker after its user was removed or deleted, if the removal comes after the membership check or the check gives no answer. The same change narrows that exception for a fresh clone, see the marker there. What remains, and its cure (#14711), are unchanged.
E14 (V3).
OLD: work that a user took back stays in the store and can return in a fresh copy or on the other web host (#15102).
NEW: work that a user took back stays in the store and can return in a fresh copy or on the other web host, and also in the same copy, without a notice, once git has deleted the log entries of the undo (after 30 days) (#15102).
E15 (follows E2 and E4).
OLD: it overwrites a local file outside the two limits above;
NEW: it overwrites, deletes or brings back a local file outside the three limits above;
```

## 2. Register, the other unmerged text of this PR
```text
E16, 2026-12-11 amendment, marker in part (f) (V8).
OLD: a session start in an existing copy also removes it, under the conditions in part (f) of the 2027-01-01 amendment.]**
NEW: a session start in an existing copy also removes it, under the conditions in part (f) of the 2027-01-01 amendment, and a fresh clone also removes it if the membership check confirms that the user is not a member or no longer exists.]**
E17, Exception 3, marker (V8). The older sentence before it stays.
OLD: as to "still cloning": a session start in an existing copy can do the same while it loads saved work.]**
NEW: as to "still cloning" and as to when the marker is left: a session start in an existing copy can do the same while it loads saved work, if the removal comes after the membership check. A session start that is still cloning now removes the marker when that check confirms that the user is not a member or no longer exists. In both cases a marker can still be left if the check gives no answer, and by a clone also if the server process ends before the check has answered.]**
E18, PA-8 (c) (V8, OB6). OB6 adds a WARN line that the present list does not cover.
OLD: and `git-data-unavailable` can carry `cause`. Fields and limits: PA-2 amendment of 2027-01-01.
NEW: and `git-data-unavailable` can carry `cause` and is also sent, with the same fields, when the membership check at a session start gives no answer. Fields and limits: PA-2 amendment of 2027-01-01.
OLD: A step that fails, and a notice that stays, write a WARN line to Better Stack
NEW: A step that fails, a notice that stays, and a start with nothing to compare write a WARN line to Better Stack
```

## 3. Addendum 12
**E19.** `Two reads by the CLO agent.` becomes `Three reads by the CLO agent.`
**E20.** `They are in, word for word.` becomes `They went in word for word. The review read below then changed parts of that text.`
**E21.** Add directly before the last line ("This is an internal sign-off of a draft, not legal advice."):
```text
### Review read, 2027-01-01, after the code review

The full text is `clo-review-read.md` in the spec folder of #15006. Where it differs from the final read above, it wins. **Approved with changes E1 to E18**, on the CTO's ruling
`cto-ruling-review.md` (V1 to V12), before the fixes were written. The lead compares the text with the final code; a difference comes back to the CLO.

- **Corrected, because the text was not exact:** no alert is sent for a rescue branch only when neither version could be shown to contain the other (L1). Files deleted only
  in the newer saved work, or only on GitHub, stay on the disk and in the index until that work is loaded or the copy is deleted (L2; the final read named the first half only).
  The GitHub installation is the one that a clone would use, which can be the repository owner's (L3). In a sparse copy a deleted file can come back (third limit).
- **Follows the changed code:** a nested git repository and a changed file mode are also refused. A hook or a rewritten address in the config stops the step before the fetch. An
  unanswered membership check now also sends `git-data-unavailable`. A confirmed non-member is left no marker, also by a fresh clone; this narrows Exception 3, and #14711 stays
  open for the rest. The note in memory holds, per copy, the commit id of a saved version whose fast-forward stopped or failed partway. Another branch that has diverged keeps
  the marker. An undo whose log entries git has deleted can return without a notice (#15102).
- **R3 of the first read (L4):** an erasure that starts during the merge leaves no project file, or reports a failure. The test is "the workspace is erased while the merge
  runs" in `apps/web-platform/test/store-catch-up-leader-turn-real-git.test.ts`. It also checks that no `overlay-pending` marker is left. R3 is met while this test passes.
- **Published documents and DPIA:** still no edit and no DPIA. A check and a fetch per leader turn add no category of data, recipient, purpose or retention.
```

## 4. Item 6: V5, V8 and the published pages

I searched the three canonical documents by term and read the matching passages, not every line. **No edit.**

| Sentence | Result |
|---|---|
| DPD 5.3(a), GDPR Policy 5.3: status files show "whether a member's latest saved work could not be loaded into it" | True. V8 only means fewer such files for people who are not members |
| Privacy Policy 4.7 and 7, GDPR Policy 3.7 and 8.4, DPD 2.3(ak): deleting a note purges its index rows "on workspace sync for as long as the application uses the working copy" | True, and the tightest fit. The purge runs also when the pull is left out. A note deleted only elsewhere goes when its deletion reaches this copy, which the notice can delay. If copies live longer (`WORKTREE_CARRY_UNSAVED=true`), look at this sentence again |
| Privacy Policy 5.10, DPD 2.3(m): Sentry reports with pseudonymous identifiers | True for the alert on an unanswered check; no new field |
| Privacy Policy 4.7, GDPR Policy "Security telemetry and the Article 15 bundle", DPD 5.3(a): token mint records (`mint_rate_window`) | No sentence says how often. By code reading the membership check reuses a cached token (`getFreshTenantClient`), so V5 does not mean one mint per turn |
| How often we check membership or fetch saved work | No published sentence says it. In the register only E1 is needed |
| V5 rule 2 | It reads the existing lease row and stores nothing: no edit |

## 5. Conditions for the merge

1. E1 to E21 are in, word for word, and the older dated text is unchanged.
2. V1, V2, V3, V4, V6, V8, SE6, AN3 and OB6 are in the code as ruled, with their red tests. The lead compares these with the final commit: nothing is fetched after a hook or address refusal; one `git-data-unavailable` per unanswered check, in an existing copy and in a fresh clone; a confirmed non-member is left no new marker in both; the OB6 line has no id, path or branch name. If one ships differently, its edit comes back to me.
3. The test for R3 passes on the final commit, unchanged in what it asserts.
4. The agent texts stay fixed texts. `<current branch>` in the CPO's 1b is a literal placeholder that the server does not fill in.

**Not verified:** the fixes, because they are not written yet; I ran no test and no git experiment. The sparse-copy limit, the 30 days and the three nested-repository cases come from the CTO's ruling.

## 6. Fix round 1 (2027-01-01)

By the CLO agent, on head `724e141b4e`, for LF1 and LF2 of the legal-compliance-auditor seat. **Both findings are right; the register changes, the code does not.** I read `fetchAndCompare`, `fetchSavedWork`, `finish`, `notCompared`, `clearCard` and `warn` in `store-catch-up.ts`, `authorizedStoreAccess` in `git-data-client.ts`, `gitErrorFacts`, and the clone path in `ensure-workspace-repo.ts`. Same format as above. Apply E22 to E26 always, E27 to E29 only under the condition given there.

**LF1.** True. A refused config, a wait for another fetch that takes too long, or a git read that fails ends the step before `authorizedStoreAccess`, and `finish` then writes the marker. A fresh clone is different: nothing in it can stop between its marker and the check except the end of the process, which the text already names.

```text
E22, PA-2, amendment of 2027-01-01, part (f) (changes E13).
OLD: if the removal comes after the membership check or the check gives no answer. The same change narrows that exception
NEW: if the removal comes after the membership check, if the check gives no answer, or if the step stops before that check, for example because it refuses the copy's git configuration, waits too long for another fetch in the same copy, or gets no answer from git. The same change narrows that exception
E23, Exception 3, marker (changes E17).
OLD: In both cases a marker can still be left if the check gives no answer, and by a clone also if the server process ends before the check has answered.]**
NEW: In both cases a marker can still be left if the check gives no answer; by a start in an existing copy also if the step stops before that check; and by a clone also if the server process ends before the check has answered.]**
```

**LF2.** True on both points. The new text is true with and without the change in E27 and E28.

```text
E24, PA-8 (c) (changes E18).
OLD: A step that fails, a notice that stays, and a start with nothing to compare write a WARN line to Better Stack with a fixed text, the step's name or a fixed reason, and git's error class, exit code or signal; it holds no user or workspace id,
NEW: A WARN line goes to Better Stack if a step fails, if the copy is not on a branch or has no commit, or if an earlier notice stays because other saved work is not loaded or the current branch has no saved version. It has a fixed text, the step's name or a fixed reason, and for a failure the error's class and its exit code, system error code (such as `ENOENT`) or signal; it holds no user or workspace id,
```

**Found while checking: seat finding E1 (P1, staged files deleted without a notice).** At `724e141b4e` the register says that the step refuses if it would change a staged file, and by that seat's run this is not so. The register must not be merged with that gap. The fix makes the sentence true; E25 also names the removal. I did not run it.

```text
E25, PA-2, amendment of 2027-01-01, part (c) (changes E2).
OLD: if the fast-forward would change a file that is edited (also only in its file mode), staged, untracked or git-ignored,
NEW: if the fast-forward would change or remove a file that is edited (also only in its file mode), staged, untracked or git-ignored,
```

**Audit file, addendum 12.** The record of this round. E26 goes in with E22 to E25.

```text
E26, directly after the bullet "Published documents and DPIA" of the review read (the old text is the end of that bullet).
OLD: A check and a fetch per leader turn add no category of data, recipient, purpose or retention.
NEW: A check and a fetch per leader turn add no category of data, recipient, purpose or retention.
- **Fix round 1 (section 6 of `clo-review-read.md`):** the step can also leave a marker after a removal if it stops before the membership check (LF1). The WARN lines are named
  case by case, with the system error code (LF2). The register now also says that the step refuses if it would remove a staged file; this rests on the fix of seat finding E1 in the same PR.
```

**If the CTO agrees that a start on a branch that was never saved may remove the marker.** One wording for both cases would have to be vague about when a marker goes, so there are two variants.

- **Variant A, the change does not ship:** no edit. The present text is true.
- **Variant B, the change ships:** apply E27, E28 and E29.

```text
E27, PA-2, amendment of 2027-01-01, part (c).
OLD: is also left alone, without a new notice or an alert; an earlier notice stays.
NEW: is also left alone, without a new notice or an alert; an earlier notice stays, except that a start on a branch without a saved version can remove it as part (f) says.
E28, same amendment, part (f) (changes E12).
OLD: has found that the saved version was taken back in this copy, or has loaded it, unless a
NEW: has found that the saved version was taken back in this copy, has loaded it, or has fetched the user's saved work and found no saved version of the current branch, unless a
E29, audit file, directly after the text of E26 (apply E26 first).
OLD: this rests on the fix of seat finding E1 in the same PR.
NEW: this rests on the fix of seat finding E1 in the same PR.
  A start that fetched the saved work and found no saved version of the current branch can now remove an earlier marker, by the same check as a start that finds the copy current.
```

Variant B is approved only in this form: the fetch succeeded; the removal goes through the check in `clearCard` (rescue branch, other branches, same copy); and the outcome stays `not_compared`, so the remembered cause is not replaced. A copy without a branch or commit, a store that has no repository for the workspace yet, and a confirmed non-member remove nothing in an existing copy. Another form comes back to me.

**Conditions of section 5.**

1. Stands, now for E1 to E26, and E27 to E29 in variant B. Where a later edit changes an earlier one, the later text counts.
2. Stands for V1, V2, V3, V4, V6, V8, SE6, AN3 and OB6, to be repeated on the final commit, because this round changes the same code. Added: the fix of seat finding E1 is in, with its red tests; and in variant B the form above. If the CTO changes V2, V5 or V6 in this round, the lead compares E4, E5, E11 and E12 with the result; a difference comes back to me.
3. Changes in one word: the test for R3 passes on the final commit and asserts **at least** what it asserted at `724e141b4e`. T6 makes it stricter, which is allowed. A pass by the lead without the seat's `HOME` prefix is needed, because the seat could not run it. The sentence on R3 in E21 stays.
4. Stands.

Published documents and DPIA: no edit and no DPIA. LF1 is a rare case of a marker that is recorded already, with the same cure (#14711); LF2 adds no personal data.

**Not verified:** I ran no test and did not reproduce LF1 or seat finding E1. The fixes of this round are not written or not read by me. Internal draft review, not legal advice.

### Comparison with the code of W1 to W8 (2027-01-01)

Read in the worktree, staged on top of `724e141b4e`, with `cto-ruling-fix-round-1.md`. The old texts are those of the worktree after E22 to E29. Apply all of E30 to E35.

- **W1:** E30. The clause on nested repositories is no longer true, and the rule now covers more than them.
- **W2:** E31 and E32. After a merge that could not lock the branch, a later start can name our own files as the user's change, and that merge is not remembered. That an undo is reported before a broken merge needs no edit: both set the marker and both leave the pull out.
- **W3, W4:** no edit. The amendment says nothing about leases or about who placed a ref.
- **W5:** E27 and E28 match the code. **My E24 does not:** the WARN line for a branch without a saved version is written before the check, so also when the marker then goes. E34 corrects it.
- **E5 and E12:** no edit beyond E28.
- **Agent text:** it no longer says that nothing was in the way, only that this start found nothing and may not have been able to look. E33.

```text
E30, PA-2, amendment of 2027-01-01, part (c) (changes E2).
OLD: bring back a file whose deletion was not committed, or replace or remove a nested git repository whose folder is not empty.
NEW: bring back a file whose deletion was not committed, put a file or a link in the place of a folder that holds a file or link that the last commit does not have or a nested git repository with content, or put a file, a link or a nested git repository in the place of a folder below which a change other than a deletion is staged. If the saved work only removes a nested git repository, its folder stays in the copy with its content.
E31, same part (changes E4).
OLD: if the server process itself ended, only at a later session start, which can take these files for a change of the user's.
NEW: if the server process itself ended, only at a later session start. If the process ended, or if git could not lock the branch, a later session start can take these files for a change of the user's.
E32, same amendment, note in memory (changes E11).
OLD: the commit id of the saved version if a fast-forward to it was stopped or failed partway.
NEW: the commit id of the saved version if a fast-forward to it was stopped or failed partway, unless it failed because git could not create a lock file.
E33, same amendment, part (d)/(e) (changes E10).
OLD: is told by a fixed text whether something in the copy was in the way or not (an unsaved local change, a nested git repository or an unfinished git operation), and in a shared workspace that the change may be a teammate's;
NEW: is told by a fixed text either that something in the copy was in the way (an unsaved local change, a nested git repository or an unfinished git operation), and in a shared workspace that the change may be a teammate's, or that this start did not find an unsaved change in the way but may not have been able to look;
E34, PA-8 (c) (changes E24).
OLD: if the copy is not on a branch or has no commit, or if an earlier notice stays because other saved work is not loaded or the current branch has no saved version.
NEW: if the copy is not on a branch or has no commit, if there is an earlier notice and the current branch has no saved version, or if an earlier notice stays because other saved work is not loaded.
E35, audit file, directly after the text of E29.
OLD: can now remove an earlier marker, by the same check as a start that finds the copy current.
NEW: can now remove an earlier marker, by the same check as a start that finds the copy current.
- **Comparison with the final code of that round (E30 to E34):** the step refuses if a file or a link would take the place of a folder that holds more than the last commit has, or
  if something is staged below such a place. A nested git repository that the saved work only removes no longer stops it, and its folder stays. A fast-forward that failed because
  git could not create a lock file is not kept in the note in memory. The WARN line for a branch without a saved version is written also when the marker then goes.
```

**Before the merge.** Condition 1 now covers E1 to E35. Conditions 2 and 3 are checked on the final commit. Nothing else from me. Any later change to `store-catch-up.ts` or to the agent texts is compared with the register again.

**Checked:** in the worktree, `store-catch-up-real-git.test.ts` and `store-catch-up-leader-turn-real-git.test.ts` passed for me (165 tests, exit 0), the R3 test and the new W1, W2 and W5 tests among them. **Not verified:** git 2.47.3, which the CTO asks for, and the final commit.

## 7. Fix round 2 (2027-01-01)

By the CLO agent, on the uncommitted worktree above `f8badfc18f`, with `cto-ruling-fix-round-2.md` (X1 to X8) and item 7 of `cpo-ruling-review.md`. I read `forward`, `deletionInTheWay`, `isSparse` and `clearCard`, and the section on #15006 in ADR-358. Same format as above. Apply E36 to E41.

**The register now names the result and not the shapes.** E30 was true for one day. E36 says what the step protects; ADR-358 says how. A new shape then needs no edit here, unless something is lost outside the limits. Your points 1, 2, 3 and 5 are covered by E36. Point 4 is E37 and E38. Point 6 needs only the words "last check" in E38. Point 7 needs no edit: the register says "a fixed text" and does not quote it.

```text
E36, PA-2, amendment of 2027-01-01, part (c) (replaces E2, E25 and E30).
OLD: if the fast-forward would change or remove a file that is edited (also only in its file mode), staged, untracked or git-ignored, bring back a file whose deletion was not committed, put a file or a link in the place of a folder that holds a file or link that the last commit does not have or a nested git repository with content, or put a file, a link or a nested git repository in the place of a folder below which a change other than a deletion is staged. If the saved work only removes
NEW: if the fast-forward could overwrite, remove or hide something in the copy that is not committed, or bring back a file whose deletion was not committed. That covers edited files (also only in their file mode), staged, untracked and git-ignored files, and a nested git repository with its content. To be safe, it also refuses in some cases in which nothing would be lost. If the saved work only removes
E37, same part (changes E3).
OLD: if the copy's git configuration defines a filter program or a hook, rewrites an address or cannot be read in time,
NEW: if the copy's git configuration defines a filter program or a hook, makes the copy sparse, rewrites an address or cannot be read in time,
E38, same part (changes E4).
OLD: Three limits: a change that another session makes in the same copy during or after the fast-forward is not protected by this step; in a sparse copy, a deleted file that git has marked as left out can come back; and a fast-forward
NEW: Two limits: a change that another session makes in the same copy after the last check of this step, or during or after the fast-forward, is not protected by it; and a fast-forward
E39, same amendment, re-open triggers (changes E15).
OLD: a local file outside the three limits above;
NEW: a local file outside the limits above;
E40, audit file, directly after the bullet on E30 to E34.
OLD: The WARN line for a branch without a saved version is written also when the marker then goes.
NEW: The WARN line for a branch without a saved version is written also when the marker then goes.
- **Fix round 2 (section 7 of `clo-review-read.md`, E36 to E39):** the rule in the bullet above is replaced by a wider one, and the register now names what is protected instead of each
  case: nothing that is not committed is overwritten, removed or hidden. A sparse copy is refused, so the third limit of the review read is gone. The first limit now starts at the last check.
E41, runbook `unsaved-copies-at-a-redeploy.md`, "To get a fresh copy".
OLD: - Without the confirmation, open an issue and leave the copy.
NEW: - Without the confirmation, open an issue, without a user or workspace id, and leave the copy.
- This rule never holds up an erasure. An account deletion, a deletion request and a copy of an erased workspace keep their own deadline, and so does the 30-day review.
```

**The other texts, with the agent text of 7e.**

- **E5:** stays true. A refused copy keeps deleted files until the work is loaded or the copy is deleted, as it says.
- **E10 and E33:** stay true. 7e names the same three things: an unsaved change, a folder with a `.git` of its own, an unfinished git operation. It holds no file name, identifier or commit id, and the agent names files only if the user asks. The copies that it offers stay in the same working copy, with the same readers and retention.
- **E31, E32 and E34:** stay true.
- **The audit's comparison of E30 to E34:** its first sentence is out of date. E40 says so and leaves the dated text. The rest stays true.

**The runbook's new rule.** It touches neither the retention text nor the erasure text of the register. It adds no time: a deploy for another reason does not wait, and the register already says that a copy can stay until then. But "whatever the reason: nobody ... deploys in order to replace a copy" can be read as a stop for a deploy that completes an erasure, which has to be done within one month of the request. E41 closes that, and keeps ids out of the issue. The text is the CPO's; E41 only limits it, so the CPO is told and does not have to rule again. **E41 is a condition for the merge.**

**Conditions.** 1 covers E1 to E41; the later text counts. 2 and 3 are checked on the final commit. 2 now includes X1 to X4 and X6 with their tests, and the CTO's check in X8, because E36 is a general promise and rests on it. 7e has to be in the code word for word: in the worktree that I read it was not there yet. If the last reviewer finds a loss outside the limits, it is fixed or named as a limit, and it comes back to me. Published documents and DPIA: no edit and no DPIA.

**Checked:** both real-git suites passed for me in the worktree (187 tests, exit 0), the R3 test among them. **Not verified:** the CTO's map of states, git 2.47.3, the states that the CTO names as not in the map, and the final commit. Internal draft review, not legal advice.

## 8. After the last check (2027-01-01)

By the CLO agent, on head `20fa495e3e`, for VF1 of the verifier seat (`verifier-09d8775.md`). **The finding is right, and my E36 was too wide:** "hide" is true only for a folder that becomes a nested git repository. The register changes, the code does not, if the CTO confirms that. Same format as above. Apply E42 to E44.

```text
E42, PA-2, amendment of 2027-01-01, part (c) (changes E36).
OLD: if the fast-forward could overwrite, remove or hide something in the copy that is not committed, or bring back a file whose deletion was not committed.
NEW: if the fast-forward could overwrite or remove something in the copy that is not committed, bring back a file whose deletion was not committed, or hide a file that is not committed in a folder that becomes a nested git repository.
E43, same part, a third limit (changes E38).
OLD: Two limits: a change that another session makes in the same copy after the last check of this step, or during or after the fast-forward, is not protected by it; and a fast-forward
NEW: Three limits: a change that another session makes in the same copy after the last check of this step, or during or after the fast-forward, is not protected by it; the saved work can bring rules on what git ignores (`.gitignore`, `.gitmodules`), and a file or an edit that is not committed and that such a rule covers stays in the copy, but git no longer lists it, later saves leave it out, and it can be deleted with the copy at a redeploy without a notice; and a fast-forward
E44, audit file, the bullet on fix round 2.
OLD: nothing that is not committed is overwritten, removed or hidden. A sparse copy is refused, so the third limit of the review read is gone. The first limit now starts at the last check.
NEW: nothing that is not committed is overwritten or removed. A sparse copy is refused, so the third limit of the review read is gone. The first limit now starts at the last check.
- **After the last check (section 8 of `clo-review-read.md`, E42 and E43):** the first text of fix round 2 also said "hidden", which was too wide. The step refuses only if a file would be hidden in
  a folder that becomes a nested git repository. New third limit: an ignore rule in the saved work also applies to files that are not committed, and later saves then leave them out.
```

**Does the existing text already say that such a file is not saved?** Only in part.

- **Published (Privacy Policy 5.7, GDPR Policy 2.2, DPD 4.2):** a working copy can hold changes that our store does not hold, and a redeploy deletes them with the copy. That is true for this case too, so no edit. They name files that git ignores only for the planned change, as part of a copy that would be kept. They do not say that saves leave such files out.
- **Register, PA-2, amendment of 2026-12-30:** it lists git-ignored files as part of the copy, and does not say that they are never saved.
- **ADR-358 and the runbook** say it, but they are not the record. So E43 says it in the register.

No DPIA and no new category, recipient or purpose: the file stays where it was, and it goes with the copy. The re-open trigger "outside the limits above" stays as it is.

**Conditions.** As in section 7, now for E1 to E44. E42 to E44 rest on the CTO's confirmation that the code does not change for VF1. VF2 (a broken `.git` in a folder that becomes a nested repository) is the one case in which the last part of E42 may not hold: it is fixed in the code, or it comes back to me.

**Not verified:** I ran nothing for this section. The case and the effect on saves come from the seat, which read the saves in the code and did not run them. Internal draft review, not legal advice.

## 9. After the full panel (2027-01-01)

By the CLO agent, on head `cc26080041`, for LG2, LG3 and SE18 / P3-2. **All three are taken; the code does not change for them.** I read `deletionInTheWay` and the reports of the three seats. Same format as above. Apply E45 to E48.

- **SE18 / P3-2:** the sentence is not true as written. It needs "under the same name", and the limit has to be named: for somebody who deleted a file because of what is in it, its return under another name matters.
- **LG2:** right. The list now starts with "Limits" and not with a number, so that a further limit changes one place only.
- **LG3:** taken, because the sentence changes anyway. With an attribute git still lists the file, so the new text says only what holds for every such rule: later saves can leave it out.

```text
E45, PA-2, amendment of 2027-01-01, part (c) (changes E42).
OLD: bring back a file whose deletion was not committed, or hide a file
NEW: bring back under the same name a file whose deletion was not committed, or hide a file
E46, same part, the limits (changes E43).
OLD: Three limits: a change that another session makes in the same copy after the last check of this step, or during or after the fast-forward, is not protected by it; the saved work can bring rules on what git ignores (`.gitignore`, `.gitmodules`), and a file or an edit that is not committed and that such a rule covers stays in the copy, but git no longer lists it, later saves leave it out, and it can be deleted with the copy at a redeploy without a notice; and a fast-forward
NEW: Limits: a change that another session makes in the same copy from this step's look at the files on, also during or after the fast-forward, is not protected by it; if the saved work renamed a file whose deletion was not committed in the copy, its content comes back under the new name, without a notice; the saved work can bring rules on what git ignores or how it compares files (`.gitignore`, `.gitmodules`, `.gitattributes`), and a file or an edit that is not committed and that such a rule covers stays in the copy, but later saves can leave it out, and it can be deleted with the copy at a redeploy without a notice; and a fast-forward
E47, audit file, the bullet on fix round 2.
OLD: The first limit now starts at the last check.
NEW: The first limit now starts at the step's look at the files.
E48, audit file, directly after the bullet "After the last check".
OLD: New third limit: an ignore rule in the saved work also applies to files that are not committed, and later saves then leave them out.
NEW: New third limit: an ignore rule in the saved work also applies to files that are not committed, and later saves then leave them out.
- **After the full panel (section 9 of `clo-review-read.md`, E45 to E47):** a deletion that was not committed is kept under the same name only. If the saved work renamed the file, its content comes back under
  the new name; this is a new limit. The limit on ignore rules now also names `.gitattributes`. The register no longer counts the limits.
```

**No other edit.** The re-open trigger says "outside the limits above" and stays true. Published documents: none of them describes this step, so no edit, and no DPIA.

**Not named in the register, on purpose:** the seats also saw empty folders removed, file permissions other than the execute bit reset, and an edit inside a `$Id$` keyword overwritten. No content that git counts as a change is lost there.

**For ADR-358, not a condition of mine:** the same words for the renamed file and `.gitattributes`, so that the two records agree.

**Conditions.** As in section 8, now for E1 to E48. VF2 is closed: `holdsMore` stops at any `.git`. If the pinned merge setting or the limit on the folder check changes what is refused or what can be lost, it comes back to me.

**Not verified:** I ran nothing for this section. The three cases come from the seats, and the R3 test on the final commit is the lead's. Internal draft review, not legal advice.

## 10. After fix round 3 (2027-01-01)

By the CLO agent, on the uncommitted worktree above `cc26080041`, with Y1 to Y11 of `cto-ruling-fix-round-3.md` and item 9 of `cpo-ruling-review.md`. Same format as above.

**Decision: one point of item 4 needs more than a register line. I hold the merge for it.** The rest is wording, E49 to E53.

### The condition: the automatic save must not publish a repository that the user never added

**What happens (ran, plain git 2.56.1, with the same `add` and `commit` as `autoCommit` in `session-sync.ts`).** The copy has a git repository of the user's at `knowledge-base/proj`, recorded or not. The saved work has one other file below that name. The fast-forward goes through. Before it, git listed one entry, the repository. After it, git lists every file in it, and the commit took all of them: its files, a draft that was in no commit, and **a file that the user had excluded in that repository's own `.git/info/exclude`**. That is where people put keys.

**Then, by reading the code:** after `forwarded` the pull runs in the same session start and makes that commit, and the push at the end of the turn sends it to the user's GitHub. There is no card, no alert and no question. That GitHub repository can be public.

**Why a line in a record is not enough.** Y6 asks if something is lost or hidden. This is the other risk, disclosure.

- The user never gave this content to the project, and it can hold other people's data or keys. We may process it only as the user instructs (Art. 28(3)(a) where we are the processor), and by default it must not reach an unlimited number of people (Art. 25(2)). A register line informs nobody at that moment.
- A push cannot be taken back. Lost work in this step is rated as severe for the same reason.
- It is rare. That lowers the priority of a repair, but it does not make an automatic publication acceptable that our own step sets off.

**What I need, in one of two forms. The CTO chooses:**

1. The automatic commit leaves out every file that lies below a folder with a `.git` of its own, other than the copy itself. This also closes the same way in through the pull from GitHub, which is older than this PR. I prefer it.
2. Or this step stops with `local_change` if the saved work writes a file below such a folder under `knowledge-base/`. Such a repository is normally one level down, where the agent can move it (Y3). The pull from GitHub then stays open and gets an issue.

With a test for a repository that is recorded and one that is not, and with a name that only its `.git/info/exclude` has. Outside `knowledge-base/` nothing is committed automatically, so there the register line is enough.

### Register and audit

Apply E49 to E53. E50 is written for the state with the condition met, in either form.

```text
E49, PA-2, amendment of 2027-01-01, part (c) (Y2, changes E37).
OLD: if the copy's git configuration defines a filter program or a hook, makes the copy sparse, rewrites an address or cannot be read in time,
NEW: if the copy's git configuration defines a filter program or a hook, sets merge options that this step cannot override, makes the copy sparse, rewrites an address or cannot be read in time,
E50, same part, the limits (Y7.6, changes E46).
OLD: and it can be deleted with the copy at a redeploy without a notice; and a fast-forward
NEW: and it can be deleted with the copy at a redeploy without a notice; if the saved work has files below a folder that is a git repository of the user's in this copy, they are written inside it, and git then lists that repository's own files as uncommitted files of this copy, also files that only its own settings exclude, so that a commit by the user or the agent can add them to the saved work (the automatic commit of `knowledge-base/` files does not take them); in a folder without write permission a file that the saved work deleted stays in the copy and in the search index, without a notice, and a later commit, under `knowledge-base/` also the automatic one, can bring it back into the saved work and the user's GitHub repository; and a fast-forward
E51, same amendment, part (d)/(e) (CPO 9a, changes E10).
OLD: the agent names files only if the user asks.
NEW: the agent names files only if the user asks, and it tells the user the path of a folder to which it moved something for them.
E52, audit file, the bullet "After the full panel".
OLD: The limit on ignore rules now also names `.gitattributes`. The register no longer counts the limits.
NEW: The limit on ignore rules now also names `.gitattributes`. The register no longer counts the limits.
- **After fix round 3 (section 10 of `clo-review-read.md`, E49 to E51):** two new limits. Files of the saved work can be written inside a git repository of the user's, and git then lists that repository's
  files as uncommitted. A deletion is not done in a folder without write permission. The CLO made it a condition of the merge that the automatic commit does not publish the files of such a repository.
E53, ADR-358, "Accepted", so that the two records agree.
OLD: Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, and the saves can take them.
NEW: Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, also those that only its own `.git/info/exclude` names, and a commit by the user or the agent can take them. The automatic commit does not.
```

If form 2 is chosen, the words "the automatic commit ... does not take them" in E50 and "The automatic commit does not" in E53 are true only for what this step loads. Then they come back to me before they go in.

### The other points

- **Y1:** no edit. When the time is over the step fails, and the text on a failed step covers it.
- **Y3:** no edit. Nothing in a working repository is overwritten, removed or hidden; git still shows that it is there. X9 is narrowed, not the promise in E42.
- **The file that stays in a folder without write permission (ran):** a register line is enough, although it can undo a deletion. It needs a folder that somebody made read-only, the content was in the saved work and its history before, and no new recipient gets it. A request for erasure does not rest on this step.
- **Y10:** covered as it is. PA-8 (c) has error reports and WARN lines with the hashed user; `warnSilentFallback` hashes the id before both sinks. The gate, the exit status, the errno and the signal are not personal data, and there is no path and no text of git. No edit.
- **The address in the agent text:** `hello@soleur.ai` is shown in the application already. The mail is the user's own message, with one path in it. No new processing by this PR.
- **The runbook:** the new point on a repository inside the copy and the answer on the same day touch no record. They protect work and hold up no erasure. E41 stands.
- **The issue of Y11:** if it is built, it needs a register line, as the CTO says, and a read by me.
- **Published documents and DPIA:** no edit and no DPIA, once the condition is met. Without it I would not say that.

**Conditions.** As in section 9, now for E1 to E53, and the condition above. The final code of it comes back to me for a short read, with the test.

**Not verified:** I ran the two cases with plain git only, in a scratch folder, not through the real functions, and not on git 2.47.3. That the pull and the push then run was read, not run. The suites were not run by me in this round. Internal draft review, not legal advice.

## 11. Short read of Y12 (2027-01-01)

By the CLO agent, on the uncommitted worktree above `cc26080041`. I read `pathsToCommit` and `autoCommit`, the new test, `mirrorWarnWithDebounce` and `warnSilentFallback`, Y12, and the new sentences in ADR-358 and the runbook.

> **Superseded 2027-01-01 (#15006): "met" was wrong for this rule, and so is "each fault ends on the side of not publishing" below. See section 12.**

**The condition of section 10 is met, in form 1. I no longer hold the merge.** E49 to E53 stay. E54 to E56 make three sentences exact. They are wording, and no new ruling of the CTO is needed.

- **The rule:** a new file below a folder with any `.git` is left out, in the pull and in the push, before `git add`. If the folder cannot be looked at, it is left out. If git cannot list the files, the whole commit fails and is reported. So each fault ends on the side of not publishing.
- **The test** has what I asked for: a recorded and an unrecorded repository, and a name that only `.git/info/exclude` has. It runs the real catch-up, pull and push, and looks for the secret in every object of the repository that stands for GitHub, not only in the last commit. It passed for me (7 of 7, exit 0).
- **The narrower point is right.** A file that this repository already has there is the project's own file. What the user or the agent staged is their own act. But the automatic commit takes the whole index, so it does take a staged file. "Does not take them" is too wide for that case.
- **The race** (a `.git` that appears between the look and `git add`): accepted. Until then the files were ordinary files of this copy.
- **The debounce key:** the workspace path goes nowhere. It is a key in a map in the process's memory, for five minutes until it counts as expired. Only the other argument goes to `warnSilentFallback`. Nothing writes the map to disk, a log or Sentry.
- **The new warning:** covered by PA-8 as it is. It has the stage, the hashed user and a number of files. No edit.

**One effect that the register does not name yet.** A new file that somebody puts into such a folder for this project is now in no automatic commit, and nobody tells the user. It can go with the copy at a redeploy. That is the right side to err on, because a lost push can be repeated and a published key cannot be taken back. But the record has to say it. The runbook does already, and its half sentence is true.

```text
E54, PA-2, amendment of 2027-01-01, part (c), the limits (changes E50).
OLD: (the automatic commit of `knowledge-base/` files does not take them);
NEW: (the automatic commit of `knowledge-base/` files does not take them, unless the user or the agent has staged them; it also leaves out any other new file below a folder with a `.git` of its own, without a notice, so that such a file can be deleted with the copy at a redeploy);
E55, ADR-358, "Accepted".
OLD: Of such a folder it takes only what this repository already has there, and one warning
NEW: Of such a folder it takes only what this repository already has there and what the user or the agent staged, and one warning
E56, audit file, the bullet "After fix round 3".
OLD: The CLO made it a condition of the merge that the automatic commit does not publish the files of such a repository.
NEW: The CLO made it a condition of the merge that the automatic commit does not publish the files of such a repository. The condition is met (section 11, E54): the automatic commit leaves out new files below a
  folder with a `.git` of its own, unless the user or the agent has staged them. The test is `apps/web-platform/test/other-repository-not-published-real-git.test.ts`.
```

**Advice, not a condition.** The user is not told that such a new file is not saved. The sentence for the agent that the CTO proposes to the CPO would close that. The warning pages nobody, so somebody has to look at `kb-sync.other-repository-left-out` once after the deploy. If it comes from a leftover `.git` directly in `knowledge-base/`, the user's new notes are not saved, and that needs a notice to them.

**Conditions.** As in section 9, now for E1 to E56, and the new test passes on the final commit. Published documents and DPIA: no edit and no DPIA. They already say that a working copy can hold changes that our store does not hold, and that a redeploy deletes them.

**Not verified:** git 2.47.3, the mutants, the real GitHub and the other suites: the CTO's runs or nobody's, not mine. Internal draft review, not legal advice.

## 12. Check of the new rule, Z1 to Z4 and Z10 (2027-01-01)

By the CLO agent, on the uncommitted worktree above `9c52fba047`. I read `stageKnowledgeBase`, `listNewFiles`, `autoCommit`, `provisionWorkspace`, CTO Z1 to Z11, CPO item 11, and the four reports at `5cb7427d90`.

**My "condition met" in section 11 was wrong.** I accepted `pathsToCommit` on seven green rows and did not ask what git takes when it gets the name of a folder. Two ways were open.

**The condition of section 10 is met now.** git gets exact names only, and each new file is judged by all folders above it. A name that git's list lacks is not saved, so that kind of fault ends on the side of not publishing. The test passed for me (27 of 27, exit 0). I also ran the real function on five states of a scratch repository (git 2.56.1).

### The ways that stay open

| Way | Ran | Ruling |
|---|---|---|
| The user or the agent staged the file | test | Accepted: their own act |
| They marked it with `git add -N`. git then reports it as added, not as new, so the folders above it are not looked at. An excluded key file in a marked folder was taken | yes | Accepted: also their own act, by name or by folder. But "staged" does not say it, so the texts name it |
| A file that this project already has there, with new content, also if the other repository wrote it | yes | Accepted: it is the project's file |
| The `.git` was removed or renamed. The files that stay are ordinary files of this copy, also those that the old exclude file named | yes | Accepted: nothing shows any more that it was a repository. The same for a repository whose git folder lies elsewhere and that has no `.git` in its files |
| A `.git` that appears between the look and the staging | read | Accepted, as in section 11 |
| A repository that git names as one entry | test | Only its commit id, no file |
| The first commit of a workspace without a commit ("Initial workspace") still takes the whole folder | read | Accepted: this is a workspace without a connected repository, and connecting one deletes the folder and clones |

The in-flight checkpoint can hold such files, but in `refs/checkpoints/` of the copy. I found no push of that ref. **Before `WORKTREE_CARRY_UNSAVED=true`, look at this again:** a copy that gets its files back without the `.git` has nothing left that marks them.

### Register

E57 and E58 move the automatic commit out of the limits of the saved-work step (LH2), because it also runs while the store is off.

```text
E57, PA-2, amendment of 2027-01-01, part (c), the limits (changes E54).
OLD: (the automatic commit of `knowledge-base/` files does not take them, unless the user or the agent has staged them; it also leaves out any other new file below a folder with a `.git` of its own, without a notice, so that such a file can be deleted with the copy at a redeploy);
NEW: (for the automatic commit see below);
E58, same part, after the limits (new).
OLD: After the outcomes `copy_behind`, `copy_diverged` and `copy_update_failed`, a session with a department leader leaves out its pull from GitHub,
NEW: **The automatic commit of `knowledge-base/` files** runs in a session with a department leader, also while `GIT_DATA_STORE_ENABLED` is off, and its result goes to the user's GitHub repository. It takes no new file that lies in another git repository of the user's (a folder with a `.git` that is not empty, a bare repository, or a folder that cannot be looked at), also none that only that repository's own settings exclude. Of a repository that git names as one entry it records at most the id of its commit. Limits: it takes what the user or the agent has staged or marked with `git add -N`; it takes changes of a file that this project already has there; files that stay after the `.git` was removed or renamed count as ordinary files of this copy; and a `.git` that appears while the commit is prepared can be missed. New files that it leaves out can be deleted with the copy at a redeploy. As long as it leaves something out, it also takes no deletion that nobody staged, because the file can have been moved there: a file that the user deleted then stays in the saved work and on GitHub, and is back in a fresh copy, until nothing is left out or the user or the agent commits the deletion. A saved file that is moved into a repository that git names as one entry is deleted from the saved work and from GitHub, and only the history keeps its text. The chat tells the user none of this (#15115); an alert tells us when something is left out, but not for a repository that git names as one entry. After the outcomes `copy_behind`, `copy_diverged` and `copy_update_failed`, a session with a department leader leaves out its pull from GitHub,
E59, same amendment, re-open triggers (LH2).
OLD: it overwrites, deletes or brings back a local file outside the limits above;
NEW: it overwrites, deletes or brings back a local file outside the limits above; the automatic commit takes a new file of another git repository of the user's outside the limits above;
E60, PA-8 (b) (LH3).
OLD: (x) measuring, without an identifier, how often and how fast saved work is loaded into an existing working copy (added 2027-01-01, #15006; takes effect on the merge of PR #15091; void if unmerged).
NEW: (x) measuring, without an identifier, how often and how fast saved work is loaded into an existing working copy (added 2027-01-01, #15006; takes effect on the merge of PR #15091; void if unmerged); (xi) where a warning shows that a user's unsaved work is at risk, finding that user by computing the keyed hash of account ids, and informing them (added 2027-01-01, #15006; takes effect on the merge of PR #15091; void if unmerged).
```

### Audit

E61 marks the old sentence. E62 is the addition.

```text
E61, audit file, the bullet "After fix round 3" (changes E56).
OLD: The test is `apps/web-platform/test/other-repository-not-published-real-git.test.ts`.
NEW: The test is `apps/web-platform/test/other-repository-not-published-real-git.test.ts`.
  **Superseded 2027-01-01 (#15006): this was not so. See "After fix round 4".**
E62, same file, new last bullet.
OLD: This is an internal sign-off of a draft, not legal advice.
NEW: - **After fix round 4 (section 12 of `clo-review-read.md`, E57 to E62):** the sentence "The condition is met" in the bullet above was wrong for the rule of that time. The last panel showed that the automatic
  commit still published files in a subfolder of such a repository, and the content of a folder that had taken the place of a saved file, in both cases also excluded files. Nothing of it was deployed from this PR; `main` has
  the same fault until the merge. Since fix round 4 the automatic commit gives git only the exact names of files that it has checked, never a folder. As long as it leaves something out, it also takes no deletion to GitHub
  that nobody staged. The CLO read the new rule: the condition is met, with the limits that the register names. The tests are `apps/web-platform/test/other-repository-not-published-real-git.test.ts` and, for the first
  commit of a new workspace, `apps/web-platform/test/workspace.test.ts`. PA-8 (b) has a new purpose (xi): we write to a user whose unsaved work a warning shows to be at risk.

This is an internal sign-off of a draft, not legal advice.
```

### ADR-358, "Accepted"

The four bullets are right, with two additions in the second one. The other three stay.

```text
E63, second bullet.
OLD: Another repository is a folder with a `.git` that is not empty, also a broken one, or a bare repository. So one leftover `.git` in `knowledge-base/` keeps every new file there out of the automatic commit, until it is gone or the user or the agent stages the file.
NEW: Another repository is a folder with a `.git` that is not empty, also a broken one, a bare repository, or a folder that cannot be looked at. So one leftover `.git` in `knowledge-base/` keeps every new file there out of the automatic commit, until it is gone or the user or the agent stages the file (`git add -N` counts as staging here).
E64, same bullet.
OLD: as before, without a warning; one without a commit is left out.
NEW: as before, without a warning; one without a commit is left out. A saved note that is moved into a repository of that kind is deleted from GitHub by the next automatic commit, also as before, and only the history keeps its text.
```

### The other points

- **A deletion by the user (Z2):** yes, it needs words, and E58 has them. The user's own deletion does not take effect for a while, and the file can name other people. It is acceptable: the history keeps the text in any case, and the agent can commit the deletion at once. It holds up no request for erasure: account deletion does not go through this commit, and E41 stands.
- **LH1: settled by CPO 11a.** A folder directly in the workspace folder is outside the automatic commit, and the text says so for files and for whole repositories. Readers and retention stay the same, so section 7 is right again. No register edit.
- **LH2:** E57 to E59.
- **LH3:** E60. The legal basis of PA-8 covers it: legitimate interest in the integrity of the service, and it is in the user's interest. The runbook already forbids the id and the hash in an issue. No new recipient. No DPIA.
- **LH4:** no action in this PR. The post is from March 2026 and describes the state of that time. File a small issue for a dated note.
- **The alert e-mail:** covered. The Privacy Policy (5.10) already says that alert e-mails to our team can contain parts of a report.

**One older fault in the published documents, to file now. It does not hold the merge.** Privacy Policy 5.10 and 5.14 and DPD 2.3(m) say that we cannot erase hashed events for one person, because the subject "cannot be re-identified"; GDPR Policy 3.7 points to the same reasoning. But `hash-user-id` finds the events of a known account, and the runbook now plans exactly that. We hold the key, so for us the hash is personal data, and the reason given for refusing a targeted erasure does not hold. This was so before this PR. The correction touches three documents, their published copies and the SHA pins, and needs its own read. #9121 is about a raw id and does not cover it.

**Advice to the CPO, not a condition.** The message to the user in the runbook does not mention deletions. One more sentence would do: "Files that you deleted there can still be on GitHub until then."

**Conditions for the merge.** E1 to E64 are in, word for word, where a later edit wins over an earlier one. On the final commit these pass: the 27 rows, `workspace.test.ts`, and the R3 test of condition 3. Conditions 2 and 4 stand. If `stageKnowledgeBase`, `autoCommit` or `provisionWorkspace` change again in what they take, it comes back to me. **Nothing else waits for me.**

**Not verified:** git 2.47.3, the mutants, the full suites, the real GitHub, the delivery of the alert e-mail, and a list over 64 MB. That the first commit of a workspace is never pushed was read in `provisionWorkspaceWithRepo`, not run. Internal draft review, not legal advice.
