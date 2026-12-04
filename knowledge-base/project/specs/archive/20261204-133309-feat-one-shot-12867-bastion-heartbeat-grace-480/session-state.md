# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-04-infra-bastion-heartbeat-grace-480-plan.md
- Status: complete
- run_health_dir: unset

### Errors
None (plan-sharp-edges.md too large for one Read; scanned by entry leads. Phase 1 repo research done directly. Deepen ran gates plus a targeted agent set.)

### Decisions
- Rollback rule keyed to the recorded 1200 s rationale (15 min allowlist refresh), not slow first boot. CTO T1.
- Scope widened to every repo statement of the old figure: parity test pins, cadence runbook, model.c4 plus regenerated JSON, ADR-327 pointer notes. CTO T3. Dated gate-test JSON fixtures stay at 1200. CTO T2.
- Guards: 1200 literals in both suites to 480, plus a grace 360 boundary row that must fail; rollback probe verified in scratch dir. CTO T4.
- Runbook line 135 records the new host birth (run 47296484060, server 178955730). ADR status flip out of scope. CTO T5.
- Owner items: O1 merge of the PR starts the production apply and needs a typed go naming the merge command; O2 a manual apply rerun if read-back still shows 1200 needs its own typed go. Post-merge status read is read-only. CTO T6.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan; agents cto, learnings-researcher, dhh-rails-reviewer, kieran-rails-reviewer, code-simplicity-reviewer, observability-coverage-reviewer, general-purpose; lints lint-guard-contract.py, lint-infra-no-human-steps.py, probe-verb-gate.sh, collision-precheck.sh.

### Pre-ready checks done by the parent session
- Replace run 47296484060 READY 09:19:54 UTC, server 178955730, 10.0.1.70.
- arm-heartbeats.sh --status soleur-bastion-prd at 09:21 UTC: paused=false status=up period=60 grace=1200.
- host-state.sh at 09:25:17 UTC: bastion fresh observed age_hours=0 kernel 6.8.0-151-generic uptime_s=76 source kern.

## Operator Constraints

- constraint: Every production dispatch needs the owners typed go naming the exact command.
- constraint: No SSH. No git stash.
- constraint: Ref 12867, never Closes.
- constraint: Fresh worktree from origin main.
cto_spawns=1
