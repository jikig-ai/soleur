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
