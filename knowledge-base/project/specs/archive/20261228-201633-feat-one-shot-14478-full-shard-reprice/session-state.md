# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261228-201633-2026-12-25-ci-full-shard-reprice-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14478-full-shard-reprice-20261225T210937Z
- cto_spawns=2

run_health_dir: .soleur/runs/feat-one-shot-14478-full-shard-reprice-20261225T210937Z

### Errors

- A profiling subagent ran worktree-manager-bare-in-dotgit-layout.test.sh before its T-C4 row was isolated. That row runs the real cleanup against the developer's /tmp. The traced run removed four empty directories; earlier runs were not logged. Do not run the old version locally.
- /tmp filled up during profiling and voided two runs; both were re-run.
- No speed-up has run on a CI runner yet; Phase 2's trial dispatch checks that.

### Decisions

- Speed up, do not split. The patch covers 20 files.
- Price from five workflow_dispatch runs (minimum three) of one frozen commit S on this branch (CTO ruling R1).
- Only r2-state-move, pre-push-ratchet-lane and lint-encryption-posture may be growth-acknowledged (CTO ruling R3).
- 13 light and 2 heavy legs is a follow-up issue.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, four review agents, three profiling agents

## Operator Constraints

- constraint: Never fix a slow test by raising its timeout or bound.
- constraint: One PR per issue.
- constraint: Keep the branch and worktree feat-one-shot-14252-pr-b-test-jobs-2.
- constraint: ci.yml stays serial; the two-suites-at-a-time flip is not reopened here.
- constraint: Prefer making suites faster over acknowledging growth.
- constraint: Larger or self-hosted runners need the operator's explicit go-ahead.
- constraint: After each merge, comment the before and after numbers on issue 11556, using the commands in issue 14345. Tick an epic box only when that lever is fully done.
- ci-is-the-gate: shall we rely on CI instead given the machine is contended?
