---
title: A plan that quotes the final texts is stale after every review round
date: 2026-12-25
category: workflow-patterns
module: approval
issue: 14595
pr: 14681
tags: [plan, review, mutation-testing, approval]
---

# Learning: a plan that quotes the final texts is stale after every review round

## Problem

The plan for issue 14595 held tables with every text the agent reads, every report field and every reason code, word for
word. The code review improved the texts twice. Each time the constants changed and the plan did not. The one-seat
verification pass then found ten old quotes in the plan. They were corrected, and the panel after it found five more. No
finding of either pass had an effect at run time, but a fix after the verification pass calls for a new panel, so old quotes
were the most expensive findings of the run.

## Solution

The fifteen quotes that the two passes found were corrected or replaced by a pointer to the constant that holds the text. An
acceptance criterion asked that the ADR match the shipped texts, so those could not wait for a later PR. Two more were found after
the last pass, the "different" and "not confirmed" results under the pointer to `NOTE`. They had no effect at run time and were
replaced in the PR for #14597.

## Key Insight

A plan owns the decision ("a refusal that a repeat would meet again must not suggest a repeat"). The code owns the wording.
Quote a text in the plan only until the constant exists, then point to the constant. The same holds for closed lists of
codes: name the type, do not copy its members.

A mutant that restates a call has the same weakness. Row `G1-WR14` moves the start request before the second read by
writing the whole call again. A later fix made the workspace a part of that call and the tests began to check it. The mutant
then failed two thirds of the file for a reason that was not its own, and the judge rightly refused a verdict. After a fix
widens a call, search the mutation rows for that call.

## Session Errors

1. **Tracked files were edited while the mutation run was going, so nine rows had no result.** Recovery: a rerun on the
   committed tree. **Prevention:** commit first, then start the run, and prepare further edits outside the tree.
2. **One mutation row had no readable verdict after a fix added an argument to the call it restates.** Recovery: the row got
   the same argument, then it was killed for its own reason. **Prevention:** after widening a call, search the mutation script
   for its name.
3. **The plan kept old quotes after two review rounds.** Recovery: correction and pointers. **Prevention:** the new bullet in
   `plan-sharp-edges.md`.
4. **A parameter that became required broke 21 test calls.** Recovery: the calls got a live signal. **Prevention:** run the type
   check directly after changing a signature.
5. **Hooks refused commands whose text held the word for a git commit, and a process search by full command line.** Recovery:
   scripts written with the Write tool, the commit in its own call. **Prevention:** already enforced by the hooks.
6. **Two review seats made their first read without the required prefix.** Recovery: disclosed, the calls were read-only.
   **Prevention:** the brief gives the prefix as the first step, and the guard check runs before each panel.
7. **"fail" in the PR check list was a cancelled duplicate run.** Recovery: the conclusion of the check run was read.
   **Prevention:** read the conclusion field, not the summary word.
8. **A reviewer took "session-scoped" in a comment for "per conversation" and disputed a ruling.** Recovery: the call path shows a
   new limiter for each user message. **Prevention:** the refusal and the tool description now both say "turn".

## Tags

category: workflow-patterns
module: approval
