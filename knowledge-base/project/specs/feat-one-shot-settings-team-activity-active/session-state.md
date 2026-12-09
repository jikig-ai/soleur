# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-settings-team-activity-active/knowledge-base/project/plans/2026-12-09-fix-settings-team-activity-active-state-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-settings-team-activity-active-20261209T111700Z

### Errors
None

### Decisions
- Introduce a ~20-line pure segment-boundary matcher `isRouteActive(pathname, href, options?)` in `apps/web-platform/lib/route-active.ts` requiring rooted paths (`startsWith("/")`), stripping trailing slashes (`replace(/\/+$/, "")`), and matching `normPath === normHref || normPath.startsWith(\`${normHref}/\`)` (or exact-only for `/dashboard/settings` and `/dashboard`), without stripping `?`/`#` so future query-param tabs cannot false-match.
- Sweep all four client sidebar `pathname.startsWith(...)` sites in one PR (`SettingsShell` tab loop, `DashboardShell` primary nav loop + `releasesActive`, and `InboxNavBadge` `onInboxRoute`) while keeping server/auth prefix paths (`middleware.ts`, `lib/safe-return-to.ts`) and un-wireframed icon polish (`iconForHref` duplicate `PeopleIcon`) out of scope.
- Repair the stale `"/dashboard/settings/members"` fixture in `apps/web-platform/test/settings-sidebar-collapse.test.tsx` to `"/dashboard/settings/team"`, add expanded + collapsed rail exact-count `aria-current="page"` regression assertions across all Settings and Dashboard routes, and mechanically pin AC-A (zero literal `"/dashboard/settings/team"` in `settings-shell.tsx`).
- Keep `brand_survival_threshold: none` (concurred by CPO) and cite existing committed Settings rail wireframes (`knowledge-base/product/design/navigation/single-nav-rail.pen` and `kb-nav-d4-bolder-drilled.pen`) rather than creating new `.pen` files since layout, spacing, color tokens, and copy are unchanged.
- Record the two non-mechanical plan-review taste suggestions (T4 ARIA-only vs active-class assertions, T5 route matrix breadth) in `knowledge-base/project/specs/feat-one-shot-settings-team-activity-active/decision-challenges.md` and pass `technical-ruling-gate.sh --branch`.

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`
- Research & Product agents: Repo Research Analyst, Learnings Researcher, SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`), CPO Advisory (`soleur:product:cpo`)
- Plan Review panel: DHH Plan Reviewer, Kieran Plan Reviewer, Code Simplicity Reviewer
- Deepen-Plan review/audit agents: Precedent-Diff & Pattern Reviewer, Verify-the-Negative & Security Auditor, Test Design & Harness Reviewer, Architecture & Attribution Verifier

## Operator Constraints

- constraint: none (silent brief)

## Review Dedup Ledger

Panel SHA: `971a7f0cae19afe4a97b20a7df1ac045836df938`
`dedup: 10 raw → 7 unique pr-introduced (2 P2, 5 P3) + 1 pre-existing wontfix (P3)`
`structural-cause roll-up: none`

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| Polynomial ReDoS in `.replace(/\/+$/, "")` (CWE-1333) | `security:redos-trailing-slash-strip:lib/route-active.ts` | `soleur:engineering:review:security-sentinel` | inline fix commit |
| URL/path edge cases (`//`, `..`, `/?`, `/#`) + UI-only JSDoc disclaimer | `security:path-edge-hardening:lib/route-active.ts` | `soleur:engineering:review:security-sentinel` | inline fix commit |
| Unreset `usePostFcpMock`/`usePathnameMock` `.mockReturnValueOnce` spies + `null as unknown as string` cast | `test-hygiene:mock-reset-and-typing:test/inbox-nav-badge.test.tsx` | `soleur:engineering:review:test-design-reviewer`, `soleur:engineering:review:code-quality-analyst` | inline fix commit |
| Adversarial sibling test asserts 0 active links without asserting primary/footer links mounted | `test-vacuity:negative-mount-assertion:test/dashboard-layout-sidebar-settings.test.tsx` | `soleur:engineering:review:test-design-reviewer` | inline fix commit |
| Redundant nested `beforeEach` and trailing `localStorage.removeItem` | `test-duplication:redundant-storage-reset:test/dashboard-layout-sidebar-settings.test.tsx` | `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:code-quality-analyst` | inline fix commit |
| Duplicate `SettingsShell` team-tab render JSX + comment-sensitive AC-A check | `test-hygiene:team-tabs-helper-and-aca-strip:test/settings-sidebar-collapse.test.tsx` | `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:code-quality-analyst`, `soleur:engineering:review:test-design-reviewer` | inline fix commit |
| Missing ancestor-path / exact trailing-slash href tests + plan-ID prefixes | `test-coverage:route-active-edge-cases:test/route-active.test.ts` | `soleur:engineering:review:test-design-reviewer` | inline fix commit |
| Pre-existing `DashboardShell` collapsed links rely on `title` fallback instead of `aria-label` | `a11y:pre-existing-title-fallback:dashboard-shell.tsx` | `soleur:engineering:review:agent-native-reviewer` | wontfix (pre-existing untouched polish) |
