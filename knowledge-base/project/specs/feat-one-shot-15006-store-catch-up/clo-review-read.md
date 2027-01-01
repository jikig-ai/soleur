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
