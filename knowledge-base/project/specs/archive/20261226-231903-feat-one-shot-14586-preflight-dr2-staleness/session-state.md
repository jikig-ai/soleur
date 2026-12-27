# Session State

run_health_dir: .soleur/runs/feat-one-shot-14586-preflight-dr2-staleness-20261226T200215Z

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-26-fix-jump-flip-preflight-dr2-staleness-scope-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14586-preflight-dr2-staleness-20261226T200215Z
- cto_spawns=2

### Errors

- The baseline run of scripts/jump-flip-preflight.test.sh was stopped after 10 minutes (519 passes, no real failure; the floor is 752).
- The trial merge with #14706 is an acceptance criterion (run in the work phase: no conflict).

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
- ci-is-the-gate: shall we rely on Ci given the machine is contended?

## Work Phase
- constraint (brief): a live agy session owns worktree `feat-13777-registry-2604-and-probe` and its uncommitted files; not touched.
- constraint (brief): no jump flip, workflow dispatch, host replace or git-data liveness fix in this run; the other #14586 items and #13918 item 3 stay out.
- constraint (brief): check the workflow path filters before the merge; a release or infra apply needs the owner's typed go. Checked: `scripts/**` and `knowledge-base/**` start neither.
- constraint (brief): technical forks go to `soleur:engineering:cto`.
- Rows seen red on the old script (45 failures), green after the edit; 23 of 23 one-edit mutants red.
- Live read-only check of `_gd_apply_since`: bad with run 51995699590 for 2026-12-23T10:02:04Z, bad with run 51029882749 for 2026-12-22T10:10:00Z, ok for 2026-12-26T19:23:00Z.
- Trial merge with #14706's head (`a930b9c2a8`): no conflict.

## Review Phase

- Panel of 7 seats on `f8b6950ff2`: 1 P1 (raised by four seats: jump use between the live boot and its first arm run read `ok`), 7 other P2, the rest P3.
- All fixed in this PR except the two pre-existing gaps ruled to #14586 (web-2 replace, cancelled bastion replace).
- Fix round 1 (5 seats on `3425084d47`): the first P1 closed; 1 new P1 (a bastion reboot in the last hour was not seen) and 5 more P2, all fixed. Left as they are, all needing a malformed GitHub answer: a repeated jobs page, a short runs list.
- Fix round 2 (the same 5 seats on `ba2721f5cd`): every earlier finding closed, no P1; 1 P2 (test stub) and 1 P3 (check order) fixed; 1 P3 (`it_jlog_flowing` after a reboot) recorded on #14586.
- Verification pass (1 seat on `28a78a72a5`): no P1 or P2. 2 P3 recorded on #14586 instead of fixed, because a fix after this pass needs another panel: the wording for a cancelled waiting run, and a reader test row for a newest start line.
- cto_spawns=2 is the cap; no further CTO spawn in this run.

## Ship Phase

- The full `scripts/jump-flip-preflight.test.sh` run (task 3.1) is proven by CI's heavy shard on the ready PR, not by a local run.
- Path filters checked: the merge starts no release, deploy or infra apply.
