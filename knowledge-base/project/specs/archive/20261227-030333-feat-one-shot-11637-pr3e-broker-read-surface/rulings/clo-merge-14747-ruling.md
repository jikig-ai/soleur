# CLO ruling on the trial merge of PR #14747 into PR-3e, 2026-12-27

> Lead's note: in rulings, rows and drafts written before 2026-12-27, "memo section 17" of PR-3e means section 18, and the notice version "`b11-v1`, corrected in place" means `b11-v3`. All edits below are applied.

**Notice and memo numbering are right, and the `b11-v3` texts can go to the review panel after the edits below.** Two edits fix errors: the notice still names `b11-v2` as current in two places, and two memo pointers now lead to the wrong marker. This is not the attestation.

I read the merge commit `84cf54ab80` against #14747 at `2ca494aba0`. HEAD has since moved to `b912c20be0`, which changes only the copy deck. All paths are under `a throwaway worktree`. Each old text occurs once in its file, unless I say otherwise.

## 1. Notice

Ruled by CLO agent, 2026-12-27: accepted with edits N1 to N5 - our s.1.1, 1.2, 1.4 and 2.7 text stays true beside the stored REST body, but two version tokens were missed.

The frontmatter is right. `date` and the history date must be the day PR #14745 merges, so change both if that is not 2026-12-27. The covenant in s.1.3 is identical to #14747's.

File: `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`

**N1 (s.1.1, required)**
- Old: `all current members holding a recorded `b11-v2` notice`
- New: `all current members holding a recorded `b11-v3` notice`

**N2 (s.2.2, required)**
- Old: `e.g. `b11-v2`, never notice text`
- New: `e.g. `b11-v3`, never notice text`

**N3 (s.1.2 heading)**
- Old: `(DPIA Memo §2, Gate B-4, §15 Item 4, and §16)`
- New: `(DPIA Memo §2, Gate B-4, §15 Item 4, §16, §17 and §18)`

**N4 (s.1.1, signed download links).** The list of places a link can end up now has one more.
- Old: `it becomes part of the conversation, like any other command output.`
- New: `it becomes part of the conversation, like any other command output. If a command puts it in the text of a pull request or comment that needs approval, the approval record keeps it with that text (section 1.2 item 2).`

**N5 (history entry).** It left out our changes to the log list.
- Old: `(PR #14634). Takes effect on the merge of PR #14745.`
- New: `(PR #14634). Section 1.2 also states that a read writes no vend line, lists what the egress gateway logs, and adds the line for a refused session and the warning line for a GitHub 401. Takes effect on the merge of PR #14745.`

## 2. LIA, section 9

Ruled by CLO agent, 2026-12-27: replaced as below, and it gets the "Ruled by CLO agent" line - your outcome is right, but the note must also say where the balance for the new traffic is made.

File: `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`. Keep the heading and replace the whole paragraph with:

> Section 7 asks for this assessment to be re-run at any substantive revision of the notice; this note is that re-run. `b11-v3` takes effect on the merge of PR #14745 and changes, apart from the version token, sections 1.1, 1.2, 1.4 and 2.7: requests sent without a credential, the file and package hosts, sessions without the injector, what turning web access off does to them, signed download links, the refusal for private repositories in a fork network, and the log lines that go with them. The three PA-43 stores assessed here gain no column, no purpose, no reader and no retention change, and the non-monitoring covenant is word for word the same. **Outcome: the balancing in this assessment stands, unchanged.** From that merge, read `b11-v2` in section 8 as the version before this one; the covenant and the counsel item in section 6 then refer to `b11-v3`. The new traffic and log lines are assessed not here but in the DPIA memo, section 18. Ruled by CLO agent, 2026-12-27.

## 3. Register

Ruled by CLO agent, 2026-12-27: confirmed, no change - the four markers change the version token only and sit in the same four places as #14747's. PA-43 (c) keeps `b11-v1` as an example, as #14747 ruled.

## 4. Compliance posture

Ruled by CLO agent, 2026-12-27: accepted with edits P1 to P4 - the comment was wrong about the LIA, and the row must not seem to cancel the duty on the public documents.

File: `knowledge-base/legal/compliance-posture.md`

**P1 (our comment)**
- Old: `The LIA and PA-43 change in the version token only.`
- New: `PA-43 changes in the version token only, and the LIA gains a re-read note (its section 9) with an unchanged outcome.`

**P2 (our comment)**
- Old: `R6 and section 15 items 2, 4, 8, 10 and 11:`
- New: `R6, section 15 items 2, 4, 8, 10 and 11, and section 17 item 8:`

**P3 (PA-43 row)**
- Old: `refused until `b11-v3` is recorded.**]**`
- New: `refused until `b11-v3` is recorded. The duty above to drop the token from the GDPR Policy and the DPD stands.**]**`

**P4 (frontmatter)**
- Old: `last_updated: 2026-12-26`
- New: `last_updated: 2026-12-27`

## 5. DPIA memo

Ruled by CLO agent, 2026-12-27: accepted with edits M1 to M9 - no trigger or stop-condition answer changes, but two pointers are now wrong and a few sentences must allow for section 17.

**Still true with the body stored:**
- **Section 6 stop-condition and r10:** the body is kept for the approval record. A forwarded request is not kept at all.
- **Section 18 item 2:** the records of forwards and reads do not change. "The B-4 list gains no field" is true of this PR.
- **r3 and r9:** section 17 item 7 answers them for the body.
- **Frontmatter keys:** both names and their order are right.

File: `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`

**M1 (marker order under section 2 and section 15 item 2).** Move our marker below #14747's in both places. Theirs reaches main first, and later markers go last.

**M2 (Q-1 and R3; occurs twice, change both; required).** "The last marker" was #14747's until M1, and a named pointer cannot go wrong again.
- Old: `see the last marker under section 2.`
- New: `see the marker on `SOLEUR_EGRESS_VEND` under section 2.`

**M3 (section 18 item 2)**
- Old: `writes none either (marker under section 2).`
- New: `writes none either (the marker on `SOLEUR_EGRESS_VEND` under section 2).`

**M4 (section 18 item 7)**
- Old: `could be printed into the conversation or passed on, and can outlive`
- New: `could be printed into the conversation, passed on, or written into a pull request or comment whose text the approval record then keeps (section 17), and can outlive`

**M5 (section 18 item 10)**
- Old: `to cover items 1 to 5 and 7 before use.`
- New: `to cover items 1 to 5 and 7 before use, beside what section 17 item 6 requires.`

**M6 (section 18 item 11).** This replaces my earlier sentence.
- Old: `The LIA and PA-43 change in the version token only.`
- New: `PA-43 changes in the version token only, and the LIA gains a re-read note (its section 9) with an unchanged outcome. A member who holds only an earlier version is refused until `b11-v3` is recorded.`

**M7 (section 18 item 12)**
- Old: `the gates (B-10 as marked) and`
- New: `the gates (B-5 as marked by section 17, B-10 as marked here) and`

**M8 (new marker, directly under section 17 item 8, indented like the other item markers)**

> **Superseded 2026-12-27 (#11637; takes effect on the merge of PR #14745, PR-3e), as to `b11-v2` as the version that admission requires:** it is `b11-v3`, and a member who holds only an earlier version is refused until `b11-v3` is recorded. The duty on the GDPR Policy and the DPD stands. See section 18 item 11.

**M9 (the two lists of markers)**
- Section 18, opening paragraph. Old: `section 15 items 2, 4, 8, 10 and 11 and the frontmatter key`. New: `section 15 items 2, 4, 8, 10 and 11, section 17 item 8 and the frontmatter key`.
- Frontmatter key `addendum_2026_12_26_11637`. Old: `and section 15 items 2, 4, 8, 10 and 11 marked.` New: `section 15 items 2, 4, 8, 10 and 11, and section 17 item 8 marked.`

## 6. "Nobody had received `b11-v1`"

Ruled by CLO agent, 2026-12-27: the statement about delivery is no longer needed - it only justified editing a version in place, and `b11-v3` is a new version. Admission needs the exact current version, so an earlier notice admits no one.

A dated count is still needed, because our posture comment says "PA-43 tables empty". The attestation says:

> **Notice.** `b11-v3` is a new version, so nothing here depends on whether anyone received `b11-v1` or `b11-v2`. Admission requires the exact current version. On [date and time, UTC], a read-only count by [who] found 0 rows in `credential_broker_b1_workspaces`, `credential_broker_b1_personnel` and `credential_broker_b11_notices`, in dev and in prd. Once PR #14745 is merged the text of `b11-v3` is not edited; any change takes the next version. The first delivery records the git blob hash of the text sent.

If #14747 merges but #14745 does not, `b11-v2` stays current and our text is void.

**Also update:**
- **`clo-attestation-notes.md`:** the first line of section F, and the "M 17.x" references, which are now 18.x.
- **#13946:** the item "record `b11-v2` for every member" becomes `b11-v3` once we merge.

## Before the real merge

- If #14747 reaches main at another head than `2ca494aba0`, compare its legal files again before using this ruling.
- `docs/legal`, its mirror and `lib/legal` have no diff against #14747. Keep it that way.

## Not verified

- I ran no tests and read no live flag or table.
- I checked these texts against each other and, for the REST body, against the refusal code in `classifyRequest`. The full sentence-by-sentence check against code belongs to the attestation.
- This is an internal ruling on draft material, not external legal advice.
