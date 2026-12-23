---
title: "SSR Promise.all Concurrency, Warm-SWR Revalidation Testing, and Solar Radiance Contrast (#14429)"
date: 2026-12-22
category: frontend-patterns
module: apps/web-platform
tags:
  - nextjs
  - ssr
  - promises
  - swr
  - vitest
  - accessibility
  - wcag-contrast
  - repo-connect
pr: 14532
issue: 14429
---

# Learning: SSR Promise.all Concurrency, Warm-SWR Revalidation Testing, and Solar Radiance Contrast (#14429)

## Problem

While implementing the G10 not-eligible reconnect banner (`#14429`, PR `#14532`) across `SettingsPage`, `GET /api/kb/tree`, `KbLayout`, `ProjectSetupCard`, and `KbSyncStatus`, three subtle issues surfaced during the 12-seat review and ADR-267 fix round:

1. **Unattached promise rejection window when removing an SSR waterfall:** Starting `const workspaceIdentityPromise = resolveWorkspaceIdentityForSettings(...)` before `await resolveRepoConnectionState(...)` and joining it later in `Promise.all([workspaceIdentityPromise, heldRoutePromise])` eliminated the sequential RTT waterfall, but left `workspaceIdentityPromise` without a rejection handler across the intermediate `await` (up to 1,000 ms). If `workspaceIdentityPromise` rejected first — or if `resolveRepoConnectionState` threw before reaching `Promise.all` — Node.js could observe an `unhandledRejection`.
2. **Testing warm-SWR revalidation failures in Vitest:** Verifying that `KbLayout` suppresses the not-eligible banner when a warm SWR cache later revalidates with HTTP 404 (`NoProjectState`) or 503 (`WorkspaceNotReady`) failed on three successive attempts because (a) `mockResolvedValueOnce` raced with SWR's immediate revalidation under `dedupingInterval: 0`, (b) synthetic `window.dispatchEvent(new Event("focus"))` was throttled by SWR's 5,000 ms `focusThrottleInterval`, and (c) testing at `mockPathname = "/dashboard/kb"` rendered `<DesktopPlaceholder />` instead of `{children}` so a child probe never mounted.
3. **Solar Radiance (light theme) contrast on amber desync chips:** Replacing an undefined token (`text-soleur-text-warning`) with `text-amber-700 dark:text-amber-400` in `KbSyncStatus` produced ~4.35:1 contrast on Solar Radiance `bg-soleur-bg-surface-1` (`#f4eedf`), below the 4.5:1 WCAG 2.1 AA threshold for `text-xs` body copy.

## Solution

1. **Single synchronous `Promise.all` chain for dependent + independent SSR branches (`apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx`):**
   ```ts
   const [{ needsReconnect, connectionNotEligible, heldRoute }, workspaceIdentity] =
     await Promise.all([
       resolveRepoConnectionState(
         repoData?.repo_status ?? null,
         repoData?.github_installation_id ?? null,
         user.id,
         active.ok ? active.workspaceId : undefined,
       ).then(async (connectionState) => {
         const nextHeldRoute: HeldRouteState = connectionState.connectionNotEligible
           ? "unavailable"
           : /* ... */;
         return { ...connectionState, heldRoute: nextHeldRoute };
       }),
       resolveWorkspaceIdentityForSettings(supabase, service),
     ]);
   ```
   Both promises are attached synchronously on the same microtask turn, preserving full I/O overlap with zero unattached-promise window.

2. **Deterministic warm-SWR revalidation harness (`apps/web-platform/test/kb-layout.test.tsx`):**
   - Declare a stateful `let phase: "ok" | "error" = "ok"` in the outer test scope closed over by `global.fetch = vi.fn(...)` returning a fresh `new Response(JSON.stringify(...), { status, headers })` per call (avoiding both `mockResolvedValueOnce` race fragility and `tsc` `Promise<Response>` type mismatches).
   - Mount at a content route (`mockPathname = "/dashboard/kb/INDEX.md"`) with a populated tree so `{children}` renders, capture `useKb().refreshTree` via a tiny `<RefreshProbe />`, flip `phase = "error"`, and invoke `await act(async () => { await triggerRefresh?.(); })`.

3. **AA-compliant light-theme amber token (`apps/web-platform/components/kb/kb-sync-status.tsx`):**
   - Upgrade `text-amber-700 dark:text-amber-400` to `text-amber-800 dark:text-amber-400` (~6.1:1 on `#f4eedf`, >10:1 on dark `#141414`), and expose semantic `data-variant={variant}` on the chip so component tests assert state semantics rather than brittle utility class strings.

## Key Insight

- Removing an async waterfall in Node.js / Next.js Server Components by hoisting a promise above an `await` creates a floating-rejection window unless both branches are attached synchronously inside one `Promise.all` (or `.catch(() => {})` is attached immediately, as in `Promise.race` timeouts).
- When testing SWR warm-cache error transitions, drive revalidation explicitly through the exposed mutate/refresh hook with stateful `Response`-returning stubs rather than relying on `mockResolvedValueOnce` counts or `focus` events.
- Check light-theme surface luminance (`--soleur-bg-surface-1: #f4eedf` in Solar Radiance) when choosing Tailwind color stops: `amber-700` fails WCAG AA for small text on warm cream surfaces where `amber-800` / `amber-900` passes cleanly.

## Session Errors

1. **`tsc --noEmit` failed on `test/kb-route-helpers.test.ts` (`TS2554: Expected 1 arguments, but got 0` on `new InstallationNotBoundError()`).**
   - **Triage:** one-off.
   - **Recovery:** Passed `TEST_INSTALLATION_ID` to `new InstallationNotBoundError(TEST_INSTALLATION_ID)`.
   - **Prevention:** Read the error constructor signature before writing test fixtures; run `npm run typecheck` immediately after adding new error test cases.

2. **Warm-SWR revalidation test in `test/kb-layout.test.tsx` required multiple iterations (`mockResolvedValueOnce` race, `focusThrottleInterval` throttling, `DesktopPlaceholder` hiding child probe at `/dashboard/kb`, and plain mock object failing `tsc` `Promise<Response>`).**
   - **Triage:** recurring (Next.js/SWR component test pattern).
   - **Recovery:** Switched to a stateful `phase` flag returning `new Response(...)`, mounted at `/dashboard/kb/INDEX.md`, and triggered revalidation via `useKb().refreshTree()`.
   - **Prevention:** For SWR revalidation tests, always return fresh `new Response(...)` instances keyed off a mutable test phase and trigger revalidation via the exposed context refresh/mutate callback instead of synthetic `focus` events or `mockResolvedValueOnce` chains.

3. **`emit-review-trailer.sh` invoked at `${CLAUDE_PLUGIN_ROOT}/scripts/emit-review-trailer.sh` (rc 127).**
   - **Triage:** one-off.
   - **Recovery:** Used the canonical path `${CLAUDE_PLUGIN_ROOT}/skills/review/scripts/emit-review-trailer.sh`.
   - **Prevention:** Copy script paths verbatim from the skill reference (`review/SKILL.md` / `risk-tier-and-fix-rounds.md`) rather than reconstructing paths from memory.

4. **`gh pr diff 14324` returned HTTP 406 (>20k lines).**
   - **Triage:** one-off (GitHub API diff ceiling on a prior large PR).
   - **Recovery:** Verified the historical commit locally via `git log origin/main --grep="(#14324)" -1 --stat`.
   - **Prevention:** Prefer local `git log` / `git show` over `gh pr diff` when inspecting already-merged PRs.

5. **Fix-round 1 introduced an unattached `workspaceIdentityPromise` rejection window across `await resolveRepoConnectionState(...)` in `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx` (caught by 4 ADR-267 fix-round seats).**
   - **Triage:** recurring (async waterfall removal anti-pattern in SSR/route handlers; already fixed inline in commit `3652f3cf9e`).
   - **Recovery:** Wrapped `resolveRepoConnectionState(...).then(...)` and `resolveWorkspaceIdentityForSettings(...)` synchronously inside a single `await Promise.all([...])`.
   - **Prevention:** Never start an async promise before an unrelated `await` without either joining both branches synchronously in one `Promise.all` or attaching an immediate `.catch(() => {})` handler (matching `lib/repo-status.ts`).

6. **`bash scripts/test-all.sh --print-selection` stalled for >1m48s with a Bun version mismatch warning (`Bun 1.5.0 installed, expected 1.4.4`).**
   - **Triage:** one-off / local environment noise.
   - **Recovery:** Cancelled the hung background command and verified affected suites directly with Vitest, Next.js build, and Playwright `nav-states`.
   - **Prevention:** Bound exploratory `--print-selection` previews with a short timeout or check toolchain version alignment when a runner prints a version mismatch warning and stops emitting output.

## Tags
category: frontend-patterns
module: apps/web-platform
