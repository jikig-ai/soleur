---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-21-chore-14159-pr2-retire-overcap-exemptions-plan.md
issue: 14159
---

# Tasks — #14159 PR 2: retire the over-cap probe, drop 4 exemptions, re-price 4 suites

Plan: `knowledge-base/project/plans/2026-12-21-chore-14159-pr2-retire-overcap-exemptions-plan.md`. CTO
rulings: `decision-challenges.md` in this directory (Q1-Q4, R1-R6).

## Phase 1 — Retire the probe (commit A)

- [x] 1.1 `git rm scripts/followthroughs/overcap-suites-14159.sh scripts/followthroughs/overcap-suites-14159.test.sh`.
- [x] 1.2 Delete the two-line `# #14159: post-merge 5-run…` comment and its `run_suite "scripts/overcap-suites-14159"`
  line from `scripts/test-all.sh`. Nothing else changes.
- [x] 1.3 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write`. The output must show
  `0 moved, 0 new, 1 no longer registered` and `-1 stale row(s)`. On anything else, stop.
- [x] 1.4 Commit A.

## Phase 2 — Re-price, exemptions, 9323 re-pin (commit B; never push a half-done head)

- [x] 2.1 Measure in scratch. Download each of the newest 5 artifact-bearing green merge_group runs once
  (`-p 'suite-timings-scripts-*'`). Run the light and `--group heavy` generators into
  `$WORK/fresh{,-heavy}.tsv`, always with `--manifest` pointing at a scratch copy. Print the per-run values
  for the 4 labels. Stop on a row that is not `measured`, has fewer than 3 non-zero runs, or is over
  600000 ms.
- [x] 2.2 Edit the ms field of the 3 light rows and the 1 heavy row. Run 4 `diff`s against the generator
  rows; each must print nothing.
- [x] 2.3 Run the scratch drift gate for both tables (copy the legs files first, use `--baseline-durations`
  set to the merge-base). Expected: exit 0 and `0 moved`. Any violation means stop; never `--allow-growth`.
- [x] 2.4 Refresh the in-tree headers (`--incremental --durations <table> --write`; heavy with `--group heavy`).
  Expected: `already in parity — untouched` and `0 moved`. Heavy legs: 3 header lines change. Light legs:
  byte-identical.
- [x] 2.5 Delete the 4 `tracked in #14159` rows from `scripts/suite-weight-exemptions.tsv`.
- [x] 2.6 9323. Check `b+c+d >= 1200000` ms first; if it is under, stop and ask the CTO. Get the new values
  by running the probe on the m11 and dx fixtures, or by the probe's own formula. Re-pin `:360` and `:373`,
  make the prose at `:79`, `:142`, `:155`, `:361` and `:366` number-free, then run the grep sweep.
- [x] 2.7 Commit B. The message carries the run ids, per-run values, the 4 empty diffs, the step-3 and
  step-4 stdout, and the b+c+d value.

## Phase 3 — Verify and ship

- [x] 3.1 Run the Phase 3 step 1 loop of 13 suites (one PASS/FAIL line each). The slowest is
  `pr-battery-gate-saving-9323` at 142.8 s; the others are each 89 s or less. Also run the work skill's
  affected gate. CI's required `test` check on the pushed head is the full-corpus verdict.
- [x] 3.2 Before `gh pr ready`, run `gh issue edit 14159 --remove-label follow-through` and confirm
  `index("follow-through")` is `null`. Evidence 2026-12-21: #14159 labels read
  `priority/p2-medium,type/chore,domain/engineering,meta/machinery`.
- [x] 3.3 After commit B is pushed, post the hand-off comments on #14252 and #14478. Put their URLs in the
  PR body.
- [x] 3.4 PR body: `Closes #14159` (body only), `Ref #11556`, `Ref #14478`, `Ref #14480`, and the evidence
  block. Evidence 2026-12-21: the #14474 body carries one `^Closes #14159` line.
