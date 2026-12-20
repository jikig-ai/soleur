---
title: I cited the suite's tally line as its pass verdict
date: 2026-12-20
category: test-failures
module: knowledge-base evidence notes / scripts/test-all.sh
tags: [evidence, ci-logs, checkbox-ticks, review]
pr: 14453
issue: 14399
---

# Learning: I cited the suite's tally line as its pass verdict

## Problem

PR #14453 ticked three evidence-pending checkboxes of the merged #14407 work. The archived plan's note cited the
shard log line `=== Results: 341 passed, 0 failed ===` as proof the lane suite passed, and a decision-challenges row
called 341 "assertions". In `scripts/pre-push-ratchet-lane.test.sh` that line prints `$PASS` BEFORE the
`MIN_ASSERTED=342` floor check and the exit, so a run that tripped the floor prints the same line and still fails.
The quality seat caught it (P2).

## Solution

Cite the runner's per-suite verdict instead: `scripts/test-all.sh` prints `[ok] scripts/pre-push-ratchet-lane
(112370ms)` only after `suite_exit_class "$rc"` returns ok. Link the shard job (156267534146) that carries it.
Corrections to the dated decision-challenges rows were appended as a blockquote, never edited into the rows.

## Key Insight

A suite's own summary line is a tally, not a verdict: floors, anti-vacuity checks and the exit code all run after
it. Evidence that a suite passed is the line its RUNNER prints from the exit code (`[ok] <suite>`), or the job
conclusion, never the suite's self-report.

## Session Errors

1. **collision-precheck exit 10 from foreign `test-all.sh` processes** (plan phase, forwarded) — Recovery: confirmed
   prs=none and unrelated worktrees. — **Prevention:** none needed; the precheck reported correctly.
2. **Seat brief asserted 91e308e3ce is an "ancestor" of origin/main** — it was squash-merged, so it is tree-equal to
   5c27b395cd, not an ancestor. Recovery: history seat H-1; the notes never used "ancestor". — **Prevention:** for a
   squash-merged PR say "tree-identical to merge <sha>" and check with `git diff --quiet <head> <merge>`.
3. **Tally line cited as pass verdict** (this learning) — Recovery: cite the runner `[ok]` line + shard job link. —
   **Prevention:** route a plan Sharp Edges bullet (filed as #14455).
4. **Row (v) claimed a "repo tick form" no archived file used** — inherited from the work skill's prescribed form.
   Recovery: appended correction. — **Prevention:** before writing "matches the repo's form", grep an archived file
   that uses it.
5. **Work completion floor `missing=clean-tree`** — session-state.md was untracked. Recovery: committed it. —
   **Prevention:** commit session-state.md in the work phase before the floor runs.
6. **Issue #14452 body had a wrong test path** — Recovery: `gh issue edit --body-file`. — **Prevention:** `ls` every
   path an issue body names before filing.
7. **Retro redaction gate rejected a fenced-yaml proposal** — Recovery: unfenced and re-enqueued; gate not weakened.
   — **Prevention:** write retro proposal bodies as plain markdown.
8. **Stop hook flagged an unkept promise** — Recovery: end waiting turns with `Paused:`. — **Prevention:** already
   hook-enforced.
9. **Shard-log fetch rc=1 on escape sequences** — Recovery: re-fetched allowing escape sequences. — **Prevention:**
   pass the allow-escape flag when fetching CI logs.
10. **Commit hook blocked `git commit` sharing a Bash call with a stdin heredoc** — Recovery: ran the edit and the
    commit as separate calls. — **Prevention:** already hook-enforced; never put a heredoc in a commit's Bash call.
11. **Round-1 `Reviewed-Fix-Range` ends at f0a27d8, past what round-1 seats read** — emitted after round-2's fix
    commit; round 2 covered it. — **Prevention:** emit each fix round's trailer before the next fix commit (filed as #14455).

## Tags

category: test-failures
module: evidence-notes
related: #14455
