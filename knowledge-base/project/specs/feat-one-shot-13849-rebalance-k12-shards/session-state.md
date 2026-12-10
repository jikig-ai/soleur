# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13849-rebalance-k12-shards/knowledge-base/project/plans/2026-12-10-ci-rebalance-k12-test-scripts-shards-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13849-rebalance-k12-shards-20261210T094144Z

### Errors
None

### Decisions
- Fast-tier budget reconciliation (CTO ruling Item 1, 2026-12-10): Demote `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/rename-guard` from `ALWAYS_ON_SUITES` to `edge:declared` (`_MIN_ALWAYS_ON_DECLARED` 114 -> 112, `f1` 112, `tg6` 9 -> 10, `--write-baseline` on `scripts/test-affected-kb-consumers.baseline.txt`) and file a `priority/p3-low` follow-up issue to optimize `debug-probe-residue.test.sh`.
- No single-suite splitting in this PR (CTO ruling Item 2, 2026-12-10): Zero suites in shard 11/12 exceed 6-8 min median; file a `priority/p2-medium` follow-up issue for `tests/scripts/no-tofu-ssh-mutation` on leg 3/12.
- Heavy group provenance alignment (CTO ruling Item 3, 2026-12-10): Re-price `scripts/suite-durations-heavy.tsv` and `scripts/suite-shard-legs-heavy.tsv` from the same 5 green `merge_group` runs (`0 moved`).
- Minimal-ledger & downstream test reconciliation: Delete `scripts/test-all-infra-coverage-notice` from `scripts/suite-weight-exemptions.tsv`, update `realized_saving_min=` in `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, and run `--rows 32-38` on `scripts/test-all-affected.test.sh`.
- Compact root-glob edge design & post-rebalance variance watch: Use `"glob:*.*"` + `"LICENSE"` in `AFFECTED_PLUGINS_SOLEUR_TEST_DEBUG_PROBE_RESIDUE_TEST_SH_PATHS` and monitor `leg 9/12` post-merge.

### Components Invoked
- `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`, `soleur:engineering:cto`

## Operator Constraints

- constraint: Target issue 13849 via one-shot pipeline.
