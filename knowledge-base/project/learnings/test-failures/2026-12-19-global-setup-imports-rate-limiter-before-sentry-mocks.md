---
title: Global setup imports can load Sentry before suite mocks
date: 2026-12-19
category: test-failures
tags: [vitest, setup-files, sentry, module-mocks, rate-limiter]
module: apps/web-platform/test
component: testing_framework
problem_type: test_failure
resolution_type: code_fix
severity: medium
synced_to: [work]
---

# Learning: global setup imports can load Sentry before suite mocks

## Problem

A route-rate-limit reset was imported from `test/setup-node.ts` so every unit suite would share a clean counter. That setup import loaded `server/rate-limiter.ts` and Sentry before individual test files installed their `vi.mock("@sentry/nextjs")` factories. Unrelated session-sync observability tests then emitted pino warnings but recorded zero `captureMessage` calls; five existing cases failed even in isolation.

## Solution

Remove route-specific imports and resets from global setup. Import `_resetRepoBindRateLimitsForTesting` only in the route suites that exercise the limiter and call it from a file-local `beforeEach`. Nested describes do not need duplicate resets because the file-local hook still runs for every test.

## Key Insight

Global setup is part of every suite's module graph, not neutral shared machinery. A reset helper that imports a production module can change mock hoisting and observability behavior across unrelated suites. Keep production-module resets at the smallest test-file scope and run an unrelated observability suite after changing global setup.

## Session Errors

- **Global limiter reset broke Sentry mocks.** Recovery: removed the setup import and added file-local resets; the isolated existing observability case and all ten session-sync cases then passed. **Prevention:** avoid production-module imports in `test/setup-node.ts`; verify both the target routes and an unrelated Sentry-mirror suite.

## Tags

category: test-failures
module: apps/web-platform/test
