---
title: "A dead-code cleanup breaks what it leaves behind and silences gates that read what it removed"
date: 2026-12-13
category: build-errors
module: plugins/soleur/docs
tags:
  - eleventy
  - csp
  - inline-script
  - screenshot-gate
  - vacuous-gate
  - positioning-rewrite
issue: 13980
pr: 14082
---

# Learning: a dead-code cleanup breaks what it leaves behind and silences gates that read what it removed

## Problem

The Segment B site rewrite (Wave 2b) removed the CSS and JS that the old landing and
pricing pages used. That cleanup broke things in two ways, and no gate caught either one
before review:

1. **It left a broken fragment behind.** Removing the `.hero-waitlist-form` handler from the
   inline script in `base.njk` left that handler's closing `});` in place. So the
   footer/beta-updates signup script threw a parse error on every page. Its CSP hash also
   went stale (`validate-csp.sh`: 166 failures). A "fix" that only swapped the hash would
   have turned CI green while the script still threw.
2. **It silenced a gate that read the removed selector.** The display-font check in
   `screenshot-gate.mjs` read `.landing-cta h2`, which the rewrite deleted. The check only
   ran `if (hasLandingCta && ...)`, so once the element was gone it skipped every route and
   kept reporting PASS. It had stopped testing anything.

A third case of the same kind showed up in a binary asset. `og-image.png` still said
"The Company-as-a-Service Platform", because the text scanners (Guard 1, the grep sweeps)
cannot read an image.

## Solution

- **Inline scripts must parse.** A seo-aeo test runs every inline `<script>` in the built
  site through `new Function()`. It was proven red on the broken build. A hash-only fix
  can no longer pass.
- **Presence is asserted where the element is expected.** The display-font check reads one
  selector per route (`displayHeadingSelector()` in `screenshot-gate.mjs`: `.landing-hero h1`
  on `/`, `.apply-result h1` on `/apply/*`), and fails when that heading is missing:
  `display heading <selector> not found on <route> — the display-font check would test nothing`.
  The gate exits 2 if the routes file lists no `/apply/*` route, as it already did for `/`.
  The first mutation run renamed `apply-result` in the markup only, so it also failed
  `h1 too small` (the inline size rule stopped matching) and proved nothing on its own. The
  re-run renamed it in the inline CSS and the markup of `/apply/error/` in a copy of `_site`:
  the gate failed with the presence line as its only error. The unmutated build passes
  (23 routes).
- **The share card was regenerated** ("Your AI Engineering Department").

## Key Insight

A check guarded by `if (element exists)` has two outcomes when its selector is deleted:
skip, or skip. Wherever the element is *expected*, its presence is part of the assertion.
Otherwise renaming the selector disarms the gate without anyone noticing.

The same holds for cleanups. A deletion is checked by what it leaves behind (does the file
still parse, does the hash still match the bytes), not by the absence of what it removed.
When retiring a brand or positioning, list the binary assets (share cards, favicons,
screenshots) as well. Text scanners cannot see them.

## Session Errors

1. **Dead-JS cleanup left a stray `});`, which broke the site-wide signup script and its CSP hash (P1).** Recovery: removed the closer, re-hashed, and added the inline-script parse test. **Prevention:** the parse test now guards it (covered). Any cleanup of an inline `<script>` runs `bun test plugins/soleur/test/seo-aeo-drift-guard.test.ts` (the parse test) before commit. `validate-csp.sh _site` checks hashes and inline event-handler attributes, never JS syntax, so it cannot see a parse error.
2. **The screenshot-gate display-font check passed vacuously after `.landing-cta` was removed.** Recovery: repointed the selector in review, then added the presence assertion in compound (`screenshot-gate.mjs`, the `displayHeadingSelector()` check). **Prevention:** the presence assertion makes a renamed selector fail the gate (fixed inline; isolated mutation run red, see above).
3. **`og-image.png` still carried the retired "Company-as-a-Service" tagline.** Recovery: regenerated it. **Prevention:** a positioning rewrite lists binary assets explicitly. Text scanners and Guard 1 cannot read pixels.
4. **`/ai-cmo/` claimed "The pricing page lists the role at $10,000/mo" after the pricing page stopped saying that.** It was a sentence inherited from an earlier page state. Recovery: dropped it. **Prevention:** Guard 1's Soleur-price branch of `scanSentences` in `segment-b-positioning-guard.test.ts` now flags it as `soleur-recurring-price` (covered). It scans every page; pre-cutoff blog posts get only their layout scanned.
5. **The first flow of a fresh E2E run timed out once**, and the redirect landing was read from the local build. Recovery: re-ran, and it passed. **Prevention:** one-off cold-start flake. Disclosed in the PR body and not tracked.
6. **The full local gate was refused because two sibling full-gate runs were already in progress.** Recovery: CI runs the full selection. **Prevention:** none needed. The concurrency guard worked as designed.
7. **On resume, the session-start gate command ran past the 120s Bash timeout and was moved to the background** (`cleanup-merged` is slow on this host). Recovery: let it finish in the background and continued. **Prevention:** run the session-start gate with a longer `timeout` or `run_in_background`. One-off.
8. **A local `screenshot-gate.mjs` run failed with `ERR_MODULE_NOT_FOUND: playwright`.** The worktree root's `node_modules` has no `playwright`, and CI installs `playwright@1.60.0` with `--no-save`. Recovery: temporarily symlinked `apps/web-platform/node_modules/playwright{,-core}` (1.58.2, not the CI pin) into the worktree root, then removed the symlinks. **Prevention:** to match CI, run `npm install --no-save playwright@1.60.0` then `npx playwright install chromium`; the symlink works but runs an older Playwright. Noted here and not tracked.
9. **CI `critical-css-gate` failed "Validate SEO" on the three `/apply/*` result pages (`missing canonical URL`).** They set `noindex: true`, and `base.njk` emits the robots meta INSTEAD of a canonical link, but `validate-seo.sh` required a canonical on every page except `404.html`. The same validator runs in `deploy-docs.yml`, so the post-merge Pages deploy would have failed too. It was caught only in CI because the local gates run did not include the SEO validator. Recovery: `validate-seo.sh` exempts a page only on base.njk's exact robots line in `<head>`, at a directory URL, and only while it stays out of `sitemap.xml`; each clause of that check has a test that fails when the clause is removed (`plugins/soleur/test/validate-seo.test.ts`). **Prevention:** `plugins/soleur/test/seo-aeo-drift-guard.test.ts` now runs `validate-seo.sh` and `validate-csp.sh` on the build it already makes, so a page that breaks either validator fails locally, not only in CI (covered).

## Tags

category: build-errors
module: plugins/soleur/docs
