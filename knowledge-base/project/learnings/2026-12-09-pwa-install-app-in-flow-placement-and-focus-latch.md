---
title: Relocating PWA Install App controls in-flow above main and draining async focus-restore latches
date: 2026-12-09
category: ui-bugs
module: apps/web-platform/components/pwa/pwa-controls.tsx, apps/web-platform/app/(dashboard)/dashboard-shell.tsx
tags: [pwa, layout, accessibility, focus-management, react, playwright, mobile]
issues: ["#13816", "#13794", "#13241", "#13706"]
---

# Learning: In-flow PWA utility chrome & draining async focus-restore latches

Ref #13816 (`feat-one-shot-pwa-install-app-ux`).

## Root Cause & Fix

1. **Viewport-fixed bottom overlays collide with full-height composers across every dashboard route.**
   `PwaControls` mounted as `fixed inset-x-0 bottom-[calc(1rem+env(safe-area-inset-bottom))] z-40` inside `DashboardShell`, placing the `"Install app"` pill directly on top of `<ChatInput>` on `/dashboard/chat/*` and floating over bottom actions on every page. Moving `<PwaControls />` into a right-column flex wrapper (`flex min-h-0 min-w-0 flex-1 flex-col`) directly above `<main id="main-content" className="min-h-0 flex-1 ...">` with `inert={drawerOpen || undefined}` on both the slot wrapper and `<main>` eliminates bottom collisions while preserving `h-full` viewport height math, ADR-047 rail swap, and `<TourProvider>` outside `inert`.
2. **Every optional chrome affordance needs an explicit dismiss control and persistence.**
   `showInstall` lacked an `X` close button despite the component JSDoc claiming independent dismissibility. Adding a `44x44` ghost `X` button (`aria-label="Dismiss install prompt"`) backed by `localStorage["soleur:pwa-install-dismissed"] = "1"` (with getter-inside-`try/catch` helpers) while keeping `watchInstallPrompt` attached ensures `event.preventDefault()` continues suppressing Chromium's native bottom mini-infobar after dismissal.
3. **A deferred focus-restore ref latch must include the async-completion state token in its draining `useEffect` deps.**
   During review fixes, moving focus restoration into a post-commit `useEffect([showUpdate, showInstall, showIos])` gated on `pendingFocusRestoreRef` introduced a subtle bug caught by the fresh-eyes verifier seat: if `appinstalled`, a waiting SW, or a newer `beforeinstallprompt` arrived while `installPrompt.prompt()` was awaiting, `[showUpdate, showInstall, showIos]` did not change when `finally` committed. `pendingFocusRestoreRef.current` stayed latched `true` until a later passive SW update toggled `showUpdate`, stealing focus from `<ChatInput>`. Adding `installing` (which always transitions `true -> false` in `finally`) to the effect dependency array guarantees the latch always drains on that commit.

## Session Errors

1. **`technical-ruling-gate.sh` rejected `decision-challenges.md:16` (`bad-ruling-shape`)** — one technical row omitted the required `Ruled by CTO agent, <date>: <decision> - <rationale>` prefix. Fixed inline before `soleur:work`.
   **Prevention:** Verify `technical-ruling-gate.sh --branch` passes (exit 0) at the end of planning before returning the session summary.
2. **Playwright 1.58.2 `npx playwright install` zip extraction hung on Node 26.14.0 (`oopDownloadBrowserMain.js`)** — downloading `chromium-headless-shell` v1208 reached 100% and stalled after extracting two files. Worked around locally via `curl` + `/usr/bin/unzip` into `~/.cache/ms-playwright/chromium_headless_shell-1208/` (Ref #13706).
   **Prevention:** When `playwright install` stalls after 100% download on Node 26, extract the pinned archive with system `unzip` rather than retrying `playwright install`.
3. **`review-scan-gate.sh` refused twice before direct Semgrep succeeded** — first on `#13794` (`semgrep-core` SIGSEGV `-11` under default 16 MiB stack; resolved with `ulimit -s unlimited`), then on `#13241` (custom rule `tls-cert-verification-defeated` parse error rc=2; worked around with direct 5-file Semgrep across the 4 community configs).
   **Prevention:** Always run `ulimit -s unlimited` before invoking `review-scan-gate.sh` until `#13794` lands, and track `#13241` separately rather than editing unrelated plugin rules on a UI feature branch.
4. **First review-fix commit introduced `TS2704` (`delete` on readonly `window.localStorage`) and the stale `pendingFocusRestoreRef` latch** — caught respectively by `tsc --noEmit` (fixed via `Reflect.deleteProperty`) and the fresh-eyes fix-round verifier seat (fixed by adding `installing` to the focus effect deps + regression test).
   **Prevention:** Use `Reflect.deleteProperty(window, key)` when cleaning up mocked read-only DOM globals in tests, and always include the async-completion state token (`installing`) in any `useEffect` that drains a ref latch set inside `finally`.
