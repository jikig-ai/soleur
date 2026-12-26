# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261226-153030-2026-12-26-chore-inngest-arm-token-revoke-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-12158-arm-token-revoke-20261226T080053Z

run_health_dir: .soleur/runs/feat-one-shot-12158-arm-token-revoke-20261226T080053Z

### Errors

- The betterstack-alert-structure suite timed out at 300 s in the scratch copy; only its presence-only mode ran (24 of 24).
- The encryption-posture suite has the same 2 failures with and without the change in the partial scratch clone; CI decides.
- The deepen pass used a small panel (CTO, CLO, CPO, architecture, test design), because the design is already ruled.

### Decisions

- Test edits were built and measured on a scratch copy: census 973 and 383, preflight 124 and 114, probe suite 39. The CTO ruling on T4b then moved the preflight target to 125 and 115.
- Leaving draft needs its own typed go, because the merge hook holds it together with the merge.
- The ack releases every pending delete, so each standing delete must be shown to be out of reach before the merge.
- The posture ledger and the Article 30 register get one conditional sentence each, worded by the CLO agent.
- The CPO agent signed off on 2026-12-26 with conditions, all applied in the plan.

### Components Invoked

- soleur:plan, soleur:deepen-plan, and the CTO, CLO, CPO, architecture-strategist and test-design-reviewer agents
- cto_spawns=2

## Operator Constraints

- constraint: PRs use Ref, never Closes, for 12158, 9927 and 10390.
- constraint: The revoke PR merges only on my typed go quoting the exact gh pr merge command with match-head-commit. A menu pick is not authorization.
- constraint: The apply must read exactly 2 to destroy. Record it on 12158, then close 12229 (bound 2027-01-08).
- constraint: No relay stage, not even a plan, without my go quoting the exact command.
- constraint: Any host replace, op=resume, op=rollback, arm-token revoke or workflow dispatch needs my typed go naming the exact command.
- constraint: V4 is out of scope, do not add the infra-credentials loader to any apply workflow on.push.paths.
- constraint: Never re-run an apply run from before bf5d0914a7.
- constraint: Leave other sessions worktrees alone, do not run cleanup-merged across them.
- constraint: Always export PU_TIERB=0 for local test runs.
- constraint: Until the blocks are gone nobody runs doppler configs tokens revoke or gh secret delete.
- constraint: git-data-cutover and workspaces-luks-cutover stay held by the bastion epic session.
- constraint: Technical questions go to the CTO agent, not to me.
- ci-is-the-gate: shall we rely on CI given the machine is contended?

## Local affected run, 2026-12-26

- Stopped on the answered question above, with 93 of 405 selected suites started. It is not a pass.
- One suite was red: `tests/scripts/scratch-residue`, one child test stopped at its time limit (rc 124) on a host at load 75 to 135. This branch does not touch it. CI decides it on the ready run.
- Still owed before ready: the pre-ready guards, the token sweep, the ratchet lane, and the infra suites green in CI on the head that is readied.
