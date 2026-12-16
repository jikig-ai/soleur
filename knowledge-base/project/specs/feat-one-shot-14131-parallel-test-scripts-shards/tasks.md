# Tasks: ci: run test-all suites in parallel inside each test-scripts CI shard (#14131)

Derived from finalized & deepened plan: `knowledge-base/project/plans/2026-12-15-ci-parallel-test-scripts-shards-plan.md` (branch `feat-one-shot-14131-parallel-test-scripts-shards`, PR `#14206`, CTO rulings T1–T5 in `decision-challenges.md`).

## Phase 1: Runner Unblocking, Isolation Hygiene & Unit Guards (TDD RED -> GREEN)

- [x] 1.1 Write failing unit/contract tests first (RED):
  - [x] 1.1.1 In `scripts/test-all-parallel-scheduler.test.sh`, parameterized `build_sandbox` (`lock_held`) and `run_arm` (`ARM_CI`/`ARM_DISABLE_SS`), extended `envprobe.sh` with `TEST_TIMING_LOG` (line 4) and `GIT_OPTIONAL_LOCKS` (line 5), added `A12a–A12e`, and bumped `MIN_PASSES_FLOOR=109` (`742ca72273`; A12e updated to assert `GIT_OPTIONAL_LOCKS=absent` after smoke1 `49515382807` in `50ec2b92c9`).
  - [x] 1.1.2 In `scripts/lib/test-suite-lanes.test.sh`, updated header comments, added Section 7 `_lane_suite_file` Python flag-skipping & fail-closed checks (using synthetic path `scripts/synthetic-py-target.py` + census map lookup in `50ec2b92c9`), and bumped `PASSES` floor `8 -> 9`.
- [x] 1.2 Implement minimal runner & lane-classifier changes (GREEN):
  - [x] 1.2.1 Added `export -n TEST_TIMING_LOG` immediately after `export -n SOLEUR_PJ_FIFO` in `scripts/test-all.sh` (`742ca72273`).
  - [x] 1.2.2 Updated `_pj_resolve_run_mode()`, `--help`, and `:256` comment in `scripts/test-all.sh` (`742ca72273`; removed global `export GIT_OPTIONAL_LOCKS=0` in `50ec2b92c9` after empirical smoke1 `SOLEUR_P5_ENV_REFUSED` discovery).
  - [x] 1.2.3 Replaced `python3|python|pytest` arm in `scripts/lib/test-suite-lanes.sh` `_lane_suite_file()` with fail-closed option-skipping loop (`742ca72273`).
- [x] 1.3 Run Phase 1 local verification gates (all 14 suites green):
  - [x] 1.3.1 `bash scripts/test-all-parallel-scheduler.test.sh` (109/109)
  - [x] 1.3.2 `bash scripts/test-all-parallel-contention.test.sh` (21/21)
  - [x] 1.3.3 `bash scripts/test-all-parallel-benchmark.test.sh` (4/4)
  - [x] 1.3.4 `bash scripts/test-all-weight-drift.test.sh` (52/52)
  - [x] 1.3.5 `bash scripts/lib/test-suite-lanes.test.sh` (9/9)
  - [x] 1.3.6 `bash scripts/workflow-consumer-suites.sh --census-check` (`121808 / 142000 ms`)
  - [x] 1.3.7 `scripts-shard-manifest`, `scripts-shard-totality`, `scripts-shard-runtime-coverage`, `terraform-target-parity`

## Phase 2: Pre-Flight Smoke & Controlled 3-Arm × 5-Run Real-CI A/B Experiment

- [x] 2.1 Pushed Phase 1 commit, created disposable `ab-14131-w{1,2,4}` branches, initialized append-only `runs.tsv` ledger.
- [x] 2.2 Ran pre-flight `W=4` smokes (`49515382807` -> fixed `50ec2b92c9`; `49521414077` 12/12 GREEN, `[parallel] mode engaged — width=4`, 12/12 timing artifacts).
- [x] 2.3 Executed 5 interleaved rounds (`w1`/`w2`/`w4` × 5 = 15 final runs, strictly 1 full run in flight at a time, plus 1 transparently logged `#13330` `scratch-residue` retry `49610045238`).
- [x] 2.4 Triaged and resolved all `W=2` parallel-only failures: `route-budget-fit.test.sh` `SIGPIPE` fix (`e3ae880e1d`), `apply-delivery-gap-follower` + scheduler/benchmark self-SUT `*` tags (`4efd5f2394`), `keyward-enroll-readback` `*` tag (`f4bc08f31d`); verified `W=2` 60/60 legs GREEN and `--census-check` ok.
- [x] 2.5 Collected job timings via GitHub Actions jobs API, downloaded 12/12 `suite-timings-scripts-*` artifacts per kept run, verified 856/856 exact label parity (`0` issues on `W=1` and `W=2`).
- [x] 2.6 Computed per-shard and slowest-leg `duration_s` p50/p90, `latency_s` p50/p90, serial noise floor (`spread=832s`, `IQR=200s`), and light-scoped `--drift-report` (`W=1`: `1.2399`, `W=2`: `1.3017`, `W=4`: `1.5694`).
- [x] 2.7 Deleted all 3 disposable remote/local `ab-14131-w{1,2,4}` branches and verified `git ls-remote --heads origin 'ab-14131-*'` is empty.
- [x] 2.8 Wrote complete A/B evidence record to `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md`.

## Phase 3: Conditional Rollout, Documentation, ADR Amendment & Final Verification

- [x] 3.1 Conditional rollout evaluated mechanically (CTO T1): NO-ROLLOUT on `.github/workflows/ci.yml` today (neither `W=2` nor `W=4` passed all 4 gates — `W=2` blocked solely by Leg 8/12 `#14159`, `W=4` failed Gates 1/2/3); `.github/workflows/ci.yml` and `.github/workflows/main-health-monitor.yml` stay serial.
- [x] 3.2 Appended compact `2026-12-15` summary + pointer to `ab-measurements.md` and CTO T5 non-repricing policy in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.
- [x] 3.3 Appended `## Amendment — 2026-12-15 (#14131)` at EOF of `knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md`.
- [x] 3.4 Filed follow-up GitHub issue `#14252` under epic `#11556` (labels `domain/engineering`, `meta/machinery`, `priority/p3-low`, `type/chore`, milestone `"Phase 4: Validate + Scale"`).
- [x] 3.5 Run final Phase 3 local verification gates (`pre-push-ratchet-lane.sh` 18/18 PASS, `--census-check`, `test-all-weight-drift`, `terraform-target-parity` 641/641, `main-health-monitor-workflow`, `c4-count-parity`, Phase 1 suites, `route-budget-fit.test.sh`), commit & push to PR `#14206`, verified `git ls-remote --heads origin 'ab-14131-*'` is empty.
