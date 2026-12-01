# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-01-infra-web-1-retirement-step-3-bastion-roles-rearm-ruling-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12867-bastion-roles-rearm-ruling-20261201T081633Z
- cto_spawns: 0 in the main context (four CTO rounds ran inside planning)
- Plan artifact: complete (selector=branch)

### Errors

None blocking. The plan review fan-out was reduced because the diff is one ADR section.

### Decisions

- Docs only: one ADR-327 addendum, then issue records after the merge (CTO ruling A).
- Rate of record 5 of 174 as a dispatch grades it; 2 measured false, 3 indeterminate, 0 true.
- Recovery arm stays, no bypass, four reopen conditions; drain-then-replace with a 30 minute bound.
- Issue stays open; Ref only.

### Components Invoked

- soleur:plan, soleur:deepen-plan, CTO, CPO, learnings, kieran, simplicity, architecture, spec-flow

## Operator Constraints

- constraint: never SSH
- constraint: never read a live secret
- constraint: Ref, never Closes, for 12008 and 9421
- constraint: no production dispatch without the typed go of the owner naming the exact command
- constraint: do not merge an infra PR onto a red apply, land infra PRs one at a time and read each apply run
- constraint: end with Needs-you and a resume prompt
