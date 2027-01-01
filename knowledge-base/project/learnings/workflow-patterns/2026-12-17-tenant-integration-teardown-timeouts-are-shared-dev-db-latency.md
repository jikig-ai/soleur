---
title: Two tenant-integration reds in one PR were teardown timeouts on the shared dev database
date: 2026-12-17
category: workflow-patterns
tags: [retrospective, ci, flaky, supabase-dev, teardown]
module: CI tenant-integration suite
component: testing_framework
problem_type: test_failure
symptoms:
  - statement timeout 57014 in the anonymise RPC during teardown while all tests passed
  - afterAll hook timed out at the default hookTimeout (30 s and 20 s)
  - both runs green on re-run
resolution_type: workflow_improvement
root_cause: test_isolation
severity: low
---

# Tenant-integration teardown timeouts are shared dev-database latency

Source: approved retrospective proposal `retro-14329-learn-tenant-teardown-timeouts-are-dev-db-latency` (run of PR #14329).

## Problem

Run 1: statement timeout 57014 in the anonymise RPC during teardown; all 9,831 tests had passed. Run 2: `afterAll`
timed out at 30 s and 20 s (the default hook timeout). Both ran on GitHub-hosted runners and both were green on
re-run.

## Root cause (as far as measured)

Local contention is ruled out for run 2 (no local battery alive) and implausible for run 1. At least five other
refs ran the same workflow against the same dev project within ten minutes of run 1. The per-ref mutex and the
DDL-only dev-suite mutex leave suite-level load from other refs unserialized, so teardown RPCs compete with
other refs' suites.

> **Superseded 2027-01-01 (#14845): load from other runs was not the main cause.** Measured over 181 jobs, of which 33 failed:
>
> - Two of the erasure functions scanned whole tables on every call. Dev was running an unmerged, slow body of
>   `anonymise_agent_engine_data` from a draft pull request (505.6 ms per call on average), and
>   `organizations(owner_user_id)` and `workspaces(organization_id)` had no index (146.2 ms). Every test run adds rows, so
>   each call got slower over time. After migration 217 the averages are 0.7 ms and 1.9 ms.
> - One suite took a table lock (`alter table … disable trigger`) inside its transactions. That made other suites and
>   other branches' teardowns wait up to 5.8 s, and caused the deadlocks (`40P01`).
>
> Concurrent runs made both worse; they did not cause them. A dev database that several branches migrate can hold a function
> body that is on no branch you are looking at: compare `pg_proc.prosrc` with the migration before you blame latency.

## Key insight

The hook budget is the trigger, not the cause. Measure teardown RPC durations (per call, per run, with the
concurrent-ref count) before changing any timeout; raising the budget without that measurement only moves the
threshold.

## Session Errors

- **Two red tenant-integration runs on one PR, both teardown-only** — Recovery: re-run, green both times. —
  **Prevention:** record the concurrent-ref count and the teardown RPC duration when this suite reds in
  teardown, so a budget change can be justified by data rather than by recurrence.
