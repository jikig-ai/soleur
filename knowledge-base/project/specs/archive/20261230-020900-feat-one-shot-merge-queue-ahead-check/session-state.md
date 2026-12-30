# Session State

run_health_dir: .soleur/runs/feat-one-shot-merge-queue-ahead-check-20261229T212643Z

## Operator Constraints

- constraint: Rely on CI, not local test suites, the machine is shared and often overloaded.
- constraint: The primary checkout is a detached, outdated HEAD with uncommitted files that are not ours, do not touch those files. Work in a worktree from fresh origin main.
- constraint: Apply nothing from the proposals before the operator approves it. Approved 2026-12-29 are 02, 05 and 04 with the stated changes.
- ci-is-the-gate: Rely on CI, not local test suites, the machine is shared and often overloaded.

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-29-feat-merge-queue-ahead-check-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-merge-queue-ahead-check-20261229T212643Z
- cto_spawns=2 (both during planning)
- cto_spawns=3 from 2026-12-30: one more than the limit of two, at ship, because the ship gate refused the "F8, extended in review" row, which the lead had decided without a ruling

### Errors

None blocking. The Skill tool loaded the older installed skill text; the worktree versions were followed.

### Decisions

- One read-only script with a sibling test; a failed or partial read is unknown, never clean.
- Leave the queue only with a prepared fix that is clean against every other entry and main; otherwise wait.
- Unattended-wait rules go into a new reference; ship/SKILL.md gets a pointer only.
- Two additions beyond the approved wording, both named in the PR body: the PR comment of rule 2 and the corrected hold clause.
