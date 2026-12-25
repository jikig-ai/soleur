# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-23-ci-flip-test-jobs-2-after-ab-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-14252-pr-b-test-jobs-2-20261223T100410Z
- cto_spawns=2 (both in planning, rulings P1 to P13)

### Errors
- The first gate-noise script was stopped because it ran too long; a smaller one produced the figures in the plan.
- The full deepen-plan sweep, the registry overlap search and the separate research agents were not run; three reviewers and two CTO rounds were used (recorded in decision-challenges.md).

### Decisions
- Gate 3 uses the mean per-run balance ratio with a 0.15 limit, fixed before any W=2 data.
- Retries: 1 per run, 2 in total. One restart after a NO VERDICT, none after a gate FAIL.
- AC4 probe: fixed window of the first 5 green post-merge runs. Lost evidence or a run not stamped jobs=2 exits 5.
- The finished precondition probe is deleted before the smoke, so both arms share one registered set.
- The PR uses Ref #14252, never Closes. Rollback removes the flip line only.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, spec-flow-analyzer, architecture-strategist, code-simplicity-reviewer

## Operator Constraints

- constraint: never git stash in worktrees
- constraint: never pkill with the full command line flag
- constraint: leave the main checkout .mcp.json untouched
- constraint: run the prepush secret scan (Bash timeout 400000, continue only on 0/43) before every push
- constraint: never adopt W=2 prices
- constraint: issues need the meta/machinery label plus User-Impact, Fix-Size and Mandated-By lines, with bodies written under .soleur/runs/
- constraint: workflow dispatches one at a time, watched with Monitor

## Attempt 2 (2026-12-24)
- run_health_dir: .soleur/runs/feat-one-shot-14252-pr-b-test-jobs-2-20261224T205719Z
- PR: #14663 (draft). D10 fix: PR #14664.
- cto_spawns=2 (rulings P14 to P19, then P20 to P23); no spawn left in this run
- Series 3: NO VERDICT (scratch-session T4g, #13568). T4g fix: PR #14670. Series 4 is the last restart.
- Plan reused with an "Attempt 2" section; no new planning subagent (plan artifact was complete).
- Series 4: NO VERDICT in pair 3 (tests/scripts/tmp-purge, W=1, run 51725813784). Second one, so the flip ends (P10, P20). PR #14663 is closed unmerged.
- Verdict docs and the tmp-purge fixture fix: PR #14676, merged 2026-12-25 as `a80a0d4aba`. #14252 stays open; nothing else is left to do under this plan.
