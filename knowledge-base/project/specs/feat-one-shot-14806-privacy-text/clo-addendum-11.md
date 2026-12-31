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
