---
title: The fix was on main and my session ran the copy from before it
date: 2026-11-30
category: workflow-issues
module: ship
tags: [plugin-root, phase-7-poll, merge-queue, post-merge-runs, workflow_run, cross-session]
related:
  - workflow-patterns/2026-11-29-a-wait-loop-must-read-the-verdict-the-failure-scan-already-has.md
  - workflow-patterns/2026-11-09-a-merge-commit-may-never-carry-a-push-run-check-merge-group.md
  - 2026-02-24-pull-latest-main-after-cleanup-merged.md
  - 2026-07-16-a-drift-guard-can-recreate-its-own-bug-and-a-forced-replace-from-a-stale-pin-ships-nothing.md
---

# Learning: the fix was on main and my session ran the copy from before it

Three errors around the merge of PR 13205 (a docs-only ledger change), all UTC, 2026-11-30.

## Problem

1. **The merge poll's branch sync cancelled a healthy CI run.** At 13:56:46 the ship Phase 7 poll counted six idle queue
   ticks and synced the branch. The ready run 46431863890 (created 13:46:47) was cancelled at 13:57:19. The red `test` row
   it read belonged to run 46430575353, which the ready event had cancelled at 13:47. This is #13165. At 13:47:35 the session
   had extracted the poll from the main checkout's plugin copy, whose HEAD was `1dda5c4301` (2026-11-29T16:36:16Z). That copy
   does not contain the fix, PR 13167, merged at 00:17:29, 13.5 hours before the extraction.
2. **A hand-written watch said every run was finished while two were not.** At 14:30:50 it printed
   `ALL PUSH RUNS COMPLETED` above its own listing, in which CI and Tenant integration were `in_progress`. The test was
   `if ! printf '%s\n' "$p" | grep -qv '^completed'`. Cause not established: replays in plain bash and behind the grep
   wrapper hook, with and without pipefail, did not reproduce it.
3. **The session owning #12931 got an incomplete list of runs.** At 13:47:38 it was told the merge starts "only the
   unfiltered main runs". The list came from `push` triggers and left out `web-platform-release.yml` and
   `post-merge-monitor.yml` (`workflow_run` on CI); it was corrected for those two at 14:31:05. The release run then started
   `image-cve-verdict` at 14:58:13. The 12 runs the merge started (8 `push`, 1 `dynamic`, 3 `workflow_run`) had ended by
   15:02:36. Comment 7282686344 on #13198 counts 13 `push` and `workflow_run` runs on that commit by 15:14:53: two are
   `fix-constraints-stage-b`, which follow `fix-constraints-stage-a`, a workflow with no `push` trigger.

## Solution

1. Before running a fence extracted from the plugin root, fetch, then compare that file with `origin/main`'s
   (`git fetch -q origin main && git diff --quiet origin/main -- <path>` in that checkout) and take `origin/main`'s version
   when they differ. Without the fetch, a checkout nobody updates compares the copy with an equally old ref. Tracked in #13212.
2. The cause is unknown, so no predicate is claimed as the fix. Print the total and open counts the verdict was taken from
   (total above zero, open zero), and read the listing under the headline before reporting the headline.
3. Build the list of runs a merge starts from `push` triggers, then `workflow_run` workflows naming any of those, then
   whatever those start. Say which of the three were read. A `dynamic` run (CodeQL default setup) has no workflow file: read
   the commit's run list for it.

## Key Insight

A merged fix protects a session only from the moment its copy changes. A long-lived checkout stays on the commit it was left
at, and the session reads its skills from there without saying so. Naming the fix's PR is not evidence that the running
text has it.

## Session Errors

1. **The session first called the cause of error 1 "probable".** Recovery: the commit times above. **Prevention:** compare
   the running copy before naming a cause.
2. The three errors above. **Prevention:** the Solution items.

## Tags
category: workflow-issues
module: ship
