---
title: A sentence that restates a condition list contradicts it, so derive it by number
date: 2026-12-01
category: workflow-issues
module: runbooks, review
tags: [runbook, review, fix-round, drift, gate]
pr: 13223
issue: 13166
---

# Learning: a sentence that restates a condition list contradicts it

## Problem

PR #13223 rewrote "Re-running" in `apply-web-platform-infra-red-run.md` as six numbered conditions. A later sentence listed, in its own words, the states that mean "wait": a drift run that failed, posted no comment, or only opened an issue. Two of those three were states the conditions accept (a run red only at its last step with a whole plan comment, and a zero-drift run that never posts). The verification pass found it, and a fix after that pass costs a full review panel.

The same shape recurred in the panel: rows outside the section named an apply of their own (a deliberate-cancel revert, a `vector-redeliver` dispatch, a refused workflow file), and the section said it was the only exit.

## Solution

- Replace the list with a reference: "While 2, 3 or 4 does not hold, say which and start over."
- One constraint above the table ("a dispatch a row names needs its own typed go") instead of a clause per row.
- Where a set of workflows mattered, a property ("starts no apply, by its paths or its token") instead of an enumeration of files.

## Key Insight

In a fail-closed text, the conditions are the only definition. Every other sentence should point at a condition by number. Restating them, or listing the states that fail them, creates a second definition that drifts in the same PR. Before closing a fix round, read every row outside the section for an act of its own.

## Session Errors

1. **The wait sentence contradicted conditions 3 and 4.** Recovery: CTO ruling, one-line rewrite, nine-seat escalation panel. **Prevention:** derive by number (bullet in `plan-sharp-edges.md`).
2. **A lint (`lint-infra-no-human-steps`) was red on three pushed heads unread.** The draft's red `test` aggregate hid it. Recovery: reworded one clause. **Prevention:** after each review push, list every red check by name and compare it with main; run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` after a runbook edit.
3. **A mutation run with a red baseline.** The sandbox leaves out `knowledge-base`, so every mutant "went red". Recovery: copied the two files the suite reads, required baseline 0 before and after. **Prevention:** print the baseline exit code first and discard the run when it is not 0.
4. **The affected gate refused (rc=4, `apps/web-platform/node_modules` missing), then hit its time budget with one red** (`rename-guard` TS-13e, rc 141, a broken pipe under load). Recovery: `npm ci`, then the red suite alone, 3 of 3 green. **Prevention:** install the app's dependencies before the first gate run in a fresh worktree; for `failed-before-budget`, rerun each non-zero suite alone as the contract says.
5. **The secret scan returned INCOMPLETE five times on a box at load 90 to 120.** Its `gitleaks version` probe has a fixed 60 s cap that `SOLEUR_PREPUSH_SCAN_TIMEOUT` does not raise. Recovery: read the binary into the page cache first. **Prevention:** stop own test runs before the scan; never push on INCOMPLETE.
6. **The session scratchpad was empty after a restart.** Recovery: every ruling was already in `decision-challenges.md`. **Prevention:** copy a ruling into the spec directory in the same turn it arrives.
7. **A `--no-verify` WIP commit earlier in the branch.** Recovery: amended with hooks run. **Prevention:** `LEFTHOOK_EXCLUDE=<hook>` for one slow hook, never `--no-verify`.

## Related

- [A gate that lists each way state can move drew a sibling every round](2026-11-29-a-gate-that-lists-each-way-state-can-move-drew-a-sibling-every-round.md)
