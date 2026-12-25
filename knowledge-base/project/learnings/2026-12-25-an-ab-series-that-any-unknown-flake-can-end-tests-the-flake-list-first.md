---
title: An A/B series that any unknown flake can end tests the flake list first
date: 2026-12-25
category: workflow-patterns
module: .github/workflows/ci.yml
tags: [ab-test, ci, flaky-test, protocol, pre-registration]
issue: 14252
---

# Learning: an A/B series that any unknown flake can end tests the flake list first

## Problem

The second attempt to run two suites at a time in `test-scripts` (#14252) ended without a verdict. Both of its series were
stopped by a red in a serial run, from a suite that was not in the flake table: `scratch-session` in the first run of
series 3, and `tmp-purge` in pair 3 of series 4. Neither red said anything about running two at a time.

## Solution

The rules were fixed in advance and were followed. The rule that ended both series was: a red in the serial arm from a suite
outside the table is NO VERDICT, and a second NO VERDICT ends the attempt.

Before series 4, two weeks of red legs were read to complete the table. That found three more flaky suites, but not
`tmp-purge`. A history of red runs cannot show a flake that has not fired yet.

## Key Insight

Every run of about 900 suites is also a test for flakes that nobody knows. A plan that such a flake can end measures the
flake list first and the change second. For a new plan, decide these points before the first run:

- A red in the **control** arm costs one retry when its cause is shown to be independent of the change. It does not end the
  series. A red in the **changed** arm keeps the strict rule.
- Work out the chance that a series ends early from the measured rate of red serial runs, and size the retry budget for it.

This is advice for a new plan. It is not a reason to reopen a finished series after its result is known.

## Session Errors

None beyond those in the two learnings below.

## Related

- [A commit in a fixture starts maintenance that prunes hand-made worktree entries](test-failures/2026-12-25-a-commit-in-a-fixture-starts-maintenance-that-prunes-hand-made-worktree-entries.md)
- [A timed test is only stable when the clock it compares against is its own](test-failures/2026-12-25-a-timed-test-is-only-stable-when-the-clock-it-compares-against-is-its-own.md)
- ADR-238, amendments of 2026-12-24 and 2026-12-25

## Tags

category: workflow-patterns
module: .github/workflows/ci.yml
