---
title: "Counsel review audit - #14806 task 1b.16 (advance notice on unsaved work at a redeploy, and corrections on the search index and the data export): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-31
issue: 14806
pr: 15058
related: [14811, 15069, 7465]
head_read: "c35ff82ec34d3f0e4bf3c758690b0b5b9be962e1"
merge_base: "9218f891b093826bfcd7be0189673b07acd5e743 (main at the time of the read)"
status: SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)
disposition: "DISCHARGED for the merge of PR #15058, subject to the merge-day conditions M1 to M5 below (void if unmerged). It does not cover switching the setting on or the start-date PR. Internal CLO-agent attestation on draft material, not external legal advice."
ruling: "knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md (Addendum 11 and its Supplements 1 to 5)"
brand_survival_threshold: single-user incident
re_evaluation_triggers: "1. The start-date PR, always. OR 2. WORKTREE_CARRY_UNSAVED is present in the production configuration before that PR is live. OR 3. Another PR changes one of these passages, or a sentence next to one, before the merge. OR 4. A published sentence is shown to be false. OR 5. No start date by 2027-06-30, or the plan is dropped. OR 6. For external counsel: first arms-length user, a transfer out of the EEA, or a regulated industry."
---

# Counsel review audit - #14806 advance notice (PR #15058): CLO Counsel Review Attestation

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto. **What the PR publishes.** An advance notice, without a start date, that a redeploy would later keep working copies with unsaved work. It also corrects sentences on the search index, on one date, and on what the self-serve export leaves out. No processing changes.

## Verdict per artifact

| Artifact | Canonical (`docs/legal/`) | Published copy (`plugins/soleur/docs/pages/legal/`) |
|---|---|---|
| Privacy Policy | APPROVED | APPROVED |
| Data Protection Disclosure | APPROVED | APPROVED |
| GDPR Policy | APPROVED | APPROVED |

`apply-text.py --verify` for December 31, 2026 reports `ALL OK (verified)`. The edits are the same in both copies of each document. No placeholder is left, the `Last Updated` lines are unchanged, and the hash, scope-block and mirror-drift checks pass.

## Sentences checked against the code

| Published statement | Code | Result |
|---|---|---|
| The export blanks the text, usage record, agent role and attachment names of chat messages, your own included, and gives the rights of others as the reason. Exports since about May 25, 2026 can have the same gaps | `REDACTION_REASON`, `exportSqlTable`, `LEGACY_NULL_IS_SUBJECT`, `MESSAGE_REDACT_FIELDS`, `ATTACHMENT_REDACT_FIELDS`; the inserts in `agent-runner.ts` and `cc-dispatcher.ts` set no `user_id`; #4351, committed that day | True |
| Your own turn summaries keep their text; the files you uploaded are included | `insertTurnSummary` sets `user_id`; `enumerateChatAttachments` | True |
| Draft cards are not in the export | `insertDraftCard` sets no conversation; `exportSqlTable` reads messages by conversation | True |
| At present the manifest lists no attachments of other members | `enumerateCoUploaderAttachments` needs a message with another person's `user_id`; no insert of a message with attachments sets one | True |
| The index file can be in an export read from the working copy | `enumerateWorkspaceFiles` has no filter for it | True |
| Status files are empty; some names hold a keyed code | `writeGitDataMarker`, `gitDataMarkerPath`, `touchLastSession` | True |
| A redeploy still deletes unsaved work, except as already described | `carry_prepare` (absent means `off`), `reap_worktrees_generations` | True |
| The check only reads and counts | `CARRY_MODE=report`: read-only mount, no mark, no move, the reap runs as before | True |

## Legal points

- **Lawful basis:** no new processing, so no new basis and no change to the register now. The notice and the corrections serve Articles 5(1)(a), 12 and 13.
- **Retention:** unchanged today. The notice says plainly that the planned copies would have no fixed time limit, and names the review after 30 days without use and the events that end the storage. **Consent:** none needed; `TC_VERSION` is unchanged.
- **Access right:** the export gaps are disclosed, with a way to get what is missing by email. The repair of the export is #15069, and does not hold this merge.
- **Held for the start-date PR:** the full rules (text T) and the qualifications G1 and G2. None of them is in the published files. That PR also amends register PA-2.

## Conditions for merge day

- **M1:** The printed date is the UTC day of the merge. If it slips, run `apply-text.py` with the new date and re-pin the three hashes. That alone needs no new attestation.
- **M2:** `WORKTREE_CARRY_UNSAVED` is still absent from the production configuration (names only). It was absent on 2026-12-31. If it is present, stop and come back to the CLO.
- **M3:** No other PR has changed one of these passages or a neighbouring sentence. If one has, the text comes back to the CLO.
- **M4:** The checks of Addendum 11, condition 7, are green on the final head. The note for PR #14811 (block 12) is already posted there, word for word.
- **M5:** After the merge, all three pages are read back live. No setting is changed.

**Not verified:** a real export bundle, production data, the live hosts, the rendered pages and the full test suites.
