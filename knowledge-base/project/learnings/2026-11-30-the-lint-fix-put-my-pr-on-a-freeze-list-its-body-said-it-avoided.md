---
title: "The lint fix put my PR on a freeze list its body said it avoided"
date: 2026-11-30
category: workflow-issues
tags: [merge-freeze, orphan-suite-lint, naming, pr-body, review]
module: scripts/followthroughs
issue: 12787
pr: 13216
---

# Learning: the lint fix put my PR on a freeze list its body said it avoided

## Problem

PR #13216 (the Inngest version probe) was split from #13153 so it could merge outside the #12931 freeze, and its body
said it touched no file on the freeze lists. The orphan-suite lint then refused the suite: a label with `live` as a
separate word marks a live-corpus scanner and needs a declared classification. The first fix declared an affected-paths
edge in `scripts/lib/test-affected-paths.sh`. `scripts/lib` is on the second step 6 list of the migration runbook, and
#13189 was being held that day for a file in the same directory. The body sentence was now false, and it was still there
when the second review round began.

## Solution

Rename the probe and suite to `inngest-cli-version-12787`. The suite stubs the warehouse read and scans no live corpus, so
`live` was the wrong word by the lint's own convention; without it the derived edges are enough and no `scripts/lib` edit is needed. The orphan lint
passed on the rename.

## Key Insight

**A PR body sentence about which paths the diff touches is true only of the diff it was written for.** Each fix that adds
a file re-opens it: re-run `git diff --name-only <merge-base>` against the list before pushing the fix. When a lint offers
two remedies (declare an exception, or stop matching the class), check first which class the thing really is.

## Session Errors

1. **The lint fix added a frozen path.** Recovery: rename, edge removed. **Prevention:** compare the file list with the
   freeze lists after every fix, not only at the start.
2. **The PR body kept its path claim after the fix.** Recovery: the claim is true again after the rename. **Prevention:**
   re-derive body claims about the diff from a command at each push.
3. **The rename left a header clause naming the block it removed.** Recovery: none yet; the clause and one more comment
   sentence are fixed with #13153. **Prevention:** grep the removed thing's path, not only the old name.
4. **The PR body kept old suite counts.** Recovery: rewritten. **Prevention:** update counts in the push that changes them.
5. **A commit was refused because the same call exported a variable before staging.** Recovery: stage and commit in
   separate calls. **Prevention:** already hook-enforced.
6. **`git rev-parse --short HEAD @{u}` failed.** Recovery: `git ls-remote`. **Prevention:** `--short` takes one revision.
7. **The ShellCheck bound timed out under load.** Recovery: one rerun. **Prevention:** read `/proc/loadavg` first.
8. **A paginated `gh api` read of a long issue hit the 120 s limit.** Recovery: stopped; `gh issue view` answered it.
   **Prevention:** bound the read or run it in the background.

## Tags

category: workflow-issues
module: scripts/followthroughs
