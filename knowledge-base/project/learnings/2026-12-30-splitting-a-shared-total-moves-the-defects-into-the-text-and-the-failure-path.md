---
title: Splitting a shared total moves the defects into the texts and the failure path
date: 2026-12-30
category: test-failures
module: scripts, tests, .claude/hooks
tags: [merge-conflict, exact-total, ratchet, mawk, errexit, shard-tables]
issue: 14976
pr: 14990
---

# Learning: splitting a shared total moves the defects into the texts and the failure path

## Problem

Unrelated PRs conflicted on lines that hold a value computed from all rows: a median in six shard table headers and
three exact totals in tests. Any two PRs that each add a row rewrite the same line.

## Solution

- **A value that nobody reads is removed.** No script read the median from the header. The generator still computes it,
  and a lint refuses the line, because a merge can bring it back.
- **A total becomes one pinned line per section, pair or name, beside what it counts.** Two PRs conflict only when
  they touch the same section. The new form is stricter: a row that moves between two sections kept the old total.
- **The proof is a real merge:** two branches that each add one suite, combined, and the checks run on the result.
  Comparing with a regenerated table would have failed for reasons that have nothing to do with the conflict.

## Key Insight

The green path of the split worked at once. The defects were in what a person sees when it is red, and in the texts:

- One check stopped before it printed the lines that differ, because `diff` returns 1 and the script runs under
  `errexit`. The fixture driver threw that return code away.
- The list of producers printed a leading comma in CI only. `m[k] = (k in m) ? m[k] ", " $3 : $3` is true for every
  key under mawk and BusyBox, which create `m[k]` before they evaluate the right side. gawk does not, and the local
  host has only gawk.
- Ten of the 53 panel findings named one defect: the first mismatch hid the others.
- Messages, comments, a runbook, two skill texts and a reviewer definition still described one number.

So after replacing a pinned value, drive every red path once and read its output, and search for the old noun ("count",
"bump", the constant's name, the old title of a renamed test) in the whole repository, not in the changed files.

## Session Errors

1. **Leading comma under mawk (P1, found by the review).** Recovery: `if (k in m) … else …`, run under gawk and in an
   `alpine` container. **Prevention:** the bullet routed to `work-test-harness-sharp-edges.md`.
2. **The producer check ended before it printed the difference.** Recovery: the return code is handled, a fixture
   covers it. **Prevention:** a fixture driver fails on a return code it did not expect.
3. **The documented steps for a table conflict dropped 15 rows of main for the infra tables.** Its runner lists the
   suites with `git ls-tree HEAD`, so before the merge commit main's new suites do not exist for it. Recovery: the
   merge-pr steps give the order. **Prevention:** #13533 (an automatic resolver) has the measurement.
4. **A ratchet that names no changed file turned red** (`test-affected-kb-consumers`: a new pinned line names a suite
   that names a runbook). Recovery: baseline regenerated, one row. **Prevention:** existing rule in `soleur:work` on
   ratchets that no file selection reaches.
5. **A long lane run was cut by my own `head -15`, so it had no verdict.** Recovery: rerun into a file.
   **Prevention:** existing rule: redirect and read the return code, never pipe a verdict.
6. **Time limits under load:** one scan refused, one lane member stopped at 303 s, one suite at 580 s. Recovery: each
   alone or in CI. **Prevention:** none needed, all three reported "not measured" and not "passed".
7. **Calls refused by hooks:** a call that names a merge step while commits are unpushed, `ps` with a pattern, a commit
   path in a variable. Recovery: push first, literal paths. **Prevention:** already enforced by the hooks.
8. **The evidence comment check ran without `CLAUDE_PLUGIN_ROOT` and gave no verdict.** Recovery: set it for the call.
   **Prevention:** the check already names the cause.
9. **A quick count said 123 pairs where the table has 87,** because the pattern ran past the end of the table.
   Recovery: checked before publishing. **Prevention:** count between the table's own start and end.
10. **Almost a duplicate issue for four wording points.** Recovery: comment on #13533. **Prevention:** the duplicate
    search before each filing.
11. **A post on hold was scheduled by an automated job,** because it had `status: draft`, which the scheduler takes.
    Recovery: PR #15018 set `parked`. **Prevention:** existing rule in `soleur:social-distribute`: a post that waits
    is `parked`, never `draft`.
12. **The ready CI run was red on a renamed test title.** The Check 10 manifest lists titles, and it still held the old
    one; two review rounds had searched only for the old constant and header names. Recovery: one manifest line.
    **Prevention:** when a test is renamed, search the repository for its old title as a fixed string.
13. **The corrected order for the infra tables (item 3) went into one of two texts.** The queue recovery reference still
    had its own recipe with the old order. Recovery: it now links to the merge-pr steps. **Prevention:** after a
    correction, search for the other texts that give the same procedure, and leave one copy.

## Tags

category: test-failures
module: scripts, tests, .claude/hooks
