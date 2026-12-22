---
title: "feat: Add connect-funnel event and pre-redirect eligibility"
type: feat
date: 2026-12-22
slug: feat-add-connect-funnel-event-and-pre-redirect-eligibility
branch: feat-one-shot-14425-connect-funnel-eligibility
issue: 14425
closes: [14425]
priority: p2-medium
domain: product
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# feat: Add connect-funnel event and pre-redirect eligibility

> Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-22
**Sections enhanced:** 6 (`Proposed Solution`, `Implementation Phases`, `Technical Considerations`, `Observability`, `Acceptance Criteria`, `Test Scenarios`)
**Research & review agents used:** Repo Research Analyst, Learnings Researcher, CTO Agent (`T1–T5 + T2b`), CPO Agent, CLO + Phase 2.7 `gdpr-gate` Auditor, SpecFlow Analyzer, Plan Review Panel (Code Simplicity + TypeScript + Architecture Strategist), Deepen-Plan Realism & Test-Compat Sweeper (Verify-the-Negative + Precedent-Diff + Mock-Impact Sweep), Deepen-Plan Multi-Reviewer Audit (Security Sentinel + Observability Coverage + Performance Oracle + Data Integrity)

### Key Improvements

1. **CI-critical `github-app-kind-isolation.test.ts` census completeness:** Add `"checkCustomerPreRedirectEligibility"` to `CALL_NAMES` alongside `"app/api/repo/eligibility/route.ts"` in `CUSTOMER_FILES` so `APP_KIND_CALL_RE` detects the new customer caller and enforces zero `"ops"` usage.
2. **Existing test-mock compatibility & pagination hardening (`server/github-app.ts`):** Guard `typeof response.headers?.get === "function"` in `listAppInstallations` (preventing `TypeError` across 8 headerless mocks in `test/github-app-find-installation.test.ts`), pass `redirect: "manual"`, validate `Array.isArray(page)` and `pathname === "/app/installations"`, track `seenUrls` against cycles, wrap `githubFetch` in `try/catch`, and add an early-exit `stopWhen` predicate (`coveredAccountIds.size === snapshot.accountIds.size`) leveraging GitHub's 1:1 `(app, account)` invariant so healthy traffic finishes on page 1 and avoids the >1,000-install cliff.
3. **Better Stack quota protection & operational-state oracle elimination:** Gate `connect_funnel` `log.warn` in `app/api/analytics/track/connect-funnel.ts` behind a dedicated per-IP `SlidingWindowCounter` (`15 req/min`, pruned via `startPruneInterval`) so an unauthenticated IP cannot exhaust Better Stack's `25k/day` quota; return strictly `{ eligible: true }` (omitting `indeterminate: true`) from `POST /api/repo/eligibility`'s HTTP body while keeping `outcome` + `reason` strictly server-side in `connect_eligibility_check` logs; use `PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS = 5_000` server-side + `AbortSignal.timeout(6_000)` client-side to avoid 20s button freezes.
4. **Sentry mirror & canonical 7-layer observability hygiene:** Mirror `is_workspace_owner` RPC errors (using cookie-scoped `createClient()` and `workspaceIdHash: hashUserId(activeWorkspaceId)`, never raw `workspaceId`) and non-`AppCredentialsMissingError` JWT throws via `reportSilentFallback(null | { name, message }, ...)` (never raw `Error` per `#8629`), and cite canonical `pino`, `vector`, `sentry-correlation`, and `Sentry monitor` layers across every `## Observability` `failure_modes` entry.
5. **Client state-machine & simplicity hardening (`connect-repo/page.tsx`):** Collapse the 4 stage refs into a single `emittedFunnelStagesRef: Set<ConnectFunnelStage>`; keep `runPreRedirectEligibility()` inside `handleConnectExisting`'s outer `loadingRef` `try/finally` (after the inner `repos`/`detect` `try/catch`); add `eligibilityInFlightRef` + `eligibilityPending` state in `handleResume` (passed to `<InterruptedState navPending={navPending || eligibilityPending} />`) with non-throwing `try/finally`; route non-owner `403` deterministically to non-refusal `failed` state with static client copy.

### New Considerations Discovered

- **Vitest lazy-import invariant:** `test/create-route-caller-check.test.ts` and `test/install-route-handler.test.ts` import real `server/github-app.ts` while mocking `@/server/github/customer-bindings` without `importOriginal`. Calling `getAllowedCustomerAccountSnapshot()` exclusively inside `checkCustomerPreRedirectEligibility`'s function body (never at module top-level) keeps all 23 non-`importOriginal` test mocks green.
- **Concrete code blueprints:** Verified, copy-paste-ready TypeScript blueprints for `customer-bindings.ts`, `github-app.ts`, `eligibility/route.ts`, `connect-funnel.ts`, `track/route.ts`, and `connect-repo/page.tsx` are embedded in `## Implementation Phases` below.

## Overview

Add a privacy-conscious connect-funnel event measuring apply, install, refusal, and abandonment across `/connect-repo`, and introduce a pre-redirect eligibility check (`POST /api/repo/eligibility`) backed by the existing customer GitHub App binding predicate (`apps/web-platform/server/github/customer-bindings.ts`). Ineligible users are stopped cleanly *before* being sent to GitHub App installation, rendering a truthful copy-only pre-redirect variant of the existing committed Frame A refusal screen ([connect-repo-installation-not-bound.pen](../../../../product/design/onboarding/connect-repo-installation-not-bound/connect-repo-installation-not-bound.pen)), while preserving fail-closed enforcement on `POST /api/repo/install`, zero `ops` App fallback, immutable `DOGFOOD_ACCOUNT_IDS`, untouched `docs/legal/*` / `knowledge-base/legal/*` / `P-4`, and no cut G1 automatic rebind.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Problem Statement / Motivation

Wave 3B PR 2 (`ADR-350` Amendment 2026-12-17), `#14422` (PR `#14517`), and `#14429` (PR `#14532`) established the fail-closed customer GitHub App split (`soleur-customer` vs `soleur-ai`), the split-record Gate-A binding path (`gate-a-binding-records.json` ∩ `CUSTOMER_GITHUB_APP_BINDINGS`), the post-install Frame A refusal screen, and the G10 Settings/KB reconnect banner, deferring `CPO-5` to `#14425`.

Two gaps remain on the `/connect-repo` onboarding funnel:

1. **Ineligible users are sent through GitHub App installation before eligibility is known:** When an authenticated user with a verified GitHub login has not yet installed `soleur-customer`, `POST /api/repo/detect-installation` returns `{ installed: false, reason: "not_installed" }`, and `apps/web-platform/app/(auth)/connect-repo/page.tsx` transitions directly to `GitHubRedirectState` ("Connecting to GitHub") and redirects them to `https://github.com/apps/soleur-customer/installations/new`. Only *after* they install the App on GitHub and return to `/connect-repo?installation_id=...` does `POST /api/repo/install` refuse them with `403 { code: "installation_not_bound" }`, leaving an unused GitHub App installation they must manually remove.
2. **No measured connect-funnel visibility:** `/connect-repo` emits zero telemetry for `apply` (clicking "Apply as a Beta Tester"), `install` (proceeding to GitHub App installation), `refusal` (hitting an account-level eligibility refusal), or `abandonment` (skipping or leaving the connect flow without connecting or applying). Meanwhile, Plausible Growth rejects custom props and Stats API v1 calls with HTTP `402`, so funnel telemetry must be both prop-free for Plausible and programmatically queryable off-host via Better Stack Logs without SSH or PII.

## Proposed Solution

Implement `#14425` per binding CTO rulings **T1–T5 + T2b** (recorded in `knowledge-base/project/specs/feat-one-shot-14425-connect-funnel-eligibility/decision-challenges.md`), CPO product advisory, CLO legal assessment, Phase 2.7 `soleur:gdpr-gate` audit, SpecFlow analysis, and deepen-plan audit refinements:

1. **Read-only customer binding snapshot & paginated installation listing (`T1`):**
   - In `apps/web-platform/server/github/customer-bindings.ts`, export `getAllowedCustomerAccountSnapshot(): AllowedCustomerAccountSnapshot` (`{ readonly accountIds: ReadonlySet<number>; readonly configDegraded: boolean }`) backed by immutable `DOGFOOD_ACCOUNT_IDS` and lazily-memoized `getActiveGateABindings()`. Never widen `DOGFOOD_ACCOUNT_IDS`, never define `isAllowedCustomerAccountId`, and keep the single `process.env.CUSTOMER_GITHUB_APP_BINDINGS` read intact. `configDegraded` is `true` on any warning other than `"uncommitted_doppler_keys"`.
   - In `apps/web-platform/server/github-app.ts`, add internal `parseNextLinkUrl` (header length `<= 4096`, per-segment RFC 8288 `rel="next"`, enforcing `new URL(candidate).pathname === "/app/installations"`) and bounded paginated `listAppInstallations(kind, jwt, signal?, stopWhen?)` (up to `MAX_INSTALLATIONS_PAGES = 10`, routed strictly through `githubFetch` with `redirect: "manual"`, `try/catch` around fetch/JSON, `Array.isArray(page)` guard, `typeof response.headers?.get === "function"` guard, `seenUrls` cycle guard, and zero new raw `fetch(` sites). Upgrade `findOrgInstallationForUser` to use `listAppInstallations`.
   - Export `checkCustomerPreRedirectEligibility(kind: "customer", githubLogin: string, signal?: AbortSignal)` from `apps/web-platform/server/github-app.ts` returning `{ status: "eligible" } | { status: "not_eligible" } | { status: "indeterminate"; reason: PreRedirectIndeterminateReason }`:
     - Validates `HELPER_LOGIN_RE.test(githubLogin)` (`invalid_login`), calls `getAllowedCustomerAccountSnapshot()` exclusively inside the function body (`config_degraded`), and catches all `createAppJwt("customer")` errors (`credentials_unavailable`, mirroring non-`AppCredentialsMissingError` throws via `reportSilentFallback` with plain `{ name, message }`, never falling back to `"ops"`).
     - Calls `listAppInstallations("customer", jwt, signal, stopWhen)` with early-exit `stopWhen` once `coveredAccountIds.size === snapshot.accountIds.size` (GitHub enforces ≤1 installation per `(app, account)`). Returns `indeterminate` immediately on `list.degraded` (`installations_fetch_failed`) or `list.truncated` (`installations_truncated`).
     - Checks active non-suspended bound personal accounts (`account.type === "User"`) first with zero extra network calls; checks `account.type === "Organization"` accounts concurrently (bounded `Promise.all`) via `generateInstallationToken("customer", inst.id, { signal })` + `probeOrgMembership`, marking unknown/missing `account.type`/`login`, aborted `signal`, token mint errors, or `"indeterminate"` probes as `probeDegraded = true`.
     - If `probeDegraded` -> `membership_probe_failed`; if ANY `accountId` in `snapshot.accountIds` is not in `coveredAccountIds` -> `uninstalled_allowed_account` (fail-open so first-time Gate-A org partners are never blocked); otherwise -> `not_eligible`.

2. **Dedicated read-only `POST /api/repo/eligibility` route (`T1`, `T2b`, Security/Perf P1/P2):**
   - Create `apps/web-platform/app/api/repo/eligibility/route.ts` (exporting only `POST` per `cq-nextjs-route-files-http-only-exports`).
   - Enforce `validateOrigin(request)` -> `rejectCsrf`, `verifiedUserId(request)` (`401`), and `repoBindRateLimited("eligibility", userId)` -> `repoBindRateLimitResponse()` (`429`).
   - Check active workspace ownership using cookie-scoped `await createClient()` (`resolveActiveWorkspace` + `supabase.rpc("is_workspace_owner", ...)`, because `EXECUTE` is revoked from `service_role`): DB errors mirror to Sentry (`reportSilentFallback(null, ...)` with `workspaceIdHash: hashUserId(activeWorkspaceId)`, never raw `workspaceId` alongside `userId`) and fail open (`200 { eligible: true }`); verified non-owner member returns `403 { error: "Only the workspace owner can connect a repository." }` (never `connect_not_eligible`).
   - Instantiate `createServiceClient()` afterwards and resolve GitHub login via `resolveGithubLoginForUser(serviceClient, userId, "repo-eligibility")`:
     - `{ ok: false }` -> fail-open `200 { eligible: true }` + `connect_eligibility_check` (`outcome: "indeterminate", reason: "identity_degraded"`).
     - `{ ok: true, login: null }` -> `githubIdentityRequired({ route: "eligibility", userId })` (`403 { code: GITHUB_IDENTITY_REQUIRED_CODE }`, routing email-only users to `github_resolve`).
   - Call `checkCustomerPreRedirectEligibility("customer", identity.login, AbortSignal.timeout(PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS))` (`5_000` ms):
     - `"not_eligible"` -> `200 { eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE }`.
     - `"eligible"` or `"indeterminate"` -> `200 { eligible: true }` (omitting `indeterminate` from the HTTP body so external callers cannot probe pending Gate-A slots or config state; exact `outcome` + `reason` stay server-side in `connect_eligibility_check` logs).
   - Emit strictly PII-free Pino `warn` (`level: 40`) event (`{ event: "connect_eligibility_check", outcome, reason }` — exact 3 keys) passing `apps/web-platform/infra/vector.toml`'s `app_container_warn_filter` (`level_int >= 40`) to Better Stack Logs without SSH and without Sentry exceptions.
   - Extend `RepoConnectRoute` in `apps/web-platform/server/repo-connect-responses.ts` with `"eligibility"` (keeping `INDETERMINATE_REPORT` exhaustive), and add BOTH `"checkCustomerPreRedirectEligibility"` to `CALL_NAMES` AND `"app/api/repo/eligibility/route.ts"` to `CUSTOMER_FILES` in `apps/web-platform/test/github-app-kind-isolation.test.ts`.

3. **Truthful copy-only pre-redirect Frame A variant (`T3`, CPO, committed `.pen`):**
   - Export `CONNECT_NOT_ELIGIBLE_CODE = "connect_not_eligible" as const` from `apps/web-platform/lib/repo-connect-codes.ts`.
   - Add `ERROR_COPY[CONNECT_NOT_ELIGIBLE_CODE]` in `apps/web-platform/components/connect-repo/failed-state.tsx` reusing the exact committed Frame A layout (`knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/connect-repo-installation-not-bound.pen`) — same headline (`"Repo connection isn't available for your account yet"`), same body (`"Repository connection is currently limited to Soleur Beta Testers. Nothing was connected to your Soleur workspace."`), primary gold CTA (`Apply as a Beta Tester` -> `https://soleur.ai/pricing/#apply`), secondary ghost CTA (`Continue to dashboard` -> `onSkip`), and 2 truthful pre-redirect steps:
     1. `"Apply as a Beta Tester."`
     2. `"Already accepted: reply to your onboarding email or write to hello@soleur.ai so we can finish enabling your account."`
     (omitting `"keep the app installed"` and `"Not applying: remove the app."`).
   - Hide `"GitHub Status Page"` for both `INSTALLATION_NOT_BOUND_CODE` and `CONNECT_NOT_ELIGIBLE_CODE`, keep `INSTALLATION_NOT_BOUND_CODE` unchanged for post-install refusals, and add optional `onApply?: () => void` and `onTerminalNav?: () => void` callbacks on `FailedState`.
   - Append a brief "Pre-redirect variant" note to `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/implementation-brief.md`.

4. **Privacy-conscious 4-stage connect-funnel event (`T2`, `T2b`, `T4`, `T5`, CLO/GDPR Gate, SpecFlow):**
   - Define 4 canonical prop-free Plausible goals: `connect.funnel.apply`, `connect.funnel.install`, `connect.funnel.refusal`, `connect.funnel.abandonment`.
   - Register all 4 in `apps/web-platform/server/inngest/functions/cron-plausible-goals.ts` (`CANONICAL_GOALS` 14 -> 18), `scripts/provision-plausible-goals.sh`, `apps/web-platform/test/server/inngest/cron-plausible-goals.test.ts`, and `knowledge-base/marketing/analytics/plausible-goals.md`.
   - Create sibling `apps/web-platform/app/api/analytics/track/connect-funnel.ts` holding `CONNECT_FUNNEL_STAGE_BY_GOAL`, `resolveConnectFunnelStage(goal)`, and a dedicated per-IP `SlidingWindowCounter` (`15 req/min`, pruned via `startPruneInterval`, with `__resetConnectFunnelLogThrottleForTest()`) gating ONLY the Better Stack `log.warn` emit against unauthenticated log-quota flooding (keeping `track/route.ts` HTTP-only).
   - In `apps/web-platform/app/api/analytics/track/route.ts`:
     - Keep `ALLOWED_PROP_KEYS = new Set(["path"])` untouched in `sanitize.ts`.
     - After `validateOrigin`, `analyticsTrackThrottle`, and `isTrackBody`, and **before** `if (!siteId)`, if `resolveConnectFunnelStage(parsed.goal)` returns a `stage` AND `connectFunnelLogThrottle.isAllowed(ip)` is true, emit `log.warn({ event: "connect_funnel", stage }, "connect-funnel event")` (strictly 2 keys, zero PII/IP/user/repo/installation identifiers).
     - Omit `props` from the Plausible JSON payload when `Object.keys(safeProps).length === 0` so prop-free goals never trigger Plausible Growth HTTP `402`.
   - In `apps/web-platform/app/(auth)/connect-repo/page.tsx`:
     - Run `runPreRedirectEligibility()` (`POST /api/repo/eligibility` with `AbortSignal.timeout(6_000)`) ONLY on user actions (`handleConnectExisting` inside outer `loadingRef` `try/finally` after inner `repos`/`detect` `try/catch`, `handleCreateSubmit` before `setState("github_redirect")`, and `handleResume` behind `eligibilityInFlightRef` + `eligibilityPending` state in non-throwing `try/finally` strictly before `hardNav.run(...)` / `hardNav.latch()`) — NEVER on initial mount (`T5`). Pass `navPending={navPending || eligibilityPending}` to `<InterruptedState />`.
     - Handle `PreRedirectDecision` via exhaustive `switch` (`const _exhaustive: never`): `"refused"` -> `showInstallationNotBound(CONNECT_NOT_ELIGIBLE_CODE)`; `"github_resolve"` -> `clearCreateIntent(); setState("github_resolve")`; `"non_owner"` -> `clearPendingCreateFlow(); setSetupError("Only the workspace owner can connect a repository."); setSetupErrorCode(null); setExistingWorkspaceId(null); setState("failed")` (static client copy, zero `connect.funnel.refusal`, zero redirect); `"allow"` -> proceed.
     - Maintain strictly **in-memory** React refs (`emittedFunnelStagesRef: Set<ConnectFunnelStage>`, `suppressAbandonmentRef`, `installCallbackAttemptedRef` for React 19 StrictMode callback dedup) — **zero** cookies, `localStorage`, or `sessionStorage` writes for analytics (ePrivacy Art. 5(3)).
     - Wire `apply`, `install`, `refusal`, `abandonment`, `pagehide`, `pageshow` (`event.persisted` bfcache reset when non-terminal), and shared `persistReturnTo()` per CTO T4 & SpecFlow #5/#9/#11.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified live:** `#14425` (`Add connect-funnel event and pre-redirect eligibility`, OPEN, `priority/p2-medium`, `type/feature`, `domain/product`) and `#13980` (`feat: Segment B ICP & MVP company-wide realignment (Waves 1-4)`, OPEN).
- **Collision pre-check (`collision-precheck.sh 14425`):** Returned only this branch's auto-created draft PR `#14558` (`WIP: feat-one-shot-14425-connect-funnel-eligibility`) and unrelated `test-all.sh` processes in other worktrees. No competing work on `#14425`.
- **ADR & prior-art check (`ADR-350` Amendments 2026-12-17 and 2026-12-21, PR `#14517`, PR `#14532`, Wave 3B PR 2 plan):**
  - Wave 3B PR 2 (`ADR-350` Amendment 2026-12-17) shipped the fail-closed `appKind: "ops" | "customer"` split, `DOGFOOD_ACCOUNT_IDS = [145963795]`, `POST /api/repo/install` refusal `403 { code: "installation_not_bound" }`, and Frame A in `FailedState` (`connect-repo-installation-not-bound.pen`), deferring `CPO-5` ("a connect-funnel event and pre-redirect eligibility check") to `#14425`.
  - `#14422` / PR `#14517` (`332310d6ea`) shipped the Gate-A split-record binding path (`gate-a-binding-records.json` ∩ `CUSTOMER_GITHUB_APP_BINDINGS`) behind `isAllowedCustomerInstallationAccount(accountId, installationId)`. `DOGFOOD_ACCOUNT_IDS` remains immutable; `docs/legal/*`, `knowledge-base/legal/*`, and `P-4` remain unchanged at 0 enrolled partners.
  - `#14429` / PR `#14532` (`cb167342d7`) shipped the G10 not-eligible `ReconnectNotice` banner and typed KB-sync `error_class`, keeping G1 automatic rebind cut.
- **Codebase state confirmed on `origin/main`:**
  - `POST /api/repo/detect-installation` returns `{ installed: false, reason: "not_installed" }` when an ineligible user has not yet installed the customer App, causing `connect-repo/page.tsx` to transition to `github_redirect` and send the user to `https://github.com/apps/soleur-customer/installations/new`, only to refuse them after installation on `POST /api/repo/install`.
  - `apps/web-platform/app/(auth)/connect-repo/page.tsx` and `components/connect-repo/*` emit zero analytics or funnel events today.
  - Existing cookie-free analytics pipeline (`lib/analytics-client.ts` -> `POST /api/analytics/track` -> Plausible, plus `cron-plausible-goals.ts` / `scripts/provision-plausible-goals.sh` parity) and Vector's `app_container_warn_filter` (`level_int >= 40` in `apps/web-platform/infra/vector.toml`) already exist.
  - `public.users` stores only `github_username` (no numeric GitHub ID column); email-only users who use `/api/auth/github-resolve` do not have a linked Supabase GitHub identity.

### Property List & Cut List (Phase 0.6b)

**Property List (observable outcomes):**

1. An ineligible user attempting to connect or resume GitHub App installation is classified as ineligible BEFORE being redirected to `https://github.com/apps/soleur-customer/installations/new`, using the existing customer binding predicate in `server/github/customer-bindings.ts` (never widening `DOGFOOD_ACCOUNT_IDS` and never falling back to the `ops` App).
2. A first-time eligible Gate-A partner (whose allowed account ID has no active customer App installation yet) and a degraded/indeterminate GitHub/DB/identity lookup are never falsely refused pre-redirect; an email-only user with no GitHub login still routes through `github_resolve` before eligibility is decided; a non-owner team workspace member is never misclassified as Beta-refused.
3. The pre-redirect refusal renders neutral, truthful user-facing copy reusing the committed Frame A layout (`connect-repo-installation-not-bound.pen`) with clear Apply and Continue-to-dashboard exits and without inaccurate "keep the app installed" / "remove the app" instructions.
4. A privacy-conscious connect-funnel event measures all four stages — apply, install, refusal, and abandonment — without emitting PII, user IDs, GitHub logins, repo URLs, or installation IDs, without terminal-storage (`sessionStorage`/`localStorage`/cookie) analytics markers, and without double-counting or false-counting intentional forward redirects as abandonment.
5. All existing `ops` vs `customer` isolation censuses, GitHub egress censuses, Plausible goal parity checks, `route-getuser` census, button primitive sweep, light-theme tokenization guards, and legal/GDPR boundaries remain green without touching `docs/legal/*`, `knowledge-base/legal/*`, or `P-4`, and without implementing cut G1 rebind.

**Cut List (mechanisms cut before design):**

- New Supabase funnel events table / migration -> cut because Plausible (`/api/analytics/track`) + PII-free structured pino `warn` logs (Better Stack) measure aggregate funnel stages with zero schema/WAL/Art. 17 erasure surface.
- Adding OAuth `read:org` scopes or storing numeric GitHub IDs on `public.users` -> cut because paginated `GET /app/installations` via customer App JWT + `getAllowedCustomerAccountSnapshot()` avoids widening OAuth scopes, avoids DB migrations, and requires zero new PII columns.
- Editing `apps/web-platform/infra/vector.toml` -> cut because `log.warn` (`level: 40`) already passes `app_container_warn_filter` (`level_int >= 40`) without host Vector reload / Terraform triggers (matching `claude-cost-marker.ts` and `cron-liveness-marker.ts`).
- Widening `ALLOWED_PROP_KEYS` in `app/api/analytics/track/sanitize.ts` -> cut because 4 prop-free Plausible goals avoid Plausible Growth HTTP `402` and keep the single PII chokepoint unchanged.
- New UI layout / custom modal for pre-redirect refusal -> cut because `FailedState` (`connect-repo-installation-not-bound.pen` Frame A) already provides the reviewed refusal screen layout.
- G1 automatic rebind -> cut per ADR-350 S3 and issue constraints.

### Relevant Files, Stack & Guardrails

- **Stack (`apps/web-platform/package.json`):** `next: ~16.4.6` (App Router), `react: ^19.1.0`, `typescript: ^5.7.0`, `vitest: ^4.1.11`. Verification: `npx next typegen && npm run typecheck`, `npm run lint`, `npm run test:ci`, `npm run build`.
- **Census & parity tests to keep green:**
  - `test/github-app-kind-isolation.test.ts` (`CALL_NAMES` updated with `"checkCustomerPreRedirectEligibility"` AND `CUSTOMER_FILES` updated with `"app/api/repo/eligibility/route.ts"`; `OPS_FILES`, `CREDENTIAL_READERS`, `RAW_JWT_OR_CREDS_CALLERS` unchanged)
  - `test/github-url.test.ts` (`GUARDED_FILES` exact per-file `fetch(` counts unchanged because `listAppInstallations` routes through `githubFetch`; CodeQL adjacency unchanged)
  - `test/server/inngest/cron-plausible-goals.test.ts` (`CANONICAL_GOALS` updated 14 -> 18, parity with `scripts/provision-plausible-goals.sh`)
  - `test/api-analytics-track.test.ts` & `test/sanitize-props.test.ts`
  - `test/server/github/customer-bindings.test.ts` & `test/customer-dpa-register-parity.test.ts` (never name symbol `isAllowedCustomerAccountId`; keep single `process.env.CUSTOMER_GITHUB_APP_BINDINGS` read; `DOGFOOD_ACCOUNT_IDS === [145963795]`)
  - `test/server/route-getuser-census.test.ts` (`verifiedUserId(request)`, zero `getUser()`)
  - `test/components/button-primitive-sweep.test.ts` (`NATIVE_BUTTON_BASELINE = 52`; zero new native `<button>`)
  - `test/light-theme-tokenization.test.tsx` (Group D covers all `components/connect-repo/*.tsx`)
  - `test/connect-repo-not-bound-state.test.tsx`, `test/connect-repo-page.test.tsx`, `test/connect-repo-failed-state.test.tsx`, `test/detect-installation-fallback.test.ts`, `test/github-app-find-installation.test.ts`
- **Key institutional learnings applied:**
  - `2026-03-30-plausible-http-402-graceful-skip.md` & `2026-06-08-brainstorm-funnel-reframe-substrate-exists-and-tool-cannot-read-back.md`: Plausible Growth returns `402` on custom props and Stats API v1 -> use prop-free goals + Better Stack pino `warn` (`level: 40`).
  - `2026-12-17-a-degraded-identity-read-must-not-read-as-no-identity.md`: use `resolveGithubLoginForUser`; never collapse degraded reads into refusal or `github_identity_required`.
  - `2026-12-21-detect-installation-passive-mount-team-workspace-auto-persist-leak.md`: keep eligibility out of mutating passive-mount `detect-installation`; never emit raw `workspaceId` alongside `userId`.
  - `2026-12-07-pino-mirror-dedupe-swallows-sentry-fallback-ops.md`: pass `null` or plain `{ name, message }` (never raw `Error`) to `reportSilentFallback` / `warnSilentFallback`.
  - `2026-09-27-resolution-is-not-terminality-and-a-zombie-episode-can-kill-the-retry.md`: call `hardNav.latch()` ONLY immediately before `window.location.assign(...)`, never before eligibility resolves.
  - `2026-04-15-nextjs-15-route-file-non-http-exports.md`: `route.ts` files export ONLY HTTP method handlers (`POST`).
  - `2026-08-06-my-compliance-pr-breached-its-own-undertaking-and-every-gate-was-green.md`: zero private repo names, logins, installation IDs, or historical counts in telemetry, fixtures, or public text.
- **External research (Phase 1.6):** Skipped — strong local context across existing `customer-bindings.ts`, `connect-repo`, `/api/analytics/track`, and `vector.toml` patterns.
- **Functional overlap check (Phase 1.5b):** No uncovered stacks and no overlapping community tools needed for this internal app feature.
- **C4 check (`model.c4`, `views.c4`, `spec.c4`):** `founder`, `betaContact`, `platform.webapp.{dashboard,api,auth}`, `github` (`#external`), `plausible` (`#external`), and edges `webapp -> plausible`, `dashboard -> plausible`, `webapp -> github` are already modeled and included in `views.c4`. Verified `plugins/soleur/test/c4-count-parity.test.sh` passes 13/13 on worktree HEAD. Zero C4 changes required.
- **Required-reading patterns:** Checked `knowledge-base/project/patterns/` (7 files, all `required_reading: false`).
- **Open questions (research not found):** None — client abandonment dedup (`pagehide` + `pageshow` bfcache reset) and Vector log-level routing (`warn` = 40) were resolved by CTO rulings `T4` and `T2b`.

## Implementation Phases

### Phase 1 — Binding Snapshot, Paginated Customer Listing & `POST /api/repo/eligibility` (RED → GREEN)

1. **`apps/web-platform/server/github/customer-bindings.ts`**:
   - Export `AllowedCustomerAccountSnapshot` (`{ readonly accountIds: ReadonlySet<number>; readonly configDegraded: boolean }`) and TSDoc-annotated `getAllowedCustomerAccountSnapshot(): AllowedCustomerAccountSnapshot` using `DOGFOOD_ACCOUNT_IDS` + `getActiveGateABindings()`. Keep `DOGFOOD_ACCOUNT_IDS` immutable, keep the single `process.env.CUSTOMER_GITHUB_APP_BINDINGS` read, and never define `isAllowedCustomerAccountId`.
2. **`apps/web-platform/server/github-app.ts`**:
   - Import `AppCredentialsMissingError` from `./github/app-private-key` and `getAllowedCustomerAccountSnapshot` from `./github/customer-bindings` (invoked **only** inside `checkCustomerPreRedirectEligibility`, never at module init, preserving all 23 non-`importOriginal` Vitest mocks).
   - Add internal `parseNextLinkUrl(linkHeader: string | null): string | null` (bounds `linkHeader.length <= 4096`, splits on `,`, parses RFC 8288 `<url>; ... rel="next"` / `rel=next`, verifies `new URL(candidate).pathname === "/app/installations"`) and bounded paginated `listAppInstallations(kind: AppKind, jwt: string, signal?: AbortSignal, stopWhen?: (accumulated: readonly AppInstallationSummary[]) => boolean)`:
     - Up to `MAX_INSTALLATIONS_PAGES = 10` pages, routed strictly through `githubFetch` with `redirect: "manual"` inside `try/catch`.
     - Treats non-200 (including 3xx), thrown egress/network/abort errors, non-JSON, non-array (`!Array.isArray(page)`), or repeated URLs (`seenUrls.has(nextUrl)`) as `{ installations, degraded: true, truncated: false }`.
     - Reads Link header safely via `typeof response.headers?.get === "function" ? response.headers.get("link") : null` (keeps all 8 headerless mocks in `test/github-app-find-installation.test.ts` green).
     - Checks `stopWhen?.(installations)` after each page and returns early with `{ installations, degraded: false, truncated: false }`.
   - Update `findOrgInstallationForUser` to consume `listAppInstallations` (propagating `list.degraded || list.truncated`).
   - Export `PreRedirectIndeterminateReason`, `CustomerPreRedirectEligibilityResult`, and TSDoc-annotated `checkCustomerPreRedirectEligibility(kind: "customer", githubLogin: string, signal?: AbortSignal)`:
     - Validates `HELPER_LOGIN_RE.test(githubLogin)` -> `invalid_login`.
     - Reads `getAllowedCustomerAccountSnapshot()` -> `config_degraded` if `snapshot.configDegraded`.
     - Mints `createAppJwt(kind)` inside `try/catch`: on `AppCredentialsMissingError` returns `credentials_unavailable` (already mirrored by `appCredentials("customer")`); on any other error mirrors via `reportSilentFallback({ name, message }, { feature: "github-app", op: "app-credentials-invalid", tags: { kind: "customer" }, message: "Customer GitHub App credentials unusable during pre-redirect eligibility check" })` and returns `credentials_unavailable` (zero `"ops"` fallback).
     - Calls `listAppInstallations(kind, jwt, signal, stopWhen)` where `stopWhen` stops once every `accountId` in `snapshot.accountIds` is covered by an active non-suspended bound installation.
     - Short-circuits on `list.degraded` (`installations_fetch_failed`) or `list.truncated` (`installations_truncated`).
     - Checks active non-suspended bound personal accounts (`account.type === "User"`) first; checks covered `"Organization"` accounts concurrently (`Promise.all`) via `generateInstallationToken(kind, inst.id, { signal })` + `probeOrgMembership`; marks unknown/missing `account.type`/`login`, aborted `signal`, token mint errors, or `"indeterminate"` probes as `probeDegraded = true`.
     - If `probeDegraded` -> `membership_probe_failed`; if any `accountId` in `snapshot.accountIds` is absent from `coveredAccountIds` -> `uninstalled_allowed_account`; else -> `not_eligible`.
3. **`apps/web-platform/server/repo-connect-responses.ts`**:
   - Export `PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS = 5_000`.
   - Extend `RepoConnectRoute` with `"eligibility"` and add `eligibility: { feature: "repo-eligibility", op: "caller-write-indeterminate" }` to `INDETERMINATE_REPORT`.
4. **`apps/web-platform/lib/repo-connect-codes.ts`**:
   - Export TSDoc-annotated `CONNECT_NOT_ELIGIBLE_CODE = "connect_not_eligible" as const`.
5. **`apps/web-platform/app/api/repo/eligibility/route.ts`** (new file — HTTP-only `POST` export):
   - Enforce `validateOrigin` -> `rejectCsrf`, `verifiedUserId(request)` (`401`), `repoBindRateLimited("eligibility", userId)` (`429`).
   - Use cookie-scoped `await createClient()` for `resolveActiveWorkspace(userId, supabase)` and `supabase.rpc("is_workspace_owner", ...)`: on `!activeResolution.ok`, emit `connect_eligibility_check` (`indeterminate`, `workspace_check_failed`) and return `200 { eligible: true }`; on `ownerRes.error`, mirror via `reportSilentFallback(null, { feature: "repo-eligibility", op: "is-workspace-owner", extra: { userId, workspaceIdHash: hashUserId(activeWorkspaceId) }, message: "is_workspace_owner check failed during repo eligibility check" })` (never raw `Error`, never raw `workspaceId`), emit `connect_eligibility_check` (`indeterminate`, `workspace_check_failed`), and return `200 { eligible: true }`; on `ownerRes.data !== true`, emit `connect_eligibility_check` (`non_owner`, `not_workspace_owner`) and return `403 { error: "Only the workspace owner can connect a repository." }`.
   - Instantiate `createServiceClient()` and call `resolveGithubLoginForUser(serviceClient, userId, "repo-eligibility")`: `!ok` -> emit `connect_eligibility_check` (`indeterminate`, `identity_degraded`) and return `200 { eligible: true }`; `!login` -> emit `connect_eligibility_check` (`identity_required`, `no_github_identity`) and return `githubIdentityRequired({ route: "eligibility", userId })`.
   - Call `checkCustomerPreRedirectEligibility("customer", identity.login, AbortSignal.timeout(PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS))` with exhaustive `switch` (`const _exhaustive: never`): `"not_eligible"` -> `200 { eligible: false, code: CONNECT_NOT_ELIGIBLE_CODE }`; `"eligible"` or `"indeterminate"` -> `200 { eligible: true }`.
   - Every `connect_eligibility_check` `logger.warn` carries strictly 3 keys `{ event: "connect_eligibility_check", outcome, reason }`.
6. **`apps/web-platform/test/github-app-kind-isolation.test.ts`**:
   - Add `"checkCustomerPreRedirectEligibility"` to `CALL_NAMES` AND `"app/api/repo/eligibility/route.ts"` to `CUSTOMER_FILES` (sorted between `detect-installation` and `install`).

#### Phase 1 Research Insights (Deepen Pass)

**Blueprint (`apps/web-platform/server/github/customer-bindings.ts`):**

```ts
export interface AllowedCustomerAccountSnapshot {
  readonly accountIds: ReadonlySet<number>;
  readonly configDegraded: boolean;
}

/**
 * Read-only snapshot of GitHub account IDs admitted by DOGFOOD_ACCOUNT_IDS or
 * active reviewed Gate-A bindings, plus whether Gate-A config parsing reported
 * a degrading warning (`uncommitted_doppler_keys` is safely ignored).
 */
export function getAllowedCustomerAccountSnapshot(): AllowedCustomerAccountSnapshot {
  const activeGateA = getActiveGateABindings();
  const accountIds = new Set<number>(DOGFOOD_ACCOUNT_IDS);
  for (const accountId of activeGateA.byAccountId.keys()) {
    accountIds.add(accountId);
  }
  const configDegraded = activeGateA.warnings.some(
    (w) => w.reason !== "uncommitted_doppler_keys",
  );
  return { accountIds, configDegraded };
}
```

**Blueprint (`apps/web-platform/server/github-app.ts` `parseNextLinkUrl` + `listAppInstallations`):**

```ts
const MAX_INSTALLATIONS_PAGES = 10;
const MAX_LINK_HEADER_CHARS = 4_096;

function parseNextLinkUrl(linkHeader: string | null): string | null {
  if (!linkHeader || linkHeader.length > MAX_LINK_HEADER_CHARS) return null;
  for (const segment of linkHeader.split(",")) {
    const match = /^\s*<([^>\s]+)>\s*;(.*)$/.exec(segment);
    if (!match) continue;
    const [, rawUrl, params] = match;
    if (!/(?:^|;)\s*rel\s*=\s*(?:"[^"]*\bnext\b[^"]*"|next(?:\s*;|\s*$))/i.test(params)) {
      continue;
    }
    try {
      const parsed = new URL(rawUrl);
      if (parsed.pathname !== "/app/installations") return null;
      return rawUrl;
    } catch {
      return null;
    }
  }
  return null;
}
```

### Phase 2 — Privacy-Conscious Connect-Funnel Event & Plausible Goal Parity (RED → GREEN)

1. **`apps/web-platform/app/api/analytics/track/connect-funnel.ts`** (new sibling module — keeps `track/route.ts` HTTP-only):
   - Export `CONNECT_FUNNEL_STAGE_BY_GOAL`, `CONNECT_FUNNEL_GOALS`, `ConnectFunnelGoal`, `ConnectFunnelStage`, TSDoc-annotated `resolveConnectFunnelStage(goal: string): ConnectFunnelStage | null`, `connectFunnelLogThrottle` (`SlidingWindowCounter({ windowMs: 60_000, maxRequests: 15 })` + `startPruneInterval`), and `__resetConnectFunnelLogThrottleForTest()`.
2. **`apps/web-platform/app/api/analytics/track/route.ts`**:
   - Keep `ALLOWED_PROP_KEYS = new Set(["path"])` untouched in `sanitize.ts`.
   - After `validateOrigin`, `analyticsTrackThrottle`, and `isTrackBody`, and **before** `if (!siteId)`: if `const funnelStage = resolveConnectFunnelStage(parsed.goal)` is non-null AND `connectFunnelLogThrottle.isAllowed(ip)` is true, emit `log.warn({ event: "connect_funnel", stage: funnelStage }, "connect-funnel event")` (strictly 2 keys, zero PII/IP/user/repo/installation data).
   - Build Plausible payload omitting `props` when `Object.keys(safeProps).length === 0` (`...(Object.keys(safeProps).length > 0 ? { props: safeProps } : {})`).
3. **`apps/web-platform/server/inngest/functions/cron-plausible-goals.ts`**, **`scripts/provision-plausible-goals.sh`**, **`apps/web-platform/test/server/inngest/cron-plausible-goals.test.ts`**, and **`knowledge-base/marketing/analytics/plausible-goals.md`**:
   - Append the 4 canonical event goals (`connect.funnel.apply`, `connect.funnel.install`, `connect.funnel.refusal`, `connect.funnel.abandonment`), updating `CANONICAL_GOALS` count from 14 to 18 and keeping parity assertions green.

### Phase 3 — Pre-Redirect Refusal Copy & Client Funnel Instrumentation (RED → GREEN)

1. **`apps/web-platform/components/connect-repo/failed-state.tsx`**:
   - Add `ERROR_COPY[CONNECT_NOT_ELIGIBLE_CODE]` reusing Frame A layout with 2 truthful pre-redirect steps (omitting `"keep the app installed"` and `"remove the app"`), hiding `"GitHub Status Page"` for both `INSTALLATION_NOT_BOUND_CODE` and `CONNECT_NOT_ELIGIBLE_CODE`.
   - Add optional `onApply?: () => void` (wired to primary CTA `<a href={copy.primaryCta.href}>` when `copy.primaryCta.action === "apply"`) and `onTerminalNav?: () => void` (invoked right before `switchAction.latch()` and `reinstall.latch()`).
2. **`apps/web-platform/app/(auth)/connect-repo/page.tsx`**:
   - Maintain strictly **in-memory** React refs: single `emittedFunnelStagesRef = useRef<Set<ConnectFunnelStage>>(new Set())`, `suppressAbandonmentRef`, `installCallbackAttemptedRef` (StrictMode callback dedup), `eligibilityInFlightRef`, plus `const [eligibilityPending, setEligibilityPending] = useState(false)`. Zero `sessionStorage`/`localStorage`/cookies for analytics.
   - `emitConnectFunnel(stage)`: if `!emittedFunnelStagesRef.current.has(stage)`, add to set and call `void track(\`connect.funnel.${stage}\`)`.
   - `persistReturnTo()`: shared helper storing `safeReturnTo(searchParams.get("return_to"))` (when non-default) before `github_resolve`, `handleGitHubRedirectContinue`, `handleUpdateAccess`, and `handleResume`.
   - `runPreRedirectEligibility()`: `POST /api/repo/eligibility` with `signal: AbortSignal.timeout(6_000)` returning typed `PreRedirectDecision` (`"allow" | "refused" | "github_resolve" | "non_owner"`), failing open (`"allow"`) on non-200/404/timeout/network error.
   - Call `runPreRedirectEligibility()` (exhaustive `switch` with `const _exhaustive: never`):
     - In `handleConnectExisting`: run **after** the inner `repos`/`detect-installation` `try/catch` while still inside the outer `try { ... } finally { loadingRef.current = false; setReposLoading(false); }` lock.
     - In `handleCreateSubmit`: run before `setState("github_redirect")`.
     - In `handleResume`: guarded by `eligibilityInFlightRef` + `setEligibilityPending(true/false)` inside non-throwing `try/finally` strictly before `hardNav.run(...)` (passing `navPending={navPending || eligibilityPending}` to `<InterruptedState />`). Never runs on initial mount (`T5`).
     - On `"non_owner"`: `clearPendingCreateFlow(); setSetupError("Only the workspace owner can connect a repository."); setSetupErrorCode(null); setExistingWorkspaceId(null); setState("failed")` (static client copy, zero `connect.funnel.refusal`, zero redirect).
   - Wire `apply`, `install`, `refusal`, `abandonment`, `pagehide`, and `pageshow` (`if (event.persisted && !emittedFunnelStagesRef.current.has("refusal") && !emittedFunnelStagesRef.current.has("apply") && stateRef.current !== "ready" && stateRef.current !== "setting_up") suppressAbandonmentRef.current = false`) per CTO T4 & SpecFlow #5/#9.
3. **`knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/implementation-brief.md`**:
   - Append a short "Pre-redirect variant (`connect_not_eligible`)" note documenting the 2-step copy reuse of Frame A.

### Phase 4 — Tests, Censuses & Build Verification

1. Add new unit/integration test suites:
   - `apps/web-platform/test/api/repo-eligibility.test.ts` (auth 401, CSRF 403, rate-limit 429, non-owner 403, `is_workspace_owner` error Sentry mirror with `workspaceIdHash` + fail-open `200 { eligible: true }`, email-only `github_identity_required`, all-installed-ineligible `200 { eligible: false, code: "connect_not_eligible" }`, eligible user/org `200 { eligible: true }`, uninstalled Gate-A partner / degraded GoTrue / DB / GitHub / pagination / missing-creds fail-open `200 { eligible: true }` with zero `indeterminate` key leaked over HTTP, exact-key 3-field PII-free `connect_eligibility_check` `warn` log assertion filtered by `event === "connect_eligibility_check"`, zero `ops` fallback).
   - `apps/web-platform/test/connect-repo-funnel-and-eligibility.test.tsx` (pre-redirect refusal renders 2-step Frame A without "remove the app", never navigates to GitHub; mount stays on `choose` without calling `/api/repo/eligibility`; `apply`, `install`, `refusal`, `abandonment` single-emit + suppression matrix across `Skip`, `pagehide`, `pageshow` bfcache restore, `Continue to dashboard`, `Continue to GitHub`, `Resume on GitHub` including `eligibilityPending` release on refusal, `Continue with GitHub`, `ready`, `setting_up`, non-owner `403`, mixed-install `REPO_ACCESS_DENIED_CODE`, StrictMode callback dedup, zero analytics writes to `sessionStorage`/`localStorage`).
2. Extend existing tests:
   - `apps/web-platform/test/server/github/customer-bindings.test.ts` (`getAllowedCustomerAccountSnapshot` baseline, Gate-A valid + degraded warnings, `uncommitted_doppler_keys` non-degrading).
   - `apps/web-platform/test/github-app-find-installation.test.ts` (paginated `Link: rel="next"` across 2+ pages, early-exit when all allowed accounts covered on page 1, cap truncation -> `installations_truncated`, cycle/non-`api.github.com`/wrong-pathname/3xx redirect -> `installations_fetch_failed`, `checkCustomerPreRedirectEligibility` matrix including non-`AppCredentialsMissingError` Sentry mirror).
   - `apps/web-platform/test/api-analytics-track.test.ts` (prop-free payload omits `props` key, allowlisted `connect.funnel.*` emits exact-key 2-field `log.warn` before `if (!siteId)`, dedicated `connectFunnelLogThrottle` caps warn log flood while returning `204`, non-funnel goals do not emit `connect_funnel` warn log).
   - `apps/web-platform/test/connect-repo-failed-state.test.tsx` (`CONNECT_NOT_ELIGIBLE_CODE` 2-step copy, omits "remove the app" and "GitHub Status Page", fires `onApply`, `onSkip`, and `onTerminalNav`, keeps `INSTALLATION_NOT_BOUND_CODE` unchanged).
3. Run verification in `apps/web-platform/`:
   - `npx next typegen && npm run typecheck`
   - `npm run lint`
   - Targeted Vitest suites (all new + modified + census/parity suites: `github-app-kind-isolation.test.ts`, `github-url.test.ts`, `customer-bindings.test.ts`, `customer-dpa-register-parity.test.ts`, `cron-plausible-goals.test.ts`, `api-analytics-track.test.ts`, `sanitize-props.test.ts`, `route-getuser-census.test.ts`, `button-primitive-sweep.test.ts`, `light-theme-tokenization.test.tsx`, `connect-repo-*.test.tsx`, `api/repo-eligibility.test.ts`, `github-app-find-installation.test.ts`, `detect-installation-fallback.test.ts`, `install-route*.test.ts`, `create-route-caller-check.test.ts`)
   - `npm run build` (validates Next.js 16 App Router route-file HTTP-only exports)
   - `bash plugins/soleur/test/c4-count-parity.test.sh`

## Files to Create

- `apps/web-platform/app/api/repo/eligibility/route.ts`
- `apps/web-platform/app/api/analytics/track/connect-funnel.ts`
- `apps/web-platform/test/api/repo-eligibility.test.ts`
- `apps/web-platform/test/connect-repo-funnel-and-eligibility.test.tsx`

## Files to Edit

- `apps/web-platform/server/github/customer-bindings.ts`
- `apps/web-platform/server/github-app.ts`
- `apps/web-platform/server/repo-connect-responses.ts`
- `apps/web-platform/lib/repo-connect-codes.ts`
- `apps/web-platform/app/api/analytics/track/route.ts`
- `apps/web-platform/server/inngest/functions/cron-plausible-goals.ts`
- `scripts/provision-plausible-goals.sh`
- `knowledge-base/marketing/analytics/plausible-goals.md`
- `apps/web-platform/components/connect-repo/failed-state.tsx`
- `apps/web-platform/app/(auth)/connect-repo/page.tsx`
- `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/implementation-brief.md`
- `apps/web-platform/test/github-app-kind-isolation.test.ts`
- `apps/web-platform/test/server/inngest/cron-plausible-goals.test.ts`
- `apps/web-platform/test/server/github/customer-bindings.test.ts`
- `apps/web-platform/test/github-app-find-installation.test.ts`
- `apps/web-platform/test/api-analytics-track.test.ts`
- `apps/web-platform/test/connect-repo-failed-state.test.tsx`

## Open Code-Review Overlap

None — queried open `code-review` GitHub issues (`gh issue list --label code-review --state open --limit 200`) across all 12 planned source/doc paths; 0 matches returned.

## Technical Considerations

- **Architecture & NFR impacts (`knowledge-base/engineering/architecture/nfr-register.md`):**
  - *NFR-001 (Logging):* Adds two PII-free structured pino `warn` (`level: 40`) events (`connect_funnel`, `connect_eligibility_check`) reaching Better Stack Logs via existing Vector `app_container_warn_filter`, with a dedicated `15/min` per-IP throttle on `connect_funnel` warn logs to protect Better Stack's `25k/day` quota.
  - *Security & App Isolation (`ADR-350`):* `POST /api/repo/eligibility` is customer-only (`"customer"` kind, pinned in `CALL_NAMES` + `CUSTOMER_FILES`), origin-checked, session-authenticated (`verifiedUserId`), per-user rate-limited (`5/min`), and zero-DB-write. Returns strictly `{ eligible: true }` or `{ eligible: false, code: "connect_not_eligible" }` (zero operational-state oracle). Paginated `Link: rel="next"` URLs enforce `pathname === "/app/installations"`, `redirect: "manual"`, `seenUrls` cycle protection, and `githubEgressUrl` host pinning, capping at 10 pages with early-exit once all allowed account IDs are covered.
  - *Performance:* `PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS = 5_000` server-side + `AbortSignal.timeout(6_000)` client-side prevent 20s button freezes on slow GitHub responses; early-exit pagination keeps healthy traffic to 1 GitHub page; personal matches resolve before org token mints and org probes run concurrently.
  - *Next.js 16 App Router specifics (`soleur:nextjs-react`):* `POST /api/repo/eligibility` is a dynamic Route Handler (no caching); zero new `"use client"` or `"use server"` boundaries; no `server/**` value imports enter client bundles (`.dependency-cruiser.cjs` green); sibling `connect-funnel.ts` keeps `track/route.ts` HTTP-only (`cq-nextjs-route-files-http-only-exports`).
- **Privacy & Legal invariants (CLO + Phase 2.7 `gdpr-gate`):**
  - Zero new DB tables/columns/migrations, zero `DOGFOOD_ACCOUNT_IDS` widening, zero `ops` App fallback, zero new OAuth scopes, zero edits to `docs/legal/*`, `knowledge-base/legal/*`, or `P-4`.
  - `ALLOWED_PROP_KEYS` in `app/api/analytics/track/sanitize.ts` remains `Set(["path"])` only; connect-funnel emits prop-free goals; zero analytics state in `sessionStorage`, `localStorage`, or cookies (ePrivacy Art. 5(3)).
  - Server pino `connect_funnel` (`{ event, stage }`) and `connect_eligibility_check` (`{ event, outcome, reason }`) carry zero `userId`, `userIdHash`, `workspaceId`, IP, `githubLogin`, `accountId`, `installationId`, or `repoUrl` (asserted via exact `Object.keys` unit tests).
  - All test fixtures, commits, and PR copy use strictly synthesized placeholders (`cq-test-fixtures-synthesized-only`, `hr-third-party-content-grep-on-undertaking`).
- **Alternative Approaches Considered:**
  - *Extending `POST /api/repo/detect-installation` instead of `POST /api/repo/eligibility`:* Rejected (`T1`) because `detect-installation` mutates solo workspaces and runs on passive mount plus `use-reconnect` / Settings.
  - *Single Plausible event with custom `stage` prop in `sanitize.ts`:* Rejected (`T2`) because custom props trigger HTTP `402` on Plausible Growth and widen the security-reviewed prop allowlist.
  - *Pino `log.info` (`level: 30`) or editing `vector.toml`:* Rejected (`T2b`) because Vector drops `level_int < 40` and editing `vector.toml` would trigger host Vector reloads in an app-layer PR.
  - *Reusing post-install `INSTALLATION_NOT_BOUND_CODE` copy verbatim pre-redirect:* Rejected (`T3`, CPO) because telling a user who never visited GitHub to "keep the app installed" or "remove the app" is factually inaccurate.

## User-Brand Impact

- **If this lands broken, the user experiences:** An eligible Segment B design partner or dogfood founder is falsely blocked on `/connect-repo` with `"Repo connection isn't available for your account yet"` before reaching GitHub installation (false refusal), or an ineligible user is still sent through a wasted GitHub App installation before refusal, or a stuck disabled button / silent funnel blind spot persists across onboarding cohorts.
- **If this leaks, the user's data / workflow is exposed via:** Returning allowlist IDs, partner slugs, internal `indeterminate` operational state, raw GitHub logins, or installation IDs from `POST /api/repo/eligibility` or emitting PII / user IDs / repo names into Plausible (`POST /api/analytics/track`) or Better Stack structured logs (`connect_funnel` / `connect_eligibility_check`) would expose user identity or private binding metadata publicly or to third-party analytics.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Because `apps/web-platform/server/github/customer-bindings.ts` already enforces customer binding fail-closed at every backend token-mint, install, setup, webhook, and session chokepoint, a pre-redirect UX gate or funnel telemetry defect causes onboarding friction or cohort measurement loss rather than a single-user security/data-isolation breach (CPO advisory, 2026-12-22).

## Observability

```yaml
liveness_signal:
  what: "Better Stack structured pino warn markers (`event: connect_funnel` from POST /api/analytics/track and `event: connect_eligibility_check` from POST /api/repo/eligibility) shipped via Layer 2 (pino) + Layer 3 (vector `app_container_warn_filter`) + Plausible conversion goals (`connect.funnel.apply`, `connect.funnel.install`, `connect.funnel.refusal`, `connect.funnel.abandonment`) provisioned monthly by `cron-plausible-goals`"
  cadence: "per-event (browser funnel transition / pre-redirect eligibility check, warn-throttled at 15/min/IP on /api/analytics/track) and monthly goal upsert (`0 7 1 * *` via Inngest `cron-plausible-goals`)"
  alert_target: "Better Stack Logs (`scripts/betterstack-query.sh --since 24h --grep connect_funnel` / `--grep connect_eligibility_check`), Sentry web-platform project (eu.sentry.io), and Plausible Analytics dashboard"
  configured_in: "apps/web-platform/app/api/analytics/track/route.ts, apps/web-platform/app/api/analytics/track/connect-funnel.ts, apps/web-platform/app/api/repo/eligibility/route.ts, apps/web-platform/server/inngest/functions/cron-plausible-goals.ts"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (`reportSilentFallback` from `@/server/observability`)"
  fail_loud: "Missing or malformed customer App credentials (`op: app-credentials-missing` / `op: app-credentials-invalid`), Gate-A config corruption (`op: customer-bindings-config`), `is_workspace_owner` RPC errors (`feature: repo-eligibility`, `op: is-workspace-owner`), and degraded GoTrue/DB identity reads (`feature: repo-eligibility`, `op: read-github-username` / `read-github-identity`) mirror to Sentry while `POST /api/repo/eligibility` fails open (`200 { eligible: true }`) with structured Better Stack warn `event: connect_eligibility_check` (`outcome: indeterminate`, `reason: <enum>`); Plausible 402/network faults log sanitized warnings via `analytics-track` while Better Stack still records `event: connect_funnel`"

failure_modes:
  - mode: "GitHub API outage, 5s timeout, 3xx redirect, cycle, or paginated /app/installations truncation (>10 pages) during pre-redirect eligibility check"
    detection: "Layer 2 (`pino` warn level 40 `event: connect_eligibility_check`, `outcome: indeterminate`, `reason: installations_fetch_failed | installations_truncated | membership_probe_failed`) shipped by Layer 3 (`vector` `app_container_warn_filter` -> Better Stack Logs)"
    alert_route: "Better Stack Logs queryable without SSH via `scripts/betterstack-query.sh --grep connect_eligibility_check` (UX fails open to redirect; `POST /api/repo/install` stays fail-closed)"
  - mode: "Customer GitHub App credentials missing/malformed or Gate-A binding env malformed during pre-redirect eligibility check"
    detection: "Layer 2 (`pino` / `reportSilentFallback` -> Sentry `op: app-credentials-missing`, `op: app-credentials-invalid`, `op: customer-bindings-config`) + Layer 3 (`vector` `app_container_warn_filter` -> Better Stack Logs `event: connect_eligibility_check`, `outcome: indeterminate`, `reason: credentials_unavailable | config_degraded`)"
    alert_route: "Sentry web-platform error alerts + Better Stack Logs"
  - mode: "Degraded Supabase GoTrue / users read or `is_workspace_owner` / `resolveActiveWorkspace` DB fault during `POST /api/repo/eligibility`"
    detection: "Layer 2 (`pino` / `reportSilentFallback` -> Sentry `feature: repo-eligibility`, `op: read-github-username | read-github-identity | is-workspace-owner`, and `feature: workspace-resolver`) + Layer 3 (`vector` `app_container_warn_filter` -> Better Stack Logs `event: connect_eligibility_check`, `outcome: indeterminate`, `reason: identity_degraded | workspace_check_failed`)"
    alert_route: "Sentry web-platform error alerts + Better Stack Logs"
  - mode: "Plausible HTTP 402 or unreachable upstream when forwarding connect-funnel goals"
    detection: "Layer 2 (`pino` warn in `analytics-track` for 402 / forward failure + unconditional `event: connect_funnel` warn before Plausible forward) shipped by Layer 3 (`vector` -> Better Stack Logs) + Layer 1 (Inngest `sentry-correlation` + `Sentry monitor` `scheduled-plausible-goals`)"
    alert_route: "Better Stack Logs (`scripts/betterstack-query.sh --grep connect_funnel`) + Sentry monitor `scheduled-plausible-goals`"

logs:
  where: "Better Stack Logs via Layer 3 Vector `app_container_warn_filter` (`level_int >= 40` in `apps/web-platform/infra/vector.toml`); local Docker container journald (`soleur-web-platform`) as transient transport"
  retention: "Better Stack configured retention (30 days); host journald capacity-capped (`SystemMaxUse=1G`)"

discoverability_test:
  command: grep -rn -e 'connect_funnel' -e 'connect_eligibility_check' -e 'connect.funnel.apply' apps/web-platform/app/api/analytics/track/route.ts apps/web-platform/app/api/repo/eligibility/route.ts apps/web-platform/server/inngest/functions/cron-plausible-goals.ts
  expected_output: "connect_funnel"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | `[issue #14425]` "The funnel currently lacks a measured view of apply, install, refusal, and abandonment" | Phase 2 + Phase 3 (`connect-funnel.ts`, `track/route.ts`, `cron-plausible-goals.ts`, `provision-plausible-goals.sh`, `connect-repo/page.tsx`) | mapped |
| 2 | `[issue #14425]` "an ineligible user can be sent through GitHub installation before eligibility is known." | Phase 1 + Phase 3 (`POST /api/repo/eligibility`, `checkCustomerPreRedirectEligibility`, `connect-repo/page.tsx` click/resume guard) | mapped |
| 3 | `[issue #14425]` "Add a privacy-conscious funnel event" | Phase 2 (`connect.funnel.{apply,install,refusal,abandonment}` prop-free Plausible goals + 2-key zero-PII Better Stack warn log, zero `sessionStorage` analytics) | mapped |
| 4 | `[issue #14425]` "and a pre-redirect eligibility check using the existing binding predicate." | Phase 1 (`getAllowedCustomerAccountSnapshot` in `customer-bindings.ts`, `checkCustomerPreRedirectEligibility`, `POST /api/repo/eligibility`) | mapped |
| 5 | `[issue #14425]` "Preserve neutral copy and never use the ops App as a fallback." | Phase 1 + Phase 3 (`CONNECT_NOT_ELIGIBLE_CODE` neutral 2-step Frame A copy; `"customer"` kind pinned in `CALL_NAMES` + `CUSTOMER_FILES`, zero `"ops"` fallback) | mapped |
| 6 | `[brief]` "Keep public PRs, issues, and committed files neutral: never write historical binding counts, private binding identifiers, or non-public repo names into public text." | Phase 4 tests + Technical Considerations (`cq-test-fixtures-synthesized-only`, neutral copy, synthesized numeric IDs only) | mapped |
| 7 | `[brief]` "Do not widen DOGFOOD_ACCOUNT_IDS." | Phase 1 (`DOGFOOD_ACCOUNT_IDS = [145963795]` unchanged, pinned by `customer-bindings.test.ts`) | mapped |
| 8 | `[brief]` "Keep docs/legal/*, knowledge-base/legal/*, P-4 untouched unless strictly required (check GDPR gate as required by plan Phase 2.7)." | Domain Review CLO + GDPR Gate Phase 2.7 (0 Critical, confirmed all legal files & `P-4` untouched) | mapped |
| 9 | `[brief]` "Do not implement cut G1 rebind." | Cut List + Phase 1/3 (`useReconnect` and G1 rebind untouched) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/github/customer-bindings.ts` (`getAllowedCustomerAccountSnapshot`) | asks 2, 4, 7 ("a pre-redirect eligibility check using the existing binding predicate", "Do not widen DOGFOOD_ACCOUNT_IDS") | asked |
| `apps/web-platform/server/github-app.ts` (`listAppInstallations` pagination + `checkCustomerPreRedirectEligibility`) | asks 2, 4, 5 ("a pre-redirect eligibility check using the existing binding predicate", "never use the ops App as a fallback") | asked |
| `apps/web-platform/app/api/repo/eligibility/route.ts` | asks 2, 4, 5 ("an ineligible user can be sent through GitHub installation before eligibility is known", "pre-redirect eligibility check") | asked |
| `apps/web-platform/server/repo-connect-responses.ts` (`"eligibility"` in `RepoConnectRoute`, `PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS`) | — | inferred — justification: `githubIdentityRequired` requires a valid `RepoConnectRoute` member and `INDETERMINATE_REPORT` is exhaustive over `RepoConnectRoute` |
| `apps/web-platform/lib/repo-connect-codes.ts` (`CONNECT_NOT_ELIGIBLE_CODE`) | asks 2, 5 ("Preserve neutral copy", pre-redirect refusal before install) | asked |
| `apps/web-platform/components/connect-repo/failed-state.tsx` (`ERROR_COPY[CONNECT_NOT_ELIGIBLE_CODE]`, `onApply`, `onTerminalNav`) | asks 1, 2, 3, 5 ("measured view of apply, install, refusal, and abandonment", "Preserve neutral copy") | asked |
| `apps/web-platform/app/(auth)/connect-repo/page.tsx` (pre-redirect guard + 4-stage funnel tracking + `pagehide`/`pageshow` + StrictMode callback guard) | asks 1, 2, 3, 4 ("measured view of apply, install, refusal, and abandonment", "pre-redirect eligibility check") | asked |
| `apps/web-platform/app/api/analytics/track/connect-funnel.ts` & `route.ts` (prop-free omit + throttled `connect_funnel` warn log) | asks 1, 3 ("Add a privacy-conscious funnel event", "measured view of apply, install, refusal, and abandonment") | asked |
| `apps/web-platform/server/inngest/functions/cron-plausible-goals.ts`, `scripts/provision-plausible-goals.sh`, `knowledge-base/marketing/analytics/plausible-goals.md` | asks 1, 3 ("Add a privacy-conscious funnel event") | inferred — justification: Plausible goals parity is CI-enforced (`test/server/inngest/cron-plausible-goals.test.ts`); registering new goals in `CANONICAL_GOALS` + provisioning script prevents dashboard drift |
| `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/implementation-brief.md` | ask 5 ("Preserve neutral copy") | inferred — justification: keeps the committed Frame A implementation brief aligned with the 2-step pre-redirect copy variant |
| `apps/web-platform/test/github-app-kind-isolation.test.ts` & new/updated Vitest suites | asks 1–9 | inferred — justification: `github-app-kind-isolation.test.ts` pins `CALL_NAMES` + `CUSTOMER_FILES` in CI; unit/integration suites enforce TDD (`cq-write-failing-tests-before`) and zero-PII/neutrality contracts |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 21 (4 created, 17 edited) | Estimated changed lines: ~680
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC-1 (Pre-redirect eligibility predicate — `server/github/customer-bindings.ts:getAllowedCustomerAccountSnapshot`, `server/github-app.ts:checkCustomerPreRedirectEligibility`, `app/api/repo/eligibility/route.ts`):** `POST /api/repo/eligibility` enforces CSRF (`validateOrigin`), auth (`verifiedUserId` -> 401), per-user rate limit (`repoBindRateLimited("eligibility", userId)` -> 429), and cookie-scoped workspace ownership (`is_workspace_owner` -> 403 without `connect_not_eligible` for non-owners). It returns `200 { eligible: false, code: "connect_not_eligible" }` **only** when the caller has a verified `githubLogin`, zero config/GitHub/pagination/probe checks degraded, every account in `DOGFOOD_ACCOUNT_IDS ∪ activeGateA.byAccountId` already has an active non-suspended bound customer App installation, and the caller matches none of them.
- [ ] **AC-2 (Zero false-blocks & zero oracle on first-time Gate-A partners, email-only users, and outages — `server/github-app.ts:checkCustomerPreRedirectEligibility`, `app/api/repo/eligibility/route.ts`):** When any allowed account has no active non-suspended customer App installation yet, or when pagination is truncated (>10 pages), or when GitHub/GoTrue/DB/`is_workspace_owner`/Gate-A config/customer credentials degrade (with `is_workspace_owner` and non-`AppCredentialsMissingError` throws mirrored via `reportSilentFallback`), `POST /api/repo/eligibility` returns fail-open `200 { eligible: true }` (omitting `indeterminate` from HTTP JSON, never returning `connect_not_eligible`, never falling back to `"ops"`). When the caller has no GitHub login (`{ ok: true, login: null }`), it returns `403 { code: "github_identity_required" }`.
- [ ] **AC-3 (Pre-redirect click/resume gating — `app/(auth)/connect-repo/page.tsx`):** `POST /api/repo/eligibility` (with `AbortSignal.timeout(6_000)`) runs on `handleConnectExisting` (inside outer `loadingRef` guard), `handleCreateSubmit`, and `handleResume` (with `eligibilityInFlightRef` + `eligibilityPending` feedback and non-throwing `try/finally`) BEFORE transitioning to `github_redirect` or calling `hardNav.run(...)` / `hardNav.latch()`, and NEVER runs on passive initial mount. Ineligible users are stopped before any navigation to `https://github.com/apps/soleur-customer/installations/new`. Non-owner `403` renders static non-refusal copy without emitting `connect.funnel.refusal`.
- [ ] **AC-4 (Truthful neutral pre-redirect Frame A copy — `lib/repo-connect-codes.ts:CONNECT_NOT_ELIGIBLE_CODE`, `components/connect-repo/failed-state.tsx`):** Pre-redirect refusal reuses committed Frame A layout (`connect-repo-installation-not-bound.pen`) with neutral copy, `"Apply as a Beta Tester"` (`https://soleur.ai/pricing/#apply`), and `"Continue to dashboard"`, hides `"GitHub Status Page"`, `"Resume on GitHub"`, and `"Try Again"`, and omits `"keep the app installed"` and `"remove the app"`. Post-install `INSTALLATION_NOT_BOUND_CODE` retains its existing 3-step copy unchanged.
- [ ] **AC-5 (Privacy-conscious 4-stage connect-funnel event — `app/api/analytics/track/{connect-funnel,route}.ts`, `cron-plausible-goals.ts`, `scripts/provision-plausible-goals.sh`):** All 4 prop-free Plausible goals (`connect.funnel.apply`, `connect.funnel.install`, `connect.funnel.refusal`, `connect.funnel.abandonment`) are registered across `CANONICAL_GOALS` (18 goals), `scripts/provision-plausible-goals.sh`, and `plausible-goals.md`. `POST /api/analytics/track` omits `props` when empty (preventing Plausible Growth 402), keeps `ALLOWED_PROP_KEYS = Set(["path"])`, and emits throttled (`15/min/IP`) `log.warn({ event: "connect_funnel", stage })` before `if (!siteId)` with strictly 2 keys (zero PII/user/IP/repo/installation data). `POST /api/repo/eligibility` emits `log.warn({ event: "connect_eligibility_check", outcome, reason })` with strictly 3 keys (zero PII).
- [ ] **AC-6 (Exact client funnel dedup & suppression — `app/(auth)/connect-repo/page.tsx`, `components/connect-repo/failed-state.tsx`):** Strictly in-memory React refs (`emittedFunnelStagesRef: Set<ConnectFunnelStage>`, `suppressAbandonmentRef`, `installCallbackAttemptedRef` — zero `sessionStorage`/`localStorage`/cookies for analytics) guarantee each of `apply`, `install`, `refusal`, and `abandonment` fires at most once per visit; `refusal` is terminal (clicking `"Continue to dashboard"` or closing tab after refusal never emits `abandonment`, while `"Apply as a Beta Tester"` still emits `apply`); intentional forward redirects (`Continue to GitHub`, `Resume on GitHub`, `Update Access on GitHub`, `Continue with GitHub`, `ready`, `setting_up`, `switch`, `reinstall`, `status === "ready"` redirect) never emit `abandonment`; `pageshow` (`event.persisted`) resets suppression on bfcache restore; `installCallbackAttemptedRef` prevents React StrictMode double `POST /api/repo/install`.
- [ ] **AC-7 (Constraints & invariants — censuses & legal boundary):** `DOGFOOD_ACCOUNT_IDS` remains `[145963795]`; zero `ops` App fallback (`test/github-app-kind-isolation.test.ts` with `CALL_NAMES` + `CUSTOMER_FILES` updated, and `test/github-url.test.ts` green); zero edits to `docs/legal/*`, `knowledge-base/legal/*`, or `P-4`; zero G1 rebind code; zero non-neutral / private third-party identifiers in code, fixtures, or commit/PR text; `npx next typegen && npm run typecheck`, `npm run lint`, targeted Vitest suites, `npm run build`, and `c4-count-parity.test.sh` all pass.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering (CTO Technical Rulings)

**Status:** reviewed
**Assessment:** Binding rulings **T1–T5 + T2b** issued on 2026-12-22 (persisted in `knowledge-base/project/specs/feat-one-shot-14425-connect-funnel-eligibility/decision-challenges.md`):
- **T1:** Dedicated read-only `POST /api/repo/eligibility` (origin-checked, `verifiedUserId`, `repoBindRateLimited`, zero DB writes) backed by `getAllowedCustomerAccountSnapshot()` in `customer-bindings.ts` and bounded paginated `listAppInstallations("customer", ...)` (max 10 pages via `githubFetch` with early-exit `stopWhen`) + `checkCustomerPreRedirectEligibility` in `github-app.ts`; fail-open on uninstalled allowed accounts or any degraded lookup while `POST /api/repo/install` stays fail-closed; route `githubLogin === null` to `403 github_identity_required`; zero `ops` fallback.
- **T2 & T2b:** 4 distinct prop-free Plausible goals (`connect.funnel.{apply,install,refusal,abandonment}`) via `POST /api/analytics/track` (omitting empty `props` to prevent Plausible Growth 402, keeping `ALLOWED_PROP_KEYS = Set(["path"])` untouched) + PII-free pino `log.warn` (`level: 40`) `{ event: "connect_funnel", stage }` (per-IP throttled at `15/min`, emitted before `if (!siteId)`) and `{ event: "connect_eligibility_check", outcome, reason }` in `POST /api/repo/eligibility` passing `vector.toml` `app_container_warn_filter` (`level_int >= 40`) to Better Stack Logs without SSH, without `vector.toml` edits, and without Sentry exception noise.
- **T3:** Add copy-only `CONNECT_NOT_ELIGIBLE_CODE = "connect_not_eligible"` reusing Frame A layout with 2 truthful pre-redirect steps (omitting "keep the app installed" / "remove the app"), hiding `"GitHub Status Page"` for both account-ineligibility codes.
- **T4:** Strictly in-memory ref-based per-stage single-emit (`emittedFunnelStagesRef: Set<ConnectFunnelStage>`) + `suppressAbandonmentRef` + `pagehide`/`pageshow` listeners; `refusal` is terminal (never double-counted as `abandonment`, while still allowing `apply`); run eligibility strictly before `hardNav.latch()`.
- **T5:** Run pre-redirect eligibility on user connect/resume actions only — never on passive initial mount.

### Legal (CLO + Phase 2.7 `soleur:gdpr-gate`)

**Status:** reviewed
**Assessment:**
- **GDPR Gate (Phase 2.7):** **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.** **0 Critical (`GDPR-Art-9`) findings**; all 5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Chapter-V`, `GDPR-Art-9`) **PASS**. 1 pre-existing inherited `Important` note (`LC-03`: Plausible `app.soleur.ai` disclosure scope + `PENDING` EU-region confirmation — pre-existing across 3 live `/api/analytics/track` callers, tracked as separate legal-hygiene follow-up, non-blocking for `#14425`). 4 `Suggestion` implementation guardrails enforced in plan: keep `ALLOWED_PROP_KEYS = ["path"]`; zero cookies/`localStorage`/`sessionStorage` for analytics (ePrivacy Art. 5(3)); exact-key zero-PII server warn logs; minimal non-disclosing eligibility verdict with synthesized fixtures.
- **CLO Advisory:** Confirmed `docs/legal/*`, Eleventy legal mirrors, `LEGAL_DOC_SHAS`, `TC_VERSION`, `knowledge-base/legal/*`, and `P-4` (`article-30-2-register.md`) remain **completely untouched** in `#14425`. Zero new sub-processors, zero new DB tables, zero new Chapter V transfers, zero Art. 35 DPIA trigger.

### Product/UX Gate

**Tier:** advisory (copy-only reuse of committed Frame A `.pen` wireframe — no new page, component, modal, dialog, banner, or layout structure)
**Decision:** reviewed (CPO + SpecFlow Analyzer ran in full; CMO/copywriter confirmed not warranted by CPO because pre-redirect copy is a factual subtraction from already-approved Frame A copy)
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer
**Skipped specialists:** none
**Pencil available:** N/A (reuses committed wireframe `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/connect-repo-installation-not-bound.pen` Frame A; pure copy-only step subtraction with zero structural/layout change)

#### Findings

- **CPO:** Recommended `brand_survival_threshold: aggregate pattern`, approved reusing committed Frame A layout with 2-step pre-redirect copy (omitting "keep the app installed" / "remove the app"), verified neutral Beta Tester copy against `brand-guide.md`, flagged org-bound Gate-A partner first-install and email-only `github_resolve` edge cases (both resolved in T1), and confirmed CMO/copywriter review is not required.
- **SpecFlow Analyzer:** Mapped all 10 `/connect-repo` states and 8 user permutations; surfaced and resolved: (1) React 19 StrictMode callback `useEffect` double-fire (`installCallbackAttemptedRef`), (2) `pageshow` (`event.persisted`) bfcache reset of `suppressAbandonmentRef`, (3) non-owner team workspace `is_workspace_owner` 403 isolation from Beta refusal, (4) `soleur_return_to` persistence across `github_resolve`, `handleUpdateAccess`, and `handleResume`, (5) `setting_up` / `ready` / `switch` / `reinstall` / mixed-install `REPO_ACCESS_DENIED_CODE` funnel suppression boundaries.

## Test Scenarios

### Unit Tests

- **T-U1 (`unit` — `test/server/github/customer-bindings.test.ts`):** Given default empty `gate-a-binding-records.json` and unset `CUSTOMER_GITHUB_APP_BINDINGS`, when `getAllowedCustomerAccountSnapshot()` is called, then `accountIds` equals `Set([145963795])` and `configDegraded` is `false`. Given valid Gate-A records + Doppler JSON with extra uncommitted keys (`uncommitted_doppler_keys` only), `configDegraded` remains `false`; given malformed JSON / missing env with committed records / collision, `configDegraded` is `true` while `DOGFOOD_ACCOUNT_IDS` remains intact.
- **T-U2 (`unit` — `test/github-app-find-installation.test.ts`):** Given `GET /app/installations?per_page=100` returning page 1 with `Link: <https://api.github.com/app/installations?per_page=100&page=2>; rel="next"` and page 2 containing the bound org installation, when `checkCustomerPreRedirectEligibility("customer", "member-login")` runs, then it follows page 2, probes org membership, and returns `{ status: "eligible" }`. Given all allowed accounts already covered on page 1 even with a `rel="next"` header, pagination stops early on page 1 (`fetch` called once for `/app/installations`). Given a non-`api.github.com` `Link` header, wrong pathname (`/users/foo`), 3xx redirect, cycle, or >10 pages (`truncated: true`), it returns `{ status: "indeterminate", reason: "installations_fetch_failed" | "installations_truncated" }`. Given headerless plain mock responses (existing suite fixtures), `listAppInstallations` succeeds cleanly without throwing.
- **T-U3 (`unit` — `test/github-app-find-installation.test.ts`):** Given all allowed account IDs covered by active non-suspended bound customer installations and `probeOrgMembership` returning `"not-member"` for `"stranger-login"`, when `checkCustomerPreRedirectEligibility("customer", "stranger-login")` runs, then it returns `{ status: "not_eligible" }`. Given one allowed Gate-A account ID with NO active installation (or a suspended installation), it returns `{ status: "indeterminate", reason: "uninstalled_allowed_account" }`. Given missing customer credentials (`AppCredentialsMissingError`) or malformed PEM (non-`AppCredentialsMissingError`, mirrored via `reportSilentFallback` with plain object), it returns `{ status: "indeterminate", reason: "credentials_unavailable" }` without ever reading `GITHUB_APP_ID` / `"ops"`.
- **T-U4 (`unit` — `test/api-analytics-track.test.ts`):** Given `POST /api/analytics/track` with `{ goal: "connect.funnel.apply" }` (no `props`), when forwarded to Plausible, then the forwarded JSON payload omits the `props` key AND `log.warn` is called once with exact keys `["event", "stage"]` (`{ event: "connect_funnel", stage: "apply" }`) even when `PLAUSIBLE_SITE_ID` is unset. Given >15 rapid `connect.funnel.*` calls from one IP, the 16th returns `204` without emitting an extra `connect_funnel` `log.warn`. Given a non-funnel goal (`kb.chat.opened`), no `connect_funnel` warn log is emitted.
- **T-U5 (`unit` — `test/connect-repo-failed-state.test.tsx`):** Given `<FailedState errorCode={CONNECT_NOT_ELIGIBLE_CODE} onApply={onApply} onSkip={onSkip} onRetry={onRetry} onTerminalNav={onTerminalNav} />`, when rendered, then it shows Frame A's neutral headline, body, 2 pre-redirect steps, `"Apply as a Beta Tester"` (`https://soleur.ai/pricing/#apply`), and `"Continue to dashboard"`, omits `"keep the app installed"`, `"remove the app"`, `"GitHub Status Page"`, `"Resume on GitHub"`, and `"Try Again"`, and fires `onApply` / `onSkip` on click. Given `INSTALLATION_NOT_BOUND_CODE`, all 3 existing post-install steps (including `"remove the app"`) remain unchanged.

### Integration Tests

- **T-I1 (`integration` — `test/api/repo-eligibility.test.ts`):** Given `POST /api/repo/eligibility`:
  - Invalid Origin -> `403` CSRF; unauthenticated -> `401`; >5 req/min -> `429` with `Retry-After: 60`.
  - Non-owner team workspace member -> `403` without `connect_not_eligible`; `is_workspace_owner` RPC error -> Sentry mirror (`reportSilentFallback` with `workspaceIdHash`, zero raw `workspaceId`) + `200 { eligible: true }` (no `indeterminate` key leaked in HTTP JSON).
  - Email-only user (`{ ok: true, login: null }`) -> `403 { code: "github_identity_required" }`.
  - Degraded GoTrue/DB identity (`{ ok: false }`) -> `200 { eligible: true }` (no `indeterminate` key leaked) + `connect_eligibility_check` warn log with exact keys `["event", "outcome", "reason"]` (`outcome: "indeterminate", reason: "identity_degraded"`, zero PII/userId/userIdHash/workspaceId/login/installationId).
  - Deterministically ineligible caller -> `200 { eligible: false, code: "connect_not_eligible" }` + `connect_eligibility_check` warn log (`outcome: "not_eligible"`).
  - Uninstalled Gate-A partner or GitHub outage -> `200 { eligible: true }` + `connect_eligibility_check` warn log (`outcome: "indeterminate"`).
- **T-I2 (`integration` — `test/connect-repo-funnel-and-eligibility.test.tsx`):** Given `<ConnectRepoPage />`:
  - Passive mount does NOT call `/api/repo/eligibility` and keeps user on `choose`.
  - Clicking `"Connect Project"` when `/api/repo/eligibility` returns `{ eligible: false, code: "connect_not_eligible" }` renders 2-step pre-redirect Frame A, never navigates to `github.com/apps/soleur-customer/installations/new`, emits `connect.funnel.refusal` once, and leaves `hardNav` unlatched. Clicking `"Continue to dashboard"` or firing `pagehide` afterwards emits ZERO `connect.funnel.abandonment`; clicking `"Apply as a Beta Tester"` emits `connect.funnel.apply` once and suppresses `abandonment`.
  - Clicking `"Connect Project"` when `/api/repo/eligibility` returns `{ eligible: true }` (or `404`/`500`/timeout fail-open) enters `github_redirect`; clicking `"Continue to GitHub"` emits `connect.funnel.install` once, suppresses `abandonment` on `pagehide`, and calls `window.location.assign("https://github.com/apps/soleur-customer/installations/new")`.
  - Firing `pageshow` with `{ persisted: true }` (bfcache restore after backing out of GitHub) followed by `pagehide` emits `connect.funnel.abandonment` once.
  - Clicking `"Skip this step"` on `choose` emits `connect.funnel.abandonment` once and suppresses a duplicate emit on the subsequent `pagehide`.
  - Clicking `"Resume on GitHub"` on `InterruptedState` calls `/api/repo/eligibility` with `eligibilityPending` feedback before `hardNav.run(...)`: if refused, renders pre-redirect Frame A without redirecting and releases pending state; if eligible, emits `connect.funnel.install` and redirects.
  - Non-owner `403` from `/api/repo/eligibility` renders static non-refusal copy with ZERO `connect.funnel.refusal` and ZERO redirect.
  - Email-only user (`403 github_identity_required` from eligibility) transitions to `github_resolve`, persists `soleur_return_to`, and clicking `"Continue with GitHub"` suppresses `abandonment`.
  - Reaching `ready`, leaving during `setting_up`, or switching workspace (`workspace_switch_required`) emits ZERO `abandonment`; mixed-install `setup` refusal (`repos.length > 0`) emits ZERO `refusal`.
  - Zero calls to `sessionStorage.setItem` / `localStorage.setItem` with any funnel/analytics key across all transitions.
- **T-I3 (`integration` — census & parity suites):** `test/github-app-kind-isolation.test.ts`, `test/github-url.test.ts`, `test/server/inngest/cron-plausible-goals.test.ts`, `test/customer-dpa-register-parity.test.ts`, `test/server/route-getuser-census.test.ts`, `test/components/button-primitive-sweep.test.ts`, `test/light-theme-tokenization.test.tsx`, `test/create-route-caller-check.test.ts`, `test/install-route-handler.test.ts`, `test/connect-repo-page.test.tsx`, and `test/connect-repo-not-bound-state.test.tsx` all pass green.

### QA Verification Commands (for `soleur:qa`)

- **Typegen, Typecheck, Lint & Build:** `cd apps/web-platform && npx next typegen && npm run typecheck && npm run lint && npm run build`
- **Plausible Goal Parity & Censuses:** `cd apps/web-platform && ./node_modules/.bin/vitest run test/server/inngest/cron-plausible-goals.test.ts test/github-app-kind-isolation.test.ts test/github-url.test.ts test/server/github/customer-bindings.test.ts test/customer-dpa-register-parity.test.ts test/api-analytics-track.test.ts test/api/repo-eligibility.test.ts test/connect-repo-funnel-and-eligibility.test.tsx test/connect-repo-failed-state.test.tsx test/connect-repo-not-bound-state.test.tsx test/connect-repo-page.test.tsx test/github-app-find-installation.test.ts test/create-route-caller-check.test.ts test/install-route-handler.test.ts`
- **Post-deploy Better Stack verification (no SSH):** `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep connect_funnel` and `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep connect_eligibility_check`

## References

- Issue: `#14425` (`Ref #13980`)
- Prior PRs: `#14517` (Gate-A customer installation binding path), `#14532` (G10 not-eligible reconnect banner)
- Architecture Decision: `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`
- Committed Wireframe & Brief: `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/connect-repo-installation-not-bound.pen` and `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/implementation-brief.md`
- Decision Record: `knowledge-base/project/specs/feat-one-shot-14425-connect-funnel-eligibility/decision-challenges.md`
