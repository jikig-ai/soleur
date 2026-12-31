# Session State

run_health_dir: .soleur/runs/feat-one-shot-14503-runner-cpx12-20261231T140621Z

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-31-chore-factory-runner-cpx12-server-type-plan.md
- Status: complete
- cto_spawns=0 in the main context; the planning agent used three CTO rounds and one CLO round

### Errors

- The first local run of runner-scripts.test.sh in planning timed out in an incomplete scratch copy; the complete rerun passed 535 of 535.
- Planning ran a reduced review panel (architecture-strategist and code-simplicity-reviewer), not the full deepen-plan and plan-review fan-outs.

### Decisions

- Swap to cpx12 at hel1 with a companion change: container memory 1g, no swap, workspace tmpfs 512m, bootstrap work directory in /var/tmp.
- ADMISSION_CAP stays 4; only its comment changes.
- runner_commit_sha must contain PR #15077 at A2 and at every later pin change.
- PR #15061 corrects its own runbook text at its rebase.
- One dated marker in Article 30 PA-42 row (f); no other legal file changes.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, architecture-strategist, code-simplicity-reviewer

## Operator Constraints

- constraint: Holds, no terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without my explicit per-command go.
- constraint: A Doppler probe uses an invalid token against a non-existent name.
- constraint: contended machine. CI is the gate for the full battery only, pre-ready checks and the ratchet lane run locally, systemd-run, 2 cores, 4 GB, lane only below load 16, one at a time.
- constraint: Never drop a test to save time.
- constraint: Terraform 1.10.5.
- constraint: Review-Evidence in the machine format, review seats run no gh, doppler or ssh.
- constraint: Technical forks go to soleur:engineering:cto.
- constraint: If a PR leaves the merge queue, check whether it merged or failed before reporting progress.
- ci-is-the-gate: CI is the gate for the full battery only
