---
title: "docs(legal): advance notice on unsaved workspace copies at a redeploy, and the status-file sentence (#14806 task 1b.16)"
date: 2026-12-31
slug: docs-privacy-text-unsaved-copies
branch: feat-one-shot-14806-privacy-text
issue: 14806
closes: none (Ref #14806 only; the issue stays open until WORKTREE_CARRY_UNSAVED is true)
pr: 15058
type: docs
priority: p2-medium
domain: legal
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# docs(legal): advance notice on unsaved workspace copies at a redeploy

## Enhancement Summary

**Deepened on:** 2026-12-31. **Reviewers:** CLO (ruling and supplement), CPO, architecture-strategist, code-simplicity-reviewer. The full agent fan-out of the skill was not run: the change is text and hashes.

1. A re-merge of main with a conflict no longer drops the other PR's text: the script starts from `origin/main` and refuses a branch without it. Tried in a scratch clone with a sibling edit of the DPD: both texts survive.
2. The status files are now also in GDPR 5.3, and PP 8.1 and 4.7 no longer promise less than the DPD.
3. The fallback has its own text, note, changelog and an earlier date (2027-01-08).
4. The release note says how to lower the risk of losing work, in the CLO's words.

## Overview

Publish the CLO's text for task 1b.16 in the Privacy Policy (PP), Data Protection Disclosure (DPD) and GDPR Policy, on both surfaces,
while the carry step is switched off.

**The audit's planned text cannot be published as it stands.** It needs a start date that falls the day after the merge, with the setting
switched on in between (B2). The setting stays absent in this run and has no date. The CLO therefore ruled again on 2026-12-31
(`clo-addendum-11.md` in the spec folder, to be filed as Addendum 11):

- **Published now:** an advance notice without a date, the corrected search-index sentences, the status-file sentence of DPD 5.3(a) with matching sentences in GDPR 5.3 and PP 8.1 and 4.7, and one dated note per document.
- **Held back:** the full rules, **including G1 and G2**, until a later PR that states the start date. They qualify a check that does not run
  yet, and published now they would loosen the erasure promise that is true today. That PR's text (T) is already written in the ruling, corrected against the final code.

This departs from the brief, which asked for G1 and G2 in this PR. It is recorded in `decision-challenges.md`.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Premise validation (2026-12-31).** #14806 is open. PRs #14945 and #14944 are merged (2026-12-30), and later web releases succeeded.
`WORKTREE_CARRY_UNSAVED` is not among the names in Doppler `prd` (the same read did return `GIT_DATA_STORE_ENABLED`). #15006 is open. #14811 and #15038 are open drafts; #15051 is open and ready.

**Already published by PR #14945, not published again:** the five "a working copy on another web server can stay" passages, the setup-copy sentence and their December 29, 2026 notes (PP 7, DPD 2.3(ak) and 10.3(b), GDPR 3.7 and 8.4).

**Already in the register:** PA-2 (carry step), PA-8 (new containers), PA-17 (disconnect record, setup copy). No register edit in this PR.

**What pins or reads the documents**

- `apps/web-platform/lib/legal/legal-doc-shas.ts`: hashes of the canonical files.
- `scripts/lint-legal-mirror-drift-baseline.sh`: both surfaces must change alike. The `**Last Updated:**` line already drifts, so it stays
  untouched and the house form is a separate `**Amended:**` paragraph.
- The test files in Acceptance Criterion 2.

**Learnings applied:** text published ahead of the processing must say so (`2026-05-25-pr1-of-sequenced-legal-disclosures-needs-temporal-qualifiers.md`);
the CLO's read covers a set of paths, so no legal sentence goes into any other file afterwards (`2026-12-04-the-legal-read-had-a-scope-and-my-ops-text-fell-outside-it.md`).

**Property list:** (1) every published sentence is true with the setting absent; (2) both surfaces say the same; (3) the existing passage is unchanged; (4) the text is exactly what the CLO ruled.
**Cut list:** no new test or CI guard. `apply-text.py --verify` checks the working tree against `origin/main` plus the ruling's text blocks, and the existing gates cover the rest.

**Tried at plan time** on the final text, in a scratch clone at `10b1bc8797`: the five vitest files (226 tests), the two bun files (60), the three lints and markdownlint pass. The runbook edit is not covered by that.

## The text and where it goes

One source: the text blocks in `clo-addendum-11.md` (the ruling and its supplement; the supplement wins). `apply-text.py` in the same folder reads
them, so nothing is retyped. It starts from `origin/main`, never from the working tree. The dry run passes on `10b1bc8797`: every anchor occurs exactly once per place on both surfaces.

| Place | Canonical anchor | Edit |
|---|---|---|
| PP 5.7, GDPR 2.2 | entry with "One exception applies from December 13, 2026" | notice N added at the end of the entry |
| DPD 4.2 | the same entry, a table cell | notice N added before the cell ends |
| PP 11, DPD 6.4 | second entry with the same passage | pointer P added at the end |
| PP 4.7 | "until the next redeploy, workspace deletion" | "until the next redeploy that does not keep that copy (Section 5.7), workspace deletion" |
| PP 7, DPD 2.3(ak), GDPR 3.7 and 8.4 | "until the next application redeploy," | "until the next application redeploy that does not keep that copy (Section 5.7 / 4.2 / 2.2)," |
| PP 7, GDPR 8.4 | "removed on application redeploy without" | "removed on an application redeploy that does not keep that copy, without" |
| DPD 2.3(ak) | "continues on workspace sync until redeploy or workspace deletion." | "continues on workspace sync for as long as the application uses the working copy that holds the index." |
| the five index passages | after the December 29 note; in PP 4.7 before "Observability and feature gating" | passage note |
| DPD 5.3(a) | after the founder legal-acceptance bullet | new "Not in the bundle" bullet on the status files |
| GDPR 5.3 | after the "Pending-erasure records" bullet | new bullet on the status files |
| PP 8.1, "Email fallback" | "We will fulfil the same scope manually." | adds the data that DPD 5.3(a) lists as not in the export, with a note |
| PP 4.7, "Right of access / portability" | the sentence on "the complete exclusion list" | points to DPD Section 5.3(a), with a note |
| head of each document | after the "Superseded December 8, 2026" blockquote | `**Amended:**` paragraph |

The notice N, the text most users will read:

> **Unsaved work at a redeploy (advance notice, not in effect yet):** A working copy can hold changes or commits that our repository store does not hold. Until we state a start date here, a redeploy deletes them together with the working copy, except as described earlier in this entry. We plan to change this, and we may still alter or drop the plan. […]

The rest of N and the other blocks are in the ruling, answers 1, 3, 4 and 5, and in its supplement.

## User-Brand Impact

- **If this lands broken, the user experiences:** a published policy that says unsaved files are kept at an update while they are still deleted, so they leave work unsaved and lose it. Or they ask by e-mail for the data that the policy says is not in the export, and get an incomplete answer (the runbook section and #15066 cover this).
- **If this leaks, the user's [data / workflow / money] is exposed via:** nothing new; the change is text only and holds no personal data.
- **Brand-survival threshold:** single-user incident

`soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

The only file under `apps/` is a list of hashes; no code path, log or alert changes.

```yaml
liveness_signal:
  what: the published legal page answers 200
  cadence: on demand, after the docs deploy
  alert_target: none new; a failed deploy-docs.yml run shows in GitHub Actions
  configured_in: .github/workflows/deploy-docs.yml
error_reporting:
  destination: GitHub Actions (the hash check and the drift lint fail the PR)
  fail_loud: true
failure_modes:
  - mode: a hash does not match its document
    detection: check-tc-document-sha.sh and legal-doc-shas-guard.test.ts
    alert_route: red PR check
  - mode: the docs deploy fails and the old text stays live
    detection: Acceptance Criterion 7
    alert_route: failed workflow run
logs:
  where: GitHub Actions run logs
  retention: the repository's default
discoverability_test:
  command: curl -s -o /dev/null -m 10 -w '%{http_code}' https://soleur.ai/legal/privacy-policy/
  expected_output: "200"
```

## Files to Edit

- `docs/legal/privacy-policy.md`, `docs/legal/data-protection-disclosure.md`, `docs/legal/gdpr-policy.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`, `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`, `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`: three hashes
- `knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md`: Addendum 11 with its supplements, written by the script; the latest supplement wins
- `knowledge-base/engineering/operations/runbooks/unsaved-copies-at-a-redeploy.md`: the gate for `true` names the start-date PR
- `knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/tasks.md`: 1b.16 and 1b.17
- After the review: `knowledge-base/engineering/operations/runbooks/dsar-manual-supply-excluded-tables.md` (how staff answer a request) and
  `plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-by-meaning.md` (one sentence, twice)

## Files to Create

None beyond the planning files in the spec folder (`clo-addendum-11.md`, `apply-text.py`, `tasks.md`, `decision-challenges.md`).

## Open Code-Review Overlap

None (106 open `code-review` issues checked for the three documents and the hash file).

## Implementation Phases

The script is `knowledge-base/project/specs/archive/20261231-151600-feat-one-shot-14806-privacy-text/apply-text.py`. When the folder is archived before the merge, use its path under
`specs/archive/`; the script finds its files from its own place. Write the full path in each command (shell variables do not last between calls). Run from the worktree root.

### Phase 1: the documents

1. `git fetch origin main && git merge origin/main`.
2. `python3 -I <script> --date <today, UTC> --apply`. It writes the six documents, the three hashes and the audit.
3. Run the checks of Acceptance Criterion 2.
4. Comment on #15006: the date and command of the fallback below, so that the 2027-01-12 item is on record outside this session.

### Phase 2: the records

1. Runbook: replace "after the published text is live on all three pages with the date set as in conditions B2 and B3 of the audit (task 1b.16)" (it spans two lines)
   with the runbook block of the ruling, answer 6.
2. Archived `tasks.md`:
   - tick 1b.16 and add: "Done in PR #15058 as an advance notice without a date (audit, Addendum 11). The full rules, G1 and G2 wait for the start-date PR, see 1b.17."
   - add to 1b.17: "Before `true`, the start-date PR publishes text T of the audit's Addendum 11 (answers 2 and 6), read by the CLO again. If there is no start date by
     2027-06-30, the CLO rules on the notice." and then the block of the supplement's answer 4 (what to do if the plan is dropped).

### Phase 3: read, review, merge

1. PR title with "advance notice" in it, never "keep unsaved work" (CPO condition). PR body: `Ref #14806`; `## Changelog` with the first bullet of the supplement's answer 1 and
   the second bullet of the ruling's answer 6; the `TC_VERSION` assessment (no bump, ruling answer 8); one line that the CLO holds G1, G2 and the full rules back.
2. **CLO final read (B1)** by `soleur:legal:clo`, read-only, on the diff of the six documents, the hash file, the audit, the runbook and the PR body, against conditions 1 to 9
   of the ruling as changed by its supplement. Tell it that G1 and G2 are absent and why. A change of wording goes into `clo-addendum-11.md` first, then `--apply` again.
3. Post the ruling's note (answer 9) on #14811, with GDPR 5.3, PP 8.1 and the PP 4.7 sentence added to its list. Post nothing on #15038 or #15051.
4. On the day of the merge: `git fetch origin main && git merge origin/main`. If one of the script's files conflicts, do not edit it by hand: run `--apply`, resolve any other file,
   `git add`, commit. Then `--apply` with that day's date, commit, push, and `--verify` on the commit.
   A run with only a new date or unrelated changes from main needs no new read. If #15038 or #14811 merged first and changed a sentence next to ours, the CLO reads again.
5. Read the live setting once more (Acceptance Criterion 6), then merge, not close to midnight UTC. If the merge still lands on another day, a follow-up PR replaces the printed
   date in the six documents and the hashes the same day (the script cannot do that once the text is on main).

**After the merge:** the web release that follows deletes unsaved copies as every release does today; that is not new.

### Fallback: the status-file sentences alone

**Trigger:** the PR is not merged by Friday 2027-01-08 12:00 UTC. If the session ends unmerged before that, arm a one-time reminder for that hour. DPD 5.3(a) must be live by 2027-01-12.

1. `python3 -I knowledge-base/project/specs/archive/20261231-151600-feat-one-shot-14806-privacy-text/apply-text.py --date <today, UTC> --only-status-files --apply`, then the same with `--verify` in place of `--apply`. It writes the DPD, GDPR 5.3 and PP 8.1 and 4.7 sentences with their own notes, and leaves everything else in the documents as on `origin/main`.
   If only the PP or GDPR sentences are stuck, the DPD bullet, its own X1 edit of supplement 3 and its edits of supplements 4 and 5 ship alone, with block 11 (ruling answer 7, by hand). The release note is then block 19
   with the third bullet, which says "and the Data Protection Disclosure now says so".
2. Put the runbook `unsaved-copies-at-a-redeploy.md`, the archived `tasks.md` of `feat-12870-worktree-flush` and the blog post back to `origin/main`
   (`git restore --source=origin/main --staged --worktree <the three paths>`): on this branch the first two already say that the advance notice is published, and the CLO
   excludes the blog edit from the fallback. The later PR of step 5 brings back all three, with the new lines of 1b.17. Then put the reminder header of this
   branch (title, `last_reviewed`, `review_cadence`) back on that runbook, so that the reminder issue of 2027-04-01 is filed on this path too. Leave 1b.16
   unticked and write only that the 5.3(a) item is done. Give the PR a title without "advance notice".
3. `## Changelog`: the "whole set" text (block 18) and the third bullet of supplement 4 (block 19 if the DPD ships alone, see step 1). No note on #14811 about the notice, and no "done" comment on #14806.
4. The same CLO read and criteria, with `--only-status-files`; Acceptance Criterion 7 then expects 0 0 0 0 2 1 (Privacy Policy), 0 2 0 0 1 1 and 0 2 0 0 1 1.
5. The rest follows in a later PR under the supplement's rule (answer 3): each note names only what its own PR changes. The script needs that change first and stops without it.

## Coordination

| PR | Touches | Expected |
|---|---|---|
| #14811 (draft, held by the owner) | DPD 4.2 and 6.4, GDPR 2.2 on the same lines; the three hashes; the register | merges second and keeps both texts; gets our note |
| #15038 (draft) | the three documents, other passages | whoever merges second re-merges main; for us that is Phase 3, step 4 |
| #15051 (ready) | the register only | no conflict: this PR does not edit the register |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "The published text in the Data Protection Disclosure, Privacy Policy and GDPR Policy, in every mirrored copy" | Phase 1 | mapped |
| 2 | "plus whatever pins those files" | Phase 1, `legal-doc-shas.ts` | mapped |
| 3 | "The sentence on the small empty status files in section 5.3(a) of the Data Protection Disclosure" | Phase 1, DPD 5.3(a) row | mapped |
| 4 | "if the rest gets stuck, ship it alone by then" | Fallback | mapped |
| 5 | "G1 (Addendum 9) and G2 (Addendum 10), directly after the passage they name, in all three documents" | — | descoped — justification: the CLO holds them for the start-date PR (Addendum 11, answer 1); the brief sends legal wording forks to the CLO |
| 6 | "The CLO agent (soleur:legal:clo) reads the final text again, G1 and G2 included (B1), before merge" | Phase 3, step 2 | mapped |
| 7 | "Check that every published sentence is true with the setting absent" | the CLO ruling; Phase 3, step 5 | mapped |
| 8 | "the plan includes leaving it a note saying which passages this PR changed" | Phase 3, step 3 | mapped |
| 9 | "plan for a re-merge of main before merge" | Phase 3, step 4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| six documents, hash file | asks 1–3 | asked |
| audit addendum | — | inferred — justification: the CLO's merge condition 9; the ruling must be on record (B4) |
| runbook gate | — | inferred — justification: the CLO's merge condition 9; without it the gate for `true` would count this notice as the full text |
| archived `tasks.md` | "Implement and ship task 1b.16" | asked |
| search-index sentences | "Published wording" | asked |
| status-file sentences in GDPR 5.3, PP 8.1 and 4.7 | — | inferred — justification: the CLO's supplement, answer 2; without them the GDPR Policy and PP promise a narrower manual export than the DPD |

### Split Assessment

- Subsystems touched: 4 — `docs`, `plugins/soleur`, `apps/web-platform`, `knowledge-base`
- Planned files: 10 | Estimated changed lines: about 330, most of them the filed addendum
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The four roots are one text with its mirror, its hash and its record, and the gates require them together.

## Acceptance Criteria

Before the merge, on the pushed commit (`git status --porcelain` empty, `HEAD` equal to its upstream):

1. `python3 -I <script> --date <merge day> --verify` prints `ALL OK (verified)`. It fails on another day than today and on a branch without the current `origin/main`.
2. The local checks pass:
   - `bash scripts/lint-legal-mirror-drift-baseline.sh`, `bash apps/web-platform/scripts/check-tc-document-sha.sh`, `bash scripts/lint-legal-scope-block-placement.sh`
   - in `apps/web-platform`: `./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/seo-config-rules.test.ts test/financial-claim-census-guard.test.ts test/legal-acceptance/published-retention.test.ts`
   - from the root: `bun test plugins/soleur/test/pqc-legal-guardrails.test.ts plugins/soleur/test/segment-b-positioning-guard.test.ts`
   - `node_modules/.bin/markdownlint -c .markdownlint.json` on the six documents, the audit and the runbook
3. `git diff origin/main...HEAD --name-only` lists only the files above and this run's planning files (also under `archive/`). `knowledge-base/legal/article-30-register.md` is not among them.
4. The CLO's final read confirms conditions 1 to 9 of the ruling as changed by its supplements, quoted in the PR. A later commit that only changes the date or merges unrelated main needs no new read.
5. The PR body has `Ref #14806`, no closing keyword, and the changelog text. The title says "advance notice". The note is on #14811.
6. The setting is absent, read fail-closed (prints `absent`):

   ```bash
   n=$(doppler secrets --only-names --json -p soleur -c prd) && grep -q GIT_DATA_STORE_ENABLED <<<"$n" && ! grep -q WORKTREE_CARRY_UNSAVED <<<"$n" && echo absent
   ```

After the merge:

7. The `deploy-docs.yml` run and the web release of the merge commit succeed. The live pages print 2 0 2 3 2 1, 2 2 2 1 1 1 and 1 2 1 3 1 1 (widened after the review):

   ```bash
   for p in privacy-policy data-protection-disclosure gdpr-policy; do h=$(curl -fsS -m 20 "https://soleur.ai/legal/$p/") || { echo "$p unreadable"; continue; }
     printf '%s' "$p"; for s in 'Unsaved work at a redeploy' 'small empty status files' 'date corrected' 'that does not keep that copy' 'rights of other people allow' 'wrong for your own messages'; do printf ' %s' "$(grep -o "$s" <<<"$h" | wc -l)"; done; echo; done
   ```

   The GitHub release of that merge carries the changelog text the same day.
8. A comment on #14806 says that 1b.16 is done as an advance notice and that the start-date PR belongs to 1b.17, and that the CLO is asked again by 2027-06-30 if there is no start date (a reminder issue is filed on 2027-04-01). A comment on #15006 says that its DPD 5.3(a) item is published. Both issues stay open.
9. #15069 carries the points of the CLO's supplement 4, with 2027-01-15 as the date for the count check and for the three texts in the app (true before the merge as well).

## Domain Review

**Domains relevant:** Legal, Product

### Legal

**Status:** reviewed
**Assessment:** CLO ruling of 2026-12-31 (`clo-addendum-11.md`). Supplement of the same day on four review points. No `TC_VERSION` bump, no re-consent, no waiting period: no processing changes. The CLO reads the diff again before the merge.

### Product

**Status:** reviewed
**Assessment:** CPO sign-off of 2026-12-31, with two conditions. (1) The CLO rules on a sentence in the release note on how to lower the risk of losing work: ruled, reworded in the
supplement (answer 1). (2) The PR title says "advance notice": Phase 3, step 1. Its advice to remove the notice if the plan is dropped is in 1b.17. Not blocking: there is no in-app
warning about loss at an update; the CPO suggests an issue if `true` is not close.

### Product/UX Gate

**Tier:** none (published legal text; no page or component changes)
**Pencil available:** N/A (no UI surface)

No infrastructure, no new processing, no architectural decision (ADR-358 already records the carry step; no C4 element or edge changes), no new guard.
