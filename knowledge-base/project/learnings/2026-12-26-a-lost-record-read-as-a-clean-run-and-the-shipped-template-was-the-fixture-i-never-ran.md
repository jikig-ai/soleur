---
title: "A lost record read as a clean run, and the shipped template was the fixture I never ran"
date: 2026-12-26
category: test-failures
module: test-harness
tags: [proc-status, sigpipe, flaky-test, guard-contract, placeholder-lint, fixtures, review]
related_issues: [14555, 14550, 14768, 14771]
related_prs: [14764]
---

# Learning: A lost record read as a clean run, and the shipped template was the fixture I never ran

## Problem

Two defects in one PR, in two test tools:

1. Two mutation rows in `bastion-jump-log.test.sh` failed at random. Issue #14555 blamed the timing of the fake `journalctl` and
   asked for a writer that never stops.
2. `lint-guard-contract.py` had to refuse a Guard Contract field that nobody filled in. Three review passes in a row found another
   unfilled form that it accepted.

## Solution

1. The timing was not the cause. The fake wrote down its own signal mask by reading `/proc/$$/status` line by line. The kernel
   rebuilds that file for each `read()`, so a line can be skipped when an earlier line changes length. In runs of 3,000 reads the
   loop lost the line 37, 26 and 42 times; one read into a variable lost none. The check then looked only for a bad record, so a
   missing record passed as clean. The fix reads once and requires exactly two records that say `default`.
2. The lint now judges where a value starts, with one pattern for a `<...>` that closes on the same or a later line, and it does not
   count a matrix row that still holds a `<...>` cell. The fixtures are cut from the shipped template: left unfilled, unfilled with
   prose under it, and unfilled only in the matrix.

## Key Insight

- A check that looks for a bad record must also count the records. Otherwise "nothing was written" and "nothing is wrong" look the
  same.
- When a lint exists to refuse an unfilled template, the first fixture is that template, unfilled, one field at a time. Placeholders
  that I made up (`TBD`, `<x>`) all passed while the template itself, whose placeholder wraps over three lines, went through.
- The `/proc` fact was in the learnings already
  (`test-failures/2026-10-04-a-forced-test-condition-needs-a-negative-control-and-proc-status-is-read-once.md`), and a later stub
  was still written the bad way. A learning alone did not reach the author, so the rule now stands in the test-harness reference
  that `soleur:work` reads.

## Session Errors

1. **The issue's remedy was taken as the starting point.** With an endless writer 2, 3 and 4 of 15 runs were still wrong under load.
   Recovery: the CTO agent ruled for the recorder fix. **Prevention:** measure an issue's remedy before building it (`soleur:work`
   Phase 1 has this rule).
2. **The fix for a wrapped `<...>` joined all lines of the value, so prose below the placeholder let it pass again.** Five of ten
   reviewers found it. Recovery: one pattern on the start of the value. **Prevention:** give every refused form a second row with
   ordinary text after it.
3. **A comment said "every clause of the value check has a row".** Three one-clause mutants stayed green. Recovery: four rows, and a
   narrower sentence. **Prevention:** run one mutant per clause before writing "every".
4. **The figure "37 of 3,000" went into a code comment with no record in the repository.** Recovery: the measurement was repeated and
   recorded in the PR's session state. **Prevention:** record a measurement in the commit that first cites it.
5. **A backtick fence inside a single-quoted `printf` gave a scan finding (SC2016) only after the push.** Recovery: a tilde fence and
   a second push. **Prevention:** run the review scan gate on the changed files before the push.
6. **An advisory check, `lint-bot-statuses`, was red on every push and nobody named it.** The lint read two record lines as steps for
   a person: one quoted the hold of issue #14503, the other said the infra run is skipped. Recovery: ignore markers around the first
   (error 11 came from those) and new wording for the second.
   **Prevention:** a draft has red checks by design, so list the red checks by name after each push and explain each one. For a quoted
   hold, run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` before the first push.
7. **`MIN_CASES` written as arithmetic turned `guard-vacuity-floor.test.sh` red.** Recovery: a literal, with skipped cases counted.
   **Prevention:** run that guard after any change to a floor.
8. **The new worktree was created inside another worktree.** Recovery: `git worktree move`. **Prevention:** run
   `worktree-manager.sh create` from the main checkout.
9. **The seat preflight ran without `--loaded-root`, and a gate's output was cut with `tail`.** Recovery: both ran again in the
   documented form. **Prevention:** send gate output to a file and read the verdict line.
10. **`npx markdownlint-cli2` reported errors that the repository's lint does not.** Recovery: `bash scripts/markdown-lint.sh`.
    **Prevention:** use the repository's wrapper.
11. **The lint markers added for error 6 made the `ci-is-the-gate` line unreadable.** `battery-owed.sh` voids the line when an
    HTML comment marker stands anywhere in `session-state.md`. Recovery: the hold line was reworded and the markers removed.
    **Prevention:** after any edit to that file, run `battery-owed.sh --token-only` and read its reason.
12. **A new test line set a bare `knowledge-base/project/plans/...` path, and `test-affected-kb-consumers.test.sh` charged another suite
    with reading it.** Recovery: the test plan was renamed so that its path contains `fixture`. **Prevention:** run that guard as soon
    as a `*.test.sh` gains such a path, not only before ready.

## Tags

category: test-failures
module: test-harness
