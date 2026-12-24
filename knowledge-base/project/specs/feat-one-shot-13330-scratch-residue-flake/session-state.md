# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-24-fix-scratch-residue-watchdog-trap-flake-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-13330-scratch-residue-flake-20261224T083528Z
- cto_spawns=1 (planning; five rulings, then one confirmation)

### Errors
- The first-round leak counter used the broken `[ ]` form and read too low; the plan's table counts by directory survival.
- The full research and reviewer fan-out of plan and deepen-plan was not run; one CTO ruling and one test-design review were used.

### Decisions
- Fix: `bounded_wait` polls instead of forking a watchdog; `cleanup` starts with a `[[ "$BASHPID" == "$$" ]]` guard.
- Rows H5a to H5d; `FULL_CASES` becomes 236.
- Evidence: a temporary workflow on a throwaway branch; the old-against-new stress job is the gate, 50 suite runs support it.
- Two sibling suites are fixed here by changing the watchdog kill from TERM to KILL.
- The issue comments of 2026-12-14 and 2026-12-18 are out of scope.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:engineering:review:test-design-reviewer

## Operator Constraints

- constraint: never git stash in worktrees
- constraint: never pkill with the full command line flag
- constraint: leave the main checkout's .mcp.json untouched
- constraint: run the prepush secret scan (Bash timeout 400000, continue only on 0/43) before every push
- constraint: issues need the meta/machinery label plus User-Impact:/Fix-Size:/Mandated-By: lines, with bodies under .soleur/runs/<run>/
- constraint: dispatch workflows one at a time, each watched with Monitor
- constraint: after it merges, retry #14252 from branch feat-one-shot-14252-pr-b-test-jobs-2; merge main first, then re-measure both arms; do not reuse the old numbers or adopt W=2 prices

## Work Phase
- Status: complete. PR #14627 (draft).
- Affected gate: rc 6, budget-deferred (queued behind another session, then hit the 2400 s budget with no red recorded). This is not a pass: CI's `test` check is the authoritative gate. It killed four suites, and all four pass on their own: `argv-bearer-sweep` (831), `pre-push-ratchet-lane` (385), `worktree-manager-bare-in-dotgit-layout.test.sh` and `fix-round-cap.test.sh`. It never measured another 75 suites.
- Runner evidence: suite 50/50 (run 51552313798). Stress, pooled over runs 51552313798 and 51555129085: old 283 lost of 179,305 calls; new 0 of 6,980 (about 11 expected at the old rate). The first stress run alone was inconclusive.
- The probe branch is deleted, local and remote.

## Review Phase

- Panel: 9 of 9 seats at `ed49d3c81b`, class code, tier none (plan). No P1. Raw findings 26, unique 16.
- Dissent from a CTO ruling: none.

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| CQ-2, ARCH-1, CS-2 | overstated comment: watchdog "always" signalled early | code-quality-analyst, architecture-strategist, code-simplicity-reviewer | fixed |
| CQ-3, ARCH-4, CS-3, F4 | older comments contradict `kill -0` behaviour | code-quality-analyst, architecture-strategist, code-simplicity-reviewer, pattern-recognition-specialist | fixed |
| CQ-7, ARCH-3, F3 | T14 prints a "Killed" line | code-quality-analyst, architecture-strategist, pattern-recognition-specialist | fixed |
| CQ-9, ARCH-2, TD-2 | "starts nothing that inherits the trap" too wide; timeout path unchecked | code-quality-analyst, architecture-strategist, test-design-reviewer | fixed |
| CQ-1 | session record undercounts what the gate killed | code-quality-analyst | fixed |
| CQ-4, CQ-11 | PR body: closing branch and scope of the stress result | code-quality-analyst | fixed |
| CQ-5, CQ-6, CQ-10, TD-7 | stale or loose plan and task lines | code-quality-analyst, test-design-reviewer | fixed |
| CQ-8 | sibling comments name only the EXIT trap | code-quality-analyst | fixed |
| GH-1 | 232 against 236 not reconciled | git-history-analyzer | fixed |
| CS-4 | FLOORS header repeats the FULL_CASES comment | code-simplicity-reviewer | fixed |
| TD-1 | bound and exit status not checked | test-design-reviewer | fixed |
| TD-3, CS-1 | canary: no positive control, or not needed | test-design-reviewer, code-simplicity-reviewer | fixed by moving the control into H5c; the helper function stays, because an assignment inside `( )` makes shellcheck flag later uses of BASE |
| TD-4, TD-5 | trap read once; one-sided floor | test-design-reviewer, git-history-analyzer | fixed |
| F1, F2, F5 | three unlisted sites of the same shape | pattern-recognition-specialist | census suite fixed; the runner heartbeat and lane sampler recorded in the plan with reasons, no issue filed |
| TD-6 | no row for the sibling KILL edits | test-design-reviewer | not changed: the seat did not ask to reopen the "add none" ruling |
| SEC-1, GH-3 | reaped pids stay in BG_PIDS; orphaned watchdog `sleep` | security-sentinel, git-history-analyzer | the new canary no longer enters the list; the rest predates this PR |
