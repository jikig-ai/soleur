# A/B measurements: `test-scripts` at one vs two suites at a time (#14252 PR-B)

Status: **ended without a verdict on 2026-12-25; the flip is not adopted.** Attempt 2 is series 3 and series 4 (PR #14663, closed unmerged). Both were NO VERDICT. ADR-238 says what would reopen it. Attempt 1 (series 1 and 2, PR #14581) failed gate 2 on 2026-12-24, and none of its numbers count for attempt 2. Series 1 passed all four gates but was superseded by the P11 re-measurement; series 2 stopped after 3 of 5 pairs were dispatched. Rules: the "A/B Protocol" section of `knowledge-base/project/plans/2026-12-23-ci-flip-test-jobs-2-after-ab-plan.md`. Gate arithmetic: `ab_gates.py` in this directory. Both are frozen with the PR head at the green smoke.

- **W=2 arm:** the frozen head of `feat-one-shot-14252-pr-b-test-jobs-2`.
- **W=1 arm:** `ab-14252-w1`, the same head minus the `SOLEUR_TEST_JOBS` line.
- **Series 1 frozen SHA (W=2 head):** `6fa9b2581015aa44b1a7ded22e33a0163a89073a`, set 2026-12-23 after the green smoke 51336842630.
- **Series 1 W=1 tip:** `d57873e871f7c5e9f67af74236a1c93737df59b0`; `git diff --numstat` against the frozen SHA prints `0 1 .github/workflows/ci.yml`.
- **Series 2 frozen SHA (W=2 head):** `2f1821774bedd4d817e10571e2057aafa0c837ba`, set 2026-12-23 after the green smoke 51445563232. It is series 1's head plus the merge of main at `93d737c650`.
- **Series 2 W=1 tip:** `92f2b1b638feb360bc7a7b5859a0c1223bbf52fa`; `git diff --numstat` against that SHA prints `0 1 .github/workflows/ci.yml`.

## Evaluator check on the December runs

`ab_gates.py ratio <5 run ids>`, 2026-12-23:

| Arm | Runs | Mean ratio | Plan's figure |
|---|---|---|---|
| W=1 | 49544933342, 49558765557, 49628716616, 49649618408, 49670146679 | 1.385 | 1.385 |
| W=2 | 49594650291, 49616454033, 49635823743, 49658876194, 49676436587 | 1.397 | 1.397 |
| W=4 | 49602564855, 49621844172, 49644227265, 49665163103, 49684419838 | 1.848 | 1.850 |

The W=4 difference is explained. The probe reads timings through `merge_tsv` in `scripts/regenerate-shard-manifest.py`, which leaves out rows of suites that failed. Two W=4 runs have one such row each: `.claude/hooks/lib/filing-shape.test.sh` in 49621844172 and `plugins/soleur/test/cf-token-scope.test.sh` in 49684419838. With those rows counted, the same files give 1.850. It cannot affect the series, because Gate 4 refuses a run with a `FAIL` row.

## Flake table

The table of series 3. Suites with a confirmed red in a serial `test-scripts` leg and an open issue. All issues were open on 2026-12-24. The probe holds the same table between its `FLAKES` markers. Series 1 and 2 also had `tests/scripts/scratch-residue` (#13330) and `plugins/soleur/test/cf-token-scope.test.sh` (#13380). Both causes are fixed, so a red in either now counts as untabled.

| Suite | Issue |
|---|---|
| `scripts/content-publisher` | #14572 |
| `tests/scripts/keyward-enroll-readback` | #14559 |
| `plugins/soleur/test/review-seat-guard-hook.test.sh` | #13964 |
| `scripts/test-contention` | #12254 |
| `plugins/soleur/test/hold-gate-eval.test.sh` | #13508 |
| `scripts/test-all-killed-classification` | #14587 |
| `plugins/soleur/scripts/delegation-verify.test.sh` | #14665 |

Not in the table: `plugins/soleur/skills/mastra/test/privacy-check.test.sh`. Its red (run 48522972247) was #13892, fixed and closed on 2026-12-10, so a new red would be a new defect.

### Red-leg sweep before series 4 (P23)

Serial `test-scripts` legs from 2026-12-10 to 2026-12-24, read on 2026-12-24. The table stays as it is for series 4.

- `merge_group` and `workflow_dispatch`: 37 red legs. Untabled flakes: `scratch-session` (#13568, fixed by #14670), `test-all-orphan-log-retention` (#13902, fixed), `privacy-check` (#13892, fixed) and `scratch-residue` (#13330, fixed; #14644 is open, see P22).
- `pull_request`: 1307 runs, 120 red legs. A red counts as a flake here when the same head also passed. Besides tabled suites and `scratch-residue`, three suites did:

| Suite | Cause | Fixed by |
|---|---|---|
| `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` | a late writer gets SIGPIPE under `pipefail` (#14391); ten more suites had the same shape, and two had a rarer form of it | #14671 |
| `tests/scripts/test-sentry-alert-drift-workflow.sh` | two temp directories drew the same `$RANDOM` name | #14671 |
| `plugins/soleur/test/operator-agent-runnable.test.sh` | a real `git fetch` with no time limit stalled | #14671 |

The same commits are on this branch before the smoke, so a red in any suite that #14671 changes counts as untabled. Three more legs (runs 50053147038, 50778241138, 50800110006) stopped with exit code 100 before any suite ran. The other reds were real failures of the PR they ran on.

## Run ledger

A row is added when the run is dispatched and completed when it ends. Discarded runs stay listed.

| # | Arm | Pair | Run | headSha | Dispatched (UTC) | Result | Slowest leg (s) | Ratio | Red legs | merge_group runs active |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 | W2 | smoke | 51324157698 | d93560c3451ea418b36396ca06fb58eb071bc2f2 | 2026-12-23T11:45:23Z | red, not counted | 1375 | 1.705 | 3/12: `scripts/lint-diagnosis-claims`, which also fails serially on this head: the new probe's remedy text broke that lint. Fixed in the next head | not recorded |
| 0b | W2 | smoke 2 | 51336842630 | 6fa9b2581015aa44b1a7ded22e33a0163a89073a | 2026-12-23T12:52:18Z | green, not counted | 1352 | 1.581 | none | not recorded |
| 1 | W1 | 1 | 51346077680 | d57873e871f7c5e9f67af74236a1c93737df59b0 | 2026-12-23T13:39:03Z | ok | 2403 | 1.567 | none | 2 |
| 2 | W2 | 1 | 51358896509 | 6fa9b2581015aa44b1a7ded22e33a0163a89073a | 2026-12-23T14:41:15Z | ok | 1393 | 1.335 | none | 1 |
| 3 | W1 | 2 | 51364151502 | d57873e871f7c5e9f67af74236a1c93737df59b0 | 2026-12-23T15:06:00Z | ok | 2436 | 1.615 | none | 2 |
| 4 | W2 | 2 | 51373402431 | 6fa9b2581015aa44b1a7ded22e33a0163a89073a | 2026-12-23T15:48:45Z | ok | 1700 | 1.697 | none | 2 |
| 5 | W1 | 3 | 51380883285 | d57873e871f7c5e9f67af74236a1c93737df59b0 | 2026-12-23T16:23:32Z | ok | 2353 | 1.565 | none | 0 |
| 6 | W2 | 3 | 51390157868 | 6fa9b2581015aa44b1a7ded22e33a0163a89073a | 2026-12-23T17:07:12Z | ok | 1388 | 1.557 | none | 1 |
| 7 | W1 | 4 | 51414784483 | d57873e871f7c5e9f67af74236a1c93737df59b0 | 2026-12-23T19:07:19Z | ok | 2353 | 1.555 | none | 1 |
| 8 | W2 | 4 | 51422914508 | 6fa9b2581015aa44b1a7ded22e33a0163a89073a | 2026-12-23T19:47:39Z | ok | 1694 | 1.928 | none | 2 |
| 9 | W1 | 5 | 51429060637 | d57873e871f7c5e9f67af74236a1c93737df59b0 | 2026-12-23T20:18:50Z | ok | 2783 | 1.773 | none | 1 |
| 10 | W2 | 5 | 51438463220 | 6fa9b2581015aa44b1a7ded22e33a0163a89073a | 2026-12-23T21:08:09Z | ok | 1715 | 1.824 | none | 0 |
| 11 | W2 | S2 smoke | 51445563232 | 2f1821774bedd4d817e10571e2057aafa0c837ba | 2026-12-23T21:45:53Z | green, not counted | 1647 | 1.885 | none | 1 |
| 12 | W1 | S2-1 | 51451002399 | 92f2b1b638feb360bc7a7b5859a0c1223bbf52fa | 2026-12-23T22:15:20Z | ok | 2834 | 1.817 | none | 2 |
| 13 | W2 | S2-1 | 51469632795 | 2f1821774bedd4d817e10571e2057aafa0c837ba | 2026-12-24T00:05:30Z | ok | 1638 | 1.774 | none | 2 |
| 14 | W1 | S2-2 | 51475034101 | 92f2b1b638feb360bc7a7b5859a0c1223bbf52fa | 2026-12-24T00:39:29Z | ok | 2791 | 1.685 | none | 2 |
| 15 | W2 | S2-2 | 51482681361 | 2f1821774bedd4d817e10571e2057aafa0c837ba | 2026-12-24T01:28:22Z | red, discarded; replaced by the next row (retry 1 of 2) | | | 6/12: `tests/scripts/scratch-residue`, tabled flake #13330, same signature (22 of 224, `wait_for: No record of process`) | 2 |
| 16 | W2 | S2-2 | 51486535756 | 2f1821774bedd4d817e10571e2057aafa0c837ba | 2026-12-24T01:53:57Z | ok | 1390 | 1.610 | none | 1 |
| 17 | W1 | S2-3 | 51490349457 | 92f2b1b638feb360bc7a7b5859a0c1223bbf52fa | 2026-12-24T02:19:17Z | ok | 2149 | 1.336 | none | 1 |
| 18 | W2 | S2-3 | 51495951411 | 2f1821774bedd4d817e10571e2057aafa0c837ba | 2026-12-24T02:56:48Z | red, discarded; gate 2 FAIL, series stopped | | | 6/12: `tests/scripts/scratch-residue` again, tabled flake #13330, same signature (22 of 224); 12/12: `plugins/soleur/test/cf-token-scope.test.sh`, tabled flake #13380, same signature (D10, 678 passed, 1 failed) | 0 |

## Run ledger, series 3 (attempt 2)

- **Series 3 frozen SHA (W=2 head):** `7b37bba739972a00f06c277fa40c854edb957800` (smoke 51672073463: 12 of 12 legs green).
- **Series 3 W=1 tip:** `1ad95f80e1c5e3e20bd9a33f5671af6c50ff8ca2` (the frozen SHA minus the one flip line).

| # | Arm | Pair | Run | headSha | Dispatched (UTC) | Result | Slowest leg (s) | Ratio | Red legs | merge_group runs active |
|---|---|---|---|---|---|---|---|---|---|---|
| 19 | W2 | S3 smoke | 51667082727 | d41bdea015f89b27d12458cf83efd03a8038826a | 2026-12-24T21:06:52Z | ok, not counted: the review of the #13380 fix changed its test, so the head moved before the freeze | 1489 | 1.604 | none | 1 |
| 20 | W2 | S3 smoke | 51672073463 | 7b37bba739972a00f06c277fa40c854edb957800 | 2026-12-24T21:42:23Z | ok, not counted: this head is frozen | 1273 | 1.527 | none | 1 |
| 21 | W1 | S3 pair 1 | 51677581030 | 1ad95f80e1c5e3e20bd9a33f5671af6c50ff8ca2 | 2026-12-24T22:22:11Z | red, not counted; NO VERDICT, series stopped | 1947 | 1.291 | 4/12: `tests/scripts/scratch-session` T4g (`box=-1`), #13568, not in the table | 1 |

In row 19 `tests/scripts/scratch-residue` was green on leg 6 after 188 s. Both red runs of series 2 took 182 s and 184 s, so the #13330 fix held here at the duration that went red before. One run does not prove the flake is gone.

## Run ledger, series 4 (the one restart)

Frozen head (W=2): `04e947120a613288e12118ac7b66096ef13e844a`. W=1 arm: `f3df2c91e51fcb9b7ab407354675bd7735fefba9`, the same head without the `SOLEUR_TEST_JOBS` line. All seven tabled issues were open at 02:39 UTC.

| # | Arm | Pair | Run | headSha | Dispatched (UTC) | Result | Slowest leg (s) | Ratio | Red legs | merge_group runs active |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | W=2 | smoke | 51706524251 | 99edb4b2fc | 02:04:59 | cancelled by hand, not counted: `boundary-prefix` fails on every run of this head, at any width (an exempted line had moved from 869 to 870) | - | - | - | 1 |
| 2 | W=2 | smoke | 51707789013 | 04e947120a | 02:14:56 | green, not counted | 1336 | 1.611 | - | 1 |
| 3 | W=1 | 1 | 51710903193 | f3df2c91e5 | 02:39:08 | green | 2014 | 1.371 | - | 1 |
| 4 | W=2 | 1 | 51715260762 | 04e947120a | 03:13:35 | green | 1523 | 1.805 | - | 1 |
| 5 | W=1 | 2 | 51718584467 | f3df2c91e5 | 03:39:49 | green | 2174 | 1.562 | - | 1 |
| 6 | W=2 | 2 | 51723193731 | 04e947120a | 04:17:07 | green | 1143 | 1.329 | - | 1 |
| 7 | W=1 | 3 | 51725813784 | f3df2c91e5 | 04:38:12 | red, not counted; NO VERDICT, series stopped (remaining legs cancelled by hand at 05:05 UTC) | - | - | 7/12: `tests/scripts/tmp-purge` (17 of 112), not in the table | 0 |

## Gate table

### Series 1 (ledger rows 1 to 10): PASS, superseded

`ab_gates.py gates`, 2026-12-23 21:39 UTC, exit 0. `ab_gates.py` was unchanged since the freeze.

| Gate | Result | Measured |
|---|---|---|
| 1 speed | PASS | n=5, median cut 0.384, 5 of 5 positive, r = [0.420, 0.302, 0.410, 0.280, 0.384] |
| 2 reliability | PASS | 0 discarded runs, 0 of 2 retries used |
| 3 balance | PASS | mean ratio 1.615 -> 1.668, change +0.053 (limit 0.15); new price-drift labels: none |
| 4 completeness | PASS | 10 runs, 12 complete files each, stamped with their arm's width |

Information only, Q2 window ratio: 1.569 -> 1.641.

**Why it does not decide PR-B.** After the freeze, main came into real conflict with this branch in `scripts/workflow-consumer-census.tsv` (#14583), so main has to be merged. #14350 had also moved 8 suites present in both shard tables off leg 7. The plan's re-measurement rule (R4 as amended by P11) then requires both arms again:

| Suite | Leg before | Leg after |
|---|---|---|
| `plugins/soleur/skills/launch-check/test/render.test.sh` | 7 | 5 |
| `plugins/soleur/test/preflight-check10-suite-integrity.test.sh` | 7 | 8 |
| `scripts/egress-gw-probe-silent-12180` | 7 | 6 |
| `scripts/guard-vacuity-floor` | 7 | 1 |
| `scripts/jobs1-stopgap-7432` | 7 | 11 |
| `scripts/lint-gh-argv-arg-live` | 7 | 10 |
| `scripts/lint-shell-capture-exit-live` | 7 | 12 |
| `tests/scripts/scratch-session` | 7 | 4 |

### Series 2 (ledger rows 12 to 18): FAIL

`ab_gates.py gates` over the two complete pairs with both `scratch-residue` reds declared, 2026-12-24 03:19 UTC, exit 1. `ab_gates.py` was unchanged since the freeze.

| Gate | Result | Measured |
|---|---|---|
| 1 speed | NO VERDICT | n=2 of 5, series not complete. The two cuts are 0.422 and 0.502 |
| 2 reliability | FAIL | `tests/scripts/scratch-residue` went red twice in the W=2 arm (pairs 2 and 3) |
| 3 balance | PASS | mean ratio 1.751 -> 1.692, change -0.059 (limit 0.15); new price-drift labels: none |
| 4 completeness | PASS | 4 runs, 12 complete files each, stamped with their arm's width |

The plan's rule: the same suite red twice in the W=2 arm fails gate 2 even if it is in the flake table, and a gate FAIL allows no restart. The second red run also had a `cf-token-scope` red on another leg, which does not change the verdict.

**What the failures have in common.** `scratch-residue` duration on leg 6 at W=2, always beside `scripts/check-web-host-escrow-config`:

| Run | Result | Duration |
|---|---|---|
| 51422914508, 51469632795, 51445563232 | green | 104 s, 104 s, 107 s |
| 51486535756, 51438463220, 51390157868 | green | 138 s, 143 s, 158 s |
| 51495951411, 51482681361 | red | 182 s, 184 s |

Both reds are the slowest of these eight runs. That fits a timing-dependent failure, but it is a correlation, not a proven cause. #13330 was first seen in a serial leg, so width 2 does not create the flake. The W=1 arm had no red leg in its 8 runs; the W=2 arm had 2 red runs in 11 over both series, smokes included and the first smoke's own defect left out. These counts are too small to show that width 2 makes it more frequent.

### Series 3 (ledger rows 19 to 21): NO VERDICT

`tests/scripts/scratch-session` went red in the first W=1 run, on test T4g (`box=-1`). Its flake (#13568) was not in the table, and an untabled W=1 red is NO VERDICT (P8). No pair was completed, so no gate was evaluated and nothing here speaks for or against width 2.

The cause is a defect in the test: a second can pass between the sweep's deadline calculation and the stub's subtraction. PR #14670 fixes it, and the same commit is on this branch. Series 4 is the one restart that P10 allows (ruling P20).

### Series 4 (seven ledger rows, 1 to 7 of its own table): NO VERDICT

`ab_gates.py gates` over the two complete pairs with the red declared, 2026-12-25, exit 3. `ab_gates.py` was unchanged since the freeze.

| Gate | Result | Measured |
|---|---|---|
| 1 speed | NO VERDICT | n=2 of 5, series not complete. The two cuts are 0.244 and 0.474 |
| 2 reliability | NO VERDICT | untabled red in the W=1 arm, pair 3: `tests/scripts/tmp-purge` |
| 3 balance | PASS | mean ratio 1.466 -> 1.567, change +0.101 (limit 0.15); new price-drift labels: none |
| 4 completeness | PASS | 4 runs, 12 complete files each, stamped with their arm's width |

Information only, Q2 window ratio: 1.433 -> 1.420.

The finished pairs make no gate unreachable, so this is NO VERDICT and not FAIL (P10). It is the second one, so the flip ends under this plan (P10, P20).

**Cause of the red.** It is a defect in the test and has nothing to do with width. Arm 6 commits in a scratch repository and then creates an empty `.git/worktrees/phantom`. The commit starts `git maintenance run --auto --detach`, and that prunes worktree entries that have no `gitdir` file. When the prune runs last, the entry is gone, the purge answers `unverifiable`, and the later cases that use the same entry fail too. Checked with git 2.56.1, the runner's version: with only the detached maintenance delayed by 20 ms, the suite fails the same 17 cases as run 51725813784, 5 of 5 times, and with `maintenance.auto=false` it passes 5 of 5. Without the delay it stayed green in 48 local runs (40 of them stopped after the first case that uses the entry, pinned to one core with a busy loop on it), so the red needs a slow start of that background step.

## Serial baseline for the AC4 probe

Not computed: the flip did not pass, so the probe is not enrolled.
