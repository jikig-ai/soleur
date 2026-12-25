---
title: A fake clock must charge time where the real one did
date: 2026-12-25
category: test-failures
tags: [bash, SECONDS, fake-clock, flaky-test, mutation-testing, merge-queue]
symptoms: [R3g reads=1 on a loaded runner, unrelated PRs removed from the merge queue]
module: tests/scripts
component: testing_framework
problem_type: test_failure
resolution_type: test_fix
root_cause: async_timing
severity: medium
synced_to: []
---

# Learning: A fake clock must charge time where the real one did

## Problem

Row R3g of `tests/scripts/test-keyward-enroll-readback.sh` gave a poll loop a 4 s real budget against reads that each
slept 2 s, and required exactly 2 reads. One second of runner delay made it count 1 and fail (#14559).

The first fix put the row on a fake clock: a `sleep` function moved bash's `SECONDS` by the interval plus 200 s. It
was stable and caught the four mutations we listed. It was also weaker than the flaky row. The old delay was in the
**read**; the new one was in the **sleep**, so reads were free, and a deadline that ignores read time passed.

## Solution

Charge the time in the read. The library calls `kwrb_read` in its own shell, so the test can wrap it:

```bash
CLOCK='sleep() { SECONDS=$(( SECONDS + $1 )); }; eval "real_$(declare -f kwrb_read)"; kwrb_read() { SECONDS=$(( SECONDS + READ_S )); real_kwrb_read "$@"; }'
```

- Slow row: 120 s reads, 10 polls of 30 s (the production interval), 2 reads expected.
- Fast row: 0 s reads, 4 polls of 100 s, all 4 reads expected. It catches a deadline that is too short.

`SECONDS` can only be moved in the shell that reads it. A stub on `PATH`, or anything inside `$( )`, cannot do it.

## Key Insight

A fake clock moves two things: how much time passes, and which call it passes in. When replacing a real delay, name
the call that used to be slow and charge that one. Then run mutations against the **old** row too: anything the old
row caught and the new row misses is a regression, even when the new row is the only stable one. The planning
mutations came from the issue text, so all of them were ones the new row already caught.

The general rule is already in `plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md` ("A test that
compares times must own the clock, and a check that replaces another must fail for everything the old one caught").

## Session Errors

1. **The planner's first mutation run was invalid (two bugs in its scratch harness).** Recovery: fixed and rerun.
   **Prevention:** run the unmutated control first; a red control voids every row.
2. **The first fake clock charged `sleep`, not the read.** Recovery: found by three review seats, fixed in the PR.
   **Prevention:** compare old and new rows on the same mutants (existing rule above).
3. **`session-state.md` held another session's operational window.** Recovery: reduced to one neutral line.
   **Prevention:** record that a hold exists, never its reason or times, in a committed file.
4. **The worktree's `apps/web-platform` install timed out, so the ESLint gate failed later on a missing binary.**
   Recovery: `npm ci --ignore-scripts --prefix apps/web-platform`. **Prevention:** treat
   `SOLEUR_WORKTREE_INSTALL_SKIPPED` as an owed step before the format gate.
5. **An empty path regex matched every file, a preflight ran without `--loaded-root`, and two gates got time limits
   that were too short.** Recovery: each was noticed and rerun. **Prevention:** check that an extracted pattern is
   non-empty before using it, and read a script's usage line first.
6. **The review trailer commit states 14 findings for the panel; it had 8.** Recovery: corrected in the PR's review
   comment. **Prevention:** count the findings files before emitting the trailer.
7. **The local affected-tests gate hit its 40 minute budget (rc 6) under three other test runs.** Recovery: CI is the
   deciding gate. **Prevention:** none needed; rc 6 is defined as "not a pass, CI decides".
