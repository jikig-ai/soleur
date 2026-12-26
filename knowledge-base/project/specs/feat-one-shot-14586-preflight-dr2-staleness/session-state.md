# Session State

run_health_dir: .soleur/runs/feat-one-shot-14586-preflight-dr2-staleness-20261226T200215Z

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-26-fix-jump-flip-preflight-dr2-staleness-scope-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14586-preflight-dr2-staleness-20261226T200215Z
- cto_spawns=1

### Errors

- The baseline run of scripts/jump-flip-preflight.test.sh was stopped after 10 minutes (519 passes, no real failure; the floor is 752).
- The trial merge with #14706 is an acceptance criterion, not yet run.

### Decisions

- it_dr2 reads only the lines with the live server and boot, already checked equal to the newest PASS line.
- it_staleness_tuple gets _gd_apply_since: any git-data apply step that was not skipped and ended at or after the arm start is bad.
- git_data_host_create counts like a replace; an unfinished run or an unreadable or incomplete read is unverified; bad comes first.
- Follow-up for #14586, due 2027-03-01: _arm_load re-derives every line from run logs that expire.

### Components Invoked

- soleur:plan, soleur:deepen-plan
- soleur:engineering:cto, soleur:engineering:review:code-simplicity-reviewer, soleur:engineering:review:test-design-reviewer

## Operator Constraints

- constraint: A parallel agy session is live in worktree feat-13777-registry-2604-and-probe (Ubuntu 26.04 track, 13777). Do not touch that worktree or its files.
- constraint: Do not repeat its work.
- constraint: Every production act needs my typed go naming the exact command.
- constraint: hold 14414 until the epic is done; leftovers of the posts PR stay as comments on 11450; keep the 9051 dev-database rows (14440); web-3 may run alongside web-1 for a while (12869).
- constraint: 12867 closes only when the five conditions in its comment of 2026-12-26 11:34 UTC hold.
