---
title: "Connect-funnel bfcache epoch guard, EMU/Enterprise Zod page parsing, and AbortSignal.timeout integer contract"
date: 2026-12-22
category: engineering
tags:
  - nextjs
  - bfcache
  - zod
  - github-app
  - nodejs
  - abort-signal
  - repo-connect
issue: 14425
pr: 14558
---

# Learning: Connect-funnel bfcache epoch guard, EMU/Enterprise Zod page parsing, and `AbortSignal.timeout` integer contract

## Problem

During implementation and targeted ADR-267 fix-round review of `#14425` (connect-funnel telemetry and pre-redirect customer GitHub App eligibility), three subtle runtime defect classes surfaced inside fix commits:

1. **Sticky analytics dedup ref bricking bfcache-restored actions:** To drop late `/api/repo/eligibility` responses arriving after Skip or `pagehide`, an initial fix guarded `applyPreRedirectDecision` with `emittedFunnelStagesRef.current.has("abandonment")`. Because the analytics deduplication `Set` is monotonic for the document lifetime, returning via browser Back/Forward (`pageshow` with `event.persisted === true`) unlatched `usePendingAction` and reset `suppressAbandonmentRef`, yet every subsequent click silently dropped its eligibility result. Separately, `isAbandonmentExempt()` omitted the non-owner `workspace_owner_required` state, allowing a spurious `abandonment` event after bfcache restore.
2. **All-or-nothing Zod array parse over third-party GitHub App installations:** Replacing an unvalidated `as AppInstallationSummary[]` cast with `z.array(AppInstallationSummarySchema).safeParse(rawPage)` using `GITHUB_LOGIN_RE` (no `_`, max 39 chars) and required `login`/`type` meant any single unrelated Enterprise Managed User (EMU, `_` in login) or Enterprise account (no `login`/`type`) installed on the public customer GitHub App would fail the entire page parse (`degraded: true`), degrading both `checkCustomerPreRedirectEligibility` and `findOrgInstallationForUser`.
3. **Node.js `AbortSignal` edge cases (`performance.now()` floats and synchronous abort races):** Passing `PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS - (performance.now() - startedAt)` directly to `AbortSignal.timeout(remainingMs)` threw `RangeError [ERR_OUT_OF_RANGE]: The value of "delay" is out of range. It must be an integer` because `performance.now()` returns sub-millisecond floats. Separately, racing `assertCustomerInstallationBound(installationId)` against `signal.addEventListener("abort", ...)` hung when the signal aborted synchronously inside `assertCustomerInstallationBound` before the listener attached.

## Solution

1. **Decouple stale-response invalidation from analytics deduplication via a monotonic epoch ref:**
   - Track `eligibilityEpochRef` incremented on `handlePageHide`, persisted `handlePageShow`, `handleSkip`, `handleRetry`, and `handleStartOver`; capture `expectedEpoch` before `await runPreRedirectEligibility()` and drop stale responses only when `expectedEpoch !== eligibilityEpochRef.current || suppressAbandonmentRef.current`.
   - Keep `setupErrorCodeRef` synchronized (and updated synchronously on `"non_owner"` and `handleRetry`) so `isAbandonmentExempt()` preserves non-owner abandonment suppression across bfcache restore.
2. **Match GitHub's actual OpenAPI union (`SimpleUser | Enterprise | null`) at the page boundary:**
   - Hoist `HELPER_LOGIN_RE` (`/^[A-Za-z0-9][A-Za-z0-9_-]{0,99}$/`) for `AppInstallationSummarySchema.account.login` and make `account.login` and `account.type` `.nullable().optional()`.
   - Narrow `typeof account.login === "string"` and `typeof account.type === "string"` inside bound-installation consumers (`checkCustomerPreRedirectEligibility` marks a bound installation missing `login`/`type` as `probeDegraded = true`, while unrelated third-party EMU/Enterprise installations never poison the page).
3. **Honor Node.js `AbortSignal` invariants explicitly:**
   - Clamp monotonic `performance.now()` deadline math with `Math.min(DEADLINE_MS, Math.ceil(DEADLINE_MS - (performance.now() - startedAt)))` and short-circuit on `remainingMs <= 0 || request.signal?.aborted` before calling `AbortSignal.timeout(...)`.
   - Inside any `Promise.race` abort wrapper, check `if (signal.aborted) { onAbort(); return; }` inside the executor before calling `signal.addEventListener("abort", onAbort, { once: true })`, and always remove the listener in `finally`.

## Key Insight

- **Never overload a monotonic telemetry-dedup `Set` as a UI/request-liveness guard:** Telemetry dedup is document-lifetime; navigation/bfcache epochs are per-interaction.
- **External collection schemas on publicly installable apps must tolerate every valid upstream account shape** (including EMU `_` logins and Enterprise objects), enforcing stricter invariants only on bound accounts.
- **Targeted ADR-267 fix-round reviews catch real regressions introduced by review fixes themselves** — both the bfcache brick and the EMU/Enterprise schema rejection were introduced during fix-round 1 and caught before merge by fix-round review + new unit tests.

## Session Errors

1. **`decision-challenges.md` backticked `Class` cells failed `technical-ruling-gate.sh` (`bad-class`)** — Recovery: stripped backticks around `technical` / `taste` and aligned `L1` to `operator (legal-risk)` + `Ruled by CLO agent`; re-run passed (`[PASS]: 8 rows examined`). — **Prevention:** Keep `Class` table cells plain unquoted enum tokens (`technical`, `taste`, `operator (<category>)`) matching `technical-ruling-gate.sh`.
2. **`listAppInstallations` `response.status !== 200` broke 8 legacy statusless mocks in `test/github-app-find-installation.test.ts`** — Recovery: guarded with `typeof response.status === "number" && response.status !== 200` alongside `typeof response.headers?.get === "function"`. — **Prevention:** When hardening shared fetch helpers (`server/github-app.ts`), inspect existing Vitest mock shapes before tightening `Response` property checks.
3. **Unit-test scaffolding mismatches (`createChildLogger` missing on `@/server/logger` mock, stub `hashUserId` echoing raw `teamWsId`, `rerender()` reusing latched `<FailedState>`, `POST` return type `NextResponse` vs `Response` from `rejectCsrf`)** — Recovery: fixed each immediately during TDD RED→GREEN before commit. — **Prevention:** Check transitive helper imports (`rate-limiter.ts`), use opaque hash stubs in PII tests, unmount latched components between cases, and type Route Handlers returning `rejectCsrf` as `Promise<Response>`.
4. **Fix-round 1 regressions (`applyPreRedirectDecision` sticky `"abandonment"` bfcache brick, `AppInstallationSummarySchema` rejecting EMU/Enterprise accounts, `AbortSignal.timeout` rejecting float from `performance.now()`, synchronous abort hang in `generateInstallationToken`)** — Recovery: caught by targeted fix-round seats and new Vitest cases; fixed with `eligibilityEpochRef`, `HELPER_LOGIN_RE` + nullable/optional `login`/`type`, `Math.ceil(...)` + short-circuit, and synchronous `if (signal.aborted)` check inside `Promise.race`. — **Prevention:** Always pair bfcache `pageshow` recovery with an epoch ref (never a telemetry dedup `Set`), test `performance.now()` deadline math under real Node `AbortSignal.timeout`, and test synchronous abort inside `Promise.race` wrappers.
5. **Interactive prompt from `npx tsx` on `tier1-scan.ts`** — Recovery: killed the stalled background task and ran `bun "${CLAUDE_PLUGIN_ROOT}/skills/frontend-anti-slop/scripts/tier1-scan.ts" --paths ...` per the script's `#!/usr/bin/env bun` shebang. — **Prevention:** Check script shebangs and prefer repo-local binaries or `bun` over `npx` in non-interactive shells (`hr-the-bash-tool-runs-in-a-non-interactive`).
6. **`CI/lint-bot-statuses` failed on `decision-challenges.md:16` (adjacent React lifecycle word on line 15 + role token on line 16 false positive)** — Recovery: reworded the React lifecycle phrasing to `initial render` / `initial load` in row `T5`; verified `lint-infra-no-human-steps.py` (`OK`) and `CI/lint-bot-statuses` green. — **Prevention:** Run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` locally after editing spec/plan markdown tables containing role-class rows.

## Tags
category: engineering
module: apps/web-platform/connect-repo
