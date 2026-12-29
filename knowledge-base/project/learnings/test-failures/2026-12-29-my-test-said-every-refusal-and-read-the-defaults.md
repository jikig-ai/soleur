---
title: "My test said \"every refusal\" and read only the default texts"
date: 2026-12-29
category: test-failures
module: credential-broker
issue: 14892
tags:
  - test-design
  - completeness-check
  - stacked-branch
  - review-process
---

# Learning: my test said "every refusal" and read only the default texts

## Problem

The agent's prompt got a rule: a message that names the Owner or Soleur comes from Soleur, any other comes from GitHub.
The rule holds only if every refusal text has one of the two names, so I added the test "every refusal names the Owner
or Soleur". It looped over the reasons and asked for the text of each. A reason has more texts, one per subreason, and
the loop passed none. It read 38 of 63 texts and was green.

All 63 texts were right, so nothing was wrong for a user. But two of the refusals that a pull request's own body can
get could have lost both names with the whole file green (measured with two mutants).

Seven of the twelve review seats found it. The complete set, `REFUSALS`, was already in the same `describe`, with a row that
pins its size.

## Solution

Loop over the set that already exists: `for (const t of REFUSALS) expect(t).toMatch(/\bOwner\b|\bSoleur\b/)`. The review
round had ended, so the change is task 4.9.6 of the next pull request on the same texts (#14894).

## Key Insight

A test whose name says "every" is a claim about a set. Before writing a loop, look for the set in the file, and compare
the number of items the loop reads with the set's size. A loop built again from the inputs covers the inputs I thought of.

The same mistake was in the merge of `main` one hour later. The commit message said that `main` had not changed the three
shared files. It had: the pull request below this one had just been squash-merged, and that commit changes them. The merged
files were right, the sentence was not, and nobody could see from it which version had won.

## Session Errors

1. **The test read 38 of 63 texts.** Recovery: recorded as task 4.9.6. **Prevention:** the bullet on "every" in
   `plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md`.
2. **The merge message named a false reason.** Recovery: corrected in the pull request text, because the commit was pushed.
   **Prevention:** run `git diff --stat <old base> origin/main -- <shared files>` and write down what it prints.
3. **A scan receipt said 0 findings while `/tmp` was over its quota; the repeat said 1 (known, harmless).** Whether the quota
   caused the difference was not established. Recovery: repeated with `TMPDIR=/var/tmp`, and the reviewers' brief corrected.
   **Prevention:** after a "disk quota exceeded", repeat every check that wrote to that disk.
4. **Test files and two type checks at once ran out of memory.** Recovery: the full suites went to CI. **Prevention:** one type
   check at a time, and none beside a test run.
5. **A `node_modules` link pointed into a worktree that had been removed.** Recovery: pointed at another worktree with the same
   lockfile. **Prevention:** before a worktree is removed, look for links into it.
6. **Two review seats of round 2 gave no answer.** Recovery: the round was recorded as degraded (6 of 8), and the last panel ran
   both again. **Prevention:** none needed; the record showed the gap.
