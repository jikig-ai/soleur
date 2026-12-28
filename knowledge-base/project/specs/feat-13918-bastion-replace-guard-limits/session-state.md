# Session State

## Operator Constraints

- constraint: Every merge, dispatch and production act needs the owner's typed go naming the exact command. Hold before marking ready with auto-merge or merging. No workflow dispatch and no host replace.
- constraint: Technical forks go to the CTO agent.
- constraint: The machine and the CI runners are contended. Split slow suites, run only what the change needs locally, and avoid needless pushes.
- constraint: Open PRs 14706 and 14870 edit the jump-flip preflight script or its test. Do not touch their branches. Whichever lands second rebases.

## Run health

run_health_dir: .soleur/runs/feat-13918-bastion-replace-guard-limits-20261228T205109Z

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-28-fix-bastion-replace-guard-limits-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- cto_spawns=3 (2 planning, 1 review; one over the cap of two, because the owner sends technical forks to the CTO agent)
- Base: 36216b4000; main CI green there except Infra Validation 52380274205 (web-hosts-generic.test.sh, 294 web-1 IP literals against 292, added by #14832, being fixed on branch fix-s5-web1-ip-ratchet; do not raise the ceiling here)

### Errors

- The gate suite hit a 300 s limit at load above 50; no local baseline. CI on the base commit is the baseline.
- run_at was not read from a live Cloudflare answer; the guard refuses without it and logs it, so plan_only will show it.

### Decisions

- See decision-challenges.md (20 rows).
- Carry into #12868 PR 1: add the web-2 condition to the "power off" texts in bastion-host-replace.yml and bastion-host-create.yml, before the next replace.

### Components Invoked

- soleur:plan, soleur:deepen-plan; architecture-strategist, code-simplicity-reviewer, test-design-reviewer, cto (two rounds)
