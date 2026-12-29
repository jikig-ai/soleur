---
title: list_runs reported no run while three test batteries were alive (recurrence)
date: 2026-12-17
category: workflow-patterns
tags: [retrospective, test-battery, process-discovery, single-flight]
module: Test runner orchestration
component: development_workflow
problem_type: workflow_issue
symptoms:
  - after a compaction the process-grep call was denied and the deny pointed at proc.sh list_runs
  - list_runs with an extensionless pattern matched nothing, because it matches the exact basename including the extension
  - a two-line log with no rc file was read as a reaped run and the battery was relaunched twice
resolution_type: workflow_improvement
root_cause: missing_workflow_step
severity: medium
---

# list_runs reported no run while three test batteries were alive

Source: approved retrospective proposal `retro-14329-learn-list-runs-basename-recurrence` (run of PR #14329).

## Problem

After a compaction, the process-grep call was blocked by a hook whose deny message pointed at `proc.sh list_runs`
with no argument. The follow-up calls used extensionless patterns, which matched nothing: `list_runs` compares
the exact basename, extension included. A log of two lines with no rc file was then read as a reaped run, and
the battery was relaunched twice.

Consequences: three concurrent batteries; the original ran out its 2400 s budget with 235 suites unaccounted;
a spurious provisional failure cost an 11-minute solo re-run; the local gate degraded to "CI is the gate".

## Key insight

The 2026-10-29 prose prevention for this exact failure did not hold across a compaction. Prevention has to be
tool-level, not a sentence the next session must remember:

- `list_runs` should fail loud on a near-miss (a pattern that matches a live basename once the extension is
  added) instead of printing an empty list;
- a battery should be single-flight per worktree (a lock the runner takes, so a second launch refuses);
- the process-grep deny message should carry a complete example with the pattern, not a bare verb.

## Session Errors

- **list_runs false-negative read as "no run alive"** — Recovery: waited out the original battery, re-ran the
  provisional failure solo. — **Prevention:** the three tool-level changes above; until they land, treat an
  empty `list_runs` after a compaction as unknown and check the run directory's rc files before relaunching.
