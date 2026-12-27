---
title: The advice in an error text is code, and mine could delete the last copy
date: 2026-12-26
category: logic-errors
module: approval
issue: 14597
pr: 14725
tags: [error-messages, git, agent-instructions, review, testing]
---

# Learning: the advice in an error text is code, and mine could delete the last copy

## Problem

An approved push is refused with `object_closure_incomplete` when the workspace repository misses an object. The refusal text tells the agent what to do next, and the agent carries it out word for word. That one text needed a fix in five review rounds:

1. "Commit the files again" could undo what others had changed on the newer base.
2. The commit came before the fetch, and git may refuse a commit while an object is missing.
3. It named the base branch, so a branch that was already on GitHub was rewritten and the next push was rejected.
4. It moved the commits with `git rebase --autostash`. When GitHub never had the missing content, the rebase checked out the other branch, deleted the intact file, and then failed. `--abort` failed too. The only copy of the work was gone (P1, reproduced on real git).

Every version had green tests on real git. In all of them GitHub had the missing object, which is the premise of the advice. No test asked what happens when the premise is false.

## Solution

The text now names two commands that change nothing in the work tree: `git fetch --refetch --no-filter origin <branch>`, then `git fsck --no-dangling`. When both succeed, the approved commit is complete again and is pushed unchanged. There was never a need to move a commit: the text repaired the history when only the object store was damaged. When one fails, it says not to commit, switch, rebase or reset, and to contact support.

Tests: the text is compared whole, as a literal with `toBe`; `toMatch` with a string is a substring match and let extra advice pass. Six tests on real git run the two commands, two of them with content that GitHub never had.

## Key Insight

Advice that an agent executes is code with the user's data as its input.

- **Repair the thing that is broken, not the thing next to it.** Each round improved how the commits were moved. The right question was whether they had to move.
- **Write one test in which the premise of the advice is false.** Here: the remote does not have the content either.
- **Prefer advice that only reads and adds.** A step that checks out, resets, rebases or deletes needs a check before it that proves the work exists elsewhere.
- **When the same text comes back in a third review round, stop editing it and derive it again** from what the failure means.

## Session Errors

1. **Advice in the refusal text was wrong in four versions** — Recovery: the text no longer changes the workspace. — Prevention: the bullet in `plan-sharp-edges.md` that this learning adds.
2. **The sweep after the last text change covered code, tests and the plan, and missed a sentence in ADR-309 (e)** — Recovery: found by a grep over the records before the evidence comment. — Prevention: grep the subject over the whole repository, records included (already a rule in `soleur:compound` Phase 0.5).
3. **The run started from the belief that the approval-queue flag is off in production; the repository records it as on** (forwarded) — Recovery: corrected in the plan, and the merge stop stays. — Prevention: read the dated addenda of the ADR that owns the flag before writing a premise.
4. **The memory measurement timed out in the product image** (forwarded) — Recovery: moved to Phase 0 of the plan and measured there. — Prevention: one-off.
5. **`deepen-plan` ran a chosen set of agents, without a separate performance or data review** (forwarded) — Recovery: both lenses ran in the review panel. — Prevention: disclose the reduced set, as done.
6. **A missing `rmSync` import and a wrong parameter order in a test table** — Recovery: `tsc` and the suite turned red, fixed at once. — Prevention: one-off.
7. **A script name typed from memory (`lint-legal-registers.py`) does not exist** — Recovery: `lint-legal-registers.sh`. — Prevention: one-off; list the directory first.
8. **Two refused `gh issue create` calls for small leftovers** — Recovery: added to the open issue for the same area (#14751). — Prevention: the hook already refuses; look for an open issue of the same area first.
9. **`cleanup-merged` removed a merged worktree that this session had not created** — Recovery: none needed, the branch was merged; disclosed to the operator. — Prevention: known behaviour of the session-start step.
10. **The required heavy suites never ran while the PR was a draft, so "CI is green" was not yet a claim that could be made** — Recovery: said so in every status. — Prevention: name the draft run as light when reporting it.

## Tags

category: logic-errors
module: approval
