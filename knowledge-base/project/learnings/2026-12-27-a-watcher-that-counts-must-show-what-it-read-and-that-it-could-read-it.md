---
title: "A watcher that counts must show what it read, and that it could read it"
date: 2026-12-27
category: security-issues
module: egress-injector-watch
tags: [grype, advisories, cve-scan, jq, fail-open, watchers, review-guards]
related_issues: [14436, 13946, 11637]
related_prs: [14769]
---

# Learning: A watcher that counts must show what it read, and that it could read it

## Problem

The daily check on our pinned egress injector could never read `ok`. It counted every advisory ever published for the
project, whatever version fixed it, so moving to a newer version would not have brought the count to 0. The task was to
move the version. The newest release had not been scanned; when it was, it still had fixable critical and high findings,
so no release met the bar and the move was held.

## Solution

- An advisory is closed only when every entry names one plain `X.Y.Z` fix version, our pin is at or above it, and every
  range bound can be read and sits below that version (a strict `<` bound may equal it). Everything else is open.
- The scan report must name its operating system. Without a name Grype leaves out that system's advisories and the counts
  come out too low, with exit 0. The check now stops with `status=distro_unknown`.
- Every row must land in exactly one severity and one origin, and the total is taken straight from the report. A row that
  fits nowhere, or a sum that does not match, fails the check.
- The summary prints the published count beside the open count, so "0 open of 2" and "0 of 0" look different.

## Key Insight

A zero has three meanings: nothing is wrong, nothing was read, or something was left out. A count alone cannot tell them
apart. Print the size of what was read beside the result, and refuse input that the tool could not fully judge.

The same applies to rows that are *taken out* before counting. Each exclusion is a way to hide a finding, so it needs its
own strict rule. Here "withdrawn" first accepted any value, then any text that starts like a date.

## Session Errors

1. **The brief named a target release that had not been scanned.** Recovery: the plan phase scanned it, and the CTO agent
   ruled to hold the move. **Prevention:** when a task is "move to a version that clears X", measure X on the candidate
   before planning the move.
2. **A report with no operating system name read as clean** in the first implementation. Recovery: found by review, fixed
   with `distro_unknown` and three cases. **Prevention:** for each scanner, add one test with a valid report that says it
   could not identify its subject.
3. **Eleven test gaps in the first suite (seven rated P2)**, although it caught all 38 of its first mutations. Recovery: 277
   assertions and 71 mutations. **Prevention:** include mutations that add an output field, add an extra call, or put a
   filter in front of the counter, not only ones that edit the rule.
4. **A reviewer's suggested pattern was used without testing its edge.** It checks only the start of the date. Recovery:
   recorded as an accepted limit. **Prevention:** test a suggested pattern with one value that has a valid start and a
   wrong end.
5. **Seven ledger rows were missing** after the first review round, and one claimed a fix that covered half the problem.
   Recovery: rows added and corrected. **Prevention:** build the ledger from the seats' files, one row for each finding.
6. **A command left the shell in the main checkout** after a `cd` to the scratch folder. Recovery: nothing was changed
   there. **Prevention:** start every command with `cd` to the worktree, and use a subshell for other folders.
7. **The token sweep hit a 500 s limit** on the shared host during QA. Recovery: run again with a longer limit.
   **Prevention:** run that sweep in the background with at least 20 minutes.

## Workflow proposals (not applied)

- Plan skill: item 1 as a sharp edge.
- Review skill: item 5 as a line in the fix-round steps.

## Tags

category: security-issues
module: egress-injector-watch
