# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-25-chore-retire-fr-s2-probe-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- cto_spawns=1 (technical-ruling gate, REVIEW-4 and REVIEW-5)

run_health_dir: .soleur/runs/feat-one-shot-13946-retire-fr-s2-probe-20261225T104902Z

### Errors

- A scratch terraform apply was refused by the repository hook; nothing ran. The prevent_destroy claim rests on HashiCorp docs.
- Plan review and deepening shared one reduced panel. The census check timed out at 58 s and is owed under AC5.

### Decisions

- Destroy the environment and policy in this PR, in a separate revertible commit; both -target lines stay until it returns 404.
- TR4 moves to workflow-environment-binders.test.ts at zero binders, with the deleted suite's mutation rows.
- TS-7 is fixed in the live unroutedEntries; the original function never reached main.
- retire runs late from origin/main's copy; the ack commit is pushed only on the operator's merge go.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, four review agents

## Merge freeze (peer request)

- Received 2026-12-25T11:09Z from the peer session "Admin Server/Bastion Epic" (it reports owner approval; not confirmed in this session). Covers about 5 hours, or until that session says it is over.
- Reason: the live SSH jump switch in PR 14397 and its way back, PR 14398 (epic 9421).
- Until lifted: no merge to main, no arming of auto-merge, no dispatch of apply-web-platform-infra, apply-deploy-pipeline-fix or cutover workflows.
- Still allowed: coding, pushes, PR checks.
- Before arming a merge: check whether the freeze was lifted.

## Operator Constraints

- constraint: retire the FR-S2 probe, the admission check from PR 14634 is live
