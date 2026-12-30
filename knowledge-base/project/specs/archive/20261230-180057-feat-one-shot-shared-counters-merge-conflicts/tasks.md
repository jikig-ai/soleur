---
lane: cross-domain
---
# Tasks: shared counters

Plan: `knowledge-base/project/plans/archive/20261230-180057-2026-12-30-fix-shared-counters-merge-conflicts-plan.md`

## 0. Before the first edit

- [x] 0.1 Merge `origin/main`; recompute the three totals (834, 517, 133 on 2026-12-30)

## 1. Failing tests

- [x] 1.1 `regenerate-shard-manifest.test.sh`: extend GA2: prices 1000 to 6000, a retirement and an addition in two writes per branch, base-table row, precondition row, both new rows in the merged pair
- [x] 1.2 `scripts-shard-manifest.test.sh`: one grep over six tables that must return 1, control with the line in the last file, `MIN_CASES`; the two infra tables in `scripts/lib/test-affected-paths.sh`
- [x] 1.3 `queue-ahead-conflicts.test.sh`: empty-answer row, `chk` on the tag in `$ORIGIN`, `_min_cases=324`; prove the first on a scratch copy that skips an empty first line and has no line after the loop

## 2. Shard tables

- [x] 2.1 `regenerate-shard-manifest.py`: stop writing and refreshing the field, docstrings
- [x] 2.2 Delete the one header line in all six tables
- [x] 2.3 `test-design-reviewer.md` and its pin in `test-pyramid-fixtures.test.sh`
- [x] 2.4 Runbook step 4; ADR-240 amendment

## 3. Exact totals (one commit each: sum equals the old literal first, mutation rows after)

- [x] 3.1 Bearer sweep: `section_rows`, eleven count lines, `EXPECTED_SECTIONS=11`, history comment removed; `sentry-uptime-billing-12911.sh` note
- [x] 3.2 Producer join: `PJ_MULTI`, `pj_check_triples`, fixtures, wiring pins, notes; `plan-sharp-edges.md`
- [x] 3.3 Declared probes: sorted list, array comparison; `plan-sharp-edges.md` (two entries); G1 title and text; `preflight/SKILL.md` sentence; `inngest-stunnel-pqc-13778.sh` note

## 4. Issue #14976 texts

- [x] 4.1 Script header, `--help` sentence and `merge-queue-dequeue.md` name the blocked-entry limit; comment at the guard after the loop

## 5. Proof and finish

- [x] 5.1 Scratch clone: two branches, one real suite each, merge, lint on the merged tree; output into the PR body
- [x] 5.2 Single suites named in the plan; the affected gate that `soleur:work` runs at its Phase 2 exit
- [x] 5.3 Merge `origin/main`, recompute the pins on the merged tree, compare their sums with main's current literals, rerun the single suites, push
- [ ] 5.4 CI's required `test` check on the pushed head
- [ ] 5.5 After the merge: `proposal-queue.sh apply` for proposal 05 in the primary checkout
