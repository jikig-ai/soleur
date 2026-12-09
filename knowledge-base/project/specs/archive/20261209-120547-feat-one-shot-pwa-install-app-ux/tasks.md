---
feature: feat-one-shot-pwa-install-app-ux
plan: knowledge-base/project/plans/2026-12-09-fix-pwa-install-app-placement-and-dismiss-plan.md
wireframe: knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen
date: 2026-12-09
---

# Tasks: Relocate PWA Install App Controls & Add Dismiss Button

## Phase 1: Failing Tests First (RED)

- [x] 1.1 Update `apps/web-platform/test/components/pwa/pwa-controls.test.tsx`
  - [x] 1.1.1 Add `localStorage.clear()` to `beforeEach` and `afterEach`
  - [x] 1.1.2 Add unit tests for Install `X` dismiss button (`aria-label="Dismiss install prompt"`), `localStorage` persistence (`soleur:pwa-install-dismissed = "1"`), and zero flash when already dismissed while `watchInstallPrompt` still attaches
  - [x] 1.1.3 Add unit tests for `handleInstall()` synchronous double-click lock (`installingRef`) and `try/finally` cleanup on rejected `prompt()` (without writing `soleur:pwa-install-dismissed`)
  - [x] 1.1.4 Add unit tests for `appinstalled` hiding the Install strip without stealing focus from a focused `<textarea>`
  - [x] 1.1.5 Add unit tests for throwing `window.localStorage` / `window.sessionStorage` getters and `getItem`/`setItem` methods degrading gracefully without aborting SW/install watchers
  - [x] 1.1.6 Add unit tests for priority single-slot co-occurrence (`Update available` > `Install app`, dismissing Update reveals queued Install without touching `soleur:pwa-install-dismissed`)
  - [x] 1.1.7 Add unit tests for in-flow non-fixed rendering (`data-testid="pwa-controls"`, `aria-live="polite"`, 0px idle wrapper with no `fixed`/`bottom-`/`z-40`/`px-`/`border-` classes) and guarded focus restoration to `#main-content`
- [x] 1.2 Add `"components/pwa/pwa-controls.tsx"` to `SURFACE_GROUPS` in `apps/web-platform/test/light-theme-tokenization.test.tsx`

## Phase 2: Core Implementation (GREEN)

- [x] 2.1 Update `apps/web-platform/app/(dashboard)/dashboard-shell.tsx`
  - [x] 2.1.1 Remove `<PwaControls />` from the bottom of the root flex container
  - [x] 2.1.2 Wrap `<div inert={drawerOpen || undefined} className="shrink-0"><PwaControls /></div>` and `<main id="main-content" ...>` inside `<div className="flex min-h-0 min-w-0 flex-1 flex-col">`
  - [x] 2.1.3 Add `min-h-0` and `focus:outline-none` to `<main id="main-content">` while preserving `inert={drawerOpen || undefined}` directly on `<main>` and keeping `<TourProvider>` outside `inert`
- [x] 2.2 Update `apps/web-platform/components/pwa/pwa-controls.tsx`
  - [x] 2.2.1 Add `INSTALL_DISMISSED_KEY = "soleur:pwa-install-dismissed"` and `safeStorageGet`/`safeStorageSet` helpers that resolve `window.localStorage`/`window.sessionStorage` inside `try/catch`
  - [x] 2.2.2 Add `containerRef`, `mountedRef` (StrictMode-safe), `installDismissedRef`, `installingRef`, `installing` state, and guarded `restoreFocusToMain()` (`insideControls || lostToBody`)
  - [x] 2.2.3 Always attach `watchInstallPrompt` when `!isStandalone()` (even if `installDismissedRef.current` is true) so `preventDefault()` suppresses Chromium's native mini-infobar; ignore `onCapture` when dismissed
  - [x] 2.2.4 Replace `fixed inset-x-0 bottom-[...] z-40` with in-flow `<div ref={containerRef} data-testid="pwa-controls" aria-live="polite" className="shrink-0">` (`0px` height when empty)
  - [x] 2.2.5 Implement priority single-slot utility strips (`Update available` > `Install app` > `iOS A2HS`) on `bg-soleur-bg-surface-1` matching `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen`, with `44×44` (`min-h-11 min-w-11`) ghost `X` button (`aria-label="Dismiss install prompt"`) on Install bar, `px-3 py-2 min-h-11` action buttons, and no inline `style={{ background }}` override
  - [x] 2.2.6 Guard `handleInstall()` with `installingRef` + `try/finally` cleanup and call `restoreFocusToMain()` on explicit user dismiss/install actions only (never on passive `appinstalled`)
  - [x] 2.2.7 Preserve `watchUpdateAcceptance()` strictly before `postSkipWaiting(waiting)` (`#7084`) and keep all buttons on `@/components/ui/button` (ADR-255)

## Phase 3: Browser Layout E2E & Verification

- [x] 3.1 Create `apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts` (authenticated Playwright project, with `// pyramid-justified:` header)
  - [x] 3.1.1 Desktop Chat (`1280×800`): await `[data-testid="pwa-controls"]` attached, dispatch cancelable `beforeinstallprompt` (assert `defaultPrevented === true`), assert Install strip sits above `#main-content` and right of `<aside>` with 0px intersection against `<ChatInput>` composer and Chat `<header>`, composer stays within viewport, and `X` dismiss collapses height to `0px` and persists across reload
  - [x] 3.1.2 Mobile Chat (`375×812` and `390×844`): assert `scrollWidth <= viewport.width`, `>= 44px` touch targets on action and dismiss buttons, 0px overlap with `<ChatInput>` and mobile top bar, and opening hamburger drawer marks both the `PwaControls` slot wrapper and `#main-content` as `inert`
  - [x] 3.1.3 Desktop Dashboard (`1280×800`, dark + light themes via `soleur:theme` initScript): assert Install strip renders cleanly above `#main-content` and collapses to `0px` on dismiss
- [x] 3.2 Run full verification suite
  - [x] 3.2.1 `bunx vitest run test/components/pwa/pwa-controls.test.tsx test/light-theme-tokenization.test.tsx test/mobile-rail-collapse-leak.test.tsx test/components/button-primitive-sweep.test.ts` (from `apps/web-platform`)
  - [x] 3.2.2 `./node_modules/.bin/tsc --noEmit` (from `apps/web-platform`)
  - [x] 3.2.3 Playwright E2E run on `e2e/nav-states-pwa-controls.e2e.ts`
