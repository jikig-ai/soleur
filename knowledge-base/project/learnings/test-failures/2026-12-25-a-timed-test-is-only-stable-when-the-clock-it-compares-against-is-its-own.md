---
title: A timed test is only stable when the clock it compares against is its own
date: 2026-12-25
category: test-failures
module: tests/scripts/test-scratch-session.sh
tags: [flaky-test, clock, epochseconds, bash, timeout, mutation-testing]
issue: 13568
pr: 14670
---

# Learning: a timed test is only stable when the clock it compares against is its own

## Problem

Case T4g of `tests/scripts/test-scratch-session.sh` failed now and then in CI and passed on a rerun. It sets a time limit
of 0 and expects the drain to receive `box=0`. The fixture computed `box` as the received deadline minus the current
time, so a second boundary between the two reads gave `box=-1`.

## Solution

The code reads `${EPOCHSECONDS:-$(date +%s)}`. Once `EPOCHSECONDS` is unset, bash treats it as an ordinary variable, so the
fixture can own the clock without a change to the code under test:

```bash
unset EPOCHSECONDS; EPOCHSECONDS=1000                          # stands still
tc_build_inuse_map() { EPOCHSECONDS=$((EPOCHSECONDS + 4)); }   # moves by a known step
```

A `date` shim on `PATH` does nothing here, because the code prefers the variable. Putting the live clock back now fails
two cases on every run, so the flake cannot return unnoticed.

T4g was the reported case, but review found the same dependence in others: short real limits in cases about something
else, and a background process that had to win a race for a lock. Sort every case of the suite by what the clock does
in it:

| The case is about | Give it |
|---|---|
| the value of a limit | a fake clock and an exact expected value |
| what happens when a limit passes | a fake clock that moves by a step, or a deadline of now |
| something else, and a limit is only in the way | a limit that no slow machine reaches |
| the real clock | real time with a wide margin, in one case only |

## Key Insight

A check that replaces another check must fail for everything the old one caught. Mutate with the old check's failures and
not only with the new check's subject.

A case that only looks for a surviving directory also passes when the sweep never ran. Three cases first got a helper that
required the sweep's summary line, which caught a hang and a crash. The next round replaced the helper with one record of
cut-off sweeps for the whole suite. That covers every hang, and it lost the crash. All the
mutants aimed at it were hangs, so they were all caught; three review seats found the gap by making a sweep crash. It is tracked in #14673, with the
fix: note every status that is not 0.

## Session Errors

1. **Hung sweeps were first caught case by case.** Recovery: one record for the suite and one final case that reads it.
   **Prevention:** when a second case needs the same guard, put the guard in the shared helper.
2. **The shared record lost the crash check.** Recovery: filed in #14673, since the review's fix-round cap was reached.
   **Prevention:** the bullet added to `work-test-harness-sharp-edges.md`.
3. **The PR text kept results of an earlier revision** (`box=-1` and a 1.1 s wait). Recovery: both mutants ran again on the
   final file and the text was corrected. **Prevention:** run every checked line of a test plan again on the final head.
4. **An issue draft named a second suite that nobody had tested.** The reviewer's "both suites" meant two revisions of one
   suite. Recovery: corrected before the filing. **Prevention:** read the seat's table header before quoting a count.
5. **A review seat stalled for 22 minutes on a call that never started.** Recovery: stopped it and resumed it with its
   context, without the two experiments. **Prevention:** look at a seat's last write time when it takes twice as long as
   the others.
6. **Hooks refused three calls:** a `ps` output piped into a pattern that matched itself, a `Write` to a file not read
   yet, and a heredoc that the commit scan read as a commit. Recovery: other forms of the same calls.
   **Prevention:** none needed, the hooks cover it.
7. **A seat brief first named the worktree of another PR.** Recovery: corrected before the spawn. **Prevention:** compare the
   brief's path with its head before the spawn.

## Related

- [A wall-clock exact assertion flakes](../2026-06-29-review-rate-limit-fallback-and-wallclock-exact-assertion-flake.md)
- #13568, #14673

## Tags

category: test-failures
module: tests/scripts/test-scratch-session.sh
