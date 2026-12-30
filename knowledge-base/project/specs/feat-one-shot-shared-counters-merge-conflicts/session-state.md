# Session State

run_health_dir: .soleur/runs/feat-one-shot-shared-counters-merge-conflicts-20261230T094547Z

## Plan phase (2026-12-30)

- Plan: `knowledge-base/project/plans/2026-12-30-fix-shared-counters-merge-conflicts-plan.md`; tasks and decision rows beside this file.
- plan, plan-review and deepen-plan done; halt gates pass. Next: `soleur:work`, starting with task 0.1 (merge main, recompute the three totals).
- Reduced on purpose: no full deepen-plan agent fan-out, no registry search, repo research done inline.

## Operator Constraints

- constraint: Rely on CI, not local test suites.
- constraint: Do not touch the uncommitted files in the primary checkout, work in a worktree from fresh origin/main.
- constraint: Parts 1 and 2 only, part 3 is dropped. The check is that the merged table passes its own checks, not that it equals a regenerated one.
- constraint: Implement in its own PR, which may also carry the three small points on issue 14976.
- ci-is-the-gate: Rely on CI, not local test suites

## Plan gate (2026-12-30)

- cto_spawns=2 (both inside the planning subagent). Collision re-probe: only 14957, 14899, 14883, 7390 share table files; none has the same scope.
