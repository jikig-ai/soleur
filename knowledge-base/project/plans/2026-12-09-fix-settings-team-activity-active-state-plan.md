---
title: "fix: Settings Team Activity nav tab co-activates Members"
type: fix
date: 2026-12-09
slug: fix-settings-team-activity-active-state
branch: feat-one-shot-settings-team-activity-active
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# fix: Settings Team Activity nav tab co-activates Members

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** 5 (`Proposed Solution`, `Research Insights`, `Technical Considerations`, `Test Scenarios`, `Dependencies & Risks`)
**Research agents used:** Precedent-Diff & Pattern Reviewer, Verify-the-Negative & Security Auditor, Test Design & Harness Reviewer, Architecture & Attribution Verifier (plus earlier Repo Research Analyst, Learnings Researcher, SpecFlow Analyzer, CPO Advisory, DHH Plan Reviewer, Kieran Plan Reviewer, Code Simplicity Reviewer)

### Key Improvements

1. **Precedent-Diff (Phase 4.4) verified against all 5 repo route matchers:** Confirmed `isRouteActive` aligns cleanly with `segmentToDrillLevel`, `isKbDocView`, `middleware.ts`, `isSameDocTarget`, and `lib/nav-resume.ts`, violates zero `apps/web-platform/.dependency-cruiser.cjs` client/server boundaries, and harmonizes with Next.js `~16.4.6` default `trailingSlash: false`.
2. **Verify-the-Negative (Phase 4.45) closed 2 precision gaps:** Confirmed zero 5th raw `pathname.startsWith` active-route site across all of `components/` and `app/` (including outside `(dashboard)`), tightened AC-A wording to `settings-shell.tsx` + `lib/route-active.ts` (backing AC6 with a 4-line Vitest source assertion), reconciled `?query`/`#hash` non-rooted rejection across prose and T3, and added `test/dashboard-mount-fetch-dedup.test.tsx` + `test/repo-wide-containment.test.ts` to T8.
3. **Component harness realism caught 4 real Vitest gotchas in `dashboard-layout-sidebar-settings.test.tsx` & `inbox-nav-badge.test.tsx`:** Documented exact mock fixes (`warnSilentFallback: vi.fn()`, `cleanup()` before `vi.unstubAllGlobals()`, isolated `<SWRConfig value={{ provider: () => new Map() }}>` + clean `fetchMock` payload without `repoUrl`/`workspaceId`, `localStorage` reset, and `mockReturnValueOnce` in `inbox-nav-badge.test.tsx`) so `soleur:work` hits zero surprise harness failures.

### New Considerations Discovered

- `test/dashboard-layout-sidebar-settings.test.tsx` currently runs `vi.unstubAllGlobals()` *before* `cleanup()`, which lets unmounting SWR hooks hit `setup-dom.ts`'s fail-loud `blockedFetch` once `/dashboard/inbox` triggers immediate SWR fetches; swapping to `cleanup(); vi.unstubAllGlobals();` prevents teardown flakes.
- `test/members-tab-visibility.test.ts` had no static assertion checking `settings-shell.tsx` for the AC-A literal `"/dashboard/settings/team"`; adding a 4-line assertion in `test/settings-sidebar-collapse.test.tsx` mechanically enforces AC6.
- Both `app/(dashboard)/dashboard-shell.tsx` and `components/dashboard/inbox-nav-badge.tsx` match `ADR-049`'s `work` Step 2.5 diff predicate (`e2e/nav-states-shell.e2e.ts`).

## Overview

Clicking **Team Activity** (`/dashboard/settings/team-activity`) in the Settings sidebar highlights both **Members** (`/dashboard/settings/team`) and **Team Activity** simultaneously with the active treatment (`aria-current="page"`, 3px gold left-edge bar, gold icon/text, tinted background).

The root cause is raw string prefix matching (`pathname.startsWith(tab.href)`) without a URL path-segment boundary (`/`). Because `"/dashboard/settings/team-activity"` starts with `"/dashboard/settings/team"`, both tabs evaluate as active. An audit of all client sidebar navigation components in `apps/web-platform/` found three additional sibling sites using raw `pathname.startsWith(...)` without a segment boundary (`DashboardShell` primary nav loop, `DashboardShell` `releasesActive`, and `InboxNavBadge` `onInboxRoute`).

This plan introduces a tiny pure segment-boundary matcher (`isRouteActive` in `apps/web-platform/lib/route-active.ts`), wires it into `SettingsShell`, `DashboardShell`, and `InboxNavBadge`, fixes the stale `/dashboard/settings/members` fixture in `apps/web-platform/test/settings-sidebar-collapse.test.tsx` that masked the collision, and adds unit and component regression tests covering all Settings and Dashboard routes in both expanded and collapsed rail states.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Problem Statement / Motivation

1. **Live user-facing defect:** When the `team-workspace-invite` feature flag is enabled for an organization, `resolveMembersTab()` (`apps/web-platform/server/members-tab.ts`) supplies `{ href: "/dashboard/settings/team", label: "Members" }` and `SettingsLayout` (`apps/web-platform/app/(dashboard)/dashboard/settings/layout.tsx`) supplies `{ href: "/dashboard/settings/team-activity", label: "Team Activity" }`. In `SettingsShell` (`apps/web-platform/components/settings/settings-shell.tsx`), active-state resolution runs:

   ```ts
   const active =
     tab.href === "/dashboard/settings"
       ? pathname === "/dashboard/settings"
       : pathname.startsWith(tab.href);
   ```

   On `/dashboard/settings/team-activity`, both **Members** and **Team Activity** satisfy `pathname.startsWith(tab.href)`, rendering two `aria-current="page"` links and two active gold highlights at once.

2. **Why tests missed it:** `apps/web-platform/test/settings-sidebar-collapse.test.tsx` passed a fictional href `"/dashboard/settings/members"` for `membersTab` instead of the production href `"/dashboard/settings/team"` from `resolveMembersTab()`, and only tested `aria-current` on `/dashboard/settings/billing`.

3. **Sibling latent defect class:** Three other client sidebar nav matchers use raw `pathname.startsWith(...)` without a `/` boundary:
   - `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` (`DashboardShell` primary nav loop: `pathname.startsWith(item.href)`)
   - `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` (`releasesActive = pathname.startsWith(RELEASES_HREF)`)
   - `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` (`onInboxRoute = (usePathname() ?? "").startsWith("/dashboard/inbox")`)

## Proposed Solution

### 1. Pure Segment-Boundary Helper (`apps/web-platform/lib/route-active.ts`)

Create a small, dependency-free, pure function that mirrors the codebase's established segment-boundary idiom (`segmentToDrillLevel` in `apps/web-platform/hooks/segment-to-drill-level.ts` and `middleware.ts`):

```ts
// apps/web-platform/lib/route-active.ts

/**
 * Segment-boundary route active predicate for rooted URL pathnames.
 *
 * Matches `pathname` against `href` on exact equality or a `/` segment
 * boundary (`${href}/...`), so sibling prefixes such as
 * `/settings/team-activity` never co-activate `/settings/team`.
 * Compares rooted pathnames only (leading `/` required; not for query-param tabs).
 */
export function isRouteActive(
  pathname: string | null | undefined,
  href: string,
  options?: { exact?: boolean },
): boolean {
  if (!pathname?.startsWith("/") || !href.startsWith("/")) return false;
  const normPath = pathname.replace(/\/+$/, "");
  const normHref = href.replace(/\/+$/, "");
  if (options?.exact) return normPath === normHref;
  return normPath === normHref || normPath.startsWith(`${normHref}/`);
}
```

### 2. Wire `isRouteActive` into Settings & Sibling Sidebar Nav Components

- **`apps/web-platform/components/settings/settings-shell.tsx`** (`SettingsShell` tab loop):

  ```ts
  const active = isRouteActive(pathname, tab.href, {
    exact: tab.href === "/dashboard/settings",
  });
  ```

  - Preserves exact-only behavior for General (`/dashboard/settings`) so sub-routes never re-activate General.
  - Preserves nested-child highlighting for non-root tabs (e.g., `/dashboard/settings/scope-grants/egress-audit` keeps **Scope Grants** active).
  - Fixes `/dashboard/settings/team-activity` so ONLY **Team Activity** is active and **Members** (`/dashboard/settings/team`) is inactive.
  - Preserves AC-A (`server/members-tab.ts`): keeps zero literal `"/dashboard/settings/team"` strings in `settings-shell.tsx` (and `lib/route-active.ts`), including comments.
  - Preserves `<NavLink>` (ADR-255), `useRailCollapsed()` (ADR-047 / ADR-158), and `iconForHref` (untouched).

- **`apps/web-platform/app/(dashboard)/dashboard-shell.tsx`** (`DashboardShell`):
  - `releasesActive`: `const releasesActive = isRouteActive(pathname, RELEASES_HREF);`
  - Primary nav loop (collapsing the unreachable `|| drill === "chat"` branch inside `{drill === null ? ...}`):

    ```ts
    const active = isRouteActive(pathname, item.href, {
      exact: item.href === "/dashboard",
    });
    ```

    (Continues keying on canonical `item.href`, NOT sticky-resumed `kbEntryHref`.)

- **`apps/web-platform/components/dashboard/inbox-nav-badge.tsx`** (`InboxNavBadge`):
  - `const onInboxRoute = isRouteActive(usePathname(), "/dashboard/inbox");`

### 3. Regression & Unit Test Coverage

- **`apps/web-platform/test/route-active.test.ts`** (new, `unit` layer): table-driven tests for `isRouteActive` (exact matches, nested child routes, adversarial sibling prefixes like `/team-activity` vs `/team`, `exact: true`, root `"/"`, trailing slashes including `///`, `null`/`undefined`/`""`, non-rooted strings like `"?foo=1"`, `"#section"`, relative `"team/a"`, and external `"https://example.com/a"`, query-suffixed path `"/dashboard/settings/team?tab=1"` against `"/dashboard/settings/team"`, case sensitivity, and `%2F` encoded slashes).
- **`apps/web-platform/test/settings-sidebar-collapse.test.tsx`** (edit, `unit` / component layer):
  - Fix the stale `membersTab` fixture from `"/dashboard/settings/members"` to the production href `"/dashboard/settings/team"`.
  - Parameterized regression matrix across ALL Settings routes (`/dashboard/settings`, `/dashboard/settings/`, `/dashboard/settings/conversation-names`, `/dashboard/settings/services`, `/dashboard/settings/scope-grants`, `/dashboard/settings/scope-grants/egress-audit`, `/dashboard/settings/billing`, `/dashboard/settings/team`, `/dashboard/settings/team/invite`, `/dashboard/settings/team-activity`, `/dashboard/settings/privacy`, plus adversarial sibling `/dashboard/settings/team2`) verifying BOTH:
    1. Exact per-link `aria-current="page"` and active styling classes (`bg-soleur-accent-gold-fill/10`, `text-soleur-accent-gold-text`, and absence of the active left-bar `span[aria-hidden="true"]` on inactive tabs).
    2. Exact count assertion (`nav.querySelectorAll('[aria-current="page"]')` length equals `1` on tabbed routes, `0` on `/dashboard/settings/privacy` and unknown siblings).
  - Run the `/dashboard/settings/team-activity` vs `/dashboard/settings/team` assertion in **both expanded (`collapsed={false}`) and collapsed (`collapsed={true}`)** rail states.
  - Add a 4-line static assertion reading `components/settings/settings-shell.tsx` via `readFileSync(path.join(__dirname, "..", "components/settings/settings-shell.tsx"), "utf8")` and asserting `expect(src).not.toContain("/dashboard/settings/team")` to mechanically pin AC6.
- **`apps/web-platform/test/dashboard-layout-sidebar-settings.test.tsx`** (edit, `unit` / component layer):
  - Add `warnSilentFallback: vi.fn()` to the `@/lib/client-observability` mock (required because rendering at `/dashboard/inbox` activates `InboxNavBadge`'s immediate SWR fetch whose `onError` calls `warnSilentFallback`).
  - Swap `afterEach` order to `cleanup(); vi.unstubAllGlobals();` so unmounting SWR hooks never hit `setup-dom.ts`'s fail-loud `blockedFetch`.
  - Wrap `Wrap` in `<SWRConfig value={{ provider: () => new Map() }}>`, clear `localStorage.removeItem("soleur:sidebar.main.collapsed")` in `beforeEach`, and return `{ isAdmin: false, hasEffectiveKey: true, items: [], releases: [], issues: [], invites: [], memberships: [] }` from `fetchMock` (omitting `repoUrl`/`workspaceId` so `ConversationsNavBadge` keeps its SWR key `null` and does not hit the minimal Supabase mock).
  - Add active-state assertions (scoped to `<aside>` since `Releases` sits in the footer outside `<nav>`) covering `/dashboard`, `/dashboard/`, `/dashboard/inbox`, `/dashboard/inbox/email/123`, `/dashboard/releases`, `/dashboard/releases/v1` (exact count `1`), and adversarial sibling prefixes `/dashboard/inbox-archive` and `/dashboard/releases-beta` (exact count `0`).
- **`apps/web-platform/test/inbox-nav-badge.test.tsx`** (edit, `unit` / component layer):
  - Using `usePostFcpMock.mockReturnValueOnce(false)` and `usePathnameMock.mockReturnValueOnce(...)` (since `beforeEach` resets only `useSWRMock`), add pre-FCP route-primary gating tests confirming `/dashboard/inbox/email/123` passes the live SWR key while `/dashboard/inbox-archive` and `null` pathname stay deferred (`null` SWR key).

### Research Insights (Deepen-Plan)

**Implementation Details & Edge Cases Verified:**

- **Next.js URL normalization (`next ~16.4.6`, `apps/web-platform/next.config.ts`):** `trailingSlash` is not overridden (default `false` in `node_modules/next/dist/server/config-shared.js`), and `server/index.ts` does not rewrite trailing slashes. In production, Next.js 308-redirects trailing-slash URLs and `usePathname()` returns clean pathnames; trailing-slash normalization inside `isRouteActive` is defensive hardening with zero conflict against `NavLink`'s `isSameDocTarget`.
- **`SettingsShell` active-bar DOM shape in collapsed mode:** When `collapsed={true}`, the active tab still renders `<span aria-hidden="true">` in the DOM with Tailwind class `"hidden"`, while inactive tabs omit the `<span>` completely (`{active && ...}`). Asserting `membersLink.querySelector('span[aria-hidden="true"]') === null` holds cleanly in both expanded and collapsed states.
- **Footer `Releases` styling asymmetry in `DashboardShell`:** Unlike primary `<nav>` links, footer `Releases` uses neutral active styling (`bg-soleur-bg-surface-2 text-soleur-text-primary`) with no gold left bar; T6 asserts `aria-current="page"` and active link label uniformly across `<aside>`.

## Files to Create

- `apps/web-platform/lib/route-active.ts` — pure segment-boundary `isRouteActive(pathname, href, options?)` helper (~20 lines).
- `apps/web-platform/test/route-active.test.ts` — unit test suite for `isRouteActive` (~60 lines).

## Files to Edit

- `apps/web-platform/components/settings/settings-shell.tsx` — replace `pathname.startsWith(tab.href)` with `isRouteActive(pathname, tab.href, { exact: tab.href === "/dashboard/settings" })`.
- `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` — replace raw `pathname.startsWith(...)` in `releasesActive` and primary nav active check with `isRouteActive(...)` (dropping dead `|| drill === "chat"`).
- `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` — replace `(usePathname() ?? "").startsWith("/dashboard/inbox")` with `isRouteActive(usePathname(), "/dashboard/inbox")`.
- `apps/web-platform/test/settings-sidebar-collapse.test.tsx` — fix stale `/dashboard/settings/members` fixture to `/dashboard/settings/team`, add full route active-state matrix + exact-count assertions in expanded and collapsed states, and add 4-line AC6 zero-literal guard on `settings-shell.tsx`.
- `apps/web-platform/test/dashboard-layout-sidebar-settings.test.tsx` — add `warnSilentFallback` mock, isolate SWR cache + teardown order, and add `<aside>`-scoped primary nav + `Releases` active-state and adversarial sibling-prefix tests.
- `apps/web-platform/test/inbox-nav-badge.test.tsx` — add nested `/dashboard/inbox/email/123`, adversarial `/dashboard/inbox-archive`, and `null`-pathname pre-FCP gating tests using `*Once` mocks.

## Open Code-Review Overlap

None — queried open `code-review`-labeled issues (`gh issue list --label code-review --state open --limit 200`) across all planned file paths (`settings-shell.tsx`, `dashboard-shell.tsx`, `inbox-nav-badge.tsx`, `settings-sidebar-collapse.test.tsx`, `segment-to-drill-level.ts`); zero matches returned.

## Research Insights

### Premise Validation (Phase 0.6)

- **Existing UI vs. never-built:** Verified on `origin/main` that `SettingsShell` (`apps/web-platform/components/settings/settings-shell.tsx`), `SettingsLayout` (`apps/web-platform/app/(dashboard)/dashboard/settings/layout.tsx`), `resolveMembersTab()` (`apps/web-platform/server/members-tab.ts`), and `app/(dashboard)/dashboard/settings/team-activity/page.tsx` all exist. Static inspection reproduces the exact bug: `resolveMembersTab()` returns `{ href: "/dashboard/settings/team", label: "Members" }`, `SettingsLayout` constructs `activityTab = { href: "/dashboard/settings/team-activity", label: "Team Activity" }`, and `SettingsShell` computes `active` with `pathname.startsWith(tab.href)`. On `/dashboard/settings/team-activity`, both `"/dashboard/settings/team-activity".startsWith("/dashboard/settings/team")` and `"/dashboard/settings/team-activity".startsWith("/dashboard/settings/team-activity")` evaluate to `true`.
- **ADR corpus check:** Checked `ADR-047-nav-context-band-outside-swap.md`, `ADR-049-headless-visual-regression-gate.md`, `ADR-158-kb-file-tree-host-is-a-derived-value.md`, `ADR-255-canonical-action-feedback-contract.md`, and `ADR-259-field-rum-cwv-via-sentry-webvitals.md`. None reject segment-boundary route matching; `hooks/segment-to-drill-level.ts` (`segmentToDrillLevel`) already uses the canonical `pathname === root || pathname.startsWith(\`${root}/\`)` idiom.
- **Collision pre-check:** `gh pr list --state open --search "team-activity OR settings-shell"` returned only this branch's WIP PR (`#13823`) and the unrelated org-cutover PR (`#13557`). Zero colliding open PRs.

### Property List & Cut List (Phase 0.6b)

**Property List:**

1. Navigating to `/dashboard/settings/team-activity` activates ONLY the **Team Activity** tab (`aria-current="page"`, active styling) in `SettingsShell`, and NOT **Members** (`/dashboard/settings/team`), in both expanded and collapsed rail states.
2. Navigating to `/dashboard/settings/team` (or a nested child `/dashboard/settings/team/...`) activates ONLY **Members** and NOT **Team Activity**.
3. Navigating to any nested child route of a non-root Settings tab (e.g. `/dashboard/settings/scope-grants/egress-audit`) keeps its parent tab (**Scope Grants**) active, while `/dashboard/settings` activates ONLY **General** (exact match) and `/dashboard/settings/privacy` activates zero tabs (unchanged existing behavior).
4. Every sibling client sidebar navigation matcher in `apps/web-platform/` (`DashboardShell` primary nav loop, `DashboardShell` `releasesActive`, and `InboxNavBadge` `onInboxRoute`) uses the same segment-boundary matching invariant so no prefix-sharing sibling route can co-activate or false-match.

**Cut List:**

- Custom regex router / URL-parsing library → buys properties 1–4 → cut; a ~20-line pure helper using exact equality + `startsWith(\`${normHref}/\`)` (matching `hooks/segment-to-drill-level.ts` and `middleware.ts`) covers all four properties with zero dependencies.
- `middleware.ts` (`/api/billing`, `/api/checkout`) and `lib/safe-return-to.ts` (`/dashboard`) → server/auth security paths outside sidebar nav UI scope → cut from this PR (touching `middleware.ts` / `safe-return-to.ts` carries sensitive-path blast radius and separate test pins such as `verify-route-census.test.ts`; left untouched).
- Changing `iconForHref` duplicate `PeopleIcon` between Members and Team Activity → unasked visual design change requiring UX wireframe specification and careful AC-A compliance (`server/members-tab.ts`) → cut from this bug-fix PR.
- New `.pen` wireframe → visual layout, spacing, tokens, and copy are unchanged → cut; existing committed wireframes `knowledge-base/product/design/navigation/kb-nav-d4-bolder-drilled.pen` and `knowledge-base/product/design/navigation/single-nav-rail.pen` already specify the Settings sidebar rail active treatment.
- New CWV RUM wiring → `apps/web-platform/sentry.client.config.ts` already wires `Sentry.browserTracingIntegration` + `tracesSampler` globally per ADR-259 → cut.

### Codebase & Learnings Findings

- **Primary bug site:** `apps/web-platform/components/settings/settings-shell.tsx` (`SettingsShell` tab loop).
- **Sibling client nav sites with the same defect class:** `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` (`releasesActive` and primary nav loop) and `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` (`onInboxRoute`).
- **Already-safe nav sites (verified, no change needed):** `hooks/segment-to-drill-level.ts` (`segmentToDrillLevel`, `isKbDocView`), `components/kb/file-tree.tsx` (exact match), `components/chat/conversations-rail.tsx` (exact `conversationId` param match), `components/settings/egress-audit-view.tsx` (prop equality), `components/kb/kb-breadcrumb.tsx` (index), `lib/nav-resume.ts` (trailing `/` extraction). Zero `usePathname` / `aria-current` / `startsWith` nav checks exist in `app/` outside `(dashboard)`.
- **Existing nav invariants & guards:**
  - `apps/web-platform/test/nav-drill-authority.test.ts` (ADR-047 AC4c): forbids raw `.startsWith("/dashboard/(kb|settings|chat)")` literals outside `hooks/segment-to-drill-level.ts`. Putting `isRouteActive` in `apps/web-platform/lib/route-active.ts` with no `/dashboard/...` literals preserves this invariant.
  - `apps/web-platform/test/components/nav-channel-sweep.test.ts` (ADR-255): preserve `<NavLink>`; do not substitute `next/link` or raw `<a>`.
  - `apps/web-platform/test/nav-single-mount.test.ts` (ADR-047): do not alter workspace identity mounts.
  - `apps/web-platform/test/light-theme-tokenization.test.tsx`: preserve Soleur color token classes in `settings-shell.tsx`.
  - `apps/web-platform/test/dashboard-mount-fetch-dedup.test.tsx` & `apps/web-platform/test/repo-wide-containment.test.ts`: statically walk `dashboard-shell.tsx`, `components/dashboard/`, `lib/`, and `test/` — compatible with zero raw `fetch()` calls and app-local imports.
  - `ADR-049`: editing `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` and `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` triggers the headless `authenticated` Playwright gate (`e2e/nav-states-shell.e2e.ts`) in `work` Step 2.5 (runs offline against mock-Supabase).
- **Institutional learnings applied:**
  - `knowledge-base/project/learnings/2026-03-20-middleware-prefix-matching-bypass.md` — segment-boundary idiom + adversarial sibling-prefix tests.
  - `knowledge-base/project/learnings/2026-11-09-a-fix-round-closes-the-instance-the-reviewer-named-and-leaves-its-sibling-arms.md` — sweep sibling client nav `startsWith` matchers in the same fix.
  - `knowledge-base/project/learnings/2026-04-17-alignment-fixes-must-verify-both-toggle-states.md` — verify both expanded and collapsed rail states in `SettingsShell`.
  - `knowledge-base/project/learnings/ui-bugs/2026-06-04-exactly-one-affordance-across-composition-boundary-needs-integration-count-assertion.md` — assert BOTH per-link `aria-current` AND an exact count of `1` active tab per route.
  - `knowledge-base/project/learnings/2026-05-06-test-public-dom-contract-not-setstate-side-effects.md` — assert public DOM/ARIA contract (`aria-current="page"`).
- **External research decision (Phase 1.6):** Skipped — strong local context (`segmentToDrillLevel`, `middleware.ts`, `RailSlotHarness` already establish the exact patterns).
- **Community discovery & functional overlap (Phases 1.5 / 1.5b):** No uncovered stacks (TypeScript/Next.js); no overlapping community skill applies.

### Verify-the-Negative Audit (Deepen-Plan Phase 4.45)

| Negative Claim | Verdict | Citation |
|---|---|---|
| No file in `Files to Create` / `Files to Edit` matches `SENSITIVE_PATH_RE` | `confirms` | Tested all 8 paths against `preflight/SKILL.md` Check 6 §6.1 `SENSITIVE_PATH_RE` → 0 matches; `apps/web-platform/.dependency-cruiser.cjs` (`SECRET_PATH = "^server/"`) → 0 direct/transitive server edges |
| `settings-shell.tsx` contains zero occurrences of `"/dashboard/settings/team"` | `confirms` | `components/settings/settings-shell.tsx` (`STATIC_SETTINGS_TABS`, `TAB_ICONS`, `iconForHref`, `SettingsShell`) → 0 matches; mechanically pinned via new static test in `test/settings-sidebar-collapse.test.tsx` |
| No 5th raw `pathname.startsWith` active-route/nav-badge site in `components/` or `app/` | `confirms` | Audited all 81 `startsWith(`, 27 `usePathname`, and 9 `aria-current` sites across `components/`, `app/(dashboard)/`, `(auth)`, `(public)`, `internal`, `shared`; exactly the 4 planned sites match |
| Removing `\|\| drill === "chat"` in `DashboardShell` breaks zero tests | `confirms` | Inside `{drill === null ? ...}` (`dashboard-shell.tsx`); audited all 7 `DashboardShell` Vitest suites + `e2e/nav-states-shell.e2e.ts` → 0 dependencies (`nav-rail-drill.test.tsx` asserts primary nav unmounts on `/dashboard/chat/x`) |

## Technical Considerations

- **Architecture impacts:** None — pure client utility (`apps/web-platform/lib/route-active.ts`, zero imports, zero `apps/web-platform/.dependency-cruiser.cjs` violations) consumed by three existing client components; zero server, API, schema, or auth changes. Does not alter `ADR-047` portal architecture, `ADR-158` KB tree host derivation, or `ADR-255` `<NavLink>` action feedback.
- **Performance implications:** Negligible — `isRouteActive` performs two leading-slash checks, two trailing-slash `.replace(/\/+$/, "")` calls, and a single prefix comparison per nav item (7–8 items per render). Adds zero React hooks, effects, fetches, or DOM nodes.
- **Security considerations:** Zero auth/trust-boundary changes. Preserves AC-A (`server/members-tab.ts`): the literal `"/dashboard/settings/team"` string is never introduced in `settings-shell.tsx` (or `lib/route-active.ts`) — `settings-shell.tsx` continues reading `tab.href` dynamically.
- **NFR impacts:** Checked `knowledge-base/engineering/architecture/nfr-register.md` (49 entries) — no navigation/a11y NFR exists; aligns with **NFR-011** (automated dashboard functional testability).
- **Wireframe governance (`wg-ui-feature-requires-pen-wireframe`):** Visual layout, spacing, tokens, and copy are unchanged. Existing committed wireframes cover this exact Settings rail surface:
  - `knowledge-base/product/design/navigation/single-nav-rail.pen` (134,337 bytes; frame `03 — Drilled: Settings (Members)` / `6nqA8` → `settings sub-nav` / `VtPoZ`, specifying single active tab with `Members` active and `Team Activity` inactive as sibling rows).
  - `knowledge-base/product/design/navigation/kb-nav-d4-bolder-drilled.pen` (25,901 bytes; frame `D4-bolder — Settings drilled` / `0JVSl` → `Settings Nav` / `WFmmk`, specifying the D4-bolder active-row treatment).

## User-Brand Impact

- **If this lands broken, the user experiences:** Clicking **Team Activity** in the Settings sidebar highlights both **Members** and **Team Activity** simultaneously (or breaks active highlighting on nested routes such as **Scope Grants → Egress Audit**), causing navigation confusion in Settings.
- **If this leaks, the user's workflow is exposed via:** No data, credential, or permission exposure — this change touches only client-side active-link boolean predicates (`aria-current="page"` and highlight classes) and has zero auth, server, or tenant-isolation surface.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Chosen `none` rather than `aggregate pattern` or `single-user incident` because a mis-highlighted sidebar link cannot leak data, corrupt state, or block any user action, and no file in `## Files to Create` or `## Files to Edit` matches `SENSITIVE_PATH_RE`.

## Observability

Field Core Web Vitals (LCP, CLS, INP, FCP, TTFB) are already wired globally via `Sentry.browserTracingIntegration` + `tracesSampler` in `apps/web-platform/sentry.client.config.ts` (ADR-259); this pure client predicate fix adds zero network fetches, effects, or layout shifts, so no additional RUM instrumentation is needed.

```yaml
liveness_signal:
  what: "HTTP 200 JSON health check carrying deployed build_sha on apps/web-platform"
  cadence: "60s via Better Stack uptime monitor"
  alert_target: "operator email via Better Stack"
  configured_in: "apps/web-platform/server/index.ts (/health route) + apps/web-platform/server/health.ts (buildHealthResponse)"

error_reporting:
  destination: "Sentry web-platform project via NEXT_PUBLIC_SENTRY_DSN (apps/web-platform/sentry.client.config.ts)"
  fail_loud: "Uncaught client render errors in SettingsShell/DashboardShell/InboxNavBadge surface to Next.js error boundary and Sentry captureException; isRouteActive guards nullish pathname to avoid TypeError"

failure_modes:
  - mode: "Duplicate or missing aria-current='page' highlight across sibling prefix routes (e.g. /dashboard/settings/team vs /dashboard/settings/team-activity)"
    detection: "Automated Vitest component + unit regression suite (test/route-active.test.ts, test/settings-sidebar-collapse.test.tsx, test/dashboard-layout-sidebar-settings.test.tsx, test/inbox-nav-badge.test.tsx) running on every PR in CI; plus Playwright nav-states-shell.e2e.ts structural gate (ADR-049)"
    alert_route: "GitHub Actions required check failure blocking merge"

logs:
  where: "Sentry client event/transaction stream (web-platform) and Better Stack uptime logs"
  retention: "90 days in Sentry; Better Stack monitor history"

discoverability_test:
  command: python3 -c "print('WIRED=' + str(sum('isRouteActive' in open(p).read() for p in ['apps/web-platform/components/settings/settings-shell.tsx','apps/web-platform/app/(dashboard)/dashboard-shell.tsx','apps/web-platform/components/dashboard/inbox-nav-badge.tsx'])))"
  expected_output: "WIRED=3"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "quand tu cliques sur team activity ça active aussi members" | `lib/route-active.ts`, `components/settings/settings-shell.tsx`, `test/route-active.test.ts`, `test/settings-sidebar-collapse.test.tsx` (AC1, AC2, AC3, AC5) | mapped |
| 2 | "Check ALL sibling settings nav items (and any other sidebar nav components using prefix matching) during research so we fix the root cause cleanly across the Settings nav (and verify if any other nav items share the same prefix-matching bug)" | `app/(dashboard)/dashboard-shell.tsx`, `components/dashboard/inbox-nav-badge.tsx`, `test/dashboard-layout-sidebar-settings.test.tsx`, `test/inbox-nav-badge.test.tsx` (AC4, AC6) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/web-platform/lib/route-active.ts` | asks 1–2 ("quand tu cliques sur team activity ça active aussi members" + "fix the root cause cleanly across the Settings nav (and verify if any other nav items share the same prefix-matching bug)") | asked |
| `apps/web-platform/components/settings/settings-shell.tsx` | ask 1 ("quand tu cliques sur team activity ça active aussi members") | asked |
| `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` | ask 2 ("any other sidebar nav components using prefix matching") | asked |
| `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` | ask 2 ("any other sidebar nav components using prefix matching") | asked |
| `apps/web-platform/test/route-active.test.ts` | — | inferred — justification: enforces `cq-write-failing-tests-before` (TDD) and locks segment-boundary edge cases (`/` root, trailing slashes, non-rooted strings such as `"?foo=1"` / `"#section"` / relative or external URLs, nullish input, adversarial prefixes) at the unit pyramid layer |
| `apps/web-platform/test/settings-sidebar-collapse.test.tsx` | ask 1 ("quand tu cliques sur team activity ça active aussi members") | asked |
| `apps/web-platform/test/dashboard-layout-sidebar-settings.test.tsx` | — | inferred — justification: pins the `DashboardShell` sibling-prefix sweep against regression at the component layer |
| `apps/web-platform/test/inbox-nav-badge.test.tsx` | — | inferred — justification: pins the `InboxNavBadge` sibling-prefix sweep against regression at the component layer |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform`
- Planned files: 8 | Estimated changed lines: ~210
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (`isRouteActive` helper contract):** `apps/web-platform/lib/route-active.ts` exports `isRouteActive(pathname, href, options?)` requiring rooted paths (leading `"/"` on both arguments), normalizing trailing slashes (including multiple trailing slashes), and handling exact matches, `/` segment boundaries (`${href}/...`), `{ exact: true }`, root `"/"`, `null`/`undefined`/empty/non-rooted strings, case sensitivity, and `%2F` encoded slashes without false-matching partial segments.
- [ ] **AC2 (Settings `Team Activity` / `Members` exclusivity):** In `apps/web-platform/components/settings/settings-shell.tsx`, when `membersTab={{ href: "/dashboard/settings/team", label: "Members" }}` and `activityTab={{ href: "/dashboard/settings/team-activity", label: "Team Activity" }}`:
  - On `/dashboard/settings/team-activity`, ONLY **Team Activity** has `aria-current="page"` and active gold classes/bar; **Members** has no `aria-current`, no active gold classes, and no active left-bar `span[aria-hidden="true"]` (verified in both expanded and collapsed rail states, with exact active count `1`).
  - On `/dashboard/settings/team` (and nested `/dashboard/settings/team/invite`), ONLY **Members** has `aria-current="page"`; **Team Activity** is inactive (exact active count `1`).
- [ ] **AC3 (All Settings sibling & nested routes):** In `SettingsShell`, `/dashboard/settings` (and `/dashboard/settings/`) activates ONLY **General**; `/dashboard/settings/scope-grants/egress-audit` keeps ONLY **Scope Grants** active; every other static tab (`/conversation-names`, `/services`, `/billing`) activates exclusively itself; `/dashboard/settings/privacy` and unknown sibling routes (e.g. `/dashboard/settings/team2`) activate `0` tabs.
- [ ] **AC4 (Sibling sidebar nav sweep):** `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` (`releasesActive` and primary nav loop, keying on canonical `item.href`) and `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` (`onInboxRoute`) delegate to `isRouteActive`, eliminating all raw `pathname.startsWith(...)` active-route/nav-badge checks in `apps/web-platform/components/` and `apps/web-platform/app/(dashboard)/`.
- [ ] **AC5 (Stale fixture repaired & tests green):** `apps/web-platform/test/settings-sidebar-collapse.test.tsx` uses the real `"/dashboard/settings/team"` href (not `"/dashboard/settings/members"`), and `route-active.test.ts`, `settings-sidebar-collapse.test.tsx`, `dashboard-layout-sidebar-settings.test.tsx`, `inbox-nav-badge.test.tsx`, `nav-drill-authority.test.ts`, `nav-single-mount.test.ts`, `components/nav-channel-sweep.test.ts`, `light-theme-tokenization.test.tsx`, `dashboard-mount-fetch-dedup.test.tsx`, and `repo-wide-containment.test.ts` all pass.
- [ ] **AC6 (AC-A zero-literal guard & ADR-049 structural UI gate):** `apps/web-platform/components/settings/settings-shell.tsx` contains zero occurrences of the literal string `"/dashboard/settings/team"` (mechanically pinned in `test/settings-sidebar-collapse.test.tsx`), TypeScript typecheck (`cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`) passes, and the ADR-049 `authenticated` Playwright spec (`e2e/nav-states-shell.e2e.ts`) passes because `app/(dashboard)/dashboard-shell.tsx` and `components/dashboard/inbox-nav-badge.tsx` match `work` Step 2.5's structural-UI predicate.

## Domain Review

**Domains relevant:** Product

### Product/UX Gate

**Tier:** blocking (mechanical UI-surface override — `components/settings/settings-shell.tsx` and `components/dashboard/inbox-nav-badge.tsx` match `components/**/*.{tsx,jsx,vue,svelte}` in `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`; no new component/page/layout file is created and zero layout/style/copy changes are made)
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** yes — existing committed wireframes already govern this exact surface on disk (`knowledge-base/product/design/navigation/single-nav-rail.pen` — 134,337 bytes, frame `03 — Drilled: Settings (Members)` / `VtPoZ`; `knowledge-base/product/design/navigation/kb-nav-d4-bolder-drilled.pen` — 25,901 bytes, frame `D4-bolder — Settings drilled` / `WFmmk`). No new wireframe is needed because this is a pure active-state boolean bug fix restoring the already-wireframed single-active-tab treatment.

#### Findings

- **CPO (`soleur:product:cpo`):** Concurred with `brand_survival_threshold: none` (`requires_cpo_signoff: false`) — client-only highlight logic with no sensitive-path or data/action risk. Confirmed existing committed `.pen` files cover the Settings drilled rail active-row treatment. Recommended keeping `iconForHref` duplicate `PeopleIcon` out of scope for this bug-fix PR (un-wireframed visual change).
- **SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`):** Surfaced and folded into the plan: (1) root `href === "/"` trap where naive `${normHref}/` produces `"//"` and fails to match `/dashboard`; (2) nullish/empty-string and non-rooted string rejection (`"?foo=1"`, `"#section"`, relative/external URLs must return `false`, without stripping `?`/`#` on rooted paths so query-param tabs are never false-matched); (3) trailing-slash handling on `/dashboard/settings/` and `/dashboard/`; (4) AC-A invariant prohibiting a literal `"/dashboard/settings/team"` string inside `settings-shell.tsx`; (5) testing both expanded and collapsed rail states with exact `aria-current="page"` count assertions; (6) verifying `NavLink` `isSameDocTarget` stays non-blocking when clicking **Scope Grants** from `/dashboard/settings/scope-grants/egress-audit`.

## Test Scenarios

### Unit Tests (`unit` layer — `apps/web-platform/test/route-active.test.ts`)

- **T1 (`unit` — exact & segment-boundary matching):** Given `href = "/dashboard/settings/team"`, when `isRouteActive` is called with `"/dashboard/settings/team"`, `"/dashboard/settings/team/"`, and `"/dashboard/settings/team/invite"`, then it returns `true`; when called with `"/dashboard/settings/team-activity"`, `"/dashboard/settings/team2"`, `"/dashboard/settings/Team"`, `"/dashboard/settings/team%2Factivity"`, and `"/dashboard/settings/team?tab=1"`, then it returns `false`.
- **T2 (`unit` — `exact: true` mode):** Given `href = "/dashboard/settings"` with `{ exact: true }`, when called with `"/dashboard/settings"`, `"/dashboard/settings/"`, or `"/dashboard/settings///"`, then it returns `true`; when called with `"/dashboard/settings/billing"` or `"/dashboard/settings/privacy"`, then it returns `false`.
- **T3 (`unit` — root `"/"`, non-rooted & nullish boundaries):** Given `href = "/"`, when called with `"/dashboard"` (`exact: false`), then it returns `true`; when called with `"/dashboard"` (`exact: true`), then it returns `false`; when called with `"/"` or `"///"` (`exact: true`), then it returns `true`; when called with `null`, `undefined`, `""`, `"?foo=1"`, `"#section"`, relative `"team/a"` against `"team"`, or external `"https://example.com/a"` against `"https://example.com"`, then it returns `false`.

### Component Tests (`unit` layer — RTL + happy-dom)

- **T4 (`unit` — Settings `Team Activity` regression, expanded & collapsed, plus AC6 static pin):** Given `<SettingsShell>` inside `<RailSlotHarness>` with `membersTab={{ href: "/dashboard/settings/team", label: "Members" }}` and `activityTab={{ href: "/dashboard/settings/team-activity", label: "Team Activity" }}`, when `pathname = "/dashboard/settings/team-activity"` (tested under BOTH `collapsed={false}` and `collapsed={true}`), then `nav.querySelectorAll('[aria-current="page"]')` has length `1`, that single link is **Team Activity**, and **Members** has no `aria-current`, no `bg-soleur-accent-gold-fill/10` / `text-soleur-accent-gold-text` class, and `membersLink.querySelector('span[aria-hidden="true"]')` is `null`. Additionally, a static assertion confirms `components/settings/settings-shell.tsx` source does not contain `"/dashboard/settings/team"`.
- **T5 (`unit` — Settings full route matrix):** Given `<SettingsShell>` with all tabs rendered, when `pathname` iterates over `/dashboard/settings`, `/dashboard/settings/`, `/dashboard/settings/conversation-names`, `/dashboard/settings/services`, `/dashboard/settings/scope-grants`, `/dashboard/settings/scope-grants/egress-audit`, `/dashboard/settings/billing`, `/dashboard/settings/team`, `/dashboard/settings/team/invite`, and `/dashboard/settings/team-activity`, then each route marks **exactly 1** expected tab with `aria-current="page"`; when `pathname` is `/dashboard/settings/privacy` or `/dashboard/settings/team2`, then `0` tabs have `aria-current="page"`.
- **T6 (`unit` — `DashboardShell` primary nav & `Releases` sibling-prefix resistance):** Given `<DashboardShell>` (with `warnSilentFallback: vi.fn()` in `@/lib/client-observability` mock, `cleanup()` before `vi.unstubAllGlobals()`, isolated `<SWRConfig value={{ provider: () => new Map() }}>`, cleared `soleur:sidebar.main.collapsed`, and clean `fetchMock` omitting `repoUrl`/`workspaceId`) rendered at `/dashboard`, `/dashboard/`, `/dashboard/inbox`, `/dashboard/inbox/email/123`, `/dashboard/releases`, `/dashboard/releases/v1`, `/dashboard/inbox-archive`, and `/dashboard/releases-beta`, then `aside.querySelectorAll('[aria-current="page"]')` has length `1` on each matched route (with the expected link active) and length `0` on `/dashboard/inbox-archive` and `/dashboard/releases-beta`.
- **T7 (`unit` — `InboxNavBadge` pre-FCP route-primary gating):** Given `usePostFcpMock.mockReturnValueOnce(false)` and `usePathnameMock.mockReturnValueOnce(...)`, when `pathname` is `"/dashboard/inbox/email/123"`, then `InboxNavBadge` passes the live SWR key; when `pathname` is `"/dashboard/inbox-archive"` or `null`, then `InboxNavBadge` passes `null` (stays deferred).

### Guard & Structural Verification (`unit` + `e2e` layers)

- **T8 (`unit` — existing nav, fetch-dedup, containment & token guards):** Running `cd apps/web-platform && ./node_modules/.bin/vitest run test/route-active.test.ts test/settings-sidebar-collapse.test.tsx test/dashboard-layout-sidebar-settings.test.tsx test/inbox-nav-badge.test.tsx test/nav-drill-authority.test.ts test/nav-single-mount.test.ts test/components/nav-channel-sweep.test.ts test/light-theme-tokenization.test.tsx test/dashboard-mount-fetch-dedup.test.tsx test/repo-wide-containment.test.ts` exits `0` with zero failures.
- **T9 (`e2e` — ADR-049 structural-UI gate):** Running the existing `authenticated` Playwright project (`e2e/nav-states-shell.e2e.ts`) exits `0` with zero visual/layout regressions (existing spec already carries its ADR-049 pyramid justification; no new E2E file is created because the active-state boolean contract is fully verified at the `unit`/RTL layer).

## Success Metrics

- Zero dual-active tab highlights when clicking **Team Activity** (or any other Settings/Dashboard tab).
- 100% of Settings routes (including nested child `/dashboard/settings/scope-grants/egress-audit` and non-tabbed `/dashboard/settings/privacy`) and Dashboard primary/footer nav items pass segment-boundary active-state assertions.
- Zero raw `pathname.startsWith(...)` active-route checks remaining in `apps/web-platform/components/settings/settings-shell.tsx`, `apps/web-platform/app/(dashboard)/dashboard-shell.tsx`, or `apps/web-platform/components/dashboard/inbox-nav-badge.tsx`.

## Dependencies & Risks

### Precedent-Diff (Deepen-Plan Phase 4.4)

| Precedent | File & Symbol | Core Rule | Why Distinct / Parity Status |
|---|---|---|---|
| Proposed `isRouteActive` | `lib/route-active.ts` (`isRouteActive`) | Rooted check + strip trailing `/+` + `normPath === normHref \|\| normPath.startsWith(\`${normHref}/\`)` (or exact-only) | Unified client active-nav predicate; handles `"/"` root without `"//"` bug |
| Drill authority | `hooks/segment-to-drill-level.ts` (`segmentToDrillLevel`) | `pathname === root \|\| pathname.startsWith(\`${root}/\`)` | Kept separate per `ADR-047` AC4c (`test/nav-drill-authority.test.ts` pins `segmentToDrillLevel` as sole drill authority) |
| KB doc depth | `hooks/segment-to-drill-level.ts` (`isKbDocView`) | `pathname.startsWith("/dashboard/kb/")` | Descendant-only check (excludes `/dashboard/kb` landing), not active-tab matching |
| Middleware auth/T&C | `middleware.ts` (`PUBLIC_PATHS` / `TC_EXEMPT_PATHS`) | `pathname === p \|\| pathname.startsWith(p + "/")` | Same segment-boundary core; server/edge auth boundary intentionally untouched (Cut List) |
| Same-doc nav guard | `lib/nav-pending-store.ts` (`isSameDocTarget`) | Exact `URL.pathname + search` comparison | Prevents stranding nav-pending bar on re-clicks; does not compute `aria-current` |

### Risk Register

| Risk | Likelihood | Mitigation |
|---|---|---|
| Local Playwright `e2e/nav-states-shell.e2e.ts` dual-webServer startup flake on throttled host (`learnings/test-failures/2026-06-08-nav-states-structural-ui-gate-flakes-on-throttled-local.md`) | Low | Run targeted `authenticated` Playwright spec cleanly; CI Playwright container is authoritative. |
| Introducing `"/dashboard/settings/team"` literal in `settings-shell.tsx` would violate AC-A (`server/members-tab.ts`) | Low | `settings-shell.tsx` passes `tab.href` dynamically to `isRouteActive` and never embeds the literal; mechanically pinned by AC6 static test in `test/settings-sidebar-collapse.test.tsx`. |
| Breaking nested-route active state on `/dashboard/settings/scope-grants/egress-audit` | Low | `isRouteActive` defaults to `{ exact: false }`, matching `${normHref}/...`; explicitly covered by T5. |
| SWR cache / teardown `blockedFetch` flake when rendering `<DashboardShell>` at `/dashboard/inbox` in `dashboard-layout-sidebar-settings.test.tsx` | Medium (mitigated) | Add `warnSilentFallback: vi.fn()`, swap `afterEach` to `cleanup(); vi.unstubAllGlobals();`, wrap in isolated `<SWRConfig value={{ provider: () => new Map() }}>`, and provide clean `fetchMock` payload without `repoUrl`/`workspaceId`. |

## References & Research

- Primary bug site: `apps/web-platform/components/settings/settings-shell.tsx` (`SettingsShell`)
- Server tab construction: `apps/web-platform/server/members-tab.ts` (`resolveMembersTab`) and `apps/web-platform/app/(dashboard)/dashboard/settings/layout.tsx` (`SettingsLayout`)
- Sibling nav sites: `apps/web-platform/app/(dashboard)/dashboard-shell.tsx` (`DashboardShell`), `apps/web-platform/components/dashboard/inbox-nav-badge.tsx` (`InboxNavBadge`)
- Canonical segment-boundary precedent: `apps/web-platform/hooks/segment-to-drill-level.ts` (`segmentToDrillLevel`)
- Existing wireframes: `knowledge-base/product/design/navigation/single-nav-rail.pen`, `knowledge-base/product/design/navigation/kb-nav-d4-bolder-drilled.pen`
- Relevant ADRs: `ADR-047`, `ADR-049`, `ADR-158`, `ADR-255`, `ADR-259`
- Relevant learnings: `2026-03-20-middleware-prefix-matching-bypass.md`, `2026-04-17-alignment-fixes-must-verify-both-toggle-states.md`, `2026-05-06-test-public-dom-contract-not-setstate-side-effects.md`, `ui-bugs/2026-06-04-exactly-one-affordance-across-composition-boundary-needs-integration-count-assertion.md`, `test-failures/2026-06-08-nav-states-structural-ui-gate-flakes-on-throttled-local.md`, `2026-11-09-a-fix-round-closes-the-instance-the-reviewer-named-and-leaves-its-sibling-arms.md`
