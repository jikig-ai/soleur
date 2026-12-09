---
date: 2026-12-09
category: ui-bugs
module: apps/web-platform/lib/route-active.ts, components/settings/settings-shell.tsx, app/(dashboard)/dashboard-shell.tsx, components/dashboard/inbox-nav-badge.tsx
tags: [nav, active-state, segment-boundary, redos, tsx-ast, static-guard, multi-agent-review]
pr: 13823
---

# Learning: Segment-Boundary Nav Active-State Matching, Trailing-Slash ReDoS, and TSX AST Source Guards

## Problem

Clicking **Team Activity** (`/dashboard/settings/team-activity`) in the Settings sidebar highlighted both **Members** (`/dashboard/settings/team`) and **Team Activity** simultaneously with `aria-current="page"` and the active gold left-edge bar.

Three separate factors combined to let the bug ship and persist for six months:

1. **Raw prefix matching without a segment boundary:** `SettingsShell` (`components/settings/settings-shell.tsx`) checked `pathname.startsWith(tab.href)` for non-root tabs, so `"/dashboard/settings/team-activity".startsWith("/dashboard/settings/team")` evaluated to `true`. Three sibling client sidebar nav matchers (`DashboardShell` primary nav loop, `DashboardShell` `releasesActive`, and `InboxNavBadge` `onInboxRoute`) carried the same latent defect class.
2. **Stale test fixture masking the production collision:** `apps/web-platform/test/settings-sidebar-collapse.test.tsx` passed a fictional href `"/dashboard/settings/members"` for `membersTab` instead of the production href `"/dashboard/settings/team"` returned by `resolveMembersTab()`.
3. **Review-time hazards caught during hardening:**
   - The first implementation normalized trailing slashes with `.replace(/\/+$/, "")`, which exhibits $O(N^2)$ polynomial ReDoS (CWE-1333, flagged by CodeQL `js/polynomial-redos`) on repeated-slash inputs followed by a non-slash character.
   - Comment-stripping a TSX file for a static source guard via two-pass regex or raw `ts.createScanner()` without `reScanTemplateToken()` desynchronizes on `${...}` template literals, both leaking comments at EOF and mis-tokenizing template contents.

## Solution

1. **Shared zero-regex segment-boundary helper (`apps/web-platform/lib/route-active.ts`):**
   - `stripTrailingSlashes(value)` trims trailing `/` characters with a linear backward `charCodeAt` loop (zero regex, $O(1)$ on non-trailing-slash paths).
   - `isSafeRootedPath(value)` enforces rooted paths (`startsWith("/")`), rejects protocol-relative URLs (`//example.com/...`) while preserving root forms (`/` and `///`), rejects `?` / `#`, and rejects `..` traversal segments via `value.split("/").includes("..")` (preserving in-segment names like `foo..bar`).
   - `isRouteActive(pathname, href, options?)` matches `normPath === normHref || normPath.startsWith(\`${normHref}/\`)` (or exact equality when `options?.exact` is true).
2. **Class-wide client sidebar sweep:** Wired `isRouteActive` into `SettingsShell`, `DashboardShell` (both primary nav loop and `releasesActive`, removing the unreachable `|| drill === "chat"` inside `{drill === null ? ...}`), and `InboxNavBadge` (`onInboxRoute`), eliminating every raw `pathname.startsWith(...)` active-route check in `apps/web-platform/components/` and `apps/web-platform/app/(dashboard)/`.
3. **Exact-count + production-href regression tests:** Fixed the stale `/dashboard/settings/members` fixture to `/dashboard/settings/team`, asserted `querySelectorAll('[aria-current="page"]')` exact count `1` on all Settings and Dashboard routes (in both expanded and collapsed rail states) and `0` on non-tabbed / adversarial sibling-prefix routes (paired with positive mount assertions so a drill-matcher regression cannot pass vacuously).
4. **TSX AST comment stripping for static source guards:** Used `ts.createSourceFile("settings-shell.tsx", src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX)` + `ts.createPrinter({ removeComments: true }).printFile(sf)` with a positive non-vacuity assertion (`expect(codeOnly).toContain("SettingsShell")`) to mechanically pin AC-A (`settings-shell.tsx` never hard-codes `"/dashboard/settings/team"`).

## Prevention

- Never use `.replace(/\/+$/, "")` (or any unanchored-start quantified `$`-anchored regex) in runtime path helpers; use a backward `charCodeAt` scan so runtime stays strictly linear and CodeQL `js/polynomial-redos` stays clean.
- When writing static source guards that strip comments from `.ts`/`.tsx` files containing template literals, use `ts.createSourceFile(..., ts.ScriptKind.TSX)` + `ts.createPrinter({ removeComments: true }).printFile(sf)` rather than regexes or raw `ts.createScanner()` loops, and pair every negative `not.toContain` check with a positive non-vacuity assertion.
- Always mirror production route hrefs in sidebar component test fixtures and assert exact active-link cardinality (`toHaveLength(1)` / `toHaveLength(0)` plus mounted-link presence).

## Session Errors

1. **`completion-floor.sh --phase work` failed with `missing=clean-tree` because `session-state.md` was untracked.**
   - **Recovery:** Committed `knowledge-base/project/specs/feat-one-shot-settings-team-activity-active/session-state.md` and re-ran `completion-floor.sh --phase work` (passed, exit 0).
   - **Prevention:** Commit `session-state.md` alongside task/AC checkbox updates before invoking `completion-floor.sh --phase work`.
2. **`review-scan-gate.sh` refused (`RC=123`/`1`) due to `semgrep-core 1.188.0` SIGSEGV (`-11`) under the default 16 MiB stack and pre-existing custom-rule parse error `#13241`.**
   - **Recovery:** Ran Semgrep under `ulimit -S -s unlimited` across all changed `.ts`/`.tsx` files (4 community configs: 213 rules, 0 findings, 0 errors; all 5 configs: 219 rules, 0 findings, only the pre-existing `#13241` parse error on `soleur.tls-cert-verification-defeated`).
   - **Prevention:** Already tracked in `#10082`, `#13794`, and `#13241`; use `ulimit -S -s unlimited` when running Semgrep locally until `#10082`/`#13794` and `#13241` land.
3. **Initial `e2e/nav-states-shell.e2e.ts` run hit 3 cold-compile 30s `page.goto` timeouts on first `.next` compilation.**
   - **Recovery:** Re-ran the 3 failed specs warm (`--last-failed`, 3/3 passed) and re-ran the full 29-test suite on the final review-fixed code (29/29 passed in 4.2m).
   - **Prevention:** Treat first-run Next.js cold-compile `page.goto` timeouts on untouched specs per the `#5009` discriminator and confirm with a warm run on the final tree.
4. **Polynomial ReDoS (CWE-1333) in `.replace(/\/+$/, "")` and unhardened URL edge cases (`//`, `..`, `/?`, `/#`) in `lib/route-active.ts`, caught by `security-sentinel`.**
   - **Recovery:** Replaced regex with a linear backward `charCodeAt` `stripTrailingSlashes` loop, added `isSafeRootedPath`, and added a 50,000-slash linear-time regression test.
   - **Prevention:** Prefer character loops over trailing-quantifier regexes in path helpers and test pathological inputs that actually reach the normalization path (past prefix guards).
5. **AC-A static guard comment stripping used regex and then raw `ts.createScanner()`, which desynchronized on `${...}` TSX template literals (caught by the Round-2 verifier).**
   - **Recovery:** Switched to `ts.createSourceFile(..., ts.ScriptKind.TSX)` + `ts.createPrinter({ removeComments: true }).printFile(sf)` with a positive `expect(codeOnly).toContain("SettingsShell")` non-vacuity assertion.
   - **Prevention:** Always use the TypeScript AST printer (`createPrinter({ removeComments: true })`) for comment-stripped TSX source assertions, never two-pass regexes or raw `createScanner()` loops.
6. **`completion-floor.sh --phase review` reported `missing=attestation-trailers` after `--fix-round` emitted `Reviewed-Fix-Round:` on HEAD.**
   - **Recovery:** Verified both `Reviewed-Coverage: full 9/9 agents` (`73849732e3`) and `Reviewed-Fix-Round: full 3/3 agents` (`5e2f42eec2`) exist on `origin/main..HEAD` and are covered by the `Review-Evidence:` PR comment.
   - **Prevention:** Note that `completion-floor.sh` currently checks only `git log -1` for `Reviewed-Coverage:` instead of `origin/main..HEAD`; when a fix-round commit follows the main review trailer, verify the full branch range (`git log origin/main..HEAD`).
