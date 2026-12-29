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
