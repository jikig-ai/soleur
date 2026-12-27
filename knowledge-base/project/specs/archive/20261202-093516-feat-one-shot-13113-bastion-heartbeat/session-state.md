# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-11-29-feat-bastion-better-stack-heartbeat-plan.md
- Status: complete
run_health_dir: .soleur/runs/feat-one-shot-13113-bastion-heartbeat-20261129T092001Z
Plan artifact: recovered (selector=branch); the planner was resumed and finished plan-review and deepen-plan

### Errors
- The planning stream stalled once; checkpoint commit 0fcf966e6a preserved the work.

### Decisions
- The heartbeat is created paused by the per-merge apply, outside bastion-resources.txt; no gate logic change; Ref, not a closing keyword.
- Merge hold: PR 13154 stays draft until H1 and H2 (issue 12931) print, or the owner's typed exception.
- 60 s beat; /fail when the egress stamp at /run/bastion-egress.ok is over 2700 s old.
- hasReplaceRoute resolves the route per choice and follows one local uses hop.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto

cto_spawns=1

## Operator Constraints

- constraint: no production dispatch, plan_only or real, without the owner's typed go naming the exact command, reason is a required input on apply-web-platform-infra.yml
- constraint: no git stash
- constraint: do not touch 12937
- constraint: 12866 stays open until 12879 lands, PR 13111 is another session's, do not touch it
