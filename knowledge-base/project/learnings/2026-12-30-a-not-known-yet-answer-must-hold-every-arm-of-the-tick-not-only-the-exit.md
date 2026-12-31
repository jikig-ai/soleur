---
title: "A 'not known yet' answer must hold every arm of the tick, not only the exit"
date: 2026-12-30
category: logic-errors
module: ship-phase-7-merge-poll
tags: [merge-poll, merge-queue, ci-head-verdict, draft-light, fixtures, review]
related_issues: [14680, 9728]
related_prs: [14989]
---

# Learning: A "not known yet" answer must hold every arm of the tick, not only the exit

## Problem

The merge poll in `ship` (copied in `merge-pr`) reads a red `test` row that a draft run leaves on purpose. It asked the
resolver whether the row was real, and three answers misled it: a manual green hid the ready run that was still going, a
failed read counted as a real red, and the queue wait saw nothing pending and synced `main` in, which cancels the ready run.

The plan fixed the three reported paths. The review panel then found the same two gaps again, one level up:

1. A failed read no longer ended the poll, but the same tick still went on to the BEHIND sync and to the conflict stop. Both
   act on a state the tick had just called unknown.
2. The queue wait asked the resolver only when it saw a **green** `test` row, because the reported case had one. With a
   cancelled row, a skipped row or no row at all, it still counted the tick as idle and synced.

## Solution

- `vstate == error` now skips the exit, the sync and the conflict stop, for at most five reads in a row. The limit counts
  failed reads, and any answer restarts it.
- The wait asks whenever it would call the tick idle (`pend == 0`). The `test` row no longer decides whether to ask.
- The resolver's new view is behind a flag (`--ready-run`), so its other readers see what they saw before. Every by-hand
  command that explains a line of the poll carries the flag too, or it gives a different answer than the poll.

## Key Insight

**A new "unknown" state is a new column in a table whose rows are all the actions of the tick.** Write that table in the
plan (exit, sync, conflict stop, idle count, expiry) and fill each cell. The reported symptom names one cell.

**Ask at the point that needs the answer, not at the row where the defect was first seen.** The wait needs the answer when it
is about to do nothing. Every condition put in front of that ("only when the row is green") is a guess about which rows can
occur, and GitHub has more row states than the report had.

## Session Errors

1. **The wait's question depended on a green row.** Recovery: ask on `pend == 0` (CTO ruling), rows V13b and V18c, V18s, V18a.
   **Prevention:** the sharp edge added to `plan-sharp-edges.md` with this learning.
2. **The held verdict did not hold the sync and the conflict stop.** Recovery: `vstate == error` guards both, rows V30.
   **Prevention:** the same sharp edge.
3. **A fixture fix dropped what the old fixture proved.** V20 got a new answer in the middle of its sequence and no longer
   proved that `pending-full` restarts the count. Recovery: one more failed read at the end. **Prevention:** when you change a
   sequence, name the line of code that the old one killed, and run that mutant on the new one.
4. **A mutant survived on a row for the conflict stop.** The row mocked a merge without a conflict, so the guarded branch did
   nothing either way. Recovery: mock a real conflict. **Prevention:** run the mutant before the row counts as proof.
5. **An assertion floor was one too low.** A mutant adds one assertion and one mutant count. Recovery: 1425.
   **Prevention:** take the floor from the suite's own printed total.
6. **A corrected sentence lost two conditions** ("a green *required* `test`", "the resolver is readable"). Found by the
   verification seat; corrected with item 10. **Prevention:** compare the new sentence with the `if` it describes,
   condition by condition.
7. **Long runs were cut on the loaded host** (memory reaper in the background, ten-minute limit in the foreground).
   Recovery: disjoint shards of one suite, and later one whole run. **Prevention:** a row filter plus a control run; sum the
   shards against the floor.
8. **The scan gate refused twice** with `unscannable-timeout-high-load`. Recovery: one rerun each time, as its `next:` line
   says. **Prevention:** run the two copies one after the other, not at the same time.
9. **Hooks blocked harmless calls** (brief text with git words in a heredoc; a read-only resolver call while a commit was not
   pushed). Recovery: the Write tool, and a scan plus push first. **Prevention:** write briefs with the Write tool; push
   attestation commits before you read a pull request.
10. **New code copied the text that an old mutant edits.** `ready_run_overrules` holds a second `if length == 0 then "none"`,
    so M40 no longer matched one place and proved nothing. Only the new rows and mutants had been run on the final code; the
    whole suite found it, after the verification pass. Recovery: a longer anchor for M40. **Prevention:** after you change a
    script that has mutants, check that every mutant still lands before the panel runs; without its rows that takes a minute.
11. **A relative link to `ready-run-wait.md` passed a fix round, a verifier and a panel of 11, and failed a guard just before ready.** The anchoring suite
    (W4b in `plugin-root-anchoring.test.ts`) refuses a relative path to a doc that uses `${CLAUDE_PLUGIN_ROOT}`; the same
    sentence in `merge-pr` already had the right form. The fix cost a second escalated panel. Recovery: the plugin-root form.
    **Prevention:** run the repo guards of `ready-run-wait.md` (about five minutes) on the commit that goes to the panel, not
    only on the one that is made ready.
