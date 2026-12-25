---
title: "Repo-binding recheck: generic awaitWithSignal sibling-mock drift, pure-leaf Inngest exports, and string-aware Sentry alert guards"
date: 2026-12-25
category: engineering
module: repo-binding-recheck
tags: [github-app, inngest, sentry, terraform, vitest, review-guards]
related_issues: [14378, 14379, 13980]
related_prs: [14683]
---

# Learning: Repo-binding recheck — generic `awaitWithSignal` sibling-mock drift, pure-leaf Inngest exports, and string-aware Sentry alert guards

## Problem

During implementation and multi-round review of Wave 3B PR 4 (`#14379` indeterminate Sentry issue-alert rules + `#14378` periodic read-only repo-binding recheck and solo-owner reconnect notifications, PR `#14683`), three subtle cross-file coupling issues surfaced:

1. **Signature widening on an exported helper broke an untouched sibling test mock:** Widening `awaitWithSignal` in `apps/web-platform/server/github-app.ts` from `Promise<void>` to generic `awaitWithSignal<T>(p: Promise<T>, signal?: AbortSignal): Promise<T>` (so `resolveGithubLoginForUser` and `resolveMembershipInstallationIdsDetailed` could be raced against the binding deadline) passed `tsc --noEmit` and every directly edited test file, but broke the untouched `test/reachable-installations.test.ts` whose `vi.mock("@/server/github-app")` still stubbed `awaitWithSignal` as returning `undefined` (`Promise<void>`) and asserted exact `{ signal }` equality without an optional `quiet` key.
2. **Adding a helper export to `_cron-shared.ts` tripped `execution-placement.test.ts` Guard 2 (`PORTABLE_SAFE_SHARED_EXPORTS`), and extending a shared test helper type broke sibling contract suites:** Adding `eventIdOf` to `_cron-shared.ts` violated the closed `PORTABLE_SAFE_SHARED_EXPORTS` allowlist checked for `portable` Inngest crons, while adding `extraConditionCount`/`extraActionCount` directly onto `Group` in `test/helpers/sentry-alert-rule.ts` broke 3 sibling `sentry-*-alert-op-contract.test.ts` suites asserting deep equality on `Group`.
3. **Regex/bracket HCL parsers and AST write-guards need string-aware and computed-key coverage:** Naive bracket-matching in `test/helpers/sentry-alert-rule.ts` broke on strings containing `]` or `,`, and Guard 1's AST zero-write scan (`test/recheck-repo-bindings.test.ts`) needed explicit checks for `BindingElement` string/computed destructuring and `NewExpression`/`TaggedTemplateExpression` call shapes, plus `RECHECK_SENTRY_FEATURE` shared between production code and Guard 2 so feature-tag drift fails tests immediately.

## Solution

1. **Grep every test mock when widening a shared helper's return type or optional parameter shape:** Updated `test/reachable-installations.test.ts` to mock `awaitWithSignal` generically (`async <T>(p: Promise<T>) => p`), added explicit deadline-racing and `quiet: true` tests, and passed `...(quiet ? { quiet: true } : {})` at call sites so `{ quiet: undefined }` keys are never injected into mock assertions.
2. **Extract pure leaf modules instead of growing closed shared-export hubs, and keep shared test-helper interfaces additive-safe:** Extracted `eventIdOf` into pure leaf `apps/web-platform/server/inngest/event-id.ts` (zero side effects, shared by `cron-repo-binding-recheck.ts` and `cron-keyward-deploy-watch.ts` without touching `PORTABLE_SAFE_SHARED_EXPORTS`), and attached `extraConditionCount`/`extraActionCount` to `Rule` rather than `Group` so all 6 sibling Sentry alert contract suites remained green.
3. **String-aware HCL list parsing and shared constants for alert-contract guards:** Made `bracketed` and `splitTopLevelListElements` in `test/helpers/sentry-alert-rule.ts` string/escape-aware with exact element matching; exported `RECHECK_SENTRY_FEATURE` from `server/repo-binding-recheck.ts` and coupled both `cron-repo-binding-recheck.ts` and `test/sentry-repo-indeterminate-alert-op-contract.test.ts` to it; added `sentry_alert.repo_binding_recheck` (`frequency_minutes = 64`) to `issue-alerts.tf` so `cron-repo-binding-recheck` failures are routed cleanly alongside the two `#14379` rules.

## Key Insight

- **TypeScript `tsc --noEmit` does not catch runtime drift in `vi.mock(...)` stubs of untouched sibling test files:** Whenever a review fix widens an exported helper's return type (e.g., `Promise<void>` → `Promise<T>`) or adds an optional option key, grep `test/` for all `vi.mock` stubs and callers of that module and run those untouched sibling suites immediately — not only the tests you modified.
- **For `portable` Inngest crons, put new pure utilities in dedicated leaf modules (`server/inngest/<leaf>.ts`) rather than `_cron-shared.ts`:** `_cron-shared.ts` has a strict `PORTABLE_SAFE_SHARED_EXPORTS` allowlist enforced by `execution-placement.test.ts`; a pure leaf avoids unnecessary allowlist churn while keeping dependency graphs auditable.

## Session Errors

1. **`worktree-manager.sh` `npm ci` timed out during worktree bootstrap** — Recovery: Re-ran `rm -rf node_modules && npm ci --prefer-offline --no-audit --no-fund` inside the worktree `apps/web-platform`. **Prevention:** One-off host contention during bootstrap; verify `apps/web-platform/node_modules/vitest/package.json` exists before running Vitest in a new worktree.
2. **Multi-match edits in `issue-alerts.tf` and `server/github-app.ts` modified an unintended second site (`checkCallerCanCreateRepoUnder`)** — Recovery: Restored the unintended hunks via `git restore` / targeted revert and re-applied edits with unique surrounding context. **Prevention:** Include enough unique surrounding context (or function header lines) in `edit_file` targets whenever a short snippet repeats across sibling functions or Terraform blocks, and inspect `git diff --stat` / hunks immediately afterward.
3. **ESLint `no-control-regex` on `isSafeRelativePath`, module-init `SENTRY_USERID_PEPPER` caching in `notifications.test.ts`, wrong env var (`GITHUB_CUSTOMER_APP_ID` vs `CUSTOMER_GITHUB_APP_ID`), and `pino` mock transport suppression** — Recovery: Replaced the control-char regex with a `charCodeAt` loop (`hasControlChar`), hoisted the synthetic pepper inside `vi.hoisted()`, fixed the env var to `CUSTOMER_GITHUB_APP_ID` + `DOGFOOD_ACCOUNT_IDS[0]`, and stripped `transport` in `vi.mock("pino")` so `server/logger.ts` writes JSON into `pinoLines`. **Prevention:** Check module-level env caches (`vi.hoisted()`) and exact env var names in production modules before writing Vitest harnesses, and avoid control-character regexes in favor of explicit `charCodeAt` checks.
4. **Adding `eventIdOf` to `_cron-shared.ts` tripped `execution-placement.test.ts` Guard 2 (`PORTABLE_SAFE_SHARED_EXPORTS`), and adding fields to `Group` in `test/helpers/sentry-alert-rule.ts` broke 3 sibling alert-contract suites** — Recovery: Extracted `eventIdOf` to pure leaf `server/inngest/event-id.ts` and moved `extraConditionCount`/`extraActionCount` onto `Rule`. **Prevention:** Keep new pure Inngest helpers in leaf modules outside `_cron-shared.ts`, and run all sibling `test/sentry-*-alert-op-contract.test.ts` suites whenever modifying `test/helpers/sentry-alert-rule.ts`. (Covered by existing repo checks `execution-placement.test.ts` and `sentry-*-alert-op-contract.test.ts`.)
5. **Generalizing `awaitWithSignal` from `Promise<void>` to generic `<T>` broke an untouched sibling test mock (`test/reachable-installations.test.ts`)** — Recovery: Updated the mock in `test/reachable-installations.test.ts` to generic `<T>`, spread `...(quiet ? { quiet: true } : {})` at call sites, and added deadline-racing and `quiet: true` tests (`afff67e2f5`). **Prevention:** Whenever widening the return type or optional parameters of a shared server helper, grep `apps/web-platform/test/` for every `vi.mock` stub referencing that helper and run all matching sibling test files before completing a fix round. (Covered by `affected-tests.sh` / CI `test-webplat` and `hr-type-widening-cross-consumer-grep`.)
6. **Stray untracked file `24` appeared twice in the worktree root** — Recovery: Deleted with `rm -f 24` and verified `git status --short` was clean before committing and before ready checks. **Prevention:** One-off shell artifact; always inspect `git status --short` before committing, emitting trailers, or running `token-sweep-preflight.sh`.

## Tags

category: engineering
module: repo-binding-recheck
