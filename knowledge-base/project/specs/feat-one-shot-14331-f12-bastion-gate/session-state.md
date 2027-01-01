# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2027-01-01-fix-bastion-guard-refuse-contradictory-connector-ids-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

### Errors

None blocking. Not run in planning: the full suite, the older mutants against the final draft, the bastion-boot-verify.sh change.

### Decisions

- Third forgery (a bastion server that never sent an id) closed here, CTO ruling 2027-01-01.
- Both contradictions share one refusal, IDENTITY CONTRADICTED, which names no host to replace.
- Case 2 uses its own 90-day read, every row, and the earliest start.
- F8-L26 stays a PASS.
- kernel-currency.test.sh is not edited: its path starts a production apply on merge.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto (2 rounds), 5 research and review agents

run_health_dir: .soleur/runs/feat-one-shot-14331-f12-bastion-gate-20270101T133859Z
cto_spawns=2

## Operator Constraints

- constraint: no relay stage, host replace, op resume, op rollback or workflow dispatch without a typed go naming the exact command; all earlier goes are used up
- constraint: no inngest-host-replace before section 4 of the ruling is done
- constraint: no web-2, git-data or bastion replace, no cf-lb-overlay mode serve
- constraint: no 14331 merge that moves, rotates or destroys a credential or state without a typed go
- constraint: never print a key
- constraint: export PU_TIERB 0 for local tests
- constraint: no cleanup-merged across other sessions' worktrees
- constraint: PRs use Ref, never Closes, for 12158, 9927 and 10390
- constraint: technical questions go to the CTO agent, not to the operator
