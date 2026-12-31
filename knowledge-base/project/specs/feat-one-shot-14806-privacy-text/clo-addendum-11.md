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
*(Amended <MERGE DATE>, ref #14806: this passage previously said that the index stays only until the next redeploy. Since December 13, 2026, a redeploy can keep some working copies, and the index in them stays too.)*
```

### 4. DPD 5.3(a)

**A new bullet**, directly after the "Not in the bundle" bullet on the founder legal-acceptance record and before "Excluded from the export, with reason:". These files are personal data provided on request, which is what those bullets are for.

```text
  - **Not in the bundle:** small empty status files that we keep beside a workspace's working copy (described in Section 4.2). They hold no content. Their names and times show when a session last started in an existing copy, whether a member's latest saved work could not be loaded into it, and whether saving a member's work to our repository store did not complete; some names contain a keyed code that stands for that member. They are not part of the self-serve export; request them at <legal@jikigai.com> and they are provided manually. The export's scope is otherwise unchanged. *(Added <MERGE DATE>, ref #14806.)*
```

- **True today: yes.** With the setting absent, the app writes `last-session`, `overlay-pending` and `backup-pending`. The carry files are not written.
- **PP 8.1 and GDPR 5.3: no change.** PP 4.7 refers to the DPD for exclusions. GDPR 5.3 already says that email requests cover items missing from the self-serve export.

### 5. Dated notes

Each is its own paragraph after the "Superseded December 8, 2026" blockquote, before `## 1. Introduction` (PP) or the `---` (DPD, GDPR).

**PP**

```text
**Amended:** <MERGE DATE> — Section 5.7 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 11 refers to it. The change is not in effect and has no start date. Until we state one in Section 5.7, a redeploy deletes such work as before, with the exceptions already described there. Sections 4.7 and 7 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 13, 2026. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**DPD**

```text
**Amended:** <MERGE DATE> — Section 4.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed, and Section 6.4 refers to it. The change is not in effect and has no start date. Until we state one in Section 4.2, a redeploy deletes such work as before, with the exceptions already described there. Section 2.3(ak) now says that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 13, 2026. Section 5.3(a) now lists small empty status files that are not part of the self-serve export and are provided on request. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

**GDPR Policy**

```text
**Amended:** <MERGE DATE> — Section 2.2 gives advance notice of a planned change to what happens to unsaved work in a workspace's working copy when our web servers are redeployed. The change is not in effect and has no start date. Until we state one in Section 2.2, a redeploy deletes such work as before, with the exceptions already described there. Sections 3.7 and 8.4 now say that the hosted search index stays with a working copy that a redeploy keeps, which has been possible since December 13, 2026. The planned change brings no new purpose, data category, sub-processor, recipient, location or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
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
- The documents also say that the search index stays with a working copy that an update keeps, and the Data Protection Disclosure lists small status files that are not in the self-serve export and are provided on request.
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
**Amended:** <MERGE DATE> — Section 5.3(a) now lists small empty status files, kept beside a workspace's working copy, that are not part of the self-serve export and are provided on request. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

### 8. Terms, DPD 8.2 and 13.2, re-consent

**No change.** `TC_VERSION` stays 2.6.2 and there is no re-consent. This PR changes no processing, so neither 30-day clause is triggered. For the start date my earlier ruling on 13.2 stands, and this notice strengthens it. If an arms-length account exists by then, ask me first.

### 9. Note for PR #14811

```text
If this PR merges after #15058, keep on both surfaces: the notice "Unsaved work at a redeploy" (PP 5.7, DPD 4.2, GDPR 2.2) and its pointers (PP 11, DPD 6.4); the "that does not keep that copy" wording and its notes (PP 4.7 and 7, DPD 2.3(ak), GDPR 3.7 and 8.4); the DPD 5.3(a) bullet on status files; the "Amended" paragraph in each document. Keep the December 29, 2026 setup-copy text and, in the register, the PA-2, PA-8 and PA-17 amendments for #14806. This PR edits the same lines in DPD 4.2, DPD 6.4 and GDPR 2.2. Re-pin the three hashes, do not merge the two dates, and have the CLO read it again.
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
- The Privacy Policy, Data Protection Disclosure and GDPR Policy now give advance notice of a planned change: an update of our web servers would keep a workspace's working copy that holds unsaved work, instead of deleting it. This is not in effect and has no start date. Until we state one in these documents, an update still deletes changes that are not in our repository store, with the exceptions described there. Updates can happen many times a day. To lower the risk of losing work, ask the agent to commit it to a branch: committed work is normally saved to our repository store when the session ends, which can be some minutes after the agent's last reply. A save can fail, or an update can cut it off.
```

#### Supplement 2. GDPR 5.3 and PP 8.1: "no change" does NOT hold

The reviewer is right, and I correct answer 4.

- **GDPR 5.3:** the email bullet does cover "the items the self-serve export does not contain". But the self-serve bullet promises only "the records this section lists", and the section lists similar records one by one.
- **PP 8.1:** "the same scope" is too narrow.
- **PP 4.7:** it calls one DPD paragraph "the complete exclusion list". The new bullet stands outside that paragraph, as three existing ones already do.

Each anchor line occurs once per surface and is identical on both.

**GDPR 5.3**, new bullet directly after "**Pending-erasure records (Section 3.18):**" and before "**Internal Jikigai-personnel eligibility…**":

```text
- **Status files beside a working copy:** the small empty status files that we keep beside a workspace's working copy (described in Section 2.2) are **not part of the self-serve export** (Articles 15 and 20). They show when a session last started in an existing copy, whether a member's latest saved work could not be loaded into it, and whether saving a member's work to our repository store did not complete. Request them at <legal@jikigai.com> and we will provide them manually (Data Protection Disclosure Section 5.3(a)). *(Added <MERGE DATE>, ref #14806.)*
```

**PP 8.1**, "Email fallback" bullet. Replace "We will fulfil the same scope manually." with:

```text
We will fulfil the same scope manually and, on request, also provide the personal data that Data Protection Disclosure Section 5.3(a) lists as not part of the self-serve export.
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
- **GDPR Policy:** "Section 5.3 now lists small empty status files that are not part of the self-serve export and are provided on request."
- **DPD:** no change.

#### Supplement 3. Fallback

**It now ships the whole status-file set:** the DPD bullet, the GDPR bullet and the two PP edits. Only the DPD bullet is bound to 2027-01-12. If the others are stuck, it ships alone with the DPD note in answer 7.

**`## Changelog`, whole set:**

```text
- The Data Protection Disclosure and the GDPR Policy now list small empty status files, kept beside a workspace's working copy, that are not part of the self-serve data export. We provide them on request. The Privacy Policy now says that an email request also covers personal data that is not in the self-serve export.
```

**`## Changelog`, DPD bullet alone:**

```text
- The Data Protection Disclosure now lists small empty status files, kept beside a workspace's working copy, that are not part of the self-serve data export. We provide them on request.
```

**Notes for the whole set:** the DPD uses the note in answer 7. The GDPR Policy and the PP use these:

```text
**Amended:** <MERGE DATE> — Section 5.3 now lists small empty status files, kept beside a workspace's working copy, that are not part of the self-serve export and are provided on request. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
```

```text
**Amended:** <MERGE DATE> — Section 8.1 now says that an email request also covers the personal data that is not part of the self-serve export, and Section 4.7 refers to Data Protection Disclosure Section 5.3(a) for what that is. No new purpose, sub-processor, recipient or international transfer. The Terms and Conditions are unchanged (`TC_VERSION` unchanged). Ref #14806. *(The `Last Updated` date above is deliberately unchanged, for the reason tracked at #7465 and #7927.)* Output marked draft-requiring-professional-review.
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
