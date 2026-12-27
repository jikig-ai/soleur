---
title: Replay the whole scenario() call on SQLSTATE 40P01, and name an empty F2 gateway as its own failure
date: 2026-12-18
category: test-failures
module: web-platform tests
problem_type: test_failure
component: testing_framework
symptoms:
  - "tenant-integration legal-acceptance migration-184 test deadlocks with SQLSTATE 40P01"
  - "F2 gateway capture is intermittently empty against the single teardown CONNECT line"
root_cause: test_isolation
resolution_type: test_fix
tags: [40P01, deadlock, scenario-replay, f2-gateway, sandbox-network]
issue: "#13831"
pr: "#14351"
---

# Learning: replay the whole scenario() call on 40P01, and name an empty F2 gateway

**Date:** 2026-12-18
**Session:** `feat-one-shot-13831-12978` (PR #14351, issues #13831 and #12978)

## Problem

Two required-gate flakes stayed open after earlier PRs mentioned them. A legal-acceptance tenant test failed when Postgres returned `40P01` from `scenario()`. An F2 sandbox-network run failed when the gateway list was `[]` instead of the single teardown `CONNECT` line, and the classifier reported that empty list as the teardown mismatch.

## Solution

`withScenarioReplay` wraps the whole `scenario()` call, and only that call, for at most three attempts. It replays only when the error that leaves the call has SQLSTATE exactly `40P01`. The third `40P01` fails the test. Any other error, including a missing code, fails on that attempt. The helper lives in `legal-acceptance.tenant-isolation.test.ts` and does not import `withTransientRetry`. Postgres aborts the transaction before the error reaches the catch, so a new `scenario()` call is a new transaction. There is no sleep: the peer lock wait is the delay.

The F2 teardown timing is unchanged. An empty F2 gateway list fails as `f2-gateway-never-delivered`. A non-empty F2 line list that is not the single teardown CONNECT line still fails as `candidate:teardown`. The gateway appends a line only after a full header block, and the `.f2-step1` marker is created when curl returns, so waiting longer cannot record a header that f2-1 never delivered.

The accidental-regression scan counts `scenario(` call expressions outside comments and strings. A call is wrapped only as the arrow body `withScenarioReplay(() => scenario(`. A comment between `scenario` and `(` is unjudged. An identifier that only ends in `function` is unjudged. A name that only ends in `withScenarioReplay` is still counted as the wrap. Widening the lookahead is a different contract.

## Key Insight

Retry the call that opens the transaction, not the handle inside the aborted transaction. Name an empty capture as its own reason before a later precondition can claim it.

## Session Errors

1. **The first shape assertion contained the identifier it forbade.** The `not.toContain("withTransientRetry")` text included that string, so the assertion failed on itself. Recovery: the assertion concatenates `"withTransient" + "Retry"`. **Prevention:** a ban assertion must not contain the banned token as a contiguous literal.

2. **`npm ci` was SIGKILL'd under host contention and left `node_modules` unable to load vitest.** Recovery: `npm ci --ignore-scripts` once memory was free, then the unit files passed (159 passed, 54 skipped). **Prevention:** a missing `next` module or `.bin/vitest` after exit 137 is an install break, not a product failure.

3. **An ad-hoc wrapper ran `echo "GATE_EXIT=$?"` and then tested `$?`, so a passing gate was not followed by `git push`.** Recovery: the gate's own exit was read from its log and the push was a separate command. **Prevention:** capture the exit in the same statement (`rc=$?`) before any later command.

## Tags

category: test-failures
module: web-platform tests
