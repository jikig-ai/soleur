---
title: A ratchet-lane member bounded below its own measured runtime can never be measured
module: ship ready path
date: 2026-12-17
problem_type: workflow_issue
component: tooling
root_cause: config_error
resolution_type: workflow_improvement
category: workflow-issues
tags:
  - ratchet-lane
  - ready-path
  - host-contention
  - epic-11556
issue: "#14319"
---

# A ratchet-lane member bounded below its own measured runtime can never be measured

## Symptoms

On one PR head (#14316) the ready ratchet lane came back UNMEASURED twice and ABORT once at load 24-72 on 16 cores. It passed only once load5 dropped below 16 (1914 s). `ci-head-verdict.test.sh` timed out at 300 s and at 600 s against a measured 362.9 s, and it took 1140 s alone under load.

## Cause

The lane gave every branch-tier member one flat bound (300 s by default). A member whose measured runtime is above that bound times out on every run, so its verdict is UNMEASURED by construction, not by bad luck. Host load then stretched the runtime further, and a relaunch under the same load reproduced the same result.

## Prevention

1. After `RATCHET_READY` settles, the verdict block in `plugins/soleur/skills/ship/references/ready-run-wait.md` step 3 is the only thing that decides the lane outcome. Raw `$D/out` lines are diagnostics only.
2. The branch-tier member bound is derived from `scripts/suite-durations.tsv`: `min(COND_TIMEOUT, max(300, ceil(1.5 x measured_s)))`, printed on a separate `RATCHET_LANE bound` line. An explicit `PREPUSH_LANE_MEMBER_TIMEOUT` at or above 300 acts as a floor (still capped at `COND_TIMEOUT` for a member with a measured row); below 300 it wins verbatim.
3. When the raised-bounds retry is spent, the ready path does not relaunch under overload: the `READY_LANE load-wait:` fence waits for load5 below the core count (at most 29 sleeps of 60 s), then runs the lane once more. After that run, or a load-wait timeout, the launcher refuses `ladder-spent` for that head and the PR stays a draft.
4. Read gate documents in full, never through `head -N`: a truncated read hid the lane requirement until the ready gate refused.
