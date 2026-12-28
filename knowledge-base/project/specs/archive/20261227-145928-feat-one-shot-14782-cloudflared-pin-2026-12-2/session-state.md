# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14782-cloudflared-pin-2026-12-2/knowledge-base/project/plans/2026-12-27-chore-bump-cloudflared-pin-2026-12-2-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14782-cloudflared-pin-2026-12-2-20261227T130337Z

### Errors
None

### Decisions
- T4 (CTO ruling): Pin `2026.12.0` (Go `1.27.4`) instead of `2026.12.2` due to `TUN-11732` mandatory `https://api.cftunnel.com:443` conflicting with `soleur-bastion` nftables; document holdback and file follow-up issue before `2027-01-17`.
- T1 (CTO ruling): Keep `apps/factory-runner/` out of scope.
- T2 (CTO ruling): Zero live host replace on merge; document expected `#10835` bastion `user_data` drift.
- T3 (CTO ruling): Update active config-describing prose followers in lockstep while keeping historical `pqc_evidence` and synthetic test fixtures untouched.

### Components Invoked
- `soleur:plan`, `soleur:deepen-plan`, `soleur:spec-templates`, `soleur:engineering:cto`, `plan-deepen-verifier` (Seats 1 & 2)

## Operator Constraints
- None beyond standard repo rules (`hr-menu-option-ack-not-prod-write-auth`, `wg-use-closes-n-in-pr-body-not-title-to`).
