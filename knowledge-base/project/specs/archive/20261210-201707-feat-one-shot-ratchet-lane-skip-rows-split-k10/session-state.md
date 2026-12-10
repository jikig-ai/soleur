# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-ratchet-lane-skip-rows-split-k10/knowledge-base/project/plans/2026-12-10-fix-ratchet-lane-skip-rows-split-and-timeout-kill.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-ratchet-lane-skip-rows-split-k10-20261210T184514Z
- cto_spawns: 1

### Errors
None

### Decisions
- Scope `SOLEUR_TEST_FORCE_ALL=1` solely to the `--enumerate-commands` probe (never in `LANE_ENV`) so `--pr-gated` `--rows` and `scripts-heavy` registrations emit `SUITE_COMMAND`.
- Use dedicated `ROWS_SPLIT_FILES` array and `reason=rows-split` receipt across regular and `*/lib/*` branch-touched suites, gated on `MEMBERSHIP_OK == 1` and checked after `MEMBER_FILES`.
- Strip `SUITE_COMMAND<TAB><label>` and match `$'\t'"$_eargv" == *$'\t--rows\t'*` on `scripts` `SUITE_COMMAND` lines only.
- Add `-k 10` directly in `run_bounded()` and test via `<1s` `timeout` shim + mutant + `rc=137` arm, bumping `MIN_ASSERTED` in lockstep.

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`

## Operator Constraints
- Fix `scripts/pre-push-ratchet-lane.sh` in a small standalone PR on `origin/main` so its branch-touched tier skips `--rows`-split suites (detected via `scripts/test-all.sh --enumerate-commands scripts` carrying `\t--rows\t`, matching its `scripts-heavy` skip rationale) and adds `-k 10` to `timeout` in `run_bounded()`.
- Once that fix lands on `main`, resume PR #13877 (`.worktrees/feat-one-shot-13849-rebalance-k12-shards`), merge `origin/main`, re-run pre-ready token sweep and ratchet lane, mark PR #13877 ready, arm auto-merge, poll to MERGED, verify release workflows, and run `soleur:postmerge 13877`.
