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
