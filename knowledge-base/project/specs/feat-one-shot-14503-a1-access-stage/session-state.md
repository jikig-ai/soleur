# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-31-chore-factory-runner-a1-access-stage-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14503-a1-access-stage-20261231T093710Z
- cto_spawns=0 in the main context (3 rulings inside the planning agent)

run_health_dir: .soleur/runs/feat-one-shot-14503-a1-access-stage-20261231T093710Z

### Errors

- The prepared patch comment named the tfvars file and failed one row of pr-plan-inert-tfvars.test.sh; corrected in a1-v2.patch.
- runner-scripts.test.sh was cut off by a time limit in planning (235 rows passed, 0 failed); it must run in full.

### Decisions

- Only Apply 0 is a hold of this PR; the PR stays a draft until Apply 0 is verified.
- A tree diff of the Worker bundle and Terraform files decides whether a steady apply comes before A1.
- PR 15026 must not merge between this merge and the end of the A1 apply.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, architecture-strategist, code-simplicity-reviewer, learnings-researcher

## Operator Constraints

- constraint: 14503 holds stand, prepare and verify only. No terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without my explicit per-command go.
- constraint: A Doppler probe uses an invalid token against a non-existent name.
- constraint: the machine is contended. CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its workflow suites still run locally, systemd-run, 2 cores, 4 GB.
- constraint: Start the lane only when the load is below 16, one lane at a time. Never drop a test to save time.
- constraint: CI pins Terraform 1.10.5.
- constraint: Review-Evidence in the machine format, review seats run no gh, doppler or ssh.
- constraint: Technical forks go to soleur:engineering:cto.
- constraint: If a PR leaves the merge queue, check whether it merged or failed before reporting progress.
- ci-is-the-gate: CI is the gate for the full battery only
