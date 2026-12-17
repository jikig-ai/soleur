# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14159-split-overcap-suites/knowledge-base/project/plans/2026-12-16-feat-14159-split-overcap-suites-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14159-split-overcap-suites-20261216T102948Z

### Errors
None

### Decisions
- T1 (CTO Binding): Optimize all four over-cap suites in place and rebalance only the existing `-c`/`-d` `--rows` boundary to `33-35` / `36-38` while raising `tg6` `timeout 300 -> 600` (zero new `--rows` arm labels; K=12 light / K=3 heavy / K=5 oracle unchanged).
- T2 (CTO Binding): Two-stage honest post-merge verification — PR 1 uses `Ref #14159`, keeps `scripts/suite-weight-exemptions.tsv` and incumbent `scripts/suite-durations*.tsv` rows intact, and enrolls `scripts/followthroughs/overcap-suites-14159.sh` + `.test.sh` (PR 2 re-prices and removes exemptions after 5 post-merge `merge_group` runs confirm `<= 600,000 ms`).
- T3 (CTO Binding): Adjacent near-cap suites (`scripts/jump-flip-preflight`, `.claude/hooks/hook-suite-dep-unresolved.test.sh`) remain out of scope (both already `< 600,000 ms`, zero exemptions).
- T4 (CTO Binding): Hardened opt-in isolated derive cache (`$TESTROOT/adc-cache/$_ADC_SCHEMA`) patching both `:117` and `:291` inside `build_sandbox`'s `python3` heredoc, gated by 8 source-equality preconditions in `run_arm` and guarded by 4 in-range self-check assertions.

### Components Invoked
- `soleur:plan`, `soleur:deepen-plan`, `soleur:engineering:cto`, `research` (repo/learnings + deepen-plan adversarial reviewer), mechanical plan lints

## Operator Constraints

- constraint: Verify git config user.name and git config user.email before committing Jean Deruelle jean.deruelle at jikigai.com.
- constraint: Prefer targeted suites plus scripts/pre-push-ratchet-lane.sh when --capacity reports a sibling gate in flight.
