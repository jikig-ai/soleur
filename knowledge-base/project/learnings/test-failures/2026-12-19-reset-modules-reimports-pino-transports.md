---
title: resetModules can reimport pino transports once per test
date: 2026-12-19
category: test-failures
tags: [vitest, reset-modules, pino, listeners, cron]
module: apps/web-platform/test
component: testing_framework
problem_type: test_failure
resolution_type: code_fix
severity: low
synced_to: [work]
---

# Learning: resetModules can reimport pino transports once per test

## Problem

`cron-workspace-sync-health.test.ts` called `vi.resetModules()` before every test while leaving the real logger unmocked. Development pino-pretty transports each registered a process exit listener, producing `MaxListenersExceededWarning` even though all tests passed. The trace pointed to `server/logger.ts` › `logger`, not to the binding code under test. Tracked in #14411.

## Solution

Mock `@/server/logger` with both the default logger and `createChildLogger`, preserving the named exports required by real sibling modules while preventing transport construction. The injected handler logger and observability spies remain unchanged.

## Key Insight

A module reset also resets production side effects. When a suite resets modules per test, mock module-scope transport construction as well as network and database clients; preserving named exports does not require importing the real module.

## Session Errors

- **Repeated logger imports leaked exit listeners.** Recovery: supplied both logger export shapes from a test mock; all 54 cron cases passed with `--trace-warnings` and no listener warning. **Prevention:** audit `vi.resetModules()` suites for module-scope transports and other process-global side effects.

## Tags

category: test-failures
module: apps/web-platform/test
