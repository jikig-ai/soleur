# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-27-fix-affected-prepass-nul-and-killed-stage-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

run_health_dir: .soleur/runs/feat-one-shot-14651-affected-prepass-nul-and-killed-stage-20261227T205013Z

### Errors

- Reduced deepen review: test design, observability and a claim check ran, because five reviewers had already read the plan.
- Issue text corrected: four suites reach a NUL file, not two. The merge commit gives 149 files, not 148; 28d3d8c79c is not on main.
- The 506-file, 902 against 967 edge figures come from the issue and were not re-measured.
- Bash 3.2 was tried only for listing the 923 registrations.

### Decisions

- A failed read gives AFFECTED_FALLBACK reason=extraction-failed, runs everything and stores nothing.
- Two code commits: the first changes nothing on a healthy run, the second adds -a and the unquoted cd fix with a pre-committed difference list.
- The same fault in tr, sed, the runner-in-diff checks, the glob loops and a truncated cached selection is fixed here; the rest goes to a follow-up issue.
- No edit under apps/web-platform/infra, to the shard duration tables or to scripts/lib/test-affected-paths.sh.
- 14 technical questions ruled by the CTO agent, recorded in decision-challenges.md.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto and the review agents named in the plan.

## Operator Constraints

- constraint: The machine is contended, so rely on CI for the full battery and keep local runs light, systemd-run, 2 cores, 4 GB. Never drop a test to save time.
- constraint: CI pins Terraform 1.10.5.
- constraint: Post Review-Evidence in the machine format.
- constraint: Technical forks go to soleur engineering cto.
- constraint: Review seats run no gh, doppler or ssh.
- constraint: When a PR ahead leaves the merge queue, check whether it merged or failed before reporting progress.
- constraint: Do not touch the branch or worktree of PR 14706.
- constraint: A push of a PR touching apps/web-platform/infra starts an automatic plan with Doppler reads, ask first.
- constraint: No terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without an explicit per-command go.
- ci-is-the-gate: rely on CI for the full battery and keep local runs light
