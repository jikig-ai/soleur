---
title: "The re-spike passed because it used none of the features production uses"
date: 2026-11-30
category: integration-issues
tags: [inngest, version-bump, spike, fixtures, retention, rollback, review]
module: apps/web-platform/infra
issue: 12787
pr: 13153
---

# Learning: the re-spike passed because it used none of the features production uses

## Problem

The inngest CLI bump v1.45.1 to v1.53.0 (8 releases) had nine halt rows, all green on both versions. Three review seats
independently found that no row used `concurrency` or `throttle`. About 72 production files do, 60 of them share one
account key, and v1.53.0 changed exactly that code (a capacity-release wake, a cancellation checker, a per-attempt
throttle key). The rows proved the paths the spike app happened to use.

Two more defects had the same shape. The retention suite was green for months because its fixture stored both run ids
as one type; the real SQLite store keeps text in `spans` and 16-byte blobs in `trace_runs`, so the join matched nothing
and no span was ever deleted. And the rollback text ended at `inngest-host-replace`, though the new host never starts
the scheduler until `op=resume` is approved: it was written from the binary's behavior, not from a real replace.

## Solution

- Added rows with production's shape (function limit 1 plus the account key, throttle with a failing first attempt,
  20 crons, production launch flags, 75 s outages, v1.45.1 to v1.53.0 to v1.45.1). One change surfaced: a first-step
  retry takes a throttle slot on v1.53.0. Accepted by the CTO; nothing is lost in steady state.
- Fixed the SQLite join (`ulid_text`) and rebuilt the fixture with the real column types, red first.
- Rewrote the rollback to end at serving, with the flag read before the replace.

## Key Insight

**Derive the rows of an upgrade spike from a census of the features production calls, then intersect it with the
upstream diff.** A row list derived from the previous spike repeats its blind spot. The same holds for a fixture (copy
the real column types from a real store) and a rollback (end at the user-visible state, not at the command).

A row must also be able to fail: "limit never exceeded" with 8 s steps and a 75 s outage cannot show an overlap,
because every orphaned step ends before the boot. Name the quantity that would move, then check that it can.

## Session Errors

1. **Halt rows exercised no queue constraint.** Recovery: new rows, run 46424321553. **Prevention:** plan sharp edge
   (feature census intersected with the upstream diff).
2. **Retention fixture used matching id types.** Recovery: real types. **Prevention:** build a retention or join fixture
   from a store the real binary wrote.
3. **Rollback prose stopped before the scheduler serves.** Recovery: step 5 and the tracker. **Prevention:** a procedure
   ends at a checkable serving state.
4. **Adopted two reviewer suggestions that were wrong** (`flushed` is a dead end; a re-send repeats the write). Recovery:
   the same seats retracted them next round. **Prevention:** check a seat's proposed sentence against the runbook or
   code before writing it.
5. **An unscoped `sed` line deletion removed a code line.** Recovery: restored from HEAD. **Prevention:** assert the match
   count before replacing.
6. **Passed a file name where a path list was expected** to the seat resolver, which returned a short set. Recovery:
   re-run with the list. **Prevention:** read the usage line first.
7. **Timing suites and the ShellCheck bound failed under load** (39 to 71 on 16 cores). Recovery: re-run at low load,
   833 of 833. **Prevention:** read `/proc/loadavg` before calling a timing red real.
8. **Ran a suite by a guessed file name (rc 127).** Recovery: `git ls-files`. **Prevention:** list before running.
9. **A hook refused process-table greps, and once the same text inside a heredoc.** Recovery: match by process name;
   write prose with the Write tool. **Prevention:** already hook-enforced.
10. **A reviewer reported a grep as empty when it had hits.** Recovery: re-ran it before acting. **Prevention:** re-run a
    seat's load-bearing command.

## Tags

category: integration-issues
module: apps/web-platform/infra
