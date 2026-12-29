# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-29-fix-bound-stalled-checkout-fetch-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14911-bound-stalled-checkout-fetch-20261229T100306Z
- cto_spawns=2 (one ruling, one re-ruling after a corrected fact; the cap for this run is reached)

### Errors

- The planner told the CTO that the sentry and rundevoo plans run on every PR. They run only when their own files change. Corrected, and the scope was ruled again.
- The planner's primary directory changed to another worktree during the run. Nothing was written there.
- Skipped by the planner as a small fix on a contended machine: the discovery agents, the advisor consult, the full deepen-plan fan-out.

### Decisions

- Two git variables at workflow level in four workflows; checkout's own three attempts do the retry.
- Three workflows stay out because editing them starts Doppler reads; one follow-up issue.
- The block in ci.yml goes above `concurrency:`.
- Guard 1 in scripts/probe-merge-group-coverage.sh; Guard 2 is the changed P-TOPENV pin.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, repo-research-analyst, learnings-researcher, code-simplicity-reviewer, architecture-strategist

run_health_dir: .soleur/runs/feat-one-shot-14911-bound-stalled-checkout-fetch-20261229T100306Z

## Operator Constraints

- constraint: The machine is contended: rely on CI for the full battery; keep local runs light (systemd-run, 2 cores, 4 GB). Never drop a test to save time.
- constraint: Post Review-Evidence in the machine format. Review seats run no gh, doppler or ssh.
- constraint: Technical forks go to soleur:engineering:cto, not to the operator.
- constraint: Do not touch the branch or worktree feat-one-shot-14478-full-shard-reprice, nor the branch or worktree of PR #14833.
<!-- lint-infra-ignore start: #14911, a quoted operator constraint (ask before pushing), not a step to run -->
- constraint: If the diff would touch apps/web-platform/infra, ask the operator before pushing.
<!-- lint-infra-ignore end -->
- constraint: No terraform apply, no plan against real state, no Hetzner resources, no Doppler secret reads without an explicit per-command go.
- ci-is-the-gate: the machine is contended, so rely on CI for the full battery and keep local runs light
