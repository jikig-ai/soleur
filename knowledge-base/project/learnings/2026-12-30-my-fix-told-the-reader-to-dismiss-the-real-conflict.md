---
title: "My fix told the reader to dismiss the real conflict"
date: 2026-12-30
category: logic-errors
module: plugins/soleur/scripts/queue-ahead-conflicts.sh
pr: "#14958"
issue: "#14976"
tags: [merge-queue, git-merge-tree, review, shallow-clone]
---

# Learning: my fix told the reader to dismiss the real conflict

## Problem

`queue-ahead-conflicts.sh` trial-merges a PR with the PRs ahead of it in the merge queue. A reviewer found a false
alert: when the PR ahead conflicts with `main` itself, the script blamed this PR. The reviewer proposed two
fixes and marked both as not tried: a text rule (compare the reported files with the PR's own files, and ignore a line
that names none of them) and a check against `main` in the script.

I landed the text rule, with `unknown` instead of "ignore". In the next review round seven of eleven seats found, independently, that it was wrong:
`git merge-tree --name-only` prints the path **after** the merge. When the PR ahead renames a file, the report carries
the new name and the PR's own list the old one, so a real conflict was dismissed. `files=-` (a split directory) and
`x~<sha>` (file against directory) failed in the same way.

## Solution

Ask git instead of comparing names. After a hit, the script trial-merges the entry with the base branch. Only a readable
conflict there makes the line `blocked`; a clean or unreadable result leaves it a `conflict`. The text rule is gone, and
the fix for a real conflict can now read as ready while an unrelated blocked entry is queued.

`blocked` has a limit of its own: if another PR merges first and clears the entry's conflict with `main`, the blocked
entry can still merge, and this PR then conflicts with it. That rare order is not caught; #14976 tracks it.

## Key Insight

1. **A rule that lets a reader dismiss a tool's positive result is a new way to miss the defect.** Before landing one,
   build a case in which the positive is real and the rule applies. One rename would have shown it.
2. **A fix proposed by the reviewer who found the defect is as unproven as one's own.** The reviewer had said that
   it was not tried, and I did not build the opposite case before landing it.
3. **In a shallow clone, `clean` and `conflict` are both unproven.** git can pick a wrong merge base, and then neither
   answer counts. With one visible base, no cut may lie between it and the heads; with several, the history must be complete.
4. **A random comparison needs a control that fails.** The first one also passed a script without the shallow check. The
   in-memory model that replaced it found 8,409 wrong answers in the previous rule and none in the new one.

## Session Errors

1. **A fix introduced a false dismissal** (above). Recovery: the decision moved into the script. **Prevention:** run every
   "treat this as not a hit" rule against a real hit before landing it (proposal below).
2. **A fix that shortened a text dropped the sentence that a standing hold still blocks arming.** Recovery: restored.
   **Prevention:** after a shortening fix, list the removed sentences and name the place where each rule lives now.
3. **The first random comparison could not fail.** Recovery: replaced by a model that fails on the old rule.
   **Prevention:** run a comparison once against a version known to be wrong.
4. **The commit hook blocked calls whose text looked like a commit or a merge** (a brief in a heredoc, a PR comment while
   commits were unpushed). Recovery: Write tool, and push first. **Prevention:** existing hook messages cover it.
5. **The Skill tool loaded an older installed copy than the worktree.** Recovery: the worktree text was followed.
   **Prevention:** compare the loaded root with the worktree at the start of a phase.
6. **A wrong path for one guard suite, and two seats that ran more than their brief allowed.** Recovery: `git ls-files`;
   no effect on the result. **Prevention:** one-off.

## Proposed routing (not applied, waits for the operator)

`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`, one bullet: "A fix that tells the reader when to
dismiss a tool's positive result, or that shortens an instruction, is tested against the opposite case first: a real
positive that the rule must keep, and a list of the removed sentences with the place where each rule lives now."
