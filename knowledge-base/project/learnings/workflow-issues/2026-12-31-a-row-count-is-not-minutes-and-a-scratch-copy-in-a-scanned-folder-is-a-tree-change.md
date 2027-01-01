---
title: A row count is not a number of minutes, and a scratch copy in a scanned folder is a change to the tree
module: jump flip preflight
date: 2026-12-31
problem_type: workflow_issue
component: tooling
root_cause: logic_error
resolution_type: workflow_improvement
category: workflow-issues
tags:
  - preflight
  - evidence-window
  - census
  - scratch-files
issue: "#12867"
---

# A row count is not a number of minutes, and a scratch copy in a scanned folder is a change to the tree

## Problem

PR #15065 lets `scripts/jump-flip-preflight.sh` read web-2 as "not applicable" while the load balancer sends it no
visitors. That reading rests on silence: no live session was logged on web-2 in the window. Silence is only evidence
if the reporter was running for the whole window, so the check also has to prove the reporter was there.

The first version proved it with the number of reporter rows. The reporter writes about one row a minute, so 30 rows
looked like 30 minutes. Several rows can land in the same minute, for example around a container restart, and then the
count covers a gap in which nothing was reported.

## Solution

- `scripts/followthroughs/git-data-replication-signal.sh` prints `reporter_minutes`, the number of distinct minutes
  that hold a reporter row (`uniqExactIf(toStartOfMinute(dt), is_reporter)`), beside the row count.
- The preflight compares `reporter_minutes` with the length of the window and has a limit on missing minutes.
- A live row whose pause flag or refusal count reads `unknown` counts as live, so an unreadable field cannot turn
  into "no sessions".

## Key Insight

When a check concludes something from the absence of rows, measure the coverage in the unit of the conclusion. "No
session for 30 minutes" needs 30 distinct minutes with a heartbeat, not 30 heartbeats. A count of rows equals a length
of time only while nothing writes twice.

## Session Errors

1. **Temporary copies of a script in `scripts/` broke another suite.** To split a slow test run, copies named
   `scripts/zz-*` were placed next to the original, because the script finds its libraries relative to itself.
   `apps/web-platform/infra/lb-weight-gate.test.sh` (C.4-F2) scans the tree for files that name the weight and failed
   on the copies.
   Recovery: the copies were removed and the suite was run again.
   **Prevention:** put such copies in an allocated sandbox; see the note in
   `plugins/soleur/skills/work/references/work-scratch-sandboxes.md`.
2. **Row count used as a length of time.** Recovery: `reporter_minutes`, see above.
   **Prevention:** for each check that reads silence as a result, add a test row with many heartbeats in few minutes.
3. **A new `"web-1"` literal in a test went over a repo-wide ceiling (438, limit 437).** Recovery: the row was built
   from an existing fixture. **Prevention:** already covered by `apps/web-platform/infra/web-hosts-generic.test.sh`;
   run it after adding a host name to any file, tests included.
4. **`MIN_CASES` was one too high and a baseline count one too low.** Recovery: both set from the printed count.
   **Prevention:** one-off; copy such numbers from the suite's own output, never add them up by hand.

## Related

- `knowledge-base/project/learnings/workflow-issues/2026-10-14-census-enumerated-on-stale-base-and-blind-to-variable-composed-patterns.md`

## Tags

category: workflow-issues
module: jump flip preflight
