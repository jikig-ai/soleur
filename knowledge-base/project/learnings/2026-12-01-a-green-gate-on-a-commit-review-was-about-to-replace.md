---
title: "A green gate on a commit review was about to replace"
date: 2026-12-01
category: workflow-issues
tags: [affected-gate, review, ship, soak-gate, arm-check, shrink-only-list, merge-freeze]
module: ship
issue: 13199
pr: 13254
---

# Learning: a green gate on a commit review was about to replace

## Problem

PR #13254 (merged as 183527b0b1) changed one ADR file plus its archived plan and spec records (#13199 P0). Seven small
process errors cost re-runs on a diff that held no code. Errors 1 to 5 are in that run's session note (the archived
`session-state.md`, "Compound note"). Errors 6 and 7 are not in that note: the operator's request that started the
next session named them, as two errors from that PR's ship phase. Ruling row F let that PR change only the ADR and its records. Carrying
this record and the two skill-reference edits in P1 was this session's choice, ruled as row D and E of P1's
`decision-challenges.md`.

## Solution

Two errors had an instruction that could prevent them, and each is now in the file that owns it: the quoted record
sentence in `ship/references/decision-challenges-render.md`, the shape of the arm call in
`review/references/review-evidence-comment.md`. The other five have their prevention below.

## Key Insight

**A check is evidence about the bytes it read.** The long gate was green on a commit the review then replaced, the
deletion count was zero because its pattern could not match a deleted list item, and the process listing matched itself.
Each result was true, and each was about something other than the question asked.

## Planning insight for P1

The guard could have been a shell suite. A shell suite that walks the tree must be classified in a file under
`scripts/lib`, which is on the #12931 step 6 list, so the obvious home would have put the PR on the freeze list it
promised to avoid. A `plugins/soleur/test/*.test.ts` file is picked up by the required, unfiltered `test-bun` job with no
registration edit. Evaluate every workflow path filter against the planned paths before choosing a test's location.

A merge-base comparison was the first design for "shrink-only" and was wrong: the rollback the ruling prescribes adds
lines back, so a required check would go red on the recovery. A frozen named baseline allows the rollback and still
refuses a thirteenth name.

## Session Errors

1. **A gate ran on a commit that review was about to replace.** Recovery: re-run on the post-review head. **Prevention:**
   run the long gate once, after review fixes are committed; before that run only the suites that cover the diff.
2. **A deletion count could not see deleted list items.** `grep -c '^-[^-]'` skips a removed line that itself starts with
   a dash. Recovery: count again. **Prevention:** use `git diff --numstat`.
3. **A remote rejection printed `(failed)` and a plain retry cleared it.** Recovery: one retry. **Prevention:** read
   the rejection first; when it names no cause beyond `(failed)`, retry once unchanged, and treat a second identical
   rejection as a finding.
4. **The pencil suite timed out (three tests) at load 20 or more** (the count and load are from the session note).
   Recovery: re-run alone. **Prevention:** read `/proc/loadavg` before treating a timeout as a regression. #12853
   tracks a single-test local hang in the same suite.
5. **A `ps` filter matched its own command line.** Recovery: the hook denied it. **Prevention:** resolve a pid through
   `/proc/<pid>/cwd`; the hook already enforces this.
6. **A record quoted an ADR's status sentence and the enrollment gate fired.** Recovery: paraphrase. **Prevention:** the
   bullet in `decision-challenges-render.md`.
7. **The arm call was refused twice: once for a leading `cd`, then for text after the operand of the lock block's
   first `gh pr merge` line.** The hook's refusal blames the `cd`'s operand, but the cause is the check's own `$(…)`:
   any `)` between a `cd` and the merge is refused, so every `cd` before the check is refused, a literal absolute path
   included. Recovery: drop both. **Prevention:** the
   paragraphs around the fence in `review-evidence-comment.md`.

## Tags

category: workflow-issues
module: ship
