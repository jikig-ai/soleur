---
title: A moved test file leaves every guard that selects it by name
date: 2026-11-29
category: workflow-patterns
module: tests/scripts/argv-bearer-sweep
tags: [file-split, whole-tree-guard, draft-light-ci, review-scan-gate]
---

# Learning: A moved test file leaves every guard that selects it by name

## Problem

PR #13101 cut `tests/scripts/test-argv-bearer-sweep.sh` into a driver and ten sourced fragments. The bytes were
conserved, the suite was green at the same 832 rows plus one new structure row, and the PR's own list of suites was green. Three registered suites
were red all the same: `.claude/hooks/grep-q-pipe-guard.test.sh` (393 triples against a pin of 433),
`scripts/lint-shell-trace-credential-refusal.test.sh` (a `:!tests/scripts/test-*` exclusion no longer matched the
bodies) and `scripts/test-affected-kb-consumers.test.sh` (three baseline rows went one hop too far). Five more guards
stayed green and silently stopped reading about 7,600 lines, because their population is a basename or a one-level glob.

Nothing in CI said so: the PR was a draft, and draft-light CI skips `test-scripts` and `test-scripts-heavy`.

## Solution

Make each selector read the fragments as it read the driver, and check the claim by set identity against main, not by
a re-pinned count: the grep-q derivation now gives exactly main's 433 triples. Re-pinning to 393 would have been green
and would have hidden 40 lost triples.

## Key Insight

Byte conservation proves the moved text, not the readers of the old name. Before a split or move is called done, list
the readers: `git grep` the old path, its basename, and every `test-*`, `*.test.*`, `tests/scripts/*.sh` and
"one sourced hop" rule, and run each owning suite. For a guard that counts a derived population, compare the sorted set
with main's.

The scan gate had the same shape one level down: a receipt field (`scanned=`) certified an exit status, and the status
did not mean the file was read (a ShellCheck parse stop exits 1 with rows). Ask what the number counts before a claim
rests on it.

## Session Errors

1. **The PR body said five `@allow` rows were deleted; they were not.** Recovery: deleted them, census 603/0. **Prevention:** re-run the command behind each PR-body claim after a rebase.
2. **Three path-keyed guards red, unseen on a draft.** Recovery: selectors fixed, sets compared. **Prevention:** the work reference now says to run every name-keyed guard on a split.
3. **The first "suites green" list held only the suites the PR named.** Recovery: the review panel ran the whole-tree ones. **Prevention:** same bullet as 2.
4. **Seats ran a suite in the live worktree and left `scripts/.h1probe.*.sh`.** Recovery: checked for owners, removed them before staging. **Prevention:** briefs require a `git archive` copy.
5. **A new fixture reused an existing name (`a13f`).** Recovery: renamed. **Prevention:** grep the fixture name before adding one.
6. **Commits blocked three times for a path held in a variable.** Recovery: literal paths. **Prevention:** hook-enforced already.
7. **One fix-round seat stalled with no report.** Recovery: stopped and respawned with a five-call cap. **Prevention:** cap tool calls in the brief.
8. **A planning-phase `source` override changed `declare` scope in fragments.** Recovery: reverted under the CTO ruling. **Prevention:** static block check plus the exact count.

## Tags

category: workflow-patterns
module: tests/scripts/argv-bearer-sweep
