---
branch: feat-one-shot-14090-wave-2b-followups
plan: knowledge-base/project/plans/2026-12-14-feat-wave-2b-followups-plan.md
issue: 14090
closes: [14090, 9107]
date: 2026-12-14
---

# Tasks — Issue #14090 (Wave 2b Follow-Ups)

## Phase 0 — Wireframe & Governance Artifacts (Completed in Planning)

- [x] Update `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen` with Item 1 Apply CTA + hairline divider (Desktop `Z6xVU` + Mobile `nwt19`, zero `fileToken`).
- [x] Update `knowledge-base/product/design/icp-realignment/design-partner-application.pen` with Item 2 mobile skip link (`sAVZ8`), Item 3 `"Before you start"` regulated-first gate + shared contact block (`Kgfto`, `sAVZ8`), full collapsed JS-on `Yes` card (`w2bInlNaf`), updated Designer Notes (`fGIcK`), and `Jikigai SARL` / `legal@jikigai.com` entity fix (zero `fileToken`).
- [x] Render and visually verify 6 updated 2x PNG previews under `knowledge-base/product/design/icp-realignment/screenshots/` (`01`, `02`, `03`, `04`, `07`, `17`).
- [x] Append `#14090` Items 1–3 addendum to `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md`.
- [x] Record CTO, CMO, CLO, CPO, UX Design Lead, Spec Flow Analyzer, and GDPR gate findings in `knowledge-base/project/specs/feat-one-shot-14090-wave-2b-followups/decision-challenges.md`.

## Phase 1 — PR 1 (`app.soleur.ai` Additive-First Server Contract & Regulated-First Short-Circuit)

> **Rollout gate (`ADR-345 §3`, CTO Ruling 1):** Merge PR 1 (`Ref #14090`) and verify `.github/workflows/web-platform-release.yml` finishes deploying `app.soleur.ai` (`GET /api/apply` → `405`) BEFORE merging PR 2 (`soleur.ai` cutover).

- [ ] **T1.1 (RED tests):** Add failing unit tests in `apps/web-platform/test/api-apply-route.test.ts` covering: minimal `{ regulated_data: "yes" }` → `303 /apply/not-a-fit/` (zero insert/Buttondown/logs); `{ regulated_data: "yes", beta_updates_opt_in: "yes", email }` → Buttondown `regulated-waitlist` (`omitIp: true`) + `303 /apply/not-a-fit/`; `{ regulated_data: "yes", beta_updates_opt_in: "yes", email: "" | "bad" }` → `303 /apply/error/` + PII-free `op="validate"`; `{ regulated_data: "yes" }` + invalid `beta_updates_opt_in` / unknown key / NUL byte → `303 /apply/error/`; honeypot (`url` or `sol_b7k2`) precedes regulated short-circuit → `303 /apply/received/` + `op="honeypot"`; both `url` and `sol_b7k2` accepted when empty.
- [ ] **T1.2 (Contract):** Update `apps/web-platform/app/api/apply/apply-form-contract.json` keeping `"honeypotField": "url"` and adding `"acceptedHoneypotFields": ["url", "sol_b7k2"]`.
- [ ] **T1.3 (Server route helper):** Refactor `apps/web-platform/app/api/apply/apply.ts` with `ACTIVE_HONEYPOT_FIELDS` / `KNOWN_FIELD_NAMES`, extracted `validateEmail()`, structural pre-checks (`unknown_field` + `\u0000` NUL byte), and early `regulated_data === "yes"` short-circuit before `validateFields()`. Preserve `null` first arg on `warnSilentFallback` (`#8629`).
- [ ] **T1.4 (ADR):** Append `## Amendment (2026-12-14, #14090)` to `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md`.
- [ ] **T1.5 (Verify PR 1):** Run `apps/web-platform` unit tests (`apps/web-platform/test/api-apply-route.test.ts`, `apps/web-platform/test/migration-200-beta-applications.test.ts`, `apps/web-platform/test/sentry-beta-apply-alert-op-contract.test.ts`, `apps/web-platform/lib/auth/csrf-coverage.test.ts`), `plugins/soleur/test/apply-form-contract.test.ts`, and `tsc --noEmit`.

## Phase 2 — PR 2 (`soleur.ai` Cutover, Server Honeypot Retirement, Unified Hosted Sentence, 14 Blog CTAs & Guards)

> **Preconditions:** (1) PR 1 deployed live on `app.soleur.ai`, AND (2) operator visual approval of updated `.pen` wireframes / PNG previews (`#14090` AC #1). PR 2 carries `Closes #14090` and `Closes #9107`.

- [ ] **T2.1 (Server honeypot retirement):** Switch `apps/web-platform/app/api/apply/apply-form-contract.json` to `"honeypotField": "sol_b7k2"` + `"retiredHoneypotFields": ["url"]` (drop `acceptedHoneypotFields`); update `apply.ts` to honeypot-check only `honeypotField` while keeping `retiredHoneypotFields` in `KNOWN_FIELD_NAMES` as known-and-ignored; update `api-apply-route.test.ts` (including existing test at lines `282-310` from `url` → `sol_b7k2`) plus add a stale-tab `url` regression test (both empty and autofilled `url` succeed).
- [ ] **T2.2 (Item 1 — Homepage Apply CTA & `#beta-updates` anchor):** Update `plugins/soleur/docs/index.njk` (add `.how-steps-cta` with `"Apply as a Beta Tester"` → `/pricing/#apply` and `/ai-cto/` link after `</ol>`; add `id="beta-updates" tabindex="-1"` on `.beta-updates-line`; rename honeypot `name="url"` → `name="sol_b7k2"`) and `plugins/soleur/docs/css/style.css` (`.how-steps-cta`, `.how-steps-more a` 44px height, `#how-it-works` & `#beta-updates` `scroll-margin-top`, `.beta-updates-line` hairline top border).
- [ ] **T2.3 (Items 2, 3, 4 — `/pricing/` Form, Mobile Skip Link, Critical CSS & Error Page):**
  - Update `plugins/soleur/docs/pages/pricing.njk`: add `.apply-mobile-skip` at top of `<section id="apply">` targeting `#apply-form-card` (`id="apply-form-card" tabindex="-1"`); add unnumbered `"Before you start"` `.apply-gate` with `#apply-regulated` + static 1-line `.apply-hint` + reworded `#apply-not-a-fit-notice` + `#apply-not-a-fit-live`; wrap Steps 1–3 in `#apply-eligible-fields`; place `#apply-email` + `beta_updates_opt_in` in `#apply-contact-block` above `#apply-privacy` and submit; add `id="apply-footnote"`; rename honeypot to `id="apply-sol-b7k2"` / `name="sol_b7k2"`.
  - Update `plugins/soleur/docs/css/style.css`: `.apply-mobile-skip` (`display: none` `> 960px`, visible `<= 960px`, `>= 44px`, `#C9A962` on `#141414`), `scroll-margin-top` on `.apply-form-card` and `#apply-form`, `.apply-gate`, `.apply-eligible-fields`, `.apply-contact-block`, and `.apply-notice` body color `#b5b0a6`.
  - Update `plugins/soleur/docs/_includes/base.njk`: inline **both** `.apply-mobile-skip` and `.apply-mobile-skip-link` critical CSS rules (required by `check-critical-css-coverage.mjs` prefix matching); rename `input[name="url"]` → `input[name="sol_b7k2"]` in `handleSignupForm` (and strip empty honeypot key before `fetch`); recompute and update the inline script SHA-256 hash in the CSP `<meta>` tag.
  - Update `plugins/soleur/docs/_includes/newsletter-form.njk`: rename `name="url"` → `name="sol_b7k2"`.
  - Update `plugins/soleur/docs/scripts/check-critical-css-coverage.mjs`: add `"apply-mobile-skip"` to `ABOVE_FOLD_PREFIXES`.
  - Update `plugins/soleur/docs/js/apply-form.js`: implement idempotent `syncRegulated()` (`fieldset.disabled` + `hidden` on `#apply-eligible-fields`, dynamic `email.required`, exact wireframe `#apply-email-hint` copy `"Used only if you tick the beta-updates box below. Otherwise nothing is stored."` / `"We'll send a confirmation email via Buttondown when you submit."`, email-without-opt-in custom validity, mode-specific submit/pending labels, `#apply-footnote` hiding, `Apply Form Submit` Plausible suppression on `Yes`, `syncTriggerOther()` after re-enable on `Yes → No` and `pageshow`, updated `LIVE_TEXT`).
  - Update `plugins/soleur/docs/pages/apply-error.njk`: add email-format bullet under Common causes.
- [ ] **T2.4 (Item 5 — Unified CMO+CLO Hosted Sentence & `#9579` Guard):**
  - Apply verbatim CMO+CLO agreed sentence (`"The hosted AI Engineering Department is in a hand-picked beta for 3 to 5 SaaS founders by application — no public prices during beta; scope and terms are agreed on a call before any paid work."`) across `plugins/soleur/docs/llms.txt.njk` (lines 36–37), `plugins/soleur/docs/pages/getting-started.njk` (FAQ visible + JSON-LD twins lines 282/322, 290/338, 294/346, 306/370), `plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk` (lines 80, 121/191), and `plugins/soleur/docs/pages/compare-soleur-vs-devin.njk` (line 84). Update `date:` / `last_updated:` on edited pages for freshness parity.
  - Update `plugins/soleur/test/seo-aeo-drift-guard.test.ts`: append narrow gated qualifiers to `NOT_YET_RE`, add isolated probes + bump `minAlternatives` in `PROBES.NOT_YET_RE`, add `"Hosted beta plans start at $49 per month."` to `bad` and agreed sentence to `good`, update `llms.txt` assertions (match agreed qualifiers AND reject `/coming soon/i`), and add FAQ twin assertions for `getting-started` and `compare/soleur-vs-cursor`.
- [ ] **T2.5 (Item 6 — Repoint 14 Pre-Cutoff Blog Posts):**
  - Update all 14 verified posts in `plugins/soleur/docs/blog/` from `https://soleur.ai/pricing/#waitlist` to `https://soleur.ai/#beta-updates` (`get beta updates` / `Get beta updates`; update `2026-12-09` rollout sentence per CMO Ruling 2). Confirm `grep -rn '/pricing/#waitlist' plugins/soleur/docs/blog/` returns 0 lines. Leave `date:` frontmatter and `2026-04-22-billion-dollar-solo-founder-stack.md` (`/vision/` link) untouched.
- [ ] **T2.6 (Contract Test & Article 30 Register):**
  - Update `plugins/soleur/test/apply-form-contract.test.ts` to assert `contract.honeypotField === "sol_b7k2"`, zero `name="url"` controls across all built HTML forms in `_site/`, `#apply-regulated` before `#apply-product-name` on `pricing/index.html`, and `#beta-updates` on `index.html`.
  - Apply CLO-required in-cell update to `knowledge-base/legal/article-30-register.md` PA-41 `(g) TOMs` item (3) (`sol_b7k2`) and Art. 5(1)(c) regulated-first short-circuit.
- [ ] **T2.7 (Verify PR 2):** Run Eleventy build, `validate-csp.sh`, `validate-seo.sh`, `check-critical-css-coverage.mjs`, `screenshot-gate.mjs`, `bun test plugins/soleur/test/{apply-form-contract,seo-aeo-drift-guard,segment-b-positioning-guard}.test.ts`, and `apps/web-platform` `api-apply-route.test.ts`.
