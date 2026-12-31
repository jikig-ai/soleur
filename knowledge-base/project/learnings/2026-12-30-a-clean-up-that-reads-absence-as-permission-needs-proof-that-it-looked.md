---
title: A clean-up that reads absence as permission needs proof that it looked
date: 2026-12-30
category: logic-errors
module: apps/web-platform/infra
tags: [deploy, data-loss, silent-failure, exit-code, pipefail, dash, mutation-test, review-rounds]
issue: 14806
pr: 14944
---

# Learning: a clean-up that reads absence as permission needs proof that it looked

## Problem

A deploy step marks every workspace copy that must stay, and the clean-up then deletes the copies without a mark. So "no mark" means "may go". Every command
that failed in silence before that point (`ls`, `find`, `stat`, `sort`, a shell pattern that matched nothing) produced the same thing: no mark.

The full panel and three escalated panels each found further members of this one class. After each round I fixed the reads that were named. The next round named others:
a list whose exit code was not read, a pipe where only the last status counted, a missing file that could not be told from an unreadable one, a pattern that
stayed as text.

## Solution

Two changes ended the series, and neither is one more check on one more read:

- **A second look by another way.** Before the step prints the word that allows deleting, `find` lists all copies again, and the list is compared with the copies
  that were decided. A missing copy or a failed list deletes nothing. It holds for reads that nobody has thought of.
- **Four answers in place of two.** One function (`state`) says ok, none, bad or lost. "Lost" (could not find out) is never treated as "none".

Everything else follows: a failed look gives no permission, no counts and no "protected" in the log.

## Key Insight

If the absence of a result allows something irreversible, count what was decided against an independent list before you allow it. Fixing reads one at a time
only finds the ones that somebody has named. Two rounds with the same kind of finding are the sign to change the design; I needed a third.

The same holds for the counts that lead to a decision: `report` printed numbers although a folder had not been read, and those numbers were to decide on `true`.

## Session Errors

1. **The same class of finding came back in three panels.** Recovery: the second list (CTO ruling C32). **Prevention:** at the second finding of one class, look for
   the property that covers the class, and write one mutant for "a read that nobody checks".
2. **A new line in `ci-deploy.sh` broke a mutant of another suite.** `ci-deploy-flush.test.sh` replaces a text that must occur once; my line contained it as well. CI was
   red on the head that the third panel read, and I had looked at CI while that leg was still running. Recovery: the mutant names its line exactly. **Prevention:** the bullet
   routed to `work-test-harness-sharp-edges.md`: run every suite that names the changed script, and read the finished CI legs before a panel starts.
3. **A test stub called itself for ever.** The stub for `rm` ended in `exec "$(command -v rm)"`. In an agent session that is a wrapper which runs the next `rm` on
   `PATH`, and that was the stub. 100 cases failed, with the old script too. Recovery: the stub sets the suite's own base `PATH` and calls `rm` by name.
   `git-data-bootstrap-store-verify.test.sh` and `ci-demand-census.test.sh` look up `rm` in the same way; whether they can loop was not checked.
   **Prevention:** same bullet. When the old and the new code fail alike, suspect the test first.
4. **The shard generator dropped 15 suites of main during the merge.** It read the registrations of the state before the merge commit. Recovery: both sides kept by hand,
   and the generator run again after the commit (0 moved, 0 new). **Prevention:** covered by the rule in `soleur:work` to regenerate a baseline only after the merge commit.
5. **The fast half of the suite and the scan gate gave no result at high load.** Recovery: the full suite in the background, and the gate again at a load under 16. **Prevention:** none;
   the gate refuses on purpose. A time limit that ends a run is no result.
6. **An edit of the PR text cancelled a running workflow, which showed as a failed check.** Recovery: read the run's conclusion (`cancelled`). **Prevention:** edit the PR text before the push.
7. **`apt-get` hung in one CI leg until the job limit, and a clean-up in the shared dev database failed in another.** Recovery: only the failed jobs run again; both passed.
   **Prevention:** one-off; neither touches this diff.
8. **The evidence comment was refused while commits were not pushed.** Recovery: push first. **Prevention:** already hook-enforced.
9. **A corrected sentence stayed in one comment (`git-data-markers.ts`).** Recovery: filed in task 1b.17 by the verification seat. **Prevention:** search for the subject
   ("marker or not"), in code comments of the app as well.
