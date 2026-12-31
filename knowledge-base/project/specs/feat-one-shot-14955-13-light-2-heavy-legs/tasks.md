# Tasks: 13 light and 2 heavy test legs (#14955)

Plan: `knowledge-base/project/plans/2026-12-31-perf-ci-13-light-2-heavy-test-legs-plan.md`

## 1. Matrices

- [ ] 1.1 Merge main.
- [ ] 1.2 `ci.yml`: light matrix `1/13`..`13/13`, heavy matrix `1/2`, `2/2`.
- [ ] 1.3 `main-health-monitor.yml`: the same two matrices; in `EXPECTED_LEGS` add `scripts-12` and remove `heavy-2`.
- [ ] 1.4 Run `scripts-shard-manifest.test.sh`: red on the leg count.

## 2. Tables (generator only)

- [ ] 2.1 Run the two commands of plan section (b), with `--durations-out` in a scratch directory.
- [ ] 2.2 Check that the durations rows are the same as the committed ones and that both durations tables are unchanged.
- [ ] 2.3 Run `scripts-shard-manifest.test.sh` again: green.

## 3. Tests

- [ ] 3.1 `scripts-shard-totality-mutations.sh`: ROW5 (13 legs), ROW5B (two-line anchor), ROW5D (literal only).
- [ ] 3.2 Same file: new M9 fixture (every label on leg 1, still RED), `hfrow` signature argument bound to `enumerate child exited 2`, and true comments at ROW5, M7 and M9.
- [ ] 3.3 `ci-push-dedupe.test.sh`: two-line anchor for `y-census-matrix-exclude`.
- [ ] 3.4 `regenerate-shard-manifest.test.sh`: use the existing `$N` and `$CI_N_H` in the monitor fixture, labels without counts.

## 4. Comments and records

- [ ] 4.1 Comments in `ci.yml` and `main-health-monitor.yml`, including the new derivation of the heavy bound (value stays 60).
- [ ] 4.2 Comments in `regenerate-shard-manifest.py`, `test-all.sh`, `scripts-shard-totality.test.sh`.
- [ ] 4.3 ADR-240: make the `n=3` sentence count-free.
- [ ] 4.4 Runbook: TL;DR, topology table, heavy leg map, drift-watch text, pricing pause, Measured-history entry.
- [ ] 4.5 The three wording points of #14955 (runbook step 4, exec-bit comment, tsv-mode comment).

## 5. Check

- [ ] 5.1 Run the light suites of the acceptance criteria locally, one at a time.
- [ ] 5.2 Repeat the leg-count sweep.
- [ ] 5.3 List the open PRs again and repeat the trial merge with the final tree.
- [ ] 5.4 In CI, read `test` and the `shard-totality-mutations` legs by name.
- [ ] 5.5 Compare every number in the runbook and the PR with the final generator output.

## 6. After the merge

- [ ] 6.1 After five queue runs with the merge commit: one comment on #11556 with this PR's run and the median, next to the before numbers.
