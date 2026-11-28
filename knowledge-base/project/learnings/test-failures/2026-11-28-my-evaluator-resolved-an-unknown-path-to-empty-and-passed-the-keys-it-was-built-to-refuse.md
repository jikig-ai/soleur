---
title: "An evaluator that resolves an unknown path to empty passes the keys it was built to refuse"
date: 2026-11-28
category: test-failures
module: cla-evidence
issue: 13115
pr: 13136
tags: [guard, concurrency, github-actions, evaluator, review]
---

# Learning: an evaluator that resolves an unknown path to empty passes the keys it was built to refuse

## Problem

`.github/workflows/cla-evidence.yml` put head runs and comment runs of one PR in one concurrency group. GitHub keeps one running and one pending run per group, so a comment cancelled the head's pending required check even with `cancel-in-progress: false`. The fix is one expression; the guard resolves that expression for concrete events and compares the results.

The guard shipped to review with 14 mutants, all red. Five of eight seats then found the same hole: an operand the fixtures did not model resolved to the empty string, "as on GitHub". GitHub fills those paths in. `github.head_ref || head.sha || 'comment'` passed, and two heads of one PR would have collided.

## Solution

- A closed operand set. Anything outside it throws, and the throw is a violation. Every operand is read, so an unmodelled one throws even behind a truthy one.
- Both event fixtures state every modelled path. The type forces it, so adding an operand needs a value in both.
- The mapping may hold only `group` and `cancel-in-progress` (`queue: max` passed before), and any job-level `concurrency` is a violation. Refusing the shape is shorter than judging it and removed four untested branches.
- What the guard does not cover is listed in its header.

## Key Insight

A partial model of a vendor's evaluator must throw outside its domain. Empty is an answer, and here it was the answer that made distinct groups look distinct. The battery could not see it: every mutant used operands the author had modelled. The quick test for such a guard is to swap in an operand the author did not think of.

## Session Errors

1. **Review seats were spawned in the same batch that wrote their shared brief, and a hook denied the write.** Recovery: the brief was written by another tool and every seat was told to re-read it; two seats had already acted without its rules. **Prevention:** write the brief in an earlier call and confirm it exists before spawning (bullet added to `review/SKILL.md`).
2. **A pushed spec row described a pre-existing exposure on a public repository before it was assessed.** Recovery: the CTO agent moved it to a private draft advisory and the row became a pointer; the earlier commit stays readable. **Prevention:** record such a row as a pointer from the start (line added to `technical-ruling-delegation.md`).
3. **The local affected gate spent its whole 900 s budget queued behind a sibling run (rc=6) and ran nothing.** Recovery: CI is authoritative, stated in the PR. **Prevention:** tracked by #12013 and #11679.
4. **A heredoc that quoted a forbidden process-match command was denied.** Recovery: the Write tool. **Prevention:** already hook-enforced.
5. **The first mutation battery ran on a red control** because the sandbox was not a git repository. Recovery: `git init` and `git add` in the sandbox. **Prevention:** already in the review skill.
6. **`tsc` ran out of memory, one ruling row had the wrong shape, and `skip-worktree` blocked the main checkout advance.** Recovery: larger heap; reworded; flag lifted and restored. **Prevention:** one-off.

## Tags

category: test-failures
module: cla-evidence
