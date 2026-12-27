---
title: "Repo-connect binding authority unification, globalThis refusal limiters, and non-vacuous AbortSignal/branch test pinning"
date: 2026-12-23
category: security-issues
tags:
  - repo-connect
  - rate-limiting
  - abort-signal
  - testing
  - nextjs
  - turbopack
related_issues:
  - "#14374"
  - "#14377"
  - "#14373"
  - "#13980"
related_prs:
  - "#14591"
---

# Repo-connect binding authority unification, `globalThis` refusal limiters, and non-vacuous `AbortSignal`/branch test pinning

## Problem & Context

Consolidating the four repo-connect binding-authority call sites into `checkBindingAuthority`, adding a cross-route per-user refusal rate limiter across `setup`/`install`/`detect-installation`/`create`, and migrating listing routes to `resolveGithubLoginForUser` surfaced four subtle engineering and test-pinning traps during multi-agent review and fix-round verification:

1. **Consuming burst limiter masking non-consuming refusal limiter:** Placing `repoBindRateLimited` (consuming `5 req/min`, `Retry-After: 60`) before `repoRefusalRateLimited` (non-consuming `10 refusals / 15 min`, dynamic `Retry-After` up to `900s`) mutates the burst bucket for already-locked callers, returns `Retry-After: 60` once burst >= 6, and suppresses `repo-connect-refusal` telemetry.
2. **Module-scoped cross-route rate limiters under Next.js Turbopack / HMR:** Plain module-level `new SlidingWindowCounter(...)` singletons split into separate per-route buckets whenever Next.js compiles routes into distinct server chunks and duplicate `startPruneInterval` timers on dev HMR reloads.
3. **Overshot `SlidingWindowCounter.record()` array and `retryAfterSeconds()`:** Unlike `isAllowed()`, an explicit `record()` method can be called concurrently past `maxRequests`. Retaining all timestamps unboundedly leaks memory and indexing `timestamps[0]` under-reports `Retry-After`. Trimming `record()` to the newest `maxRequests` timestamps (`timestamps.splice(0, timestamps.length - this.config.maxRequests)`) is mathematically identical for both `isLimited()` and `retryAfterSeconds()` while strictly bounding per-key memory.
4. **Three vacuous test shapes caught during fix-round review:**
   - `expect(init?.signal).toBeDefined()` on a `githubFetch` call is vacuous because `githubFetch` always attaches `AbortSignal.timeout` even when `callerSignal` is omitted. Proving `AbortSignal.any` linkage requires asserting `signal.aborted === false` before `ac.abort()` and `signal.aborted === true` after `ac.abort()`.
   - Placing `expect(...)` inside a `mockFetch` callback executed under a catch-all fault handler (`verifyInstallationOwnership`) lets the catch block swallow `AssertionError` and convert it into the expected `502` fault result. Capture observed values in outer variables and assert after the SUT resolves.
   - Testing a secondary error branch (`write` vs `no-repo`) that returns the same response shape without asserting branch-specific side effects (`mockCheckBindingAuthority` call count and `{ match: { repo_url } }`) silently aliases the wrong branch when the mock fixture table key differs (`setupTableRoutes` vs `workspaceRepoUrls`).

## Solution

- Ordered non-consuming `repoRefusalRateLimited` strictly ahead of consuming `repoBindRateLimited` across all four gated routes, pinned by a full directory-partition census in `apps/web-platform/test/repo-bind-rate-limit.test.ts` (Guard 3).
- Anchored `{ bindLimiter, refusalLimiter }` and their `startPruneInterval` registrations on `globalThis[Symbol.for("soleur.repoBindRateLimit.v1")]`, verified across `vi.resetModules()` dynamic re-import.
- Bounded `SlidingWindowCounter.record()` retention to `maxRequests` and computed `retryAfterSeconds()` from `timestamps[Math.max(0, timestamps.length - this.config.maxRequests)]`.
- Added `MODULE_IMPORT_ALLOWLIST` + mutating-export mutation tests to Guard 1 (`apps/web-platform/test/recheck-repo-bindings.test.ts`) and `assertInstallationKindAllowed` to Guard 2 (`apps/web-platform/test/github-app-kind-isolation.test.ts`).
- Fixed all three test-pinning shapes so reverting any production `recordRepoConnectRefusal`, `AbortSignal` link, or `write`-path branch deterministically fails a test.

## Session Errors

1. **Missing `addBreadcrumb` on `@sentry/nextjs` mock in `setup-route-install-resolution.test.ts`** — Recovery: added `addBreadcrumb: vi.fn()` to the `@sentry/nextjs` mock. — **Prevention:** Include `addBreadcrumb` in shared `@sentry/nextjs` route-test mocks whenever a route invokes `logRateLimitRejection`.
2. **`vi.mock` hoisting `ReferenceError` in `cron-workspace-sync-health.test.ts`** — Recovery: moved spies into `vi.hoisted(...)` and used a real SHA-256 mock for `hashUserIdValue`. — **Prevention:** Declare mock spies inside `vi.hoisted(...)` whenever top-level imports pull in mocked modules.
3. **`covered-probe.ts` `TS2345` after widening caller outcome to `BindingAuthorityOutcome`** — Recovery: widened `isCoveredProbeFault` parameter type to `BindingAuthorityOutcome`. — **Prevention:** Run `tsc --noEmit` immediately after introducing a union superset (`hr-type-widening-cross-consumer-grep`).
4. **Wrong plugin script paths on first review pre-check run** — Recovery: read exact paths from `review/SKILL.md` (`scripts/format-lint-gate.py`, `skills/nextjs-react/scripts/detect-nextjs-react.sh`, `skills/ai-elements/scripts/detect-ai-chat.mjs`). — **Prevention:** Always read the skill file's exact script path before invoking helper scripts.
5. **Unpinned refusal-recording call sites, vacuous `signal` defined assertion, swallowed `expect()` inside `mockFetch`, and aliased `write`-path fixture in Round-1 tests** — Recovery: caught by `test-design-reviewer` and `structural-enumeration`; fixed in Round 2 with positive refusal tests for all branches, `ac.abort()` linkage assertions, outer-variable capture, and explicit `{ match: { repo_url } }` assertions. — **Prevention:** Never assert inside a `mockFetch` callback under a catch-all handler; never rely on `toBeDefined()` when a wrapper adds its own timeout signal; always assert branch-distinguishing side effects when two branches return identical response shapes.
6. **Module-scoped `SlidingWindowCounter` singletons and burst-before-refusal ordering** — Recovery: anchored limiters on `globalThis[Symbol.for(...)]`, reordered refusal check ahead of burst check across all 4 routes, and pinned both in Guard 3. — **Prevention:** Anchor any cross-route process-local state in `apps/web-platform/server/` on `globalThis[Symbol.for(...)]` and evaluate non-consuming longer-window limiters before consuming burst limiters.
7. **ESM `vi.spyOn(Sentry, "addBreadcrumb")` failure and `InstallationNotBoundError` constructor arity mismatch in new tests** — Recovery: used `vi.hoisted` + `vi.mock("@sentry/nextjs", ...)` and 1-argument constructor. — **Prevention:** Mock ESM namespace exports via `vi.mock` + `vi.hoisted` rather than `vi.spyOn`, and verify error constructor signatures before writing test fixtures.
8. **Untracked scratch file left in worktree root** — Recovery: deleted prior to final attestation commit. — **Prevention:** Check `git status --short` before every commit and stage only explicit file paths.
