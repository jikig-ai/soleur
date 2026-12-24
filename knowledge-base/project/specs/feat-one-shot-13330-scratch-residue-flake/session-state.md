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
- Affected gate: rc 6, budget-deferred (queued behind another session, then hit the 2400 s budget with no red recorded). This is not a pass: CI's `test` check is the authoritative gate. The two suites it killed pass on their own.
- Runner evidence: suite 50/50 (run 51552313798). Stress, pooled over runs 51552313798 and 51555129085: old 283 lost of 179,305 calls; new 0 of 6,980 (about 11 expected at the old rate). The first stress run alone was inconclusive.
- The probe branch is deleted, local and remote.
