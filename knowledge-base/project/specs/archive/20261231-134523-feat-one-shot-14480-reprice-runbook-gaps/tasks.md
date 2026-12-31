---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-31-chore-reprice-runbook-gaps-plan.md
---

# Tasks: #14480

## 1. Setup

- [x] 1.1 Merge `origin/main`; read the state of #14990 (decides 4.1)

## 2. Selection, floor, 9323 suite

- [x] 2.1 Two durations edges in the 9323 affected array (AC1)
- [x] 2.2 `MIN_PROBES` to the measured count (AC2)
- [x] 2.3 TD-11: show the oracle and probe mismatch in scratch, then fix `price_sum`
- [x] 2.4 TD-13: priced non-gated row in `zd2`, with its own price check
- [x] 2.5 `%.4f` for `sum_min` and `qwait_sum`; the "full set clears the bar" precondition check
- [x] 2.6 Run the 9323 test (last measured 152 s) and the Guard 1 mutations in scratch (AC3)

## 3. Small test gaps

- [x] 3.1 jump-flip-preflight: loader comment and TAB row (AC4); the suite itself (292 s) runs in CI
- [x] 3.2 gh shim comments, proved by breaking each filter (AC5)

## 4. Docs

- [x] 4.1 Runbook step 4, correct with and without `default-weight-ms`
- [x] 4.2 Runbook: branch step 2, heavy floor, "Priced before" bullet, seed subsection and pointer
- [x] 4.3 ADR-242 amendment
- [x] 4.4 Archived `phase-1-checks.md`, the learning, archived plan AC7

## 5. Prices, last

- [x] 5.1 Commit, merge main, run the P2.3 block on the six labels, commit with run ids and output (AC6, AC7)

## 6. Ship

- [ ] 6.1 Push; CI's required `test` check on the pushed head is green (AC9)
- [ ] 6.2 List open PRs that edit shard tables, then arm (AC10)
- [ ] 6.3 After the merge, before and after numbers on #11556
