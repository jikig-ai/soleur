# Session State

## Plan Phase

- Plan file: `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14042-rebalance-test-scripts-shards/knowledge-base/project/plans/2026-12-14-ci-rebalance-test-scripts-shards-plan.md`
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14042-rebalance-test-scripts-shards-20261214T091524Z

### Errors

None

### Decisions

- Execution dominates `test` wall-clock (Ref #14041 verified live): across last 10 full green `merge_group` runs queue median max ~81s vs `test-scripts` max execution 2,148..3,343s (10/10 binding); on `pull_request` execution dominated 9/10 runs.
- T1 (Ruled by CTO agent, 2026-12-14): Add bounded temporary exemptions (`~1.12x-1.15x` cap) in `scripts/suite-weight-exemptions.tsv` with fresh tracking issue(s) for suites crossing `600,000ms` rather than re-splitting `--rows` arms inline.
- T2 (Ruled by CTO agent, 2026-12-14): Keep shard count constant at `K=12` light / `K=3` heavy.
- T3 (Ruled by CTO agent, 2026-12-14): Keep sticky-LPT (`EPSILON_FRACTION=0.05`) and watch thresholds unchanged; implement artifact-bearing over-fetch (`max(4*N, 20)`) in both `scripts/regenerate-shard-manifest.py` and `scripts/watch-shard-balance-11564.sh`; emit additive `GROUP_SHAPE <group> <n_suites> <n_legs>` from `--drift-report` and gate `leg-predicted` on `n_suites > n_legs`.
- T4 (Ruled by CTO agent, 2026-12-14): Reprice `heavy` tables from the same 5 runs; fold `GROUP_SHAPE` into the single existing `>> "$WORK/legs.txt"` redirect arm (`fixture-relative-assert.baseline.txt` pins preserved); reconcile `scripts/workflow-consumer-census.tsv` and `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`.

### Components Invoked

- `soleur:plan` + `soleur:deepen-plan`
- `research` (Repo Shard Consumer Analyst, Shard Learnings Researcher)
- `soleur:engineering:cto` (T1-T4)
- `soleur:product:spec-flow-analyzer`
- `soleur:engineering:review:code-simplicity-reviewer` + `soleur:engineering:review:architecture-strategist`

## Operator Constraints

- constraint: Verify git config user.name and user.email before committing Jean Deruelle jean.deruelle at jikigai.com.
- constraint: Prefer targeted suites plus scripts/pre-push-ratchet-lane.sh when test-all --capacity reports a sibling gate in flight.
