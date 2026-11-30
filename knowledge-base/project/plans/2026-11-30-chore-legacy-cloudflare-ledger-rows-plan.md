---
title: "chore(ops): record the legacy Cloudflare Pro and Load Balancing spend"
type: fix
date: 2026-11-30
slug: chore-legacy-cloudflare-ledger-rows
branch: feat-one-shot-13198-cloudflare-ledger
issue: 13198
lane: single-domain
---

# Record the legacy Cloudflare spend in the ledger

## Overview

`knowledge-base/operations/expenses.md` says the legacy Cloudflare account's Pro plan cost $0. Its invoices, read on 2026-11-30, show $25.00 a month from 2026-08-05, plus a Load Balancing subscription the ledger never booked there. One file changes: one clause corrected, two rows added, `last_updated` bumped. The PR says `Ref #13198`, never a closing keyword.

## Enhancement Summary

**Deepened on:** 2026-11-30, panel scaled to a one-file docs change: CTO (row statuses), CFO (burn), one cold reader checking facts and criteria.

- The whole edit was applied to a scratch copy: 2 changed and 2 added lines, 7 cells per row, marker counts unchanged, two conflict hunks with PR 13169.
- The cold read moved the Load Balancing row to open with "ACTIVE UNTIL 2026-12-21", stated the digest's behaviour in the row, and made the criteria check row values.
- Kept against the cold read: "Refund not requested", a fact of the brief.

## Research Insights

- **Premises.** #13198 is open and its 2026-11-30 comments carry every figure below. The collision check names only PR 13205, this branch's own draft. PR 13169 is open and draft.
- **Conventions.** `retired` is followed by GitHub Code Quality (last posting date as Renewal Date). "Hetzner CX23 (registry)" records why a row stays `active` until the billing really ends (#6453). The operator digest sums only `active` rows.
- **Arithmetic.** Pro 12.90 + 4 x 25.00 = 112.90. Load Balancing 3.39 + 5.00 = 8.39.
- **Merge with PR 13169, simulated with `git merge-tree`.** With the new rows directly above the "Cloudflare R2 (cla-evidence)" row, the ledger conflicts in two one-line hunks: `last_updated` and the soleur.ai row. Rows touching the existing Load Balancing row would add a third. `cost-model.md` is not edited, so it does not conflict.
- **Property list.** The ledger no longer says legacy Pro was $0; each legacy charge is on a row; the Load Balancing row does not read as ended before 2026-12-21; PR 13169 stays a trivial merge. **Cut list:** `verify_by` marker, `cost-model.md` edit, follow-through script (reasons in the rulings).
- **Skipped for scope and time:** the plan-time research, functional-overlap and reviewer fan-outs. The rulings below come from one CTO and one CFO agent.

## Rulings

- Ruled by CTO agent, 2026-11-30: legacy Load Balancing is `active`, 5.00, Renewal Date 2026-12-21; legacy Pro is `retired`, 25.00, Renewal Date 2026-11-21 (its last charge) - the first has a paid term still running, the second follows Code Quality.
- Ruled by CTO agent, 2026-11-30: no `estimate` marker - the amounts are invoice-read, and ADR-121 makes a marked row an estimate. Its preferred date trigger is a notify-only follow-through script; that needs a file under `scripts/`, which this PR may not touch, so it is not in this PR.
- Ruled by CTO agent, 2026-11-30: two `active` Load Balancing rows until 2026-12-21 are acceptable - they are separate charges on separate accounts.
- Ruled by CFO agent, 2026-11-30: neither belongs in the current recurring burn of `cost-model.md` - both are prepaid through 2026-12-20 and no renewal is expected; a December charge reopens this.
- Ruled by CFO agent, 2026-11-30: no figure in `cost-model.md` is false. It offered one optional clause there and named the alternative for a strict figures-only limit: state the exclusion in the ledger row. The brief's limit is strict, so the alternative is taken. Past burn was understated; dated snapshots are not restated.
- Ruled by CFO agent, 2026-11-30: sunk totals go in the row notes, not in Amount; August and September are labelled as inferred.

## User-Brand Impact

- **If this lands broken, the user experiences:** a wrong run-rate line in the operator's weekly digest.
- **If this leaks, the user's money is exposed via:** nothing; the rows hold vendor prices and an account-id prefix already in the repo.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** an internal bookkeeping file that no customer surface reads.

## Files to Edit

- `knowledge-base/operations/expenses.md` (the only deliverable).

Not edited: the existing "Cloudflare Load Balancing" row, `cost-model.md`, the Load Balancing runbook (it describes the row PR 13169 rewrites), and ADR-329, which still says "The old zone's Pro plan cost $0". Name that ADR sentence in the PR body.

## Implementation

1. Frontmatter: `last_updated: 2026-11-30`.
2. soleur.ai row, two replacements and nothing else:
   - `` Pro at $0 (zones API `plan.price = 0`, measured 2026-09-27, #8754) on the legacy account until 2026-11-18; `` becomes `` Pro on the legacy account until 2026-11-18 (**corrected 2026-11-30, #13198:** it was billed, not $0: see the legacy Pro row; the "$0" recorded here was the zones API `plan.price = 0` field, measured 2026-09-27, #8754); ``
   - `on the Free plan, also $0 (#12931)` becomes `on the Free plan at $0 (#12931)`
3. Insert these two rows directly above the "Cloudflare R2 (cla-evidence)" row:

```text
| Cloudflare Pro (legacy account) | Cloudflare | hosting | 25.00 | retired | 2026-11-21 | **ROW ADDED 2026-11-30 (#13198): never booked while it billed.** Pro for `soleur.ai` on the legacy account (`4d5ba6f0`), $25.00/month from 2026-08-05: $12.90 on 2026-08-05 (Aug 5 to Aug 20), then $25.00 on each of 2026-08-21, 2026-09-21, 2026-10-21 (Oct 21 to Nov 20) and 2026-11-21 (Nov 21 to Dec 20, charged after the zone moved on 2026-11-18). Billed in total: $112.90. Line items were read for 2026-08-05, 2026-10-21 and 2026-11-21; the August and September renewals are known by amount only, so calling them Pro is inferred. No Pro subscription is listed on 2026-11-30; the date it ended was not read. Refund not requested as of 2026-11-30. Renewal Date is the last charge, not a renewal. Not in current burn. |
| Cloudflare Load Balancing (legacy account) | Cloudflare | hosting | 5.00 | active | 2026-12-21 | **ACTIVE UNTIL 2026-12-21, then ends and does not renew: cancelled at period end on 2026-11-30 (#13198, `cancel_at_period_end=true` read back). Set it to `retired` only after an invoice read on or after 2026-12-21 shows nothing further was charged (#13198).** Basic Load Balancing on the legacy account (`4d5ba6f0`), billed from 2026-10-31: $3.39 on 2026-10-31 (Oct 31 to Nov 20) and $5.00 on 2026-11-21 (Nov 21 to Dec 20), read from the invoices. Billed in total: $8.39. The ledger's `approved-not-billing` was wrong for this account from 2026-10-31. Separate from the Soleur-account subscription (#12983). Prepaid through 2026-12-20 with no renewal expected, so it is excluded from the burn in `cost-model.md`; the weekly digest counts it while it is `active`. |
```

4. Run the checks below, then ship with `Ref #13198`.

## Merge Window

On main by 2026-11-30T16:30Z with every run the merge starts finished before 18:00Z; otherwise held, no auto-merge armed, until soleur-db posts on #12931 that the step 6 dispatch has started. Measured today: merge queue about 30 to 35 minutes, post-merge runs about 15 (longest `tenant-integration`), earlier one 28-minute `ci.yml` run. Arm by about 15:00Z; check the queue before arming.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "correct the \"Pro at $0\" claim in the soleur.ai row in place with a dated marker" | Implementation 2 | mapped |
| 2 | "record the legacy Pro and legacy Load Balancing spend as their own rows" | Implementation 3 | mapped |
| 3 | "reconcile knowledge-base/finance/cost-model.md or any other consumer of these figures only where a figure is now false; decide and state whether legacy Pro/LB belong in current burn" | Rulings; row notes | mapped |
| 4 | "bump last_updated; identify and run the repo's ledger linters/tests" | Implementation 1; Acceptance Criteria | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `knowledge-base/operations/expenses.md` | asks 1–4 | asked |
| "also $0" wording in step 2 | — | inferred — justification: "also" refers to the $0 that step 2 removes, so it would be false |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 1 | Estimated changed lines: 6
- Recommendation: single PR

## Acceptance Criteria

- [x] `git diff origin/main -- knowledge-base/operations/expenses.md` shows 2 changed lines (`last_updated`, soleur.ai) and 2 added rows; `grep -c 'Zone plan: Pro at \$0'` on the ledger returns 0, and `grep -c 'on the Free plan at \$0 (#12931)'` returns 1.
- [x] `grep -cF '| Cloudflare Pro (legacy account) | Cloudflare | hosting | 25.00 | retired | 2026-11-21 |'` and `grep -cF '| Cloudflare Load Balancing (legacy account) | Cloudflare | hosting | 5.00 | active | 2026-12-21 |'` each return 1; the rows hold `$112.90` and `$8.39`.
- [x] The line starting `| Cloudflare Load Balancing | Cloudflare |` is byte-identical to `origin/main`, and each new row has 7 cells.
- [ ] `git diff --name-only origin/main...HEAD` lists only the ledger and this feature's plan and spec files.
- [x] `bash scripts/expenses-verify-by-check.sh` prints `candidates=35 parsed_ok=35` and `anomalies=0`, as before the edit. Its exit 1 is pre-existing (30 past markers on 2026-11-30, 31 from 2026-12-01).
- [x] Pass: `scripts/expenses-verify-by-check.test.sh`, `scripts/watch-lint-ratchet-reeval-10515.test.sh` (reads the real ledger), `plugins/soleur/test/changed-path-readers.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, and `scripts/markdown-lint.sh` on the changed files. All five were run before the edit and passed (11/11 on the first).
- [ ] `git merge-tree --write-tree HEAD origin/feat-one-shot-12983-cf-load-balancing` conflicts only in the ledger; the merged blob holds two `<<<<<<<` lines. Evidence for the PR body, not a gate: that branch may move.
- [ ] PR body holds `Ref #13198` and no closing keyword; #13198 is open after merge.

## Open Code-Review Overlap

None. (#6584, the active-row parity gate proposal, is open and unaffected.)

## Domain Review

**Domains relevant:** finance

### Finance

**Status:** reviewed
**Assessment:** see the CFO rulings above.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
- #13198 being open does not remind anyone on a date. Until a date trigger exists, the LB row's note and the issue are the only record.
