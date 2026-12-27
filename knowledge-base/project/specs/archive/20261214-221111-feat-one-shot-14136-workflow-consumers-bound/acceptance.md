# Acceptance evidence — feat-one-shot-14136-workflow-consumers-bound

Plan: `knowledge-base/project/plans/2026-12-14-chore-workflow-consumers-member-fits-default-bound-plan.md`
(Phase 0 baseline, Phase 4 measurement).

## Baseline

Recorded after the latest `origin/main` merge into the branch. Re-record after every later merge (#13966 learning).

| Date | origin/main | Command | Line |
|---|---|---|---|
| 2026-12-14 | `1544eb3e92` (initial branch base) | `bash scripts/workflow-consumer-suites.sh --census-check` (rc 0) | `WORKFLOW_CONSUMERS census-budget total_ms=448456 limit_ms=450000 rows=51 unmeasured=0` |
| 2026-12-14 | `257e0f4cf1` (#14157 durations reprice + `ship-battery-owed` cost-exclude) | `bash scripts/workflow-consumer-suites.sh --census-check` (rc 0, after `lane_declare "tests/scripts/git-data-root-token-census" ""`) | `WORKFLOW_CONSUMERS census-budget total_ms=434383 limit_ms=450000 rows=50 unmeasured=0` / `WORKFLOW_CONSUMERS census-wall ms=121808 jobs=4 limit_ms=142000` |
| 2026-12-14 | `b6979af86d` (latest merge before Phase 4 close) | `bash scripts/workflow-consumer-suites.sh --census-check` (rc 0) | `WORKFLOW_CONSUMERS census-budget total_ms=434383 limit_ms=450000 rows=50 unmeasured=0` / `WORKFLOW_CONSUMERS census-wall ms=121808 jobs=4 limit_ms=142000` |

### Serial goldens (Phase 0.2)

The S32, S32r and S43 goldens in `scripts/workflow-consumer-suites.test.sh` were captured by running
`git show origin/main:scripts/workflow-consumer-suites.sh` (byte-identical to the branch head before the change) on
the rows' own fixtures with `--run` and no `--jobs`. The instrument check ran each capture twice; both runs were
byte-identical for all three goldens.

## Phase 4 runs (final valid set, `CENSUS_WALL_MS=142000`)

Serial control: `20261214-002214-workflow-consumers.log` (38 of 46 census suites completed before the 900 s kill at
load 19.57/16).

Bar (D5 + R10 + R12): all three runs must satisfy (a) member `verdict=PASS`, (b) member-window `load1_mean` in
`[0.90x, 1.25x]` cores (`[14.40, 20.00]` on this 16-core host) with at least one run `>= 1.00x` cores (`>= 16.00`),
and (c) member `seconds <= 720`. Runs with `load1_mean > 1.25x` cores are void and re-run; runs below `0.90x` cores
do not meet the floor and are re-run.

| Run | Workflow | Head | Meta (`cores`, `ambient_load1`, `burners`) | Member receipt | Terminal lane verdict | Member-window `load1_mean` (samples) | Worker-0 modelled / actual (`chain_slowdown`) | Overall modelled / actual (`slowdown`) | `reason=cost` drops |
|---|---|---|---|---|---|---|---|---|---|
| `A1w` | `reusable-release.yml` | `ed76a5c9ed` | `cores=16 ambient_load1=5.22 burners=6` | `member=workflow-consumers tier=conditional verdict=PASS seconds=515` | `RATCHET_LANE verdict=PASS members=17 red=0 seconds=1075 merge=ok` (`RC=0`) | `19.34` (`1.21x` cores; `n=33`, `pool=13.91`, `drain=16.81`) | `109636 ms` / `472 s` (`4.31x`, 15/15) | `461201 ms` / `1834 s` (`3.98x`, 52 suites) | `0` |
| `A2r` | `reusable-release.yml` | `4fb5d97ce1` | `cores=16 ambient_load1=6.79 burners=2` | `member=workflow-consumers tier=conditional verdict=PASS seconds=481` | `RATCHET_LANE verdict=UNMEASURED members=17 timeout=1 seconds=1131 merge=ok` (`RC=3`; sibling load spike `35.82/16` hit branch-tier suite after `workflow-consumers` passed) | `15.99` (`1.00x` cores; `n=30`, `pool=9.14`, `drain=13.24`) | `109636 ms` / `435 s` (`3.97x`, 15/15) | `461201 ms` / `1717 s` (`3.72x`, 52 suites) | `0` |
| `A3r` | `ci.yml` | `4fb5d97ce1` | `cores=16 ambient_load1=10.08 burners=0` | `member=workflow-consumers tier=conditional verdict=PASS seconds=608` | `RATCHET_LANE verdict=ABORT members=17 red=0 seconds=1904 reason=budget-exceeded` (`RC=2`; `test-affected-kb-consumers` PASS `865 s` + `workflow-consumers` PASS `608 s` + `pre-push-ratchet-lane.test` PASS `281 s` exceeded the 1800 s lane cap with 0 red) | `18.59` (`1.16x` cores; `n=38`, `pool=12.84`, `drain=31.05`) | `137298 ms` / `573 s` (`4.17x`, 18/18) | `488335 ms` / `1870 s` (`3.83x`, 51 suites: all 45 runnable census + 6 named) | `6` (listed below) |

All three valid runs satisfy bar (a)–(c): member PASS in `515 s`, `481 s`, and `608 s` (all `<= 720 s`), member-window
load `1.21x`, `1.00x`, and `1.16x` cores (all in `[0.90x, 1.25x]`, two `>= 1.00x`), and max valid chain slowdown
`4.31x <= 4.42x` (confirming `CENSUS_WALL_MS=142000` derived by CTO ruling R12 from `A2` needs no further lowering).
Artifacts on disk: `acceptance-A1w/`, `acceptance-A2r/`, `acceptance-A3r/` (plus `acceptance-A2/` for the R12
derivation record).

### `A3r` (`ci.yml`) `dropped ... reason=cost` lines

All 45 runnable census rows ran plus 6 admitted named rows (51 suites total); 6 named rows were cost-dropped (CI runs
them):

```text
WORKFLOW_CONSUMERS dropped suite=scripts/pre-push-ratchet-lane.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/ci-push-dedupe.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/ci-draft-light.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/ci-oracle-lane.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/workflow-consumer-suites.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=plugins/soleur/test/ci-classify-step-exec.test.sh workflow=ci.yml reason=cost
```

### Void and superseded runs

| Run | Workflow | `CENSUS_WALL_MS` | Member result | Member-window `load1_mean` | Chain slowdown | Disposition and reason |
|---|---|---|---|---|---|---|
| `A1` | `reusable-release.yml` | `270000` | `PASS 687 s` | `22.85` (`1.43x`) | `3.98x` | Void (`> 1.25x` cores); superseded by R12 |
| `A2` | `reusable-release.yml` | `270000` | `PASS 731 s` | `19.63` (`1.23x`) | `4.42x` | Superseded by R12: exceeded 720 s bar; drove CTO ruling R12 `CENSUS_WALL_MS = floor((720 - 90) / 4.42) * 1000 = 142000` (retained in `acceptance-A2/`) |
| `A3` | `ci.yml` | `270000` | `TIMEOUT 900 s` | n/a (killed) | `2.92x` (partial) | Superseded by R12: admitted `242772 ms` onto worker 0 under `270000` limit |
| `A1b` | `reusable-release.yml` | `270000` | `PASS 640 s` | `18.86` (`1.18x`) | `3.83x` | Superseded by R12 (`270000` limit) |
| `A1p` | `reusable-release.yml` | `142000` | `PASS 824 s` | `28.48` (`1.78x`) | `5.81x` | Void (`> 1.25x` cores; concurrent suite re-runs + 7 burners) |
| `A2p` | `reusable-release.yml` | `142000` | `PASS 649 s` | `22.99` (`1.44x`) | `4.79x` | Void (`> 1.25x` cores; sibling host load spike) |
| `A3p` | `ci.yml` | `142000` | `PASS 767 s` | `29.06` (`1.82x`) | `5.22x` | Void (`> 1.25x` cores; sibling host load spike + 6 burners) |
| `A1q` | `reusable-release.yml` | `142000` | `PASS 629 s` | `25.14` (`1.57x`) | `5.30x` | Void (`> 1.25x` cores; sibling host load spike) |
| `A1r` | `reusable-release.yml` | `142000` | `PASS 639 s` | `26.07` (`1.63x`) | `5.27x` | Void (`> 1.25x` cores; full lane `RC=0`, started on sibling spike `pool=34.23`) |
| `A1s` | `reusable-release.yml` | `142000` | `PASS 324 s` | `11.18` (`0.70x`) | `2.76x` | Below `0.90x` floor (`burners=0`, siblings finished mid-run; full lane `RC=0`) |
| `A1t` | `reusable-release.yml` | `142000` | `PASS 581 s` | `21.19` (`1.32x`) | `4.86x` | Void (`> 1.25x` cores; `burners=3`; full lane `RC=0`) |
| `A1u` | `reusable-release.yml` | `142000` | `PASS 370 s` | `12.76` (`0.80x`) | `3.07x` | Below `0.90x` floor (`burners=1`; full lane `RC=0`) |
| `A1v` | `reusable-release.yml` | `142000` | `PASS 370 s` | `12.67` (`0.79x`) | `3.00x` | Below `0.90x` floor (ambient dropped to ~2 mid-run; full lane `RC=0`) |

## L4 replay (`--cap 12`, default pool width 4, `CENSUS_WALL_MS=142000`)

Command:
`printf '%s\n' .github/workflows/ci.yml .github/workflows/keyward-host.yml .github/workflows/main-health-monitor.yml > l4.list && bash scripts/workflow-consumer-suites.sh --changed-from l4.list --cap 12` (rc 0).

```text
WORKFLOW_CONSUMERS suite=plugins/soleur/test/pr-fanout-ledger.test.sh workflow=census run=bash plugins/soleur/test/pr-fanout-ledger.test.sh
WORKFLOW_CONSUMERS dropped suite=scripts/pre-push-ratchet-lane.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/ci-push-dedupe.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/ci-draft-light.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/ci-oracle-lane.test.sh workflow=ci.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=scripts/workflow-consumer-suites.test.sh workflow=keyward-host.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=plugins/soleur/test/main-health-monitor-workflow.test.sh workflow=main-health-monitor.yml reason=cost
WORKFLOW_CONSUMERS dropped suite=plugins/soleur/test/scripts-shard-totality.test.sh workflow=main-health-monitor.yml reason=cost
WORKFLOW_CONSUMERS truncated cap=12 remaining=32
WORKFLOW_CONSUMERS selected=50
```

Because `main-health-monitor-workflow.test.sh` is cost-dropped under `CENSUS_WALL_MS=142000`, this replay was posted on
tracking issue #14168 as its DP2 re-evaluation trigger.
