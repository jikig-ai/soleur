# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-30-perf-infra-runner-orphan-scan-one-git-call-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-report-orphans-one-git-call-20261230T161552Z

### Errors
- No blocking errors. The full run-registered-suites.test.sh was not run while planning; the raised floor of 140 assumes today's count is 136, so CI must confirm it.
- Reduced for the size of the change: no research fan-out, no advisor consult, no full deepen fan-out.

### Decisions
- Reuse ALL_SUITES (already read from HEAD) instead of a second git call; a failed listing already stops the runner with exit 2.
- Add rows T5d to T5g to the existing T5 block and raise the parent floor from 136 to 140. No new suite, table edit or bound change.
- Apply the #13060 patch as it is.
- Correct the stale comments, including one in scripts/lint-orphan-test-suites.sh.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan

## Operator Constraints

- constraint: This machine is often overloaded: heavy suites run in CI, only light guards run here.
- constraint: NEVER fix a slow test by raising its timeout or bound.
- constraint: tenant-integration is required and flakes. Re-run at most once, in a quiet moment; never raise the timeout.
- constraint: Technical forks go to the CTO agent, not to me. Do not use an admin merge.
- constraint: After each merge, comment the before and after numbers on 11556.
- ci-is-the-gate: This machine is often overloaded: heavy suites run in CI, only light guards run here.
