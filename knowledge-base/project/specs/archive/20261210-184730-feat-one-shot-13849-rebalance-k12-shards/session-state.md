# Session State

## Plan Phase

- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13849-rebalance-k12-shards/knowledge-base/project/plans/2026-12-10-ci-rebalance-k12-test-scripts-shards-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13849-rebalance-k12-shards-20261210T094144Z

### Errors

None

### Decisions

- Fast-tier budget reconciliation (CTO ruling Item 1, amended 2026-12-10 Option A): Keep `plugins/soleur/test/debug-probe-residue.test.sh` in `ALWAYS_ON_SUITES` (`9,449 ms <= 10,000 ms`, 118 suites = `182,851 ms <= 300,000 ms`), demote only `scripts/rename-guard` (`13,568 ms`) to `edge:declared` (`_MIN_ALWAYS_ON_DECLARED=113`, `f1=113`, `f2c`/`f2d`, `tg6=9`, +4 baseline rows), and track `debug-probe-residue.test.sh` slow-VM prefilter optimization in `#13882`.
- No single-suite splitting in this PR (CTO ruling Item 2, amended 2026-12-10 Option A1): Track `tests/scripts/no-tofu-ssh-mutation` (`361.9 s` med / `569.6 s` max, moved to `leg 5/12`) in `#13881`, and document `lint-orphan-test-suites-mutations-b` (`523.8 s`, leg `11/12`) and `test-all-affected-b` (`575.2 s`, leg `2/12`) in-place on epic `#11556` and the sharding runbook.
- Heavy group provenance alignment (CTO ruling Item 3, 2026-12-10): Re-price `scripts/suite-durations-heavy.tsv` and `scripts/suite-shard-legs-heavy.tsv` from the same 5 green `merge_group` runs (`0 moved`).
- Minimal-ledger & downstream test reconciliation: Delete `scripts/test-all-infra-coverage-notice` (`542,140 ms <= 600,000 ms`) from `scripts/suite-weight-exemptions.tsv`, update `realized_saving_min=` (`71.4`/`27.2`) in `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, and preserve `#13836`'s new suite via `--incremental --write` at merge sync.

### Components Invoked

- `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`, `soleur:engineering:cto`, `soleur:work`, `soleur:review`, `soleur:qa`, `soleur:compound`, `soleur:ship`

## Operator Constraints

- constraint: Target issue 13849 via one-shot pipeline.
