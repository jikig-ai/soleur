---
title: "Avoiding #8629 pino-mirror dedupe when mirroring silent fallbacks to Sentry"
date: 2026-12-07
category: bug-fixes
module: web-platform-observability
tags: [sentry, pino, observability, dsar-export, silent-fallback]
related_issues: ["#13366", "#13390", "#8629"]
related_prs: ["#13678"]
---

# Learning: Avoiding `#8629` `pino-mirror` dedupe when mirroring silent fallbacks to Sentry

## Problem

While adding Sentry mirroring to `sendJobEmailBounded` (`apps/web-platform/server/dsar-export.ts`) and `sendDsarExportFailedEmail` (`apps/web-platform/server/notifications.ts`) in PR `#13678`, the initial patch kept `log.error({ jobId, kind, err }, "DSAR job email threw")` immediately above `warnSilentFallback(err, { feature: "dsar-export", op: "dsar-export-email-throw", ... })`.

Because `apps/web-platform/server/logger.ts` (`mirrorToSentry`) calls `Sentry.captureException(err, { tags: { feature: "pino-mirror" } })` for any `log.error` with an `Error` instance, `@sentry/core` marks that `Error` object as already captured. When `warnSilentFallback(err, ...)` / `reportSilentFallback(err, ...)` runs next and `redactErrorForEmit(err)` returns the same `Error` instance (when no email substring is present), `@sentry/core` silently drops the second capture (`#8629`). As a result, `op: "dsar-export-email-throw"` would never reach Sentry in production, even though unit tests mocking `@/server/logger` and `@/server/observability` passed green.

Additionally, `sendDsarExportReadyEmail` remained unmirrored on `!email` and Resend `{ error }` returns while its sibling `sendDsarExportFailedEmail` was mirrored under the shared `sendJobEmailBounded` wrapper.

## Solution

1. Removed the redundant preceding `log.error(...)` calls in `sendJobEmailBounded`, `sendDsarExportFailedEmail`, and `sendDsarExportReadyEmail`.
2. In `sendJobEmailBounded`, converted `Error` instances to plain `{ name: err.name, message: err.message }` objects before calling `reportSilentFallback(plainErr, ...)` (`reportSilentFallback` itself invokes `logger.error({ err })` before `Sentry.captureException`, so passing an `Error` instance still hits `#8629` inside `reportSilentFallback`!), wrapped `send` in `Promise.resolve().then(send).catch(...)` (catching synchronous throws too), and recorded `extra.afterTimeout` to distinguish post-timeout rejections.
3. Mirrored `sendDsarExportReadyEmail` failures symmetrically (`dsar-export-ready-email-missing-address`, `dsar-export-ready-email-send-error`), updated `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`, and pinned `not.toBeInstanceOf(Error)` plus non-calling of `log.error` in `test/dsar-export-workspace-source.test.ts` and `test/dsar-notifications.test.ts`.

## Key Insight

- **Never pass an `Error` instance as `rawErr` to `reportSilentFallback`, and never call `log.error({ err })` above it.** `reportSilentFallback` calls `logger.error({ err })` before `Sentry.captureException`, triggering `#8629` `@sentry/core` exception deduplication via `pino-mirror` and silently dropping domain `feature`/`op` Sentry tags. Convert thrown `Error`s to a plain `{ name, message }` object (or pass `null` with redacted extra strings) so `reportSilentFallback` takes the `captureMessage` path while `redactErrorForEmit` still scrubs emails.
- **Mirror sibling functions under a shared notification boundary together** (`sendDsarExportReadyEmail` + `sendDsarExportFailedEmail`) so `cq-silent-fallback-must-mirror-to-sentry` holds across both arms.

## Session Errors

1. **`log.error({ err })` kept above `warnSilentFallback(err)` in `sendJobEmailBounded` (`3325058d3d`)** — Recovery: caught by `coverage-consult` and `architecture-strategist`, fixed by removing redundant `log.error` and upgrading to `reportSilentFallback`, pinned by spying on `@/server/logger` in unit tests. **Prevention:** Whenever adding `reportSilentFallback` / `warnSilentFallback` to an existing `catch` or error branch, delete the pre-existing `log.error` line and assert in unit tests that `log.error` is not called redundantly.
2. **Carry-over `T&C §14.1b` citation in `compliance-posture.md` top HTML comment (`3325058d3d`)** — Recovery: caught by `git-history-analyzer`, fixed to `T&C`. **Prevention:** Verify section numbers when adapting a top HTML audit comment from a prior PR.

## Tags
category: bug-fixes
module: web-platform-observability
