# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-28-security-stateless-pr-plan-tier-b-relays-plan.md
- Status: complete
- Draft PR: #14866
- cto_spawns: 0 since planning (rulings F1 to F6, P1 to P3 and R1 to R4 were made inside the planning run)

run_health_dir: .soleur/runs/feat-one-shot-14331-inngest-tokens-out-of-state-20261228T121202Z

### Errors

- The cold plan was measured with a local stub, not against the real Hetzner catalogue. The draft PR's own CI run measures it.
- 0/0/0 on the apply that the merge starts is expected, not verified.

### Decisions

- Keyward: the preflight reads no remote state (CTO ruling F1). This replaces "reads the Tier-B pair".
- The plan job compares PR base and head without state and posts names only. `infra/rundevoo-run` leaves the matrix by exact name.
- Both relays read state with the Tier-B pair from a clean shell. The write relay moves to `apps/web-platform/infra/scripts/`.
- One PR, although the scope check suggests a split: the design ruling fixes PR A as one slice.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:product:cpo, four review agents, functional-discovery

## Operator Constraints

- constraint: No relay stage, host replace, op resume, op rollback or workflow dispatch without the operator typed go naming the exact command.
- constraint: A merge that moves, rotates or destroys a credential or state needs the operator typed go.
- constraint: Do not run cleanup-merged across other sessions worktrees and leave those worktrees alone.
- constraint: Do not add the infra-credentials loader to any apply workflow on.push.paths.
- constraint: Never re-run an old apply run.
- constraint: Always export PU-TIERB 0 for local test runs.
- constraint: PRs use Ref, never Closes, for 14331, 12158, 9927 and 10390.
- constraint: Split slow commands into independent parts run at the same time, keep every check, and do not overload the machine.
