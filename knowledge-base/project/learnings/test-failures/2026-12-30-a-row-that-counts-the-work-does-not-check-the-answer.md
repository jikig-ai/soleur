---
title: "A row that counts the work does not check the answer"
date: 2026-12-30
category: test-failures
module: apps/web-platform/infra/run-registered-suites
problem_type: test_failure
component: testing_framework
severity: medium
tags: [mutation-testing, git-index, orphan-scan, performance, shell]
issue: 13060
pr: 15022
---

# Learning: a row that counts the work does not check the answer

## Problem

`report_orphans()` started one git process for every infra suite. The fix looks the suites up in the HEAD listing that
the runner already holds. The new row T5e proved the saving: 2 and 40 candidates start the same number of git
processes. It threw the report itself away. Four wrong lookups passed every row: a table filled from the wrong list, a
basename as the key, only the first name printed, and a fixed count of 1.

The repair had its own defect. T5e took its list of committed suites from `git ls-files` (the index), while the runner
reads HEAD. A staged suite could turn the row red on a correct runner. Three review seats found it independently.

## Solution

- T5e also requires exit 0, the right total and one line per uncommitted suite, and takes its list from `git ls-tree HEAD`.
- T5d goes through a `find` stand-in, so the `find` branch is covered without a file in the live
  directory. The stand-in ignores its arguments, so a wrong path or name pattern in the scan would still pass. Its list holds
  one committed suite in three spellings, a privileged one, a dedicated one, and an uncommitted file that exists on disk.
- Every plan row of the mutant table was run. 14 broken runners each turn a row red.

## Key Insight

A speed-up has two claims: the work is less, and the answer is the same. A row for the first claim passes on a fast
wrong answer, so give the second claim its own assertion in the same run. Take the expected values from the source that
the code under test reads: the index and HEAD agree in CI and differ on a developer's machine.

## Session Errors

1. **T5e checked the process count and not the report.** Recovery: count, names and exit code are now checked.
   **Prevention:** for each row of a performance change, name one wrong answer that is just as fast and run it.
2. **The repaired T5e read the index while the runner reads HEAD.** Recovery: `git ls-tree HEAD`. **Prevention:** derive
   a fixture from the same source as the code under test.
3. **The plan promised "seconds" before CI showed any.** The suite took 129 s after, and 122 and 143 s before. Recovery:
   the acceptance criterion now claims only what the CI times show. **Prevention:** state the spread of the before-runs
   next to an estimate; a gain smaller than the spread is not a promise.
4. **A commit shared one Bash call with a pipe into `bash -s`, and the commit hook refused it.** Recovery: the commit ran
   alone. **Prevention:** a commit is its own call.
5. **The unpushed-commits hook refused calls that hold no merge** (one of the lead's and six of review seats).
   Recovery: the text moved into script files. **Prevention:** already tracked in #14127.
6. **The affected battery started on an overloaded machine although CI was the agreed gate.** Recovery: stopped, and
   Infra Validation on the final head is the substitute. **Prevention:** read the load before the wrapper starts.

## Tags

category: test-failures
module: apps/web-platform/infra/run-registered-suites
