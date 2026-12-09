---
feature: feat-one-shot-pwa-install-app-ux
date: 2026-12-09
---

# Decision Challenges — PWA Install App Placement & Dismiss UX

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Placement architecture for `PwaControls` (in-flow top utility strip above `<main>` vs repositioned `fixed` pill vs sidebar `<aside>` footer) | technical | Ruled by CTO agent, 2026-12-09: Option A (in-flow top utility strip above `<main>` in a `min-h-0 min-w-0 flex-1 flex-col` wrapper with `inert` on `drawerOpen`) - eliminates all bottom-overlay collisions across chat/KB/SupportLauncher while preserving `h-full` height math, ADR-047 rail swap, and `TourProvider` outside `inert`. |
| Install prompt dismissal persistence (`localStorage` boolean vs 30-day TTL vs `sessionStorage`) | technical | Ruled by CTO agent, 2026-12-09: Option A (`localStorage` key `soleur:pwa-install-dismissed="1"` with `try/catch` on read and write) - matches existing optional-prompt persistence (`notification-prompt.tsx`), avoids per-tab nagging of desktop browser users, and keeps iOS `sessionStorage` key backward-compatible (`try/catch` added to read). |
| Sibling affordances (`Update available`, iOS A2HS) placement and `beforeinstallprompt` suppression when dismissed | technical | Ruled by CTO agent, 2026-12-09: Move all three affordances into the in-flow top utility strip and always attach `watchInstallPrompt` when non-standalone - prevents Update/iOS bottom collisions, preserves the single `aria-live` region, and keeps Chromium's native bottom mini-infobar suppressed after dismissal. |
| Brand-survival threshold (`none` vs `single-user incident` vs `aggregate pattern`) | technical | Ruled by CTO agent, 2026-12-09: `none` - touches no `SENSITIVE_PATH_RE`/auth/payment/DB/PII surface (matching prior `DashboardShell` overlap-fix precedent), avoids over-escalating to rank-2 `aggregate pattern` or CPO/GDPR gates, and retains the full non-sensitive review floor. |
| Co-occurrence policy when Update available and Install app/iOS A2HS are active simultaneously | technical | Ruled by CTO agent, 2026-12-09: Priority single-slot (`Update available` > `Install app` > `iOS A2HS`), dismissing Update reveals any queued Install/iOS affordance with independent dismissal flags - keeps top chrome <= ~56px (below `ChatSurface`'s `NEAR_BOTTOM_PX = 80`) and preserves mobile keyboard viewport height. |
| Utility bar microcopy and visual hierarchy (`Install Soleur on this device.` + `Install app` outlined button + ghost `X`, vs `Update available` + gold `Reload` + ghost `X`) | taste | Reviewed by CPO and UX Design Lead against `brand-guide.md` (Solar Forge / Solar Radiance, Inter operator surface, declarative non-promotional copy); keeps `"Install app"`, `"Update available"`, `"Reload"`, and iOS A2HS copy verbatim for continuity. |
