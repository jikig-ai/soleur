---
title: "Retiring an Action Class in UI While Preserving WORM Audit Compatibility"
date: 2026-12-26
category: best-practices
tags: [scope-grants, action-class, worm-audit, react-19, nextjs, dependency-cruiser, tdd]
issue: "#14716"
pr: "#14731"
---

# Retiring an Action Class in UI While Preserving WORM Audit Compatibility

## Problem

After backend retirement of `security.cve_alert` (`PR #14704`, `ADR-350`), three founder-facing UI surfaces still advertised or routed into the retired class:

1. `Settings → Scope Grants` rendered a grantable `Security / CVE security alert` row that failed with unstyled `"Failed to save (410)"` (dead `text-soleur-text-danger` token) and displayed pre-existing unrevoked rows as `"Active at ..."`.
2. `RuntimeExplainerBanner` iterated `ACTION_CLASSES_BY_CATEGORY` and listed `Security — CVE security alert` to every new founder.
3. Legacy `cve-*` / `secret-scan-*` `TodayCard` rows offered `Spawn CVE bump agent` / `Spawn secret-rotate agent` buttons leading into a dead `403 no_active_grant → Settings → Scope grants` loop with no `Discard` affordance.

Simply deleting `"security.cve_alert"` from `ACTION_CLASSES` or `ACTION_CLASS_COPY` is forbidden by `ADR-350`: historical WORM audit rows (`action_sends`, `scope_grants`) still resolve titles via `humanTitle()` and require `POST /api/scope-grants/revoke` to stay reachable.

## Solution

1. **Filter at the single active-UI chokepoint (`ACTION_CLASSES_BY_CATEGORY`)** in `apps/web-platform/lib/messages/action-class-copy.ts` using `!isRetiredActionClass(ac)`, while leaving `ACTION_CLASSES`, `ACTION_CLASS_COPY`, `CATEGORY_ORDER`, and `humanTitle()` untouched. Both `ScopeGrantsPage` and `RuntimeExplainerBanner` already skip empty category arrays, so `"Security"` disappears cleanly without deleting registry entries.
2. **Re-export pure predicates through `lib/messages/action-class-copy.ts`** (`isKnownActionClass`, `isRetiredActionClass`) rather than importing `server/scope-grants/action-class-map.ts` directly from `"use client"` components, keeping `.dependency-cruiser.cjs` (`no-client-to-server-secret`) green with zero baseline churn.
3. **Narrow unknown DB rows at Server Component ingestion and mirror to Sentry:** widen raw Supabase `scope_grants` rows as `RawGrantRow` (`action_class: string`), check `!isKnownActionClass(r.action_class)` before building `activeByClass`, and call `reportSilentFallback(...)` per `cq-silent-fallback-must-mirror-to-sentry` so schema/partial-deploy drift never silently hides an un-revocable active grant.
4. **Keep retired revocation inside `ScopeGrantRow` with fail-closed termination:** run all React hooks unconditionally, consolidate retired handling into a single `if (isRetired)` block (`justRevoked` `role="status"` → `!committedTier` `null` → revoke-only `rounded-none` card), clear `justRevoked` unconditionally on `currentTier` prop sync, guard `grantedAt` against `Invalid Date` with `suppressHydrationWarning`, map `TimeoutError` (`DOMException`) to plain-language timeout copy, and replace dead `text-soleur-text-danger` with `text-red-700 dark:text-red-400`.
5. **Dispatch legacy retired alerts to a dedicated `RetiredGitHubAlertCard` in `today-card.tsx`:** preserve Art. 14 redaction (`redactGithubSourcedText` inside `parseCveHeader`, zero `draft-preview-body`), support real `Secret scan alert #<n>: <type>` wire strings, extract shared `useOptimisticDiscard` across `KbDriftCard` and `RetiredGitHubAlertCard`, and pass Send-free `409 draft_already_approved` copy.

## Session Errors

| # | Error | Recurring? | Disposition |
|---|-------|-----------|-------------|
| 1 | Planning subagent wrote `Class` values `technical (CTO)` / `product (CPO)` and `**Approved — ...**` in `decision-challenges.md`, failing `technical-ruling-gate.sh --branch` (`trg_rc=1`). | one-off | Fixed inline before `soleur:work` (`technical` / `taste` + `Ruled by CTO agent, 2026-12-26: ...`). |
| 2 | `check_deps.sh` invoked without `--auto` stalled on interactive prompt when `PEN_CLI_KEY` was unset. | one-off | Cancelled and drove headless `@pen.dev/cli` directly with Doppler `PENCIL_CLI_KEY`. |
| 3 | Invoked dropped Vitest 4 flag `--reporter=basic`, wrong anti-slop filename `scan-anti-slop.mjs` (actual: `tier1-scan.ts`), and bare `depcruise` without `--ignore-known .dependency-cruiser-known-violations.json`. | one-off | Corrected commands and verified all gates green (`211/211`, `SLOP_RC=0`, `DEPCRUISE_KNOWN_RC=0`). |
| 4 | Initial implementation cast `(rows ?? []) as ActiveGrant[]` before `isKnownActionClass` (making narrowing a compile-time no-op) and omitted `reportSilentFallback` on the unknown-class drop; test suite also lacked an unparseable `parseCveHeader` case and positive active-row counts. | recurring (guarded by review) | Fixed inline during review (`03da1e33e1`), verified clean by ADR-267 fix-round pass. |

1. **`decision-challenges.md` schema mismatch (`technical-ruling-gate.sh` exit 1):**
   **Prevention:** Always run `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/technical-ruling-gate.sh" --branch` immediately after planning returns and use exact `technical` / `taste` / `operator (<category>)` class tokens with `Ruled by CTO agent, <date>: <decision> - <rationale>`.
2. **`check_deps.sh` interactive stall without `--auto`:**
   **Prevention:** Pass `--auto` (or `--check-adapter-drift`) in non-interactive shells, or pass `PEN_CLI_KEY` via `doppler run -p soleur -c dev` before probing headless Pencil readiness.
3. **Dropped CLI flags and baseline flags (`vitest --reporter=basic`, `scan-anti-slop.mjs`, bare `depcruise`):**
   **Prevention:** Verify script filenames with `ls` before invoking (`tier1-scan.ts`) and always pass `--ignore-known .dependency-cruiser-known-violations.json` when running `depcruise` locally.
4. **Type narrowing after `as` cast and silent fallback without Sentry mirror:**
   **Prevention:** Narrow raw Supabase rows (`action_class: string`) with `isKnownActionClass` before inserting into typed maps, mirror unexpected drops with `reportSilentFallback`, and pair every negative UI assertion with a positive control and real fallback fixture.
