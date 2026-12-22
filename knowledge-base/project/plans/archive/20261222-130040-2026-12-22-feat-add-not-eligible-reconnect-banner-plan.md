---
title: "feat: Add not-eligible reconnect banner"
type: feat
date: 2026-12-22
slug: feat-add-not-eligible-reconnect-banner
branch: feat-one-shot-14429-not-eligible-reconnect-banner
issue: 14429
closes: 14429
priority: p3-low
domain: product
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# feat: Add not-eligible reconnect banner

> Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-22
**Sections enhanced:** 6 (`Proposed Solution`, `Implementation Phases`, `Files to Edit`, `Technical Considerations`, `Acceptance Criteria`, `Test Scenarios`)
**Research agents used:** Verify-the-Negative + Precedent-Diff + Post-Edit Self-Audit, Security + Architecture + Observability + Frontend Deep-Dive, Test-Compatibility & Mock-Impact Sweep

### Key Improvements

1. **Zero-breakage `resolveActiveWorkspace` boundary:** Keep `resolveActiveWorkspace`'s public return shape `{ ok: true, workspaceId, resetFromClaim? }` unchanged via a private `resolveActiveWorkspaceWithRole` helper inside `server/workspace-resolver.ts`, propagating `isOwner: boolean` onto `ActiveWorkspaceKbAccess` (`resolveActiveWorkspaceKbRoot`) only — prevents breaking 4 strict `.toEqual` assertions in `test/server/resolve-active-workspace.test.ts` and 6 test mocks.
2. **Invalid installation-ID guard in `lib/repo-status.ts`:** Add `normalizePositiveSafeInstallId` so `0`, negative, `NaN`, non-integer, or `bigint > Number.MAX_SAFE_INTEGER` values emit `op: "repo-status-binding-error"` (`errorClass: "repo-status-invalid-id"`) instead of being misattributed to a transient GitHub `"unknown"` outage, and use constant debounce key `"repo-status"` with distinct `errorClass` values (`__resetMirrorDebounceForTests()` in unit tests).
3. **Solar Forge + Solar Radiance WCAG 2.2 AA contrast & undefined token fix:** Use Tailwind v4 light/dark amber pairs (`border-amber-300 bg-amber-50 text-amber-900 dark:border-amber-800 dark:bg-amber-950/50 dark:text-amber-400` and `bg-amber-100 text-amber-900 dark:bg-amber-900/50 dark:text-amber-400`), add `min-h-11 sm:min-h-0` (44px mobile touch target) on `Open Settings`, add `scroll-mt-6` on `<section id="project">`, fix undefined `text-soleur-text-warning` in `components/kb/kb-sync-status.tsx:117` (`text-amber-700 dark:text-amber-400`), and align `KbMobileLayout` browse DOM order (`KbMobilePageHeader` above banner) with committed wireframe `11-not-eligible-kb-banner-mobile.png`.
4. **Verified test-compatibility & exact code blueprints:** Documented the exact `test/api/kb-tree.test.ts:75` 1-arg → 2-arg `resolveInstallationId` spy update and default `"bound"` mock for `@/server/github/customer-bindings`, verified `probe-verb-gate.sh` exit 0 on `discoverability_test.command`, and added copy-paste-ready TypeScript/TSX reference implementations for `lib/repo-status.ts`, `components/repo/reconnect-notice.tsx`, and `server/workspace-sync.ts`.

### New Considerations Discovered

- **Accepted transient-outage residual on manual `POST /api/kb/sync`:** Because `InstallationNotBoundError` intentionally does not expose `"unbound"` vs `"unknown"` (and `customer-bindings.ts` / `installation-errors.ts` are untouched per AC7/AC8), a transient GitHub `"unknown"` outage during `POST /api/kb/sync` classifies as `"installation_not_bound"` in `kb_sync_history` while the G10 banner stays suppressed; the next `"Sync now"` after recovery writes `{ ok: true }` and clears the chip.
- **Confirmed `selfHealNonFastForward` reachability:** `mergeHeldCommits` converts git throws to `KbRemoteError`, while `selfHealNonFastForward` runs `gitWithInstallationAuth(["fetch", ...])` directly before `mergeHeldCommits`, so catching `isInstallationNotBoundError(healError)` handles unbound self-heals without touching `server/kb-sync-remote.ts`.

## Overview

Add the deferred G10 not-eligible variant of `ReconnectNotice` and a typed KB-sync `error_class` (`"installation_not_bound"`) so workspaces whose stored customer GitHub App installation is suspended, offboarded, or otherwise outside the committed binding set receive a clear, actionable in-product notice in Settings and Knowledge Base directing owners to **Settings → Disconnect → Connect**. The banner preserves `DisconnectRepoDialog` in Settings, leaves the fail-closed customer installation binding gate untouched, keeps local Knowledge Base reading and Command Palette search available, and does not implement the cut G1 rebind path.

All visual states are specified in the committed Pencil wireframe [not-eligible-reconnect-banner.pen](../../../../product/design/settings/not-eligible-reconnect-banner.pen) and its four 3× PNG exports under `knowledge-base/product/design/settings/screenshots/` (`08-` through `11-`).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Problem Statement / Motivation

Wave 3B PR 2 (`ADR-350` Amendment 2026-12-17) and `#14422` (PR `#14517`) established the fail-closed customer GitHub App binding gate (`assertCustomerInstallationBound` / `isCustomerInstallationBound` / `isAllowedCustomerInstallationAccount`) and cut G1 (automatic rebind through `useReconnect`) under CTO ruling S3 because flipping the legacy `#4712` `needsReconnect` boolean hides `DisconnectRepoDialog` in Settings.

Today, after an installation is suspended, uninstalled, or offboarded:

1. **Settings (`ProjectSetupCard`)** still renders a green `Connected` pill with no indication that syncing and sessions are paused until the owner triggers a failing session or sync.
2. **Knowledge Base (`KbLayout`, `KbDesktopLayout`, `KbMobileLayout`)** renders no banner explaining why KB updates are paused or where to fix it.
3. **Manual KB Sync (`POST /api/kb/sync` → `syncWorkspace`)** catches `InstallationNotBoundError` inside `server/workspace-sync.ts`, misclassifies it as generic `"sync_failed"`, logs `log.error` + calls `reportSilentFallback` (paging Sentry on an expected binding refusal), and displays generic `"Workspace out of sync"` in `KbSyncStatus`.
4. **Held local files (`heldFiles > 0`)**: `SettingsPage` calls `resolveCcGithubPushRoute`, which only checks `installationId != null` and returns `"available"`, instructing owners to cancel Disconnect and ask an agent to push — an action guaranteed to fail on an unbound installation.

## Proposed Solution

Implement the G10 not-eligible notice and typed KB-sync classification strictly per CTO rulings **T1–T5** (recorded in `knowledge-base/project/specs/feat-one-shot-14429-not-eligible-reconnect-banner/decision-challenges.md`), CPO advisory, SpecFlow UX analysis, CMO brand-voice guidance, and the committed wireframe `knowledge-base/product/design/settings/not-eligible-reconnect-banner.pen`:

1. **Orthogonal server-derived connection state (T1, T2):**
   - Keep `needsReconnect: boolean` strictly for `#4706`/`#4712` (missing installation ID, recoverable via `useReconnect`), preserving `CommandPalette` local doc search and existing `needsReconnect` behavior.
   - Add `resolveRepoConnectionState(repoStatus, installationId, userId, activeWorkspaceId?)` to `apps/web-platform/lib/repo-status.ts`, returning `{ needsReconnect: boolean; connectionNotEligible: boolean }` in a single resolution pass.
   - On read surfaces (`SettingsPage`, `GET /api/kb/tree`), ONLY `isCustomerInstallationBound(effectiveId) === "unbound"` sets `connectionNotEligible: true`. `"bound"`, transient `"unknown"` (GitHub 5xx/timeout), `AppCredentialsMissingError`, and unexpected throws all map to `connectionNotEligible: false` so transient GitHub blips never instruct healthy customers to Disconnect and delete local workspace / held files. Execution gates (`assertCustomerInstallationBound`, token mints, sessions, webhooks) remain 100% fail-closed on `"unbound"`, `"unknown"`, and credential errors.
   - Emit constant-key `mirrorWarnWithDebounce(null, ...)` on `"unknown"` (`op: "repo-status-binding-unknown"`, data-minimized with `{ state: "unknown" }`, omitting `installationId` per Phase 2.7 `gdpr-gate` suggestion) and unexpected throws (`op: "repo-status-binding-error"`, `{ errName }`), with zero duplicate Sentry call on `AppCredentialsMissingError` (already mirrored by `appCredentials("customer")`).

2. **Role-aware surfacing across Settings & KB (T3, SpecFlow P0 #2 & #3):**
   - **`GET /api/kb/tree` & `server/workspace-resolver.ts`**: Extract a private `resolveActiveWorkspaceWithRole` helper inside `server/workspace-resolver.ts` that selects `"user_id, role"` on the existing `workspace_members` query (`isOwner: true` on solo and `resetFromClaim` self-heal, `membership.data.role === "owner"` on team) while keeping `resolveActiveWorkspace`'s public `{ ok: true, workspaceId, resetFromClaim? }` return object unchanged (preserving 4 strict `.toEqual` tests in `test/server/resolve-active-workspace.test.ts` and 6 test mocks). Propagate `isOwner: boolean` onto `ActiveWorkspaceKbAccess` (`resolveActiveWorkspaceKbRoot`) — zero extra DB queries and zero new Sentry error branches. In `GET /api/kb/tree`, return additive `connectionNotEligible: boolean` alongside `{ tree, lastSync, needsReconnect }`, calling `resolveRepoConnectionState(access.repoStatus, null, user.id, access.activeWorkspaceId)` ONCE (eliminating the redundant pre-call to `resolveInstallationId`) for solo owners and team workspace owners (`access.isOwner === true`, keeping `lastSync: null` and `needsReconnect: false` on non-solo workspaces). Return `connectionNotEligible: false` for team non-owner members (preserving ADR-044 Q2 so members never hit a Disconnect dead-end).
   - **`SettingsPage` / `SettingsContent` / `ProjectSetupCard`**:
     - Resolve `{ needsReconnect, connectionNotEligible }` once via `resolveRepoConnectionState`.
     - When `connectionNotEligible === true`, pass `heldRoute = "unavailable"` directly to `SettingsContent` / `ProjectSetupCard` (skipping `resolveCcGithubPushRoute`) so `HeldFilesNotice` and `DisconnectRepoDialog` warn honestly about unpublished local files without instructing the user to ask an agent to push through an unbound installation.
     - Add `id="project"` to `<section id="project">` in `ProjectSetupCard` so the KB banner CTA scrolls directly to the Project card.
     - Replace the green `Connected` pill with an amber `Not enabled` pill when `connectionNotEligible && !needsReconnect` (both owner and non-owner views).
     - For **owners**: render `<ReconnectNotice variant="card" mode="not-eligible" />` inside the ready card **above** `HeldFilesNotice` and `<DisconnectRepoDialog>`, keeping repo name, last-synced date, held-files notice, and Disconnect fully visible and functional. (Note: when `workspaceIdentity === null` on a solo user, `isOwner` defaults to `true` and Disconnect IS rendered, so owner copy is intentionally used; `audience="unknown"` applies only in the `!isOwner` branch when `ownerCheck === "unknown"` fails closed to `isOwner: false`.)
     - For **non-owner members** (`audience === "member"`): render `<ReconnectNotice variant="card" mode="not-eligible" audience="member" ownerLabel={ownerLabel} />` with zero controls.
     - For **failed role checks** (`!isOwner` and `audience === "unknown"`): render `<ReconnectNotice variant="card" mode="not-eligible" audience="unknown" />` with zero controls.

3. **Not-eligible `ReconnectNotice` variant & mobile header parity (T5, wireframe `not-eligible-reconnect-banner.pen`):**
   - Widen `ReconnectNoticeProps` (`apps/web-platform/components/repo/reconnect-notice.tsx`) to a strict discriminated union on `mode?: "missing-installation" | "not-eligible"` (keeping `variant: "card" | "banner"` strictly for layout; `audience?: never; ownerLabel?: never` on `"missing-installation"` and `onReconnected?: never` on `"not-eligible"`, importing `type { HeldNoticeAudience }` and `HELD_OWNER_LABEL_FALLBACK` from `@/lib/kb-sync-held-copy`). Accept `props: ReconnectNoticeProps` without pre-destructuring so TS narrowing and `react-hooks/rules-of-hooks` hold cleanly.
   - Split internally into `MissingInstallationNotice` (calls `useReconnect`) and `NotEligibleNotice` (zero reconnect hooks, zero native `<button>` elements — keeping `NATIVE_BUTTON_BASELINE=52` strictly intact; exhaustive `switch` with `const _exhaustive: never` on `HeldNoticeAudience`).
   - **`variant="banner"` (`mode="not-eligible"`):** Neutral copy matching `INSTALLATION_NOT_BOUND_SESSION_MESSAGE` (`"This project's GitHub connection isn't enabled for Soleur. Open Settings, choose Disconnect, then connect the repository again."`) + `<NavLink href="/dashboard/settings#project">Open Settings</NavLink>`.
   - **`variant="card"` (`mode="not-eligible"`):** Zero inline button/link (Disconnect is directly below in Settings). Copy adapts cleanly by `audience` (`owner` / `member` / `unknown`).
   - **`KbMobilePageHeader` (`apps/web-platform/components/kb/kb-mobile-page-header.tsx`):** Add optional `notEligible?: boolean` prop rendering the amber `Not enabled` pill in the mobile header when `connectionNotEligible && !needsReconnect`, matching wireframe frame `h2oFw`.
   - In `KbLayout` (`fullWidth`), `KbDesktopLayout`, and `KbMobileLayout`: `needsReconnect` takes precedence over `connectionNotEligible` so at most one banner renders; in `KbLayout` (`fullWidth`), gate `connectionNotEligible` on `!loading && !error` so a warm SWR cache never flashes the banner over `NoProjectState` (404) or `WorkspaceNotReady` (503).

4. **Typed KB-sync `error_class: "installation_not_bound"` & Sentry deduplication (T4):**
   - Export `ERROR_CLASS_INSTALLATION_NOT_BOUND = "installation_not_bound" as const` from `apps/web-platform/server/session-sync.ts` (alongside the other 3 `ERROR_CLASS_*` constants, widening `KbSyncErrorClass`), and declare the 1-line typed local constant `const ERROR_CLASS_INSTALLATION_NOT_BOUND: KbSyncErrorClass = "installation_not_bound";` in push-free `apps/web-platform/server/workspace-sync.ts` (matching lines 35–36 verbatim, keeping `import type { KbSyncErrorClass }` and `PUSH_FREE_MODULES` intact).
   - In `workspace-sync.ts`, classify `isInstallationNotBoundError(err)` at the top of `classifyGitSyncError(err)` (returning `ERROR_CLASS_INSTALLATION_NOT_BOUND`), handle `errorClass === ERROR_CLASS_INSTALLATION_NOT_BOUND` in `syncLockedInner` and `isInstallationNotBoundError(healError)` in `selfHealNonFastForward` by logging at `log.info` only (no `log.error`, no duplicate `reportSilentFallback`) and returning `{ ok: false, error, errorClass: ERROR_CLASS_INSTALLATION_NOT_BOUND }`.
   - Keep `POST /api/kb/sync` returning HTTP 200 `{ ok: false, at, error_class: syncResult.errorClass }` so `KbSyncStatus` still calls `onSynced` (`refreshTree`), immediately updating both the chip (`"Connection not enabled"`) and the G10 KB banner.
   - Update `KbSyncStatus.discriminate()` (`apps/web-platform/components/kb/kb-sync-status.tsx`) to map `ok === false && error_class === "installation_not_bound"` to `{ variant: "desync", label: "Connection not enabled" }`.
   - Guard all sibling `syncWorkspace` caller Sentry captures (`app/api/kb/file/[...path]/route.ts` DELETE & PATCH, `server/c4-writer.ts` save & rerender `resync`, `server/inngest/functions/workspace-reconcile-on-push.ts`, `server/inngest/functions/cron-workspace-sync-health.ts`) so expected binding refusals never double-page Sentry (dropping dead re-exports and dead non-capturing breadcrumbs). (Verified all 8 `syncWorkspace(` production call sites across 6 files in `apps/web-platform`; `app/api/kb/upload/route.ts` does not call `Sentry.captureException` on `syncWorkspace` failure.)

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified live:** `#14429` (`Add not-eligible reconnect banner`, OPEN, `priority/p3-low`, `type/feature`, `domain/product`) and `#13980` (`feat: Segment B ICP & MVP company-wide realignment (Waves 1-4)`, OPEN).
- **Collision pre-check (`collision-precheck.sh 14429`):** Returned only this branch's auto-created draft PR `#14532` (`feat-one-shot-14429-not-eligible-reconnect-banner`) and unrelated `test-all.sh` runs in other worktrees. No competing work on `#14429`.
- **ADR & prior-art check (`ADR-350` Amendments 2026-12-17 and 2026-12-21, PR `#14517`, Wave 3B PR 2 plan):**
  - Wave 3B PR 2 cut G1 (rebind through Reconnect) under CTO ruling S3 ("Rebinding is Settings -> Disconnect -> Connect") and cut the `needsReconnect` banner flip because flipping `needsReconnect` in `ProjectSetupCard` hides `DisconnectRepoDialog`. It deferred G10 ("a not-eligible `ReconnectNotice` variant plus a KB-sync `error_class`") to this follow-up (`#14429`).
  - `#14422` / PR `#14517` (`332310d6ea`) shipped the Gate-A split-record customer binding path (`gate-a-binding-records.json` ∩ `CUSTOMER_GITHUB_APP_BINDINGS`) behind `isAllowedCustomerInstallationAccount(accountId, installationId)`. `DOGFOOD_ACCOUNT_IDS = [145963795]` remains immutable; `docs/legal/*` and `P-4` remain unchanged.
- **Codebase state confirmed on `origin/main`:**
  - `ReconnectNotice` (`apps/web-platform/components/repo/reconnect-notice.tsx`) supports only `variant: "card" | "banner"` with a hardcoded `Reconnect` button wired to `useReconnect`.
  - `ProjectSetupCard` (`apps/web-platform/components/settings/project-setup-card.tsx`) hides the Connected block and `<DisconnectRepoDialog>` whenever `needsReconnect` is `true`.
  - `resolveNeedsReconnect` (`apps/web-platform/lib/repo-status.ts`) checks only `repoStatus === "ready"` and `installationId == null`; it never queries `isCustomerInstallationBound`.
  - `DELETE /api/repo/disconnect` (`apps/web-platform/app/api/repo/disconnect/route.ts`) writes `github_installation_id: null` via `writeRepoColsToWorkspace` (which skips `assertCustomerInstallationBound` on `null`), making zero GitHub API calls — Disconnect already works cleanly for suspended/offboarded/unbound installations.
  - `POST /api/kb/sync` (`apps/web-platform/app/api/kb/sync/route.ts`) calls `syncWorkspace` (`apps/web-platform/server/workspace-sync.ts`). Today, when `gitWithInstallationAuth` -> `generateInstallationToken("customer", installationId)` -> `assertCustomerInstallationBound` throws `InstallationNotBoundError`, `syncLockedInner` misclassifies it as `ERROR_CLASS_SYNC_FAILED` (`"sync_failed"`), calls `log.error` + `reportSilentFallback` (paging Sentry on an expected binding refusal), writes `error_class: "sync_failed"` to `kb_sync_history`, and returns HTTP 200 `{ ok: false, at, error_class: "sync_failed" }`. Adding a typed `installation_not_bound` KB-sync `error_class` is therefore empirically warranted.

### Property List & Cut List (Phase 0.6b)

**Property List (observable outcomes):**

1. A connected (`repo_status === "ready"`) workspace whose stored GitHub App installation is not eligible (unbound, suspended, uninstalled, or offboarded per `isCustomerInstallationBound`) is classified distinctly from both healthy (`bound`) and missing-installation (`needsReconnect`).
2. `ReconnectNotice` renders a dedicated not-eligible variant that explains the connection isn't enabled for Soleur and directs the user to Settings -> Disconnect -> Connect, with zero `Reconnect` button that would imply rebinding an unapproved installation.
3. In Settings (`ProjectSetupCard`), the not-eligible notice renders for workspace owners without hiding `DisconnectRepoDialog` (and preserves read-only member view for `!isOwner` and held-files safety visibility).
4. In KB surfaces (`KbLayout`, `KbDesktopLayout`, `KbMobileLayout`), the not-eligible banner renders above the KB content/tree and offers a `<NavLink href="/dashboard/settings#project">` path to Settings (while keeping the local KB tree readable and `CommandPalette` search unblocked).
5. When KB sync (`syncWorkspace` / `POST /api/kb/sync`) encounters `InstallationNotBoundError`, it classifies the failure as typed `error_class: "installation_not_bound"` without paging Sentry as an unexpected `sync_failed`, and surfaces the typed refusal cleanly.
6. The fail-closed customer installation binding gate (`assertCustomerInstallationBound`, `isCustomerInstallationBound`, `isAllowedCustomerInstallationAccount`) is never relaxed; the cut G1 rebind path is not implemented; `DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, and `P-4` remain untouched; all public text remains neutral.

**Cut List (mechanisms cut before design):**

- Separate GitHub API lookup / separate eligibility cache -> cut because `isCustomerInstallationBound` (`apps/web-platform/server/github/customer-bindings.ts`) already provides the customer-JWT lookup with 10-minute `bound` cache, 60-second `unbound` cache, uncached `unknown`, and `inFlight` coalescing.
- G1 automatic rebind through `useReconnect` / `POST /api/repo/detect-installation` -> cut per ADR-350 S3 and issue `#14429`.
- New native `<button>` in `ReconnectNotice` -> cut because `scripts/check-button-primitive-sweep.sh` enforces a strict downward ratchet at `NATIVE_BUTTON_BASELINE=52`; KB navigation uses `<NavLink>` and Settings uses the existing `DisconnectRepoDialog`.

### Relevant Files, Stack & Guardrails

- **Installed stack (`apps/web-platform/package.json`):** `next: ~16.4.6` (App Router under `apps/web-platform/app/`), `react: ^19.1.0`, `typescript: ^5.7.0`, `vitest: ^4.1.11`. Scripts: `npm run typecheck` (`tsc --noEmit`), `npm run lint` (`eslint .`), `npm run test:ci` (`vitest run`), `npm run build` (`next build`). Note: `npx next typegen` before `tsc --noEmit` verifies Next.js 16 route types.
- **Client/server import boundary (`.dependency-cruiser.cjs`, `apps/web-platform/server/README.md`):** `"use client"` files must never value-import `server/**` directly or transitively. `lib/repo-status.ts` dynamically imports `@/server/resolve-installation-id` and `@/server/github/customer-bindings`, so only Server Components (`SettingsPage`) and Route Handlers (`GET /api/kb/tree`) value-import `lib/repo-status.ts`.
- **Push-free module boundary (`test/census-git-push-sites.test.ts`):** `server/workspace-sync.ts` is in `PUSH_FREE_MODULES` and MUST NOT value-import `server/session-sync.ts` (keep `import type { KbSyncErrorClass }` and local typed `const` literals).
- **Discriminated union widening (`cq-union-widening-grep-three-patterns`):** Widening `KbSyncErrorClass` has 0 exhaustive switches, 0 membership sets, and 7 equality/fall-through checks across 5 files (`server/workspace-sync.ts:255`, `app/api/kb/file/[...path]/route.ts:80,346`, `server/c4-writer.ts:162,551`, `workspace-reconcile-on-push.ts:524`, `cron-workspace-sync-health.ts:437`) — every one is guarded so `installation_not_bound` never double-pages Sentry.
- **UI & source-census guards to keep green:**
  - `test/components/button-primitive-sweep.test.ts` (`NATIVE_BUTTON_BASELINE=52`)
  - `test/light-theme-tokenization.test.tsx` (enforces `soleur-*` tokens, zero hardcoded Tailwind grays or `text-white` in `project-setup-card.tsx`, `settings-content.tsx`, `kb-desktop-layout.tsx`, `kb-content-header.tsx`)
  - `test/cc-dispatcher-real-factory.test.ts:2635` (asserts `Set Up Project` literal in `project-setup-card.tsx`)
  - `test/server/workspace-sync-no-pre-self-heal-error-mirror.test.ts`
  - `test/sentry-kb-sync-silent-failure-alert-op-contract.test.ts` (`feature: "kb-route-helpers"`, `op: "kb-sync.unexpected"` in `app/api/kb/sync/route.ts`)
  - `test/github-app-kind-isolation.test.ts`, `test/server/github/customer-bindings.test.ts`, `test/customer-dpa-register-parity.test.ts`, `test/github-url.test.ts`, `test/kb-sync-held-readers-census.test.ts`
- **External research (Phase 1.6):** Skipped — strong local context across existing `ReconnectNotice`, `customer-bindings.ts`, and `workspace-sync.ts`; no new third-party libraries or external protocols.
- **Functional overlap discovery (Phase 1.5b):** Queried 3/3 registries (`api.claude-plugins.dev`, `claudepluginhub.com`, Anthropic `marketplace.json`); 0 overlapping Trust Tier 1/2 community skills or agents.
- **Key institutional learnings applied:**
  - `2026-06-01-pure-to-server-import-derivation-breaks-route-tests.md`: sweep all `needsReconnect` / `repo-status` test mocks (`test/api/kb-tree.test.ts`, `test/lib/resolve-needs-reconnect.test.ts`, `test/settings-page-held-files.test.tsx`, `test/settings-page-server-oauth.test.tsx`).
  - `2026-12-21-null-repo-binding-bypass-and-review-round-hardening.md`: never pass raw `Error` to `reportSilentFallback` / `mirrorWarnWithDebounce` (use `null` first arg + structured metadata to avoid `pino-mirror` dedupe).
  - `2026-05-21-rls-restrictive-policy-plus-column-grant-blocks-tenant-writes.md`: spread `await importOriginal()` when mocking `@/server/session-sync` so `ERROR_CLASS_*` constants stay defined.
  - `2026-05-06-token-on-accent-vs-text-primary-on-status-backgrounds.md`: preserve amber alert contrast across dark/light themes without `text-soleur-text-primary` on saturated status fills.
  - `2026-09-27-resolution-is-not-terminality-and-a-zombie-episode-can-kill-the-retry.md`: use `<NavLink>` (never raw `<Link>` or `<a>`) and `<Button>` primitives.
- **Required-reading patterns:** Checked `knowledge-base/project/patterns/` (7 open pages, all `required_reading: false`); `knowledge-base/project/learnings/patterns/` does not exist.
- **Open questions (research not found):** None — all 9 coverage questions across `repo-research-analyst` (6/6) and `learnings-researcher` (3/3) were answered with citations.

## Implementation Phases

### Phase 1 — Server Signal & KB-Sync `error_class` (RED → GREEN)

1. **`apps/web-platform/lib/repo-status.ts`**:
   - Add `export interface RepoConnectionState { readonly needsReconnect: boolean; readonly connectionNotEligible: boolean; }` and TSDoc-annotated `resolveRepoConnectionState(repoStatus, installationId, userId, activeWorkspaceId?): Promise<RepoConnectionState>`.
   - Keep `repoNeedsReconnect` and `resolveNeedsReconnect` exported unchanged. Keep ZERO top-level `@/server/**` value imports (`mirrorWarnWithDebounce` must also be lazy-imported via `await import("@/server/observability")` inside the warning/error paths only).
   - Short-circuit `repoStatus !== "ready"` -> `{ needsReconnect: false, connectionNotEligible: false }`.
   - Resolve `rawId` once (if `installationId != null`, use it; else lazy `await import("@/server/resolve-installation-id")` using `activeWorkspaceId !== undefined ? resolveInstallationId(userId, activeWorkspaceId) : resolveInstallationId(userId)`). If `rawId == null`, return `{ needsReconnect: true, connectionNotEligible: false }`.
   - Normalize `rawId` with `normalizePositiveSafeInstallId(rawId)` (`bigint`: `raw > 0n && raw <= BigInt(Number.MAX_SAFE_INTEGER) ? Number(raw) : null`; `number`: `Number.isSafeInteger(raw) && raw > 0 ? raw : null`). If `effectiveId === null`, emit lazy `mirrorWarnWithDebounce(null, { feature: "github-app", op: "repo-status-binding-error", extra: { errName: "InvalidInstallationId" }, message: "Invalid installation ID on read surface; suppressing not-eligible banner" }, "repo-status", "repo-status-invalid-id")` and return `{ needsReconnect: false, connectionNotEligible: false }` without calling `isCustomerInstallationBound`.
   - Lazy `await import("@/server/github/customer-bindings")` -> `state = await isCustomerInstallationBound(effectiveId)`, switching exhaustively on `state` (`const _exhaustive: never = state`):
     - `"unbound"` -> `{ needsReconnect: false, connectionNotEligible: true }`
     - `"bound"` -> `{ needsReconnect: false, connectionNotEligible: false }`
     - `"unknown"` -> lazy `mirrorWarnWithDebounce(null, { feature: "github-app", op: "repo-status-binding-unknown", extra: { state: "unknown" }, message: "Customer installation binding check returned unknown on read surface; suppressing not-eligible banner" }, "repo-status", "repo-status-binding-unknown")` -> `{ needsReconnect: false, connectionNotEligible: false }`
   - In `catch (err: unknown)`: narrow cast-free for `AppCredentialsMissingError` (`typeof err === "object" && err !== null && "name" in err && err.name === "AppCredentialsMissingError"`) -> `{ needsReconnect: false, connectionNotEligible: false }` (no duplicate Sentry mirror); for any other error, narrow `errName = err instanceof Error ? err.name : typeof err`, emit lazy `mirrorWarnWithDebounce(null, { feature: "github-app", op: "repo-status-binding-error", extra: { errName }, message: "Customer installation binding check threw on read surface; suppressing not-eligible banner" }, "repo-status", "repo-status-binding-error")`, and return `{ needsReconnect: false, connectionNotEligible: false }`.
2. **`apps/web-platform/server/session-sync.ts`**:
   - Export `ERROR_CLASS_INSTALLATION_NOT_BOUND = "installation_not_bound" as const` alongside the existing 3 `ERROR_CLASS_*` constants and widen `KbSyncErrorClass` to include `typeof ERROR_CLASS_INSTALLATION_NOT_BOUND`.
3. **`apps/web-platform/server/workspace-sync.ts`**:
   - Import `isInstallationNotBoundError` from `@/server/github/installation-errors` (zero-dependency leaf; keeps `PUSH_FREE_MODULES` green with zero runtime import of `session-sync.ts`).
   - Declare local typed literal `const ERROR_CLASS_INSTALLATION_NOT_BOUND: KbSyncErrorClass = "installation_not_bound";` right alongside `ERROR_CLASS_NON_FAST_FORWARD` and `ERROR_CLASS_SYNC_FAILED` (lines 35–36).
   - At the top of `classifyGitSyncError(err)`, return `ERROR_CLASS_INSTALLATION_NOT_BOUND` when `isInstallationNotBoundError(err)` is true.
   - In `syncLockedInner` catch (BEFORE the `if (errorClass === ERROR_CLASS_NON_FAST_FORWARD)` branch so `test/server/workspace-sync-no-pre-self-heal-error-mirror.test.ts`'s slice stays untouched): when `errorClass === ERROR_CLASS_INSTALLATION_NOT_BOUND`, emit `log.info` with `{ ...who, op: context.op, errorClass }` (skipping `log.error` and `reportSilentFallback`) and return `{ ok: false, error: syncError, errorClass }`.
   - In `selfHealNonFastForward` catch (FIRST check before `log.error` / `reportSilentFallback`): if `isInstallationNotBoundError(healError)`, emit the same `log.info` and return `{ ok: false, error: healError, errorClass: ERROR_CLASS_INSTALLATION_NOT_BOUND }`.

#### Phase 1 Research Insights (Deepen Pass)

**Precedent-Diff (`server/observability.ts:668-676`):**

- `mirrorWarnWithDebounce(err: unknown, ctx: SilentFallbackOptions, key: string, errorClass: string)` deduplicates on `${key}:${errorClass}` for 5 minutes (sharing `_mirrorDebounce` with `mirrorWithDebounce`). Using `key = "repo-status"` with distinct `errorClass` tokens (`"repo-status-binding-unknown"`, `"repo-status-binding-error"`, `"repo-status-invalid-id"`) matches the repo's `"egress-audit-read"` / `"crash-handlers"` convention and has zero key collisions across `observability.ts:417-550`.
- Passing `null` as the first argument honors `#8629` (`logger.error({ err })` with an `Error` triggers an untagged `feature: "pino-mirror"` capture first).

**Implementation Blueprint (`apps/web-platform/lib/repo-status.ts`):**

```ts
const MAX_SAFE_BIGINT = BigInt(Number.MAX_SAFE_INTEGER);

function normalizePositiveSafeInstallId(raw: number | bigint): number | null {
  if (typeof raw === "bigint") {
    return raw > 0n && raw <= MAX_SAFE_BIGINT ? Number(raw) : null;
  }
  return Number.isSafeInteger(raw) && raw > 0 ? raw : null;
}

function isAppCredentialsMissingError(err: unknown): boolean {
  return (
    typeof err === "object" &&
    err !== null &&
    "name" in err &&
    err.name === "AppCredentialsMissingError"
  );
}
```

**Edge Cases:**

- `0`, `-1`, `NaN`, `1.5`, or `9007199254740993n` must NOT call `isCustomerInstallationBound` (which returns `"unknown"` on invalid IDs) or flip `needsReconnect` — `normalizePositiveSafeInstallId` routes them to `repo-status-invalid-id`.
- In `test/lib/resolve-needs-reconnect.test.ts`, either mock `@/server/observability` or call `__resetMirrorDebounceForTests()` in `beforeEach` so `_mirrorDebounce` does not swallow consecutive warning assertions.

### Phase 2 — API Routes, Workspace Ownership Propagation & Sibling `syncWorkspace` Caller Guards (RED → GREEN)

1. **`apps/web-platform/server/workspace-resolver.ts` & `apps/web-platform/app/api/kb/tree/route.ts`**:
   - Extract a private `resolveActiveWorkspaceWithRole(userId, supabase)` helper inside `server/workspace-resolver.ts` that selects `"user_id, role"` on the `workspace_members` query and computes `isOwner: boolean` (`true` on genuine solo `claim === userId` and clean non-member `resetFromClaim` self-heal, `membership.data.role === "owner"` on team — failing closed to `false` on `"member"`, `null`, or legacy `{ user_id }` test mocks).
   - Keep `resolveActiveWorkspace`'s public return shape `{ ok: true, workspaceId, resetFromClaim? } | { ok: false, reason: "db-error" }` unchanged (preserving all 4 strict `.toEqual` assertions in `test/server/resolve-active-workspace.test.ts` and 6 test mocks).
   - Propagate `isOwner: boolean` onto `ActiveWorkspaceKbAccess` returned by `resolveActiveWorkspaceKbRoot`.
   - In `app/api/kb/tree/route.ts`, replace `resolveNeedsReconnect` + the pre-call to `resolveInstallationId` with a single `resolveRepoConnectionState(access.repoStatus, null, user.id, access.activeWorkspaceId)` call:
     - Solo (`access.activeWorkspaceId === user.id`): read `lastSync`, call `resolveRepoConnectionState` -> set both `needsReconnect` and `connectionNotEligible`.
     - Non-solo owner (`access.activeWorkspaceId !== user.id && access.isOwner`): call `resolveRepoConnectionState` -> set `connectionNotEligible` ONLY (keep `lastSync = null` and `needsReconnect = false` per CTO T3 / ADR-044 non-solo semantics).
     - Non-solo non-owner (`!access.isOwner`): skip cleanly (`lastSync = null`, `needsReconnect = false`, `connectionNotEligible = false` — KB follows ADR-044 Q2).
   - Return `NextResponse.json({ tree, lastSync, needsReconnect, connectionNotEligible })`.
2. **`apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx`**:
   - Replace `resolveNeedsReconnect` with `resolveRepoConnectionState(repoData?.repo_status ?? null, repoData?.github_installation_id ?? null, user.id, active.ok ? active.workspaceId : undefined)`.
   - When `connectionNotEligible` is `true`, set `heldRoutePromise = Promise.resolve("unavailable" as const)` directly (skipping `resolveCcGithubPushRoute` so `HeldFilesNotice` and `DisconnectRepoDialog` never advise asking an agent to push through an unbound install).
   - Pass `needsReconnect` and `connectionNotEligible` to `<SettingsContent>`.
3. **`apps/web-platform/app/api/kb/file/[...path]/route.ts`**:
   - In both DELETE (`L80`) and PATCH (`L346`), guard `if (sync.errorClass !== "non_fast_forward" && sync.errorClass !== "installation_not_bound") Sentry.captureException(sync.error);`.
4. **`apps/web-platform/server/c4-writer.ts`**:
   - In `writeC4Diagram` (`L162`), guard `if (sync.errorClass !== "non_fast_forward" && sync.errorClass !== "installation_not_bound") Sentry.captureException(sync.error);`.
   - In `rerenderAndCommit` (`L551`), guard `if (resync.errorClass !== "installation_not_bound")` around `reportSilentFallback(null, { feature: "c4-rerender", op: "resync", ... })`.
5. **`apps/web-platform/server/inngest/functions/workspace-reconcile-on-push.ts`**:
   - Import `ERROR_CLASS_INSTALLATION_NOT_BOUND` from `@/server/session-sync` (do NOT add a dead re-export).
   - At `L524`, guard `if (!syncResult.held && syncResult.errorClass !== ERROR_CLASS_INSTALLATION_NOT_BOUND)` around `reportSilentFallback(syncResult.error, ...)`.
6. **`apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`**:
   - Import `ERROR_CLASS_INSTALLATION_NOT_BOUND` from `@/server/session-sync`.
   - At `L437`, guard `if (!syncResult.held && syncResult.errorClass !== ERROR_CLASS_INSTALLATION_NOT_BOUND)` around `reportSilentFallback` (no dead breadcrumb on the non-capturing branch).

### Phase 3 — UI Components (`ReconnectNotice`, Settings, KB, `KbSyncStatus`) (RED → GREEN)

1. **`apps/web-platform/components/repo/reconnect-notice.tsx`**:
   - Import `HELD_OWNER_LABEL_FALLBACK, type HeldNoticeAudience` from `@/lib/kb-sync-held-copy`.
   - Update `ReconnectNoticeProps` to a strict discriminated union on `mode?: "missing-installation" | "not-eligible"`:
     - `"missing-installation"` arm: `variant: "card" | "banner"; mode?: "missing-installation"; onReconnected: () => void; audience?: never; ownerLabel?: never;`
     - `"not-eligible"` arm: `variant: "card" | "banner"; mode: "not-eligible"; audience?: HeldNoticeAudience; ownerLabel?: string | null; onReconnected?: never;`
   - Accept `props: ReconnectNoticeProps` without pre-destructuring and dispatch to `NotEligibleNotice` vs `MissingInstallationNotice` (`MissingInstallationNotice` calls `useReconnect(onReconnected)` — preserves existing `#4712` behavior and single exempt `<button>` within `NATIVE_BUTTON_BASELINE=52`; `NotEligibleNotice` uses zero hooks and zero `<button>` elements, carries `data-testid="reconnect-notice-not-eligible"` and `role="alert"`, and uses WCAG 2.2 AA light/dark Tailwind v4 amber pairs `border-amber-300 bg-amber-50 text-amber-900 dark:border-amber-800 dark:bg-amber-950/50 dark:text-amber-400` so Solar Forge dark mode is byte-identical while Solar Radiance light mode clears >= 8:1 contrast):
     - `variant === "banner"`: copy `"This project's GitHub connection isn't enabled for Soleur. Open Settings, choose Disconnect, then connect the repository again."` + `<NavLink href="/dashboard/settings#project" className="inline-flex min-h-11 shrink-0 items-center justify-center rounded-lg border border-amber-400 bg-amber-100/80 px-4 py-2 text-sm font-medium text-amber-950 transition-colors hover:bg-amber-200/80 dark:border-amber-800 dark:bg-amber-950/50 dark:text-amber-300 dark:hover:bg-amber-900/50 dark:hover:text-amber-200 sm:min-h-0">Open Settings</NavLink>` (44px mobile touch minimum; relies on global `globals.css` `:focus-visible` gold ring).
     - `variant === "card"`: zero inline button/link; exhaustive `switch (audience)` (`const _exhaustive: never = audience`):
       - `"owner"` (default): `"This project's GitHub connection isn't enabled for Soleur. Choose Disconnect below, then connect the repository again."`
       - `"member"`: `` `This project's GitHub connection isn't enabled for Soleur. Ask ${ownerLabel?.trim() || HELD_OWNER_LABEL_FALLBACK} to open Settings, choose Disconnect, and connect the repository again.` ``
       - `"unknown"`: `"This project's GitHub connection isn't enabled for Soleur. Your role in this workspace could not be checked right now — reload this page to check again."`
2. **`apps/web-platform/components/settings/settings-content.tsx`**:
   - Add `connectionNotEligible?: boolean` (default `false`) to `SettingsContentProps` and pass `connectionNotEligible={connectionNotEligible}` to `<ProjectSetupCard>`.
3. **`apps/web-platform/components/settings/project-setup-card.tsx`**:
   - Add `connectionNotEligible?: boolean` (default `false`) to `ProjectSetupCardProps`.
   - Add `id="project" className="scroll-mt-6"` to both `<section>` returns (owner and member) for clean anchor navigation from the KB banner.
   - Compute `const showNotEligible = repoStatus === "ready" && Boolean(repoUrl) && !needsReconnect && connectionNotEligible;`.
   - In **Owner** ready block (`repoStatus === "ready" && repoUrl && !needsReconnect`):
     - Swap green `Connected` pill for amber `Not enabled` pill (`rounded-full bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-900 dark:bg-amber-900/50 dark:text-amber-400`) when `showNotEligible`.
     - Render `{showNotEligible && <ReconnectNotice variant="card" mode="not-eligible" />}` above `{heldText && <HeldFilesNotice text={heldText} />}` and `<DisconnectRepoDialog ... />` (keeping Disconnect, repo name, last-synced date, and held-files notice visible).
   - In **Non-owner (`!isOwner`)** ready block (`repoStatus === "ready" && repoUrl`):
     - Swap green `Connected` pill for amber `Not enabled` pill when `showNotEligible`.
     - Render `{showNotEligible && <ReconnectNotice variant="card" mode="not-eligible" audience={audience} ownerLabel={ownerLabel} />}` above `{heldText && <HeldFilesNotice text={heldText} />}` (zero controls).
   - Preserve `Set Up Project` literal (`test/cc-dispatcher-real-factory.test.ts:2635`) and `soleur-*` tokens (`test/light-theme-tokenization.test.tsx`).
4. **`apps/web-platform/components/kb/kb-context.tsx` & `apps/web-platform/hooks/use-kb-layout-state.tsx`**:
   - Add optional `connectionNotEligible?: boolean` to `KbContextValue` (keeping all existing `KbContextValue` test fixtures valid without unrelated churn) and `connectionNotEligible: boolean` to `KbTreeData` in `useKbLayoutState`, parsed strictly as `data.connectionNotEligible === true` (default `false`), and include `connectionNotEligible` in both `ctxValue` and its `useMemo` dependency array (`react-hooks/exhaustive-deps` lint ratchet).
5. **`apps/web-platform/components/kb/kb-mobile-page-header.tsx`, `app/(dashboard)/dashboard/kb/layout.tsx`, `components/kb/kb-desktop-layout.tsx`, `components/kb/kb-mobile-layout.tsx`**:
   - Add optional `notEligible?: boolean` to `KbMobilePageHeader` rendering the amber `Not enabled` pill (`ml-auto shrink-0 rounded-full bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-900 dark:bg-amber-900/50 dark:text-amber-400`) alongside `min-w-0 truncate` on `<h1>` (1:1 parity with wireframe frame `h2oFw`, safe on 320–375px viewports).
   - Destructure `connectionNotEligible = false` from `useKb()` in `KbDesktopLayout` and `KbMobileLayout`. Render `<ReconnectNotice variant="banner" onReconnected={refreshTree} />` when `needsReconnect` is true, ELSE `<ReconnectNotice variant="banner" mode="not-eligible" />` when `connectionNotEligible` is true (`needsReconnect` takes precedence so at most one banner renders).
   - In `KbMobileLayout`, when `browse` is true, render `<KbMobilePageHeader showBack notEligible={!needsReconnect && connectionNotEligible} />` ABOVE the banner (matching `kb/layout.tsx` and wireframe `11-not-eligible-kb-banner-mobile.png`), keeping the banner above `<KbDocShell>` when `!browse`.
   - In `app/(dashboard)/dashboard/kb/layout.tsx` (`fullWidth`), gate `connectionNotEligible` on `!loading && !error && !ctxValue.needsReconnect && ctxValue.connectionNotEligible` so warm SWR cache never renders the not-eligible banner over `NoProjectState` (404) or `WorkspaceNotReady` (503), and pass `notEligible={!loading && !error && !ctxValue.needsReconnect && Boolean(ctxValue.connectionNotEligible)}` to `KbMobilePageHeader`.
6. **`apps/web-platform/components/kb/kb-sync-status.tsx`**:
   - In `discriminate(row)`, inside `"ok" in row && row.ok === false`, check `"error_class" in row && row.error_class === "installation_not_bound"` -> return `{ variant: "desync", label: "Connection not enabled" }`.
   - Fix undefined `text-soleur-text-warning` at line 117 (`app/globals.css` does not define it; zero tests assert it) to `"text-amber-700 dark:text-amber-400"` so desync labels render with genuine warning contrast across both Solar Forge and Solar Radiance.
   - Keep HTTP 200 `onSynced` (`refreshTree`) behavior unchanged so clicking "Sync now" refreshes both `lastSync` and `connectionNotEligible`. (Known ADR-044 Q2 boundary: on non-solo team workspaces where `lastSync` stays `null`, `KbSyncStatus` shows `"Workspace ready"` while the G10 banner surfaces the not-eligible state; proactively overriding the chip from `connectionNotEligible` is recorded as a `taste` decision in `decision-challenges.md`.)

#### Phase 3 Research Insights (Deepen Pass)

- **Anti-slop & Tailwind v4 (`tier1-scan.ts` + `app/globals.css:14-24`):** Ran `bun plugins/soleur/skills/frontend-anti-slop/scripts/tier1-scan.ts` over all target UI files — 0 blocking findings. `globals.css` binds `@custom-variant dark` to `data-theme="dark"` and system-dark fallback, so light/dark `amber-*` pairs work cleanly in both themes without violating `test/light-theme-tokenization.test.tsx`. Keep synthetic fixture names (e.g., `Acme`) strictly in tests/wireframes, never production `.tsx`.
- **Accessibility & SSR:** Keep `role="alert"` without redundant `aria-live="assertive"`; rely on global `a[href]:focus-visible` gold ring from `globals.css:191-196` rather than custom `focus-visible:ring-*`; `SettingsPage` is RSC and KB SWR starts with `loading === true` (`connectionNotEligible === false`), guaranteeing zero SSR/hydration mismatch.

### Phase 4 — Tests, Mock Sweep & Verification Gates

1. Write/update tests covering every scenario in `## Test Scenarios`:
   - `apps/web-platform/test/lib/resolve-needs-reconnect.test.ts`: call `__resetMirrorDebounceForTests()` (or mock `@/server/observability`) in `beforeEach`; add `resolveRepoConnectionState` tests (`bound`, `unbound`, `unknown` + debounced `op: "repo-status-binding-unknown"` without `installationId`, invalid installation IDs `0`/`-1`/`NaN`/`1.5`/`bigint > MAX_SAFE_INTEGER` -> `op: "repo-status-binding-error"` / `repo-status-invalid-id`, `AppCredentialsMissingError` without duplicate mirror, unexpected error + debounced `op: "repo-status-binding-error"`, `null` install -> `needsReconnect: true, connectionNotEligible: false`, non-ready -> both `false`, valid `bigint` coercion, `activeWorkspaceId` passthrough).
   - `apps/web-platform/test/api/kb-tree.test.ts`: add `vi.mock("@/server/github/customer-bindings", ...)` defaulting `isCustomerInstallationBound` to `"bound"` in `beforeEach`; update L77 spy expectation from 1-arg `(TEST_USER.id)` to single 2-arg `(TEST_USER.id, TEST_USER.id)` (`toHaveBeenCalledTimes(1)`); add solo `unbound`/`bound`/`unknown`, team workspace owner (`role: "owner"`) `unbound`, team non-owner member (`role: "member"`) `connectionNotEligible: false`, and DB error 503 fail-closed tests.
   - `apps/web-platform/test/server/kb-active-workspace-scoping.test.ts`: verify `resolveActiveWorkspaceKbRoot` returns `isOwner: true` on solo and team `role: "owner"`, and `isOwner: false` on team `role: "member"` / legacy `{ user_id }` mock (while `test/server/resolve-active-workspace.test.ts` stays untouched and green).
   - `apps/web-platform/test/settings-page-held-files.test.tsx` & `apps/web-platform/test/settings-page-server-oauth.test.tsx`: update `@/lib/repo-status` mocks to export `resolveRepoConnectionState`, and add test verifying `connectionNotEligible: true` forces `heldRoute="unavailable"` and passes `connectionNotEligible` to `SettingsContent`.
   - `apps/web-platform/test/components/repo/reconnect-notice.test.tsx`: test `mode="not-eligible"` for `variant="banner"` (copy + `<NavLink href="/dashboard/settings#project">`, no `Reconnect` button, `useReconnect` never called) and `variant="card"` across `audience: "owner" | "member" | "unknown"` (no button, no Open Settings link).
   - `apps/web-platform/test/project-setup-card.test.tsx` & `apps/web-platform/test/components/settings/project-setup-card.test.tsx`: test `connectionNotEligible={true}` keeps `DisconnectRepoDialog` and `HeldFilesNotice` visible, replaces `Connected` with `Not enabled`, suppresses `Reconnect` button, respects `needsReconnect` precedence, and renders read-only member / unknown-role variants with zero buttons.
   - `apps/web-platform/test/components/kb/kb-reconnect-banner.test.tsx` & `apps/web-platform/test/kb-layout.test.tsx`: test desktop, mobile, and empty-state `connectionNotEligible` banner rendering, `!error` gating over `NoProjectState`/`WorkspaceNotReady`, and `needsReconnect` precedence.
   - `apps/web-platform/test/kb-sync-status.test.tsx`: test `ok: false, error_class: "installation_not_bound"` renders `"Connection not enabled"`.
   - `apps/web-platform/test/kb-route-helpers.test.ts` & `apps/web-platform/test/server/kb-sync-route.test.ts`: test `syncWorkspace` classifying `InstallationNotBoundError` (in both `syncLockedInner` and `selfHealNonFastForward`) as `errorClass: "installation_not_bound"` with zero `reportSilentFallback`/`log.error`, and `POST /api/kb/sync` appending and returning HTTP 200 `{ ok: false, at, error_class: "installation_not_bound" }`.
   - `apps/web-platform/test/server/inngest/workspace-reconcile-on-push.test.ts`, `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts`, `apps/web-platform/test/kb-delete.test.ts`, `apps/web-platform/test/kb-rename.test.ts`, and `apps/web-platform/test/c4-writer-rerender.test.ts`: verify `errorClass === "installation_not_bound"` skips duplicate Sentry capture.
2. Run verification commands from `apps/web-platform`:
   - `npx next typegen && npm run typecheck`
   - `npm run lint`
   - `bash scripts/constraint-gates.sh` (dependency-cruiser client/server boundary)
   - `bash scripts/check-button-primitive-sweep.sh` (verifies `<= 52` native buttons)
   - Targeted Vitest suites + guard suites (`button-primitive-sweep`, `light-theme-tokenization`, `census-git-push-sites`, `workspace-sync-no-pre-self-heal-error-mirror`, `sentry-kb-sync-silent-failure-alert-op-contract`, `github-app-kind-isolation`, `customer-dpa-register-parity`, `customer-bindings`, `cc-dispatcher-real-factory`)
   - `npm run build` (validates Next.js 16 route exports and client/server bundles)

## Files to Edit

- `apps/web-platform/lib/repo-status.ts`
- `apps/web-platform/server/workspace-resolver.ts`
- `apps/web-platform/server/session-sync.ts`
- `apps/web-platform/server/workspace-sync.ts`
- `apps/web-platform/app/api/kb/tree/route.ts`
- `apps/web-platform/app/api/kb/file/[...path]/route.ts`
- `apps/web-platform/server/c4-writer.ts`
- `apps/web-platform/server/inngest/functions/workspace-reconcile-on-push.ts`
- `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`
- `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx`
- `apps/web-platform/components/settings/settings-content.tsx`
- `apps/web-platform/components/settings/project-setup-card.tsx`
- `apps/web-platform/components/repo/reconnect-notice.tsx`
- `apps/web-platform/components/kb/kb-context.tsx`
- `apps/web-platform/hooks/use-kb-layout-state.tsx`
- `apps/web-platform/components/kb/kb-mobile-page-header.tsx`
- `apps/web-platform/app/(dashboard)/dashboard/kb/layout.tsx`
- `apps/web-platform/components/kb/kb-desktop-layout.tsx`
- `apps/web-platform/components/kb/kb-mobile-layout.tsx`
- `apps/web-platform/components/kb/kb-sync-status.tsx`
- `apps/web-platform/test/lib/resolve-needs-reconnect.test.ts`
- `apps/web-platform/test/api/kb-tree.test.ts`
- `apps/web-platform/test/server/kb-active-workspace-scoping.test.ts`
- `apps/web-platform/test/settings-page-held-files.test.tsx`
- `apps/web-platform/test/settings-page-server-oauth.test.tsx`
- `apps/web-platform/test/components/repo/reconnect-notice.test.tsx`
- `apps/web-platform/test/project-setup-card.test.tsx`
- `apps/web-platform/test/components/settings/project-setup-card.test.tsx`
- `apps/web-platform/test/components/kb/kb-reconnect-banner.test.tsx`
- `apps/web-platform/test/kb-layout.test.tsx`
- `apps/web-platform/test/kb-sync-status.test.tsx`
- `apps/web-platform/test/kb-route-helpers.test.ts`
- `apps/web-platform/test/server/kb-sync-route.test.ts`
- `apps/web-platform/test/kb-delete.test.ts`
- `apps/web-platform/test/kb-rename.test.ts`
- `apps/web-platform/test/c4-writer-rerender.test.ts`
- `apps/web-platform/test/server/inngest/workspace-reconcile-on-push.test.ts`
- `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts`

## Files to Create

- `knowledge-base/product/design/settings/not-eligible-reconnect-banner.pen` (committed)
- `knowledge-base/product/design/settings/screenshots/08-not-eligible-project-setup-card-owner.png` (committed)
- `knowledge-base/product/design/settings/screenshots/09-not-eligible-project-setup-card-member.png` (committed)
- `knowledge-base/product/design/settings/screenshots/10-not-eligible-kb-banner-desktop.png` (committed)
- `knowledge-base/product/design/settings/screenshots/11-not-eligible-kb-banner-mobile.png` (committed)

## Open Code-Review Overlap

None — queried open `code-review` issues (`gh issue list --label code-review --state open --limit 200`); zero open scope-outs match any planned file path.

## Non-Goals & Deferred Follow-Ups

- **Cut G1 automatic rebind path:** Explicitly excluded per `#14429` and ADR-350 S3. `useReconnect` and `POST /api/repo/detect-installation` will NOT rebind an unbound installation.
- **`DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, and `P-4`:** Untouched. Zero changes to legal documents, DPA registers, or binding allowlists.
- **Pre-existing `detect-installation` solo multi-install short-circuit (`app/api/repo/detect-installation/route.ts:199-212`):** Surfaced by SpecFlow (P1 #7) — a solo owner with both an unbound personal install and a bound org install can hit an early refusal on `/connect-repo`. Out of scope for `#14429` (modifying `detect-installation` risks altering binding-discovery semantics outside G10); documented in-place per `wg-when-deferring-a-capability-create-a`.
- **Pre-existing `CommandPalette` / `RailEmptyState` `/dashboard/settings/services` link (`command-palette.tsx:381`, `kb-sidebar-shell.tsx:184`):** Out of scope for `#14429`; not-eligible keeps `CommandPalette` unblocked and links directly to `/dashboard/settings#project`.
- **Pre-existing `FailedState[INSTALLATION_NOT_BOUND_CODE]` retry affordance & `RepoErrorRecovery` disconnect:** Out of scope for `#14429`.

## Technical Considerations

- **Architecture & C4 verification (Phase 2.10):** Extends ADR-350's already-accepted S3/G10 design with no new tenancy/trust boundary, external actor, external system, or data store. Read `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` — all involved actors (`founder`), containers (`platform.webapp.dashboard`, `platform.webapp.api`, `platform.infra.supabase`), and external systems (`github`, `sentry`) are already modeled, and `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13. No ADR or C4 edit required.
- **GDPR / Compliance Gate (Phase 2.7):** Executed `soleur:gdpr-gate` (corpus 15 days stale, within 30d window). Zero Critical (`GDPR-Art-9`) and zero Important findings across `app/api/kb/tree/route.ts`, `app/api/kb/sync/route.ts`, and `app/api/kb/file/[...path]/route.ts`. Applied both `Suggestion` data-minimization refinements: (1) omit `installationId` from `mirrorWarnWithDebounce` on `"unknown"` in `lib/repo-status.ts` (emit `{ state: "unknown" }` only), and (2) guard `c4-writer.ts` `rerenderAndCommit` `resync` error mirror against `"installation_not_bound"` as well as `writeC4Diagram`.
- **Security & Fail-Closed Guarantee:** `assertCustomerInstallationBound`, `assertWorkspaceBound`, `assertActiveWorkspaceBound`, `isAllowedCustomerInstallationAccount`, and webhook/session/mint gates remain unchanged and fail-closed on `"unbound"`, `"unknown"`, and credential errors. Client responses carry only booleans (`connectionNotEligible`) and closed enum strings (`"installation_not_bound"`), never installation IDs, account IDs, binding record IDs, or private repo names.
- **Performance:** `isCustomerInstallationBound` caches `"bound"` for 10 minutes and `"unbound"` for 60 seconds with `inFlight` coalescing, so normal Settings and KB loads hit the in-memory cache (0 extra GitHub RTTs on steady state). Non-solo `GET /api/kb/tree` adds at most one indexed `workspace_members` primary-key lookup.
- **NFRs (`knowledge-base/engineering/architecture/nfr-register.md`):** Preserves NFR-001/NFR-033 (structured logging & PII-free telemetry), NFR-011 (automated Vitest coverage), NFR-024/NFR-030 (workspace membership & RLS boundaries), and NFR-034 (zero new dependencies).
- **Next.js 16 / React 19 boundaries (`soleur:nextjs-react`):** No new routes or Server Functions (`"use server"`). Existing `"use client"` boundaries (`reconnect-notice.tsx`, `project-setup-card.tsx`, `kb-desktop-layout.tsx`, `kb-mobile-layout.tsx`, `kb/layout.tsx`, `kb-sync-status.tsx`, `use-kb-layout-state.tsx`) receive only serializable booleans and strings — never value-importing `lib/repo-status.ts` or `server/**`.
- **Sharp Edges:**
  - A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
  - `server/workspace-sync.ts` MUST keep `import type { KbSyncErrorClass }` (no runtime import of `session-sync.ts`) or `test/census-git-push-sites.test.ts` (`PUSH_FREE_MODULES`) will fail.
  - `ReconnectNotice` MUST NOT add any native `<button>` element (`scripts/check-button-primitive-sweep.sh` baseline = 52).
  - `ProjectSetupCard` MUST preserve `Set Up Project` literal and avoid Tailwind gray classes / `text-white` (`test/light-theme-tokenization.test.tsx`).

## User-Brand Impact

- **If this lands broken, the user experiences:** Suspended or offboarded workspace owners either receive no visible explanation in Settings/KB (or see a contradictory green `Connected` pill / trapped card with `Disconnect` hidden), or — if transient GitHub `"unknown"` responses trigger the banner — active customers are falsely told to run Disconnect and lose unpublished local workspace files.
- **If this leaks, the user's workflow/metadata is exposed via:** Unintended disclosure of internal customer binding allowlists, account IDs, installation IDs, or non-public repository names in client JSON responses, UI copy, or Sentry payloads (prevented by returning only booleans, closed enum `error_class`, neutral copy, and omitting `installationId` from read-surface warnings).
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Execution/auth/binding enforcement (`assertCustomerInstallationBound`, `isAllowedCustomerInstallationAccount`) is already live and untouched, so this display/recovery notice and sync-error classification slice introduces no single-user breach or unauthorized write vector while still warranting trust protection against false-positive Disconnect guidance across affected cohorts.

## Observability

```yaml
liveness_signal:
  what: "Existing web-platform Sentry error/warning ingestion + Better Stack structured pino logs + cron-workspace-sync-health monitor, extended with debounced read-surface binding-check warnings (`repo-status-binding-unknown`, `repo-status-binding-error`) and typed `installation_not_bound` KB-sync audit rows"
  cadence: "per-request (5-minute constant-key debounce on read-surface warnings) and per-sync"
  alert_target: "Sentry web-platform project (eu.sentry.io) and Better Stack log drain"
  configured_in: "apps/web-platform/lib/repo-status.ts, apps/web-platform/server/workspace-sync.ts, apps/web-platform/server/github/customer-bindings.ts"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (`mirrorWarnWithDebounce` / `reportSilentFallback` from `@/server/observability`)"
  fail_loud: "Execution refusals mirror once per process as `feature:github-app op:customer-installation-not-bound`; read-surface `unknown` or unexpected throws emit debounced warnings `op:repo-status-binding-unknown` / `op:repo-status-binding-error`; unexpected `POST /api/kb/sync` errors continue emitting `feature:kb-route-helpers op:kb-sync.unexpected` with HTTP 500"

failure_modes:
  - mode: "GitHub API outage/timeout causes `isCustomerInstallationBound` to return `unknown` on Settings or KB read"
    detection: "Sentry warning layer (`mirrorWarnWithDebounce` with `feature: github-app`, `op: repo-status-binding-unknown`, 5-min constant-key debounce) + Better Stack structured logs"
    alert_route: "Sentry web-platform warning stream (non-paging; banner suppressed to avoid false-positive Disconnect)"
  - mode: "Misconfigured customer GitHub App credentials on read surface"
    detection: "Sentry error layer (`reportSilentFallback` from `appCredentials('customer')`, `feature: github-app`, `op: app-credentials-missing`) plus `op: repo-status-binding-error` for non-missing credential throws"
    alert_route: "Sentry web-platform error alerts"
  - mode: "Expected unbound customer installation triggers manual KB sync (`POST /api/kb/sync`) or background reconcile"
    detection: "Supabase audit-row layer (`users.kb_sync_history` row `{ ok: false, error_class: installation_not_bound }`) + Sentry refusal layer (existing once-per-process `op: customer-installation-not-bound` from `assertCustomerInstallationBound`; local `log.info` stays below `vector.toml` level-40 drain filter so zero duplicate `sync_failed` error pages or noisy Better Stack warn churn)"
    alert_route: "Sentry web-platform once-per-process refusal mirror (`op: customer-installation-not-bound`) + `users.kb_sync_history` audit trail"
  - mode: "DB error reading `workspace_members` in `resolveActiveWorkspace` during `GET /api/kb/tree`"
    detection: "Sentry error layer (existing `reportSilentFallback`, `feature: workspace-resolver`, `op: resolveActiveWorkspace.membership-probe`) failing closed to HTTP 503"
    alert_route: "Sentry web-platform error alerts"

logs:
  where: "Better Stack structured pino JSON drain for `warn`/`error` (`level >= 40` per `apps/web-platform/infra/vector.toml` `app_container_warn_filter`); `users.kb_sync_history` capped at 100 entries in Supabase"
  retention: "Better Stack configured retention (30 days); `users.kb_sync_history` capped at 100 entries in Supabase"

discoverability_test:
  command: grep -rn -e 'repo-status-binding-unknown' -e 'ERROR_CLASS_INSTALLATION_NOT_BOUND' -e 'customer-installation-not-bound' apps/web-platform/lib/repo-status.ts apps/web-platform/server/workspace-sync.ts apps/web-platform/server/github/customer-bindings.ts
  expected_output: "repo-status-binding-unknown"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14429] Add the deferred G10 not-eligible `ReconnectNotice` variant." | Phase 1 (`lib/repo-status.ts`), Phase 2 (`api/kb/tree/route.ts`, `settings/page.tsx`), Phase 3 (`reconnect-notice.tsx`, `project-setup-card.tsx`, `settings-content.tsx`, `kb-context.tsx`, `use-kb-layout-state.tsx`, `kb/layout.tsx`, `kb-desktop-layout.tsx`, `kb-mobile-layout.tsx`), wireframe `not-eligible-reconnect-banner.pen` | mapped |
| 2 | "[brief] plus KB-sync error_class if warranted by the codebase" | Phase 1 (`server/session-sync.ts`, `server/workspace-sync.ts`), Phase 2 (`api/kb/file/[...path]/route.ts`, `server/c4-writer.ts`, `workspace-reconcile-on-push.ts`, `cron-workspace-sync-health.ts`), Phase 3 (`kb-sync-status.tsx`) | mapped |
| 3 | "[issue #14429] Direct users to Settings → Disconnect → Connect and preserve the fail-closed binding gate; do not implement the cut G1 rebind path." | Phase 3 (`reconnect-notice.tsx` neutral copy + `<NavLink href="/dashboard/settings#project">`, zero `useReconnect` in not-eligible mode), Non-Goals (cut G1), AC1–AC6, AC9 | mapped |
| 4 | "[brief] without hiding Disconnect in Settings" | Phase 3 (`project-setup-card.tsx` keeps `<DisconnectRepoDialog>` and `<HeldFilesNotice>` visible while rendering not-eligible `ReconnectNotice` and amber `Not enabled` pill), Phase 2 (`settings/page.tsx` sets `heldRoute="unavailable"` when not-eligible), AC3 | mapped |
| 5 | "[brief] Keep public PRs, issues, and committed files neutral (never write historical binding counts, private binding identifiers, or non-public repo names into public text). Do not widen DOGFOOD_ACCOUNT_IDS. Do not modify docs/legal/* or P-4." | Technical Considerations, Non-Goals, AC10, wireframe uses synthetic `acme/product-app` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/lib/repo-status.ts` (`resolveRepoConnectionState`) | Asks 1, 3, 4 | asked |
| `apps/web-platform/app/api/kb/tree/route.ts` & `server/workspace-resolver.ts` | Asks 1, 3 | asked |
| `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx` | Asks 1, 4 (`heldRoute="unavailable"` prevents Disconnect held-file catch-22) | asked |
| `apps/web-platform/components/repo/reconnect-notice.tsx` | Asks 1, 3, 4, 5 | asked |
| `apps/web-platform/components/settings/settings-content.tsx` & `project-setup-card.tsx` | Asks 1, 3, 4 | asked |
| `apps/web-platform/components/kb/{kb-context,kb-desktop-layout,kb-mobile-layout,kb-mobile-page-header}.tsx`, `hooks/use-kb-layout-state.tsx`, `app/(dashboard)/dashboard/kb/layout.tsx` | Asks 1, 3 | asked |
| `apps/web-platform/server/session-sync.ts`, `server/workspace-sync.ts`, `components/kb/kb-sync-status.tsx` | Ask 2 ("plus KB-sync error_class if warranted by the codebase") | asked |
| `apps/web-platform/app/api/kb/file/[...path]/route.ts`, `server/c4-writer.ts`, `server/inngest/functions/{workspace-reconcile-on-push,cron-workspace-sync-health}.ts` | — | inferred — justification: widening `KbSyncErrorClass` (`cq-union-widening-grep-three-patterns`) requires guarding all sibling `syncWorkspace` callers so `errorClass: "installation_not_bound"` does not double-capture expected binding refusals to Sentry |
| `knowledge-base/product/design/settings/not-eligible-reconnect-banner.pen` & 4 PNG screenshots | — | inferred — justification: mandatory UI-surface wireframe deliverable enforced by `wg-ui-feature-requires-pen-wireframe` and `deepen-plan` Phase 4.9 |
| Test files (`apps/web-platform/test/**`, 18 files) | — | inferred — justification: TDD coverage (`cq-write-failing-tests-before`) and mock updates for `resolveRepoConnectionState` / `customer-bindings` (`2026-06-01-pure-to-server-import-derivation-breaks-route-tests.md`) |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 43 (38 edited in `apps/web-platform`: 20 production + 18 test files; 5 created wireframe artifacts in `knowledge-base/product/design/settings/`) | Estimated changed lines: ~620
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — file count (43) exceeds the 25-file advisory heuristic solely because 18 of the 38 edits are paired test/mock files and 5 are already-committed `.pen`/PNG design artifacts; production code spans 20 tightly coupled small edits (~330 lines) across one coherent feature in `apps/web-platform` that should ship atomically so the UI banner and KB-sync `error_class` cannot drift.

## Acceptance Criteria

- [ ] **AC1 — Orthogonal connection state derivation (`apps/web-platform/lib/repo-status.ts` `resolveRepoConnectionState`):** Returns `{ needsReconnect: false, connectionNotEligible: true }` ONLY when `repoStatus === "ready"`, resolved `installationId != null`, and `isCustomerInstallationBound(effectiveId) === "unbound"`. Returns `{ needsReconnect: true, connectionNotEligible: false }` when `repoStatus === "ready"` and resolved `installationId == null`. Returns `{ needsReconnect: false, connectionNotEligible: false }` on non-ready status, `"bound"`, transient `"unknown"` (emitting debounced `op: "repo-status-binding-unknown"` without `installationId`), `AppCredentialsMissingError` (no duplicate Sentry mirror), and unexpected errors (emitting debounced `op: "repo-status-binding-error"`). Existing `repoNeedsReconnect` and `resolveNeedsReconnect` exports remain unchanged.
- [ ] **AC2 — Not-eligible `ReconnectNotice` variant (`apps/web-platform/components/repo/reconnect-notice.tsx`):** Supports discriminated `mode?: "missing-installation" | "not-eligible"` with zero `useReconnect` calls and zero native `<button>` elements in `"not-eligible"` mode (`NATIVE_BUTTON_BASELINE=52` stays green). `variant="banner"` renders neutral copy matching `INSTALLATION_NOT_BOUND_SESSION_MESSAGE` and a `<NavLink href="/dashboard/settings#project">Open Settings</NavLink>`. `variant="card"` renders zero inline button/link and audience-appropriate neutral copy (`owner` directs to Disconnect below; `member` names `ownerLabel` / `"your workspace owner"`; `unknown` advises reloading).
- [ ] **AC3 — Settings preserves Disconnect and held-file safety (`apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx`, `components/settings/settings-content.tsx`, `components/settings/project-setup-card.tsx`):** When `connectionNotEligible` is `true` and `!needsReconnect`, `ProjectSetupCard` (1) replaces the green `Connected` pill with an amber `Not enabled` pill for both owner and member views, (2) renders `<ReconnectNotice variant="card" mode="not-eligible" />` for owners while keeping repo name, last-synced date, `HeldFilesNotice` (with `heldRoute="unavailable"` from `SettingsPage`), and `<DisconnectRepoDialog>` visible and functional, (3) renders read-only member / unknown-role notice with zero controls when `!isOwner`, (4) exposes `id="project"` on the section, and (5) matches `knowledge-base/product/design/settings/not-eligible-reconnect-banner.pen` frames `VZors` and `C6K2HD`.
- [ ] **AC4 — KB banner surfacing, role gating, mobile header parity, and search preservation (`apps/web-platform/server/workspace-resolver.ts`, `app/api/kb/tree/route.ts`, `hooks/use-kb-layout-state.tsx`, `components/kb/kb-context.tsx`, `components/kb/kb-mobile-page-header.tsx`, `app/(dashboard)/dashboard/kb/layout.tsx`, `components/kb/kb-desktop-layout.tsx`, `components/kb/kb-mobile-layout.tsx`):** `resolveActiveWorkspace` / `resolveActiveWorkspaceKbRoot` propagate `isOwner: boolean` from the existing `workspace_members` query (`true` on solo, `role === "owner"` on team). `GET /api/kb/tree` calls `resolveRepoConnectionState` once (zero duplicate `resolveInstallationId` RPCs) and returns additive `connectionNotEligible: boolean` for solo and team owners (`false` for non-owner members). KB desktop, mobile, and empty-state layouts render `<ReconnectNotice variant="banner" mode="not-eligible" />` when `connectionNotEligible && !needsReconnect` (gated on `!loading && !error` in `kb/layout.tsx`), and `KbMobilePageHeader` renders the amber `Not enabled` pill matching wireframe frames `DAKyr` and `h2oFw`, while keeping local KB reading and `CommandPalette` doc search unblocked.
- [ ] **AC5 — Typed KB-sync `error_class: "installation_not_bound"` (`apps/web-platform/server/session-sync.ts`, `server/workspace-sync.ts`, `app/api/kb/sync/route.ts`, `components/kb/kb-sync-status.tsx`):** `KbSyncErrorClass` includes `ERROR_CLASS_INSTALLATION_NOT_BOUND = "installation_not_bound"` in `server/session-sync.ts` (and a local typed constant in push-free `server/workspace-sync.ts`). `classifyGitSyncError` classifies `isInstallationNotBoundError` as `"installation_not_bound"`; `syncWorkspace` (`syncLockedInner` and `selfHealNonFastForward`) logs at `log.info` (zero `log.error` and zero `reportSilentFallback`) and returns `{ ok: false, error, errorClass: "installation_not_bound" }` while keeping `workspace-sync.ts` free of any runtime import of `session-sync.ts`. `POST /api/kb/sync` appends the typed row and returns HTTP 200 `{ ok: false, at, error_class: "installation_not_bound" }`. `KbSyncStatus` renders `"Connection not enabled"` (`variant: "desync"`) for `error_class === "installation_not_bound"` and refreshes the tree/banner via `onSynced`.
- [ ] **AC6 — Sibling `syncWorkspace` caller Sentry guards (`apps/web-platform/app/api/kb/file/[...path]/route.ts`, `server/c4-writer.ts`, `server/inngest/functions/workspace-reconcile-on-push.ts`, `server/inngest/functions/cron-workspace-sync-health.ts`):** Every sibling caller guards `errorClass === "installation_not_bound"` so expected binding refusals never trigger duplicate `Sentry.captureException` or `reportSilentFallback` pages.
- [ ] **AC7 — Fail-closed binding gate & no G1 rebind:** `assertCustomerInstallationBound`, `assertWorkspaceBound`, `assertActiveWorkspaceBound`, `isAllowedCustomerInstallationAccount`, and `useReconnect` / `POST /api/repo/detect-installation` remain unchanged; no G1 rebind path is implemented.
- [ ] **AC8 — Constraints & neutrality verified:** `git diff --quiet origin/main...HEAD -- docs/legal/ knowledge-base/legal/ apps/web-platform/server/github/customer-bindings.ts` exits `0` (zero edits to `DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, or `P-4`); zero historical binding counts, private binding identifiers, or non-public repo names appear in any committed file or PR text.
- [ ] **AC9 — Quality, type, lint, boundary, and guard checks pass:** `(cd apps/web-platform && npx next typegen && npm run typecheck && npm run lint && npm run build && bash scripts/constraint-gates.sh && bash scripts/check-button-primitive-sweep.sh)` and all affected Vitest unit/component/route/guard suites pass with zero regressions.

## Domain Review

**Domains relevant:** Engineering, Product, Marketing

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled on all five technical forks (`T1`–`T5`) via binding CTO rulings recorded in `knowledge-base/project/specs/feat-one-shot-14429-not-eligible-reconnect-banner/decision-challenges.md`: orthogonal `connectionNotEligible` boolean derived once in `resolveRepoConnectionState` (T1); read surfaces show banner only on `"unbound"`, never `"unknown"` or credential errors while keeping execution gates 100% fail-closed (T2); solo + team owners get KB banner, non-owner members get read-only Settings notice and no KB dead-end (T3); typed `ERROR_CLASS_INSTALLATION_NOT_BOUND` in `KbSyncErrorClass` / `workspace-sync.ts` with HTTP 200 `/api/kb/sync` and Sentry deduplication across all sibling callers (T4); discriminated `mode` union on `ReconnectNotice` with `<NavLink>` CTA in KB banner, zero inline CTA in Settings card, and amber `Not enabled` pill alongside visible `DisconnectRepoDialog` (T5).

### Marketing (CMO)

**Status:** reviewed
**Assessment:** Verified canonical refusal copy (`INSTALLATION_NOT_BOUND_SESSION_MESSAGE`) and surface-contextual Settings/KB/member variants comply with `knowledge-base/marketing/brand-guide.md` (`## Voice`: honest, actionable, plain language, zero internal jargon, zero banned minimizers). Confirmed `soleur:marketing:copywriter` is not needed for this constrained in-app error notice.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead
**Skipped specialists:** soleur:marketing:copywriter (CMO and CPO independently confirmed canonical `INSTALLATION_NOT_BOUND_SESSION_MESSAGE` already complies with `brand-guide.md` and no persuasive/marketing copy is introduced)
**Pencil available:** yes

#### Findings

- **CPO:** Confirmed alignment with `#13980` Wave 3B / Roadmap Row `4.0`, sized as Small (hours) bridge cleanly inheritable by Wave 4 Figma V1, set `brand_survival_threshold: aggregate pattern`, and flagged flow constraints F1–F7 (never trigger Disconnect on `"unknown"`, replace green `Connected` pill, honest `KbSyncStatus` label, preserve `HeldFilesNotice` + `DisconnectRepoDialog`, keep `CommandPalette` unblocked).
- **SpecFlow:** Mapped all 4 surfaces and role × state permutations; surfaced P0 `heldFiles > 0` catch-22 (resolved by passing `heldRoute="unavailable"` in `SettingsPage` when `connectionNotEligible`), P0 team-owner KB blindness & non-owner dead-end (resolved via T3), P1 Settings anchor (`#project`), and P2 warm-SWR `!loading && !error` gating in `kb/layout.tsx`.
- **UX Design Lead (`ux-design-lead`):** Generated and verified committed `.pen` wireframe `knowledge-base/product/design/settings/not-eligible-reconnect-banner.pen` (`51,615` bytes, 4 top-level frames `VZors`, `C6K2HD`, `DAKyr`, `h2oFw`, zero layout issues, `fileToken` stripped, post-save gate passed) and 4 high-resolution 3× PNG exports (`08-` through `11-` under `knowledge-base/product/design/settings/screenshots/`). Headless pipeline mode: wireframes ready for async review at `knowledge-base/product/design/settings/screenshots/`.

## Test Scenarios

- **TS1 (`unit` — `resolveRepoConnectionState`):** Given `repoStatus === "ready"` and a non-null `installationId`, when `isCustomerInstallationBound` returns `"unbound"`, then it returns `{ needsReconnect: false, connectionNotEligible: true }`.
- **TS2 (`unit` — `resolveRepoConnectionState` fail-safe on `"unknown"` & credential errors):** Given `repoStatus === "ready"` and a non-null `installationId`, when `isCustomerInstallationBound` returns `"unknown"`, then it returns `{ needsReconnect: false, connectionNotEligible: false }` and emits debounced `mirrorWarnWithDebounce` with `op: "repo-status-binding-unknown"` and no `installationId`; when it throws `AppCredentialsMissingError`, then it returns `{ needsReconnect: false, connectionNotEligible: false }` with zero additional Sentry calls; when it throws an unexpected error, then it returns `{ needsReconnect: false, connectionNotEligible: false }` and emits `op: "repo-status-binding-error"`.
- **TS3 (`unit` — `resolveRepoConnectionState` missing-install & non-ready):** Given `repoStatus === "ready"` and `installationId == null` with `resolveInstallationId` returning `null`, then it returns `{ needsReconnect: true, connectionNotEligible: false }` without calling `isCustomerInstallationBound`; given `repoStatus === "not_connected"` / `"cloning"` / `"error"`, then both flags are `false`.
- **TS4 (`unit` — `ReconnectNotice` not-eligible banner & card):** Given `mode="not-eligible"` and `variant="banner"`, when rendered, then it displays neutral Settings → Disconnect → Connect copy and an `Open Settings` link targeting `/dashboard/settings#project`, renders zero `<button>` elements, and never calls `useReconnect`. Given `mode="not-eligible"` and `variant="card"`, when rendered for `audience="owner"`, `"member"` (with and without `ownerLabel`), and `"unknown"`, then each renders its exact neutral copy with zero buttons and zero links.
- **TS5 (`unit` — `ProjectSetupCard` preserves Disconnect & held-file notice):** Given `repoStatus="ready"`, `repoUrl`, `needsReconnect={false}`, `connectionNotEligible={true}`, `isOwner={true}`, `heldFiles={2}`, `heldRoute="unavailable"`, when rendered, then it renders the amber `Not enabled` pill (not `Connected`), the owner not-eligible `ReconnectNotice`, `HeldFilesNotice`, and the `Disconnect` trigger (`DisconnectRepoDialog`), with no `Reconnect` button. Given `needsReconnect={true}` and `connectionNotEligible={true}`, `needsReconnect` wins and only one notice renders.
- **TS6 (`unit` — `ProjectSetupCard` non-owner member & unknown role):** Given `isOwner={false}`, `connectionNotEligible={true}`, `ownerLabel="Acme"`, when rendered, then it renders the amber `Not enabled` pill and the member not-eligible notice naming `Acme`, with zero Connect/Disconnect/Reconnect buttons. Given `isOwner={false}` and `heldAudience="unknown"`, it renders the reload notice with zero buttons.
- **TS7 (`integration` — `SettingsPage` `heldRoute` override):** Given `resolveRepoConnectionState` returns `{ needsReconnect: false, connectionNotEligible: true }` and `kb_sync_held_files = 2`, when `SettingsPage` renders, then `resolveCcGithubPushRoute` is NOT called and `SettingsContent` receives `connectionNotEligible={true}` and `heldRoute="unavailable"`.
- **TS8 (`integration` — `GET /api/kb/tree` role & binding matrix):** Given a solo owner with an `"unbound"` installation, `GET /api/kb/tree` calls `resolveInstallationId` at most once and returns `{ needsReconnect: false, connectionNotEligible: true }`. Given a team workspace owner (`access.isOwner === true` via `workspace_members.role === "owner"`) with an `"unbound"` installation, it returns `{ lastSync: null, needsReconnect: false, connectionNotEligible: true }`. Given a team non-owner member (`access.isOwner === false`), it returns `connectionNotEligible: false`. Given a DB error reading `workspace_members` in `resolveActiveWorkspace`, `GET /api/kb/tree` fails closed with HTTP 503 and mirrors via `resolveActiveWorkspace.membership-probe`.
- **TS9 (`unit` — KB layouts & `CommandPalette`):** Given `connectionNotEligible: true` and `needsReconnect: false`, `KbDesktopLayout`, `KbMobileLayout`, and `KbLayout` (`EmptyState`) render the not-eligible banner with `Open Settings`; `KbLayout` suppresses it during `loading` and `error` (`not-found`, `workspace-not-ready`); `CommandPalette` keeps local KB doc search unblocked.
- **TS10 (`unit` — `syncWorkspace` & `POST /api/kb/sync` `installation_not_bound`):** Given `gitWithInstallationAuth` throws `InstallationNotBoundError` (in initial pull or self-heal fetch), when `syncWorkspace` runs, then it returns `{ ok: false, error, errorClass: "installation_not_bound" }`, logs at `log.info`, and emits zero `log.error` / `reportSilentFallback`. When `POST /api/kb/sync` receives `errorClass: "installation_not_bound"`, it appends `{ ok: false, error_class: "installation_not_bound" }` and returns HTTP 200 `{ ok: false, at, error_class: "installation_not_bound" }`.
- **TS11 (`unit` — `KbSyncStatus` chip & refresh loop):** Given `lastSync` has `{ ok: false, error_class: "installation_not_bound", ... }`, `KbSyncStatus` renders `"Connection not enabled"` with warning styling; clicking `"Sync now"` on HTTP 200 `{ ok: false, error_class: "installation_not_bound" }` still calls `onSynced`.
- **TS12 (`unit` — sibling `syncWorkspace` callers & repo guards):** Given `syncWorkspace` returns `{ ok: false, errorClass: "installation_not_bound" }`, `app/api/kb/file/[...path]/route.ts`, `server/c4-writer.ts` (save & rerender), `workspace-reconcile-on-push.ts`, and `cron-workspace-sync-health.ts` emit zero `Sentry.captureException` / `reportSilentFallback` calls. Existing guard tests (`button-primitive-sweep`, `light-theme-tokenization`, `census-git-push-sites`, `workspace-sync-no-pre-self-heal-error-mirror`, `sentry-kb-sync-silent-failure-alert-op-contract`, `github-app-kind-isolation`, `customer-dpa-register-parity`) all pass.

## Dependencies & Risks

- **Mock fan-out risk (`2026-06-01-pure-to-server-import-derivation-breaks-route-tests.md`):** Because `resolveRepoConnectionState` dynamically imports `@/server/github/customer-bindings`, existing tests (`test/api/kb-tree.test.ts`, `test/settings-page-held-files.test.tsx`, `test/settings-page-server-oauth.test.tsx`) must mock `isCustomerInstallationBound` / `resolveRepoConnectionState` explicitly so tests never fail with `AppCredentialsMissingError` or unexpected live fetches.
- **Push-free module boundary risk (`test/census-git-push-sites.test.ts`):** Importing `ERROR_CLASS_INSTALLATION_NOT_BOUND` as a runtime value from `session-sync.ts` into `workspace-sync.ts` would fail the `PUSH_FREE_MODULES` census; mitigated by keeping `import type { KbSyncErrorClass }` and a local typed literal in `workspace-sync.ts`.
- **Button ratchet risk (`scripts/check-button-primitive-sweep.sh`):** Adding any native `<button>` exceeds `NATIVE_BUTTON_BASELINE=52`; mitigated by using `<NavLink>` for KB banner CTA and zero buttons in the Settings not-eligible card.
- **Accepted transient-outage residual on manual `POST /api/kb/sync`:** `InstallationNotBoundError` intentionally does not carry `"unbound"` vs `"unknown"`, and `customer-bindings.ts` / `installation-errors.ts` are untouched per AC7/AC8. If GitHub returns a transient `"unknown"` during manual `POST /api/kb/sync`, `syncWorkspace` classifies it as `"installation_not_bound"` (`KbSyncStatus` shows `"Connection not enabled"`) while the G10 banner stays suppressed; clicking `"Sync now"` after recovery writes `{ ok: true }` and clears the chip.
- **No external dependencies or migrations:** Zero schema changes, zero lockfile changes, zero infra changes.

## References & Research

- Issue: `#14429` (`Ref #13980`)
- Preceding ADR & PRs: `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`, PR `#14517` (`#14422`), Wave 3B PR 2 plan (`knowledge-base/project/plans/archive/20261221-113833-2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md`), `#4712` plan (`knowledge-base/project/plans/archive/20261013-032858-2026-06-01-feat-kb-sync-reconnect-affordance-and-stale-heuristic-plan.md`)
- Wireframe & screenshots: `knowledge-base/product/design/settings/not-eligible-reconnect-banner.pen`, `knowledge-base/product/design/settings/screenshots/08-not-eligible-project-setup-card-owner.png` through `11-not-eligible-kb-banner-mobile.png`
- Decisions ledger: `knowledge-base/project/specs/feat-one-shot-14429-not-eligible-reconnect-banner/decision-challenges.md`
