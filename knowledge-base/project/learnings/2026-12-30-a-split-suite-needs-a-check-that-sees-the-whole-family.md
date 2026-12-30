---
title: A split suite needs a check that sees the whole family
date: 2026-12-30
category: test-failures
module: apps/web-platform/infra
tags: [test-split, exit-trap, row-count, mutation-battery, differential-corpus, merge-gate-hook]
issue: 13062
pr: 14957
---

# Learning: a split suite needs a check that sees the whole family

## Problem

`ci-deploy.test.sh` ran 892 rows in one process and took 531 to 873 s against a 900 s bound. Splitting it into
suites that run alone was mostly a move of text. The defects were all in what the move took away.

One process had given three things for free: one floor over all rows, one place that turned a `FAIL` row into a
red exit, and one list of sourced fragments. After the split each of these existed once per suite, and each copy saw
only its own suite. The review found three ways to lose rows and stay green:

- a fragment that no suite sources any more;
- an `exit 0` in the first fragment, before that fragment sets its EXIT trap;
- a suite removed from the folder, or listed in the index with other fragments than it sources.

It also found one false red: a run as root skips a row, and the exact count then failed.

## Solution

- **Exact row count per suite,** written in the suite, in place of one floor. The sum and the row names were compared
  with the suite before the split (892 names, plus one row that now runs in four suites).
- **A temporary EXIT trap in each entrypoint, directly above its first `source`.** It fails the suite if anything ends
  it before the shared setup installs the real trap.
- **One structure check in the shared footer, run by every suite over the folder.** Each entrypoint may hold only a
  short list of allowed lines and must source exactly the fragments of its row in one index. Any suite that runs
  therefore reports a missing sibling, an orphan fragment or an index row that is wrong.
- **Size from the slowest runner, not from one run.** The bar was 180 s, half the default bound. The first cut,
  eight suites, had four parts at 193 to 251 s in its first CI run. The second, twelve, had two at 181 and 221 s on
  slower runners. The third has sixteen.
- **The bound entry was removed, none was raised.**

## Key Insight

Splitting a process turns every check that ran once at its end into a local check. Before moving rows, list what the
end of the old process guaranteed (all rows ran, any failure is red, nothing is left out) and give each guarantee an
owner that sees the whole family. A family check that every member runs needs no extra job, and it still reports when
one member is missing.

The same PR changed a hook that reads commands before a shell does. There the generated comparison had the gap: 336
strings, zero unexpected differences, and none of them had a brace as a plain argument (`tr -d '}'`). The fix refused
such reads. A comparison proves only the token positions it generates, so build it from token kinds times positions
(quoted, unquoted, as command word, as argument), and add the ordinary read-only uses of the token you are about to
treat as special.

## Session Errors

1. **The split was sized on one CI run and cut again twice.** Recovery: medians and maxima over three runs.
   **Prevention:** set the bar at half the bound and size against the slowest of several runs.
2. **Checks that ran once became local after the split (one merged P2 in the panel, one in fix round 1).** Recovery: the family check
   and the early trap. **Prevention:** the bullet routed to `work-test-harness-sharp-edges.md`.
3. **The round 1 hook fix refused quoted braces.** Recovery: only an unquoted brace counts as shell syntax.
   **Prevention:** the bullet routed to `plan-sharp-edges.md`.
4. **Commands were refused because a test string, a heredoc message or a brace group looked like a merge.** Recovery: test
   strings go into a file, and the commit message is passed with `-F`. **Prevention:** the brace group is fixed in this PR;
   the rest stays in #14127.
5. **A commit was sent in the same batch as the `git add` it needed; the add was refused, so nothing was staged.**
   Recovery: stage, read the status, then commit. **Prevention:** never batch a command with the one it depends on.
6. **A script for medians stopped at `FAIL` rows, and one command ran past the 600 s tool limit.** Recovery: `FAIL` rows
   accepted for a run that was red on purpose; the command moved to the background. **Prevention:** none, one-off.
7. **The checks file for the verifier first described the wrong commit.** Recovery: replaced with the previous head's
   results. **Prevention:** name the commit in the file, and read it back before a seat is told to rely on it.
8. **The secret scan blocked a made-up database URL in a row title.** Recovery: the user part was removed.
   **Prevention:** already hook-enforced.
9. **Three ledger sentences claimed more than the evidence showed.** Recovery: corrected after the verification pass.
   **Prevention:** state the size and the limits of the sample in the same sentence as the result.

## Related

- `knowledge-base/project/learnings/workflow-patterns/2026-11-29-a-moved-test-file-leaves-every-guard-that-selects-by-name.md`
- `knowledge-base/project/learnings/security-issues/2026-09-28-every-grammar-rule-my-lexer-skipped-was-a-bypass-and-my-oracle-explained-its-own-flips.md`
