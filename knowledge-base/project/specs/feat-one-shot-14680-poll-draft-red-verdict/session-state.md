# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-fix-merge-poll-draft-red-verdict-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14680-poll-draft-red-verdict-20261230T094250Z

### Errors

None. Caveats: the final fence version was not traced, the resolver change was reviewed on paper only, and three agents ran instead of the full fan-out.

### Decisions

- The poll calls `ci-head-verdict.sh verdict <pr> --ready-run`; a finished ready run whose newest own `test` row is red outranks a green manual run.
- Five failed verdict reads in a row are tolerated; the sixth takes the red row at face value.
- The queue wait asks the resolver itself once per tick.
- The same gap in the required-set read stays out of this PR; a follow-up issue is owed at ship time.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: The machine is contended, load 25 to 60 on 16 cores. CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its workflow suites still run locally, systemd-run, 2 cores, 4 GB.
- constraint: Start the lane only when the load is below 16. Never drop a test to save time. CI pins Terraform 1.10.5.
- constraint: Review-Evidence in the machine format, review seats run no gh, doppler or ssh. Technical forks go to soleur engineering cto.
- constraint: If a PR leaves the merge queue, check whether it merged or failed before reporting progress.
- ci-is-the-gate: CI is the gate for the full battery only

## Technical rulings

- cto_spawns=1 (2026-12-30: which own `test` row counts; accepted gap: attempt 1 red, attempt 2 cancelled and a manual run green keeps the green)
- cto_spawns=2 (2026-12-30: seven review findings in one batch, see decision-challenges.md; the cap of two is reached)
