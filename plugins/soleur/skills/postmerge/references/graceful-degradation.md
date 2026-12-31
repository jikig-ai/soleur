# Graceful Degradation — postmerge prerequisites

Which postmerge phase degrades, and how, when a prerequisite is absent. Read this when a
phase reports a missing prerequisite and you need to know whether to skip, warn or abort;
it is a lookup table, not per-invocation instruction, so it is loaded on demand rather than
carried in every `soleur:postmerge` body (ADR-229).

| Missing Prerequisite | Behavior |
|---------------------|----------|
| No production URL | Skip health check with warning |
| No `SENTRY_AUTH_TOKEN` and no `SENTRY_API_TOKEN` | Skip the Sentry cron monitor check with warning (Phase 3.5 reads `SENTRY_AUTH_TOKEN`, falling back to `SENTRY_API_TOKEN`; both are monitors-only — the error-count delta does not use them, their issue GET 403s, re-measured 2026-11-13) |
| No `SENTRY_ISSUE_RW_TOKEN` | Skip the auto-resolve PUT only; the error-count-delta GET still runs on `SENTRY_ISSUE_RO_TOKEN`. With neither RO nor RW set, the error-count delta is `SKIPPED`; recommend manual resolution as today |
| No `SENTRY_ISSUE_RO_TOKEN` (RW set) | The error-count-delta GET falls back to `SENTRY_ISSUE_RW_TOKEN`, GET-only; the auto-resolve PUT still runs on RW |
| Sentry API unreachable | Skip Sentry cron monitor check with warning |
| No Sentry issue identified in PR/linked issue | Skip error-count delta silently (nothing to measure) |
| Sentry issue not found via API | Skip error-count delta with warning |
| Playwright MCP unavailable | Skip browser verification with warning |
| The changed page needs a sign-in (Phase 5) | Open it read-only with the exported helpers of `apps/web-platform/scripts/live-verify/run.ts` (its test account). That account has a placeholder repository, so `/api/workstream/issues` answers 502 there: not a regression |
| CI run not found | Poll up to 5 minutes, then warn and proceed |
| No UI files in diff | Skip browser verification entirely |
| No linked issue | Skip issue comment |
| No `doppler`, no `BETTERSTACK_API_TOKEN_READONLY` in `prd_terraform`, or Better Stack API unreachable (Phase 3.9) | Report `Alert-channel sweep: SKIPPED (<cause>)` — advisory; the `ci/` issue half needs no token and always runs |
| No `doppler`, or no `HCLOUD_TOKEN_READONLY` in `prd_terraform`, or no `apply-web-platform-infra.yml` run for the merge SHA (Phase 5.7) | Report `Sole-copy read-back: <missing-token / no word / not delivered>`; never dispatch an apply on a missing read; `missing-token` also files the O5 issue; no run within about 50 min is "not delivered or superseded": read back anyway |
