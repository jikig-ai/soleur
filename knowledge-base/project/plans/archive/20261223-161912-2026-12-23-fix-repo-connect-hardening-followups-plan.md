---
title: "fix(repo): binding-authority helper, listing identity checks, and refusal rate limit"
date: 2026-12-23
slug: fix-repo-connect-hardening-followups
branch: feat-one-shot-14374-14377-14373-repo-connect-hardening
issue: 14374
closes: [14374, 14377, 14373]
lane: cross-domain
type: fix
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(repo): binding-authority helper, listing identity checks, and refusal rate limit

## Enhancement Summary

**Deepened on:** 2026-12-23.

**Sections enhanced:** Overview, Research Reconciliation, Research Insights, Proposed Solution (all three issues), Attack Surface Enumeration, Precedent Diff, User-Brand Impact, Observability, Guard Contract, Domain Review, Implementation Phases, Test Scenarios, Acceptance Criteria, and Risks & Mitigations.

**Agents & skills consulted:**

- CTO binding technical rulings (`T1`–`T4` recorded in `decision-challenges.md`).
- CPO Domain Review & plan-time sign-off (`APPROVED WITH CONDITIONS`, Conditions 1–5 folded inline).
- CLO Legal Domain Review & `soleur:gdpr-gate` advisory audit (`CONDITIONAL PASS`, Conditions L1–L4 folded inline).
- Deepen-plan automated gates: Phase 4.4 (Precedent Diff), Phase 4.45 (Verify-the-Negative + Post-Edit Self-Audit), Phase 4.6 (`User-Brand Impact`), Phase 4.7 (`Observability` + `probe-verb-gate.sh`), Phase 4.8 (PAT check), Phase 4.9 (UI wireframe `.pen` check), Phase 4.11 (`scripts/lint-guard-contract.py`), Phase 4.12 (`Scope Check`), and `c4-count-parity.test.sh`.

### Key Improvements from Deepening

1. **Pre-existing rate limiter reconciled (#14373):** `apps/web-platform/server/repo-bind-rate-limit.ts` already ships a `5 req/min` per-`(route, userId)` burst limiter from PR #14324. Deepening identified that it permits up to 1,200 probes/hour across four routes and that `SlidingWindowCounter` lacked a non-consuming check; CTO T2 specifies a complementary cross-route per-user refusal limiter (`10 refusals / 15 min`, keyed on `userId`, using new `isLimited` / `record` / `retryAfterSeconds` methods on `SlidingWindowCounter`) that never charges non-refusal traffic.
2. **Raw-userId logging trap closed (CLO L1–L2):** `logRateLimitRejection(layer, key)` logs `key` verbatim to pino and Sentry breadcrumbs, and `mirrorToSentry` runs before pino's `renameUserIdToHash`. Every new/modified rejection log and breadcrumb uses `hashUserIdValue(userId)` / `hashUserIdValue(workspaceId)`.
3. **Client network-error and 429 fallthroughs closed (CPO Conditions 1–2, 5):** `app/(auth)/connect-repo/page.tsx` previously fell through to `github_redirect` ("Install GitHub App") not only on `200 { installed: false, reason: "ownership_verification_failed" }` but also on HTTP `5xx`/`429` and thrown network errors in `handleConnectExisting` and `handleCreateSubmit`. Both now clear stale error state and render retryable `FailedState`. Neutral 503 copy on `detect-installation` avoids referencing "this repository" before any repository is selected.
4. **Kind-isolation and zero-write guards extended (Guard 1 & Guard 2):** Placing `checkBindingAuthority`, `resolveMembershipInstallationIdsDetailed`, and `BINDING_AUTHORITY_DEADLINE_MS` in `server/reachable-installations.ts` keeps them inside Guard 1's existing zero-write `SCANNED_MODULES` with zero new runtime dependencies, and `CALL_NAMES` in `test/github-app-kind-isolation.test.ts` adds both new `AppKind`-scoped functions.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react

## Overview

This batches the three Wave 3B repo-connect hardening follow-up issues from PR #14353 (Ref #13980, Option 1 PR 2):

- **#14374 — Single binding-authority helper (`checkBindingAuthority`):** Extract `resolveMembershipInstallationIdsDetailed`, `BINDING_AUTHORITY_DEADLINE_MS = 20_000`, and `checkBindingAuthority` into `apps/web-platform/server/reachable-installations.ts`. Pass a membership-only input (`MembershipInstallationSet`) into `resolveOwningInstallationForRepoDetailed` so none of the four binding call sites (`app/api/repo/setup/route.ts`, `decideInstallationWriteForWorkspace`, `server/inngest/functions/cron-workspace-sync-health.ts`, and `scripts/recheck-repo-bindings.ts`) runs the per-org `findInstallationForLoginDetailed` GitHub scan on the shared 20 s deadline. Share one request-level deadline across `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace` on `install` and `detect-installation`. Drop `setup/route.ts`'s redundant empty-reachable `400` pre-check (CTO T3).
- **#14377 — Listing routes identity & retryable detect fault:** Route `app/api/repo/detect-installation/route.ts` and `app/api/repo/repos/route.ts` through `resolveGithubLoginForUser`, answering a degraded identity read (`{ ok: false }`) with `500` (`githubIdentityUnavailable()`) like `setup`. Surface `verifyInstallationOwnership` upstream faults (`status === 502`) on `detect-installation` as retryable `503` (`Retry-After: 30`, neutral installation-verification copy) instead of `200 { installed: false, reason: "ownership_verification_failed" }`. Update `app/(auth)/connect-repo/page.tsx` and `components/repo/use-reconnect.ts` so `5xx`/`429`/network faults on `detect-installation` and `repos` render retryable recovery instead of falling through to `github_redirect` ("Install GitHub App") (CTO T4, CPO Conditions 1–3, 5).
- **#14373 — Per-user refusal rate limit & response-shape residuals:** Add a dedicated cross-route per-user refusal limiter (`10 refusals / 15 min`, keyed on `userId`) in `apps/web-platform/server/repo-bind-rate-limit.ts` alongside the existing `5 req/min` per-route burst limiter, using non-consuming `isLimited`/`record`/`retryAfterSeconds` methods on `SlidingWindowCounter` (CTO T2, CLO L1). Keep `verifyInstallationOwnership` upstream faults on `POST /api/repo/install` as HTTP `502` with `Retry-After: 30` (never collapsing them into `403 installation_not_bound`, which triggers Beta-ineligibility UI — CTO T1, CPO Condition 4).

**Operator constraints (non-negotiable):**

- Public PRs, issues, plans, code comments, tests, logs, and CLI outputs stay strictly neutral: never record historical binding counts, private binding identifiers, or non-public repository names.
- Do not widen `DOGFOOD_ACCOUNT_IDS`.
- Keep `docs/legal/*`, `knowledge-base/legal/*`, and `P-4` untouched.
- Zero cross-App credential fallback (`"customer"` remains isolated from `"ops"`).

## Research Reconciliation — Brief vs. Codebase

| Brief / issue claim | Codebase reality at HEAD | Plan response |
|---|---|---|
| #14373 asks for "a per-user rate limit on repo-connect refusals" | `apps/web-platform/server/repo-bind-rate-limit.ts` already ships a `5 req/min` per-`(route, userId)` burst limiter (`bindLimiter`, added in PR #14324), counting ALL requests per route (up to 1,200 probes/hour across 4 routes). `SlidingWindowCounter` only has consuming `isAllowed(key)`. | CTO T2: keep `bindLimiter` intact for burst protection and add a dedicated cross-route per-user refusal limiter (`10 refusals / 15 min` keyed on `userId`) backed by new non-consuming `isLimited`, `record`, and `retryAfterSeconds` methods on `SlidingWindowCounter`. |
| #14374 says the four call sites assemble login + reachable set + `resolveOwningInstallationForRepoDetailed` + switch | Confirmed in `setup/route.ts`, `decideInstallationWriteForWorkspace`, `cron-workspace-sync-health.ts`, and `recheck-repo-bindings.ts`. In addition, PR #14324 added the `"customer"` `AppKind` argument and `installation-not-bound` outcome across all four sites, and `setup/route.ts:171-189` has an empty-reachable `400` pre-check. | CTO T3: `checkBindingAuthority` takes `kind: AppKind` and membership-only input (`resolveMembershipInstallationIdsDetailed`), returns a closed 7-variant union preserving `covered-probe` classification, and `setup/route.ts` drops the redundant `400` pre-check so uncovered repos return uniform `403 installation_not_bound`. |
| #14377 asks to surface verification faults on detect as retryable instead of "app not installed" | `detect-installation/route.ts:225-240` returns `200 { installed: false, reason: "ownership_verification_failed" }`, AND `app/(auth)/connect-repo/page.tsx:728-765, 846-895` falls through on ANY `!res.ok` or thrown `fetch` error to `setState("github_redirect")` ("Install GitHub App"). | CTO T4 + CPO Conditions 1–3, 5: return `503` (`Retry-After: 30`, neutral installation-verify copy) from `detect-installation`, `500` on identity fault from both `detect-installation` and `repos`, AND update `connect-repo/page.tsx` + `use-reconnect.ts` so `5xx`/`429`/network faults render retryable `FailedState` / `"retryable"` instead of `github_redirect`. |
| #14373 asks whether fault (502) and refusal (403) statuses should match on `/api/repo/install` | `install/route.ts:93` and `verifyInstallationOwnership:567` already refuse every unbound/unknown `installationId` with `403 installation_not_bound` BEFORE any GitHub fetch. Meanwhile `connect-repo/page.tsx:387` renders "Apply as a Beta Tester / remove the app" on `403 installation_not_bound`. | CTO T1 + CPO Condition 4: keep `502` on `/api/repo/install` for `verifyInstallationOwnership` upstream faults and add `Retry-After: 30`. Never collapse 502 into `403 installation_not_bound`. |
| Rate-limit rejection logging could reuse `logRateLimitRejection(layer, userId)` | `server/rate-limiter.ts:278` logs `key` verbatim to pino and Sentry breadcrumbs without hashing, and `logger.ts` `mirrorToSentry` fires before pino's `formatters.log` renames `userId`. | CLO L1–L2: pass `hashUserIdValue(userId)` as `key` to `logRateLimitRejection` and emit `userIdHash` / `workspaceIdHash` on all new/modified warn/error logs and Sentry breadcrumbs. |
| `recheck-repo-bindings.ts` Guard 1 pins its exact imports and resolver call | `test/recheck-repo-bindings.test.ts:25-46, 136-152` allowlists imports and scans `server/github-login.ts` + `server/reachable-installations.ts` for zero writes and asserts `callsResolver`. | Place `checkBindingAuthority` and `BINDING_AUTHORITY_DEADLINE_MS` in `server/reachable-installations.ts` (already in `SCANNED_MODULES`), update Guard 1's allowlist + `callsResolver` to `checkBindingAuthority`, and add both new `AppKind` exports to `CALL_NAMES` in `test/github-app-kind-isolation.test.ts`. |

## Research Insights

### Premise Validation (Phase 0.6)

- Issues `#14374`, `#14377`, `#14373`, and Epic `#13980` are all `OPEN` on GitHub (`gh issue view` verified 2026-12-23).
- Collision pre-check (`collision-precheck.sh` on `14374`, `14377`, `14373`): returned only our own draft PR `#14591` (`headRefName: feat-one-shot-14374-14377-14373-repo-connect-hardening`, `foreign=none`). Zero foreign collisions.
- All cited source files, tests, helpers, and committed wireframe (`knowledge-base/product/design/onboarding/connect-repo.pen`) exist on HEAD.
- ADR corpus checked (`ADR-044`, `ADR-068`, `ADR-029`, `nfr-register.md`): no rejected alternative conflicts with this plan. C4 count parity verified green (`bash plugins/soleur/test/c4-count-parity.test.sh` -> 13/13 passed).

### Property List (Phase 0.6b)

- **P1 (Single binding authority):** Every binding-authority check across `setup/route.ts`, `decideInstallationWriteForWorkspace`, `cron-workspace-sync-health.ts`, and `recheck-repo-bindings.ts` flows through one `checkBindingAuthority` helper returning a closed union, using only workspace-membership installation IDs (never a per-org login scan) and one shared 20 s deadline per request/check.
- **P2 (Preserve fault classification at shared boundary):** `checkBindingAuthority` preserves `indeterminate/covered-probe` and `identity-unavailable` distinctly so caller-facing routes collapse `covered-probe` to uniform `403` while non-caller consumers (cron backfill, re-check script) treat all indeterminate stages as transient.
- **P3 (Fail-closed listing identity reads):** `POST /api/repo/detect-installation` and `GET /api/repo/repos` resolve the caller's GitHub login via `resolveGithubLoginForUser` and return `500` (`githubIdentityUnavailable()`) on `{ ok: false }` instead of reading a degraded lookup as "no GitHub identity".
- **P4 (Retryable detect/listing fault UX):** An upstream `verifyInstallationOwnership` fault on `detect-installation` returns retryable `503` (`Retry-After: 30`, neutral installation-verify copy), and interactive client flows (`connect-repo/page.tsx`, `use-reconnect.ts` with `options`) render retryable recovery on `5xx`/`429`/network errors instead of falling through to "Install GitHub App" (`github_redirect`).
- **P5 (Bounded sustained refusal probing):** A per-user cross-route refusal limiter (`10 refusals / 15 min`, in-memory `SlidingWindowCounter`) blocks repeated security/authorization refusals across `setup`, `install`, `detect-installation`, and `create` with `429` + dynamic `Retry-After` before any GitHub/DB probe, without charging non-refusal traffic or emitting raw `userId` in logs/Sentry.
- **P6 (Truthful install outage recovery):** `POST /api/repo/install` retains HTTP `502` (`Retry-After: 30`) on `verifyInstallationOwnership` upstream faults so legitimate bound customers are never misrouted to Beta-ineligibility copy during a GitHub outage.
- **P7 (Zero-write & App-kind isolation invariants preserved):** `scripts/recheck-repo-bindings.ts` remains proven read-only by Guard 1 (including `checkBindingAuthority`), and `github-app-kind-isolation.test.ts` pins `"customer"` / `"ops"` isolation on all new `AppKind` helpers.

### Cut List (Phase 0.6b)

| Mechanism | Property it aimed at | Why cut / what already covers it |
|---|---|---|
| New Supabase Postgres table for refusal rate-limit counts | P5 | Cut (CTO T2): single-instance / host-sticky ADR-068 D0 deployment already uses in-memory `SlidingWindowCounter` + `startPruneInterval` across all sibling HTTP rate limiters (`rate-limiter.ts`, `with-user-rate-limit.ts`, `workstream-write-throttle.ts`, `repo-bind-rate-limit.ts`). Avoids migration + hot-path WAL writes. |
| Collapsing `verifyInstallationOwnership` 502 into 403 `installation_not_bound` on `/api/repo/install` | P6 / residual status uniformity | Cut (CTO T1, CPO Condition 4): `customerBindingErrorCode` + `assertInstallationKindAllowed` already refuse every unbound/unknown `installationId` with `403` before any GitHub call; collapsing 502→403 falsely renders Beta-ineligibility copy to bound customers during GitHub outages. |
| Fixed response-time floor (artificial sleep) on refusals | Timing-oracle mitigation | Cut (#14373 explicit note + PR #14353 G8): the slowest path includes the deliberate 404 retry for Start Fresh; P5 (per-user refusal rate limit) bounds probing without adding multi-second latency to every refusal. |
| Separate `server/binding-authority.ts` file outside `server/reachable-installations.ts` | P1 | Cut: placing `checkBindingAuthority` and `BINDING_AUTHORITY_DEADLINE_MS` directly in `server/reachable-installations.ts` keeps them inside Guard 1's existing `SCANNED_MODULES` with zero new runtime dependencies or module-graph churn. |
| New custom UI screen or new `.pen` wireframe for retryable detect error | P4 | Cut (CPO review): existing `FailedState` (`errorCode: null`) and `useReconnect` (`"retryable"`) plus committed `knowledge-base/product/design/onboarding/connect-repo.pen` already cover the retryable failure UX without new layout surfaces. |
| Removing `resolveReachableInstallationIds` / `resolveReachableInstallationIdsDetailed` | P1 | Cut: listing routes (`detect-installation`, `repos`) still legitimately need `resolveReachableInstallationIds` (personal + membership union) to list repositories; only the four binding-authority callers switch to membership-only `checkBindingAuthority`. |

### Institutional Learnings Applied

- `knowledge-base/project/learnings/logic-errors/2026-12-18-classify-faults-in-the-shared-resolver-answer-them-at-the-route.md`: Keep `covered-probe` distinct inside `checkBindingAuthority`; collapse to uniform `403` only at caller-facing route boundaries (`setup`, `decideInstallationWriteForWorkspace`), while cron backfill and `recheck-repo-bindings.ts` treat it as transient.
- `knowledge-base/project/learnings/2026-12-17-a-degraded-identity-read-must-not-read-as-no-identity.md`: Both `users` query errors and GoTrue errors with no stored fallback must return `{ ok: false }` → `500`, never `login: null`.
- `knowledge-base/project/learnings/best-practices/2026-06-05-helper-datasource-migration-must-sweep-route-level-test-mocks.md`: Every test file mocking `@/server/reachable-installations` (`setup-route-install-resolution.test.ts`, `setup-route-connect-block.test.ts`, `setup-route-health-scanner.test.ts`, `setup-route-quiet-window.test.ts`, `detect-installation-fallback.test.ts`, `install-route-handler.test.ts`, `repo-connect-decide-installation-write.test.ts`, `cron-workspace-sync-health.test.ts`, `recheck-repo-bindings.test.ts`) is inventoried in `## Files to Edit`.
- `knowledge-base/project/learnings/2026-05-05-defense-relaxation-must-name-new-ceiling.md`: Dropping `setup/route.ts`'s 400 pre-check tightens uniformity (400 → 403) and every test asserting the old 400 pre-check (`setup-route-install-resolution.test.ts`) and old network-fallthrough (`connect-repo-page.test.tsx`) is enumerated for update.
- `apps/web-platform/server/logger.ts` (`mirrorToSentry` ordering) & `server/observability.ts` (`reportSilentFallback(null, ...)` message path): Pass `null` as first argument when Sentry tags must survive pino dedup, and hash user/workspace IDs via `hashUserIdValue` before passing to `logRateLimitRejection` or `Sentry.addBreadcrumb`.

## Open Code-Review Overlap

Queried open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) against all planned file paths:

- **#3739** (`review: extract reportSilentFallbackWithUser helper`, mentions `app/api/repo/setup/route.ts`): **Acknowledge** — unrelated Sentry scope-wrapper refactor across 11 routes; does not overlap with binding-authority extraction or refusal rate limiting.
- **#2246** (`refactor(kb): low-severity polish from PR #2235 review`, mentions `server/github-app.ts`): **Acknowledge** — unrelated legacy KB polish; our touch to `server/github-app.ts` is strictly adding optional `signal?: AbortSignal` to `verifyInstallationOwnership`.

## Files to Edit

### Production Files (16 files)

1. `apps/web-platform/server/reachable-installations.ts` — Add `BINDING_AUTHORITY_DEADLINE_MS = 20_000`, `MembershipInstallationSet`, `resolveMembershipInstallationIdsDetailed`, `BindingAuthorityOutcome`, and `checkBindingAuthority`; accept `MembershipInstallationSet` (or superset `ReachableSet`) in `resolveOwningInstallationForRepoDetailed`.
2. `apps/web-platform/server/covered-probe.ts` — Widen `isCoveredProbeFault` type parameter from `OwningInstallationOutcome` to `BindingAuthorityOutcome`.
3. `apps/web-platform/.env.example` — Document optional `REPO_CONNECT_REFUSAL_WINDOW_MS` / `REPO_CONNECT_REFUSAL_MAX` fail-closed defaults.
4. `apps/web-platform/server/rate-limiter.ts` — Add private compaction helper plus non-consuming `isLimited(key)`, bounded `record(key)`, and `retryAfterSeconds(key)` on `SlidingWindowCounter`; attach `data: extra` to rate-limit Sentry breadcrumbs.
5. `apps/web-platform/server/repo-bind-rate-limit.ts` — Add `globalThis`-anchored cross-route per-user refusal `SlidingWindowCounter` (`10` refusals / `15 * 60_000` ms, `startPruneInterval`), `repoRefusalRateLimited(route, userId)`, `recordRepoConnectRefusal(userId)`, `repoRefusalRateLimitResponse(userId)`, and update `_resetRepoBindRateLimitsForTesting()` to reset both limiters; log rejections via `logRateLimitRejection("repo-connect-refusal", hashUserIdValue(userId), { route, userIdHash, retryAfterSeconds })`.
6. `apps/web-platform/server/repo-connect-responses.ts` — Re-export `BINDING_AUTHORITY_DEADLINE_MS` as `REPO_ACCESS_CHECK_DEADLINE_MS` and refusal limiter helpers; add `REPO_INSTALL_VERIFY_UNAVAILABLE_ERROR`, `repoInstallVerifyUnavailable()` (503, `Retry-After: 30`, no duplicate Sentry report), and exhaustive `isSecurityRepoConnectRefusal`; refactor `decideInstallationWriteForWorkspace` to call `checkBindingAuthority` with optional `signal?: AbortSignal`.
7. `apps/web-platform/server/github-app.ts` — Add optional `signal?: AbortSignal` parameter to `verifyInstallationOwnership` and thread it into `assertInstallationKindAllowed`, `getInstallationDetails`, `generateInstallationToken`, and `probeOrgMembership` (zero PII logged on abort; CLO L4).
8. `apps/web-platform/app/api/repo/setup/route.ts` — Enforce `repoRefusalRateLimited("setup", user.id)` before `repoBindRateLimited`; replace manual login + reachable-set + `400` pre-check + resolver block with `checkBindingAuthority("customer", ...)`; call `recordRepoConnectRefusal(user.id)` on security refusals (`no-write`, `not-visible`, `installation-not-bound`, collapsed `covered-probe`, write-boundary `InstallationNotBoundError`).
9. `apps/web-platform/app/api/repo/install/route.ts` — Enforce `repoRefusalRateLimited("install", userId)` before `repoBindRateLimited`; create ONE request-level `deadline = AbortSignal.timeout(REPO_ACCESS_CHECK_DEADLINE_MS)` and pass it into `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace`; add `Retry-After: 30` on `verifyInstallationOwnership` `502` (CTO T1); call `recordRepoConnectRefusal(userId)` on security refusals (`customerBindingErrorCode`, `verifyInstallationOwnership` 403, `decideInstallationWriteForWorkspace` binding refusals, write-boundary `InstallationNotBoundError`); emit `userIdHash` on modified warn/error logs (CLO L2).
10. `apps/web-platform/app/api/repo/detect-installation/route.ts` — Enforce `repoRefusalRateLimited("detect", userId)` before `repoBindRateLimited`; replace raw `users.github_username` + `resolveGithubLogin` with `resolveGithubLoginForUser(serviceClient, userId, "repo-detect")` returning `githubIdentityUnavailable()` (500) on `!identity.ok` while preserving `200 { installed: false, reason: "no_github_identity" }` on `identity.ok && !identity.login` (CTO T4, CPO Condition 3); create ONE request-level `deadline` and pass it + `identity` into `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace`; return `repoInstallVerifyUnavailable()` (`503`, `Retry-After: 30`) when `verifyInstallationOwnership` returns `status === 502` or `decideInstallationWriteForWorkspace` expires on `deadline`; call `recordRepoConnectRefusal(userId)` on security refusals (including `boundReachable.length === 0` after `reachable.length > 0`); emit `userIdHash` on modified logs (CLO L2).
11. `apps/web-platform/app/api/repo/repos/route.ts` — Replace raw `users.github_username` + `resolveGithubLogin` with `resolveGithubLoginForUser(serviceClient, userId, "repo-repos")`, returning `githubIdentityUnavailable()` (500) on `!identity.ok` and passing `identity.login` (nullable) to `resolveReachableInstallationIds` (CTO T4).
12. `apps/web-platform/app/api/repo/create/route.ts` — Enforce `repoRefusalRateLimited("create", userId)` before `repoBindRateLimited`; call `recordRepoConnectRefusal(userId)` on security refusals (`customerBindingErrorCode`, `create-denied`, write/API `InstallationNotBoundError`, never on `identity-required` or `repoCreateUnavailable`).
13. `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts` — Refactor `decideArm1Reconcile` to call `checkBindingAuthority("customer", ...)` (dropping local `ARM1_CHECK_DEADLINE_MS` and manual login + reachable + resolver sequence); emit `workspaceIdHash: hashUserIdValue(workspaceId)` in `addInstallationNotBoundBreadcrumb` (CLO L2).
14. `apps/web-platform/scripts/recheck-repo-bindings.ts` — Refactor `checkOwner` to call `deps.checkBindingAuthority("customer", ...)` (dropping local `CHECK_DEADLINE_MS` and manual login + reachable + resolver sequence; preserving all CLO L3 privacy/exit-code invariants).
15. `apps/web-platform/app/(auth)/connect-repo/page.tsx` — In `handleConnectExisting` and `handleCreateSubmit`, treat HTTP `>= 500`, `429` (including `Retry-After` wait copy and `/api/repo/create` `429`), and thrown `fetch` errors as retryable failures: clear `setSetupErrorCode(null)` + `setExistingWorkspaceId(null)`, narrow string error messages, and transition to `setState("failed")` instead of falling through to `github_redirect` (CTO T4, CPO Condition 1). Keep passive on-mount auto-detect staying on `choose`.
16. `apps/web-platform/components/repo/use-reconnect.ts` — On `res.status >= 500 || res.status === 429` or thrown network error from `/api/repo/detect-installation`, when `options` is provided (Settings card), log appropriately, call `setResetupError("retryable")`, and return without redirecting; preserve `redirectToConnectRepo()` when `options` is omitted (CPO Condition 2). In `attemptResetup`, skip `reportSilentFallback` on HTTP `429` while still calling `handlers.onResetupError("retryable")`.

### Test Files (17 files)

15. `apps/web-platform/test/reachable-installations.test.ts` — Unit tests for `resolveMembershipInstallationIdsDetailed` and `checkBindingAuthority` (all 7 closed-union outcomes, membership-only input never invokes `findInstallationForLoginDetailed`, case-insensitive owner/repo lowercasing, pre-resolved `identity` reuse, shared `signal` / `BINDING_AUTHORITY_DEADLINE_MS` expiry, `covered-probe` preserved).
16. `apps/web-platform/test/repo-bind-rate-limit.test.ts` — Unit tests for `SlidingWindowCounter` non-consuming `isLimited`/`record`/`retryAfterSeconds`, cross-route per-user refusal cap (`10 / 15 min`), non-refusal traffic never consuming quota, dynamic `Retry-After`, user isolation, and hashed `logRateLimitRejection` key (zero raw `userId`).
17. `apps/web-platform/test/repo-connect-decide-installation-write.test.ts` — Update mocks/tests for `decideInstallationWriteForWorkspace` delegating to `checkBindingAuthority` with optional `signal`.
18. `apps/web-platform/test/setup-route-install-resolution.test.ts` — Update mocks to `checkBindingAuthority`, replace the 3 old empty-reachable `400` pre-check tests with membership-only `not-visible` → `403` and `membership-degraded` → `503` assertions, add refusal rate-limit enforcement + non-consumption tests.
19. `apps/web-platform/test/setup-route-connect-block.test.ts` — Update `@/server/reachable-installations` mock to include `checkBindingAuthority` (sweep per 2026-06-05 learning).
20. `apps/web-platform/test/setup-route-health-scanner.test.ts` — Update `@/server/reachable-installations` mock to include `checkBindingAuthority`.
21. `apps/web-platform/test/setup-route-quiet-window.test.ts` — Update `@/server/reachable-installations` mock to include `checkBindingAuthority`.
22. `apps/web-platform/test/install-route-handler.test.ts` — Assert `Retry-After: 30` on `502` verification fault, single shared `AbortSignal` threaded into `verifyInstallationOwnership` + `decideInstallationWriteForWorkspace`, cross-route refusal rate limit recording and 429 blocking, and `checkBindingAuthority` mock update.
23. `apps/web-platform/test/detect-installation-fallback.test.ts` — Assert `500` on degraded identity read (`!identity.ok`), preserved `200 { installed: false, reason: "no_github_identity" }` on `login: null`, `503` (`Retry-After: 30`, neutral copy, zero duplicate Sentry report) on `verifyInstallationOwnership` 502 fault, single shared deadline, refusal rate limit recording/429, and `checkBindingAuthority` mock update.
24. `apps/web-platform/test/repos-route-reachable.test.ts` — Assert `500` (`githubIdentityUnavailable()`) on degraded `users` or GoTrue identity read, and preserved nullable login behavior for team-workspace membership listing.
25. `apps/web-platform/test/recheck-repo-bindings.test.ts` — Update Guard 1 (`SCRIPT_IMPORT_ALLOWLIST`, `callsResolver`) for `checkBindingAuthority` and update `main()` behavioral tests (including `installation-not-bound` and `covered-probe` transient handling).
26. `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts` — Update arm-1 mocks/assertions for `checkBindingAuthority` and hashed `workspaceIdHash` in `addInstallationNotBoundBreadcrumb`.
27. `apps/web-platform/test/github-app-kind-isolation.test.ts` — Add `"checkBindingAuthority"` and `"resolveMembershipInstallationIdsDetailed"` to `CALL_NAMES` (Guard 2).
28. `apps/web-platform/test/connect-repo-page.test.tsx` — Update network-error test and add tests for `500`/`503`/`429`/network error on `/api/repo/repos` and `/api/repo/detect-installation` in `handleConnectExisting` and `handleCreateSubmit` rendering retryable `FailedState` (never `github_redirect`), while passive mount stays on `choose`.
29. `apps/web-platform/test/components/repo/use-reconnect.test.tsx` — Add tests for `503`/`500`/`429`/network error on `detect-installation` with `options` setting `resetupError === "retryable"` without redirecting, without `options` redirecting to `/connect-repo`, and `429` on `setup` skipping `reportSilentFallback`.

### Files to Create

None.

## Proposed Solution

### 1. Shared Binding Authority (`#14374`) — `apps/web-platform/server/reachable-installations.ts`

```ts
/** One deadline shared by every GitHub check of a single binding check (R3, #14374). */
export const BINDING_AUTHORITY_DEADLINE_MS = 20_000;

export type MembershipInstallationSet = {
  membershipIds: number[];
  membershipDegraded: boolean;
};

export type BindingAuthorityOutcome =
  | { outcome: "owned"; installId: number }
  | { outcome: "installation-not-bound" }
  | { outcome: "no-write" }
  | { outcome: "not-visible" }
  | { outcome: "identity-required" }
  | { outcome: "identity-unavailable" }
  | { outcome: "indeterminate"; stage: IndeterminateStage };
```

- **`resolveMembershipInstallationIdsDetailed(kind, service, userId)`**: extracts branch `(b)` of `resolveReachableInstallationIdsDetailed` (customer `workspace_members` query scoped by `.eq("user_id", userId)`, ops returns empty clean set). `resolveReachableInstallationIdsDetailed` delegates branch `(b)` to it so there is zero duplicated query logic.
- **`resolveOwningInstallationForRepoDetailed(kind, args)`**: narrows `args.reachable` from `ReachableSet` to `MembershipInstallationSet` (backwards-compatible with `ReachableSet` via structural typing, since `ReachableSet` is a strict superset!).
- **`checkBindingAuthority(kind, args)`**:
  - `args`: `{ service, userId, owner, repo, feature, identity?: GithubLoginForUserResult, signal?: AbortSignal }`.
  - Steps:
    1. Resolve caller login via `args.identity ?? await resolveGithubLoginForUser(service, userId, feature)`. If `!identity.ok` → `{ outcome: "identity-unavailable" }`. If `!identity.login` → `{ outcome: "identity-required" }`.
    2. Use caller-supplied `args.signal` or create `AbortSignal.timeout(BINDING_AUTHORITY_DEADLINE_MS)`. If already aborted → `{ outcome: "indeterminate", stage: "deadline" }`.
    3. Read `membership = await resolveMembershipInstallationIdsDetailed(kind, service, userId)` (never calls `findInstallationForLoginDetailed`).
    4. Call `resolveOwningInstallationForRepoDetailed(kind, { reachable: membership, owner: owner.toLowerCase(), repo: repo.toLowerCase(), callerLogin: identity.login, signal })` and return its outcome directly.
  - **Crucial invariant (2026-12-18 learning):** `checkBindingAuthority` NEVER collapses `indeterminate/covered-probe`. Caller-facing routes (`setup/route.ts`, `decideInstallationWriteForWorkspace`) collapse `isCoveredProbeFault(outcome)` to uniform refusal + Sentry report; non-caller consumers (`cron-workspace-sync-health.ts`, `recheck-repo-bindings.ts`) treat it as transient.

**Four call-site migrations:**

1. `app/api/repo/setup/route.ts`: after `parseGithubOwnerRepoStrict`, call `checkBindingAuthority("customer", { service: serviceClient, userId: user.id, owner: parsedRepo.owner, repo: parsedRepo.repo, feature: "repo-setup" })`. Exhaustive `switch` over all 7 variants; drop the redundant `resolveReachableInstallationIdsDetailed` + `400` pre-check (CTO T3).
2. `server/repo-connect-responses.ts` (`decideInstallationWriteForWorkspace`): accept optional `signal?: AbortSignal`; after `workspaces.repo_url` read and `parseGithubOwnerRepoStrict`, call `checkBindingAuthority("customer", { service, userId, owner: parsed.owner, repo: parsed.repo, feature, identity: args.identity, signal: args.signal })`. Map `identity-unavailable` → `{ kind: "indeterminate", stage: "identity" }`, `identity-required` → `{ kind: "refuse", outcome: "identity-required" }`, `covered-probe` → Sentry report + `{ kind: "refuse", outcome: "not-visible" }`.
3. `server/inngest/functions/cron-workspace-sync-health.ts` (`decideArm1Reconcile`): after `!isSolo` and `parseGithubOwnerRepoStrict`, call `checkBindingAuthority("customer", { service, userId: finding.workspaceId, owner: parsed.owner, repo: parsed.repo, feature: SENTRY_FEATURE })`. Drop `ARM1_CHECK_DEADLINE_MS`.
4. `scripts/recheck-repo-bindings.ts` (`checkOwner`): inject `checkBindingAuthority` in `RecheckDeps` (replacing `resolveGithubLoginForUser`, `resolveReachableInstallationIdsDetailed`, and `resolveOwningInstallationForRepoDetailed`); call `deps.checkBindingAuthority("customer", { service, userId: ownerId, owner, repo, feature: LOGIN_FEATURE })`. Drop `CHECK_DEADLINE_MS`.

**One deadline per request on `install` and `detect-installation`:**

- Add optional `signal?: AbortSignal` to `verifyInstallationOwnership(kind, installationId, expectedLogin, signal?)` in `server/github-app.ts` and thread it into `getInstallationDetails(kind, installationId, { signal })`, `generateInstallationToken(kind, installationId, { signal })`, and `probeOrgMembership(account.login, expectedLogin, token, signal)`.
- In `install/route.ts` and `detect-installation/route.ts`, create ONE `const deadline = AbortSignal.timeout(REPO_ACCESS_CHECK_DEADLINE_MS)` before `verifyInstallationOwnership` and pass that same `deadline` into both `verifyInstallationOwnership(..., deadline)` and `decideInstallationWriteForWorkspace({ ..., signal: deadline })`.

### 2. Listing Routes Identity & Retryable Detect Fault (`#14377`)

- **`GET /api/repo/repos` (`app/api/repo/repos/route.ts`):**
  - Replace direct `users.select("github_username")` + `resolveGithubLogin` with `const identity = await resolveGithubLoginForUser(serviceClient, userId, "repo-repos")`.
  - If `!identity.ok`, return `githubIdentityUnavailable()` (`500 { error: "Failed to resolve GitHub identity" }`).
  - Pass `identity.login` (which may be `null` for a team member with no personal GitHub login) into `resolveReachableInstallationIds("customer", serviceClient, userId, identity.login)`.
- **`POST /api/repo/detect-installation` (`app/api/repo/detect-installation/route.ts`):**
  - Replace direct `users.select("github_username")` + `resolveGithubLogin` with `const identity = await resolveGithubLoginForUser(serviceClient, userId, "repo-detect")`.
  - If `!identity.ok`, return `githubIdentityUnavailable()` (`500`).
  - Keep `storedInstallationId` short-circuit (passing `identity.login`) and keep `if (!githubLogin) return NextResponse.json({ installed: false, reason: "no_github_identity" })` (CPO Condition 3 — keeps passive mount non-intrusive).
  - Thread `identity` into `decideInstallationWriteForWorkspace({ ..., identity, signal: deadline })` (eliminating duplicate `users` + GoTrue lookups).
  - When `!verification.verified`:
    - If `verification.status === 403`: record refusal (`recordRepoConnectRefusal(userId)`), log with `userIdHash`, return `200 { installed: false, reason: INSTALLATION_NOT_BOUND_CODE }`.
    - If `verification.status === 502`: log with `userIdHash` (no duplicate `reportSilentFallback`, already reported inside `verifyInstallationOwnership`), return `repoInstallVerifyUnavailable()` → HTTP `503`, `Retry-After: 30`, `{ error: "We couldn't verify your GitHub App installation with GitHub just now. Nothing was changed. Try again in a minute." }` (CTO T4, CPO Condition 5).
- **Client handling (`app/(auth)/connect-repo/page.tsx` & `components/repo/use-reconnect.ts`):**
  - In `connect-repo/page.tsx`:
    - Helper `showRetryableError(message?: string | null)` clears `setSetupErrorCode(null)` and `setExistingWorkspaceId(null)`, sets `setSetupError(message ?? null)`, and calls `setState("failed")` (reuses existing generic retryable `FailedState` with "Try Again" + "GitHub Status Page").
    - In `handleConnectExisting`: if `/api/repo/repos` returns `res.status >= 500 || res.status === 429`, call `showRetryableError(reposError?.error)` and return (do NOT fall through to `detect-installation` or `github_redirect`). If `/api/repo/detect-installation` returns `detectRes.status >= 500 || detectRes.status === 429`, call `showRetryableError(detectData?.error)` and return. In the `catch` block (network/timeout error), call `showRetryableError(null)` and return instead of falling through to `github_redirect` (CPO Condition 1).
    - In `handleCreateSubmit`: if `/api/repo/detect-installation` returns `detectRes.status >= 500 || detectRes.status === 429`, call `showRetryableError(detectData?.error)` and return. In the `catch` block, call `showRetryableError(null)` and return instead of falling through to `github_redirect` (CPO Condition 1).
    - Passive on-mount auto-detect (`useEffect`) keeps `if (!res.ok) return;` so passive mount stays calm on `choose`.
  - In `components/repo/use-reconnect.ts`:
    - When `/api/repo/detect-installation` returns `res.status >= 500 || res.status === 429`: if `options` is provided, emit `warnSilentFallback` (for `>= 500`; skip noisy Sentry warning on expected `429`), call `setResetupError("retryable")`, and return without redirecting. If `options` is omitted, preserve `redirectToConnectRepo()` so no surface becomes a dead button (CPO Condition 2). Same split in the `catch` block (`reportSilentFallback` + `setResetupError("retryable")` when `options` is provided, else redirect).
    - In `attemptResetup`: if `/api/repo/setup` returns `429`, call `handlers.onResetupError("retryable")` and return `true` without `reportSilentFallback` (CPO polish).

### 3. Per-User Refusal Rate Limit & Install Fault Status (`#14373`)

- **Install fault status (CTO T1, CPO Condition 4):**
  - Keep `POST /api/repo/install` returning HTTP `502` `{ error: verification.error }` on `verifyInstallationOwnership` upstream faults (`status === 502`), adding `headers: { "Retry-After": REPO_ACCESS_RETRY_AFTER_SECONDS }` (`"30"`). Do NOT collapse to `403 installation_not_bound`.
- **Non-consuming `SlidingWindowCounter` methods (`apps/web-platform/server/rate-limiter.ts`):**
  - Extract private `compact(key, now): number[] | undefined` used by `isAllowed`, `isLimited`, `record`, `retryAfterSeconds`, and `prune`.
  - `isLimited(key)`: compacts active timestamps without inserting; returns `timestamps.length >= this.config.maxRequests`.
  - `record(key)`: compacts active timestamps and pushes `now`.
  - `retryAfterSeconds(key)`: compacts active timestamps; if empty returns `1`; else `Math.min(Math.ceil(this.config.windowMs / 1000), Math.max(1, Math.ceil((timestamps[0] + this.config.windowMs - now) / 1000)))`.
- **Cross-route per-user refusal limiter (`apps/web-platform/server/repo-bind-rate-limit.ts`):**
  - Keep `bindLimiter` (`5 req/min` per `${route}:${userId}`) unchanged.
  - Add `refusalLimiter = new SlidingWindowCounter({ windowMs: REPO_REFUSAL_WINDOW_MS, maxRequests: REPO_REFUSAL_MAX_PER_WINDOW })` with fail-closed defaults `900_000` (15 min) and `10` (env-overridable via `REPO_CONNECT_REFUSAL_WINDOW_MS` / `REPO_CONNECT_REFUSAL_MAX`, ignoring non-finite or `<= 0` values) and `startPruneInterval(refusalLimiter)`.
  - `repoRefusalRateLimited(route: string, userId: string): boolean`: checks `refusalLimiter.isLimited(userId)` (cross-route key = `userId` only); when limited, calls `logRateLimitRejection("repo-connect-refusal", hashUserIdValue(userId), { route })` (CLO L1 — NEVER raw `userId`!) and returns `true`.
  - `recordRepoConnectRefusal(userId: string): void`: calls `refusalLimiter.record(userId)`.
  - `repoRefusalRateLimitResponse(userId: string): NextResponse`: returns HTTP `429` `{ error: "Too many requests. Please wait before trying again." }` with `Retry-After: String(refusalLimiter.retryAfterSeconds(userId))` (clamped `[1, 900]`).
  - `_resetRepoBindRateLimitsForTesting()`: resets both `bindLimiter` and `refusalLimiter`.
- **Exact refusal accounting matrix (one count per refused request, zero false charges):**
  - **Checked upfront** (immediately after auth, alongside `repoBindRateLimited`, before any DB/GitHub call) on: `POST /api/repo/setup`, `POST /api/repo/install`, `POST /api/repo/detect-installation`, `POST /api/repo/create`.
  - **Recorded (`recordRepoConnectRefusal(userId)`) ONLY on security/authorization refusals:**
    - `setup`: `no-write`, `not-visible`, `installation-not-bound`, collapsed `covered-probe` refusal, write-boundary `InstallationNotBoundError`.
    - `install`: `customerBindingErrorCode`, `verifyInstallationOwnership` 403, `decideInstallationWriteForWorkspace` binding refusals (`installation-not-bound`, `no-write`, `not-visible`, `other-installation`, collapsed `covered-probe`), write-boundary `InstallationNotBoundError`.
    - `detect-installation`: `customerBindingErrorCode` (stored or detected), `verifyInstallationOwnership` 403, `decideInstallationWriteForWorkspace` binding refusals (`installation-not-bound`, `no-write`, `not-visible`, `other-installation`, collapsed `covered-probe`), write-boundary `InstallationNotBoundError`, and `reachable.length > 0 && boundReachable.length === 0`.
    - `create`: `customerBindingErrorCode`, `create-denied`, write/API `InstallationNotBoundError`.
  - **NEVER recorded on:** `identity-required`, `unparseable-repo-url`, `2xx`, `400` validation, `409` connect-block/cloning-lock, `5xx` transient faults (`500`, `502`, `503`), `repoCreateUnavailable` (customer App design restriction), or `non-owner` workspace gate.

### Precedent Diff (Deepen-Plan Phase 4.4)

| Behavior | Codebase precedent | Planned shape | Diff / Justification |
|---|---|---|---|
| HTTP per-user sliding-window throttle | `server/repo-bind-rate-limit.ts` + `server/workstream/workstream-write-throttle.ts` (`SlidingWindowCounter` + `startPruneInterval` + `logRateLimitRejection`) | `refusalLimiter` in `server/repo-bind-rate-limit.ts` using `SlidingWindowCounter` + `startPruneInterval` + `logRateLimitRejection` | Adds non-consuming `isLimited`/`record`/`retryAfterSeconds` to `SlidingWindowCounter` so 2xx/5xx traffic does not consume refusal quota; passes `hashUserIdValue(userId)` instead of raw `userId` to `logRateLimitRejection` (strictly safer per CLO L1). |
| Per-request shared GitHub deadline | `app/api/repo/setup/route.ts:171` (`AbortSignal.timeout(REPO_ACCESS_CHECK_DEADLINE_MS)`) | One `BINDING_AUTHORITY_DEADLINE_MS = 20_000` in `server/reachable-installations.ts`, threaded through `checkBindingAuthority`, `decideInstallationWriteForWorkspace`, and `verifyInstallationOwnership` | Eliminates three duplicate `20_000` constants and extends the single-deadline invariant to cover `verifyInstallationOwnership` + binding check in `install` and `detect-installation`. |
| Identity read fault handling | `app/api/repo/setup/route.ts:159-166` (`resolveGithubLoginForUser` + `githubIdentityUnavailable()`) | Identical call in `detect-installation/route.ts` and `repos/route.ts` | Exact parity for `!identity.ok` (`500`); preserves `no_github_identity` on `detect-installation` and nullable login on `repos` for `identity.ok && !identity.login`. |

### Attack Surface Enumeration

All binding write sites remain gated by `checkBindingAuthority` (exact same four sites established in PR #14353):

| Site | Classification | Enforced controls after this PR |
|---|---|---|
| `app/api/repo/setup/route.ts` | Binding write | CSRF, auth, burst + refusal rate limit, quiet window, owner gate, `parseGithubOwnerRepoStrict`, `checkBindingAuthority` (membership-only, single 20 s deadline), `evaluateRepoConnect`, reap guard, cloning flip |
| `app/api/repo/install/route.ts` | Installation write (binding when `repo_url` set) | CSRF, auth, burst + refusal rate limit, `resolveGithubLoginForUser`, `customerBindingErrorCode`, single 20 s deadline across `verifyInstallationOwnership` (502 + `Retry-After: 30` on fault) + `decideInstallationWriteForWorkspace` (`checkBindingAuthority`), owner gate, conditional write |
| `app/api/repo/detect-installation/route.ts` | Listing + solo install write (binding when `repo_url` set) | CSRF, auth, burst + refusal rate limit, owner gate, `resolveGithubLoginForUser` (500 on fault), single 20 s deadline across `verifyInstallationOwnership` (503 on fault) + `decideInstallationWriteForWorkspace` (`checkBindingAuthority`), conditional write |
| `app/api/repo/repos/route.ts` | Listing only (zero writes) | Auth, `resolveGithubLoginForUser` (500 on fault), `resolveReachableInstallationIds`, `filterBoundInstallationIds` |
| `app/api/repo/create/route.ts` | Repo creation (zero workspace writes) | CSRF, auth, burst + refusal rate limit, quiet window, owner gate, `resolveGithubLoginForUser`, `customerBindingErrorCode`, `checkCallerCanCreateRepoUnder` |
| `server/inngest/functions/cron-workspace-sync-health.ts` (arm-1) | Solo NULL-install backfill | Solo check, `parseGithubOwnerRepoStrict`, `checkBindingAuthority` (preserves `covered-probe` as transient), conditional write |
| `scripts/recheck-repo-bindings.ts` | Read-only verification CLI | Guard 1 zero-write AST scan, `checkBindingAuthority` (preserves `covered-probe` as transient), fail-closed privacy preconditions |

### Architecture Decision (ADR/C4) Assessment

No new ADR or C4 diagram edit is required:

- **ADR check:** Preserves ADR-044's workspace-repo ownership boundary, ADR-068's host-sticky in-memory throttling posture, and ADR-029's pseudonymous telemetry boundary without reversing or extending any decision.
- **C4 completeness check (all three files read — `model.c4`, `views.c4`, `spec.c4`):**
  - External human actors: `founder` (already modeled).
  - External systems: `github`, `sentry`, `betterstack` (all already modeled).
  - Containers/stores: `platform.webapp.dashboard`, `platform.webapp.api`, `platform.infra.supabase`, `platform.infra.inngest` (all already modeled; zero new stores or network connections).
  - Actor-surface access relationships: unchanged (workspace Owner remains the sole binding principal).
  - Derived cardinalities verified via `bash plugins/soleur/test/c4-count-parity.test.sh`: `Passed: 13, Failed: 0`.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - A broken `checkBindingAuthority` migration or wrong outcome mapping could lock a legitimate workspace owner out of connecting or reconnecting their repository (or allow an unauthorized binding write on a team/solo workspace).
  - A broken `detect-installation` / `repos` fault path or `connect-repo/page.tsx` handler would send a design partner hitting a brief GitHub outage into a false "Install GitHub App" loop or false Beta-ineligibility refusal.
  - An over-eager refusal rate limit that charges `2xx`, `5xx`, or `identity-required` responses would lock a legitimate partner out of onboarding with `429` for 15 minutes.
- **If this leaks, the user's data / workflow is exposed via:**
  - A binding-authority regression could let an unauthorized principal bind a workspace to a repository they lack write access on, or let raw `userId` / `workspaceId` / `githubLogin` / `repoUrl` leak into Better Stack logs or Sentry breadcrumbs via `logRateLimitRejection` or `addInstallationNotBoundBreadcrumb`.
  - Without the cross-route refusal rate limit, an authenticated attacker could sustain up to 1,200 timing-oracle probes/hour across the four repo-connect endpoints.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A cross-tenant authorization bypass on repo-connect or a false Beta-ineligibility / lockout failure during a design partner's onboarding is a single-user trust failure, so `requires_cpo_signoff: true` and review-time `soleur:engineering:review:user-impact-reviewer` apply.

## Observability

```yaml
liveness_signal:
  what: "POST /api/repo/setup, /api/repo/install, /api/repo/detect-installation, /api/repo/create and GET /api/repo/repos served by web-platform; cron-workspace-sync-health Sentry cron monitor"
  cadence: "per-request (API routes) / daily (cron-workspace-sync-health)"
  alert_target: "Sentry web-platform project + Better Stack Logs (warn+ via app_container_warn_filter)"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf and apps/web-platform/infra/vector.toml"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (reportSilentFallback message path + rate-limit breadcrumbs)"
  fail_loud: "HTTP 500 on degraded identity read (feature=repo-detect/repo-repos/repo-setup, op=read-github-identity or read-github-username), HTTP 503 with Retry-After: 30 on inconclusive GitHub checks (op=caller-write-indeterminate with stage tag), HTTP 502 with Retry-After: 30 on install verify fault (op=verify-installation-ownership), HTTP 429 with dynamic Retry-After + warn log & breadcrumb on refusal cap (layer=repo-connect-refusal)"

failure_modes:
  - mode: "Sustained repo-connect refusal probing hits cross-route per-user refusal cap"
    detection: "Pino warn log { sec: true, layer: 'repo-connect-refusal', key: <userIdHash>, route } shipped to Better Stack + Sentry warning breadcrumb"
    alert_route: "Better Stack warn log stream + Sentry breadcrumb trail on any subsequent route error"
  - mode: "Degraded Supabase users or GoTrue identity read on listing routes (detect-installation / repos)"
    detection: "reportSilentFallback(null, { feature: 'repo-detect' | 'repo-repos', op: 'read-github-identity' }) or error mirror on op='read-github-username' + HTTP 500 response"
    alert_route: "Sentry web-platform issue stream"
  - mode: "Upstream GitHub outage during detect-installation ownership verification"
    detection: "verifyInstallationOwnership emits log.error + reportSilentFallback(null, { feature: 'github-app', op: 'verify-installation-ownership', tags: { reason } }) + HTTP 503 Retry-After: 30"
    alert_route: "Sentry web-platform issue stream"
  - mode: "Shared 20 s deadline expires or membership DB read degrades during checkBindingAuthority"
    detection: "reportSilentFallback(null, { feature: 'repo-setup' | 'repo-install' | 'repo-detect' | 'workspace-sync-health', op: 'caller-write-indeterminate' | 'arm1-indeterminate', tags: { stage } }) + HTTP 503 Retry-After: 30 (routes) or transient cron tally"
    alert_route: "Sentry web-platform issue stream (existing workspace_sync_health rule + #14379 follow-up rules)"

logs:
  where: "Container stdout/stderr via pino JSON -> journald -> Vector app_container_warn_filter (level >= 40) -> Better Stack Logs; pseudonymous userIdHash / workspaceIdHash only"
  retention: "Better Stack configured retention (30 days); in-memory rate-limit windows pruned every 60 s and discarded on restart"

discoverability_test:
  command: rg -n "repo-connect-refusal|caller-write-indeterminate|read-github-identity" apps/web-platform/server/repo-bind-rate-limit.ts apps/web-platform/server/repo-connect-responses.ts apps/web-platform/server/github-login.ts
  expected_output: "repo-connect-refusal"
```

## Guard Contract

### Guard 1 — Re-check script zero-write AST guard (`test/recheck-repo-bindings.test.ts`)

**Property.** `apps/web-platform/scripts/recheck-repo-bindings.ts` and the server modules it reaches (`server/github-login.ts`, `server/reachable-installations.ts`) contain zero write-capable imports, dynamic imports, reflective calls, or database/network mutation identifiers, and the script genuinely invokes `checkBindingAuthority`.

**Assembly.** Structural AST walk (`ts.createSourceFile`) over the script's top-level import declarations against `SCRIPT_IMPORT_ALLOWLIST`, recursive identifier/call-expression traversal against `DENIED_NAMES` + `SCRIPT_ONLY_DENIED_NAMES` across the script and every file in `SCANNED_MODULES`, plus call-expression verification (`callsResolver`) requiring a live call to `checkBindingAuthority`. Placing `checkBindingAuthority` inside `server/reachable-installations.ts` ensures every helper it invokes flows through `SCANNED_MODULES`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `service.from("workspaces").update({ repo_status: "error" }).eq("id", id)` to the script or to `checkBindingAuthority` inside `server/reachable-installations.ts` | RED |
| 2 | Feed an empty or missing script (or remove the `checkBindingAuthority` call while keeping valid imports) to target the guard's own dispatch floor | RED |
| 3 | Add a second disallowed import or `.rpc(...)` call after a compliant `select` / `checkBindingAuthority` call | RED |
| 4 | Harness check: add a comment containing `update` and a string literal `"delete by 2099-01-01"` (permitted non-identifier content) | PASS |
| 5 | Precondition-holds/property-fails: import `checkBindingAuthority` from `@/server/reachable-installations` AND dynamically `await import("@/server/workspace-repo-mirror")` inside `recheck-repo-bindings.ts` | RED |

### Guard 2 — GitHub App kind-isolation guard (`test/github-app-kind-isolation.test.ts`)

**Property.** Every call to `checkBindingAuthority` and `resolveMembershipInstallationIdsDetailed` outside `server/reachable-installations.ts` passes the literal `AppKind` allowed for its caller file (`"customer"` in `CUSTOMER_FILES`, `"ops"` in `OPS_FILES`), with zero cross-App fallback.

**Assembly.** Structural repo-wide walk (`sourceFiles()`) across `app/**`, `server/**`, `lib/**`, and `scripts/recheck-repo-bindings.ts`, compiling `CANDIDATE_TOKENS_RE` from `CALL_NAMES` and running a TypeScript AST check on every call expression matching `CALL_NAMES` to verify argument 0 is the caller-category's literal `AppKind`. Adding `"checkBindingAuthority"` and `"resolveMembershipInstallationIdsDetailed"` to `CALL_NAMES` brings both chokepoints under the existing structural walk.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Call `checkBindingAuthority("ops", ...)` from `app/api/repo/setup/route.ts` (a `CUSTOMER_FILES` member) | RED |
| 2 | Omit `"checkBindingAuthority"` from `CALL_NAMES` while passing a dynamic variable `kind` in a `CUSTOMER_FILES` caller (dispatch/registration check) | RED |
| 3 | Add a second `checkBindingAuthority("ops", ...)` call in `scripts/recheck-repo-bindings.ts` after a compliant `checkBindingAuthority("customer", ...)` call | RED |
| 4 | Must-pass non-canonical input: call `checkBindingAuthority("customer", ...)` inside a `CUSTOMER_FILES` route with line breaks and comments between arguments | PASS |

### Guard 3 — Cross-route per-user refusal rate-limit & PII-free rejection telemetry (`test/repo-bind-rate-limit.test.ts` + route suites)

**Property.** Any user who triggers 10 security/authorization refusals across any combination of `setup`, `install`, `detect-installation`, and `create` within 15 minutes is rejected with HTTP `429` + clamped `Retry-After` before any DB/GitHub probe on the 11th request, while non-refusal traffic never consumes refusal quota and rejection logs/breadcrumbs never carry raw `userId`.

**Assembly.** Single module-scoped `refusalLimiter` (`SlidingWindowCounter` in `server/repo-bind-rate-limit.ts`) enforced at the post-auth entry of all four refusal-bearing routes (`setup`, `install`, `detect-installation`, `create`) via `repoRefusalRateLimited(route, userId)` + `repoRefusalRateLimitResponse(userId)`, incremented solely through `recordRepoConnectRefusal(userId)` on security-refusal branches, and logging rejections strictly via `logRateLimitRejection("repo-connect-refusal", hashUserIdValue(userId), { route })`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Switch `repoRefusalRateLimited` key from `userId` to `${route}:${userId}` so 5 refusals on `setup` + 5 refusals on `install` + 1 request on `create` fails to trip the cap | RED |
| 2 | Remove the `repoRefusalRateLimited` check from one of the four routes (e.g. `create` after `setup` passes) so a 11th request reaches `createServiceClient()` / GitHub | RED |
| 3 | Pass raw `userId` instead of `hashUserIdValue(userId)` to `logRateLimitRejection` on refusal-limit trip | RED |
| 4 | Call `recordRepoConnectRefusal` on an `identity-required` (403) or transient `503` response (false-charge mutation) | RED |
| 5 | Must-pass non-canonical input: send 10 `200`/`503` responses for `user-A` plus 10 refusals for `user-B`, then send a request for `user-A` — `user-A` stays allowed | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14374] One `checkBindingAuthority` helper that returns a closed union." | Proposed Solution §1 (`server/reachable-installations.ts`), Phase 1 & Phase 2, `Files to Edit` #1, #4, #6, #11, #12 | mapped |
| 2 | "[issue #14374] A membership-only input to the resolver." | Proposed Solution §1 (`resolveMembershipInstallationIdsDetailed`, `MembershipInstallationSet`), Phase 1, `Files to Edit` #1, #6 | mapped |
| 3 | "[issue #14374] One deadline per request." | Proposed Solution §1 (`BINDING_AUTHORITY_DEADLINE_MS = 20_000`, `verifyInstallationOwnership` optional `signal`, single request deadline in `setup`, `install`, `detect-installation`), Phase 1 & Phase 2, `Files to Edit` #1, #4, #5, #6, #7, #8, #11, #12 | mapped |
| 4 | "[issue #14377] Both routes read the caller's login through `resolveGithubLoginForUser`, and answer an identity read fault the same way the setup route does." | Proposed Solution §2 (`detect-installation/route.ts` and `repos/route.ts` calling `resolveGithubLoginForUser` → `githubIdentityUnavailable()` 500), Phase 3, `Files to Edit` #8, #9 | mapped |
| 5 | "[issue #14377] A verification fault on detect is shown as retryable. Today it reads as \"app not installed\"." | Proposed Solution §2 (`detect-installation/route.ts` 503 `Retry-After: 30` + neutral copy; `connect-repo/page.tsx` & `use-reconnect.ts` retryable fault handling), Phase 3, `Files to Edit` #4, #8, #13, #14 | mapped |
| 6 | "[issue #14373] Proposed: a per-user rate limit on repo-connect refusals, plus one decision on whether the fault and refusal statuses should match on the install route." | Proposed Solution §3 (`SlidingWindowCounter` non-consuming methods, cross-route refusal limiter `10 / 15 min` across `setup`/`install`/`detect`/`create`, CTO T1 ruling keeping 502 + `Retry-After: 30` on `install`), Phase 4, `decision-challenges.md` T1 & T2, `Files to Edit` #2, #3, #4, #6, #7, #8, #10 | mapped |
| 7 | "[brief] Keep public PRs, issues, and committed files strictly neutral: never write historical binding counts, private binding identifiers, or non-public repo names into public text. Do not widen `DOGFOOD_ACCOUNT_IDS`; keep `docs/legal/*`, `knowledge-base/legal/*`, and `P-4` untouched; zero cross-App credential fallback." | Overview constraints, CLO Review & Guard 2 (`github-app-kind-isolation.test.ts`), Acceptance Criteria AC-10 & AC-11 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/reachable-installations.ts` | Asks 1–3 ("One `checkBindingAuthority` helper that returns a closed union." / "A membership-only input to the resolver." / "One deadline per request.") | asked |
| `apps/web-platform/server/rate-limiter.ts` & `apps/web-platform/server/repo-bind-rate-limit.ts` | Ask 6 ("a per-user rate limit on repo-connect refusals") | asked |
| `apps/web-platform/server/repo-connect-responses.ts` | Asks 1, 3, 5, 6 (`decideInstallationWriteForWorkspace`, neutral 503 detect response, refusal limiter re-exports) | asked |
| `apps/web-platform/server/github-app.ts` (`verifyInstallationOwnership` optional `signal`) | Ask 3 ("One deadline per request.") | asked |
| `apps/web-platform/app/api/repo/setup/route.ts` | Asks 1–3, 6 ("the four call sites: the setup route..." / "per-user rate limit on repo-connect refusals") | asked |
| `apps/web-platform/app/api/repo/install/route.ts` | Asks 3, 6 ("One deadline per request." / "per-user rate limit on repo-connect refusals, plus one decision on whether the fault and refusal statuses should match on the install route") | asked |
| `apps/web-platform/app/api/repo/detect-installation/route.ts` | Asks 3–6 (`resolveGithubLoginForUser`, retryable verification fault, single deadline, refusal rate limit) | asked |
| `apps/web-platform/app/api/repo/repos/route.ts` | Ask 4 ("Both routes read the caller's login through `resolveGithubLoginForUser`") | asked |
| `apps/web-platform/app/api/repo/create/route.ts` | Ask 6 ("a per-user rate limit on repo-connect refusals") | asked |
| `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts` | Ask 1 ("the workspace-sync-health cron") | asked |
| `apps/web-platform/scripts/recheck-repo-bindings.ts` | Ask 1 ("and `scripts/recheck-repo-bindings.ts`") | asked |
| `apps/web-platform/app/(auth)/connect-repo/page.tsx` & `apps/web-platform/components/repo/use-reconnect.ts` | Ask 5 ("A verification fault on detect is shown as retryable. Today it reads as \"app not installed\".") | asked |
| `apps/web-platform/test/github-app-kind-isolation.test.ts` (`CALL_NAMES` update) | Ask 7 ("zero cross-App credential fallback") | inferred — justification: mandatory AppKind drift-guard registration so the two new `AppKind`-scoped exports cannot bypass kind-isolation enforcement |
| Sibling setup-route mock sweeps (`test/setup-route-{connect-block,health-scanner,quiet-window}.test.ts`) | — | inferred — justification: route-level test suites mock `@/server/reachable-installations` directly and fail to run unless `checkBindingAuthority` is added to their mock factories (per 2026-06-05 learning) |
| Hash `workspaceId` in `addInstallationNotBoundBreadcrumb` (`cron-workspace-sync-health.ts`) | — | inferred — justification: CLO Condition L2 / GDPR Art. 32(1)(b) requirement to avoid emitting raw solo `workspaceId` (`=== userId`) to Sentry breadcrumbs on touched files |
| Unit/integration test updates (remaining 11 test files under `apps/web-platform/test/`) | Asks 1–6 ("The call-site tests from #14353 (16 reversion mutants killed) are the safety net.") | asked |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform`
- Planned files: 29 (14 production files + 15 test files) | Estimated changed lines: ~760
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR A (`#14374` `checkBindingAuthority` extraction) + PR B (`#14377` listing routes + `#14373` refusal rate limit); **kept as a single PR** because the operator explicitly batched `#14374`, `#14377`, and `#14373` as Option 1 PR 2 under Epic #13980, all 29 files sit in 1 subsystem (`apps/web-platform`), and 15 of the 29 files are test suites / mock sweeps tightly coupled to the same four repo-connect routes.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (#14374 — `checkBindingAuthority` & membership-only input):** `apps/web-platform/server/reachable-installations.ts` exports `BINDING_AUTHORITY_DEADLINE_MS = 20_000`, `resolveMembershipInstallationIdsDetailed`, and `checkBindingAuthority`, returning the closed 7-variant `BindingAuthorityOutcome` union. `resolveOwningInstallationForRepoDetailed` accepts `MembershipInstallationSet` and never triggers `findInstallationForLoginDetailed`.
- [ ] **AC-2 (#14374 — Four call sites migrated):** `app/api/repo/setup/route.ts`, `decideInstallationWriteForWorkspace`, `cron-workspace-sync-health.ts` (`decideArm1Reconcile`), and `scripts/recheck-repo-bindings.ts` (`checkOwner`) all invoke `checkBindingAuthority("customer", ...)` with exhaustive `switch` mapping. `setup/route.ts` drops the redundant empty-reachable `400` pre-check and returns uniform `403 installation_not_bound` for uncovered/unauthorized repos (CTO T3). `covered-probe` stays distinct inside `checkBindingAuthority`, collapses to `403` + Sentry report at caller-facing routes, and remains transient for cron backfill and `recheck-repo-bindings.ts`.
- [ ] **AC-3 (#14374 — One deadline per request):** `setup`, `install`, `detect-installation`, `cron-workspace-sync-health.ts`, and `recheck-repo-bindings.ts` all share `BINDING_AUTHORITY_DEADLINE_MS` (zero duplicate `20_000` constants). `verifyInstallationOwnership` accepts optional `signal?: AbortSignal`, and `install` + `detect-installation` thread one request-level `AbortSignal.timeout` across both `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace`.
- [ ] **AC-4 (#14377 — Listing routes identity reads):** `app/api/repo/detect-installation/route.ts` and `app/api/repo/repos/route.ts` resolve logins via `resolveGithubLoginForUser` and return `500` (`githubIdentityUnavailable()`) on `{ ok: false }`. On `{ ok: true, login: null }`, `detect-installation` preserves `200 { installed: false, reason: "no_github_identity" }` (when no `storedInstallationId`) and `repos` continues passing `null` to `resolveReachableInstallationIds`. `detect-installation` passes the resolved `identity` into `decideInstallationWriteForWorkspace`.
- [ ] **AC-5 (#14377 — Retryable detect fault + client recovery):** On `verifyInstallationOwnership` upstream fault (`status === 502`), `POST /api/repo/detect-installation` returns HTTP `503` with `Retry-After: 30` and neutral installation-verification copy (`REPO_INSTALL_VERIFY_UNAVAILABLE_ERROR`, no `"this repository"` wording, no duplicate Sentry capture). In `app/(auth)/connect-repo/page.tsx`, `handleConnectExisting` and `handleCreateSubmit` route `>= 500`, `429`, and network `catch` errors from `repos` or `detect-installation` to retryable `FailedState` (clearing `setupErrorCode` and `existingWorkspaceId`), never falling through to `github_redirect`. Passive on-mount auto-detect stays on `choose`. In `components/repo/use-reconnect.ts`, `>= 500`, `429`, or network error on `detect-installation` sets `resetupError = "retryable"` without redirecting when `options` is provided, and redirects when `options` is omitted; `429` on `setup` skips `reportSilentFallback`.
- [ ] **AC-6 (#14373 — Cross-route per-user refusal rate limit):** `SlidingWindowCounter` exposes non-consuming `isLimited(key)`, `record(key)`, and `retryAfterSeconds(key)`. `server/repo-bind-rate-limit.ts` adds a cross-route per-user refusal limiter (`10 refusals / 15 min`, keyed on `userId`, `startPruneInterval`, fail-closed defaults) checked upfront on `setup`, `install`, `detect-installation`, and `create`, returning HTTP `429` with dynamic clamped `Retry-After` (`1`–`900`) and logging rejections via `logRateLimitRejection("repo-connect-refusal", hashUserIdValue(userId), { route })`. Only security/authorization refusals increment the refusal counter — never `identity-required`, `unparseable-repo-url`, `2xx`, `400`, `409`, `5xx`, `repoCreateUnavailable`, or non-owner workspace rejections. Existing `repoBindRateLimited` (`5 req/min` per route) stays intact.
- [ ] **AC-7 (#14373 — Install fault status):** `POST /api/repo/install` retains HTTP `502` `{ error: verification.error }` with `Retry-After: 30` on `verifyInstallationOwnership` upstream faults (CTO T1, CPO Condition 4).

### Security, Privacy & Guard Criteria

- [ ] **AC-8 (Guards 1–3 green):** `test/recheck-repo-bindings.test.ts` (Guard 1 updated for `checkBindingAuthority`), `test/github-app-kind-isolation.test.ts` (Guard 2 `CALL_NAMES` updated with `checkBindingAuthority` and `resolveMembershipInstallationIdsDetailed`), and `test/repo-bind-rate-limit.test.ts` (Guard 3) all pass with mutation matrices verified.
- [ ] **AC-9 (CLO Conditions L1–L4):** Zero raw `userId`, `workspaceId` (solo), `githubLogin`, or `repoUrl` in any new or modified log line or Sentry breadcrumb (`hashUserIdValue` used in `logRateLimitRejection`, `addInstallationNotBoundBreadcrumb`, and modified `install`/`detect-installation` warn/error logs). `recheck-repo-bindings.ts` privacy preconditions and `0o600` temp-confined `--detail-out` invariants preserved.
- [ ] **AC-10 (Operator boundary constraints):** Zero changes to `DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, `knowledge-base/legal/*`, `P-4`, `gate-a-binding-records.json`, or `supabase/migrations/*`; zero cross-App credential fallback.
- [ ] **AC-11 (Public-text neutrality):** Zero historical binding counts, private binding identifiers, or non-public repo names in any changed file, commit message, or PR text.
- [ ] **AC-12 (Verification & Typecheck):** `NODE_OPTIONS=--max-old-space-size=8192 npm --prefix apps/web-platform run typecheck` (or `tsc --noEmit`) and all affected Vitest suites pass with zero failures.

## Domain Review

**Domains relevant:** Engineering (CTO), Product (CPO), Legal (CLO)

### Engineering (CTO)

**Status:** reviewed (binding rulings `T1`–`T4` recorded in `decision-challenges.md`)
**Assessment:** Ruled on all four technical forks with verified HEAD citations: keep `502` + `Retry-After: 30` on `/api/repo/install` `verifyInstallationOwnership` faults (T1); ship a dedicated cross-route in-memory `SlidingWindowCounter` refusal limiter (`10 / 15 min`, keyed on `userId`, non-consuming `isLimited`/`record`/`retryAfterSeconds`, hashed `logRateLimitRejection`) alongside existing `5 req/min` `bindLimiter` (T2); extract `checkBindingAuthority` + `resolveMembershipInstallationIdsDetailed` + `BINDING_AUTHORITY_DEADLINE_MS` in `server/reachable-installations.ts` and drop `setup/route.ts`'s redundant 400 pre-check (T3); route `detect-installation` and `repos` through `resolveGithubLoginForUser` (`500` on fault), return `503` on detect verification fault, and handle `>= 500`/`429` in `connect-repo/page.tsx` and `use-reconnect.ts` (T4).

### Legal (CLO + Advisory `gdpr-gate`)

**Status:** reviewed (`CONDITIONAL PASS`, zero `Critical` / Art. 9 findings)
**Assessment:** Confirmed zero migrations, zero new persistent PII stores, zero new sub-processors, and zero edits to `docs/legal/*`, `knowledge-base/legal/*`, or `P-4`. Four binding conditions (L1–L4) folded directly into this plan: hash `userId` via `hashUserIdValue` before `logRateLimitRejection` (L1), emit `userIdHash`/`workspaceIdHash` on all new/modified logs and `addInstallationNotBoundBreadcrumb` (L2), preserve `recheck-repo-bindings.ts` privacy preconditions (L3), and ensure `verifyInstallationOwnership` logs zero PII on `signal` abort (L4).

**Advisory `gdpr-gate` summary:**

> **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- `GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`: **PASS (0 Critical findings)**.
- `ART32-LOG-01` (Important — preventive): mitigated by Condition L1 (`hashUserIdValue(userId)` in `logRateLimitRejection`).
- `ART32-LOG-02` (Suggestion): mitigated by Condition L2 (`workspaceIdHash` in `addInstallationNotBoundBreadcrumb` + `userIdHash` on modified route logs).

### Product/UX Gate

**Tier:** advisory (existing `app/(auth)/connect-repo/page.tsx` and `components/repo/use-reconnect.ts` error-branch routing only; zero new screens, layouts, or visual components; reuses existing `FailedState` and committed wireframe `knowledge-base/product/design/onboarding/connect-repo.pen`)
**Decision:** reviewed (`APPROVED WITH CONDITIONS` — all 5 CPO conditions folded inline)
**Agents invoked:** `soleur:product:cpo`
**Skipped specialists:** none (`soleur:product:design:ux-design-lead` not required for non-layout error-routing reuse of existing `FailedState`; committed wireframe `knowledge-base/product/design/onboarding/connect-repo.pen` referenced and verified)
**Pencil available:** N/A (existing committed wireframe `knowledge-base/product/design/onboarding/connect-repo.pen` covers the connect-repo funnel; zero layout changes)

#### Findings

- **CPO Sign-Off (brand_survival_threshold: single-user incident):** `APPROVED WITH CONDITIONS` — Conditions 1–5 folded into Proposed Solution §2–§3 and Acceptance Criteria AC-4, AC-5, AC-7: (1) close network `catch` fallthroughs to `github_redirect` and clear stale `setupErrorCode`/`existingWorkspaceId` in `connect-repo/page.tsx`; (2) handle `429` and network errors alongside `5xx` in `use-reconnect.ts` when `options` is provided while keeping redirect fallback when `options` is omitted; (3) preserve `200 { installed: false, reason: "no_github_identity" }` on `detect-installation` for `{ ok: true, login: null }`; (4) never return `403 installation_not_bound` for a `verifyInstallationOwnership` 502 fault on `/api/repo/install`; (5) use neutral installation-verification copy on `detect-installation` 503 without referencing "this repository".

## Implementation Phases

### Phase 1: Core Helpers & Rate-Limit Primitives (RED → GREEN)

1. `apps/web-platform/server/rate-limiter.ts`: add `isLimited`, `record`, and `retryAfterSeconds` on `SlidingWindowCounter` sharing a single compaction helper.
2. `apps/web-platform/server/repo-bind-rate-limit.ts`: add cross-route `refusalLimiter` (`10 / 15 min`, fail-closed defaults, `startPruneInterval`), `repoRefusalRateLimited` (using `hashUserIdValue(userId)` in `logRateLimitRejection`), `recordRepoConnectRefusal`, `repoRefusalRateLimitResponse`, and reset hook.
3. `apps/web-platform/server/reachable-installations.ts`: add `BINDING_AUTHORITY_DEADLINE_MS = 20_000`, `MembershipInstallationSet`, `resolveMembershipInstallationIdsDetailed`, `BindingAuthorityOutcome`, and `checkBindingAuthority`; narrow `resolveOwningInstallationForRepoDetailed` to accept `MembershipInstallationSet`.
4. `apps/web-platform/server/github-app.ts`: add optional `signal?: AbortSignal` to `verifyInstallationOwnership` threaded into `getInstallationDetails`, `generateInstallationToken`, and `probeOrgMembership`.
5. Unit tests (RED → GREEN): `test/reachable-installations.test.ts`, `test/repo-bind-rate-limit.test.ts`, `test/github-app-kind-isolation.test.ts` (Guard 2).

### Phase 2: Migrate Four Binding-Authority Call Sites (`#14374`)

1. `apps/web-platform/server/repo-connect-responses.ts`: re-export `BINDING_AUTHORITY_DEADLINE_MS` and refusal limiter helpers; add `REPO_INSTALL_VERIFY_UNAVAILABLE_ERROR` and `repoInstallVerifyUnavailable()`; migrate `decideInstallationWriteForWorkspace` to `checkBindingAuthority` with optional `signal`.
2. `apps/web-platform/app/api/repo/setup/route.ts`: migrate to `checkBindingAuthority`, drop redundant `resolveReachableInstallationIdsDetailed` `400` pre-check, wire upfront `repoRefusalRateLimited` + `recordRepoConnectRefusal` on security refusals.
3. `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`: migrate `decideArm1Reconcile` to `checkBindingAuthority`, drop `ARM1_CHECK_DEADLINE_MS`, hash `workspaceId` in `addInstallationNotBoundBreadcrumb`.
4. `apps/web-platform/scripts/recheck-repo-bindings.ts`: migrate `checkOwner` to `deps.checkBindingAuthority`, drop `CHECK_DEADLINE_MS`.
5. Tests (RED → GREEN): `test/repo-connect-decide-installation-write.test.ts`, `test/setup-route-install-resolution.test.ts`, `test/setup-route-connect-block.test.ts`, `test/setup-route-health-scanner.test.ts`, `test/setup-route-quiet-window.test.ts`, `test/recheck-repo-bindings.test.ts` (Guard 1), `test/server/inngest/cron-workspace-sync-health.test.ts`.

### Phase 3: Listing Routes Identity & Retryable Detect Fault (`#14377`) + Install/Create Refusal Limits (`#14373`)

1. `apps/web-platform/app/api/repo/repos/route.ts`: switch to `resolveGithubLoginForUser` (`500` on `!identity.ok`, keep nullable login pass-through).
2. `apps/web-platform/app/api/repo/detect-installation/route.ts`: switch to `resolveGithubLoginForUser` (`500` on `!identity.ok`, preserve `no_github_identity`), thread `identity` + single request `deadline` into `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace`, return `repoInstallVerifyUnavailable()` (`503`, `Retry-After: 30`) on 502 fault, wire upfront `repoRefusalRateLimited` + `recordRepoConnectRefusal`, use `userIdHash` on modified logs.
3. `apps/web-platform/app/api/repo/install/route.ts`: thread single request `deadline` into `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace`, add `Retry-After: 30` on `502` verification fault, wire upfront `repoRefusalRateLimited` + `recordRepoConnectRefusal`, use `userIdHash` on modified logs.
4. `apps/web-platform/app/api/repo/create/route.ts`: wire upfront `repoRefusalRateLimited` + `recordRepoConnectRefusal` on security refusals only.
5. `apps/web-platform/app/(auth)/connect-repo/page.tsx` & `apps/web-platform/components/repo/use-reconnect.ts`: route `5xx`/`429`/network errors from `repos` and `detect-installation` to retryable `FailedState` / `"retryable"` without falling through to `github_redirect`.
6. Tests (RED → GREEN): `test/repos-route-reachable.test.ts`, `test/detect-installation-fallback.test.ts`, `test/install-route-handler.test.ts`, `test/connect-repo-page.test.tsx`, `test/components/repo/use-reconnect.test.tsx`.

### Phase 4: Verification & Anti-Regression Sweep

1. Run `NODE_OPTIONS=--max-old-space-size=8192 npm --prefix apps/web-platform run typecheck` (or `npx tsc --noEmit`).
2. Run all 15 touched Vitest suites plus `github-app-verify-installation-ownership.test.ts`, `github-app-repo-authz.test.ts`, `github-app-create-repo.test.ts`, `workspace-repo-writer-census.test.ts`, and `connect-repo-not-bound-state.test.tsx`.
3. Verify zero changes to `DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, `knowledge-base/legal/*`, `gate-a-binding-records.json`, or `supabase/migrations/*`.

## Test Scenarios

### Unit Tests (`unit`)

- **`unit` — `checkBindingAuthority` closed union & membership-only input (`test/reachable-installations.test.ts`):**
  - Given a caller with a valid login and a covering installation, when `checkBindingAuthority("customer", ...)` runs, then `findInstallationForLoginDetailed` is NEVER called, `workspace_members` is queried with `.eq("user_id", userId)`, `owner`/`repo` are lowercased, and `{ outcome: "owned", installId }` is returned.
  - Given `resolveGithubLoginForUser` returns `{ ok: false }` (or `{ ok: true, login: null }`), when `checkBindingAuthority` runs, then it returns `{ outcome: "identity-unavailable" }` (or `{ outcome: "identity-required" }`) with zero DB membership or GitHub calls.
  - Given the covering org probe faults, when `checkBindingAuthority` runs, then it returns `{ outcome: "indeterminate", stage: "covered-probe" }` (never collapsing inside the shared helper).
  - Given `signal` aborts before or during lookup, when `checkBindingAuthority` runs, then it returns `{ outcome: "indeterminate", stage: "deadline" }`.
- **`unit` — `SlidingWindowCounter` & cross-route refusal limiter (`test/repo-bind-rate-limit.test.ts`):**
  - Given `isLimited(key)` is called 100 times with no `record(key)`, when checked, then it returns `false` every time (non-consuming).
  - Given `user-1` records 4 refusals on `setup`, 3 on `install`, and 3 on `detect` within 15 min, when `repoRefusalRateLimited("create", "user-1")` runs, then it returns `true`, `repoRefusalRateLimitResponse("user-1")` returns HTTP `429` with `Retry-After` in `[1, 900]`, `logRateLimitRejection` receives `hashUserIdValue("user-1")` (never `"user-1"`), and `user-2` remains unaffected.
  - Given time advances past `15 * 60_000` ms, when `repoRefusalRateLimited` runs again, then `user-1` is allowed.
- **`unit` — Guard 1 (`test/recheck-repo-bindings.test.ts`) & Guard 2 (`test/github-app-kind-isolation.test.ts`):**
  - Given the committed `recheck-repo-bindings.ts` and `server/reachable-installations.ts`, when Guard 1 runs, then all zero-write and `checkBindingAuthority` dispatch assertions pass and all mutation rows go RED.
  - Given `checkBindingAuthority` and `resolveMembershipInstallationIdsDetailed` in `CALL_NAMES`, when Guard 2 runs, then every call across `CUSTOMER_FILES` passes `"customer"` and any cross-App call goes RED.

### Integration Tests (`integration`)

- **`integration` — `POST /api/repo/setup` (`test/setup-route-install-resolution.test.ts`):**
  - Given `checkBindingAuthority` returns `not-visible` (including uninstalled caller), when `POST /api/repo/setup` runs, then it returns uniform `403 installation_not_bound` and increments the refusal counter.
  - Given `checkBindingAuthority` returns `indeterminate/covered-probe`, when `POST /api/repo/setup` runs, then it returns byte-identical `403 installation_not_bound`, reports `covered-probe` to Sentry, and increments the refusal counter.
  - Given `checkBindingAuthority` returns `indeterminate/membership-degraded` or `identity-unavailable`, when `POST /api/repo/setup` runs, then it returns `503` (or `500`) and does NOT increment the refusal counter.
  - Given `user-1` already recorded 10 refusals on other routes, when `POST /api/repo/setup` runs, then it returns `429` before calling `checkBindingAuthority` or `createServiceClient()`.
- **`integration` — `POST /api/repo/install` (`test/install-route-handler.test.ts`):**
  - Given `verifyInstallationOwnership` returns `{ verified: false, status: 502, error: INSTALLATION_FAULT_ERROR }`, when `POST /api/repo/install` runs, then it returns HTTP `502` with `Retry-After: 30` and `{ error: INSTALLATION_FAULT_ERROR }`, writes nothing, and does NOT increment the refusal counter.
  - Given `verifyInstallationOwnership` returns `403`, when `POST /api/repo/install` runs, then it returns `403 installation_not_bound`, increments the refusal counter, and logs `userIdHash` (never raw `userId`).
  - Given a workspace with an existing `repo_url`, when `POST /api/repo/install` runs, then the exact same `AbortSignal` instance is passed to `verifyInstallationOwnership` and `decideInstallationWriteForWorkspace`.
- **`integration` — `POST /api/repo/detect-installation` & `GET /api/repo/repos` (`test/detect-installation-fallback.test.ts`, `test/repos-route-reachable.test.ts`):**
  - Given `users.github_username` read fails OR `auth.admin.getUserById` fails with no stored login, when either `detect-installation` or `repos` runs, then it returns `500 { error: "Failed to resolve GitHub identity" }` and makes zero GitHub calls.
  - Given `resolveGithubLoginForUser` returns `{ ok: true, login: null }`, when `detect-installation` runs with no stored install, then it returns `200 { installed: false, reason: "no_github_identity" }`; when `repos` runs for a team member with a membership install, then it still lists the team repos.
  - Given `verifyInstallationOwnership` returns `status: 502`, when `detect-installation` runs, then it returns HTTP `503` with `Retry-After: 30`, neutral copy (`REPO_INSTALL_VERIFY_UNAVAILABLE_ERROR`), zero writes, zero duplicate `reportSilentFallback`, and zero refusal-counter increment.
- **`integration` — Cron arm-1 & re-check script (`test/server/inngest/cron-workspace-sync-health.test.ts`, `test/recheck-repo-bindings.test.ts`):**
  - Given `checkBindingAuthority` returns `indeterminate/covered-probe`, when `decideArm1Reconcile` or `recheck-repo-bindings` runs, then both treat it as transient (`transient` / `INDETERMINATE covered-probe`), never as terminal refusal.
  - Given `addInstallationNotBoundBreadcrumb` runs for a solo workspace, then Sentry breadcrumb data carries `workspaceIdHash` and never raw `workspaceId`.
- **`integration` — Client connect & reconnect flows (`test/connect-repo-page.test.tsx`, `test/components/repo/use-reconnect.test.tsx`):**
  - Given `/api/repo/detect-installation` returns `503` (or `500`/`429`, or `fetch` rejects) during `handleConnectExisting` or `handleCreateSubmit`, when the user clicks Connect Project or Create, then `FailedState` ("Try Again") renders with cleared `setupErrorCode` and `existingWorkspaceId` — NEVER `"Connecting to GitHub"` (`github_redirect`) and NEVER `"Apply as a Beta Tester"`.
  - Given passive mount receives `500`/`503` from `detect-installation`, then the page stays calmly on `choose`.
  - Given `useReconnect(onReconnected, { repoUrl, repoStatus: "error" })` receives `503`, `429`, or a network error from `detect-installation`, then `resetupError` becomes `"retryable"` and `window.location.assign` is NOT called; without `options`, `window.location.assign("/connect-repo?...")` IS called.

## Risks & Mitigations

1. **Test mock drift on `@/server/reachable-installations`:** 9 test files mock `@/server/reachable-installations` directly. *Mitigation:* Every file is enumerated in `## Files to Edit` and verified via `git grep` at Phase 2.
2. **Double-counting a single refused request in the refusal limiter:** A route calling both `logRepoConnectRefusal` and a catch block could increment twice. *Mitigation:* Call `recordRepoConnectRefusal(userId)` once at each terminal refusal return site (never inside shared logging helpers that can be invoked in non-HTTP contexts), and add a unit/integration test asserting 10 sequential refusals (not 5) trip the cap.
3. **False lockout of legitimate users during transient GitHub outages:** Counting `5xx` or `identity-required` toward the refusal cap would lock out honest users. *Mitigation:* Explicitly exclude `identity-required`, `unparseable-repo-url`, `2xx`, `400`, `409`, `5xx`, `repoCreateUnavailable`, and non-owner rejections from `recordRepoConnectRefusal`, pinned by Guard 3 mutation row 4.
4. **Verify-the-Negative audit (Deepen-Plan Phase 4.45):**
   - Claim: "`checkBindingAuthority` NEVER invokes `findInstallationForLoginDetailed`." → Confirmed by design: calls only `resolveMembershipInstallationIdsDetailed` + `resolveOwningInstallationForRepoDetailed`.
   - Claim: "No raw `userId` or solo `workspaceId` reaches `logRateLimitRejection` or modified Sentry breadcrumbs." → Confirmed by design: `hashUserIdValue` wraps the key passed to `logRateLimitRejection` (`server/rate-limiter.ts:278` verified verbatim-key behavior) and `addInstallationNotBoundBreadcrumb`.
   - Claim: "`verifyInstallationOwnership` 502 fault on `/api/repo/install` MUST NOT return `403 installation_not_bound`." → Confirmed by design (CTO T1 + CPO Condition 4): returns `502` with `Retry-After: 30`.
   - Claim: "Zero edits touch `DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, `knowledge-base/legal/*`, `P-4`, or `supabase/migrations/*`." → Confirmed against `## Files to Edit` (all 29 paths sit under `apps/web-platform/{app,components,server,scripts,test}/`).
5. **Post-Edit Self-Audit (Deepen-Plan Phase 4.45):**
   - Dropped symbols verified across plan body: `ARM1_CHECK_DEADLINE_MS` and `CHECK_DEADLINE_MS` are replaced by `BINDING_AUTHORITY_DEADLINE_MS` (`REPO_ACCESS_CHECK_DEADLINE_MS` kept as re-export alias for compatibility); `ownership_verification_failed` is removed from `detect-installation/route.ts` and replaced in `test/detect-installation-fallback.test.ts` with HTTP `503` assertions. Zero stale references remain.
