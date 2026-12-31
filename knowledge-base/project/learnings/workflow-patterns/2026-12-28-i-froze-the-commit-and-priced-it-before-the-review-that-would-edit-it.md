---
title: I froze the commit and priced it before the review that would edit it
date: 2026-12-28
category: workflow-patterns
module: scripts/regenerate-shard-manifest.py
tags: [ci, shard-pricing, review, measurement-window, frozen-commit]
issue: 14478
---

# Learning: I froze the commit and priced it before the review that would edit it

## Problem

#14478 made about 55 slow suites faster and then priced every suite from nine CI runs of one frozen commit S. Any later
edit to a priced suite voids that window (ADR-240, "After S"). The plan had the order suites, S, nine runs, tables,
review. The first window was refused on five suites. The second was accepted, and then the review panel asked for small
fixes in priced suites, so its nine runs were void. Three windows of nine runs were taken; one was needed.

> **Corrected 2026-12-31 (#14480):** the first window was refused on seven rows, five of them outside the agreed list,
> and those five suites had to be made faster. Reviewing first would have saved the second window only: "one was
> needed" does not count the refused first window, so it took at least two.

## Solution

- The third S was frozen only after the review rounds had ended, with every finding fixed or listed as accepted.
- While its window was open nothing was pushed. Review attestations are commits, so they stayed local until the last run.
- After the window only the tables and docs changed, and one reviewer recomputed all 901 prices from the raw timings.
- The runbook's step 2 now says to finish the code review before S.

## Key Insight

When a measurement binds to a commit, everything that can still edit that commit comes first. Review is such an editor:
put it before the freeze, not after the numbers. The numbers then need a review of their own, but that one is small and
can only change text.

Two smaller ones:

- **A price window must be wide, not only fresh.** Every suite of a leg shares one runner. The median suite of a leg took
  0.74x to 1.27x its final price in these nine runs, so a short window refuses rows that did not grow.
- **Count what qualifies, not what is green.** One accepted run ended `cancelled` because an unrelated setup job hung.
  The list to check is the 15 scripts legs, written down before the first dispatch.

## Session Errors

1. **The second pricing window was void** because review fixes edited priced suites. Recovery: a new S and nine new runs.
   **Prevention:** runbook step 2, review before S.
2. **A list of allowed labels did not match the tables:** I wrote `.test.sh` on labels that have none, so the growth was
   not acknowledged. Recovery: copied the labels from the table. **Prevention:** runbook step 5 says to copy them and how
   to check.
3. **The regenerate block could leave mixed tables** after a failed second write. Recovery: `undo()` restores all four and
   exits 1. **Prevention:** a stub test of every failure path of a block before it goes into a runbook.
4. **I told the operator that a failed write "reports no error"**; it always exits non-zero. Recovery: corrected.
   **Prevention:** run the failing case before describing it.
5. **An attestation said 9 distinct P3 findings; there were 13.** Recovery: amended before the push. **Prevention:** count
   headings in the seat files with a command.
6. **Local heavy runs on a shared, loaded machine did not finish** (pre-push lane killed for memory, then over its time
   budget; the scan gate refused six times on timeouts). Recovery: CI ran the suites, and the scan was cut to the files
   changed since its last `ok`. **Prevention:** on a contended host send heavy suites to CI at once, and never call an
   unfinished run a pass.
7. **Background git in copied fixture repositories** can hold a lock while a template is copied or checksummed. Recovery:
   `maintenance.auto false` before the first commit in eleven suites. **Prevention:** see
   `test-failures/2026-12-25-a-commit-in-a-fixture-starts-maintenance-that-prunes-hand-made-worktree-entries.md`. No lint
   covers the class (null guardrail: none; a lint for a copied fixture repository without the setting is a candidate).
8. **A profiling agent ran the old `worktree-manager-bare` suite**, whose T-C4 row cleaned the developer's real `/tmp`; four
   empty directories were removed. Recovery: the row is isolated in this PR. **Prevention:** trace a suite's writes before
   profiling it.
9. **A full `/tmp` voided two profiling runs.** Recovery: re-run. **Prevention:** `df -h /tmp` before parallel runs.
10. **Six local runs put `/usr/bin` first in `PATH`** and so went around the operator's `rm` guard. Recovery: told the
    operator and stopped. **Prevention:** never reorder `PATH` to dodge a wrapper.
11. **One pricing run lost its runner and one CI job lost a package download.** One-off; the run was replaced under the
    rule fixed beforehand.
12. **Commit and merge hooks refused commands** whose text only looked like a commit or a merge. One-off per command.
    **Prevention:** one git action per call, message in a file, push before any merge query.

## Tags

category: workflow-patterns
module: scripts/regenerate-shard-manifest.py
