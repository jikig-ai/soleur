---
title: "CLO ruling: carrying unsaved working copies across a deploy"
date: 2026-12-29
issue: 14806
epic: 12870
ruled_by: soleur:legal:clo
status: internal-v1
---

# CLO ruling: carrying unsaved working copies across a deploy (#12870 Phase 1b, #14806)

Internal v1 ruling, 2026-12-29, read at `origin/main` `31f3b30460`. This is draft material, not external counsel.

## Ruling

| Step | Ruling |
|---|---|
| (a) Writing the code | **PERMITTED** now |
| (b) Merging with the setting off | **PERMITTED WITH CONDITIONS** (list A). No published text is needed first. |
| (c) Switching on | **PERMITTED WITH CONDITIONS** (lists A and B). Not before the amended text is live. |

Deleting unsaved work at every deploy is itself an accidental-loss problem (GDPR Art. 5(1)(f)), so the purpose is sound. The limits below come from erasure, storage limitation and accuracy of the published text.

## Where the brief differs from the code

- **"Unsaved" is wider than it sounds.** `worktree-flush-count.ts` also returns `unflushed` for `tombstoned`, `unowned` (account gone) and `unrecognised` entries, and for set-aside `<id>.orphaned-<n>` folders. Moving everything it calls unsaved would carry erased users' files forward.
- **Disconnecting a repository leaves no trace on other hosts.**
  - `repo/disconnect` calls `deleteWorkspace`, which deletes on one host and writes no tombstone. The owner still exists, so another host's old copy reads as an ordinary unsaved copy.
  - `ensureWorkspaceRepoCloned` accepts any valid existing copy. After a reconnect, a session on that host could open the old repository.
- **The host cannot act on today's output.** It gets totals only, and rows carry a hash prefix. Phase 1b needs a new per-copy result.
- **A failed start deletes the new generation.** The `production_start_failed` branch runs `reap_worktrees_generations single` on it, which would delete the moved copies.
- **One slow copy can use up the check.** The limit per copy is 300 s, against a 60 s cap for the whole check.

## Answers

1. **Does the published text permit this? No.** These become false:
   - "The application deletes each server's working copies … when it is redeployed", and "One exception applies" (5 places).
   - "We review any copy kept for more than 30 days". The alert reads age from the generation name, and a move resets that.
   - The search-index sentences saying the index goes at the next redeploy: PP 4.7 and 7, DPD 2.3(ak), GDPR 3.7 and 8.4.
   - Without A4: "a copy on another web server stays until its next redeploy" (PP 7, DPD 2.3(ak) and 10.3(b), GDPR 3.7 and 8.4).
   - Without A9: the count passages (PP 5.14, DPD 2.3(m) and 4.2, GDPR 3.7).

2. **Timing: before switch-on, not before merge.** Use two PRs. Merging the text publishes it, and a page that promises to keep work still being deleted is the harmful error. B2 sets the date rule.

3. **DPD 8.2: not triggered.** There is no new service, data category, recipient, location or purpose.
   - DPD 13.2 (30 days for "material changes") is the closer question. I rule it not triggered on these conditions: same data, server and users, and it prevents loss. This is the point outside counsel is most likely to test.
   - Form of notice: the amended pages plus a release note the same day. No waiting period.

4. **Unlimited carry-over: acceptable for a workspace in use, not without review for an idle one.** No automatic deletion, because it could destroy the only copy without warning. Instead: a review after 30 days without use, and a new ruling if Phase 4 is not live by 2027-06-30.

5. **Unreadable copies and an unfinished check: yes, they may move**, including copies that were in fact saved. The text must say so, and a later completed check must delete the saved ones. Exception: if the marker or tombstone folder cannot be read, nothing moves and the existing exception applies.

6. **Erasure: A3 to A5 are binding.** Once a copy is in the active generation, the per-host reconciler reaches it (every 5 minutes and at startup). That covers accounts deleted during a deploy and deletions run on another host. A removed member's files stay in the shared copy, as today, but for longer.

7. **Export: the published text stays true.** Unsaved changes are included only while that server runs the user's own sessions and nobody else is or was involved. Otherwise the manifest says they are omitted. The new passage adds how to get them. Co-members' work is treated as today.

8. **Git-ignored files: acceptable.** Same disk, same access. The text must say that they are kept with a moved copy, that they often hold credentials, and that they do not cause a copy to be kept.

9. **The check at every deploy: not covered** by PA-8 (ix) or the published count text ("before we retire a web server", "only when we start one"). Ruling: no per-copy rows in this mode (A9). PA-8 and the count passages then stay as they are.

10. **`backup-pending` copies: they stay under the existing text and do not move** in this version. Moving them would need different wording and a rule for departed members' markers (#14711). Ask again if you want it.

11. **Lawful basis: as PA-2 (Art. 6(1)(b))**, with Art. 6(1)(f) for former members and third parties named in files. The balancing is in the register text below. No separate LIA. No DPIA: no Art. 35(3) case, no new technology or recipient. File this ruling as the screening record.

12. **T&C: no change.** `TC_VERSION` stays 2.6.2.
    - PR #14811 creates no legal order, but it edits the same lines in DPD 4.2 and 6.4 and GDPR 2.2, on both surfaces, so the second to merge will conflict.
    - That PR must keep both passages, re-pin the hashes and be read again. Do not combine the two PRs or their dates.

## A. Conditions on the code (each needs a test)

- **A1.** With the setting absent or `false`, a deploy behaves exactly as today. With any other invalid value, no unsaved copy is deleted and an alert fires.
- **A2.** Only a real directory named exactly as a workspace id can move. Never moved: symlinks, `.orphaned-*`, `.dsar-export-*`, `.soleur-push`, `.soleur-markers`, `<gen>/claude`.
- **A3.** A copy does not move if its account is gone, or if any generation holds its tombstone and a live owner is not proven. The tombstone test runs on the host and works when the check does not finish.
- **A4.** A copy left on another host after a repository disconnect does not move, including after a reconnect. If that cannot be read, the first later deploy that can read it deletes the copy. `repo_status = 'not_connected'` alone is not proof, because it is also the default.
- **A5.** Moves finish before the new container starts, into the path the reconciler and account deletion use. Test: move a copy, delete the account on another host, and the copy is gone after the next reconciler pass.
- **A6.** A move never overwrites. A copy that cannot be moved stays where it was, survives the reap and raises an alert.
- **A7.** If the new container does not start, no moved copy is deleted, and the next deploy finds and handles it.
- **A8.** A copy with a `backup-pending` marker does not move. If markers or tombstones cannot be read, nothing moves from that generation.
- **A9.** In this mode no per-copy row leaves the host. The container's output does not go to journald. The host logs one line of counts by outcome, with no id, path or hash. Workspace names passed to the host are never logged.
- **A10.** The date a copy was first carried is stored outside the user's folder and survives later moves. A copy carried for over 30 days with no session in that time raises an alert, with at most the 8-character hash prefix. If last use cannot be read, the first-carried date decides.
- **A11.** A check that does not finish raises an alert. A later completed check deletes the copies proven saved.

## B. Conditions before switch-on

- **B1.** List A is met and tested on the merged code. I review the final diff and text.
- **B2.** `<DATE>` is the day after publication.
  1. Merge the text PR.
  2. Read all three pages back live.
  3. Let the web release it triggers finish on every host. It does trigger one, because `legal-doc-shas.ts` is under `apps/web-platform/`.
  4. Set the switch. No production deploy between then and 00:00 UTC on `<DATE>`.
  5. If switch-on slips, correct the date on the pages before `<DATE>` arrives.
- **B3.** The release note is out the same day as the text.
- **B4.** The register amendment and this ruling (in `knowledge-base/legal/audits/`) are filed.
- **B5.** Switching off deletes carried copies at the next deploy. Before it, Phase 4 must have saved them and the text must be changed. In an emergency, correct the text the same day.
- **B6.** My Phase 4 draft in `clo-wording.md` is revised against this text before Phase 4 is published.

## Published wording

**1. Main passage.** PP 5.7 and 11, DPD 4.2 and 6.4, GDPR 2.2, canonical and mirror. Replace "One exception applies from December 13, 2026: if a session's last save" with the text below. The rest of the existing passage stays word for word.

> Two exceptions apply. The first applies from <DATE>: if a workspace's working copy holds changes or commits that our repository store does not hold, a redeploy moves that copy into the server's new storage on the same encrypted volume instead of deleting it, and the application and the workspace's members go on using it as before. The whole copy is kept, including the search index, any work of other or former members of the workspace, and files that git ignores, such as `.env` files, which often hold passwords or keys. A copy with nothing unsaved is still deleted, together with any ignored files in it; ignored files alone do not cause a copy to be kept. If a redeploy cannot read a copy or cannot finish this check, it can keep every working copy on that server on the same terms, including copies with nothing unsaved, and a later redeploy that can check them deletes those. There is no fixed time limit: each redeploy checks the copy again, and it is kept until its work is saved to the repository store, we delete it after a review, or the workspace, or the account that alone owns it, is deleted. We review any copy kept this way for more than 30 days without the workspace being used, and we write to the workspace's owner before we delete one. Account deletion reaches these copies as described in Section <X>. If a workspace's files are deleted in another way, for example by disconnecting its repository, a copy on another web server is not moved: that server's next redeploy deletes it or, if that redeploy cannot check it, the first later one that can. If a redeploy cannot move a copy, it leaves it where it was, on the terms of the second exception. Conversation-resume records and temporary export copies are not kept under this first exception. A data export includes unsaved changes only in the case described in Section <Y>; otherwise, open the workspace to see and save them, or ask us at <legal@jikigai.com>. The second exception applies from December 13, 2026, and covers copies that the first does not move: if a session's last save

| Document | `<X>` | `<Y>` |
|---|---|---|
| Privacy Policy | 4.16 | 8.1 |
| DPD | 10.3(b) | 5.3(a) |
| GDPR Policy | 3.18 | 5.3 |

**2. Search-index sentences.** `<Z>` is 5.7 in the PP, 4.2 in the DPD and 2.2 in the GDPR Policy.

| Where | Now | Replace with |
|---|---|---|
| PP 4.7 | "until the next redeploy, workspace deletion" | "until the next redeploy that does not keep that copy (Section 5.7), workspace deletion" |
| PP 7, DPD 2.3(ak), GDPR 3.7 and 8.4 | "until the next application redeploy," | "until the next application redeploy that does not keep that copy (Section `<Z>`)," |
| PP 7, GDPR 8.4 | "removed on application redeploy without" | "removed on an application redeploy that does not keep that copy, without" |

**3. "Last Updated" note**, all three documents:

> *(From <DATE>, a redeploy keeps a working copy that holds unsaved work instead of deleting it; Sections <list> updated. No new purpose, data category, sub-processor, recipient, location or international transfer. Terms & Conditions (`TC_VERSION` 2.6.2) are unchanged. Ref #14806.)*

## Register amendment (PA-2, after the 2026-12-11 amendment)

> **[<DATE> AMENDMENT (#14806, #12870 Phase 1b; describes processing only from the day the setting is switched on; void if it never is): unsaved working copies carried across a redeploy.** **(b)** Within PA-2: avoid destroying a user's unsaved work at a redeploy. Basis as PA-2 (Art. 6(1)(b)); for former members and persons named in files, Art. 6(1)(f): the members' interest in keeping their shared work, balanced by unchanged location, access and recipients, the 30-day review and erasure on request. DPIA screening: not required (no Art. 35(3) case). **(c)** The whole working copy: repository content, uncommitted and git-ignored files (often credentials), checkpoint refs, stashes, the search index, and work of current and former members. **(d)/(e)** No new recipient or transfer. A read-only check runs at each redeploy on each serving web host. It sends no per-copy row off the host, only counts by outcome, so PA-8 (ix) is unchanged. An overdue-review alert carries at most the 8-character hash prefix. **(f)** Kept until saved, deleted after review, or erased with the workspace or account. No fixed limit. Review after 30 days without use, measured from a first-carried date that survives moves. Copies that could not be checked are kept on the same terms. Not carried: copies of erased accounts, copies left after a repository disconnect, `backup-pending` copies (2026-12-11 amendment), `<gen>/claude`, `.dsar-export-*`, `.soleur-push`. **(g)** Same LUKS volume, `#8624` qualification unchanged. **(h)** Self-serve export unchanged; otherwise on request. **Qualifies** every PA-2 statement that a working copy or its search index is deleted at the next redeploy. **Re-open triggers:** per-copy rows leave the host; marked copies move; Phase 4 goes live or is not live by 2027-06-30; the setting is switched off; first arms-length user.]**

PA-8 and PA-36 need no change.

## Verified, and not verified

- **Read in code:** the swap and reap order, the check and its output, tombstones, account deletion, the reconciler, repository disconnect, the export source decision, and log routing in `vector.toml`. The main passage is identical in all 10 places.
- **Taken from the brief or plan:** the Phase 1b design itself, the owner's go to start, and the 60 s cap.
- **Not verified:**
  - live settings, how many copies are unsaved, and how long the check takes;
  - whether any record of a past disconnect exists (I found no such column);
  - current account classes.
- **For the CTO, not a legal condition:** a carried copy skips the step that loads newer saved work from the store, so a session on that host can start from an older version.

## For the owner

Give the separate go to switch Phase 1b on once lists A and B are met. A longer notice period is optional and not required by this ruling.

## Addendum (2026-12-29): follow-up ruling on the Phase 1b design

Internal v1 ruling, 2026-12-29, read at worktree commit `5cc3c3235a`. This is draft material, not external counsel. File it as an addendum to the first ruling. Where they differ, this one wins.

| Question | Ruling |
|---|---|
| 1. `report` before the text is live | **PERMITTED WITH CONDITIONS** |
| 2. Register lines | **Required**, text below |
| 3. PR 1b-1, earlier deletion | **PERMITTED WITH CONDITIONS**. One phrase changes in 5 places, in the same PR or before it. |
| 4. A1 to A11 | **Five changes needed.** Both cases you named are accepted, each with a condition. |

### 1. `report` mode

Yes, it may run first. It keeps nothing longer, sends no per-copy row and adds no recipient, so no published sentence becomes false. Conditions:

- **R1.** It deletes exactly what `false` deletes. It writes no marker, date file or move.
- **R2.** The verdict files hold raw workspace ids. They are deleted when the step ends, on success or failure, and again at the start of the next run. This applies to `true` as well.
- **R3.** Only the counts line and closed reason words leave the host, Sentry events included.
- **R4.** The stored value is read back as exactly `report` before the next deploy. A typo triggers the "anything else" row, which keeps copies the published text says are deleted.
- **R5.** The register text in section 2 is merged first, with PR 2.

The owner's typed go stays as the CTO set it.

### 2. Register lines

Both are needed. For a solo workspace the workspace id is the owner's user id, so these are personal data. No public text is needed for them.

**Condition for PR 1:** account deletion keeps a workspace row that has no member left (migration 065). `repo_disconnected_at` must be cleared there, as `repo_last_synced_at` already is. The self-serve export already includes the column, because it selects every column of `workspaces`.

**PA-17, new paragraph after sub-clause (c):**

> **[<DATE> AMENDMENT (#14806; fires on the merge of PR #<PR 1b-1>; void if unmerged): disconnect record.** `workspaces.repo_disconnected_at` holds the time a workspace's repository was last disconnected or replaced. **Purpose:** recognise and delete a working copy of the earlier repository left on another web host, so that it is neither kept nor opened again. **Basis:** Art. 6(1)(b), as PA-2; it also serves Art. 5(1)(e). **Data subjects:** the workspace owner; for a solo workspace the row id is the owner's user id. **Recipients and transfers:** none new (Supabase, as PA-2 (d)/(e)). **Retention:** overwritten at the next disconnect or change; cleared at account deletion where no member is left; otherwise kept with the workspace row. **Access:** service role only. **Export:** included with the workspace row. Corrections of a stored address that do not change the repository do not set it.]**

**PA-2 amendment from my first ruling.** Replace its opening words, up to "unsaved working copies carried across a redeploy.**", with:

> **[<DATE> AMENDMENT (#14806, #12870 Phase 1b; fires on the merge of PR #14944; void if unmerged): unsaved working copies carried across a redeploy.** From that merge the application writes the `last-session` file described below. While `WORKTREE_CARRY_UNSAVED` is `report`, a redeploy runs the check and logs counts only, and keeps nothing. Copies are carried only from the day it is set to `true`.

**Add to that amendment, before "Re-open triggers":**

> **Working files.** In `<worktree root>/.soleur-markers/<workspaceId>/`, all empty files: `carried-<UTC time>` (when the copy was first carried), `last-session` (its file time is the last session start in that copy, by any member), and `carry-pending` or `carry-pending-live` (the copy must not be deleted by the redeploy that wrote the marker). They name no user. Purpose: the 30-day review, and preventing loss during a redeploy. They go with the workspace's marker folder: at workspace or account erasure, at a repository disconnect on that host, or with their storage generation. The check also writes one result file per generation, holding workspace ids and results, in a `0700` folder on the encrypted volume, deleted when the step ends. None of these leaves the host.

### 3. PR 1b-1: deletion at session start

**Is it compatible?** In substance yes: it shortens retention. But "stays until its next redeploy" is no longer accurate, so the phrase must change **in the same PR or earlier, not after**. No notice period.

**May the leftover's unsaved work be deleted?** Yes. The disconnect dialog already says "Your workspace files will be removed, including any code changes your agent made that are not on your repository's main branch yet." It also prevents a session from opening the earlier repository. Conditions:

- **S1. Only a real disconnect or change of repository sets the time.** As designed, the trigger fires on any change to a non-null `repo_url`. Migration 163 rewrote stored addresses only to normalise them. A repeat would mark every affected current copy as a leftover and delete unsaved work. Test: a normalising update sets nothing.
- **S2. Clock differences never cause a deletion.** If the folder's creation time and the disconnect time are too close to order safely, session start deletes nothing and reports it. The CTO sets the margin.
- **S3.** A creation time that cannot be read deletes nothing, as designed.

**Replacement text**, canonical and mirror:

| Where | Now | Replace with |
|---|---|---|
| PP 7 | "stays on that server's encrypted volume until its next redeploy, and deleting it" | "stays on that server's encrypted volume until that server next starts a session for the workspace or is next redeployed, whichever comes first, and deleting it" |
| DPD 2.3(ak) and 10.3(b), GDPR 8.4 | "a copy on another web server stays until its next redeploy" | "a copy on another web server stays until that server next starts a session for the workspace or is next redeployed, whichever comes first" |
| GDPR 3.7 | "a copy on another web host stays until its next redeploy" | "a copy on another web host stays until that host next starts a session for the workspace or is next redeployed, whichever comes first" |

Add at each place: *(Amended <DATE>, ref #14806: such a copy is now also deleted when that server next starts a session for the workspace.)* Re-pin the three hashes. PR #14811 changes the same three documents, so expect conflicts.

**Main passage from my first ruling.** Replace "a copy on another web server is not moved: that server's next redeploy deletes it or, if that redeploy cannot check it, the first later one that can." with:

> a copy on another web server is not moved: it is deleted when that server next starts a session for the workspace or is next redeployed, whichever comes first, or, if it cannot be checked then, at the first later redeploy that can check it.

### 4. A1 to A11 against the design

**Changes needed**

1. **A3: a stale `carry-pending-live` marker can defeat an erasure.**
   - It overrides a tombstone in the reap. Suppose a move fails, the marker stays, and the account is deleted later. The next reap would then keep the erased copy.
   - Required: `carry-pending*` markers count only in the deploy that wrote them. Each deploy clears or recomputes them before its reap, in invalid mode too. This also stops an old marker from protecting a copy now found saved, gone or disconnected.
   - Test: failed move, account deleted, next deploy, copy gone.
2. **A4: a disconnected copy that also has a `backup-pending` marker.**
   - The table does not say which row wins, and today the marker does. The new text promises deletion.
   - Required: with the setting `true`, a proven leftover is deleted despite that marker.
3. **A8: copying `overlay-pending-*` keeps departed members' markers.**
   - These names contain a keyed hash of a user id. The register says a departed member's marker on another host goes at that host's next redeploy (#13992), and copying removes that limit.
   - Required: do not copy them, or copy only those of current members. Item 8 already sets the marker again at session start when the store cannot be merged, so copying may be unnecessary.
4. **A9: delete the verdict files after use** (R2).
5. **A4: use S1 and S2 for the deploy verdict `disconnected` too**, not only at session start. In doubt, the copy moves.

**The two cases you named**

- **Live user with a leftover tombstone, check not finished: accepted.** It is what A3 requires, because erasure wins when the owner cannot be confirmed. It affects only accounts whose deletion was started and failed. The text must say so. In the main passage, after "a later redeploy that can check them deletes those.", add:

  > If an account deletion was started for a workspace but did not complete, a redeploy that cannot finish this check deletes that workspace's copy.

  Fixing #14712 removes the case. I recommend it before switch-on but do not require it.

- **Erased copy moves because the tombstone write failed and the check did not finish: accepted as a residual, with one condition.** "The next finished check removes it" has no time limit, the reconciler skips a host already marked done, and the orphan sweep only reports by default. Required: the new 6-hourly loop also asks whether each carried copy's owner is gone. If so, it alerts at once or deletes through the existing `reapIfOwnerGone`. The copy must be gone within one month of the deletion request (Art. 12(3)).

**Met as designed:** A1, A2, A5, A6, A7, A10 and A11. Alerting earlier than "workspace not used" is fine.

**Additions to list B (before `true`)**

- **B7.** Every serving host has finished one deploy with the setting off or `report` after the PR 1 migration, because earlier disconnects are not recorded.
- **B8.** Rolling `ci-deploy.sh` back to a version without the carry step counts as switching off, so B5 applies.

### Verified, and not verified

- **Read in code:** the disconnect and setup routes, the dialog text, migrations 081 and 163, the export query, `deleteWorkspace`, the orphan sweep, and the five published sentences.
- **Taken from the CTO ruling:** everything not yet built, the `mv` and creation-time behaviour, and web-2 at weight 0.
- **Not verified:** whether a user who changes repository without disconnecting first sees the same warning. If not, add it. This does not block PR 1b-1.

### For the owner

Nothing new: the two typed goes the CTO listed (`report`, then `true`) remain the only ones.

## Addendum 2 (2026-12-29): D9 and D10, wording for PR #14945

Internal v1 ruling, 2026-12-29, read at worktree commit `1390cb36a8`. This is draft material, not external counsel. Where it differs from the text above, this addendum wins. S1 to S3 are unchanged.

| Point | Ruling |
|---|---|
| D9 | **Replace the sentence** in all five places, canonical and mirror, before PR #14945 merges |
| D10 | **Correct the register.** The export and the published documents stay as they are. |

### D9. A copy on another web server

**The reviewers are right, and the mistake is mine.** "Whichever comes first" promises a deletion at every session start. My own S2 and S3 forbid that promise.

The old sentence is wrong in these cases:

- **Session start keeps the copy** when its age is unsure or unreadable, when the disconnect time cannot be read, when new sessions are paused, when an older session does not stop in time, or when the deletion fails. Support sessions do not run the step.
- **A failed deletion can also leave the files under another name.** If the copy could only be moved aside, the session starts clean, and the `.orphaned-*` folder stays until a later clean-up or redeploy.
- **A redeploy can keep the copy too**, under the existing exception for failed saves (in force since December 13, 2026). The sentence published before this PR ("until its next redeploy") already missed that.

A list of cases would go out of date with the code. The new sentence gives the redeploy as the ordinary limit, points to the exception, and says that earlier deletion is usual but not guaranteed.

**Replacement text** (it supersedes the replacement table in section 3 of the first addendum):

| Where | Now | Replace with |
|---|---|---|
| PP 7 | "a copy on another web server stays on that server's encrypted volume until that server next starts a session for the workspace or is next redeployed, whichever comes first, and deleting it" | "a copy on another web server can stay on that server's encrypted volume until that server is next redeployed, or longer in the cases described in Section 5.7 (that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed), and deleting it" |
| DPD 2.3(ak) and 10.3(b) | "a copy on another web server stays until that server next starts a session for the workspace or is next redeployed, whichever comes first" | "a copy on another web server can stay until that server is next redeployed, or longer in the cases described in Section 4.2; that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed" |
| GDPR 3.7 | "a copy on another web host stays until that host next starts a session for the workspace or is next redeployed, whichever comes first" | "a copy on another web host can stay until that host is next redeployed, or longer in the cases described in Section 2.2; that host normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed" |
| GDPR 8.4 | "a copy on another web server stays until that server next starts a session for the workspace or is next redeployed, whichever comes first" | "a copy on another web server can stay until that server is next redeployed, or longer in the cases described in Section 2.2; that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed" |

**Amendment note**, at all five places. Replace "*(Amended December 29, 2026, ref #14806: such a copy is now also deleted when that server next starts a session for the workspace.)*" with:

> *(Amended December 29, 2026, ref #14806: this passage previously said that such a copy stays until that server's next redeploy. It now also says that the server normally deletes the copy sooner, when it starts a session for the workspace, and that some copies can stay longer.)*

If the PR merges on a later day, use that date.

**Conditions**

- **D9-1.** Both surfaces change together, and the three hashes in `legal-doc-shas.ts` are re-pinned.
- **D9-2.** "Normally" depends on the production volume reporting creation times, which the CTO ruling only assumes. If `copy-unreadable` reports show that a serving host cannot read them, the sentence is false for that host: correct the text the same day.

**Main passage for PR 1b-2.** The version in section 3 of the first addendum has the same fault. Replace "a copy on another web server is not moved: it is deleted when that server next starts a session for the workspace or is next redeployed, whichever comes first, or, if it cannot be checked then, at the first later redeploy that can check it." with:

> a copy on another web server is not moved if that server's next redeploy can tell that the copy is older than that deletion: the redeploy deletes it. That server normally deletes such a copy sooner if it starts a session for the workspace, but this is not guaranteed. If a redeploy cannot tell, for example because the copy was made only minutes before, it treats the copy like any other, and a later redeploy that can tell deletes it.

I read this passage again with the final PR 1b-2 diff (B1).

### D10. Who receives the recorded disconnect time

**What the code does.** The database lets only the service role read the column. The export runs with that role, selects every column of `workspaces`, and gives the row to the requester. It covers every workspace the requester belongs to, **and** every workspace for which an attestation names the requester as the invited person. So former members can receive the time too, including one recorded after they left. "Access: service role only" is therefore incomplete.

**Decision: correct the register, do not filter the export.**

- The value is one time. It names no person and no repository. Members can already see that the repository is disconnected.
- Members are already a recipient category for workspace metadata (PA-2 (d), DPD 2.3(u)).
- Leaving out this one column while the same row still gives the repository address would protect nobody.

**Register text.** In the 2026-12-29 PA-17 amendment, replace "**Access:** service role only. **Export:** included with the workspace row." with:

> **Access:** in the database, the service role only; no member can read it in the application. **Export:** the self-serve export includes it with the workspace row, so each current member receives it in their own export, and so does a former member whose membership attestation still names them, including a time recorded after they left. **Qualifies** the PA-2 statements that a working copy on another web host stays until that host's next redeploy: a session start there normally deletes it sooner, but not in every case, and the 2026-12-11 amendment can keep it longer.

In the same amendment, replace "**Recipients and transfers:** none new (Supabase, as PA-2 (d)/(e))." with:

> **Recipients and transfers:** no new category or transfer (Supabase and workspace members, as PA-2 (d)/(e)); former members only through the export described below.

The amendment is not in force until the PR merges, so it is corrected in place without a "Superseded" marker. This addendum is the record of the change. The quoted PA-17 text in the first addendum is superseded to the same extent.

**Published documents: no change for D10.** None of them says who can read this time, and the GDPR Policy (5.3) already describes the copy provided as including workspace data.

**Follow-up, not blocking.** The wider question is older than this PR: the export gives former members the *current* `workspaces` row, which includes `repo_url` and `github_installation_id` as they are today. Members cannot read `github_installation_id` in the application (migrations 079 and 174). File an issue to decide, for the whole row, which columns members and former members receive (Art. 5(1)(c), Art. 15(4)). Decide it before the first arms-length user joins a shared workspace.

### Both points: terms, notice and PR #14811

- **`TC_VERSION` stays 2.6.2.** The Terms do not change, so there is no bump and no re-acceptance.
- **No re-consent.** Neither processing rests on consent (Art. 6(1)(b)).
- **No separate notice to users.** There is no new purpose, category, recipient category or longer retention. The D9 text describes the existing rule more accurately, and the dated note at each passage is enough. DPD 13.2 (30 days) is not triggered.
- **PR #14811** (open draft) edits the same three documents, their mirrors, the register and `legal-doc-shas.ts`. A trial merge today conflicts in the Privacy Policy directly at the PP 7 sentence, in the GDPR Policy at another passage, in the register at two other rows, and in the hash file. The DPD merges cleanly. That branch still holds the old "until its next redeploy" sentence in all five places. Whichever PR merges second keeps the D9 text and its own additions, on both surfaces, re-pins the hashes and is read again.

### Verified, and not verified

- **Read in code:** `stale-workspace-copy.ts`, `workspace-copy-age.ts`, `workspace-disconnect-record.ts`, both dispatchers' calls, `deleteWorkspace`, migration 215, the export queries for `workspaces`, and the five sentences, which are identical in canonical and mirror.
- **Not verified:** creation times on the production volume, and whether any former member has received such a row.
- **For the CTO, not a legal condition:** the comment in `workspace-disconnect-record.ts` calls itself "the only reader of that column". The export reads it as well.

### For the owner

Nothing new.

## Addendum 3 (2026-12-29): the setup copy, final wording for PR #14945

Internal v1 ruling, 2026-12-29. Code read at worktree commit `1390cb36a8`, logs read the same day. This is draft material, not external counsel. **This addendum wins over Addendum 2.** Use only the texts below for D9 and D10. The D10 decision (correct the register, leave the export as it is) stands.

| Point | Ruling |
|---|---|
| Published sentence | **Replace it** in the five places with the text below |
| Register | **Two paragraphs**, below. One replaces the PA-17 amendment, one is new. |
| Deadline "before web-2 takes traffic" | **Not acceptable: web-2 already takes traffic.** New deadline: 2027-01-12 |
| Merging PR #14945 | **PERMITTED WITH CONDITIONS** (E1 to E3) |

### The assumption about web-2 is wrong

The CTO ruling assumes, without a live check, that only one web server takes user traffic. The records and the logs say otherwise:

- `cf-lb-overlay.yml` run 48387775795 (2026-12-09, `mode=serve`) set the pool weights to web-1: 1 and web-2: 1. The workflow has not run since. The default of 0 in `variables.tf` is not the live value.
- Better Stack shows live agent sessions on both hosts since then, on web-2 most recently on 2026-12-29 at 16:19 UTC.
- The orphan sweep counted 0 workspace folders in web-2's `/workspaces` until 2026-12-21 and has mostly counted 2 since that evening. On web-1 the count went from 10 to 8 to 9 the same evening. So web-2 now holds such folders.

A setup on one server and a disconnect on the other can therefore happen today. Whether it has happened is not measured.

### Published text

The setup copy is not a "working copy that agent sessions read and write", so Sections 5.7 (PP), 4.2 (DPD) and 2.2 (GDPR) do not cover it. It needs its own sentence. The texts are the same in canonical and mirror.

**PP 7** (`privacy-policy.md`). Replace:

```text
; a copy on another web server stays on that server's encrypted volume until that server next starts a session for the workspace or is next redeployed, whichever comes first, and deleting it does not overwrite freed disk blocks on that encrypted volume.
```

with the text below. Also remove the space before the old text, so that the full stop follows the preceding word directly:

```text
. A working copy on another web server can stay on that server's encrypted volume until that server is next redeployed, or longer in the cases described in Section 5.7; that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed. A separate copy of the repository, made by the web server that sets it up when you connect it and not used by agent sessions, is not removed by a redeploy: on another web server it has no fixed time limit and can stay until it is deleted there in another way, for example together with the account that alone owns the workspace. You can ask us to delete it at <legal@jikigai.com>. Deleting either copy does not overwrite freed disk blocks on the encrypted volume.
```

**DPD 2.3(ak)** (`data-protection-disclosure.md`). Replace:

```text
(a copy on another web server stays until that server next starts a session for the workspace or is next redeployed, whichever comes first).
```

with the text below. Also remove the space before the old text, so that the full stop follows the preceding word directly:

```text
. A working copy on another web server can stay until that server is next redeployed, or longer in the cases described in Section 4.2; that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed. A separate copy of the repository, made by the web server that sets it up when you connect it and not used by agent sessions, is not removed by a redeploy: on another web server it has no fixed time limit and can stay until it is deleted there in another way, for example together with the account that alone owns the workspace. You can ask us to delete it at <legal@jikigai.com>.
```

**DPD 10.3(b)** (`data-protection-disclosure.md`). Replace:

```text
(a copy on another web server stays until that server next starts a session for the workspace or is next redeployed, whichever comes first, and deleting it does not overwrite freed disk blocks on that encrypted volume).
```

with the text below. Also remove the space before the old text, so that the full stop follows the preceding word directly:

```text
. A working copy on another web server can stay until that server is next redeployed, or longer in the cases described in Section 4.2; that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed. A separate copy of the repository, made by the web server that sets it up when you connect it and not used by agent sessions, is not removed by a redeploy: on another web server it has no fixed time limit and can stay until it is deleted there in another way, for example together with the account that alone owns the workspace. You can ask us to delete it at <legal@jikigai.com>. Deleting either copy does not overwrite freed disk blocks on the encrypted volume.
```

**GDPR 3.7** (`gdpr-policy.md`). Replace:

```text
(a copy on another web host stays until that host next starts a session for the workspace or is next redeployed, whichever comes first).
```

with the text below. Also remove the space before the old text, so that the full stop follows the preceding word directly:

```text
. A working copy on another web host can stay until that host is next redeployed, or longer in the cases described in Section 2.2; that host normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed. A separate copy of the repository, made by the web host that sets it up when you connect it and not used by agent sessions, is not removed by a redeploy: on another web host it has no fixed time limit and can stay until it is deleted there in another way, for example together with the account that alone owns the workspace. You can ask us to delete it at <legal@jikigai.com>.
```

**GDPR 8.4** (`gdpr-policy.md`). Replace:

```text
(a copy on another web server stays until that server next starts a session for the workspace or is next redeployed, whichever comes first).
```

with the text below. Also remove the space before the old text, so that the full stop follows the preceding word directly:

```text
. A working copy on another web server can stay until that server is next redeployed, or longer in the cases described in Section 2.2; that server normally deletes it sooner if it starts a session for the workspace, but this is not guaranteed. A separate copy of the repository, made by the web server that sets it up when you connect it and not used by agent sessions, is not removed by a redeploy: on another web server it has no fixed time limit and can stay until it is deleted there in another way, for example together with the account that alone owns the workspace. You can ask us to delete it at <legal@jikigai.com>.
```

**Amendment note**, at all five places. Replace:

```text
*(Amended December 29, 2026, ref #14806: such a copy is now also deleted when that server next starts a session for the workspace.)*
```

with (use the merge date if it is later):

```text
*(Amended December 29, 2026, ref #14806: this passage previously said that a copy on another web server stays until that server's next redeploy. It now says that the server normally deletes a working copy sooner, when it starts a session for the workspace, that some working copies can stay longer, and that the separate copy made when the repository was connected is not removed by a redeploy.)*
```

**Main passage for PR 1b-2.** In the Addendum 2 version, "a copy on another web server is not moved" becomes "a working copy on another web server is not moved". I read it again with the final diff (B1).

### Register

**1.** Replace the whole 2026-12-29 PA-17 amendment with:

```text
**[2026-12-29 AMENDMENT (#14806; fires on the merge of PR #14945; void if unmerged): disconnect record.** `workspaces.repo_disconnected_at` holds the time a workspace's repository was last disconnected or replaced. **Purpose:** recognise a working copy of the earlier repository left on another web host, so that a session start there normally deletes it instead of opening it. In doubt nothing is deleted, so such a copy can be kept and opened. **Basis:** Art. 6(1)(b), as PA-2; it also serves Art. 5(1)(e). **Data subjects:** the workspace owner; for a solo workspace the row id is the owner's user id. **Recipients and transfers:** no new category or transfer (Supabase and workspace members, as PA-2 (d)/(e)); former members only through the export described below. **Retention:** overwritten at the next disconnect or change; cleared at account deletion where no member is left; otherwise kept with the workspace row. **Access:** in the database, the service role only; no member can read it in the application. **Export:** the self-serve export includes it with the workspace row, so each current member receives it in their own export, and so does a former member whose membership attestation still names them, including a time recorded after they left. Corrections of a stored address that do not change the repository do not set it. **Qualifies** the PA-2 statements that a working copy on another web host stays until that host's next redeploy: a session start there normally deletes it sooner, but not in every case, and the 2026-12-11 amendment can keep it longer.**]**
```

**2.** Add directly after it:

```text
**[2026-12-29 CORRECTION (#14806; describes existing processing and does not depend on the code in PR #14945): setup copy.** Repository setup (`provisionWorkspaceWithRepo`) clones the repository into `/workspaces/<workspaceId>` on the web host that handles it, on that host's persistent LUKS volume. While `GIT_DATA_STORE_ENABLED` is on (since 2026-11-05), agent sessions use a different folder, and nothing opens this clone after setup. **Data:** the repository content at the time of setup, including personal data in files and commits, and the git name and e-mail address configured for the user. **Retention:** no time limit. A redeploy does not remove it. It is removed by a disconnect or a new setup handled on that host, by a session start there that deletes an old working copy, or by erasure of the workspace (PA-39, on every serving host). A disconnect handled by another host leaves it in place. **Access and recipients:** no new recipient or transfer; not in the self-serve export, provided on request. **Status:** retention without a limit after a disconnect does not meet Art. 5(1)(e). It is an open defect, to be closed by 2027-01-12 (CLO ruling of 2026-12-29, Addendum 3; issue #<FOLLOW-UP>). Two web hosts have served user traffic since 2026-12-09 (`cf-lb-overlay.yml` run 48387775795), so the case can arise today; whether it has is not measured. **Qualifies** every PA-2 and PA-17 statement that repository copies on a web host end at a redeploy or at a disconnect.**]**
```

### The follow-up and its deadline

"Before web-2 takes traffic" has already passed, so it would never act as a limit. Keeping a disconnected repository without a time limit does not meet Art. 5(1)(e). It also contradicts the disconnect dialog ("Your workspace files will be removed"). Disclosing it makes the published text true, but does not make the retention acceptable.

- **F1. Deadline: 2027-01-12**, or earlier if one of these comes first: the first arms-length account, or `WORKTREE_CARRY_UNSAVED` set to `true`.
- **F2. Scope:** the CTO's four requirements, plus leftovers that already exist on both hosts. Disconnects before migration 215 left no recorded time, so these need another test, for example whether the clone's remote is still the workspace's repository.
- **F3. First step, within the same deadline:** count the leftover setup copies per host. Counts only, no id, path or address.
- **F4. When it closes,** remove the setup-copy sentence from the five places, or give the real limit, and close the register entry.
- **F5. If the date is missed,** come back to me before it passes. Draining web-2 stops new leftovers but removes none, and it needs the owner's go.
- **F6. A deletion request** for such a copy is answered within one month (Art. 12(3)), whatever the state of the follow-up.

This is not a personal data breach under Art. 33: nothing was disclosed, lost or altered without authority. It is excess retention on the same encrypted volume.

### Conditions for merging PR #14945

- **E1.** The CTO confirms or changes D8, D11 and D12 in writing, knowing that web-2 serves. All three were deferred on the wrong assumption. This is for the CTO to decide on engineering grounds. I need the answer because the published text describes the result.
- **E2.** The follow-up issue is filed with the F1 date, and the register paragraph carries its number.
- **E3.** The five texts change on both surfaces in this PR, and the three hashes are re-pinned. D9-2 (creation times must be readable on the production volume) still applies.

The PR need not wait for the follow-up. It shortens retention and replaces a sentence that is untrue today.

### Terms, notice and PR #14811

- **`TC_VERSION` stays 2.6.2.** No re-consent.
- **No separate notice and no waiting period.** The text corrects the description of existing processing; it does not change the processing. The dated note at each passage is enough. If an arms-length account exists at merge, ask me again.
- **PR #14811** still conflicts at the PP 7 sentence, elsewhere in the GDPR Policy, in the register and in the hash file. Whichever PR merges second keeps the texts above, re-pins the hashes and is read again.

### Verified, and not verified

- **Read in code:** the setup clone path, `deleteWorkspace`, the volume mounts, the orphan sweep and the git identity written at setup. I applied the five replacements to copies in memory: each old text occurs exactly once per surface.
- **Read live (counts only):** sessions and workspace folders per host. I did not read the load balancer itself.
- **Not verified:** whether any leftover setup copy exists, and the classes of accounts created since the 2026-12-09 read (0 arms-length then).
- **Corrects Addendum 2:** the PP, DPD and GDPR texts there, its register text, and its note that the redeploy is the ordinary limit for every copy.

### For the owner

Nothing to decide now. You would only be asked to drain web-2 if the follow-up misses 2027-01-12.

## Addendum 4 (2026-12-30): answers for PR #14944, and the register text

**PR #14944 may merge on my three answers, subject to the merge conditions at the end.** Internal v1 ruling, 2026-12-30. This is draft material, not external counsel. File it as Addendum 4 to the audit; where they differ, this one wins.

**Two corrections to what I was given or wrote earlier:**

- **Not everything is off at merge.** The carry step is. The `last-session` file and the session-start fast-forward go live, so the PR body must say so.
- **PA-8 does need a change.** My first ruling said it did not. New `--log-driver` flags in `ci-deploy.sh` fire re-verification triggers 2 and 4, and `scripts/lint-art30-reverification.sh` fails without a dated note. The text is in part C.

### 1. A doubtful copy that is proven saved

**Decision: CONFIRMED.** Doubt about age removes only the `disconnected` verdict. The ordinary finding then decides.

**Reason**

- S2 and S3 exist so that doubt never destroys work. A copy proven saved has no work to lose.
- Keeping it would break A11 and Art. 5(1)(e).

**Condition:** "proven saved" means this deploy's own finished `saved` verdict, unchanged at the recheck. A missing or malformed line means move.

**My planned public text has an error.** It says "a later redeploy that can tell deletes it". For a copy inside the 10-minute margin that never happens, because both times are fixed. In the text PR, replace "it treats the copy like any other, and a later redeploy that can tell deletes it." with:

> it treats the copy like any other: it deletes it if it holds nothing unsaved, and otherwise keeps it under this first exception until its work is saved, a later redeploy can tell, or you ask us to delete it.

**Dissent:** an unsaved copy inside the margin can stay in use under the new repository. S2 already accepts that.

### 2. The hash prefix in alerts

**Decision: CONFIRMED in substance, with different wording.** "At most the prefix" is not literally true, because the alert also carries a reason and a host. Use:

> An overdue-review or failed-move alert identifies the workspace only by the 8-character prefix of its keyed hash (`idHashPrefix`, as PA-39 (c)). Alerts sent by the host carry only the reason, host key, generation and count, with no id, path or hash.

**Reason:** it is the same pseudonym and the same recipient (Sentry), and it is needed to return a user's work.

**Conditions**

- Use `idHashPrefix`, never the unkeyed SHA-256 that names tombstones.
- Send at startup, then at most daily per copy.
- An alert for a carried copy whose owner is gone follows the same rule.

**Dissent:** none.

### 3. A setting that disappears after `true`

**Decision: keep the copies. Only an explicit `false` deletes them.** The binding rule:

> Once a host has run with `true`, only a deploy that reads exactly `false` may delete copies as before. Until such a deploy has completed its reap, every other value except `true`, including absent and `report`, is handled like an invalid value: nothing moves, every copy that is not of an erased workspace is marked and kept, and an alert fires before the reap.

**Reason**

- **User's loss:** it is silent and permanent. A missing value is a fault, not a decision to delete.
- **Published text:** it will promise that unsaved work is not deleted at a redeploy. A lost setting would break that at once.
- **Storage limitation:** the excess is temporary, on the same encrypted disk, and alerts at every deploy. Erased workspaces are still deleted.

No check runs in this state, so saved copies are kept too. "Unsaved copies kept" would not be accurate.

**Conditions**

- **Q3-1.** The record that the host ran `true` sits on the same encrypted volume as the copies, so that it survives a host replacement. It names no workspace.
- **Q3-2.** It is written before the first marker or move. If that fails, nothing moves and the invalid-value handling applies.
- **Q3-3.** If it cannot be read, it counts as present. Only a completed `false` reap removes it.
- **Q3-4.** `carry_setting_dropped` fires before the reap for absent, `report` and `false`.
- **Q3-5.** The setting is restored or set to `false` within 30 days of the first alert. Otherwise come back to me.
- **Q3-6.** Setting `false` after `true` needs the owner's typed go, and B5 applies.

**Effect on earlier conditions**

- **A1 and R1** now apply only to a host without the record. A host that never ran `true` still behaves exactly as today.
- **B5:** the emergency stop is now removing the setting, which destroys nothing.

  **Superseded 2026-12-30 (#14806):** true only on a host with the record file. On any other host, removing the setting deletes the kept copies at the next redeploy, see Addendum 8.
- **B8** stands: an older `ci-deploy.sh` ignores the record and deletes.
- **Guard row 24** gains a mutation: absent after `true` deletes a copy → RED.

**Planned public text:** replace "If a redeploy cannot move a copy, it leaves it where it was, on the terms of the second exception." with:

> If a redeploy cannot move a copy, or our setting for these moves is missing or invalid, it leaves copies where they were, on the terms of the second exception, including copies with nothing unsaved.

**Dissent:** each deploy in this state can leave another set of copies on disk. The CTO should watch disk use.

### 4. Fast-forward for every existing copy

- **Published text: no change.** I found no sentence in the three documents that says when a session loads saved work. There is no new purpose, data, recipient or retention.
- **Register: yes, one paragraph (part B).** `overlay-pending` can now also be set for an existing copy. That widens Exception 3 of the 2026-12-26 amendment (#14696): a marker written back after a member is removed.
- **Keep part B separate.** If task 3 ships alone by 2027-01-12, part B goes with it under that PR's number.
- **Condition:** the refusal alert carries at most `reason`, `phase` and `user_id_hash`.

### Final register text

**Where parts A and B go:** `knowledge-base/legal/article-30-register.md`, at the end of Processing Activity 2. They follow the 2026-12-26 amendment on the approved push (#14597, PR #14725), which ends "the log line or the end event gains an identifier.]". They come before the `---` above "## Processing Activity 3 — Subscription & Billing". This replaces "after the 2026-12-11 amendment" in my first ruling. Use the merge date if it is later.

**Parts A and B**

**Superseded 2026-12-30 (#14806):** the second amendment in the block below ("saved work loaded into an existing working copy", part B) is not in the register. It left PR #14944 and goes to #15006, see Addendum 5. Part A, and part C further below, apply only as changed by the later addenda.

```text
>
> **[2026-12-30 AMENDMENT (#14806, #12870 Phase 1b, PR #14944 — fires on the merge of PR #14944; void if unmerged): unsaved working copies carried across a redeploy.** **Status at merge: switched off.** The setting `WORKTREE_CARRY_UNSAVED` is absent, and a redeploy deletes and keeps exactly what the 2026-12-11 amendment describes. From the merge the application only writes the `last-session` file described below, and looks every 6 hours for carried copies, of which there are none until the setting is `true`. **Values of the setting.** `report`: a redeploy runs the check and logs counts only, and keeps nothing more. `true`: a redeploy moves each working copy that is not proven saved into the new storage generation on the same volume, where the application goes on using it, and deletes a copy proven saved and unchanged since. Any other value: no check runs and nothing moves; every copy that is not of an erased workspace stays in its earlier generation, and an alert fires. On a host that has run with `true`, an absent setting and `report` are handled like such a value until a redeploy with exactly `false` has completed its clean-up. An empty record file on the same volume, which names no workspace, shows that the host has run with `true`. **(b)** Within PA-2: avoid destroying a user's unsaved work at a redeploy. Basis as PA-2 (Art. 6(1)(b)); for former members and persons named in files, Art. 6(1)(f): the members' interest in keeping their shared work, balanced by unchanged location, access and recipients, the 30-day review and erasure on request. DPIA screening: not required (no Art. 35(3) case). **(c)** The whole working copy: repository content, uncommitted and git-ignored files (often credentials), checkpoint refs, stashes, the search index, and work of current and former members. **(d)/(e)** No new recipient or transfer. With `report` or `true`, a check reads each copy, without changing it, at each redeploy on each serving web host. No per-copy result leaves the host, only counts by outcome. An overdue-review or failed-move alert identifies the workspace only by the 8-character prefix of its keyed hash (`idHashPrefix`, as PA-39 (c)). Alerts sent by the host carry only the reason, host key, generation and count, with no id, path or hash. **(f)** A carried copy is kept until its work is saved, it is deleted after a review, or its workspace or account is erased. There is no fixed limit. It is reviewed after 30 days without a session, measured from a first-carried date that survives later moves. Copies that could not be checked are kept on the same terms until a later check proves them saved. A copy older than the last repository disconnect or change by more than 10 minutes is not carried but deleted, even if it has a `backup-pending` marker; where its age is in doubt, it is treated like any other copy. Also not carried: copies of erased accounts, other `backup-pending` copies (2026-12-11 amendment), `<gen>/claude`, `.orphaned-*`, `.dsar-export-*`, `.soleur-push`. A copy that could not be moved, or was kept because of the setting, stays in its earlier generation, where the application does not use it. If its workspace is erased, the first later redeploy that can delete it does so. **(g)** Same LUKS volume, `#8624` qualification unchanged. **(h)** The self-serve export is unchanged; it does not read a copy in an earlier generation, which is provided on request. **Working files.** In `<raw WORKTREE_ROOT>/.soleur-markers/<workspaceId>/`, all empty: `carried-<UTC time>` (when the copy was first carried); `last-session` (its file time is the last session start in that copy, by any member); `carry-stranded` (the move of this workspace's copy failed); and `carry-pending` or `carry-pending-live` with the redeploy's random id (that redeploy must not delete the copy; later redeploys ignore the marker). Only `last-session` is written while the setting has never been other than absent or `false`. The file names contain no user id, but for a solo workspace the folder name is the owner's user id, so these files are personal data. Purpose: the 30-day review, finding a copy that was not moved, and preventing loss during a redeploy. They go with the workspace's marker folder: at workspace or account erasure, at a repository disconnect handled by that host, or with their storage generation. With `report` or `true`, the check also writes result files holding workspace ids and outcomes, and temporary index copies that can hold file names, in a `0700` folder on the encrypted volume. They exist only during the deploy step and are deleted when it ends; a later deploy removes what a crash leaves behind. None of these files leaves the host. **Qualifies** every PA-2 statement that a working copy or its search index is deleted at the next redeploy, and the statement in the 2026-12-11 amendment that only `backup-pending` copies are kept. **Re-open triggers of the 2026-12-11 amendment:** the check, the new markers and the removal of a `backup-pending` marker from a leftover copy were assessed in the CLO ruling of 2026-12-29 and its addenda. `report` needs no change to the published documents. Before `true` is set, the Privacy Policy, Data Protection Disclosure and GDPR Policy are changed together. **Re-open triggers:** a per-copy result leaves the host; a marker gains content; other `backup-pending` copies are moved; a host that has run with `true` deletes copies under any value other than `true` or exactly `false`; the setting stays missing or invalid for more than 30 days on such a host; the setting is switched off after `true`; Phase 4 goes live or is not live by 2027-06-30; first arms-length user.]
>
> **[2026-12-30 AMENDMENT (#14806, PR #14944 — fires on the merge of PR #14944; void if unmerged; does not depend on `WORKTREE_CARRY_UNSAVED`): saved work loaded into an existing working copy.** While `GIT_DATA_STORE_ENABLED` is on, a session start in a valid existing working copy also fetches that user's own saved work from the git-data store (PA-36) and fast-forwards the copy to it. Before this change only a fresh clone did so. **(b)** Within PA-2's existing purpose and basis: show the user their latest saved work, because two web hosts serve users and a copy on one can be older than work saved from the other. **(c)** No new category. The step never overwrites edited, staged, untracked or git-ignored files; it refuses instead. **(d)/(e)** No new recipient or transfer. If the step is refused, fails, or finds that the two versions have diverged, an `overlay-pending` marker is set, the user sees the existing notice, and an alert carries at most `reason`, `phase` and `user_id_hash` (PA-8). **(f)** Retention of the copy is unchanged. The marker is removed as part (f) of the 2026-12-11 amendment says. **Qualifies** Exception 3 of the 2026-12-26 amendment (#14696): a session start in an existing copy, not only one that is still cloning, can write that marker after its user was removed or deleted. The residual and its cure (#14711) are unchanged. **Re-open triggers:** the step reads another member's saved work; it overwrites a local file; the alert gains an identifier.]
```

**Part C goes** at the end of the PA-8 retention cell. It follows "What the container logs is new and is recorded in (c)." and comes before the closing `|`. It must state what the final code does, so correct the container count if it differs. Keep the date as a separate word, because the lint looks for one.

```text
 **[Re-verified 2026-12-30 (#14806; takes effect on the merge of PR #14944; void if unmerged).]** Triggers 2 and 4 were reviewed against the code. Trigger 2: `ci-deploy.sh` gains containers for the carry step (PA-2 amendment for PR #14944), each with `--log-driver none`, so their output reaches neither the host journal nor Better Stack. The four `--log-driver journald` sites are unchanged, and none sets `--log-opt`. Trigger 4: the new containers have no restart policy and are removed when they end. With `report` or `true`, the host logs one line of counts per redeploy, with no id, path or hash. Result: driver, sinks and retention are as recorded above.
```

### Conditions for merging

- **M1.** I read parts A to C again with the final diff. The register may not say anything the code does not do.
- **M2.** Q3-1 to Q3-4 are built and tested.
- **M3.** The PR body names the two parts that are live at merge.
- **M4.** PR #14811 also edits the register. Whichever merges second keeps both texts.

### Verified and assumed

**Read in this worktree**

- **Verdict code:** `worktree-carry.ts` (uncommitted) and its test follow my answer to question 1.
- **Age rule:** `classifyCopyAge` compares two fixed times, which is what makes the margin permanent.
- **Prefix:** `idHashPrefix` is keyed; the tombstone name is not.
- **Marker folder:** `deleteWorkspace` removes it, also at a disconnect.
- **Saved-work fetch:** today it runs only after a fresh clone and names only the user's own saved work.
- **Containers and lint:** the current `--log-driver` sites, and the trigger lint's rules. I did not run the lint.
- **GitHub, today:** #14945 is merged; #14949, #14950, #14711 and #14712 are open.

**Assumed, not built yet**

- The shell helper, the setting parser, the markers and the 6-hourly loop.
- The fast-forward for existing copies, and the new containers and their flags.
- `last-session` being written while the setting is absent.

**Not checked:** live settings, and creation times on the production volumes.

**For the owner:** nothing new now. After `true`, switching to `false` will need your typed go.

## Addendum 5, 2026-12-30: the review of PR #14944

By the CLO agent, in two reads on 2026-12-30. Written down by the lead. It supersedes Addendum 4 on part B and on the fast-forward going live with
PR #14944: the CTO moved that step to its own PR (`cto-ruling-pr-1b-2-review.md`, C8), #15006, due 2027-01-12.

### Decisions

1. **Part B is not in the register now.** Part A stands alone, and part C still matches the code. Live at merge are only `last-session` and the
   6-hourly look.
2. **A copy whose owner is gone may lose its `backup-pending` marker** (CTO ruling C10). `gone` needs a definite answer of the database that neither
   the account nor any member exists. An error or an unclear answer never gives it. The published text already promises this deletion.
3. **The result files may hold** the creation time and inode number of a leftover folder, and a hash of file metadata for a saved copy (C9).
4. **An older copy may stay where it is** (C11). A session does not resolve it, because it works in the other copy. Hence a new condition for `true`:
   - **B9.** A procedure is in place to return such a copy to the workspace's owner, or to delete it, within 30 days of the first alert.
5. **Data Protection Disclosure, section 5.3(a).** Add: "small empty status files kept beside a workspace's working copy (when a session last started in
   it, and whether saved work could be loaded or saved; provided on request)". It goes with the text PR or with #15006. The date 2027-01-12 binds
   the sentence itself: if both are later, it ships alone by then.
6. **Finding a workspace by 8 characters of its hash** may be in the runbook. If more than one matches, or host and time do not confirm the match, nobody
   is written to.

### M1

Met once the CLO's replacements are in the register exactly as written. Of the twelve replacements of the first two reads, six were put in the register on 2026-12-30: the failed-erasure alert, the content of host alerts, the host's log line (PA-8), what happens to the marker files at account deletion, what `last-session` records, and the self-serve export. Five were for part B and go to #15006. One, on `carry-stranded`, was replaced by the third read. The third read's four, below, were also put in; the fourth read replaces the last two of them and changes the alert's name:

> With `true`, a finding by that redeploy's check that neither the account nor any member exists is enough, without an erasure record, and it also removes a `backup-pending` marker.

> where a workspace has several copies, all except the one in the generation that the stopped application used or, if that generation has none, the newest one (if it is not known which generation that was, none of them is carried)

> or another copy of the same workspace took precedence

> A later redeploy can move it if no other copy takes precedence by then. An alert about a copy that was not moved comes at the application's start and then at most daily. Before `true` is set, a procedure is in place to return such a copy to the workspace's owner, or to delete it, within 30 days of the first alert.

The six of the first two reads:

> An overdue-review, failed-erasure or failed-move alert identifies

> carry only the reason, host key, release, generations, counts and fixed technical values (such as the setting's state or an exit code), with no workspace id, path or hash.

> Whenever the carry step is not off, the host logs one line of counts per redeploy, with no id, path or hash. If Docker refuses a check container, the host also logs Docker's redacted message, which can name a storage generation's path but no workspace.

> They go with the workspace's marker folder: when the workspace is erased, at a repository disconnect handled by that host, or with their storage generation. Account deletion erases the workspace only if no other member is left. Otherwise these files stay with the working copy, whose folder has the same name; if the workspace began as the deleted person's own, that name is still their user id.

> (its file time is the last start of a session in that existing copy, by any member; the session that creates the copy and support sessions are not recorded)

> None of these files leaves the host. They are not in the self-serve export and are provided on request.

Any other change to part A or part C, or to the code they describe, needs another read.

### Part B, draft for #15006

Not final. The CLO reads it again with that PR. It names the wrong PR, its sentence on when the marker is removed has to be the narrower one ("…says, and also by a
session start that has compared the copy with the user's saved work and found nothing newer, or has loaded it, unless a `soleur-store-tip-*` branch is
present."), and "never overwrites" is false for a deletion that was not committed.

```text
> **[2026-12-30 AMENDMENT (#14806, PR #14944 — fires on the merge of PR #14944; void if unmerged; does not depend on `WORKTREE_CARRY_UNSAVED`): saved work loaded into an existing working copy.** While `GIT_DATA_STORE_ENABLED` is on, a session start in a valid existing working copy also fetches that user's own saved work from the git-data store (PA-36) and fast-forwards the copy to it. Before this change only a fresh clone did so. **(b)** Within PA-2's existing purpose and basis: show the user their latest saved work, because two web hosts serve users and a copy on one can be older than work saved from the other. **(c)** No new category. In a shared workspace all members use one copy per host. It is brought up to the saved work of the member who starts the session, so the others can then read that work there, including commits not yet on GitHub, as they already can after a fresh clone. The step never overwrites edited, staged, untracked or git-ignored files; it refuses instead. **(d)/(e)** No new recipient or transfer. If the two histories cannot be compared, the step first fetches more of the repository's history from GitHub. If it is refused, fails, or cannot show that one version contains the other, an `overlay-pending` marker is set, the user sees the existing notice, and an alert carries at most `reason`, `phase` and `user_id_hash` (PA-8); a refused or failed membership check, or a host-key fault, is reported as before instead, with the keyed user and workspace hashes those reports can hold (PA-8). **(f)** Retention of the copy is unchanged. The marker is removed as part (f) of the 2026-12-11 amendment says, and also by a session start that finds nothing newer to load or loads it, unless a `soleur-store-tip-*` branch is present. **Qualifies** Exception 3 of the 2026-12-26 amendment (#14696): a session start in an existing copy, not only one that is still cloning, can write that marker after its user was removed or deleted. The residual and its cure (#14711) are unchanged. **Re-open triggers:** the step reads another member's saved work; it overwrites a local file; this step's `git-data-unavailable` alert gains an identifier.]
```

## Addendum 6, 2026-12-30: the review of the fixes

By the CLO agent, a fourth read on 2026-12-30, on the code of CTO rulings C13 to C18 (`cto-ruling-pr-1b-2-fixes.md`). Written down by the lead.

### Decisions

1. **M1 is met** with the replacements below in the register exactly as written. They are, since 2026-12-30. Part C still matches the code and does not change.
2. **Going back from `true` to `false`** deletes every unsaved copy without `backup-pending`, so B5 applies in full. The runbook has the conditions. If `backup_pending` stays
   above 0, the CLO decides before the go.
3. **B9 still fits**, with the clarification below.
4. Another read is needed for any other change to part A or part C, or to the code they describe.

### The replacements in part A

> A later redeploy with `true` can move it, except where another copy of the same workspace took precedence over it (for this rule the newest one, if it is not known which generation the stopped application used). Such a copy is marked `carry-older` and is no longer moved. While the setting is not `false`, it stays until it is returned or deleted under the procedure below, a check proves it saved, or its workspace is erased or its repository disconnected or changed.

> After a redeploy with `true`, or one that keeps copies because of the setting, the application alerts about each workspace with a copy that stayed in an earlier generation, also a `backup-pending` one, at its start and then at most daily. If such a redeploy cannot read a generation, a working copy's entry or a copy's marker folder, or ends before the markers of every copy are written, it deletes nothing, and the host alerts without naming a workspace. If the new application does not start, the next such redeploy writes these markers again.

> `carry-stranded` (a copy of this workspace stayed in an earlier generation, for any reason; if the step is interrupted, it can also remain for a copy that was moved); `carry-older`, in the earlier generation (another copy of the same workspace took precedence over this one, so no later redeploy moves it); and `carry-pending`

> finding a copy that was not moved, keeping an older copy from hiding newer work, and preventing loss during a redeploy.

> An overdue-review, failed-erasure or not-moved alert identifies

> **Values of the setting.** Absent or exactly `false`: a redeploy deletes and keeps what the 2026-12-11 amendment describes. `report`:

> Any other value, also an empty one or one set twice, or `true` when the record file named below cannot be written: no check runs and nothing moves;

> Before `true` is set, a procedure is in place to return such a copy to the workspace's owner, or to delete it, within 30 days of the first alert, unless a redeploy has moved it or a check has proved it saved by then. For a copy kept because of the setting, the setting is corrected first, within the same 30 days. A `backup-pending` copy stays under the 2026-12-11 amendment.

## Addendum 7, 2026-12-30: which copy decides after an earlier deploy

By the CLO agent, a fifth read on 2026-12-30, on the code of CTO rulings C19 to C23 (`cto-ruling-pr-1b-2-final.md`). Written down by the lead. It supersedes the matching quotes in
Addenda 5 and 6. M1 is met with these three in part A exactly as written. They are, since 2026-12-30. Part C still matches the code. Any other change to part A or part C, or to
the code they describe, needs another read.

> the newest one by generation name that is not marked `carry-older` (if it is not known which generation that was, none of them is carried, unless exactly one is without that marker)

> (for this rule the newest one by generation name without a `carry-older` marker, if it is not known which generation the stopped application used). Such a copy is marked `carry-older` and is no longer moved, unless the application has used its generation again: the next redeploy with `true` then removes the marker, and this copy takes precedence.

> so no later redeploy moves it, unless the application has used its generation again)

Confirmed the same day in a sixth read: the word `mounted=known` or `mounted=unknown` in the host's log line needs no change of part C.

**Superseded 2026-12-30 (#14806):** `mounted` now holds the name of the storage generation, or `unknown`. Part C is changed, see Addendum 8.

## Addendum 8, 2026-12-30: after the last panel

By the CLO agent, a seventh read on 2026-12-30, on the code of CTO rulings C24 to C31 (`cto-ruling-pr-1b-2-panel.md`). Written down by the lead. It supersedes the matching quotes in
the addenda before it.

### Decisions

1. **M1 is met** with the replacements below in the register exactly as written. They are, since 2026-12-30.
2. **Only a host with the record file has run with `true`.** On another host, a corrected or removed value deletes the kept copies at the next redeploy. The published text describes
   that today, so the record is not required for an invalid value.
3. **An erasure between the check and the stop of the old app** is accepted as a residual. The copy has to be deleted within one month of the deletion request.
4. **An invalid value does not keep the copies of an erased workspace.** The register sentence on it stands.
5. **The sentence for section 5.3(a) of the Data Protection Disclosure** and its date, 2027-01-12, also go into issue #15006.
6. Another read is needed for any other change to part A or part C, or to the code they describe.

### The replacements in part A

> and deletes a copy proven saved and unchanged since, except one with a `backup-pending` marker.

> An empty record file on the same volume, which names no workspace, shows that the host has run with `true`. In this amendment, a host has run with `true` only while that file is there; if that cannot be read, it counts as there. On any other host, the next redeploy with an absent setting, `report` or `false` deletes the copies that had been kept because of the setting, except those with a `backup-pending` marker, as the 2026-12-11 amendment describes.

> On a host that has run with `true`, and while the setting is not `false`, it stays until

> also a `backup-pending` one unless the check proved it saved, at its start

> If its workspace is erased, the first later redeploy that can delete it does so. A workspace that is erased after a redeploy has checked its copy, and before the application stops, still counts in that redeploy as one with an owner. Its copy in an earlier generation is then moved and erased by the application's review, normally at its start, or it stays until the next redeploy with `true` whose check finishes. Either way it has to be deleted within one month of the deletion request.

### The replacement in part C

> Whenever the carry step is not off, the host logs one line of counts per redeploy, which also names the storage generation that the stopped application used, if known. Each alert that the host sends for this step is logged as well, with no more than the alert holds (PA-2 amendment, (d)/(e)); one found while no application runs is logged at once and again when it is sent. None of these lines holds a workspace id, path or hash.

## Addendum 9, 2026-12-30: after the second panel

By the CLO agent, eighth read, on HEAD 5d13b0f73d plus the uncommitted changes (CTO rulings C32 to C43). It supersedes the matching quotes in the addenda before it.

**M1 is not met as the text stands. It is met once E1 and E2 are in the register exactly as written, and the code is committed exactly as it now stands.**

### Decisions

1. **The new clause in part A: OK as written.** The one-month limit has to cover it too, because a folder that stays unreadable would keep the copy without end (E2).

   I also found a second case. If the result of the check cannot be read (`verdict()`, C32), the copy counts as `unread` and gets the live mark, which outweighs an erasure record. So a workspace erased earlier can also count as one with an owner (E1).
2. **Part C, first check: OK.** Only `carry_check_generation` logs Docker's message.
3. **`recorded=`: OK, no word needed.** It is a "fixed technical value" under (d)/(e), and it names no person or workspace.
4. **C35: OK.** I tried `stat` on made-up paths:
   - A closed folder, a loop of links and a file in the folder's place all count as "there".
   - A missing file or folder counts as "not there".
   - An unmounted volume also counts as "not there", but the clean-up refuses to run then.
5. **Runbook: consistent with B1 to B9 and the 30 days, with two gaps.**
   - `recorded=1` can also mean "could not be looked up". On a host that never had `true`, a later look-up can then say 0, and the kept copies go (F1, F2).
   - You need not ask me what to write to owners. F3 and F4 give the text.
6. **Published text: no sentence becomes untrue at merge.** With the setting absent or `report`, `CARRY_ID` is empty and the new branches of the clean-up do not run.
   - **While an invalid value lasts,** this sentence is untrue: "The application deletes each server's working copies and conversation-resume records when it is redeployed" (PP 5.7, DPD 4.2, GDPR 2.2). That is not new, and it is why the value is read back before `report`.
   - **With `true`,** this sentence would be untrue for the cases in E1: "is deleted at the latest at the first redeploy after the workspace, or the account that alone owns it, is deleted" (same sections). G1 repairs it.

### Conditions for the merge: register, PA-2 (part A)

**E1.** Replace: "A workspace that is erased after a redeploy has checked its copy, and before the application stops, still counts in that redeploy as one with an owner."
> A workspace that is erased after a redeploy has checked its copy, and before the application stops, still counts in that redeploy as one with an owner; so does an erased workspace if the result of that check cannot be read.

**E2.** Replace: "Either way it has to be deleted within one month of the deletion request."
> In each of these cases, also that of the unreadable marker folder, the copy has to be deleted within one month of the deletion request.

### Conditions for the first value other than absent or `false`: runbook

They are due before `report`, because a typo in `report` is the likely way into this state.

**F1.** Under "The emergency stop", replace: "Only `recorded=1`, with no later `false` deploy or new volume, protects the copies"
> Only `recorded=1` on a host that has had `true`, with no later `false` deploy or new volume, protects the copies

**F2.** In "A copy that was not moved", replace: "After a missing or invalid setting with `recorded=1`, correct that first"
> After a missing or invalid setting with `recorded=1` on a host that has had `true`, correct that first

**F3.** Under "The emergency stop", replace: "for at most 30 days from the first alert, and ask the CLO what to write to owners."
> for at most 30 days from the first alert. If they cannot all be returned by then, ask the CLO before that day. Write to owners as in "A copy that was not moved".

**F4.** In "A copy that was not moved", replace: "or the value is invalid with `recorded=0` (then the CLO decides what to write),"
> or the value is invalid and the copies are not protected (see "The emergency stop"; then use the text at the end of this section),

Add at the end of that section:
> If the copies are not protected, write: "Files that you had not saved are still on our server, but not in the workspace that you see now. We can return them to you until <30 days from the first alert>. After that date we may delete them. Please tell us whether you want them back or deleted. Disconnecting, changing or reconnecting the repository, or deleting the workspace, also deletes them, and you remain free to do so."

**F5.** After the paragraph that starts "`generation_retained_backup_pending` can come with these", add:
> If its `delete_failed_count` is above 0, a copy of an erased workspace may have stayed: file a P1 issue. Such a copy has to be gone within one month of the deletion request.

### Condition for `true`: published text (task 1b.16)

**G1.** Add to the main passage in all three documents, directly after "is deleted at the latest at the first redeploy after the workspace, or the account that alone owns it, is deleted.":
> If a workspace is deleted while a redeploy is running, or a redeploy cannot read the result of its check, that redeploy can leave a copy of the deleted workspace on the server. We delete it within one month of the deletion request.

I read this again with the final text under B1. B1 to B9 stay as they are.

### Neither

Part C, `recorded=`, C35, C37 to C43 and the ADR need nothing further from me.

### Another read

It is needed for any other change to part A or part C, or to the code they describe. F1 to F5 need none.

### Not verified

- Tests and lint: none run.
- The behaviour of `stat` in the hosts' own environment.
- Who owns the `worktree-flush` folder on the hosts. If the deploy user may not read it, an absent setting would be handled as "keep".
- The PR body (M3), GitHub state, live settings and volumes.

**State, 2026-12-30, by the implementing session:** E1, E2 and F1 to F5 are in the register and the runbook. G1 is in task 1b.16. On the owner of the `worktree-flush` folder: the count and the
carry step run in the same script as the same user, which creates the folder, so that user can read it.

## Addendum 10, 2026-12-30: after the third panel

By the CLO agent, ninth read. The carry code at HEAD b48400509c is the code of my eighth read. This addendum supersedes the matching quotes in the addenda before it.

**M1 is met once H1 to H5 are in the register exactly as written.** H4 goes in only if change (a) is built. I put H1 to H5 in this PR because the register is signed at merge; none of the present sentences is false while the setting is absent.

### Decisions

1. **Letter for unprotected copies:** the findings are right, and F4 was my error. Your text is OK with one change: "it stays until that date" promises too much (J4).
2. **The ordinary letter has faults too.** The copy may hold nothing unsaved. Disconnecting deletes it only at a later redeploy, not at once. J3 replaces it.
3. **B9 before `report`: OK.** It is now due before the first value other than absent or `false` (H1, J1, J3).
4. **Which letter: not as proposed.** Protection alone would send the wrong letter with `true` and `recorded=0`, where the value stays and the copies are kept.

   On a host that never had `true`, with the setting absent or `report`, no letter goes out. The next deploy can delete the copy at any time, as the published text says, so a date would be a false promise (J2, J3).
5. **LC5-1: right in substance.** H2 also covers an owner who asks for deletion or does not answer.
6. **LC5-2: OK,** with a slightly narrower wording (H3).
7. **The planned code changes:**

| Change | Register |
|---|---|
| (a) erasure records unreadable, no clean-up | needs H4; H5 covers the limit |
| (b) verdict file not found out, `unread` | covered by E1 |
| (c) cause word | covered by "fixed technical values" |
| (d) old verdict folder ends the step | covered by "ends before the markers of every copy are written" |

**No further read is needed** if (a) to (d) are built exactly as you describe them, and with `report`, absent or `false` the clean-up still runs as it does now. Otherwise "`report` … keeps nothing more" would be untrue. If the CTO decides differently on any of them, I read again.

### Conditions for the merge: register, PA-2 (part A)

**H1.** Replace: "Before `true` is set, a procedure is in place to return such a copy"
> Before the setting first gets a value other than `false`, a procedure is in place to return such a copy

**H2.** Replace: "For a copy kept because of the setting, the setting is corrected first, within the same 30 days."
> For a copy kept because of the setting, the setting is corrected first on a host that has run with `true`. On any other host, the copy is first returned or, if its owner asks for that or does not answer, deleted. Both are done within the same 30 days.

**H3.** Replace: "or it stays until the next redeploy with `true` whose check finishes."
> or it stays until the next redeploy that deletes it because of its erasure record, or one with `true` whose check finishes.

**H4, only with (a).** Replace: "If such a redeploy cannot read a generation, a working copy's entry or a copy's marker folder,"
> If such a redeploy cannot read a generation, a working copy's entry, a copy's marker folder or a folder of erasure records,

**H5.** Replace: "In each of these cases, also that of the unreadable marker folder, the copy has to be deleted within one month of the deletion request."
> In each of these cases, and whenever a redeploy deletes nothing or cannot read a marker folder, the copy of an erased workspace has to be deleted within one month of the deletion request.

### Conditions for the first value other than absent or `false`: runbook

**B9, new version.** Before that value is set, a procedure is in place to return a copy that was not moved to the workspace's owner, or to delete it, within 30 days of the first alert. It also covers deletion at the owner's request.

**J1.** Under "Each change needs the owner's typed go", replace: "- `report`. Before the first deploy with it,"

> - `report`, after the procedure of CLO condition B9 exists (see `true`). Before the first deploy with it,

**J2.** In the row `carry_setting_dropped`, replace: "If this host never had `true`: a P1 issue for the volume, and leave the setting as it is."
> If this host never had `true`: a P1 issue for the volume, and leave the setting as it is. The next deploy can delete the kept copies, as it did before this step existed. Write no letter.

**J3.** In "A copy that was not moved", replace the whole paragraph that starts "Within one working day":
> Within one working day, unless a deploy has moved the copy by then, write to the owner of the workspace. Which letter depends on the setting:
>
> - `true`, or any other state in which the copies are protected (see "The emergency stop"): the first letter.
> - An invalid value, and the copies are not protected: the second letter.
> - Absent or `report` on a host that never had `true`: no letter.
>
> There is no tool for the return yet: condition B9 has to be met before the first value other than absent or `false`. If a copy stays before that, ask the CLO before you write.
>
> First letter (CPO condition 5 for `true`): "After an update of our server, your workspace may look empty or older than you left it. An earlier copy of it is safe on our server. It may hold files that you had not saved. We will return it to you or, if you prefer, delete it: please tell us which. If a later check shows that it holds nothing unsaved, an update deletes it, together with any files that git ignores. If you disconnect, change or reconnect the repository, or delete the workspace, a later update also deletes this copy. You remain free to do so."

**J4.** Replace the whole paragraph that starts "If the copies are not protected, write:":
> Second letter. No check ran, so owners of saved copies get it too: "Because of a fault on our side, your workspace may look empty or older than you left it. An earlier copy of it is still on our server. It may hold files that you had not saved; we have not checked. We can return it to you until <30 days from the first alert>. After that date we may delete it. Please tell us whether you want it back or deleted. If you delete the workspace, our next update deletes this copy. Disconnecting or changing the repository does not delete it now; if you want it deleted, please ask us."

### Condition for `true`: published text (task 1b.16)

G1 stays. **G2.** Add directly after G1, in all three documents:
> If a redeploy cannot complete a step that has to come before its deletions, it deletes nothing from the server's earlier storage, conversation-resume records included. We are alerted at once, and the first later redeploy that can complete that step deletes what is due.

The planned text covers only working copies in that case, not conversation-resume records. I read G1 and G2 again with the final text (B1).

### Neither

Part C needs no change. The runbook's shorter statements on when an erased copy goes may stay: they only name the later date.

### Another read

It is needed for any other change to part A or part C, or to the code they describe. J1 to J4 need none.

### Not verified

- Changes (a) to (d): not built yet, so I judged your description.
- Tests and lint: none run.
- The PR body (M3), GitHub state, live settings and volumes.
- Whether the CTO and the CPO agree with B9 before `report` and with the first letter, which carries out CPO condition 5.

**State, 2026-12-30, by the implementing session:** H1 to H5 and J1 to J4 are in the register and the runbook. G2 is in task 1b.16. Changes (a), (b) and (d) are built as described; (c) is a
condition for `true` (CTO ruling C47).

### Confirmation (tenth read, 2026-12-30, by the CLO agent, on the working tree above b48400509c)

1. **Runbook: OK.** The three cases of "The emergency stop" (CTO ruling C52) replace F1 and F3, and the clause in "A copy that was not moved" replaces F2. They are stricter: a missing line now
   counts as not protected. The list of letters gets a last bullet, due before the first value other than absent or `false`: "Any other case: ask the CLO before you write."
2. **E1 covers "could not be looked up".**
3. **`report` without counts** needs no word in part A or part C.
4. **M1 is met** with the register and the code as they stood in the working tree. Part C is unchanged and still right.
5. **B9 stays due before the first value other than absent or `false`.** C56, which would allow it later, does not apply.
6. The cause word (c) may be added later as C47 describes it, without another read. Any other change to part A or part C, or to the code they describe, needs one.

Not verified: tests and lint; whether the 90-day log search returns every line, to be checked before `report`; the PR body (M3), GitHub state and live settings.

## Addendum 11, 2026-12-31: what task 1b.16 publishes (PR #15058)

Internal v1 ruling, 2026-12-31, draft material, not external counsel. File it as **Addendum 11** in this PR. Where it differs from earlier addenda, it wins.

**Decision: option C.** Publish now: a short advance notice without a date, the search-index sentences and the 5.3(a) item. **Held back:** the detailed rules in M, plus G1 and G2, until the PR that states the start date.

### Where the brief is wrong or incomplete

- **Note position:** in all three documents a "Superseded December 8, 2026" blockquote follows the December 3 `**Amended:**` paragraph. The new note goes after that blockquote.
- **Passage notes:** PP 13 promises a dated note at each corrected passage. My "Published wording" table gave none for the search-index sentences. See answer 3.
- **What stays today:** more than `backup-pending` copies. Copies also stay when markers cannot be read or a deletion fails. The published passage already says so.
- **My table missed one phrase** in DPD 2.3(ak) (row 5 in answer 3).

### 1. Main passage, G1, G2

**Reasons for holding the detail back**

- G1 and G2 qualify a check that does not run yet. Published now, they would read as loosening today's erasure promise.
- The detail describes failure cases of code that #14950, #15006 and C47 may still change.
- Art. 12(1) asks for concise text.

**The existing passage stays word for word**, including "One exception applies from December 13, 2026". It is true with the setting absent. The notice goes at the end of the entry, because inserting it earlier would break "those copies" in the "Historically" sentence.

**Notice N.** Identical in all three documents, no `<X>`/`<Y>`. Add it, after one space, in PP 5.7 and GDPR 2.2 at the end of the line, and in DPD 4.2 directly before the space and `| Contract performance (Article 6(1)(b)) | [Hetzner DPA]`:

```text
**Unsaved work at a redeploy (advance notice, not in effect yet):** A working copy can hold changes or commits that our repository store does not hold. Until we state a start date here, a redeploy deletes them together with the working copy, except as described earlier in this entry. We plan to change this, and we may still alter or drop the plan. From the start date, a redeploy would keep a working copy with such unsaved work, on the same encrypted volume, and the application and the workspace's members would normally go on using it. The whole copy would be kept, including the search index, work of other or former members of the workspace, and files that git ignores, such as `.env` files, which often hold passwords or keys. There would be no fixed time limit: the copy would be kept until its work is saved to the repository store, we delete it after a review, its repository is disconnected or changed, or the workspace, or the account that alone owns it, is deleted. We would review a copy after 30 days without the workspace being used, and write to the workspace's owner before deleting it. We will state the start date here, together with the full rules and their exceptions, before the change takes effect. Before that, we may run only the check that the change needs: at a redeploy it reads the working copies and counts them, and it does not change which copies are kept. *(Added <MERGE DATE>, ref #14806.)*
```

The last sentence covers `report`, so `report` needs no further text.

**Pointer P.** Add at the end of the line in PP 11 (`<Z>` = 5.7) and DPD 6.4 (`<Z>` = 4.2):

```text
**Unsaved work at a redeploy:** Section <Z> gives advance notice of a planned change, not in effect yet, under which a redeploy would keep a working copy that holds unsaved work. *(Added <MERGE DATE>, ref #14806.)*
```

### 2. Is the assembled passage right?

**It merges my addenda correctly, but it is not right against the code with `true`.** Corrections:

| Point | Code | Fix in T below |
|---|---|---|
| Several copies of one workspace | At most one moves: the one in the generation the old app used, otherwise the newest. The others stay (`carry-older`) | Added |
| `backup-pending` | Not moved, even if saved | Named as not moved |
| Terms of the second exception | They say a copy "whose last save did not fail" is deleted later. That contradicts the first exception | T prevails; the terms are no longer borrowed |
| Missing or invalid setting | "Missing" keeps copies only on a host with the record file | Limited to such servers |
| Disconnect | Also applies to copies in earlier storage on the same server | Widened |
| Erased workspace | Not moved, but can stay in the G1 cases and if markers cannot be read | G1 widened |

**Text T, for the start-date PR only.** It replaces N in the three places:

```text
**Unsaved work at a redeploy (from <DATE>):** A working copy can hold changes or commits that our repository store does not hold. From <DATE>, a redeploy moves such a copy into the server's new storage on the same encrypted volume instead of deleting it, and the application and the workspace's members go on using it as before. The whole copy is kept, including the search index, any work of other or former members of the workspace, and files that git ignores, such as `.env` files, which often hold passwords or keys. A copy with nothing unsaved is still deleted, together with any ignored files in it; ignored files alone do not cause a copy to be kept. If a redeploy cannot read a copy or cannot finish this check, it can keep every working copy on that server, including copies with nothing unsaved, and a later redeploy that can check them deletes those. There is no fixed time limit: each redeploy checks a moved copy again, and it is kept until its work is saved to the repository store, we delete it after a review, or it is deleted for a reason given below. We review any moved copy after 30 days without the workspace being used, and we write to the workspace's owner before we delete one. Some copies with unsaved work are not moved and stay in the server's earlier storage, where the application does not use them: a copy whose last save failed, to which the exception of December 13, 2026 continues to apply; a copy of a workspace of which the server holds another copy that takes precedence, normally the one that the application used last; and a copy that a redeploy cannot move. If our setting for these moves is missing or invalid on a server where it was switched on before, a redeploy moves nothing and leaves the working copies where they are, including copies with nothing unsaved but not those of deleted workspaces. Unless a later redeploy moves a copy left behind in one of these ways or finds that it holds nothing unsaved, we contact the workspace's owner to return or delete it. If the account that alone owns a workspace is deleted, a moved copy is deleted as described in Section <X>. If a workspace is deleted while a redeploy is running, or a redeploy cannot read what it needs to decide about a copy, a copy of a deleted workspace can stay on the server for longer than stated earlier in this entry; we delete it within one month of the deletion request. If an account deletion was started for a workspace but did not complete, a redeploy that cannot finish the check deletes that workspace's copy. If you disconnect or change a workspace's repository, a redeploy deletes any older working copy of it that is left on another web server or in a server's earlier storage, as soon as it can tell that the copy is older than that change. If it cannot tell, for example because the copy was made only minutes before, it treats the copy like any other, and you can ask us to delete it. Conversation-resume records and temporary export copies are not moved. If a redeploy cannot complete a step that has to come before its deletions, it deletes nothing from the server's earlier storage, conversation-resume records included; we are alerted at once, and the first later redeploy that can complete that step deletes what is due. A data export includes unsaved changes only in the case described in Section <Y>; otherwise, open the workspace to see and save them, or ask us at <legal@jikigai.com>. *(Amended <DATE OF THAT MERGE>, ref #14806: replaces the advance notice of <MERGE DATE>.)*
```

`<X>` / `<Y>`: PP 4.16 / 8.1, DPD 10.3(b) / 5.3(a), GDPR 3.18 / 5.3.

### 3. Search-index sentences

**Publish now.** They have been true since December 13, 2026. I checked each old string on both surfaces: it occurs exactly once at each place.

| Row | Where | Now | Replace with |
|---|---|---|---|
| 1 | PP 4.7 | "until the next redeploy, workspace deletion" | "until the next redeploy that does not keep that copy (Section 5.7), workspace deletion" |
| 2 | PP 7 | "until the next application redeploy," | "until the next application redeploy that does not keep that copy (Section 5.7)," |
| 3 | DPD 2.3(ak); GDPR 3.7 and 8.4 | same | same, with Section 4.2 (DPD) or Section 2.2 (GDPR) |
| 4 | PP 7; GDPR 8.4 | "removed on application redeploy without" | "removed on an application redeploy that does not keep that copy, without" |
| 5 | DPD 2.3(ak) | "continues on workspace sync until redeploy or workspace deletion." | "continues on workspace sync for as long as the application uses the working copy that holds the index." |

**Passage note**, once in each of the five passages. In PP 4.7 it goes directly before the space and `**Observability and feature gating:**`. In PP 7, DPD 2.3(ak), GDPR 3.7 and 8.4 it goes directly after the December 29, 2026 note:

```text
*(Amended <MERGE DATE>, ref #14806: this passage previously said that the index stays only until the next redeploy, and that the entries of deleted notes are removed from it whenever it exists. Since December 14, 2026, a redeploy can keep some working copies, and the index in them stays too; once the application no longer uses such a copy, the entries of notes deleted later stay in its index.)*
```

### 4. DPD 5.3(a)

**A new bullet**, directly after the "Not in the bundle" bullet on the founder legal-acceptance record and before "Excluded from the export, with reason:". These files are personal data provided on request, which is what those bullets are for.

```text
  - **Not in the bundle:** small empty status files that we keep beside a workspace's working copy (the working copy is described in Section 4.2). They hold no content. Their names and times show when a session last started in an existing copy, whether a member's latest saved work could not be loaded into it, and whether saving a member's work to our repository store did not complete; some names contain a keyed code that stands for that member. They are in a folder named with the workspace's identifier, which for a personal workspace is its owner's account identifier. Another empty file, named with a code calculated from the workspace's identifier, records that a workspace was deleted or that its deletion was started. Also not in the bundle: the record that the agent keeps to resume a conversation (Section 4.2), which holds the conversation and the agent's working steps. A redeploy normally deletes the files and the record, so there may be none when you ask. They are not part of the self-serve export; request them at <legal@jikigai.com> and they are provided manually. The export's scope is otherwise unchanged. *(Added <MERGE DATE>, ref #14806.)*
```

- **True today: yes.** With the setting absent, the app writes `last-session`, `overlay-pending` and `backup-pending`. The carry files are not written.
- **PP 8.1 and GDPR 5.3: no change.** PP 4.7 refers to the DPD for exclusions. GDPR 5.3 already says that email requests cover items missing from the self-serve export.

### 5. Dated notes

Each is its own paragraph after the "Superseded December 8, 2026" blockquote, before `## 1. Introduction` (PP) or the `---` (DPD, GDPR).

**PP**

```text
**Amended:** <MERGE DATE> — Section 5.7 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 11 refers to it. The change is not in effect and has no start date. Until we state one in Section 5.7, a redeploy deletes such work as before, with the exceptions already described there. Sections 5.7 and 11 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 4.7 and 7 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 13 now names more of the words that mark a dated correction. Section 8.1 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 4.7 no longer says that your own messages are returned in full, or that the export's manifest lists the attachments of other members. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**DPD**

```text
**Amended:** <MERGE DATE> — Section 4.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 6.4 refers to it. The change is not in effect and has no start date. Until we state one in Section 4.2, a redeploy deletes such work as before, with the exceptions already described there. Sections 4.2 and 6.4 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Section 2.3(ak) now says that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 5.3(a) now lists small empty status files and the record that the agent keeps to resume a conversation, which are not part of the self-serve export and are provided on request. Section 5.3(a) now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 2.3(l) now says that at present your own messages are blanked too, and Section 5.3(a) that the export's manifest does not list the attachments of other members and that an export read from the working copy can contain the search index file. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**GDPR Policy**

```text
**Amended:** <MERGE DATE> — Section 2.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed. The change is not in effect and has no start date. Until we state one in Section 2.2, a redeploy deletes such work as before, with the exceptions already described there. Section 2.2 now gives December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 3.7 and 8.4 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 5.3 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request, and the section "Security telemetry and the Article 15 bundle" now refers to Data Protection Disclosure Section 5.3(a) for what the export does not contain. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### 6. What replaces B2 and B3

**At this merge**

1. Set `<MERGE DATE>` to the real merge day, then merge.
2. Read all three pages back live.
3. Let the release it triggers finish on both hosts. That release still deletes unsaved copies, so the runbook's deploy rules hold.
4. Change no setting.

**Release note now (`## Changelog`)**

```text
- The Privacy Policy, Data Protection Disclosure and GDPR Policy now give advance notice of a planned change: an update of our web servers would keep a workspace's working copy that holds unsaved work, instead of deleting it. This is not in effect and has no start date. Until we state one in these documents, an update still deletes changes that are not in our repository store, with the exceptions described there.
- The documents also say that the search index stays with a working copy that an update keeps, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. They now give December 14, 2026, not December 13, as the date from which an update keeps a copy whose last save failed. The Data Protection Disclosure and the GDPR Policy list small status files and the record that the agent keeps to resume a conversation, which are not in the self-serve export and are provided on request, as far as they still exist: an update normally deletes them. The Privacy Policy says that an email request also covers personal data about you that is not in that export.
```

**Later, the start-date PR (new step in 1b.17)**

1. All other conditions for `true` are met, and the owner has given the typed go for it.
2. `<DATE>` is the day after publication or later. I recommend at least 30 days after this notice goes live, but do not require it.
3. Edits, on both surfaces, with hashes re-pinned:
   - **N becomes T** in the three places. Delete P in PP 11 and DPD 6.4.
   - **In all five places**, replace "One exception applies from December 13, 2026:" with "From <DATE>, a redeploy also keeps unsaved work as described at the end of this entry; where that differs from the following, it applies instead. One further exception applies from December 13, 2026:". In PP 11 write "in Section 5.7" and in DPD 6.4 "in Section 4.2" instead of "at the end of this entry".
   - **In the 5.3(a) bullet**, replace "did not complete; some names" with "did not complete, and whether and when a redeploy moved the copy or left one behind; some names".
   - **Add** a new `**Amended:**` paragraph and a release note the same day.
4. Then B2 steps 2 to 5 apply unchanged: read back, let the release finish, set the switch, no production deploy before 00:00 UTC on `<DATE>`, and correct the date if it slips.

**I read that PR again: yes, always.** Come back to me by 2027-06-30 if there is no start date by then. A notice may not stand without end.

**Runbook: change now**, because it is a gate. Replace "after the published text is live on all three pages with the date set as in conditions B2 and B3 of the audit (task 1b.16)" (it spans two lines) with:

```text
after the start date and the full text are live on all three pages, as in Addendum 11 of the audit (task 1b.16 published only an advance notice without a date)
```

**Register: no change now.** PA-2 stays true. At the start date it needs a dated note with the day the setting became `true`. Add the start-date PR to 1b.17.

### 7. If the main passage gets stuck

**Confirmed:** the 5.3(a) bullet ships alone by 2027-01-12, on both surfaces, with this note in the DPD only:

```text
**Amended:** <MERGE DATE> — Section 5.3(a) now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. Section 5.3(a) now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 2.3(l) now says that at present your own messages are blanked too, and Section 5.3(a) that the export's manifest does not list the attachments of other members and that an export read from the working copy can contain the search index file. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### 8. Terms, DPD 8.2 and 13.2, re-consent

**No change.** `TC_VERSION` stays 2.6.2 and there is no re-consent. This PR changes no processing, so neither 30-day clause is triggered. For the start date my earlier ruling on 13.2 stands, and this notice strengthens it. If an arms-length account exists by then, ask me first.

### 9. Note for PR #14811

```text
If this PR merges after #15058, keep on both surfaces: the notice "Unsaved work at a redeploy" (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4); the corrected date "One exception applies from December 14, 2026" with its note (PP 5.7 and 11, DPD 4.2 and 6.4, GDPR 2.2); the "that does not keep that copy" wording, the "for as long as the application uses the working copy that holds the index" wording and their notes (PP 4.7 and 7, DPD 2.3(ak), GDPR 3.7 and 8.4); the bullets on status files and the conversation-resume record (DPD 5.3(a), GDPR 5.3); the email bullet in PP 8.1, the sentence in PP 4.7 on what the export does not contain, and the search words in PP 13; the sentences on what the export leaves blank, lists or does not contain (PP 4.7 and 8.1, DPD 2.3(l) and 5.3(a), GDPR 5.3), unless the export has been mended by then; the last sentence of "Security telemetry and the Article 15 bundle" in the GDPR Policy; the "Amended" paragraph in each document. Keep the December 29, 2026 setup-copy text and, in the register, the PA-2, PA-8 and PA-17 amendments for #14806. This PR edits the same lines in DPD 4.2, DPD 6.4 and GDPR 2.2. Re-pin the three hashes, do not merge the two dates, and have the CLO read it again.
```

### Not verified

- That the setting is absent and both PRs are live on both hosts (taken from your brief).
- Tests, lints and the rendered pages: none run.
- Current account classes.
- Whether #14950, #15006 or C47 will change T.

**Conditions for merge:**

1. N, P, the search-index edits, the passage notes, the 5.3(a) bullet and the three `**Amended:**` paragraphs match this ruling exactly, on both surfaces.
2. Every `<MERGE DATE>` is the real merge date, and no `<Z>` or other token is left.
3. The existing passage, from "One exception applies" through the "Historically" sentences, is unchanged in all five places.
4. M, G1, G2 and T appear in none of the published files.
5. The `**Last Updated:**` lines are unchanged.
6. The DPD 4.2 table row still renders as one row.
7. The three hashes are re-pinned, and the drift, scope-block, hash and consistency checks pass.
8. The `## Changelog` section carries the text in answer 6.
9. The runbook replacement is in, this ruling is filed as Addendum 11, and 1b.17 names the start-date PR.
10. The note for #14811 is posted on that PR.
11. `WORKTREE_CARRY_UNSAVED` is still absent at merge, read from the live configuration.

### Supplement to Addendum 11, 2026-12-31

Four rulings for PR #15058. File them as a supplement to Addendum 11; where they differ, these win.

#### Supplement 1. Extra sentence in the release note: REWORDED

**"When the agent finishes" is wrong.** In web conversations the save runs when the session closes, not after the agent's reply.

- An idle session closes after 10 minutes without activity, and the check for that runs every 5 minutes.
- A disconnect closes it earlier.
- A conversation waiting for the user's answer is not closed for being idle.

An update can end a save early (#14713), so the sentence must say that too. The rest is right: the save pushes local branches and tags, and the release workflow ran 49 times on 2026-12-30.

Complete first bullet:

```text
- The Privacy Policy, Data Protection Disclosure and GDPR Policy now give advance notice of a planned change: an update of our web servers would keep a workspace's working copy that holds unsaved work, instead of deleting it. This is not in effect and has no start date. Until we state one in these documents, an update still deletes changes that are not in our repository store, with the exceptions described there. Updates can happen many times a day. To lower the risk of losing work, ask the agent to commit it to a branch: committed work is normally saved to our repository store when the session ends, which can be some minutes after the agent's last reply. A save can fail, or an update can cut it off. Files that git ignores, such as `.env` files, are not saved this way, so keep your own copy of them.
```

#### Supplement 2. GDPR 5.3 and PP 8.1: "no change" does NOT hold

The reviewer is right, and I correct answer 4.

- **GDPR 5.3:** the email bullet does cover "the items the self-serve export does not contain". But the self-serve bullet promises only "the records this section lists", and the section lists similar records one by one.
- **PP 8.1:** "the same scope" is too narrow.
- **PP 4.7:** it calls one DPD paragraph "the complete exclusion list". The new bullet stands outside that paragraph, as three existing ones already do.

Each anchor line occurs once per surface and is identical on both.

**GDPR 5.3**, new bullet directly after "**Pending-erasure records (Section 3.18):**" and before "**Internal Jikigai-personnel eligibility…**":

```text
- **Status files beside a working copy, and the conversation-resume record:** the small empty status files that we keep beside a workspace's working copy, and the record that the agent keeps to resume a conversation (the working copy and that record are described in Section 2.2), are **not part of the self-serve export** (Articles 15 and 20). The files show when a session last started in an existing copy, whether a member's latest saved work could not be loaded into it, whether saving a member's work to our repository store did not complete, and whether a workspace was deleted or its deletion was started. A redeploy normally deletes the files and the record, so there may be none when you ask. Request them at <legal@jikigai.com> and we will provide them manually (Data Protection Disclosure Section 5.3(a)). *(Added <MERGE DATE>, ref #14806.)*
```

**PP 8.1**, "Email fallback" bullet. Replace "We will fulfil the same scope manually." with:

```text
We will fulfil the same scope manually and, on request, also provide the personal data about you that Data Protection Disclosure Section 5.3(a) lists as not part of the self-serve export, as far as the rights of other people allow (Article 15(4)).
```

Add at the end of that bullet:

```text
*(Amended <MERGE DATE>, ref #14806: this bullet previously said only "We will fulfil the same scope manually.")*
```

**PP 4.7**, "Right of access / portability" paragraph. Replace the last sentence, `See the Data Protection Disclosure's "Excluded from the export, with reason" paragraph for the complete exclusion list.`, with:

```text
See Data Protection Disclosure Section 5.3(a) for what the export does not contain. *(Amended <MERGE DATE>, ref #14806: this sentence previously called one paragraph of that section the complete exclusion list.)*
```

**Dated notes** (answer 5), each inserted before "The planned change brings":

- **PP:** "Section 8.1 now says that an email request also covers the personal data that is not part of the self-serve export, and Section 4.7 refers to Data Protection Disclosure Section 5.3(a) for what that is."
- **GDPR Policy:** "Section 5.3 now lists small empty status files and the record that the agent keeps to resume a conversation, which are not part of the self-serve export and are provided on request."
- **DPD:** no change.

#### Supplement 3. Fallback

**It now ships the whole status-file set:** the DPD bullet, the GDPR bullet and the two PP edits. Only the DPD bullet is bound to 2027-01-12. If the others are stuck, it ships alone with the DPD note in answer 7.

**`## Changelog`, whole set:**

```text
- The Data Protection Disclosure and the GDPR Policy now list small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve data export. We provide them on request, as far as they still exist: an update of our web servers normally deletes them. The Privacy Policy now says that an email request also covers personal data about you that is not in the self-serve export.
```

**`## Changelog`, DPD bullet alone:**

```text
- The Data Protection Disclosure now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve data export. We provide them on request, as far as they still exist: an update of our web servers normally deletes them.
```

**Notes for the whole set:** the DPD uses the note in answer 7. The GDPR Policy and the PP use these:

```text
**Amended:** <MERGE DATE> — Section 5.3 now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. Section 5.3 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request, and the section "Security telemetry and the Article 15 bundle" now refers to Data Protection Disclosure Section 5.3(a) for what the export does not contain. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

```text
**Amended:** <MERGE DATE> — Section 8.1 now says that an email request also covers the personal data that is not part of the self-serve export, and Section 4.7 refers to Data Protection Disclosure Section 5.3(a) for what that is. Section 8.1 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 4.7 no longer says that your own messages are returned in full, or that the export's manifest lists the attachments of other members. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Rule for the later PR:** a dated note and a release note name only what their own PR changes.

1. Drop from the later `**Amended:**` paragraphs every sentence on edits already published: DPD "Section 5.3(a) now lists…", GDPR "Section 5.3 now lists…", PP "Section 8.1 now says…".
2. End the second Changelog bullet after "a working copy that an update keeps."
3. Leave the published passages, their dates and the fallback's notes as they are. The new notes go below them.

#### Supplement 4. If the plan is dropped: AGREED

Do not wait for 2027-06-30. That date is only the latest limit. For 1b.17:

```text
If the plan is dropped, remove the notice (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4) on both surfaces promptly, at the latest 30 days after the decision, with a dated "Amended" paragraph and a release note. If the plan changes so that the notice is no longer right, correct it within the same time. The search-index wording and the status-file text stay, because they do not depend on the plan. If the code that writes a status file is removed, correct that text too. The CLO reads the PR.
```

#### Supplement Changes to the conditions for merge

- **Condition 1** also covers the GDPR 5.3 bullet, the PP 8.1 and 4.7 edits and the added note sentences.
- **Condition 8** uses the new first bullet above, plus the second bullet from answer 6.
- **The #14811 note** (answer 9) also names GDPR 5.3, PP 8.1 and the PP 4.7 sentence as passages to keep.

**Not verified:** how often saves fail or are cut off in production, and whether every release run reached both hosts. I ran no tests or lints.

## Supplement 2, after the review panel

Internal v1 ruling, 2026-12-31, draft material, not external counsel. It answers points W1 to W18 of the review panel of PR #15058. Where it differs from Addendum 11 or its first supplement, it wins. Decisions L1 to L5 stand; the panel found no evidence against them, and neither did I.

**How to apply it.** The numbered blocks below replace the blocks with the same number in this ruling. Replace them in place before the text is generated again; the ruling is not merged yet, so no published record changes. All other strings are edits in the documents. Every published edit goes into both copies of a document (`docs/legal/` and the page source). Each old string occurs in both copies as often as stated.

### Rulings

| Point | Ruling | In short |
|---|---|---|
| W1 | a | December 14, 2026 is the true date, in the old and the new sentences |
| W2 | a | The folder name and the deletion file are named |
| W3 | a | The reference points to the working copy only |
| W4 | a | "about you", and Article 15(4) |
| W5 | a | A redeploy normally deletes the files |
| W6 | a | Five pruning passages get the qualifier |
| W7 | a | The conversation-resume record is listed, inside the same bullets |
| W8 | a | Release note: ignored files are not saved |
| W9 | a | Release note: all changed documents are named |
| W10 | a | Section 13 of the Privacy Policy names the words that the notes really use |
| W11 | b | The full text must answer it; the notice stays |
| W12 | b | The GDPR 5.3 bullet is extended at the start date too |
| W13 | c | One issue; code first, then text |
| W14 | d | The sentence is true |
| W15 | a | A few words in the blog post, two places |
| W16 | c | One issue; it needs a restructured paragraph |
| W17 | a | Runbook sentences, exact text below |
| W18 | b | Two lines for 1b.17, and a reminder armed at this merge |

### W1. The date

The rule that keeps a copy first reached main in bf4a6fbd88 (#13975) on 2026-12-14 at 05:04 UTC. The published sentence came with the same commit. The script before it had no such rule. So December 13 is impossible and December 14 is the first possible day. I did not check on which day it reached each server.

The old sentence changes too. The notice of this PR relies on it ("except as described earlier in this entry"), and two dates for one rule would confuse readers. It occurs five times: Privacy Policy 5.7 and 11, Data Protection Disclosure 4.2 and 6.4, GDPR Policy 2.2. The `**Last Updated:**` lines keep their dates: those are dates of the documents.

Old, in all five places:

```
One exception applies from December 13, 2026: if a session's last save
```

New:

```
One exception applies from December 14, 2026 *(date corrected <MERGE DATE>, ref #14806: this sentence previously said December 13, 2026)*: if a session's last save
```

The new sentences are corrected in blocks 4, 6, 7 and 8 below.

### W6. Pruning of the index

The claim is right. A copy kept under the exception is no longer used by the application, so no workspace sync reaches its index. Five edits, each old string once per copy:

Data Protection Disclosure 2.3(ak). Old, then new:

```
running on workspace sync whenever `index.sqlite` exists even after the search flag is switched off
```

```
running on workspace sync for as long as the application uses the working copy that holds the index, even after the search flag is switched off
```

GDPR Policy 3.7. Old, then new:

```
running on workspace sync whenever the index exists even after the search flag is switched off
```

```
running on workspace sync for as long as the application uses the working copy that holds the index, even after the search flag is switched off
```

GDPR Policy 8.4. Old, then new:

```
on workspace sync whenever the index exists, even after the flag is switched off
```

```
on workspace sync for as long as the application uses the working copy that holds the index, even after the flag is switched off
```

Privacy Policy 4.7. Old, then new:

```
on workspace sync whenever the index exists even after the flag is switched off
```

```
on workspace sync for as long as the application uses the working copy that holds the index, even after the flag is switched off
```

Privacy Policy 7. Old, then new:

```
on workspace sync whenever the index file exists, even after the feature flag is switched off
```

```
on workspace sync for as long as the application uses the working copy that holds the index, even after the feature flag is switched off
```

The note that already stands in the same five passages covers both corrections. **Block 4, new:**

```
*(Amended <MERGE DATE>, ref #14806: this passage previously said that the index stays only until the next redeploy, and that the entries of deleted notes are removed from it whenever it exists. Since December 14, 2026, a redeploy can keep some working copies, and the index in them stays too; once the application no longer uses such a copy, the entries of notes deleted later stay in its index.)*
```

### W2, W3, W5 and W7. The status files and the conversation-resume record

I checked the code. The files lie in a folder named with the workspace's identifier, which for a personal workspace is the owner's account identifier. "Some names contain a keyed code" alone reads as if nothing pointed to the person directly. The empty file for a deleted workspace is named with an unkeyed code and stays outside the list so far. A redeploy normally deletes all of them.

The self-serve export contains no agent transcripts, and Section 5.3(a) does not say so. The gap is older, but this PR makes 5.3(a) the list that readers are sent to. This is not a new promise: GDPR Policy 5.3 already says that an email request covers what the export does not contain.

**Block 5, new** (Data Protection Disclosure 5.3(a)):

```
  - **Not in the bundle:** small empty status files that we keep beside a workspace's working copy (the working copy is described in Section 4.2). They hold no content. Their names and times show when a session last started in an existing copy, whether a member's latest saved work could not be loaded into it, and whether saving a member's work to our repository store did not complete; some names contain a keyed code that stands for that member. They are in a folder named with the workspace's identifier, which for a personal workspace is its owner's account identifier. Another empty file, named with a code calculated from the workspace's identifier, records that a workspace was deleted or that its deletion was started. Also not in the bundle: the record that the agent keeps to resume a conversation (Section 4.2), which holds the conversation and the agent's working steps. A redeploy normally deletes the files and the record, so there may be none when you ask. They are not part of the self-serve export; request them at <legal@jikigai.com> and they are provided manually. The export's scope is otherwise unchanged. *(Added <MERGE DATE>, ref #14806.)*
```

**Block 14, new** (GDPR Policy 5.3):

```
- **Status files beside a working copy, and the conversation-resume record:** the small empty status files that we keep beside a workspace's working copy, and the record that the agent keeps to resume a conversation (the working copy and that record are described in Section 2.2), are **not part of the self-serve export** (Articles 15 and 20). The files show when a session last started in an existing copy, whether a member's latest saved work could not be loaded into it, whether saving a member's work to our repository store did not complete, and whether a workspace was deleted or its deletion was started. A redeploy normally deletes the files and the record, so there may be none when you ask. Request them at <legal@jikigai.com> and we will provide them manually (Data Protection Disclosure Section 5.3(a)). *(Added <MERGE DATE>, ref #14806.)*
```

### W4. Privacy Policy 8.1

The list in 5.3(a) also names other people's attachments and files, which we withhold. **Block 15, new:**

```
We will fulfil the same scope manually and, on request, also provide the personal data about you that Data Protection Disclosure Section 5.3(a) lists as not part of the self-serve export, as far as the rights of other people allow (Article 15(4)).
```

Blocks 16 and 17 do not change.

### W10. Privacy Policy 13

The body of the Privacy Policy also has notes that begin with "Amended", "Updated", "Qualified" and "Clarified". Old, once per copy, then new:

```
search this document for "Corrected" or "Added" to find every such change.
```

```
search this document for "Corrected", "Correction", "Amended", "Updated", "Superseded", "Retracted", "Qualified", "Clarified" or "Added" to find these changes.
```

Add at the end of that paragraph, after one space:

```
*(Amended <MERGE DATE>, ref #14806: this paragraph previously named only "Corrected" and "Added".)*
```

### Head notes

All three need a word. **Block 6, new** (Privacy Policy):

```
**Amended:** <MERGE DATE> — Section 5.7 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 11 refers to it. The change is not in effect and has no start date. Until we state one in Section 5.7, a redeploy deletes such work as before, with the exceptions already described there. Sections 5.7 and 11 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 4.7 and 7 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 13 now names all the words that mark a dated correction. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 7, new** (Data Protection Disclosure):

```
**Amended:** <MERGE DATE> — Section 4.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 6.4 refers to it. The change is not in effect and has no start date. Until we state one in Section 4.2, a redeploy deletes such work as before, with the exceptions already described there. Sections 4.2 and 6.4 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Section 2.3(ak) now says that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 5.3(a) now lists small empty status files and the record that the agent keeps to resume a conversation, which are not part of the self-serve export and are provided on request. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 8, new** (GDPR Policy):

```
**Amended:** <MERGE DATE> — Section 2.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed. The change is not in effect and has no start date. Until we state one in Section 2.2, a redeploy deletes such work as before, with the exceptions already described there. Section 2.2 now gives December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 3.7 and 8.4 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

The two sentences that the first supplement adds before "The planned change brings" stay in use. The one for the Privacy Policy does not change. The one for the GDPR Policy changes, in place, inside its quotation marks. Old, then new:

```
Section 5.3 now lists small empty status files that are not part of the self-serve export and are provided on request.
```

```
Section 5.3 now lists small empty status files and the record that the agent keeps to resume a conversation, which are not part of the self-serve export and are provided on request.
```

### W8 and W9. Release note

**Block 13, new** (first bullet):

```
- The Privacy Policy, Data Protection Disclosure and GDPR Policy now give advance notice of a planned change: an update of our web servers would keep a workspace's working copy that holds unsaved work, instead of deleting it. This is not in effect and has no start date. Until we state one in these documents, an update still deletes changes that are not in our repository store, with the exceptions described there. Updates can happen many times a day. To lower the risk of losing work, ask the agent to commit it to a branch: committed work is normally saved to our repository store when the session ends, which can be some minutes after the agent's last reply. A save can fail, or an update can cut it off. Files that git ignores, such as `.env` files, are not saved this way, so keep your own copy of them.
```

**Second bullet, new.** It replaces the second line of block 9. The first line of block 9 stays replaced by block 13.

```
- The documents also say that the search index stays with a working copy that an update keeps, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. They now give December 14, 2026, not December 13, as the date from which an update keeps a copy whose last save failed. The Data Protection Disclosure and the GDPR Policy list small status files and the record that the agent keeps to resume a conversation, which are not in the self-serve export and are provided on request. The Privacy Policy says that an email request also covers personal data about you that is not in that export.
```

If the fallback has shipped first, the later release note leaves out the last two sentences of this bullet. This replaces step 2 of the "Rule for the later PR" in the first supplement.

### Fallback texts

The fallback publishes blocks 5 and 14, so its own notes change too. W1, W6, W10 and W15 are not part of the fallback. Block 21 does not change.

**Block 11, new:**

```
**Amended:** <MERGE DATE> — Section 5.3(a) now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 18, new:**

```
- The Data Protection Disclosure and the GDPR Policy now list small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve data export. We provide them on request. The Privacy Policy now says that an email request also covers personal data about you that is not in the self-serve export.
```

**Block 19, new:**

```
- The Data Protection Disclosure now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve data export. We provide them on request.
```

**Block 20, new:**

```
**Amended:** <MERGE DATE> — Section 5.3 now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### W15. Blog post

File `plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-by-meaning.md`, twice: in the visible answer and in the JSON-LD answer. It is a public statement on the same deletion, and a few words make it right. Old, then new:

```
and any copy on another serving server clears on its next platform update.
```

```
and any copy on another serving server normally clears on its next platform update; our Privacy Policy describes when a copy can stay longer.
```

### W17. Runbook

File `unsaved-copies-at-a-redeploy.md`, "The setting", end of the bullet on `true`. The sentence of block 10 stays. Old, then new (the old string stands on one line):

```
and starting the two workflows once after it;
```

```
and starting the two workflows once after it.
  The owner gives this go before the start-date PR merges. The value is set only after the published text has been read back on all three pages and the release of that PR has finished on both hosts.
  From then on, no production deploy runs before 00:00 UTC on the start date. If the value is not set in time, the date on the pages is corrected before it arrives (audit, Addendum 11, answer 6, step 4);
```

### Lines for task 1b.17 (W1, W11, W12, W18)

```
- Text T and the five storage entries use December 14, 2026, not December 13, 2026. In step 3 of answer 6 the string to replace is "One exception applies from December 14, 2026"; the note on the corrected date stays behind it, and the result reads "One further exception applies from December 14, 2026".
- Text T also says what happens to a former member's work in a kept copy when that person asks for erasure or deletes their account. Check the code and the return procedure (B9) first; the CLO then gives the sentence.
- Extend the GDPR Policy 5.3 bullet on status files like the one in Data Protection Disclosure 5.3(a): after "did not complete," add "whether and when a redeploy moved the copy or left one behind,".
- Before the start date is chosen, check whether an arms-length account exists, from the owner's recorded classification. If one does, or an account is unclassified, ask the CLO first (answer 8).
- By 2027-06-30 at the latest, if there is no start date, ask the CLO again. A dated reminder for this exists outside this archived file.
```

**The reminder** is armed when this PR merges: a dated follow-through entry, or, if that cannot be done the same day, a comment on #14806 with the date 2027-06-30 and the rule for a dropped plan (block 22).

### Separate issues

- **W13.** Some fault cases keep all earlier storage and only write a log line, although the text says that we are alerted at once. A removed member's failed save leaves no mark, so that copy is deleted although the text says it is kept. *Reason:* both are older, and the first is mended in the code (send the alert), not in the text. If the code stays as it is, the text is corrected before the start date.
- **W16.** The published Privacy Policy 8.1 does not mention the self-serve channel in its first sentence. *Reason:* nothing is false, because both channels follow directly below. The paragraph differs as a whole from the canonical one and must be aligned as a whole; the drift check refuses a partial edit.
- **New: a procedure to provide the status files and the conversation-resume record on request.** We promise them, and `dsar-manual-supply-excluded-tables.md` does not cover them. It must say how to find one person's files without a server login, that they are read as soon as a request arrives because a redeploy deletes them, how other members' data is withheld (Article 15(4)), and what we answer if there are none. Due 2027-01-31. *Reason:* it needs a way to read the files, not wording. The duty to answer exists with or without this PR, so it does not block the merge.

### No change

- **W14.** "It reads the working copies and counts them" is true, and so is "it does not change which copies are kept". The check also looks up the owner, the last disconnection and the repository store. Those are records we already hold for the same purpose, and the full rules come with the start date.
- **W11, for the notice.** It already says that the work of former members would be kept, and it promises the full rules before the start. With the setting absent nothing changes for them.

### Note for PR #14811

**Block 12, new.** It includes the additions of the first supplement:

```
If this PR merges after #15058, keep on both surfaces: the notice "Unsaved work at a redeploy" (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4); the corrected date "One exception applies from December 14, 2026" with its note (PP 5.7 and 11, DPD 4.2 and 6.4, GDPR 2.2); the "that does not keep that copy" wording, the "for as long as the application uses the working copy that holds the index" wording and their notes (PP 4.7 and 7, DPD 2.3(ak), GDPR 3.7 and 8.4); the bullets on status files and the conversation-resume record (DPD 5.3(a), GDPR 5.3); the email bullet in PP 8.1, the sentence in PP 4.7 on what the export does not contain, and the search words in PP 13; the "Amended" paragraph in each document. Keep the December 29, 2026 setup-copy text and, in the register, the PA-2, PA-8 and PA-17 amendments for #14806. This PR edits the same lines in DPD 4.2, DPD 6.4 and GDPR 2.2. Re-pin the three hashes, do not merge the two dates, and have the CLO read it again.
```

### Conditions for merge

- **Condition 1** also covers the edits of W1, W6 and W10 and the new blocks above.
- **Condition 3** changes: the existing passage, from "One exception applies" through the "Historically" sentences, is unchanged in all five places except for the date and its note (W1). A check that compares the old passage must allow exactly this one difference.
- **Condition 8** changes: the `## Changelog` section carries block 13 and the new second bullet.
- **Condition 9** changes: the runbook also has the sentences of W17, 1b.17 has the five lines above, the blog post has the edit of W15, and the three separate issues exist.
- **Conditions 2, 4, 5, 6 and 7** do not change. Conditions 10 and 11 do not change; the note of condition 10 is the new block 12.

### Final read (B1)

**With these fixes applied exactly as written, this is my final read of PR #15058.** I do not need to see it again if the generated text matches this ruling byte for byte, both copies carry the same edits, and the checks of condition 7 pass. A new merge day changes only the printed date.

Come back to me before the merge if a string does not fit, if PR #14811 or another PR changed one of these passages first, if a check asks for different words, or if the setting is present. The start-date PR is a separate read.

**Tried out:** in a scratch copy of head 4089e286d4 every old string occurs as often as stated in both copies, all edits of the full version apply, and the drift, scope-block and hash checks pass. The two fallback notes and the test suites were not run.

**Not verified:** the live setting; the day on which #13975 reached each server; the content of real conversation-resume records (I read the code that places, deletes and omits them, not a file); current account classes.

## Supplement 3, after the fix round

Internal v1 ruling, 2026-12-31, draft material, not external counsel. It answers points X1 to X4 and the runbook question for PR #15058, head 043fddf011. Where it differs from Addendum 11 or its first two supplements, it wins. `<MERGE DATE>` is the real merge day, as before. The numbered blocks replace the blocks with the same number, in place. In each pair the first string is the old one, as it stands at that head, and the second is the new one. Every edit of a legal document goes into both copies.

| Point | Decision |
|---|---|
| X1 | Correct the text in this PR, and mend the export under the P1 issue |
| X2 | Add the words, and weaken the head note |
| X3 | Correct it, like Privacy Policy 4.7 |
| X4 | Change it |
| Runbook | Your changes (a) to (f) are right; exact strings below |

### X1. The text of chat messages, and draft cards

**I read the code, and the finding is right.** The four inserts of chat messages set no `user_id`, and the export then blanks their content and tool calls. It also blanks the storage path and the file name in the attachment records of those messages. The uploaded files themselves are read by folder and are included. Turn summaries set `user_id` and keep their text.

**One part of the brief is wrong: draft cards are not in the export.** `insertDraftCard` writes no `conversation_id` (migration 082 allows that), and the only read of `messages` in `dsar-export.ts` selects by `conversation_id`. No draft card can match. The published text must not say that they are included, and the P1 issue must cover them.

**Why now, and in this PR.** Section 5.3(a) says that the bundle contains the messages. For the part that matters most to a person that is not true, and we know it from today (Articles 5(1)(a), 12(1) and 15(3)). This PR sends readers to that section. A separate PR would edit the same documents and hashes and would be later, not safer. The edits are a few sentences per document, so the date of 2027-01-12 is not at risk. **If the fallback is used, X1 and X3 go into it too.** In the fallback where the Data Protection Disclosure ships alone, only its own X1 edit does.

**The text is not the remedy.** The export must be mended. For the P1 issue:

1. The person's chat messages and the agent's replies are exported with their text, and draft cards are exported.
2. Rows without an author, in workspaces that have or had other members, stay subject to Article 15(4). Today the manifest gives "rights of others" as the reason for every blanked row, which is wrong where there is no other person.
3. Check, by count only, whether a self-serve export was completed since 2026-05-25 (#4351). If so, that person gets the missing data without having to ask again.
4. The PR that mends the export removes the sentences below, with a dated note. The CLO reads it.

**Data Protection Disclosure 5.3(a)**, once per copy:

```
  - Conversations and messages (with partial-turn rows, per Privacy Policy §4.7).
```

```
  - Conversations and messages (with partial-turn rows, per Privacy Policy §4.7). At present, the export leaves the text of the chat messages blank, both yours and the agent's, together with the names of attached files in the message records; the turn summaries keep their text. The draft cards in the Today section of the dashboard are not in the export. Ask us at <legal@jikigai.com> and we will provide the text and the cards, as far as the rights of other people allow (Article 15(4)). *(Corrected <MERGE DATE>, ref #14806: this item previously did not say that the text of the chat messages and the draft cards are missing.)*
```

**GDPR Policy 5.3**, self-serve bullet, once per copy:

```
for every file in the archive). The bundle is delivered as a one-time download link valid for 7 days.
```

```
for every file in the archive). At present, the export leaves the text of the chat messages blank, both yours and the agent's, and does not contain the draft cards in the Today section of the dashboard; ask us by email and we will provide them, as far as the rights of other people allow (Article 15(4)) *(corrected <MERGE DATE>, ref #14806: this bullet previously did not say so)*. The bundle is delivered as a one-time download link valid for 7 days.
```

**Privacy Policy 8.1**, self-serve bullet, once per copy:

```
bound to the requesting session and network. Conversation-history exports reflect the persistence limitation described in Section 4.7.
```

```
bound to the requesting session and network. At present, the export leaves the text of the chat messages blank, both yours and the agent's, and does not contain the draft cards in the Today section of the dashboard; ask us by email and we will provide them, as far as the rights of other people allow (Article 15(4)) *(corrected <MERGE DATE>, ref #14806: this bullet previously did not say so)*. Conversation-history exports reflect the persistence limitation described in Section 4.7.
```

**Privacy Policy 4.7:** no change. It sends the reader to Section 8.1 and to Data Protection Disclosure Section 5.3(a), and both now say it.

### X2. Privacy Policy 13

The finding is right, and "Retracted" was missing too. The sentence no longer claims to find every change. Once per copy. The new string also replaces the new string of W10 in Supplement 2, in place; the note of W10 stays.

```
search this document for "Corrected", "Amended", "Updated", "Qualified", "Clarified" or "Added" to find every such change.
```

```
search this document for "Corrected", "Correction", "Amended", "Updated", "Superseded", "Retracted", "Qualified", "Clarified" or "Added" to find these changes.
```

The head note is weakened in block 6 below.

### X3. GDPR Policy, "Security telemetry and the Article 15 bundle"

Once per copy:

```
The complete exclusion list, each entry with its reason, is in the Data Protection Disclosure under "Excluded from the export, with reason".
```

```
See Data Protection Disclosure Section 5.3(a) for what the export does not contain. *(Amended <MERGE DATE>, ref #14806: this sentence previously called one paragraph of that section the complete exclusion list.)*
```

### Head notes

The sentences that the earlier supplements add before "The planned change brings" are still added to blocks 6 and 8. They are not repeated here.

**Block 6, new** (Privacy Policy):

```
**Amended:** <MERGE DATE> — Section 5.7 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 11 refers to it. The change is not in effect and has no start date. Until we state one in Section 5.7, a redeploy deletes such work as before, with the exceptions already described there. Sections 5.7 and 11 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 4.7 and 7 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 13 now names more of the words that mark a dated correction. Section 8.1 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 7, new** (Data Protection Disclosure):

```
**Amended:** <MERGE DATE> — Section 4.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 6.4 refers to it. The change is not in effect and has no start date. Until we state one in Section 4.2, a redeploy deletes such work as before, with the exceptions already described there. Sections 4.2 and 6.4 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Section 2.3(ak) now says that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 5.3(a) now lists small empty status files and the record that the agent keeps to resume a conversation, which are not part of the self-serve export and are provided on request. Section 5.3(a) now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 8, new** (GDPR Policy):

```
**Amended:** <MERGE DATE> — Section 2.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed. The change is not in effect and has no start date. Until we state one in Section 2.2, a redeploy deletes such work as before, with the exceptions already described there. Section 2.2 now gives December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 3.7 and 8.4 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 5.3 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request, and the section "Security telemetry and the Article 15 bundle" now refers to Data Protection Disclosure Section 5.3(a) for what the export does not contain. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### X4. Release note

Block 13, the first bullet, does not change.

**Second bullet, new.** It replaces the second line of block 9:

```
- The documents also say that the search index stays with a working copy that an update keeps, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. They now give December 14, 2026, not December 13, as the date from which an update keeps a copy whose last save failed. The Data Protection Disclosure and the GDPR Policy list small status files and the record that the agent keeps to resume a conversation, which are not in the self-serve export and are provided on request, as far as they still exist: an update normally deletes them. The Privacy Policy says that an email request also covers personal data about you that is not in that export.
```

**Third bullet, new:**

```
- The self-serve data export at present leaves the text of chat messages blank and does not contain draft cards, and the documents now say so. Write to <legal@jikigai.com> if you want them, and we will provide them, as far as the rights of other people allow.
```

If the fallback has shipped first, the later release note leaves out the last two sentences of the second bullet and the whole third bullet, and the later head notes leave out the sentences on edits already published.

### Fallback texts

**Block 11, new** (Data Protection Disclosure):

```
**Amended:** <MERGE DATE> — Section 5.3(a) now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. Section 5.3(a) now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 20, new** (GDPR Policy):

```
**Amended:** <MERGE DATE> — Section 5.3 now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. Section 5.3 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request, and the section "Security telemetry and the Article 15 bundle" now refers to Data Protection Disclosure Section 5.3(a) for what the export does not contain. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 21, new** (Privacy Policy):

```
**Amended:** <MERGE DATE> — Section 8.1 now says that an email request also covers the personal data that is not part of the self-serve export, and Section 4.7 refers to Data Protection Disclosure Section 5.3(a) for what that is. Section 8.1 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 18, new** (release note, whole set):

```
- The Data Protection Disclosure and the GDPR Policy now list small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve data export. We provide them on request, as far as they still exist: an update of our web servers normally deletes them. The Privacy Policy now says that an email request also covers personal data about you that is not in the self-serve export.
```

**Block 19, new** (release note, Data Protection Disclosure alone):

```
- The Data Protection Disclosure now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve data export. We provide them on request, as far as they still exist: an update of our web servers normally deletes them.
```

In both cases the third bullet above follows. Where the Data Protection Disclosure ships alone, it says "and the Data Protection Disclosure now says so" instead of "and the documents now say so".

### Note for PR #14811

**Block 12, new:**

```
If this PR merges after #15058, keep on both surfaces: the notice "Unsaved work at a redeploy" (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4); the corrected date "One exception applies from December 14, 2026" with its note (PP 5.7 and 11, DPD 4.2 and 6.4, GDPR 2.2); the "that does not keep that copy" wording, the "for as long as the application uses the working copy that holds the index" wording and their notes (PP 4.7 and 7, DPD 2.3(ak), GDPR 3.7 and 8.4); the bullets on status files and the conversation-resume record (DPD 5.3(a), GDPR 5.3); the email bullet in PP 8.1, the sentence in PP 4.7 on what the export does not contain, and the search words in PP 13; the sentences on the text of chat messages and on draft cards (DPD 5.3(a), GDPR 5.3, PP 8.1), unless the export has been mended by then; the last sentence of "Security telemetry and the Article 15 bundle" in the GDPR Policy; the "Amended" paragraph in each document. Keep the December 29, 2026 setup-copy text and, in the register, the PA-2, PA-8 and PA-17 amendments for #14806. This PR edits the same lines in DPD 4.2, DPD 6.4 and GDPR 2.2. Re-pin the three hashes, do not merge the two dates, and have the CLO read it again.
```

### Runbook `dsar-manual-supply-excluded-tables.md`

Each old string occurs once. Introduction:

```
work could not be loaded, whether a save did not complete, and whether a workspace was deleted. The record is what the agent keeps to resume
```

```
work could not be loaded, whether a save did not complete, and whether a workspace was deleted or its deletion was started. The record is what the agent keeps to resume
```

Step 1:

```
**1. Sessions.** Run as above, against prd, read-only:
```

```
**1. Conversations.** Run as above, against prd, read-only:
```

Step 2:

```
The log goes back 90 days. From the root
```

```
The log goes back 90 days, and these failures are recorded only since December 14, 2026. From the root
```

Step 3, deletion file:

```
- *Deleted workspace:* the file is named with the SHA-256 of the workspace id in small letters. For a personal workspace that id is the
  person's account id. Look for it also when the workspace or the account no longer exists.
```

```
- *Workspace deleted, or its deletion started:* the file is named with the SHA-256 of the workspace id in small letters. For a personal
  workspace that id is the person's account id. Look for it also when the workspace or the account no longer exists. The file alone does not
  prove that the workspace is gone: say "deleted" only if the workspace is no longer in the database.
```

Step 3, resume record. The export is no longer offered in its place. The new string contains a fence, so its own fence has four marks:

```
- *Resume record:* until the tool exists, ask the person to run the self-serve export. Only they can: it needs a fresh sign-in. If they cannot
  sign in or do not want to, supply the tables `conversations` and `messages` by hand, with the Article 15(4) check above. The export already
  holds their conversations, messages and recorded tool calls (`conversations`, `messages`). It does not hold the record itself, which can
  contain more of the agent's working steps. Never copy a record into a log, an issue or a workflow run.
```

````
- *Resume record:* until the tool exists, supply the conversations from step 1 and the messages of the two queries below by hand. The
  self-serve export does not replace this: at present it leaves the text of the chat messages blank and does not contain the draft cards. The
  messages are not the record itself, which can contain more of the agent's working steps. Never copy a record or a message into a log, an
  issue or a workflow run.

```sql
-- the messages of the person's own conversations
SELECT m.* FROM public.messages m JOIN public.conversations c ON c.id = m.conversation_id
WHERE c.user_id = :uid ORDER BY m.conversation_id, m.created_at;

-- the draft cards
SELECT * FROM public.messages WHERE user_id = :uid AND conversation_id IS NULL ORDER BY created_at;
```

Chat messages have no `user_id`, so the rule "return only rows whose owner column equals `:uid`" does not work for the first query. If the
workspace never had another member, supply all rows. If it has or had one, a person reads each row before it is sent, because a row without
`user_id` does not prove who wrote it. Leave out what another member wrote and each row whose writer you cannot tell, and count them for the
answer. A draft card can name other people: apply the Article 15(4) check to it too.
````

Step 5, the answer, four edits:

```
> Your sessions: [times from step 1].
```

```
> Your conversations, with the time each was started and last active: [list from step 1]. A conversation can have had more sessions than these times show.
```

```
> Loads or saves that did not complete in the last 90 days and that we have a record of: [times and kind from step 2, or "none"].
```

```
> Loads or saves that did not complete and that we have a record of: [times and kind from step 2, or "none"]. We have recorded them since December 14, 2026, and we keep each record for 90 days.
```

```
> Status files that exist now: [kind and time of each from step 3], or "none", or "we cannot read these yet and will write to you again by [date]".
```

```
> Status files that exist now: [kind and time of each from step 3], or "none", or "we cannot read these yet and will write to you again by [date]. An update of our servers normally deletes them, so they may be gone by then".
```

```
> again by [date]. An update of our servers normally deletes it, so it may be gone by then". Your conversations are in the self-serve export.
```

```
> again by [date]. An update of our servers normally deletes it, so it may be gone by then".
> The self-serve export holds your conversations and turn summaries, but at present not the text of the chat messages and not the draft cards. We attach them: [files, or "you have none"].
> [If any were left out:] We left out [number] messages, because another person wrote them or we cannot tell who did.
```

The section must also say what outlives #7487. In "Retire this runbook when", replace:

```
list, and this manual path — along with the undertaking that requires it — goes away.
```

```
list, and this manual path for the four tables — along with the undertaking that requires it — goes away. Keep this file: the section below stays.
```

### Conditions for merge and final read (B1)

- **Condition 1** also covers X1, X2 and X3. **Condition 8:** the `## Changelog` section carries block 13 and the new second and third bullets. **Condition 9** also asks that the P1 issue on the export exists, covers draft cards, and carries the four points of X1.
- The other conditions do not change. Condition 10 uses the new block 12.

**With these strings applied exactly as written, this renews my final read of PR #15058.** I do not need to see it again if both copies match this ruling and the checks of condition 7 pass. Come back if a string does not fit, if another PR changed one of these passages first, or if the setting is present.

**Tried out:** in a scratch copy of head 043fddf011 every old string occurs once where stated, all edits of the full version apply, and the drift, scope-block and hash checks pass.

**Not verified:** a real export bundle and production rows (I read the code and migration 082); whether an export was completed since 2026-05-25; the two new queries were not run; the fallback version and the test suites were not run.

## Supplement 4, after the second fix round

Internal v1 ruling, 2026-12-31, draft material, not external counsel. It answers points Y1 to Y7 for PR #15058, head f875d9b753 (legal documents as at 3e42308253). Where it differs from Addendum 11 or its first three supplements, it wins. `<MERGE DATE>` is the real merge day, as before. In each pair the first string is the old one, as it stands at that head, and the second is the new one. Every edit of a legal document goes into both copies. Apply these pairs after those of Supplement 3. The numbered blocks replace the blocks with the same number, in place.

| Point | Decision |
|---|---|
| Y1 | Correct it in this PR. My "4.7: no change" in Supplement 3 was wrong: it missed this sentence |
| Y2 | One added passage in each of the two documents, in this PR. In the GDPR Policy it goes into the self-serve bullet, because the passage you quote is not on the published page |
| Y3 | Correct it now, both places, and mend the code under #15069 |
| Y4 | Name them in DPD 5.3(a), and offer "what is missing" |
| Y5 | The count check is the remedy, with a date: 2027-01-15. One sentence in DPD 5.3(a) and one in the release note tell the holder of an older export |
| Y6 | Own section in the runbook, tied to #15069. Exact strings below |
| Y7 | Not required in this PR. A separate small PR by 2027-01-15; exact strings below |

**New, from the sweep.** (1) All three documents say that the search index is excluded from the export. When the export reads the working copy, `enumerateWorkspaceFiles` takes every file and has no filter, so the index file goes along. One edit in DPD 5.3(a) is enough, because the other passages refer to that section. (2) The export of a member of a shared workspace holds the conversation records of the other members, private ones too, with their account identifier. No published sentence denies this, so no text changes, but it is a defect in the other direction and goes to #15069.

### Edits in the documents

**Privacy Policy 4.7**, paragraph "Art. 15(4) — rights of others (#4319)", two edits, each once per copy (Y1, Y3).

First:

```
Co-uploader attachment metadata is included in the bundle manifest (schema 1.2.0) with
```

```
When the export lists co-uploader attachment metadata in the bundle manifest (schema 1.2.0), which at present it does not do, it does so with
```

Second:

```
This minimization applies only to other members' contributions — your own messages and attachments are returned in full.
```

```
This minimization is meant only for other members' contributions. At present it goes further, because the records of chat messages do not say who wrote them: in every workspace, the text of your own chat messages and of the agent's replies, their usage record (cost and tokens), the agent role and the names of attached files are blank too, and `redactions[]` counts them under the reason `art-15-4-rights-of-others`, which is wrong for your own messages. The files you uploaded are included, and your own turn summaries keep their text. Section 8.1 below says how to get what is missing. *(Corrected <MERGE DATE>, ref #14806: this paragraph previously said that your own messages and attachments are returned in full, and that co-uploader attachment metadata is included in the manifest.)*
```

**Data Protection Disclosure 2.3(l)**, once per copy (Y2):

```
The bundle's `manifest.redactions[]` field discloses the path, reason (`art-15-4-rights-of-others`), and count of redacted rows per table.
```

```
The bundle's `manifest.redactions[]` field discloses the path, reason (`art-15-4-rights-of-others`), and count of redacted rows per table. At present, the same columns are also nulled on the data subject's own chat messages and on the agent's replies, in every workspace, because those rows carry no author `user_id`, and the names and storage paths are nulled in the attachment records of those messages. They are counted under the same reason, which is wrong for the data subject's own messages. Section 5.3(a) says how to obtain what is missing. *(Corrected <MERGE DATE>, ref #14806: this entry previously described the redaction only for messages authored by others.)*
```

**Data Protection Disclosure 5.3(a)**, "Conversations and messages", once per copy (Y4, Y5). The dated note at the end of that item stays as it is:

```
the export leaves the text of the chat messages blank, both yours and the agent's, together with the names of attached files in the message records; the turn summaries keep their text. The draft cards in the Today section of the dashboard are not in the export. Ask us at <legal@jikigai.com> and we will provide the text and the cards, as far
```

```
the export leaves the following blank in the records of the chat messages, both yours and the agent's: the text, the usage record (cost and tokens, and the completed actions of a stopped turn), the agent role, and the names and storage paths of attached files. The export's manifest gives the rights of others as the reason, which is wrong for your own messages (Section 2.3(l)). The turn summaries keep their text. The draft cards in the Today section of the dashboard are not in the export. An export made since about May 25, 2026 can have the same gaps. Ask us at <legal@jikigai.com> and we will provide what is missing, as far
```

**Data Protection Disclosure 5.3(a)**, "Message attachments", once per copy (Y3):

```
co-uploader attachment metadata is included in the bundle manifest (schema 1.2.0, PR #4486 / #4445) with `redacted: true`, `redaction_reason: "art-15-co-uploader"`, `uploader_pseudonym: "member_<hex12>"`; the attachment bytes themselves are NOT included in the ZIP per Art. 15(4).
```

```
when the export lists co-uploader attachment metadata in the bundle manifest (schema 1.2.0, PR #4486 / #4445), which at present it does not do, it does so with `redacted: true`, `redaction_reason: "art-15-co-uploader"`, `uploader_pseudonym: "member_<hex12>"`; the attachment bytes themselves are NOT included in the ZIP per Art. 15(4). *(Corrected <MERGE DATE>, ref #14806: this item previously said that this metadata is included in the manifest.)*
```

**Data Protection Disclosure 5.3(a)**, "Excluded from the export, with reason", search index, once per copy (sweep):

```
the canonical Markdown files are the primary source, exported as described above)
```

```
the canonical Markdown files are the primary source, exported as described above; when the export reads your files from the working copy, the index file in that copy can be included with them *(corrected <MERGE DATE>, ref #14806: this entry previously did not say so)*)
```

**GDPR Policy 5.3**, self-serve bullet, once per copy (Y2):

```
as far as the rights of other people allow (Article 15(4)) *(corrected
```

```
as far as the rights of other people allow (Article 15(4)). Data Protection Disclosure Section 5.3(a) lists everything that is blank; the export's manifest gives the rights of others as the reason for all of it, which is wrong for your own messages *(corrected
```

**Why not in the bullet "Right of Access (Article 15)".** The passage that the panel quotes stands only in the canonical copy. The published page has a shorter bullet without it, so an edit there would reach no reader, and the drift check refuses a change to a line that already differs. The self-serve bullet is the same in both copies and stands in the same section, above it. That the published page lacks the passage is older than this PR; it belongs to the drift work, not here.

Not changed on purpose: the self-serve bullet of PP 8.1. It names the two things that matter most, it is true, and the e-mail bullet below it covers the rest.

### The sweep

I searched the current text of the three documents for every passage on the export, compared it with the code, and checked the lines in which the published copy differs. Dated notes and records are left out.

| Statement | Where | True after these edits |
|---|---|---|
| Your own messages and attachments are returned in full | PP 4.7 | Yes, corrected (Y1) |
| Only other members' content is blanked, for the rights of others; reason and count are in the manifest | PP 4.7, DPD 2.3(l), GDPR 5.3 | Yes, with the added passages (Y1, Y2). In GDPR 5.3 this passage is in the canonical copy only |
| Co-uploader metadata is in the manifest | PP 4.7, DPD 5.3(a) | Yes, corrected (Y3) |
| Conversations, messages and attachments are in the bundle | PP 8.1, DPD 2.3(l) and 5.3(a), GDPR 5.3 | Yes, with the limits in the same item or by reference to 5.3(a) |
| Your own turn summaries are returned "un-redacted" | PP 4.7, DPD 2.3(i), GDPR 3 (turn summaries) | Yes: `insertTurnSummary` sets `user_id` |
| The search index is excluded | PP 4.7, DPD 2.3(ak) and 5.3(a), GDPR 3.7 and 8.4 | Yes, by the edit in DPD 5.3(a), to which the others refer |
| A record "you already receive in full", or "exported in full" (`email_triage_items`) | PP 5 (deadline markers), DPD 5.3(a) | Yes: all columns, read by owner |
| Agent-engine records, beta CRM, personnel notices, member removals, consent and grant ledgers are in the export | PP 4.7 and 8.1, DPD 2.3 and 5.3(a), GDPR 3 and 5.3 | Yes: each is on the allowlist |
| Not in the export: approval requests, erasure record, founder record, run-logs, egress rollup, telemetry, event store, applications, logo, status files, resume record | all three | Yes: the export reads none of them |
| Source of the workspace files, what the manifest and README say about it, no export if they cannot be read | PP 8.1, DPD 5.3(a), GDPR 5.3 | Yes. Very large or deep folders are the exception, see #15069 |
| The export is complete for a person with very many rows | not claimed in words | Open: the row limit, see #15069. Not proven, so no text |

### Head notes

The sentences that the earlier supplements add to block 6 before "The planned change brings" are still added. Blocks 8 and 20 (GDPR Policy) do not change: they already say that Section 5.3 names what the export leaves blank.

**Block 6, new** (Privacy Policy):

```
**Amended:** <MERGE DATE> — Section 5.7 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 11 refers to it. The change is not in effect and has no start date. Until we state one in Section 5.7, a redeploy deletes such work as before, with the exceptions already described there. Sections 5.7 and 11 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Sections 4.7 and 7 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 13 now names more of the words that mark a dated correction. Section 8.1 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 4.7 no longer says that your own messages are returned in full, or that the export's manifest lists the attachments of other members. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 7, new** (Data Protection Disclosure):

```
**Amended:** <MERGE DATE> — Section 4.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 6.4 refers to it. The change is not in effect and has no start date. Until we state one in Section 4.2, a redeploy deletes such work as before, with the exceptions already described there. Sections 4.2 and 6.4 now give December 14, 2026, instead of December 13, 2026, as the date from which a redeploy keeps a working copy whose last save failed. Section 2.3(ak) now says that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 14, 2026, and that the entries of deleted notes are removed from it only for as long as the application uses that copy. Section 5.3(a) now lists small empty status files and the record that the agent keeps to resume a conversation, which are not part of the self-serve export and are provided on request. Section 5.3(a) now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 2.3(l) now says that at present your own messages are blanked too, and Section 5.3(a) that the export's manifest does not list the attachments of other members and that an export read from the working copy can contain the search index file. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### Release note

Block 13 and the second bullet do not change.

**Third bullet, new:**

```
- The self-serve data export at present leaves the text of chat messages blank and does not contain draft cards, and the documents now say so. An export made since about May 25, 2026 can have the same gaps. Write to <legal@jikigai.com> if you want what is missing, and we will provide it, as far as the rights of other people allow.
```

### Fallback

- **Whole set:** all seven edits above go in, with blocks 11, 20 and 21, block 18 and the new third bullet.
- **Data Protection Disclosure alone:** its four edits go in, with block 11, block 19 and the third bullet, which then says "and the Data Protection Disclosure now says so". Its text does not depend on the other two documents.

**Block 11, new** (Data Protection Disclosure):

```
**Amended:** <MERGE DATE> — Section 5.3(a) now lists small empty status files, kept beside a workspace's working copy, and the record that the agent keeps to resume a conversation. They are not part of the self-serve export and are provided on request. Section 5.3(a) now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 2.3(l) now says that at present your own messages are blanked too, and Section 5.3(a) that the export's manifest does not list the attachments of other members and that an export read from the working copy can contain the search index file. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**Block 21, new** (Privacy Policy):

```
**Amended:** <MERGE DATE> — Section 8.1 now says that an email request also covers the personal data that is not part of the self-serve export, and Section 4.7 refers to Data Protection Disclosure Section 5.3(a) for what that is. Section 8.1 now also says that the self-serve export at present leaves the text of chat messages blank and does not contain draft cards, and that we provide both on request. Section 4.7 no longer says that your own messages are returned in full, or that the export's manifest lists the attachments of other members. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### Note for PR #14811

**Block 12, new:**

```
If this PR merges after #15058, keep on both surfaces: the notice "Unsaved work at a redeploy" (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4); the corrected date "One exception applies from December 14, 2026" with its note (PP 5.7 and 11, DPD 4.2 and 6.4, GDPR 2.2); the "that does not keep that copy" wording, the "for as long as the application uses the working copy that holds the index" wording and their notes (PP 4.7 and 7, DPD 2.3(ak), GDPR 3.7 and 8.4); the bullets on status files and the conversation-resume record (DPD 5.3(a), GDPR 5.3); the email bullet in PP 8.1, the sentence in PP 4.7 on what the export does not contain, and the search words in PP 13; the sentences on what the export leaves blank, lists or does not contain (PP 4.7 and 8.1, DPD 2.3(l) and 5.3(a), GDPR 5.3), unless the export has been mended by then; the last sentence of "Security telemetry and the Article 15 bundle" in the GDPR Policy; the "Amended" paragraph in each document. Keep the December 29, 2026 setup-copy text and, in the register, the PA-2, PA-8 and PA-17 amendments for #14806. This PR edits the same lines in DPD 4.2, DPD 6.4 and GDPR 2.2. Re-pin the three hashes, do not merge the two dates, and have the CLO read it again.
```

### Runbook `dsar-manual-supply-excluded-tables.md` (Y6)

Your proposal is right in every part. The chat text gets its own section, the last of the file, so the reference in #15069 to "last section" becomes exact. Each old string occurs once. Your uncommitted edit in step 2 is good and is not touched. This replaces the X1 queries and the reading rule of Supplement 3.

**One rule changes on the new evidence.** Supplement 3 told staff to leave out every message whose writer they cannot tell. In a shared workspace that could hold back all of the person's own text. The application lets only the owner of a conversation write into it (`sendUserMessage`, the resume checks in `ws-handler.ts`), and `sendUserMessage` had that filter already when workspaces with several members arrived. So in the person's own conversations a `user` message counts as theirs, unless its text shows otherwise.

Head of the file:

```
the last section, #14806, stays)
```

```
the last two sections, #14806 and #15069, stay)
```

"Retire the part about the four tables when":

```
Keep this file: the section below stays.
```

```
Keep this file: the two sections below stay.
```

Introduction of the section on the status files:

```
request by e-mail. This section stays when #7487 lands.
```

```
request by e-mail. This section stays when #7487 lands. For chat text, draft cards and the names of attached files, use the next section. It
does not wait for the tool of #15066.
```

Step 3, resume record, up to the end of the step. Both strings have a fence with four marks because the old one contains a fence:

````
- *Resume record:* until the tool exists, supply the conversations from step 1 and the messages of the two queries below by hand. The
  self-serve export does not replace this: at present it leaves the text of the chat messages blank and does not contain the draft cards. The
  messages are not the record itself, which can contain more of the agent's working steps. Never copy a record or a message into a log, an
  issue or a workflow run.

```sql
-- the messages of the person's own conversations
SELECT m.* FROM public.messages m JOIN public.conversations c ON c.id = m.conversation_id
WHERE c.user_id = :uid ORDER BY m.conversation_id, m.created_at;

-- the draft cards
SELECT * FROM public.messages WHERE user_id = :uid AND conversation_id IS NULL ORDER BY created_at;
```

Chat messages have no `user_id`, so the rule "return only rows whose owner column equals `:uid`" does not work for the first query. If the
workspace never had another member, supply all rows. If it has or had one, a person reads each row before it is sent, because a row without
`user_id` does not prove who wrote it. Leave out what another member wrote and each row whose writer you cannot tell, and count them for the
answer. A draft card can name other people: apply the Article 15(4) check to it too.
````

````
- *Resume record:* until the tool exists, supply the messages and draft cards of the next section in its place. They are not the record itself,
  which can contain more of the agent's working steps. Never copy a record into a log, an issue or a workflow run.
````

Step 4:

```
conversations, with the text of other members removed as in the self-serve export. If you cannot tell whose a record is, do not send it; ask
```

```
conversations, and take out the text of other members by step 3 of the next section. Do not take the self-serve export as the model: it
blanks the person's own text too. If you cannot tell whose a record is, do not send it; ask
```

Step 5, the answer:

```
> The self-serve export holds your conversations and turn summaries, but at present not the text of the chat messages and not the draft cards. We attach them: [files, or "you have none"].
> [If any were left out:] We left out [number] messages, because another person wrote them or we cannot tell who did.
```

```
> [If the record is not attached: the answer of the next section, with its files.]
```

End of the file. The new string adds the new section:

```
`soleur:legal:clo` that day how to answer. Then record the request as in "Record the fulfilment".
```

````
`soleur:legal:clo` that day how to answer. Then record the request as in "Record the fulfilment".

## Chat text, draft cards and the names of attached files (until #15069 is live)

The same three sections of the documents promise what the self-serve export leaves blank or does not contain: the text, usage record and agent
role of the chat messages, the names of attached files, and the draft cards. This section applies until the PR for #15069 is live, whether or
not the tool of #15066 exists. That PR changes this section and the sentences in the documents.

**On the day a request arrives:** check the person's identity as above. The answer is due one month after receipt. Everything needed is here, so
do not wait for an issue. Comment on #15069 that a request is waiting, without a name or an id.

**1. The data.** Run as above, against prd, read-only. A response can be cut off at 1,000 rows, so compare the number of rows with a
`count(*)` of the same query and read the rest in parts:

```sql
-- the messages of the person's own conversations
SELECT m.* FROM public.messages m JOIN public.conversations c ON c.id = m.conversation_id
WHERE c.user_id = :uid ORDER BY m.conversation_id, m.created_at;

-- the names of the attached files (the last part of storage_path is the name of the file in the export)
SELECT m.conversation_id, a.message_id, a.filename, a.content_type, a.size_bytes, a.storage_path, a.created_at
FROM public.message_attachments a
JOIN public.messages m ON m.id = a.message_id
JOIN public.conversations c ON c.id = m.conversation_id
WHERE c.user_id = :uid ORDER BY a.created_at;

-- the draft cards
SELECT * FROM public.messages WHERE user_id = :uid AND conversation_id IS NULL ORDER BY created_at;
```

**2. Did a workspace have another member?** This looks at each workspace of the person's conversations. An empty `who` is a member whose account
was deleted, and counts:

```sql
SELECT 'member now' AS what, workspace_id, user_id AS who, created_at AS happened_at FROM public.workspace_members
WHERE user_id <> :uid AND workspace_id IN (SELECT workspace_id FROM public.conversations WHERE user_id = :uid)
UNION ALL
SELECT 'removed', workspace_id, removed_user_id, removed_at FROM public.workspace_member_removals
WHERE removed_user_id IS DISTINCT FROM :uid AND workspace_id IN (SELECT workspace_id FROM public.conversations WHERE user_id = :uid)
UNION ALL
SELECT action_type, workspace_id, target_user_id, created_at FROM public.workspace_member_actions
WHERE target_user_id IS DISTINCT FROM :uid AND workspace_id IN (SELECT workspace_id FROM public.conversations WHERE user_id = :uid);
```

**3. What to send (Article 15(4)).** Chat messages have no `user_id`, so the rule "return only rows whose owner column equals `:uid`" does not
work for them. The application lets only the owner of a conversation write into it. So in the person's own conversations, `user` messages are
the person's and `assistant` messages are the agent's.

- *A workspace with no row in step 2:* send all rows.
- *A workspace with a row in step 2:* a person reads the messages before they are sent. Leave out a message only if its text shows that another
  member wrote it, and count it for the answer. In doubt, ask `soleur:legal:clo`.
- *Draft cards:* they can name other people. Apply the Article 15(4) check to each.
- *Conversations of other members:* do not search them. The person cannot have written there through the application. If they say that they did,
  ask `soleur:legal:clo`.

Never copy a message into a log, an issue or a workflow run.

**4. The answer:**

> The self-serve export holds your conversations, turn summaries and uploaded files, but at present not the text of the chat messages, their usage record, the agent role, the names of attached files or the draft cards.
> We attach them: [files, or "you have none"].
> [If any were left out:] We left out [number] messages or cards, because another person wrote them or because of the rights of another person.
> [If the person is or was a member of another person's workspace:] We did not search conversations that other members started, because only the member who started a conversation can write in it. Tell us if you wrote in one.
> You can complain to a data protection authority (in France, the CNIL) or go to court.

Then record the request as in "Record the fulfilment".
````

### Texts in the app (Y7)

**Not in this PR.** The documents are true without them, the three texts are older than this PR, and an edit of the dialog and the export code would put the date of 2027-01-12 at risk. **But they may not wait for the mended export.** The dialog is what a person reads at the moment of asking, so Article 12(1) applies to it most of all. A separate small PR changes all three by 2027-01-15, unless the mend is live by then. With these strings I do not need to read that PR.

`apps/web-platform/components/settings/dsar-export-dialog.tsx`, two edits:

```
          <li>• Your conversations, messages, and attachments</li>
```

```
          <li>• Your conversations, turn summaries and attachments. At present the text of the chat messages is blank and draft cards are missing: write to legal@jikigai.com to get them</li>
```

```
          Excluded: operational/security telemetry (revocation lists, rate-limit
          counters, push-subscription tokens) — see /privacy-policy §4.7.
```

```
          Not included, among other things: operational/security telemetry
          (revocation lists, rate-limit counters, push-subscription tokens). See
          Section 5.3(a) of our Data Protection Disclosure for what else is missing.
```

`apps/web-platform/server/dsar-export.ts`, `renderDsarExportReadme`:

```
    "This archive holds a copy of the personal data Soleur keeps about you. manifest.json lists every file in it,",
    "with a checksum, and every file that was left out together with the reason.",
```

```
    "This archive holds a copy of personal data Soleur keeps about you. manifest.json lists every file in it,",
    "with a checksum, and the reason for each file that was skipped.",
    "",
    "At present the text of the chat messages is blank, also in your own messages, and draft cards are missing.",
    "Write to the address below to get them. Section 5.3(a) of our Data Protection Disclosure says what else is not in",
    "this archive.",
```

`apps/web-platform/server/account-tools.ts`, `account_export_enqueue`:

```
          "into a signed ZIP URL valid for 7 days. " +
```

```
          "into a signed ZIP URL valid for 7 days. " +
          "At present the text of chat messages is blank and draft cards are missing: tell the user, and that legal@jikigai.com sends them on request. " +
```

### Points to add to #15069

1. **Count check, by 2027-01-15** (Y5): completed self-serve exports since 2026-05-25, by count only. If there are any, the CLO decides the same day what each person gets, and whether point 4 was a disclosure that must be assessed. It does not wait for the mend.
2. **More fields.** The mended export also gives the usage record, the agent role (`leader_id`), and the names and storage paths of the person's own attachments.
3. **Co-uploader list.** `enumerateCoUploaderAttachments` keeps only messages with a `user_id`, and those have no attachments, so the list is always empty. Its reads also drop their errors. The uploader is the first part of `storage_path`.
4. **Too much about others.** The read of `conversations` takes every conversation of each workspace the person belongs to, without looking at `visibility`, and exports all columns: other members' account identifier, document path and times, also for private conversations, plus the empty shells of their messages. Decide with the CLO what a member may get. This part has the same priority as the missing text.
5. **Silent limits.** No table read has a range or a count check, and `supabase/config.toml` sets `max_rows = 1000`; the live value was not read. The file list of the storage and the walk of the workspace files (100,000 files, 16 levels, unreadable folders) also leave things out without a word. A limit that is reached must fail the job or stand in the manifest.
6. **Search index.** Leave `.soleur/cache/kb-semantic/` out of the walk, or keep the new sentence.
7. **Texts to take back when it is mended:** in addition to those listed there, PP 4.7 (two passages), DPD 2.3(l), the two other new passages in DPD 5.3(a), the new sentence in GDPR 5.3, the three texts in the app, and the last section of the runbook.

### Conditions for merge and final read (B1)

- **Condition 1** also covers the seven edits above and the new blocks 6 and 7. **Condition 8:** the `## Changelog` section carries block 13, the second bullet of Supplement 3 and the new third bullet. **Condition 9** also asks that #15069 carries the seven points above with the date 2027-01-15, that the PR for the texts in the app has an issue or a line in #15069 with the same date, and that the runbook has the strings above. **Condition 10** uses the new block 12.
- The other conditions do not change. The code points and the texts in the app do not block this merge.

**With these strings applied exactly as written, this renews my final read of PR #15058.** I do not need to see it again if both copies match this ruling and the checks of condition 7 pass. A finding that only asks for more detail about the export goes to #15069. Come back if a published sentence is shown to be false, if a string does not fit, if another PR changed one of these passages first, or if the setting is present.

**Tried out:** in a scratch copy of head f875d9b753 every old string of the documents occurs once in each copy, all edits apply, each new head note is the present one plus one sentence, and the drift, scope-block and hash checks pass. The same pairs also fit, once per copy, on the result of `apply-text.py` for the full version and for the fallback. The runbook strings occur once in the file with your uncommitted edit, and the strings for the app once each. The four queries ran in SQLite on made-up tables; that shows that the wording is valid there and picks the right rows, no more.

**Not verified:** production data, a real export bundle, the live row limit and the switches (`CC_PERSIST_USAGE`, the invite flag); PostgreSQL itself for the queries; the day on which #4351 reached production (May 25, 2026 is the day of the commit, hence "about"); whether an export was completed since then; whether a real export ever held the search index (this is a reading of the code); the test suites, also for the app strings.

## Supplement 5, on two points of the verifier

Internal v1 ruling, 2026-12-31, draft material, not external counsel. It answers V-1 and V-2 for PR #15058, head 763d262aef. Where it differs from Supplement 4, it wins. In each pair the first string is the old one, as it stands at that head, and the second is the new one. Apply the pairs after those of Supplement 4.

| Point | Decision |
|---|---|
| V-1 | (a) Change it before the merge: one edit in the Data Protection Disclosure, one in the GDPR Policy |
| V-2 | (b) It does not hold the merge. Put it into the same commit, because V-1 opens the branch anyway; at the latest 2027-01-15, under #15069 |

### V-1. Turn summaries, and "everything that is blank"

**The finding is right.** `insertTurnSummary` writes the `user_id` of the conversation's owner, and `exportSqlTable` also reads the conversations of every workspace to which the person belongs. Another member's summary is then blanked. Both sentences are mine, and both say too much.

**The harm is small.** Nobody is told that the export holds something of their own that it does not hold, and DPD 2.3(l) states the rule for other members' messages. It would not justify stopping a correction that is already live.

**It is still changed first.** The sentences are not published yet. To publish a statement that we know to be inaccurate is harder to defend under Article 5(1)(a) than an old error, and "The turn summaries keep their text" can make another member believe that their summaries are handed to colleagues. A later correction would need a dated note for a sentence that was known to be wrong on its first day. The date of 2027-01-12 leaves room.

**Data Protection Disclosure 5.3(a)**, "Conversations and messages", once per copy:

```
The turn summaries keep their text.
```

```
Your own turn summaries keep their text.
```

**GDPR Policy 5.3**, self-serve bullet, once per copy. The new string claims no complete list in one place: Section 2.3(l) has every blanked field, `template_id` too, and the rule for other members' messages.

```
Data Protection Disclosure Section 5.3(a) lists everything that is blank;
```

```
Data Protection Disclosure Sections 2.3(l) and 5.3(a) say what is blank;
```

The Privacy Policy does not change; its Section 4.7 already says "your own turn summaries". `template_id` is not added to DPD 5.3(a): it holds the same technical constant on every chat message and says nothing about the person. The dated notes, the head notes, the release note and block 12 do not change, because the old wording was never published. In the fallback both edits apply; where the Data Protection Disclosure ships alone, only its own.

### V-2. Runbook, last section, step 4

**The finding is right.** Step 2 sees only workspaces in which the person has a conversation. Staff could leave out a sentence that applies. No wrong data goes out, and the runbook is not a published text, so the merge does not depend on it. The sentence now always goes into the answer and carries its own condition, so no further query is needed. Once in the file:

```
> [If the person is or was a member of another person's workspace:] We did not search conversations that other members started, because only the member who started a conversation can write in it. Tell us if you wrote in one.
```

```
> If you share or shared a workspace with other people: we did not search conversations that other members started, because only the member who started a conversation can write in it. Tell us if you wrote in one.
```

If a request arrives before this is in the file, staff include the sentence in every answer.

### Final read (B1)

**It does not stand for head 763d262aef as it is**, because of the two sentences of V-1. **It is renewed for that head with the two edits of V-1 applied exactly as written**, in both copies, with the hashes of the two documents re-pinned and the checks of condition 7 passing; with or without V-2. I do not need to see it again. On the legal side a comparison of the two edits with this ruling is enough as review of the change. The other conditions of Supplement 4 stay.

Come back only if a published sentence is shown to tell a reader something false, if a string does not fit, if another PR changed one of these passages first, or if the setting is present. Further detail about the export goes to #15069.

**Tried out:** in a scratch copy of head 763d262aef each old string occurs once per copy (the runbook string once), and with the V-1 edits applied and the pins renewed the drift, scope-block and hash checks pass.

**Not verified:** production data, a real export bundle, the fallback output with these two edits, `apply-text.py` with this supplement, and the test suites.

## Addendum 12, 2027-01-01: saved work loaded into an existing copy (#15006, PR #15091)

Three reads by the CLO agent. Written down by the lead. It replaces "Part B, draft for #15006" in Addendum 5: the text is now in the register, as the
"2027-01-01 AMENDMENT (#15006" in PA-2.

### First read, 2026-12-31, on the plan

The full text is `clo-plan-read.md` in the spec folder of #15006. Decisions:

1. The design is acceptable with two changes. **R1:** information events are sent in a scope emptied of breadcrumbs and user, and the test looks at the whole event.
   **R2:** limits for the event `undo_kept`. R2 has nothing left to apply to, because the CTO cut that event.
2. The register needs part B, a marker on parts (f) and (g) of the 2026-12-11 amendment and on Exception 3 of the 2026-12-26 amendment, and one addition each in
   PA-8 (b) and (c).
3. The published pages need no edit. Section 5.3(a) of the Data Protection Disclosure already covers an existing copy.

### Final read, 2027-01-01, of the register text against the code

Read at commit `a632f0552c`. **Approved with changes C1 to C5**; once these are in word for word, no further read is needed. They went in word for word. The review read below then changed parts of that text.

| | What was wrong | Now |
|---|---|---|
| C1 | "After a refusal or a failure" the pull from GitHub is left out | Only after `copy_behind`, `copy_diverged` and `copy_update_failed`. After any other outcome, such as a store that could not be reached, it runs |
| C2 | Two refusals were missing | A config that cannot be read in time; the log of HEAD |
| C3 | "the user took back" was too broad, and "without a notice" too | The log belongs to the copy, so another member can have done it. An earlier notice stays |
| C4 | The limit on a stopped fast-forward was understated | Files can be half-written. If the process itself ended, the notice comes only at a later start. Files under `knowledge-base/` can be committed and pushed to the user's GitHub repository |
| C5 | Marker and in-memory note were not exact | A branch whose saved version was taken back does not keep the marker. A later start can replace or remove parts of the note |

- **Checked, no change:** alert fields and the three causes; `forwarded`; warning lines; the membership check before the fetch, and only the member's own saved work; support
  sessions; the token that can read one repository; the agent texts; the three markers; PA-8 (b) and (c).
- **Published documents:** no edit. They were searched by term, not read line by line.
- **DPIA:** not required. There is no new category of data, recipient, transfer or purpose beyond PA-2 and PA-8.
- **Skipped pull, prune in its place:** sufficient. Files that only the newer saved work deletes stay on the disk and in the index until that work is loaded.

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
- **Fix round 1 (section 6 of `clo-review-read.md`):** the step can also leave a marker after a removal if it stops before the membership check (LF1). The WARN lines are named
  case by case, with the system error code (LF2). The register now also says that the step refuses if it would remove a staged file; this rests on the fix of seat finding E1 in the same PR.
  A start that fetched the saved work and found no saved version of the current branch can now remove an earlier marker, by the same check as a start that finds the copy current.
- **Comparison with the final code of that round (E30 to E34):** the step refuses if a file or a link would take the place of a folder that holds more than the last commit has, or
  if something is staged below such a place. A nested git repository that the saved work only removes no longer stops it, and its folder stays. A fast-forward that failed because
  git could not create a lock file is not kept in the note in memory. The WARN line for a branch without a saved version is written also when the marker then goes.
- **Fix round 2 (section 7 of `clo-review-read.md`, E36 to E39):** the rule in the bullet above is replaced by a wider one, and the register now names what is protected instead of each
  case: nothing that is not committed is overwritten or removed. A sparse copy is refused, so the third limit of the review read is gone. The first limit now starts at the step's look at the files.
- **After the last check (section 8 of `clo-review-read.md`, E42 and E43):** the first text of fix round 2 also said "hidden", which was too wide. The step refuses only if a file would be hidden in
  a folder that becomes a nested git repository. New third limit: an ignore rule in the saved work also applies to files that are not committed, and later saves then leave them out.
- **After the full panel (section 9 of `clo-review-read.md`, E45 to E47):** a deletion that was not committed is kept under the same name only. If the saved work renamed the file, its content comes back under
  the new name; this is a new limit. The limit on ignore rules now also names `.gitattributes`. The register no longer counts the limits.
- **After fix round 3 (section 10 of `clo-review-read.md`, E49 to E51):** two new limits. Files of the saved work can be written inside a git repository of the user's, and git then lists that repository's
  files as uncommitted. A deletion is not done in a folder without write permission. The CLO made it a condition of the merge that the automatic commit does not publish the files of such a repository. The condition is met (section 11, E54): the automatic commit leaves out new files below a
  folder with a `.git` of its own, unless the user or the agent has staged them. The test is `apps/web-platform/test/other-repository-not-published-real-git.test.ts`.
  **Superseded 2027-01-01 (#15006): this was not so. See "After fix round 4".**

- **After fix round 4 (section 12 of `clo-review-read.md`, E57 to E62):** the sentence "The condition is met" in the bullet above was wrong for the rule of that time. The last panel showed that the automatic
  commit still published files in a subfolder of such a repository, and the content of a folder that had taken the place of a saved file, in both cases also excluded files. Nothing of it was deployed from this PR; `main` has
  the same fault until the merge. Since fix round 4 the automatic commit gives git only the exact names of files that it has checked, never a folder. As long as it leaves something out, it also takes no deletion to GitHub
  that nobody staged. The CLO read the new rule: the condition is met, with the limits that the register names. The tests are `apps/web-platform/test/other-repository-not-published-real-git.test.ts` and, for the first
  commit of a new workspace, `apps/web-platform/test/workspace.test.ts`. PA-8 (b) has a new purpose (xi): we write to a user whose unsaved work a warning shows to be at risk.

This is an internal sign-off of a draft, not legal advice.
