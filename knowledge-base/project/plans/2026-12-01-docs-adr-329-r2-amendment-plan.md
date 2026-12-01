---
title: "docs(adr): amend ADR-329, R2 moves to the Soleur account as a target (#13199 P0)"
type: docs
date: 2026-12-01
slug: docs-adr-329-r2-amendment
branch: feat-one-shot-13199-adr-329-r2-amendment
issue: 13199
lane: single-domain
priority: p2
domain: engineering
brand_survival_threshold: none
---

# docs(adr): amend ADR-329, R2 moves to the Soleur account as a target (#13199 P0)

## Enhancement Summary

Deepened 2026-12-01, scaled to a one-file documentation change. One CTO agent ruled the five wording and placement
forks. The final text was applied to a scratch copy, AC1 to AC7 and AC9 were run on it, and it merged without
conflict with PR 13169. Review then changed the attribution line, the lead's Load Balancing sentence and its paragraph
break, by a second CTO ruling; the blocks below carry the final text. No broad research or review fan-out was run, at the caller's instruction.

Changes from the first draft: the Cost Impacts lead no longer says that booked burn is unchanged (that turns false when
PR 13169 merges) and it dates the saving after the last charged Pro period.

## Overview

ADR-329 decided that R2 stays on the legacy Cloudflare account. #13199 moves R2 to the Soleur account, so the decision
record changes first. This PR is P0 of the ruling in comment 7279117255: one dated section in ADR-329, one pointer under
the H1, and the restated Cost Impacts lead. It changes no configuration, and nothing moves.

Spec lacks valid `lane:` (there is no spec.md); set to `single-domain` because one record in one domain changes.

## Research Insights

**Premise Validation (2026-12-01).** #13199, #13201, #12931, #12983, #13198 and #9294 are open. PR 13211 is on `main`
(`ac626b2cde`), so the "$0" sentence is already corrected and only the lead remains. Step 6 of #12931 is green and the
freeze is over (7289711259), so ruling item 2's timing condition is met. The only open change naming #13199 is this
branch's own draft, PR 13254. PR 13169 (head `fc17a284ca`) is the only other open PR touching the ADR.

**Ledger rows** (`knowledge-base/operations/expenses.md`): `soleur.ai` (new zone Free at $0), `Cloudflare Pro (legacy
account)` 25.00 `retired`, `Cloudflare Load Balancing (legacy account)` 5.00 `active`, `Cloudflare R2 (cla-evidence)`
0.00 `active`, `Cloudflare Load Balancing` 5.00 `approved-not-billing` (PR 13169 moves it to `active`).

**Merge check.** With the placements below, `git merge-file` against PR 13169's copy of the ADR gives 0 conflicts and
keeps both changes.

**Property List.** (P1) A reader of ADR-329 learns that R2's location is now a target change and that the legacy
endpoint, bucket and pin still apply. (P2) The status field is not read as covering the amendment. (P3) The Cost Impacts
lead agrees with the ledger, before and after PR 13169 merges.

**Cut List.** New ADR: rejected by the ruling (its dissent). Inline pointers at Decisions 1 and 2 and Option C, C4 edit,
ADR-006 and runbook edits: rejected by the ruling or true until the cutover. Shrink-only guard: P1, its own PR.

**Functional overlap and community discovery.** Skipped: no code, stack or skill is added.

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`

## Files to Create

None outside the pipeline's own records (this plan, the spec directory, their archive moves, and `knowledge-base/INDEX.md`
if the pipeline regenerates it). "Only the ADR file" is the substantive change.

## Open Code-Review Overlap

None: no open `code-review` issue body names ADR-329 (queried 2026-12-01).

## Implementation

All three edits are in the one ADR file. Do not move or reflow any existing line. Do not begin a wrapped line with `#`.
Text is quoted exactly; line wraps are allowed.

### 1. Pointer under the H1

Between the H1 and the `Plan:` line, a blank line on each side:

```markdown
> **Amended 2026-12-01 (#13199):** moving R2 to the Soleur account is now the target; until each group's cutover is
> recorded, the legacy endpoint, bucket and pin remain in force. See the 2026-12-01 amendment below.
```

### 2. Dated section

Between the closing paragraph of the Decision ("Status flips to `accepted` when …") and `## Consequences`:

```markdown
## Amendment 2026-12-01 (#13199): R2 moves to the Soleur account (target)

Ruled by CTO agent, 2026-11-30 (#13199 comment 7279117255, item 1). Epic: #13201.

R2 moves to the Soleur account (#13199). This replaces Decision 1's R2 clause, Decision 2's `cf_r2_account_id` pin and
Option C's rejection, as a target; until each group's cutover is recorded, the legacy endpoint, bucket and pin remain in
force. This amendment stays adopting until #13199 closes; ADR-329's `accepted` flip covers only the zone split.
```

Exactly these two paragraphs: no ordering, cost, C4 or dissent text.

### 3. Cost Impacts lead

Replace only the sentence "Neutral to slightly lower." with the text below and a blank line. Every byte from "The old
zone's Pro plan was billed" onward stays identical, including "Load Balancing (about $5/mo base) is deferred.", which
PR 13169's addendum quotes.

```markdown
Lower than what was billed, after the last Pro period (charged 2026-11-21, to 2026-12-20): ledger row `Cloudflare Pro
(legacy account)`, 25.00 a month, is `retired`, and the new zone is on Free at $0 (row `soleur.ai`). That row was never
in booked burn, so retiring it does not lower booked burn. No saving is counted for Load Balancing: ledger rows
`Cloudflare Load Balancing (legacy account)` and `Cloudflare Load Balancing` both read 5.00. (Lead restated
2026-12-01, #13199; it said neutral to slightly lower.)
```

### 4. Ship

- Before arming: re-read the #12931 comments for a new freeze and re-run the PR 13169 merge check (it may have merged;
  then rebase and keep both). Post one line on #12931: PR 13254 (ADR-329 amendment, one file) is about to be armed.
- PR body says `Ref #13199` and `Ref #13201`, with no closing keyword before any issue number.
- After the merge: one line on #12931 with the merge SHA. Tick "Amend ADR-329 (CTO)" in #13199's body; the issue stays open.
- The web deploy on `main` is red and owned elsewhere (#9294): this PR opens no fix for it. The release workflow's path
  filter does not include `knowledge-base/`.

## Non-Goals

P1 guard (ruling item 6, a separate later PR) and P2 to P7 (after #12931 Phase 5). Both are tracked by #13199. No state
bucket, key, backend, Doppler or production write; nothing is cancelled, revoked or deleted.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing on the product; an engineer or agent reading ADR-329 could
  believe R2 has already moved and point a root at an endpoint that does not exist yet.
- **If this leaks, the user's data is exposed via:** no vector; the text is already public in #13199 and the ledger.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** none, because no runtime path reads the ADR.
- threshold: none, reason: the diff is one decision record plus pipeline records, with no sensitive path.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-329 in place, per the ruling. `status: adopting`, title and filename do not change.

### C4 views

No C4 edit, by ruling item 2. Checked `model.c4`'s `cloudflare` element (two accounts, R2 on the legacy one), the
`hetzner -> cloudflare` header-backup edge and the `github -> cloudflare` edge: each describes the state in force until a
cutover. No actor, system, store or access relationship changes with this PR; P7 carries the C4 edit.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "a dated section plus a pointer under the H1" [brief] | Implementation 1 and 2 | mapped |
| 2 | "status, title and filename unchanged; use the ruled text verbatim" [brief] | Implementation 2, AC1, AC3 | mapped |
| 3 | "restate the Cost Impacts lead" [brief] | Implementation 3 | mapped |
| 4 | "The ruling says the merge is announced on #12931" [brief] | Implementation 4 | mapped |
| 5 | "PR uses `Ref #13199`, `Ref #13201`, never Closes" [brief] | Implementation 4, AC8 | mapped |
| 6 | "both must survive, so avoid those hunks as far as possible" [brief] | Implementation placements, AC5 | mapped |
| 7 | "Amend ADR-329 (CTO)." [issue #13199] | Files to Edit | mapped |
| 8 | The other #13199 work items [issue #13199] | — | descoped — justification: "Implement #13199 P0 only" [brief] |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ADR-329 edit | "Touch ONLY the ADR-329 file for the substantive change" | asked |
| Ticking the first task in #13199's body | — | inferred — justification: the issue stays open, so its checklist is the only record that P0 landed |
| Freeze re-read before arming | — | inferred — justification: ruling item 2 bars a merge in a dispatch window, and a later window may open |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 1 | Estimated changed lines: 20
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

With `F` the ADR path and `M=$(git merge-base origin/main HEAD)`:

- [x] AC1: frontmatter, H1 and filename are unchanged: `diff <(git show $M:$F | sed -n 1,13p) <(sed -n 1,13p $F)` is empty.
- [x] AC2: `git diff --numstat $M -- $F` shows 1 deleted line: `git diff --numstat $M -- $F | cut -f2` prints `1`.
- [x] AC3: the ruled text is verbatim. This prints `1`:
  `python3 -c "import sys;n=lambda s:' '.join(s.split());print(n(open(sys.argv[1]).read()).count(n(sys.stdin.read().split('Text: \"')[1].split('\" Dissent')[0])))" $F < <(gh api repos/jikig-ai/soleur/issues/comments/7279117255 --jq .body)`
- [x] AC4: in order: pointer before `Plan:`; the amendment heading after "Status flips to `accepted`" and before
  `## Consequences`; nothing else is added outside Cost Impacts.
- [x] AC5: `git merge-file -p` of this copy with PR 13169's copy against their base exits 0 (or 13169 has merged and its
  Decision 4 note, its addendum and this section are all present).
- [x] AC6: `grep -c 'Neutral to slightly lower\.' $F` prints `0`; "The old zone's Pro plan was billed … The expense
  ledger is updated in the cleanup PR." is byte-identical to `$M`.
- [x] AC7: no path outside `knowledge-base/` is in `git diff --name-only $M`, and within it only `$F`, this branch's plan
  and spec records (live or archived) and `knowledge-base/INDEX.md`; `model.c4` is absent.
- [ ] AC8: the PR body has `Ref #13199` and `Ref #13201` and no closing keyword before an issue number.
- [x] AC9: `bash scripts/check-adr-ordinals.sh`, `bash scripts/markdown-lint.sh $F` and
  `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` exit 0.
- [x] AC11: the lead agrees with the ledger here and in PR 13169: the rows `Cloudflare Pro (legacy account)` (25.00 `retired`),
  `Cloudflare Load Balancing (legacy account)` (5.00) and `Cloudflare Load Balancing` (5.00) print at `HEAD` and at that
  PR's head: `git show <ref>:knowledge-base/operations/expenses.md | grep -E '^\| Cloudflare (Pro|Load Balancing)' | cut -d'|' -f2,5,6`.
- [ ] AC10: the #12931 comment exists before auto-merge is armed, and the SHA line after the merge.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruling 7279117255 (2026-11-30), plus six rulings of 2026-12-01 in `decision-challenges.md`. Legal:
the CLO ruling 7279103731 gates the CLA evidence copy on "the ADR amendment"; this PR starts no copy. Finance: the ledger
is quoted, not changed.

## Gates skipped

Observability, GDPR, IaC, Encryption Posture, Guard Contract, Task Design, Downtime, UI wireframe: the only edited file
is a decision record, with no code, infrastructure, guard, store or UI surface.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6.
- The amendment text has "stays adopting until #13199 closes": a closing keyword in this PR would end that early.
- ADR-329's later flip to `accepted` (the cleanup PR) must not be read as covering this section.
