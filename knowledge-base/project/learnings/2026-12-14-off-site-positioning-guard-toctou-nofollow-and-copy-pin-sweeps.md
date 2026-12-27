---
title: "Off-Site Segment B Guard: O_NOFOLLOW Descriptor Reads for CodeQL TOCTOU and Repo-Wide Copy-Pin Sweeps"
date: 2026-12-14
category: workflow-patterns
module: plugins/soleur/test, apps/web-platform
tags: [segment-b, codeql, toctou, guard-1, e2e, copy-migration, waitlist, buttondown]
related_issues: [14089, 14002, 13980, 14091, 14128]
related_prs: [14160, 14128, 14082]
---

# Learning: Off-Site Segment B Guard: O_NOFOLLOW Descriptor Reads for CodeQL TOCTOU and Repo-Wide Copy-Pin Sweeps

## Problem

While cleaning up retired pre-Segment-B positioning across 35+ off-site files (web-platform billing/concurrency/waitlist/auth UI, plugin & marketplace manifests, READMEs, social banners) and extending Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`) in PR #14160 (`#14089` + `#14002`), three failure modes surfaced during CI and targeted review:

1. **CodeQL High `js/file-system-race` (TOCTOU) alerts in Guard 1's new file walker:** Checking `existsSync(abs)` / `lstatSync(abs)` before calling `readFileSync(abs)` triggered two High CodeQL TOCTOU alerts (`segment-b-positioning-guard.test.ts`), blocking merge even though the code is a test guard.
2. **Untouched test suites pinning old copy strings outside the edited component's direct unit test:**
   - Updating `apps/web-platform/app/(dashboard)/dashboard/page.tsx` H1 (`"Tell your organization what you're building."` → `"Tell your AI CTO what you're building."`) broke `apps/web-platform/e2e/start-fresh-onboarding.e2e.ts:103,136` in CI `e2e`.
   - Changing `apps/web-platform/app/(auth)/signup/page.tsx:145,154` legal links from `.html` to `/legal/.../` during a review fix broke `apps/web-platform/test/accept-terms-copy-regression.test.tsx:26-27` (which pins the legacy `.html` URLs alongside `accept-terms/page.tsx` and `TC_VERSION` metadata; Cloudflare Bulk Redirects already 301-redirect them).
3. **Sibling manifests/packages missed by an initial file list:** Beyond the 6 main plugin/marketplace manifests, `packages/opencode-plugin/{package.json,README.md}`, `plugins/soleur/commands/help.md`, `.agents/plugins/marketplace.json`, and `.cursor-plugin/marketplace.json` also carried retired CaaS / `"AI organization"` copy or manifest metadata.

## Solution

1. **Descriptor-based `O_NOFOLLOW` file reads (`readRegularFileNoFollow`) in test guards:**
   Replace `lstatSync(path)` + `readFileSync(path)` with a single atomic open using `fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW`, validate the open descriptor with `fstatSync(fd).isFile()`, read from `fd` via `readFileSync(fd, "utf8")`, and guarantee `closeSync(fd)` in `finally`. Handle `ELOOP` as a fail-closed `"symlink"` violation and `ENOENT`/`ENOTDIR` as `"missing"`.

   ```ts
   function readRegularFileNoFollow(abs: string):
     | { kind: "ok"; text: string }
     | { kind: "symlink" }
     | { kind: "missing" } {
     let fd: number;
     try {
       fd = openSync(abs, constants.O_RDONLY | constants.O_NOFOLLOW);
     } catch (err) {
       const code = (err as NodeJS.ErrnoException | null)?.code;
       if (code === "ELOOP") return { kind: "symlink" };
       if (code === "ENOENT" || code === "ENOTDIR") return { kind: "missing" };
       throw err;
     }
     try {
       if (!fstatSync(fd).isFile()) return { kind: "missing" };
       return { kind: "ok", text: readFileSync(fd, "utf8") };
     } finally {
       closeSync(fd);
     }
   }
   ```

2. **Exact-string grep across BOTH `test/` AND `e2e/` before every UI copy or link edit:**
   Before committing any change to a user-facing headline, label, or link in `apps/web-platform/`, run `git grep -n "<removed-literal>" apps/web-platform/test apps/web-platform/e2e` and update (or deliberately preserve, as with CTO T4's `.html` legal links) every test that pins the old string.
3. **Repo-wide subject sweep for positioning/manifest cleanups:**
   When adding a cross-repo positioning guard, grep the retired terms (`company-as-a-service`, `AI organization`, `pricing-waitlist`) across the entire repo (`packages/`, `.agents/`, `.cursor-plugin/`, `plugins/soleur/commands/`) rather than only the paths named in the issue body, and include those manifests/packages in the guard's scanner + mutation harness.

## Key Insight

- **CodeQL scans test files too:** Any guard or test utility that refuses symlinks must open with `O_RDONLY | O_NOFOLLOW` and inspect `fstatSync(fd)` rather than performing `lstatSync(path)` followed by `readFileSync(path)` — otherwise the symlink check itself introduces a High `js/file-system-race` alert.
- **Copy edits have hidden string pins in sibling E2E and regression tests:** Unit tests named after the edited component are rarely the only assertions on its rendered text; `e2e/*.e2e.ts` and cross-page regression suites (like `accept-terms-copy-regression.test.tsx`) often assert verbatim strings and URLs.

## Session Errors

1. **Stale local `refs/heads/main` (`ebfe87b03a`) read instead of `origin/main` (`1544eb3e92`)** — Recovery: switched all diffs and comparisons to `origin/main` and worktree `HEAD`. — **Prevention:** Never reference bare `main` in a detached-root repo; always use `origin/main` after `git fetch origin main`.
2. **Wrong path for `prepush-secret-scan.sh` and wrong flag shape for `review-scan-gate.sh`** — Recovery: verified exact path (`${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/prepush-secret-scan.sh`) in `ship/SKILL.md` and positional file args in `review-scan-gate.sh`, then re-ran both cleanly. — **Prevention:** Read the skill reference or script header before invoking a plugin helper whose CLI flags are not already in context.
3. **CI `e2e` regression in `apps/web-platform/e2e/start-fresh-onboarding.e2e.ts:103,136`** — Recovery: updated the two H1 assertions to `"Tell your AI CTO what you're building."` in fix commit `9a724db705`. — **Prevention:** Before committing any UI headline/copy change in `apps/web-platform/`, grep the replaced string across `apps/web-platform/e2e/` and `apps/web-platform/test/` and update pinned assertions in the same commit.
4. **CI `CodeQL` High TOCTOU alerts (`js/file-system-race`) in `plugins/soleur/test/segment-b-positioning-guard.test.ts:990,1000`** — Recovery: replaced `existsSync`/`lstatSync` + `readFileSync(path)` with descriptor-based `readRegularFileNoFollow()` (`openSync(..., O_RDONLY | O_NOFOLLOW)` + `fstatSync(fd)` + `readFileSync(fd)`). — **Prevention:** Always use `O_RDONLY | O_NOFOLLOW` + `fstatSync(fd)` when writing symlink-refusing file readers in TypeScript/Node/Bun guards and scripts.
5. **Fix-round regression in `apps/web-platform/test/accept-terms-copy-regression.test.tsx:26-27`** — Recovery: reverted `signup/page.tsx:145,154` back to `pages/legal/*.html` (which Cloudflare 301-redirects to `/legal/.../`) in `2855c94195`, restoring 14/14 green in `accept-terms-copy-regression.test.tsx`. — **Prevention:** Before rewriting any legal URL outside an explicit `docs/legal/` migration PR, grep `test/` for the old URL and confirm whether `TC_VERSION` / regression tests pin it.

## Related Documentation

- `knowledge-base/project/learnings/workflow-patterns/2026-12-11-segment-b-pivot-cross-workspace-contradictions-and-playwright-auth.md`
- `knowledge-base/project/learnings/2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`
- `knowledge-base/marketing/brand-guide.md`

## Tags

category: workflow-patterns
module: segment-b-positioning-guard, web-platform
