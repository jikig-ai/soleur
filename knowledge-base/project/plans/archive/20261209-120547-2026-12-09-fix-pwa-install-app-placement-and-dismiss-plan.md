---
title: "fix: relocate PWA install app controls off chat composer and add dismiss button"
type: fix
date: 2026-12-09
slug: fix-pwa-install-app-placement-and-dismiss
branch: feat-one-shot-pwa-install-app-ux
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
deepened_on: 2026-12-09
---

# fix: relocate PWA install app controls off chat composer and add dismiss button

> Spec note: No pre-existing `spec.md` with `lane:` existed on this branch — defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** Proposed Solution, Technical Approach & Implementation Phases, Files to Create, Scope Check, Acceptance Criteria, Test Scenarios
**Research agents used:** CTO Technical Ruling (`soleur:engineering:cto`), CPO Product Reviewer (`soleur:product:cpo`), SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`), UX Design Lead (`soleur:product:design:ux-design-lead`), Deepen & Review Panelist (React/Next.js/Playwright/Tailwind v4/Simplicity audit)

### Key Improvements

1. **Authenticated Playwright project routing:** Renamed E2E spec to `apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts` so `playwright.config.ts` (`authenticated` project `**/nav-states-*.e2e.ts`) runs it authenticated without config edits; added `data-testid="pwa-controls"` to avoid strict-mode collisions (`<main>` ×2, `[aria-live="polite"]` ×3 on `/dashboard/chat/new`) and eliminate hydration races before dispatching synthetic `beforeinstallprompt`.
2. **Private-mode storage getter hardening:** Changed storage helpers to `safeStorageGet(kind: "local" | "session", key)` / `safeStorageSet(kind, key, value)` so resolving `window.localStorage` / `window.sessionStorage` itself runs inside `try/catch` (cookie-blocked browsers throw on the property getter before `.getItem`).
3. **Focus safety, synchronous double-click lock, and UA focus-ring suppression:** Guarded `restoreFocusToMain()` with `containerRef` + `mountedRef` (`insideControls || lostToBody`) so async `prompt()` completion and passive `appinstalled` events never steal focus from `<ChatInput>`; added `focus:outline-none` on `<main id="main-content">`; paired synchronous `installingRef` with `installing` state; simplified dismissal tracking to a single `installDismissedRef`.

### New Considerations Discovered

- `apps/web-platform/test/components/pwa/pwa-controls.test.tsx` previously cleared only `sessionStorage` in `beforeEach` — adding `localStorage.clear()` in both `beforeEach` and `afterEach` prevents persisted dismissal state from bleeding across tests.
- `SupportLauncher` FAB is flag-gated off in `e2e-auth` (`FLAG_SUPPORT` unset, fail-closed) — E2E asserts non-overlap conditionally when rendered AND unconditionally verifies the top-slot geometric invariant (`pwaBox.y + pwaBox.height <= mainBox.y + 1`) plus mobile `375×812` and `390×844` overflow checks.
- Verified with `@tailwindcss/node` v4.2.1 compilation that `border-soleur-border-emphasized/40` emits `color-mix(in oklab, ...)` dynamically across Solar Forge (dark) and Solar Radiance (light), and all 7 existing `DashboardShell` test suites remain unaffected by the flex-column wrapper.

## Overview

`PwaControls` (`apps/web-platform/components/pwa/pwa-controls.tsx`) is currently rendered inside `DashboardShell` (`apps/web-platform/app/(dashboard)/dashboard-shell.tsx`) using a viewport-fixed bottom-center container (`fixed inset-x-0 bottom-[calc(1rem+env(safe-area-inset-bottom))] z-40`). As reported by the founder and UX designer feedback (*"tu peux voir le bouton en bas sur la barre de dialogue, mais il est partout sur soleur, fixe en bas"*), this causes two linked usability defects across all authenticated dashboard routes:

1. **Bottom-overlay collision everywhere, peaking on Chat:** The floating `"Install app"` pill (and its sibling `"Update available"` pill and iOS `"Add to Home Screen"` card) sits directly on top of the `<ChatInput>` composer box on `/dashboard/chat/*`, obscuring placeholder text and click targets, and floats fixed at the bottom across every other Soleur page, colliding with bottom content, bottom sheets (`z-40`), `Jump to latest`, and the bottom-right `SupportLauncher` FAB (`z-50`).
2. **No dismiss affordance on Install App:** Despite the JSDoc in `pwa-controls.tsx` stating that each affordance is independently dismissible, the `"Install app"` button renders with no `X` close icon and no dismissal persistence.

This plan relocates `PwaControls` into a compact, in-flow top utility region inside a right-column flex wrapper directly above `<main>` in `DashboardShell`, enforces priority single-slot rendering (`Update available` > `Install app` > `iOS A2HS`) with `0px` height when idle or standalone, adds a `44×44` ghost `X` close button (`aria-label="Dismiss install prompt"`) backed by `localStorage` (`soleur:pwa-install-dismissed = "1"`), hardens storage and `installPrompt.prompt()` error paths, and restores keyboard focus cleanly on user-triggered dismissal.

## Research Insights

### Premise Validation (Phase 0.6)

- Verified `apps/web-platform/components/pwa/pwa-controls.tsx` exists on branch base: renders all three PWA affordances inside `fixed inset-x-0 bottom-[calc(1rem+env(safe-area-inset-bottom))] z-40 flex flex-col items-center gap-2 px-4`, and `showInstall` renders a bare `<Button variant="outlined">` with no close `X` icon.
- Verified `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` mounts `<PwaControls />` once at the dashboard shell root, alongside `<main id="main-content" className="flex-1 overflow-y-auto bg-soleur-bg-base" inert={drawerOpen || undefined}>` and `<SupportLauncher />` (`fixed bottom-[calc(1.25rem+env(safe-area-inset-bottom))] right-5 z-50`, outside `<main>` inside `<TourProvider>`).
- Checked ADR corpus:
  - `ADR-001-pwa-first-platform-architecture.md`: PWA installability across desktop and mobile remains a core platform requirement — the fix must preserve installability, not remove it.
  - `ADR-047-nav-context-band-outside-swap.md`: Primary sidebar footer unmounts on drilled routes (`chat`, `kb`, `settings`), collapses to `md:w-14` (56px) on desktop, and hides off-canvas on mobile — ruling out sidebar-footer placement.
  - `ADR-255-canonical-action-feedback-contract.md`: All interactive buttons must use `@/components/ui/button` (`Button` primitive, no raw `<button>` tags without `data-button-exempt`).
  - `ADR-259-field-rum-cwv-via-sentry-webvitals.md`: Field Core Web Vitals (LCP/INP/CLS/FCP/TTFB) are already wired in `apps/web-platform/sentry.client.config.ts` (`Sentry.browserTracingIntegration()` + `tracesSampler`).
- Checked legacy sibling: `apps/web-platform/components/chat/pwa-install-banner.tsx` exists as an unmounted legacy iOS-only component with its own isolated unit test (`test/pwa-install-banner.test.tsx`); `PwaControls` is the sole mounted PWA chrome owner.
- No external GitHub issue number cited in arguments; collision pre-check N/A.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (observable outcomes required):**
1. No PWA affordance (`Install app`, `Update available`, or `iOS A2HS`) ever overlaps the chat composer (`ChatInput`), `Jump to latest`, `SupportLauncher` FAB, chat header chips (`AutoRunChip`/`StatusIndicator`), mobile top bar, or scrollable page content on any `/dashboard/*` route or viewport (`375px`–`1440px`).
2. `h-full` dashboard children (`ChatLayout`/`ChatSurface`, `KbLayout`/`KbDesktopLayout`) fit the exact remaining viewport height below any active PWA utility bar without causing `<main>` to overflow or push the chat composer below the fold.
3. The `"Install app"` affordance displays a clear, accessible `X` close button (`aria-label="Dismiss install prompt"`, `>= 44×44px` touch target) whose click immediately hides the prompt and persists dismissal across reloads, navigation, and new tabs (`localStorage`).
4. When dismissed, idle, or running standalone, `PwaControls` occupies `0px` vertical height (zero layout shift, zero phantom border/padding) while keeping its `aria-live="polite"` region mounted when non-standalone.
5. Storage failures (private/restricted mode, including throwing `window.localStorage`/`window.sessionStorage` getters) and `installPrompt.prompt()` failures degrade gracefully without breaking service-worker update detection or leaving a stuck button.

**Cut List (mechanisms rejected before design):**
- *New Settings UI "Re-install PWA" entry point* -> buys post-dismissal re-discovery -> already covered natively by Chromium's omnibox/menu install icon (cut; noted as optional future enhancement).
- *30-day timestamp TTL serializer for dismissal* -> buys re-solicitation after 30 days -> not requested and adds date/NaN parsing complexity over a simple boolean `localStorage` flag `"1"` (cut per CTO Fork 2 ruling).
- *Per-route conditional hiding of `PwaControls` (e.g., hiding only on `/dashboard/chat`)* -> buys non-overlap on Chat -> leaves fixed bottom overlap on Dashboard/Inbox/Workstream/KB/Settings and contradicts UX feedback (*"il est partout sur soleur, fixe en bas"*) (cut; in-flow top utility strip solves every route structurally).
- *Dual `installDismissed` state + ref* -> buys mount-time skip -> redundant because `installPrompt` starts `null`; a single `installDismissedRef` prevents wasted re-renders and drift (cut during deepen-plan simplicity pass).

### Relevant Files & Codebase Patterns

- `apps/web-platform/app/(dashboard)/dashboard-shell.tsx`: root flex container `flex h-dvh flex-col md:flex-row`; mobile top bar `min-h-14 shrink-0 ... safe-top md:hidden`; backdrop `z-40`; sidebar `z-50` (mobile) / `md:relative md:z-30`; `<main id="main-content" tabIndex={-1} ref={mainRef} className="flex-1 overflow-y-auto bg-soleur-bg-base" inert={drawerOpen || undefined}>`; `<PwaControls />` currently mounted as a root flex sibling.
- `apps/web-platform/components/pwa/pwa-controls.tsx`: manages `standalone`, `waiting`, `installPrompt`, `showIosCard`, `updateDismissed`; calls `watchForUpdate`, `reloadOnControllerChange`, `watchUpdateAcceptance`, `postSkipWaiting`, `watchInstallPrompt`, `isStandalone`, `isIosSafari`.
- `apps/web-platform/lib/pwa/install.ts`: `watchInstallPrompt` calls `event.preventDefault()` on `beforeinstallprompt` and forwards the event to `onCapture`, and `appinstalled` to `onInstalled`.
- `apps/web-platform/lib/pwa/sw-update.ts`: `watchUpdateAcceptance` reports stuck SW reloads to Sentry (`feature: "pwa-update"`, `op: "accept-timeout"`).
- `apps/web-platform/components/ui/button.tsx` + `apps/web-platform/app/globals.css`: `.soleur-btn-pad` gives text buttons `px-6 py-3` under `@layer components`; caller utilities (`px-3 py-2 min-h-11`) override cleanly. Icon-only buttons (SVG children, no text) receive no base padding and take explicit `min-h-11 min-w-11`. `Button variant="ghost"` uses `hover:bg-soleur-bg-surface-2`; placing bars on `bg-soleur-bg-surface-1` ensures visible hover feedback in both themes.
- `apps/web-platform/components/chat/notification-prompt.tsx`: precedent for persisting optional browser-capability prompt dismissal in `localStorage` wrapped in `try/catch` and synchronous ref locking around async browser permission calls.
- `apps/web-platform/playwright.config.ts`: routes `**/nav-states-*.e2e.ts` to the `authenticated` project (`AUTH_PORT=3100`, `storageState: "e2e/.auth/user.json"`).
- `apps/web-platform/test/mobile-rail-collapse-leak.test.tsx`: explicitly asserts `main.hasAttribute("inert")` directly on `<main>` when mobile drawer opens — therefore `inert={drawerOpen || undefined}` MUST remain on `<main>` in addition to wrapping `<PwaControls />`.
- `apps/web-platform/test/light-theme-tokenization.test.tsx`: enforces `soleur-*` semantic token usage and bans hardcoded Tailwind gray/white classes on listed surfaces.

### Institutional Learnings Applied

- `knowledge-base/project/learnings/2026-07-23-mobile-pwa-phase-1-rehype-tuple-typing-and-floating-pill-anchor.md`: `h-full` beats `calc(100dvh - bar)` for slot-filling surfaces inside a definite-height (`h-dvh`) flex column; floating elements with fixed bottom offsets invariably collide with growable composers.
- `knowledge-base/project/learnings/2026-07-23-pwa-sw-lifecycle-and-brick-recovery.md`: Keep `<div aria-live="polite">` always mounted (empty) before dynamic children appear so screen readers announce newly inserted notices; preserve `hadController` guard and `watchUpdateAcceptance` ordering before `postSkipWaiting`.
- `knowledge-base/project/learnings/2026-07-23-mobile-responsive-dual-render-and-tablist-a11y.md`: Always read `localStorage`/`sessionStorage` inside `useEffect` (never in `useState` initializer on SSR-able components) so initial render matches SSR output with zero hydration mismatch and zero flash.

## Problem Statement / Motivation

1. **Direct composer obstruction:** In `apps/web-platform/components/pwa/pwa-controls.tsx`, `PwaControls` uses `fixed inset-x-0 bottom-[calc(1rem+env(safe-area-inset-bottom))] z-40`. On `/dashboard/chat/*`, this places the `"Install app"` button directly on top of the `<ChatInput>` text box (`mx-auto max-w-3xl`), obscuring the input placeholder and blocking clicks.
2. **Global fixed-bottom clutter:** Because `PwaControls` is mounted in `DashboardShell`, the floating button persists fixed at bottom-center across every Soleur route, colliding with page footers, action buttons, bottom sheets, and the bottom-right `SupportLauncher` FAB. Its sibling `"Update available"` and iOS A2HS affordances share the exact same colliding container.
3. **Missing dismiss button & persistence:** `"Install app"` renders a bare `<Button>` with no `X` close icon. Users who prefer running Soleur in a browser tab have no way to dismiss it without triggering the native browser install dialog.
4. **Latent runtime & theme defects discovered in audit:**
   - `sessionStorage.getItem(IOS_CARD_DISMISSED_KEY)` is not wrapped in `try/catch`; in restricted/private storage environments it throws inside `useEffect` before SW update and install prompt listeners register.
   - `handleInstall()` has no re-entry guard and no `try/finally`, so a double-click can trigger `InvalidStateError` and a rejected `prompt()` leaves a dead button mounted.
   - `showInstall` used an inline `style={{ background: "var(--color-soleur-bg-surface-1)" }}` override that blocks Tailwind's `hover:bg-soleur-bg-surface-2`, and `showUpdate` used `bg-soleur-bg-surface-2`, making ghost `X` hover invisible.

## Proposed Solution

### Wireframe Reference (Committed `.pen` Artifact)

All visual layout, responsive breakpoint, priority, and Solar Forge / Solar Radiance contrast decisions are specified in:
- **Pencil source:** `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen`
- **Exported previews:**
  - `knowledge-base/product/design/pwa/screenshots/01-before-chat-overlap-bug.png` (BEFORE defect)
  - `knowledge-base/product/design/pwa/screenshots/02-after-desktop-chat-in-flow.png` (AFTER desktop Chat with in-flow strip + `X` dismiss)
  - `knowledge-base/product/design/pwa/screenshots/03-after-desktop-dashboard-states.png` (AFTER Update priority bar in dark + Install bar in Solar Radiance light)
  - `knowledge-base/product/design/pwa/screenshots/04-after-mobile-chat-and-ios-a2hs.png` (AFTER 390px mobile Chat + iOS A2HS variant)

### 1. Relocate `PwaControls` In-Flow Above `<main>` (`DashboardShell`)

Wrap `<PwaControls />` and `<main>` in a right-hand content flex column inside `DashboardShell`'s root `<div className="flex h-dvh flex-col md:flex-row">`:

```tsx
<div className="flex min-h-0 min-w-0 flex-1 flex-col">
  <div inert={drawerOpen || undefined} className="shrink-0">
    <PwaControls />
  </div>
  <main
    id="main-content"
    tabIndex={-1}
    ref={mainRef}
    className="min-h-0 flex-1 overflow-y-auto bg-soleur-bg-base focus:outline-none"
    inert={drawerOpen || undefined}
  >
    {/* existing payment / invite / no-api-key banners + {children} */}
  </main>
</div>
```

- **Why both `min-h-0` and `min-w-0`:** Allows `h-full` children (`ChatLayout`/`ChatSurface`, `KbLayout`/`KbDesktopLayout`) to fit the exact remaining height below any active PWA strip without causing `<main>` to overflow or push `ChatInput` below the fold, and prevents wide code blocks from creating horizontal overflow.
- **Why `focus:outline-none` on `<main>`:** `globals.css` skips the custom gold `:focus-visible` rule for `[tabindex="-1"]`, which otherwise lets Chromium paint its default blue UA focus ring around the entire `<main>` viewport when programmatic `.focus()` restores focus after keyboard dismiss.
- **Why `inert` on both the PWA slot and `<main>`:** Keeps `PwaControls` non-focusable behind the mobile drawer backdrop (`z-40`) while preserving `main.hasAttribute("inert")` pinned by `test/mobile-rail-collapse-leak.test.tsx`, and keeping `<TourProvider>` outside `inert` (`#7326`).
- **Mobile top bar clearance:** Below `md`, the mobile top bar (`min-h-14 shrink-0 safe-top md:hidden`) renders above the flex wrapper, so `PwaControls` sits directly underneath it with **no** duplicate `safe-top` or `safe-bottom` inset.
- **Desktop sidebar clearance:** At `md+`, the flex wrapper sits beside `<aside>`, so `PwaControls` spans only the content pane width and tracks sidebar collapse (`md:w-14`) and `RailResizeHandle` resizing automatically.

### 2. Compact In-Flow Utility Strip, Priority Single-Slot, and `X` Dismiss (`PwaControls`)

- **Always-mounted 0px live region:** When `!standalone`, render `<div ref={containerRef} data-testid="pwa-controls" aria-live="polite" className="shrink-0">`. When no affordance is active, it renders zero children, zero padding, zero border, and `0px` height (CLS = 0). When `standalone` is `true` (including SSR initial render), return `null`.
- **Priority single-slot rendering:** Render at most one utility bar at a time:
  1. **Priority 1 — Update available (`showUpdate`):** `border-b border-soleur-border-emphasized/40 bg-soleur-bg-surface-1 px-4 py-1.5` — `"Update available"` (`text-sm font-medium text-soleur-text-primary`) + `<Button variant="gold" type="button" onClick={handleReload} className="min-h-11 shrink-0 px-3 py-2">Reload</Button>` + `<Button variant="ghost" type="button" aria-label="Dismiss update notice" onClick={dismissUpdate} className="min-h-11 min-w-11 shrink-0 hover:text-soleur-text-primary">`.
  2. **Priority 2 — Install app (`!showUpdate && showInstall`):** `border-b border-soleur-border-default bg-soleur-bg-surface-1 px-4 py-1.5` — leading download icon (`text-soleur-accent-gold-fg shrink-0`) + `<span className="min-w-0 flex-1 text-sm text-soleur-text-secondary">Install Soleur<span className="hidden sm:inline"> on this device.</span></span>` + `<Button variant="outlined" type="button" onClick={handleInstall} disabled={installing} className="min-h-11 shrink-0 px-3 py-2">` (download icon + `"Install app"`, **no** inline `style` background override) + `<Button variant="ghost" type="button" aria-label="Dismiss install prompt" onClick={dismissInstall} className="min-h-11 min-w-11 shrink-0 hover:text-soleur-text-primary">`.
  3. **Priority 3 — iOS A2HS (`!showUpdate && !showInstall && showIosCard`):** `border-b border-soleur-border-default bg-soleur-bg-surface-1 px-4 py-2` — `"Install Soleur: tap the Share icon, then Add to Home Screen."` (`min-w-0 flex-1 text-sm text-soleur-text-secondary`) + `<Button variant="ghost" type="button" aria-label="Dismiss install guidance" onClick={dismissIosCard} className="min-h-11 min-w-11 shrink-0 hover:text-soleur-text-primary">`.
- **Independent dismissal & reveal:** Dismissing Update (`setUpdateDismissed(true)`) does not discard a captured `installPrompt` or iOS card; the next-priority bar reveals cleanly. Dismissing Install never sets `updateDismissed` or `IOS_CARD_DISMISSED_KEY`.
- **Single-slot height bound:** One compact row (~52–56px) stays below `ChatSurface`'s `NEAR_BOTTOM_PX = 80` threshold, preventing false `Jump to latest` triggers when a notice appears asynchronously, and preserves mobile viewport height when the virtual keyboard is open.

### 3. Dismissal Persistence, Storage Resilience & `beforeinstallprompt` Hardening

- **Storage keys & safe getter-inside-try helpers:**
  - `INSTALL_DISMISSED_KEY = "soleur:pwa-install-dismissed"` in `localStorage` (`"1"`).
  - `IOS_CARD_DISMISSED_KEY = "soleur:pwa-ios-card-dismissed"` in `sessionStorage` (`"1"`, unchanged for backward compatibility with existing tests).
  - Implement `safeStorageGet(kind: "local" | "session", key: string): string | null` and `safeStorageSet(kind: "local" | "session", key: string, value: string): void` so resolving `window.localStorage` / `window.sessionStorage` itself runs *inside* `try/catch` (cookie-blocked browsers throw on the property getter before `.getItem`).
- **Zero-flash suppression + native mini-infobar suppression (single ref, no duplicate state):**
  - Maintain `installDismissedRef = useRef(false)`. Inside `useEffect`, initialize `installDismissedRef.current = safeStorageGet("local", INSTALL_DISMISSED_KEY) === "1"` before attaching `watchInstallPrompt`.
  - Always attach `watchInstallPrompt` when `!isStandalone()` (even if `installDismissedRef.current` is already `true`) so `event.preventDefault()` in `lib/pwa/install.ts` continues suppressing Chromium's native bottom mini-infobar on Android/mobile. Inside `onCapture`, guard `if (!installDismissedRef.current) setInstallPrompt(event)` so an already-dismissed user experiences zero flash.
  - On `dismissInstall()`: set `installDismissedRef.current = true`, `setInstallPrompt(null)`, call `safeStorageSet("local", INSTALL_DISMISSED_KEY, "1")`, and call `restoreFocusToMain()`.
- **Resilient `handleInstall()` with synchronous ref lock:**
  - Pair `installingRef = useRef(false)` with `const [installing, setInstalling] = useState(false)`.
  - At the top of `handleInstall()`: `if (!installPrompt || installingRef.current) return; installingRef.current = true; setInstalling(true);`.
  - Wrap `await installPrompt.prompt()` in `try { await installPrompt.prompt(); } catch { /* non-fatal: single-use prompt failed or lost gesture */ } finally { installingRef.current = false; if (mountedRef.current) { setInstallPrompt(null); setInstalling(false); restoreFocusToMain(); } }`.
  - Clicking `"Install app"` and cancelling Chromium's native dialog clears the single-use prompt without writing `soleur:pwa-install-dismissed` (only clicking the explicit `X` close button writes the permanent dismissal flag).
- **Safe focus restoration (never steals focus from `<ChatInput>`):**
  - Track `containerRef = useRef<HTMLDivElement>(null)` on the `PwaControls` root div and `mountedRef = useRef(true)` (set `true` on effect mount, `false` on cleanup — StrictMode-safe).
  - Implement `restoreFocusToMain()`:
    ```ts
    function restoreFocusToMain() {
      if (!mountedRef.current) return;
      const active = document.activeElement;
      const insideControls = containerRef.current?.contains(active) ?? false;
      const lostToBody = active === null || active === document.body;
      if (insideControls || lostToBody) {
        document.getElementById("main-content")?.focus({ preventScroll: true });
      }
    }
    ```
  - Call `restoreFocusToMain()` on every explicit user-triggered dismiss (`dismissUpdate`, `dismissInstall`, `dismissIosCard`) and at the end of `handleInstall()` — **never** inside passive `onInstalled` (`appinstalled`), which may fire from the browser omnibox while the user is actively typing in `<ChatInput>`.

### Research Insights (Deepen-Plan Verification)

- **Tailwind v4 token opacity verified:** Compiled `apps/web-platform/app/globals.css` via `@tailwindcss/node` v4.2.1; `border-soleur-border-emphasized/40` emits `color-mix(in oklab, var(--color-soleur-border-emphasized) 40%, transparent)` and updates live across dark/light `data-theme`.
- **Existing `DashboardShell` test compatibility verified:** All 7 suites (`mobile-rail-collapse-leak.test.tsx`, `dashboard-sidebar-collapse.test.tsx`, `dashboard-layout-signout.test.tsx`, `dashboard-layout-inbox-badge.test.tsx`, `dashboard-layout-sidebar-settings.test.tsx`, `nav-rail-drill.test.tsx`, `dashboard-mount-fetch-dedup.test.tsx`) checked; none assert `<main>` as a direct child of the root flex div or `firstChild`/`nextElementSibling` positioning.
- **React StrictMode double-effect verified:** Setting `mountedRef.current = true` inside the effect body (and `false` in its cleanup) guarantees StrictMode's mount -> unmount -> remount cycle leaves `mountedRef.current === true` while `cancelled` + `cleanups` cleanly tear down all listeners.

## Technical Approach & Implementation Phases

### Phase 1: Dashboard Shell Content-Column Flex Layout

- Edit `apps/web-platform/app/(dashboard)/dashboard-shell.tsx`:
  - Remove `<PwaControls />` from the bottom of the root `flex h-dvh flex-col md:flex-row` container.
  - Wrap `<PwaControls />` (in `<div inert={drawerOpen || undefined} className="shrink-0">`) and `<main id="main-content" ...>` inside `<div className="flex min-h-0 min-w-0 flex-1 flex-col">`.
  - Add `min-h-0` and `focus:outline-none` to `<main>`'s className while keeping `id="main-content"`, `tabIndex={-1}`, `ref={mainRef}`, `flex-1 overflow-y-auto bg-soleur-bg-base`, and `inert={drawerOpen || undefined}` intact.
  - Keep `<SignOutConfirmModal />`, `<MembershipRevokedScreen />`, and `<TourProvider>` (`CommandPalette`, `HelpOverlay`, `SupportLauncher`) outside the `inert` boundary.

### Phase 2: `PwaControls` In-Flow Utility Strip + Dismiss `X` + Hardening

- Edit `apps/web-platform/components/pwa/pwa-controls.tsx`:
  - Add `INSTALL_DISMISSED_KEY = "soleur:pwa-install-dismissed"` and `safeStorageGet(kind: "local" | "session", key: string)` / `safeStorageSet(kind, key, value)` helpers resolving `window.localStorage` / `window.sessionStorage` inside `try/catch`.
  - Add `containerRef`, `mountedRef`, `installDismissedRef`, `installingRef`, `installing` state, and guarded `restoreFocusToMain()` helper (`insideControls || lostToBody`, never called on passive `appinstalled`).
  - Update `useEffect` to set `mountedRef.current = true` (cleanup sets `false`), safely read both `localStorage` (`INSTALL_DISMISSED_KEY`) and `sessionStorage` (`IOS_CARD_DISMISSED_KEY`) before registering SW and install listeners; keep `watchInstallPrompt` attached even when dismissed so `event.preventDefault()` still suppresses Chromium's native mini-infobar, ignoring `onCapture` when `installDismissedRef.current` is `true`.
  - Replace the `fixed inset-x-0 bottom-[...] z-40` container with `<div ref={containerRef} data-testid="pwa-controls" aria-live="polite" className="shrink-0">` (`0px` when empty) and render priority single-slot in-flow utility strip(s) (`showUpdate` > `showInstall` > `showIosCard`) matching `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen`.
  - Add `44×44` (`min-h-11 min-w-11`) ghost `X` close button (`aria-label="Dismiss install prompt"`) to the Install bar; remove inline `style={{ background }}` override; use `bg-soleur-bg-surface-1` across all three strips; use `px-3 py-2 min-h-11` on `Reload` and `Install app` buttons so `375px` mobile viewports stay overflow-free; keep all buttons on `@/components/ui/button` (ADR-255).
  - Preserve `watchUpdateAcceptance()` before `postSkipWaiting(waiting)` ordering (`#7084`).

### Phase 3: Unit Tests, Tokenization Guard, and Browser Layout E2E

- Edit `apps/web-platform/test/components/pwa/pwa-controls.test.tsx`:
  - Add `localStorage.clear()` to both `beforeEach` and `afterEach` (preventing cross-test state bleed).
  - Preserve existing tests (standalone null, idle empty live region, update pill + `watchUpdateAcceptance` order, update dismiss, install click `prompt()`, iOS card + `sessionStorage` dismiss).
  - Add unit tests covering: Install `X` dismiss button (`aria-label="Dismiss install prompt"`) + `localStorage` persistence (`soleur:pwa-install-dismissed = "1"`) + zero render when already dismissed; `watchInstallPrompt` still registered when already dismissed; `handleInstall` synchronous double-click re-entry lock (`installingRef`) + `try/finally` cleanup when `prompt()` rejects; `appinstalled` hides Install bar without stealing focus from a focused `<textarea>`; throwing `localStorage`/`sessionStorage` property getters and `getItem`/`setItem` methods do not abort SW/install listener registration; priority single-slot (`Update available` takes precedence over `Install app`, dismissing Update reveals deferred `Install app`, independent dismissal flags); focus moves to `#main-content` when dismissing (and does NOT steal focus from an unrelated focused `<textarea>` during async `prompt()`); no `fixed` or `bottom-` classes on `PwaControls` container.
- Edit `apps/web-platform/test/light-theme-tokenization.test.tsx`:
  - Add `"components/pwa/pwa-controls.tsx"` to `SURFACE_GROUPS`.
- Create `apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts` (matches `playwright.config.ts` `authenticated` project `**/nav-states-*.e2e.ts`; includes `// pyramid-justified:` header):
  - Mirror `nav-states-shell.e2e.ts` auth/route mocking (`injectFakeSupabaseSession`, `mockSupabaseAuth`, `/rest/v1/*`, `/api/workspace/*`, `/api/byok/**`, `/api/inbox*`, `/api/dashboard/**`, `/api/workstream/issues*`, `/api/releases*`), seed theme via `localStorage.setItem("soleur:theme", ...)` in `page.addInitScript`.
  - Wait for `expect(page.getByTestId("pwa-controls")).toBeAttached({ timeout: 15_000 })` before dispatching synthetic cancelable `beforeinstallprompt` (and assert `defaultPrevented === true`).
  - Verify desktop Chat (`1280×800`), mobile Chat (`375×812` and `390×844` including drawer `inert`), and desktop Dashboard (`1280×800`, Solar Forge dark + Solar Radiance light) using `#main-content` and `data-testid="pwa-controls"` (strict-mode safe).

## Files to Edit

- `apps/web-platform/app/(dashboard)/dashboard-shell.tsx`
- `apps/web-platform/components/pwa/pwa-controls.tsx`
- `apps/web-platform/test/components/pwa/pwa-controls.test.tsx`
- `apps/web-platform/test/light-theme-tokenization.test.tsx`

## Files to Create

- `apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts`

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` on 2026-12-09 and confirmed zero open code-review issues reference `pwa-controls.tsx`, `dashboard-shell.tsx`, `lib/pwa/install.ts`, `lib/pwa/sw-update.ts`, or `pwa-install-banner.tsx`.

## Alternative Approaches Considered

| Approach | Why Rejected |
|---|---|
| Reposition `fixed` overlay to top-right or bottom-left | Top-right collides with Chat header (`AutoRunChip`/`StatusIndicator`), KB header (`Share`/chat toggle), and mobile `MobilePaletteTrigger`; bottom-left collides with sidebar footer (`ThemeToggle`/`View all in Dashboard`) on desktop and `<ChatInput>` attachment icon on mobile. |
| Place Install App in left `<aside>` sidebar footer | Violates ADR-047: the primary sidebar footer unmounts on drilled routes (`chat`, `kb`, `settings` — including the exact Chat view in the bug report), overflows the `56px` collapsed desktop rail (`md:w-14`), and is hidden off-canvas inside the closed hamburger drawer on mobile. |
| Place `PwaControls` inside `<main>` alongside `NoApiKeyBanner` | `<main>` is a block scroll container (`overflow-y-auto`), not a flex column; a block banner inside `<main>` pushes `h-full` children (`ChatLayout`, `KbLayout`) down by the banner's height, overflowing the viewport and pushing the chat composer below the fold. |
| Persist Install App dismissal in `sessionStorage` or 30-day TTL | `sessionStorage` re-nags desktop browser-tab users on every new tab/restart; a 30-day timestamp TTL adds date/NaN parsing without a product requirement for re-solicitation (Ruled by CTO agent, 2026-12-09). |

### Out of Scope / Deferred

- **Standalone SW update visibility (pre-existing gap identified by CPO):** `isStandalone()` currently exits `PwaControls`'s `useEffect` early, so already-installed PWA users do not receive the `"Update available"` reload bar. Kept out of scope for this placement/dismiss PR to avoid widening into standalone service-worker lifecycle changes; track as a separate follow-up issue if prioritized.
- **Unused legacy `components/chat/pwa-install-banner.tsx`:** Unmounted iOS-only banner with isolated unit test (`test/pwa-install-banner.test.tsx`). Untouched here; `PwaControls` remains the sole mounted PWA chrome owner.

## User-Brand Impact

- **If this lands broken, the user experiences:** On `/dashboard/chat/*` and all `/dashboard/*` routes, the PWA `"Install app"` / `"Update available"` bar could either remain overlapping the chat composer (`ChatInput`), push the chat composer off the bottom of the viewport if `min-h-0` is omitted, break mobile drawer focus-trapping if `inert` is mis-scoped, or ignore clicks on the `X` close button.
- **If this leaks, the user's workflow is exposed via:** No credential, tenant-data, PII, or payment surface is touched — the only persisted state is an anonymous boolean UI preference (`soleur:pwa-install-dismissed = "1"`) in client-local browser storage.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Ruled by CTO agent, 2026-12-09 (`decision-challenges.md`) — touches no `SENSITIVE_PATH_RE`, auth, payment, DB, API, or PII surface, matching established precedent for `DashboardShell` layout/overlap fixes while retaining the full non-sensitive review floor plus Playwright visual/bounding-box verification.

## Observability

```yaml
liveness_signal:
  what: Client-side PWA SW update acceptance watchdog + field Core Web Vitals (CLS/LCP/INP/FCP/TTFB) via Sentry browserTracingIntegration (ADR-259)
  cadence: per user session (10% real-user tracesSampler; 100% on perf-probe marker; on-demand on SW Reload click)
  alert_target: Sentry web-platform project (feature:pwa-update, op:accept-timeout; Performance -> Web Vitals)
  configured_in: apps/web-platform/lib/pwa/sw-update.ts (watchUpdateAcceptance) + apps/web-platform/components/pwa/pwa-controls.tsx (handleReload) + apps/web-platform/sentry.client.config.ts (browserTracingIntegration)

error_reporting:
  destination: Sentry web-platform via NEXT_PUBLIC_SENTRY_DSN (reportSilentFallback in lib/client-observability.ts)
  fail_loud: reportSilentFallback captures stuck SW reload timeouts (feature=pwa-update, op=accept-timeout); storage and prompt() failures degrade silently without breaking navigation or chat

failure_modes:
  - mode: Accepted SW update never fires controllerchange within 10s after Reload click
    detection: watchUpdateAcceptance timer calls reportSilentFallback(err, { feature: "pwa-update", op: "accept-timeout" })
    alert_route: Sentry web-platform issue alert
  - mode: PwaControls re-introduces CLS or fixed-bottom overlap over ChatInput on desktop or 375px/390px mobile
    detection: Playwright bounding-box E2E (apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts) + Sentry field CLS measurement via browserTracingIntegration
    alert_route: CI E2E red pre-merge / Sentry Web Vitals dashboard post-deploy
  - mode: Private-mode localStorage/sessionStorage throw aborts PwaControls mount effect
    detection: Vitest unit test with throwing storage mocks (apps/web-platform/test/components/pwa/pwa-controls.test.tsx)
    alert_route: CI unit test red pre-merge

logs:
  where: Browser client Sentry breadcrumbs/events (no server-side log surface; purely client progressive-enhancement chrome)
  retention: Sentry project retention (90 days)

discoverability_test:
  command: grep -n "watchUpdateAcceptance" apps/web-platform/components/pwa/pwa-controls.tsx
  expected_output: watchUpdateAcceptance
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "The Install App is located on top of the text box." | Phase 1 (`dashboard-shell.tsx` in-flow top flex column) + Phase 2 (`pwa-controls.tsx` removes `fixed bottom-*` positioning) + Wireframe `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen` | mapped |
| 2 | "Here is a comment of a UX Designer family member \"tu peux voir le bouton en bas sur la barre de dialogue, mais il est partout sur soleur, fixe en bas\"." | Phase 1 (`DashboardShell` single mount above `<main>`) + Phase 2 (all 3 affordances moved out of fixed bottom overlay into compact in-flow top utility strip across all dashboard pages) | mapped |
| 3 | "Also it misses a X close icon to close it." | Phase 2 (`pwa-controls.tsx` `44×44` ghost `X` close button `aria-label="Dismiss install prompt"` with `localStorage` persistence `soleur:pwa-install-dismissed="1"`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` (content-column flex wrapper + `<PwaControls />` above `<main>` + `focus:outline-none`) | asks 1–2 ("The Install App is located on top of the text box.", "tu peux voir le bouton en bas sur la barre de dialogue, mais il est partout sur soleur, fixe en bas") | asked |
| `apps/web-platform/components/pwa/pwa-controls.tsx` (in-flow top utility strip + priority single-slot + `X` dismiss button + `localStorage` persistence) | asks 1–3 ("The Install App is located on top of the text box.", "il est partout sur soleur, fixe en bas", "Also it misses a X close icon to close it.") | asked |
| `apps/web-platform/components/pwa/pwa-controls.tsx` (`safeStorageGet`/`safeStorageSet` getter-inside-try + `installingRef` lock/`try/finally` + guarded `restoreFocusToMain`) | — | inferred — justification: prevents private-mode storage exceptions from aborting SW/install registration, prevents double-click `InvalidStateError` or stuck dead button if `prompt()` rejects, and prevents keyboard focus dropping to `<body>` on `X` dismiss without stealing focus from `<ChatInput>`. |
| `apps/web-platform/test/components/pwa/pwa-controls.test.tsx` (unit tests for dismiss, persistence, storage errors, priority, non-fixed classes, focus) | — | inferred — justification: mandatory unit test coverage (`cq-write-failing-tests-before`) pinning the new dismiss behavior, storage resilience, and non-fixed DOM contract. |
| `apps/web-platform/test/light-theme-tokenization.test.tsx` (add `components/pwa/pwa-controls.tsx` to `SURFACE_GROUPS`) | — | inferred — justification: enforces Solar Forge / Solar Radiance semantic token compliance (`soleur-*`) on the modified UI component so light-mode contrast cannot regress. |
| `apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts` (Playwright authenticated bounding-box non-overlap & dismiss persistence E2E) | — | inferred — justification: jsdom/happy-dom cannot compute CSS layout or bounding-box overlap; a real browser E2E routed through the `authenticated` Playwright project is required to mechanically prove 0px intersection with `<ChatInput>` and `375px`/`390px` mobile non-overflow. |
| `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen` (committed Pencil wireframe) | — | inferred — justification: mandatory UI-surface wireframe gate (`wg-ui-feature-requires-pen-wireframe`) for changes touching `components/**/*.tsx` and `dashboard-shell.tsx`. |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 5 code/test files (+ 1 `.pen` wireframe and planning docs) | Estimated changed lines: ~340
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 — In-flow content-column placement & zero overlap (`apps/web-platform/app/(dashboard)/dashboard-shell.tsx`, `apps/web-platform/components/pwa/pwa-controls.tsx`):** `<PwaControls />` renders in normal document flow inside a `<div className="flex min-h-0 min-w-0 flex-1 flex-col">` right-column wrapper directly above `<main id="main-content" className="min-h-0 flex-1 overflow-y-auto bg-soleur-bg-base focus:outline-none">`, matching `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen`. No `fixed`, `inset-x-0`, `bottom-*`, `z-40`, or `shadow-lg` classes remain on `PwaControls`. On `/dashboard/chat/*` and `/dashboard`, none of the three PWA affordances (`Update available`, `Install app`, `iOS A2HS`) overlap `<ChatInput>`, `Jump to latest`, `AutoRunChip`/`StatusIndicator`, mobile top bar, or `SupportLauncher` FAB, and `h-full` chat/KB panes fit the viewport with zero `<main>` overflow.
- [ ] **AC2 — Zero-height standalone & idle invariants (`apps/web-platform/components/pwa/pwa-controls.tsx`):** When `isStandalone()` is `true` (and during initial SSR/pre-effect render), `PwaControls` returns `null` (`0px` height, empty DOM, zero flash). When non-standalone and no affordance is active, the always-mounted `<div ref={containerRef} data-testid="pwa-controls" aria-live="polite" className="shrink-0">` has zero children, zero padding/border, and `0px` height (CLS = 0).
- [ ] **AC3 — Install App `X` dismiss button & `localStorage` persistence (`apps/web-platform/components/pwa/pwa-controls.tsx`):** The Chromium `"Install app"` strip renders a ghost `X` close `<Button>` (`aria-label="Dismiss install prompt"`, `min-h-11 min-w-11`). Clicking it immediately hides the strip and persists `localStorage.setItem("soleur:pwa-install-dismissed", "1")`. When that key is already `"1"` on mount, the strip never renders or flashes even if `beforeinstallprompt` fires, while `watchInstallPrompt` still attaches and calls `event.preventDefault()` so Chromium's native bottom mini-infobar stays suppressed.
- [ ] **AC4 — Install action resilience & `appinstalled` (`apps/web-platform/components/pwa/pwa-controls.tsx`):** Clicking `"Install app"` synchronously locks re-entry via `installingRef` (and sets `disabled={installing}`) while `installPrompt.prompt()` is in flight, and clears `installPrompt` inside `finally` regardless of accept, native cancel, or rejection (no unhandled promise rejection, no stuck button). Cancelling the native dialog does not write `soleur:pwa-install-dismissed`. Firing `appinstalled` hides the strip immediately without moving focus.
- [ ] **AC5 — Private-mode storage resilience (`apps/web-platform/components/pwa/pwa-controls.tsx`):** Both reads and writes for `soleur:pwa-install-dismissed` (`localStorage`) and `soleur:pwa-ios-card-dismissed` (`sessionStorage`) go through `safeStorageGet`/`safeStorageSet` which resolve `window.localStorage`/`window.sessionStorage` inside `try/catch`. When storage getters or methods throw, `PwaControls` still registers SW update listeners (`watchForUpdate`, `reloadOnControllerChange`) and `watchInstallPrompt`, and in-memory dismissal still hides the strip for the current mount.
- [ ] **AC6 — Priority single-slot & independent dismissal (`apps/web-platform/components/pwa/pwa-controls.tsx`):** At most one PWA utility strip renders at a time in priority order: `Update available` > `Install app` > `iOS A2HS`. When both a waiting SW and a captured `beforeinstallprompt` are present, only `"Update available"` renders; clicking `"Dismiss update notice"` hides Update and immediately reveals the queued `"Install app"` strip without affecting `soleur:pwa-install-dismissed`. `watchUpdateAcceptance()` continues to be called strictly before `postSkipWaiting(waiting)` (`#7084`).
- [ ] **AC7 — Mobile 375px–390px layout & drawer `inert` (`apps/web-platform/app/(dashboard)/dashboard-shell.tsx`, `apps/web-platform/components/pwa/pwa-controls.tsx`):** Below `md`, `PwaControls` renders directly below the mobile top bar with no extra `safe-top`/`safe-bottom` padding, zero horizontal overflow (`scrollWidth <= clientWidth` at `375px` and `390px`), `>= 44×44px` (`min-h-11` / `min-w-11`) touch targets on all action and close buttons, and `inert={drawerOpen || undefined}` applied to both the `PwaControls` slot wrapper and `<main>` (keeping `test/mobile-rail-collapse-leak.test.tsx` green and `<TourProvider>` outside `inert`).
- [ ] **AC8 — Accessibility, guarded focus restoration & light/dark theme tokens (`apps/web-platform/components/pwa/pwa-controls.tsx`, `apps/web-platform/app/(dashboard)/dashboard-shell.tsx`, `apps/web-platform/test/light-theme-tokenization.test.tsx`):** `<div data-testid="pwa-controls" aria-live="polite">` is mounted before dynamic notices insert; `Skip to content` jumps past both sidebar and `PwaControls` to `#main-content`; user-triggered dismiss (`dismissUpdate`, `dismissInstall`, `dismissIosCard`) and `handleInstall()` completion restore focus to `#main-content` (`preventScroll: true`, with `focus:outline-none` on `<main>`) only when `document.activeElement` is inside `PwaControls` or lost to `document.body` (never stealing focus from `<ChatInput>`, and never firing on passive `appinstalled`); all strips use `bg-soleur-bg-surface-1` and `soleur-*` semantic tokens with no inline `style={{ background }}` override; `"components/pwa/pwa-controls.tsx"` is registered in `SURFACE_GROUPS` in `apps/web-platform/test/light-theme-tokenization.test.tsx`; all buttons use `@/components/ui/button` (ADR-255 `button-primitive-sweep` passes).
- [ ] **AC9 — Quality gates green:** `vitest` (`test/components/pwa/pwa-controls.test.tsx`, `test/light-theme-tokenization.test.tsx`, `test/mobile-rail-collapse-leak.test.tsx`, `test/components/button-primitive-sweep.test.ts`), `tsc --noEmit`, and Playwright E2E (`e2e/nav-states-pwa-controls.e2e.ts`) all pass cleanly.

## Domain Review

**Domains relevant:** Product, Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled on all four technical/architecture forks (recorded in `knowledge-base/project/specs/feat-one-shot-pwa-install-app-ux/decision-challenges.md`): (1) in-flow top utility strip inside a `min-h-0 min-w-0 flex-1 flex-col` right-column wrapper above `<main>` with `inert` on both the strip wrapper and `<main>` (preserving `TourProvider` outside `inert`, ADR-047 rail swap, and `h-full` chat/KB height math); (2) `localStorage` boolean key `soleur:pwa-install-dismissed = "1"` with `try/catch` on read and write (keeping iOS `sessionStorage` key backward-compatible with `try/catch` added to read); (3) move all three affordances into the in-flow strip and always attach `watchInstallPrompt` when non-standalone so `preventDefault()` continues suppressing Chromium's native bottom mini-infobar after dismissal; (4) `brand_survival_threshold: none`.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead
**Skipped specialists:** none
**Pencil available:** yes

#### Findings

- **Wireframes:** Committed at `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen` (`c.problems = 0`, 4 frames covering BEFORE overlap defect, AFTER Desktop Chat in-flow strip + `X` dismiss, AFTER Desktop Dashboard `Update available` priority bar + Solar Radiance light-mode verification, and AFTER 390px Mobile Chat + iOS A2HS variant). Wireframes ready for async review at `knowledge-base/product/design/pwa/screenshots/`.
- **CPO alignment:** Approved in-flow top utility strip above `<main>` as aligned with ADR-001 (preserves PWA discoverability) and `brand-guide.md` (Inter sans-only operator chrome, Solar Forge dark / Solar Radiance light semantic tokens, declarative non-promotional copy: `"Install Soleur on this device."` + `"Install app"` outlined CTA + ghost `X`, with `"Update available"` + gold `"Reload"` taking visual priority). Confirmed no `soleur:marketing:copywriter` invocation is needed (pure authenticated utility chrome).
- **SpecFlow & Deepen-Plan gaps folded into ACs & implementation:** Priority single-slot cap (`<= ~56px` stays below `ChatSurface`'s `NEAR_BOTTOM_PX = 80` and preserves mobile keyboard viewport); getter-inside-try storage helpers (`safeStorageGet`/`safeStorageSet`); `installingRef` synchronous double-click lock + `try/finally`; `inert` preserved directly on `<main>` AND added to `PwaControls` slot wrapper; guarded focus restoration (`insideControls || lostToBody`, never on passive `appinstalled`) + `focus:outline-none` on `<main>`; removal of `surface-2` background on Update bar and inline `style` on Install button so hover states work in both themes; compact `px-3 py-2 min-h-11` button padding for `375px` mobile; `nav-states-pwa-controls.e2e.ts` naming for authenticated Playwright routing + `data-testid="pwa-controls"` strict-mode selector.

## Test Scenarios

### Unit Tests (`apps/web-platform/test/components/pwa/pwa-controls.test.tsx`)

- **[unit] Install strip renders X close button and persists dismissal in `localStorage`:** Given non-standalone mode and a captured `beforeinstallprompt`, when the user clicks the button with `aria-label="Dismiss install prompt"`, then the Install strip unmounts immediately and `localStorage.getItem("soleur:pwa-install-dismissed")` equals `"1"`.
- **[unit] Already-dismissed Install prompt never renders, while `watchInstallPrompt` still attaches:** Given `localStorage.setItem("soleur:pwa-install-dismissed", "1")`, when `PwaControls` mounts and `beforeinstallprompt` fires, then `watchInstallPrompt` was registered (so `preventDefault()` suppresses Chromium's native mini-infobar) and neither `"Install app"` nor `"Dismiss install prompt"` renders.
- **[unit] `handleInstall` locks against same-tick double-click and clears prompt on rejection:** Given a captured `beforeinstallprompt` whose `prompt()` returns a pending or rejecting promise, when `"Install app"` is clicked twice synchronously (`fireEvent.click(btn); fireEvent.click(btn);`), then `prompt()` is called once; when it rejects, no unhandled rejection escapes and the Install strip clears cleanly without writing `soleur:pwa-install-dismissed`.
- **[unit] `appinstalled` hides Install strip without stealing focus from `<textarea>`:** Given an active Install strip and a focused `<textarea>` outside `PwaControls`, when `onInstalled` fires, then the Install strip unmounts immediately and `document.activeElement` remains the `<textarea>`.
- **[unit] Throwing `localStorage` / `sessionStorage` getters and methods degrade gracefully:** Given `window.localStorage` and `window.sessionStorage` getters (and separately their `getItem`/`setItem` methods) mocked to throw `DOMException("SecurityError")`, when `PwaControls` mounts, then SW update (`watchForUpdate`) and install (`watchInstallPrompt`) listeners still register, affordances render when triggered, and clicking `X` dismisses them in memory without throwing.
- **[unit] Priority single-slot co-occurrence (`Update available` > `Install app`):** Given both a waiting SW and a captured `beforeinstallprompt`, when rendered, then only `"Update available"` is visible (`queryByRole("button", { name: /install app/i })` is null); when `"Dismiss update notice"` is clicked, `"Update available"` disappears and `"Install app"` immediately appears, while `soleur:pwa-install-dismissed` remains unset.
- **[unit] In-flow non-fixed rendering & 0px empty `aria-live` region:** Given non-standalone mode with no active affordances, when rendered, then `[data-testid="pwa-controls"][aria-live="polite"]` exists with zero children, no `fixed`, `bottom-`, `z-40`, `px-`, or `border-` classes; when an affordance renders, no ancestor carries `fixed` or `bottom-`.
- **[unit] Guarded focus restoration on dismiss (and no steal from unrelated control):** Given `<main id="main-content" tabIndex={-1} />` and an active Install strip, when `"Dismiss install prompt"` is focused and clicked, then `document.activeElement` becomes `#main-content`; when focus moves to an unrelated `<textarea>` while `prompt()` is pending, settling `prompt()` leaves focus on the `<textarea>`.
- **[unit] Light-theme tokenization guard (`apps/web-platform/test/light-theme-tokenization.test.tsx`):** `components/pwa/pwa-controls.tsx` passes the `HARDCODED` ban and `TOKENIZED` requirement.

### Browser E2E Tests (`apps/web-platform/e2e/nav-states-pwa-controls.e2e.ts`)

*`pyramid-justified: asserts real browser bounding-box non-overlap against ChatInput, flex viewport height math on h-full ChatSurface, and 375px/390px mobile scrollWidth <= clientWidth — CSS layout properties happy-dom structurally cannot compute.`*

- **[e2e] Desktop Chat (`1280×800`) — Install bar sits in-flow above `#main-content` with 0px overlap:** Given an authenticated `/dashboard/chat/new` view (mocked per `nav-states-shell.e2e.ts`) where `[data-testid="pwa-controls"]` is awaited to be attached before dispatching a synthetic cancelable `beforeinstallprompt` (asserting `ev.defaultPrevented === true`), when the Install bar renders, then:
  - Its bounding box sits above `#main-content` (`pwaBox.y + pwaBox.height <= mainBox.y + 1`) and to the right of `<aside>` (`pwaBox.x >= asideBox.x + asideBox.width - 1`).
  - Its bounding box has **zero intersection** with the `<ChatInput>` composer (`textarea`), Chat `<header>`, and `button[aria-label="Open support"]` (when rendered; top-slot invariant structurally guarantees bottom-right FAB clearance).
  - `<ChatInput>` remains fully visible inside the `800px` viewport (`composerBox.y + composerBox.height <= 800`).
  - Clicking `button[aria-label="Dismiss install prompt"]` collapses `[data-testid="pwa-controls"]` to `height === 0`, writes `localStorage["soleur:pwa-install-dismissed"] === "1"`, and stays hidden across `page.reload()` + awaiting `[data-testid="pwa-controls"]` attached + re-dispatched `beforeinstallprompt` (still `defaultPrevented === true`).
- **[e2e] Mobile Chat (`375×812` and `390×844`) — zero horizontal overflow, 44px touch targets, and mobile drawer `inert`:** Given `375×812` and `390×844` viewports on `/dashboard/chat/new` with a synthetic `beforeinstallprompt`, when the Install bar renders, then:
  - `document.documentElement.scrollWidth <= viewport.width`.
  - Both `"Install app"` and `"Dismiss install prompt"` have `height >= 44` (`Dismiss` also `width >= 44`).
  - Zero bounding-box overlap with `<ChatInput>`, mobile top bar, or `button[aria-label="Open support"]` (when rendered).
  - Opening the mobile hamburger drawer marks both the `PwaControls` slot wrapper and `#main-content` as `inert`.
- **[e2e] Desktop Dashboard (`1280×800`, Solar Forge dark + Solar Radiance light):** Given `/dashboard` seeded with `localStorage["soleur:theme"] = "dark"` and separately `"light"` via `addInitScript` plus synthetic `beforeinstallprompt`, the Install strip renders cleanly above `#main-content` with zero overlap over dashboard cards and collapses to `0px` height when dismissed.

## References & Research

- Wireframe: `knowledge-base/product/design/pwa/pwa-install-app-placement-wireframes.pen`
- Decision rulings: `knowledge-base/project/specs/feat-one-shot-pwa-install-app-ux/decision-challenges.md`
- ADRs: `ADR-001-pwa-first-platform-architecture.md`, `ADR-047-nav-context-band-outside-swap.md`, `ADR-255-canonical-action-feedback-contract.md`, `ADR-259-field-rum-cwv-via-sentry-webvitals.md`
- Learnings: `2026-07-23-mobile-pwa-phase-1-rehype-tuple-typing-and-floating-pill-anchor.md`, `2026-07-23-pwa-sw-lifecycle-and-brick-recovery.md`, `2026-07-23-mobile-responsive-dual-render-and-tablist-a11y.md`
- Precedent storage dismissal & ref lock: `apps/web-platform/components/chat/notification-prompt.tsx`
- Precedent authenticated layout E2E: `apps/web-platform/e2e/nav-states-shell.e2e.ts`
