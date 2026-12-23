# A/B measurements: `test-scripts` at one vs two suites at a time (#14252 PR-B)

Status: series running. Rules: the "A/B Protocol" section of `knowledge-base/project/plans/2026-12-23-ci-flip-test-jobs-2-after-ab-plan.md`. Gate arithmetic: `ab_gates.py` in this directory. Both are frozen with the PR head at the green smoke.

- **W=2 arm:** the frozen head of `feat-one-shot-14252-pr-b-test-jobs-2`.
- **W=1 arm:** `ab-14252-w1`, the same head minus the `SOLEUR_TEST_JOBS` line.
- **Frozen SHA (W=2 head):** `6fa9b2581015aa44b1a7ded22e33a0163a89073a`, set 2026-12-23 after the green smoke 51336842630.
- **W=1 tip:** `d57873e871f7c5e9f67af74236a1c93737df59b0`; `git diff --numstat` against the frozen SHA prints `0 1 .github/workflows/ci.yml`.

## Evaluator check on the December runs

`ab_gates.py ratio <5 run ids>`, 2026-12-23:

| Arm | Runs | Mean ratio | Plan's figure |
|---|---|---|---|
| W=1 | 49544933342, 49558765557, 49628716616, 49649618408, 49670146679 | 1.385 | 1.385 |
| W=2 | 49594650291, 49616454033, 49635823743, 49658876194, 49676436587 | 1.397 | 1.397 |
| W=4 | 49602564855, 49621844172, 49644227265, 49665163103, 49684419838 | 1.848 | 1.850 |

The W=4 difference is explained. The probe reads timings through `merge_tsv` in `scripts/regenerate-shard-manifest.py`, which leaves out rows of suites that failed. Two W=4 runs have one such row each: `.claude/hooks/lib/filing-shape.test.sh` in 49621844172 and `plugins/soleur/test/cf-token-scope.test.sh` in 49684419838. With those rows counted, the same files give 1.850. It cannot affect the series, because Gate 4 refuses a run with a `FAIL` row.

## Flake table

Suites with a confirmed red in a serial `test-scripts` leg and an open issue. All issues were open on 2026-12-23. The probe holds the same table between its `FLAKES` markers.

| Suite | Issue |
|---|---|
| `scripts/content-publisher` | #14572 |
| `tests/scripts/keyward-enroll-readback` | #14559 |
| `tests/scripts/scratch-residue` | #13330 |
| `plugins/soleur/test/review-seat-guard-hook.test.sh` | #13964 |
| `scripts/test-contention` | #12254 |
| `plugins/soleur/test/cf-token-scope.test.sh` | #13380 |
| `plugins/soleur/test/hold-gate-eval.test.sh` | #13508 |
| `scripts/test-all-killed-classification` | #14587 |

Not in the table: `plugins/soleur/skills/mastra/test/privacy-check.test.sh`. Its red (run 48522972247) was #13892, fixed and closed on 2026-12-10, so a new red would be a new defect.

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
| 9 | W1 | 5 | 51429060637 | d57873e871f7c5e9f67af74236a1c93737df59b0 | 2026-12-23T20:18:50Z | running | | | | |

## Gate table

Not evaluated yet.

## Serial baseline for the AC4 probe

Not computed yet.
