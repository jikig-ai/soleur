---
title: "feat: Wave 2b follow-ups (Apply CTA, mobile skip link, regulated-first, honeypot rename, hosted sentence, blog CTAs)"
type: feat
date: 2026-12-14
slug: feat-wave-2b-followups
branch: feat-one-shot-14090-wave-2b-followups
issue: 14090
closes: [14090, 9107]
priority: p3-low
domain: marketing
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: Wave 2b follow-ups (Apply CTA, mobile skip link, regulated-first, honeypot rename, hosted sentence, blog CTAs)

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** Overview, Proposed Solution & Implementation Phases (PR 1 & PR 2), Scope Check (Split Assessment), Acceptance Criteria, Test Scenarios, Quality Gates
**Research & review agents used:** CTO (`cto.md`), CMO (`cmo.md`), CLO (`clo.md`), CPO (`cpo.md`), UX Design Lead (`ux-design-lead.md`), Spec Flow Analyzer (`spec-flow-analyzer.md`), Learnings Researcher (`learnings-researcher.md`), Deepen-Plan Realism & Test Audit (`verify-the-negative`, test-compatibility sweep, string-literal parity)

### Key Improvements
1. **Zero-downtime two-PR rollout (`ADR-345 §3`, CTO Ruling 1):** Replaced single-PR hard cutover with PR 1 (`app.soleur.ai` additive-first `acceptedHoneypotFields: ["url", "sol_b7k2"]` + early `regulated_data === "yes"` short-circuit) followed by PR 2 (`soleur.ai` cutover + `retiredHoneypotFields: ["url"]`), eliminating the 10–20 minute Cloudflare Pages vs Docker deploy-skew outage window and stale-tab `unknown_field` bounces.
2. **Critical CSS & test-compatibility hardening:** Caught that `check-critical-css-coverage.mjs` prefix-matches both `.apply-mobile-skip` and `.apply-mobile-skip-link` (requiring both rules in `base.njk` inline `<style>`, currently `3429` B gzipped vs `9216` B warn cap), pinned the exact `apps/web-platform/test/api-apply-route.test.ts:282-310` PR 2 update from `url` → `sol_b7k2`, corrected `apps/web-platform/lib/auth/csrf-coverage.test.ts` path, and verified exact `NOT_YET_RE` ablation growth (`17 → 21`).
3. **Wireframe & legal parity closed:** Updated both `.pen` files + 6 rendered 2x PNG verification previews, fixed stale `Jikigai SAS` / `hello@soleur.ai` strings in `design-partner-application.pen` to canonical `Jikigai SARL` / `legal@jikigai.com (subject "GDPR")`, added `article-30-register.md` PA-41 in-cell update, locked verbatim `#apply-email-hint` strings, and confirmed `#9107` closure.

### New Considerations Discovered
- Existing `api-apply-route.test.ts:282-310` sends `url: "https://spam.example"` as the honeypot; PR 2 MUST update that test to `sol_b7k2` when `url` moves to `retiredHoneypotFields` (known-and-ignored).
- `screenshot-gate.mjs` runs `390px` full-stylesheet checks on `/` only (`320px` overflow + `1440px` inline-only across all routes); desktop-hidden + `390px` `/pricing/` `.apply-mobile-skip` verification is cleanly split between `check-critical-css-coverage.mjs` (`T8`) and Playwright E2E (`R3`).

## Overview

This plan executes the six Wave 2b review follow-ups tracked in `#14090` (Ref `#13980`, `#14091`, and verified resolution of `#9107`):

1. **Homepage Apply CTA after "How it works" (`/`):** Add a primary `"Apply as a Beta Tester"` button and paired `/ai-cto/` secondary link below the 3 steps in `#how-it-works`, cleanly separated from the quiet `#beta-updates` form below (updated `.pen` wireframe + screenshots).
2. **Mobile skip link on `/pricing/`:** Add a mobile-only (`<= 960px`, hidden `> 960px`) `"Skip to the application form ↓"` bar at the top of `<section id="apply">` (visible even after `/pricing/#apply` anchor jumps) targeting `#apply-form-card` with `scroll-margin-top` and inline critical CSS to prevent desktop FOUC (updated `.pen` wireframe + screenshots).
3. **Regulated-data question first on `/pricing/` + `/api/apply`:** Move `#apply-regulated` to an unnumbered `"Before you start"` inset gate card at the top of `#apply-form`, split `Your email` + `beta_updates_opt_in` into a shared contact block outside collapsible Steps 1–3, hide & disable Steps 1–3 on JS-on `Yes` (with reworded inline notice, dynamic submit label, Art. 13 notice always visible, and clean `Yes → No` / `pageshow` restore), and refactor `apps/web-platform/app/api/apply/apply.ts` to short-circuit on `regulated_data === "yes"` before requiring the other 11 application fields (updated `.pen` wireframe + screenshots + `ADR-345` amendment).
4. **Honeypot field rename away from `name="url"`:** Rename the honeypot field to opaque `name="sol_b7k2"` (`id="apply-sol-b7k2"` on `/pricing/`, plus `index.njk`, `newsletter-form.njk`, and `base.njk` inline script + re-hashed CSP SHA-256) using a zero-downtime **two-PR additive-first sequence** per `ADR-345 §3` and CTO Ruling 1 so Cloudflare Pages (`soleur.ai`, ~2–3 min) vs Docker (`app.soleur.ai`, ~10–20 min) deploy skew and stale browser tabs can never reject or silently drop a real founder's application.
5. **One CMO+CLO agreed "hosted" sentence + `#9579` guard:** Replace `"hosted version coming soon"` / `"Hosted plans are coming soon..."` across `llms.txt.njk`, `pages/getting-started.njk` (visible + JSON-LD), `pages/compare-soleur-vs-cursor.njk` (table + FAQ visible/JSON-LD), and `pages/compare-soleur-vs-devin.njk` (table) with one verbatim CMO+CLO agreed sentence, update `NOT_YET_RE` + ablation probes + `llms.txt` assertions in `plugins/soleur/test/seo-aeo-drift-guard.test.ts`, and close `#9107`.
6. **Pre-cutoff blog CTA repointing (subscriber migration excluded per CLO Condition 5 on `#14091`):** Repoint all **14** verified pre-cutoff blog posts linking to `/pricing/#waitlist` to `https://soleur.ai/#beta-updates` (`"get beta updates"` / `"Get beta updates"`), adding `id="beta-updates"` + `tabindex="-1"` + `scroll-margin-top` on `index.njk`. Exclude the legacy `homepage-waitlist` → `beta-updates` Buttondown subscriber move as legally superseded by CLO Condition 5 on `#14091`.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react`
- `soleur:seo-aeo`
- `soleur:gdpr-gate`

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (Verified 2026-12-14) | Plan Response |
|---|---|---|
| `#14090` Item 6: "move `homepage-waitlist` subscribers to the `beta-updates` list" | **Superseded & forbidden** by CLO Condition 5 on `#14091` (2026-12-13): *"Do not auto-add anyone to `beta-updates`, `beta-applicant` or the newsletter. Only a fresh opt-in on the application form adds them."* Withdrawal notice sent `2026-12-14T09:46:57Z`; Condition 6 purge scheduled on/before `2027-01-15`. | Descope subscriber migration in `## Scope Check` with CLO Condition 5 justification; zero Buttondown subscriber mutation. |
| `#14090` Item 6: "Repoint the 16 pre-cutoff blog posts whose 'join the waitlist' link goes to `/pricing/#waitlist`" | `grep -rln '/pricing/#waitlist' plugins/soleur/docs/blog/` returns **14** files (13 saying `[join the waitlist]` / `[Join the waitlist]`, 1 saying `join the hosted workspace rollout at [soleur.ai](https://soleur.ai/pricing/#waitlist)`). One other post (`2026-04-22-billion-dollar-solo-founder-stack.md:243`) links `[join the waitlist]({{ site.url }}/vision/)`, not `/pricing/#waitlist`. | Repoint all **14** `/pricing/#waitlist` posts to `https://soleur.ai/#beta-updates`; leave the `/vision/` link untouched per CMO Ruling 2 & `brand-guide.md §Blog (Scope)`. |
| `#14090` Item 4: "Rename it to a meaningless name on both form and server" | `.github/workflows/deploy-docs.yml` publishes `soleur.ai` in ~2–3 min on push to `main`, while `.github/workflows/web-platform-release.yml` waits for CI + Docker build + Hetzner rollout (~10–20 min later). `apply.ts:313-315` strictly rejects unknown field keys (`unknown_field` → `303 /apply/error/`). Also `index.njk:83`, `newsletter-form.njk:15`, and `base.njk:323` still use `name="url"`. | Enforce **two-PR additive-first rollout** (`ADR-345 §3`, CTO Ruling 1): PR 1 ships `acceptedHoneypotFields: ["url", "sol_b7k2"]` + early regulated short-circuit on `app.soleur.ai`; PR 2 (after `app.soleur.ai` deploy completes) cuts over `soleur.ai` (`pricing.njk`, `index.njk`, `newsletter-form.njk`, `base.njk` + CSP hash) and switches server to `honeypotField: "sol_b7k2"` + `retiredHoneypotFields: ["url"]` (known-and-ignored). |
| `#14090` Item 2: "add 'Skip to the application form' on `/pricing/`" | Site-wide Apply CTAs link to `/pricing/#apply`, scrolling `.page-hero` off-screen on mobile; `.apply-layout` collapses at `max-width: 960px` (not `768px`), and `style.css` loads asynchronously (causing desktop FOUC if `display: none` is not inlined in `base.njk`). | Place `.apply-mobile-skip` at the **top of `<section id="apply">`** (visible on both `/pricing/` and `/pricing/#apply`), show only `<= 960px`, inline its CSS in `base.njk` + add `"apply-mobile-skip"` to `ABOVE_FOLD_PREFIXES` in `check-critical-css-coverage.mjs`. |
| `#9107`: `/getting-started/` FAQ opens `'Nothing to install'` and says `'10 teams'` | Wave 2b (PR `#14082`) already removed `"Nothing to install"` and `"10 teams"` from `getting-started.njk`; only `"coming soon"` / `"will be accessible"` phrasing remains in FAQ lines 290, 294, 306 (and JSON-LD 338, 346, 370). | Item 5 updates all remaining hosted FAQ answers (visible + JSON-LD twins) to the CMO+CLO sentence; PR 2 carries `Closes #9107`. |
| `design-partner-application.pen` GDPR footer | Two nodes (`dGdprNotice`, `mGdprNotice`) still read `Jikigai SAS` and `hello@soleur.ai`, whereas `docs/legal/` (K-bis verified) and live `pricing.njk:229` use `Jikigai SARL` and `legal@jikigai.com (subject "GDPR")`. | Fixed both `.pen` nodes and re-rendered screenshots during planning (CLO Ruling 2). |
| `knowledge-base/legal/article-30-register.md` PA-41 | PA-41 `(g) TOMs` item (3) names `Honeypot (\`url\` field; product URL named \`product_url\`)`. | Include in-cell PA-41 update in PR 2 (`sol_b7k2` + Art. 5(1)(c) regulated-first short-circuit). |

## Research Insights

### Premise Validation (Phase 0.6)
- **Issues verified live:** `#14090` OPEN (`priority/p3-low`, `type/feature`, `domain/marketing`), `#14091` OPEN (CLO Condition 5 + Condition 6 verified; PR `#14160` live), `#9107` OPEN (both ACs already mostly met by Wave 2b; remaining hosted FAQ lines closed by Item 5).
- **Collision precheck:** `collision-precheck.sh 14090` returned PR `#14185` (`headRefName: feat-one-shot-14090-wave-2b-followups`, draft PR for this branch — not a foreign collision).
- **Target files & guards verified on worktree:** `plugins/soleur/docs/index.njk`, `plugins/soleur/docs/pages/{pricing,getting-started,compare-soleur-vs-cursor,compare-soleur-vs-devin,apply-error,apply-not-a-fit}.njk`, `plugins/soleur/docs/llms.txt.njk`, `plugins/soleur/docs/_includes/{base,newsletter-form}.njk`, `plugins/soleur/docs/js/apply-form.js`, `plugins/soleur/docs/css/style.css`, `plugins/soleur/docs/scripts/{check-critical-css-coverage,screenshot-gate}.mjs`, `apps/web-platform/app/api/apply/{apply-form-contract.json,apply.ts,route.ts}`, `apps/web-platform/test/{api-apply-route,migration-200-beta-applications,sentry-beta-apply-alert-op-contract}.test.ts`, `plugins/soleur/test/{apply-form-contract,seo-aeo-drift-guard,segment-b-positioning-guard}.test.ts`.
- **ADR check:** `ADR-345-beta-application-intake.md` governs `/api/apply`, `apply-form-contract.json`, honeypot `"url"`, `regulated_data === "yes"`, and the additive-first cross-deployable evolution rule (`§3`). Amended in-scope (no rejected alternatives re-proposed).
- **Pencil / Screenshot tooling verified:** `PEN_CLI_KEY` is absent in Doppler `soleur/dev`, Pencil MCP is not attached, and local `pen` v0.3.8 fails headless export (`No nodes to render`). Both `.pen` files were updated directly in Pencil v2.21 JSON (preserving all `$variable` tokens, zero `fileToken`, zero `Jikigai SAS`) and 6 crisp 2x PNG previews were rendered directly from the updated `.pen` JSON via `/usr/bin/chromium` + committed `plugins/soleur/docs/fonts/{cormorant-garamond-500,inter}.woff2` and visually verified.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)
**Property List:**
1. A visitor who finishes reading "How it works" on `/` sees a primary `"Apply as a Beta Tester"` button immediately below the 3 steps without scrolling back to the hero.
2. A mobile visitor (`<= 960px`) arriving on `/pricing/` or `/pricing/#apply` sees a tappable `"Skip to the application form ↓"` bar above the info cards that scrolls cleanly below the 56px fixed header onto the form card without desktop FOUC.
3. A regulated-data founder (`government, health, fintech or crypto`) sees the eligibility question first at the top of `/pricing/#apply-form`, gets immediate inline guidance (JS on) or a static 1-line hint (JS off) without filling Steps 1–3, and submits cleanly to `303 /apply/not-a-fit/` (with optional decoupled `regulated-waitlist` opt-in when email is provided) while storing zero application rows.
4. No built form on `soleur.ai` uses `name="url"` (or `id` containing `"url"`) for a honeypot; browser autofill cannot silently drop real applications; deploy skew and stale browser tabs across `soleur.ai` and `app.soleur.ai` never cause `unknown_field` errors or stale-tab honeypot drops.
5. `llms.txt`, `/getting-started/` (HTML + JSON-LD), `/compare/soleur-vs-cursor/` (table + FAQ HTML/JSON-LD), and `/compare/soleur-vs-devin/` (table) all state the exact same CMO+CLO agreed hosted-beta sentence with zero `"coming soon"` regressions, while `#9579` Guard 1 stays non-vacuous and ablation-pinned.
6. Zero `/pricing/#waitlist` links remain in `plugins/soleur/docs/blog/`; all 14 pre-cutoff blog posts route readers to `https://soleur.ai/#beta-updates` (lightweight email signup with double opt-in and visible privacy notice), with zero unauthorized migration of legacy `homepage-waitlist` subscribers.

**Cut List (mechanisms rejected before research/build):**
- *Legacy Buttondown subscriber migration (`homepage-waitlist` → `beta-updates`)* → buys no lawful property; explicitly forbidden by CLO Condition 5 on `#14091` (superseded by Condition 6 purge on/before `2027-01-15`).
- *New Terraform Sentry alert rules* → existing `sentry_alert.beta_apply_failure` (`apps/web-platform/infra/sentry/issue-alerts.tf:3534-3563`, `feature=beta-apply`, `op in (insert,handler,validate)`) already covers every server failure mode in this change.
- *New `/api/waitlist` honeypot rename* → same-origin JSON route on `app.soleur.ai` is outside `#14090` (`apply-form-contract.json` + `soleur.ai` HTML forms); cut to avoid unrelated churn.
- *Touching `2026-04-22-billion-dollar-solo-founder-stack.md:243`* → links to `/vision/` (which has the Phase 2+ vision banner), not `/pricing/#waitlist`; preserved as dated record per `brand-guide.md §Blog (Scope)`.

### Applicable Institutional Learnings
- `knowledge-base/project/learnings/2026-12-13-dead-code-cleanup-disarms-gates-that-read-the-deleted-selector.md`: Run `bun test plugins/soleur/test/seo-aeo-drift-guard.test.ts` (checks inline script parsing via `new Function()`, `validate-seo.sh`, and `validate-csp.sh`) plus `screenshot-gate.mjs` locally before shipping any `base.njk` / CSS / JS edit.
- `knowledge-base/project/learnings/security-issues/2026-03-26-hash-based-csp-static-eleventy-site.md`: Any byte change to the inline `<script>` in `base.njk:319-369` requires updating its exact SHA-256 hash in `base.njk:35` and passing `plugins/soleur/skills/seo-aeo/scripts/validate-csp.sh`.
- `knowledge-base/project/learnings/2026-10-06-a-truncated-sweep-blamed-the-nav-drawer-and-a-redundant-alternative-hid-a-regression.md`: Never trim an existing alternative from `NOT_YET_RE` without differential probing; every added alternative must have an isolated probe in `PROBES.NOT_YET_RE` and update `minAlternatives`.
- `knowledge-base/project/learnings/2026-12-07-pino-mirror-dedupe-swallows-sentry-fallback-ops.md`: Always pass `null` as the first argument to `warnSilentFallback` / `reportSilentFallback` (`#8629`) so `pino-mirror` does not swallow `feature=beta-apply` / `op=validate` tags.
- `knowledge-base/project/learnings/2026-12-13-legal-retirement-claims-require-repo-wide-writer-and-tag-grep.md`: Never mutate Buttondown tags without fresh consent; preserve explicit Buttondown double opt-in and visible privacy notice.
- `knowledge-base/project/learnings/2026-10-27-resume-brief-premise-stale-and-pen-filetoken-trips-gitleaks.md`: Scrub `"fileToken"` from saved `.pen` JSON before staging so `gitleaks` passes.

## Open Code-Review Overlap

Checked open `code-review` GitHub issues (`gh issue list --label code-review --state open --limit 200`) against all planned file paths (`pricing.njk`, `index.njk`, `apply.ts`, `apply-form*`, `llms.txt`, `getting-started.njk`, `compare-soleur-vs-*`, `seo-aeo-drift-guard.test.ts`): **None**.

## Proposed Solution & Implementation Phases

### Canonical Copy Decisions (Locked by CMO + CLO + UX Design Lead)

- **Agreed single "hosted" sentence (CMO + CLO, 2026-12-14):**
  > `The hosted AI Engineering Department is in a hand-picked beta for 3 to 5 SaaS founders by application — no public prices during beta; scope and terms are agreed on a call before any paid work.`
  *(Use `&mdash;` in HTML templates and `—` in `llms.txt` and JSON-LD. Always keep the free BSL 1.1 self-hosted plugin in its own separate sentence.)*
- **Chosen opaque honeypot field (CTO Ruling 1):**
  - `name="sol_b7k2"` (and `id="apply-sol-b7k2"` / `for="apply-sol-b7k2"` on `/pricing/`; `name="sol_b7k2"` on `index.njk`, `newsletter-form.njk`, and `base.njk:323`). Zero autofill heuristic tokens (`url`, `website`, `email`, `name`, `phone`, `company`, `address`, `bot`, `trap`).
- **Reworded inline not-a-fit notice (`pricing.njk` + `apply-form.js` `LIVE_TEXT`):**
  - Static 1-line hint under `#apply-regulated` legend (always visible, including JS-off): `"During beta we can't take on regulated workloads. Pick No to continue, or Yes if your product handles any of these."`
  - Inline notice title: `"Not a fit during beta"`
  - Inline notice body: `"During the beta we can't take on products that handle government, health, fintech or crypto data. You don't need to fill out the rest of the form. Want to hear when regulated support opens? Enter your email, tick the beta-updates box below, and submit — nothing else is stored."`
  - Developer fallback link: `"Have a developer? Try the free self-hosted BSL 1.1 plugin →"` (`/getting-started/`)
  - Regulated-mode `#apply-email-hint` copy (matching `design-partner-application.pen` `f14090InlEmailHint`):
    - Opt-in unchecked: `"Used only if you tick the beta-updates box below. Otherwise nothing is stored."`
    - Opt-in checked: `"We'll send a confirmation email via Buttondown when you submit."`
    - Eligible mode (`No` / initial): `"We reply to every application by email."`
  - Screen-reader `LIVE_TEXT`: `"Not a fit during beta. We can't take on products that handle government, health, fintech or crypto data. The remaining application questions have been hidden. You can stop here, or enter your email and tick the beta-updates box below to hear when regulated support opens."`

### Design Artifacts (Completed During Planning — Ready for Operator Review Before PR 2 Build)

Updated `.pen` wireframes and 6 rendered 2x PNG previews committed on disk under `knowledge-base/product/design/icp-realignment/`:
- `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen` (Desktop `Z6xVU` + Mobile `nwt19` updated with Item 1 CTA + divider)
- `knowledge-base/product/design/icp-realignment/design-partner-application.pen` (Desktop `Kgfto`, Mobile `sAVZ8` with Item 2 skip bar + Item 3 gate, `w2bInlNaf` full collapsed JS-on `Yes` card, `fGIcK` notes, plus `Jikigai SARL` / `legal@jikigai.com` entity fix)
- `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md` (Section 2 Item 7 addendum)
- Rendered verification PNGs (rendered directly from updated `.pen` JSON via `/usr/bin/chromium` + committed `.woff2` fonts):
  - `knowledge-base/product/design/icp-realignment/screenshots/01-homepage-hero-desktop.png`
  - `knowledge-base/product/design/icp-realignment/screenshots/02-homepage-hero-mobile.png`
  - `knowledge-base/product/design/icp-realignment/screenshots/03-beta-tester-application-desktop.png`
  - `knowledge-base/product/design/icp-realignment/screenshots/04-beta-tester-application-mobile.png`
  - `knowledge-base/product/design/icp-realignment/screenshots/07-application-screening-notes.png`
  - `knowledge-base/product/design/icp-realignment/screenshots/17-application-inline-not-a-fit.png`

---

### Phase 1 (PR 1 — `app.soleur.ai` Additive-First Server Contract & Early Regulated-Data Short-Circuit)

**Zero-downtime invariant (`ADR-345 §3`, CTO Ruling 1):** Merge PR 1 and wait for `.github/workflows/web-platform-release.yml` to deploy `app.soleur.ai` live BEFORE merging PR 2 (`soleur.ai`). PR 1 keeps `"honeypotField": "url"` so existing `soleur.ai` `/pricing/` forms and `apply-form-contract.test.ts` remain 100% compatible throughout rollout.

1. **`apps/web-platform/app/api/apply/apply-form-contract.json`:**
   - Keep `"honeypotField": "url"` (unchanged during PR 1).
   - Add `"acceptedHoneypotFields": ["url", "sol_b7k2"]`.
2. **`apps/web-platform/app/api/apply/apply.ts`:**
   - Extend `ApplyFormContract` interface with optional `acceptedHoneypotFields?: readonly string[]` and `retiredHoneypotFields?: readonly string[]`.
   - Compute `ACTIVE_HONEYPOT_FIELDS` (from `acceptedHoneypotFields ?? [honeypotField]`) and `KNOWN_FIELD_NAMES` (union of `Object.keys(fields)`, `ACTIVE_HONEYPOT_FIELDS`, and `retiredHoneypotFields ?? []`).
   - Extract `validateEmail(raw: string)` helper from `validateFields()` (preserving CRLF→LF trim, NUL check, `SINGLE_LINE_FORBIDDEN_RE`, lowercase before `maxLength <= 254`, and `EMAIL_RE`).
   - Refactor `handleApplyPost()` to execute in strict CTO Ruling 2 order:
     1. Rate limit (`cf-connecting-ip`) → `303 /apply/error/`.
     2. Bounded `parseFormFields()` (8 KiB) → on failure `warnSubmitRejected(ip, "validate", { reason })` + `303 /apply/error/`.
     3. Active honeypot check FIRST across `ACTIVE_HONEYPOT_FIELDS` → non-empty trimmed value → `warnSubmitRejected(ip, "honeypot")` + `303 /apply/received/` (zero DB, zero Buttondown, zero notice).
     4. Structural pre-checks: unknown field (`!KNOWN_FIELD_NAMES.has(key)` → `unknown_field`) and NUL byte (`raw.includes("\u0000")` → `nul_byte` with contract field name only if `key in APPLY_CONTRACT.fields`).
     5. **Early `regulated_data === "yes"` short-circuit (BEFORE `validateFields`):**
        - Normalize `regulatedVal = (parsed.fields.get("regulated_data") ?? "").replace(/\r\n?/g, "\n").trim()`.
        - If `regulatedVal === "yes"`:
          - Ignore all 11 other application fields (`product_name`, `product_url`, `stage`, `mrr_band`, `team_size_band`, `has_developer`, `github_ownership`, `hosting`, `trigger`, `trigger_other`, `launch_date`) whether empty, omitted, or filled.
          - Validate `beta_updates_opt_in` (normalize + trim; non-empty must be in `ALLOWED_ENUM_SETS.get("beta_updates_opt_in")`, else `warnSubmitRejected(ip, "validate", { reason: "not_allowed", field: "beta_updates_opt_in" })` + `303 /apply/error/`).
          - If `beta_updates_opt_in` is unchecked (`""`): ignore `email` completely; zero DB write, zero Buttondown call, zero ops notice, zero logs/Sentry → `303 /apply/not-a-fit/`.
          - If `beta_updates_opt_in` is checked: validate `email` via `validateEmail()` (missing/control/too_long/invalid → `warnSubmitRejected(ip, "validate", { reason, field: "email" })` + `303 /apply/error/`, PII-free, `null` first arg per `#8629`); if valid → `await optInToButtondown(email, "regulated-waitlist")` (`omitIp: true`) → zero DB write, zero ops notice → `303 /apply/not-a-fit/`.
     6. Eligible path (`regulatedVal !== "yes"`): run `validateFields(parsed.fields)` (requiring `regulated_data === "no"` and all contract-required fields), insert into `public.beta_applications`, await ops notice + optional `"beta-applicant"` Buttondown call, return `303 /apply/received/`.
3. **`apps/web-platform/test/api-apply-route.test.ts`:**
   - Add unit tests for:
     - `regulated_data="yes"` with ONLY `regulated_data` (all other fields omitted) → `303 /apply/not-a-fit/`, zero insert, zero Buttondown, zero notice, zero logs.
     - `regulated_data="yes"` + `beta_updates_opt_in="yes"` + valid `email` (all other fields omitted) → `303 /apply/not-a-fit/`, Buttondown called with lowercased email + `{ tag: "regulated-waitlist", omitIp: true }`, zero insert.
     - `regulated_data="yes"` + `beta_updates_opt_in="yes"` + missing or malformed `email` → `303 /apply/error/`, `warnSubmitRejected(null, op="validate", { reason: "required" | "invalid_email", field: "email" })`, zero PII in warnings.
     - `regulated_data="yes"` + invalid `beta_updates_opt_in="bogus"` → `303 /apply/error/`, `op="validate"`, `field="beta_updates_opt_in"`.
     - `regulated_data="yes"` + unknown field OR NUL byte → `303 /apply/error/`, `op="validate"` (security pre-checks run before regulated short-circuit).
     - `regulated_data="yes"` + `beta_updates_opt_in="yes"` + filled honeypot (`sol_b7k2` or `url`) → `303 /apply/received/`, zero Buttondown call, `op="honeypot"` (honeypot precedes regulated branch).
     - Both `url` and `sol_b7k2` accepted when empty (zero `unknown_field`) and trigger honeypot when filled in PR 1.
4. **`knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md`:**
   - Append `## Amendment (2026-12-14, #14090)` documenting the early `regulated_data === "yes"` short-circuit and the two-PR `url` → `sol_b7k2` honeypot migration (`acceptedHoneypotFields` in PR 1; `retiredHoneypotFields` in PR 2).

---

### Phase 2 (PR 2 — `soleur.ai` UI, Copy, Honeypot Cutover, Blog CTAs & Guards — Merge After PR 1 Is Live)

**Precondition:** PR 1 merged and `web-platform-release.yml` live on `app.soleur.ai` + operator approval of updated `.pen` wireframes/screenshots.

1. **Server honeypot retirement (`apps/web-platform/app/api/apply/{apply-form-contract.json,apply.ts}` + `apps/web-platform/test/api-apply-route.test.ts`):**
   - Switch `apply-form-contract.json`: `"honeypotField": "sol_b7k2"`, remove `acceptedHoneypotFields`, add `"retiredHoneypotFields": ["url"]`.
   - In `apply.ts`: check honeypot ONLY on `APPLY_CONTRACT.honeypotField` (`sol_b7k2`); keep `retiredHoneypotFields` (`url`) in `KNOWN_FIELD_NAMES` and silently ignore its value (whether empty or autofilled by a stale pre-cutover browser tab).
   - Update `api-apply-route.test.ts`: update the existing honeypot test (`api-apply-route.test.ts:282-310`) from `url` → `sol_b7k2` (filled `sol_b7k2` → `303 /apply/received/` + `op="honeypot"`), and add a stale-tab `url` regression test (both `url: ""` and `url: "https://autofilled.example"` with valid fields → succeeds with `303 /apply/received/`, 1 insert, zero honeypot warn, zero `unknown_field`).
2. **Item 1 — Homepage Apply CTA, Option B Hero Subheader & `#beta-updates` anchor (`plugins/soleur/docs/index.njk`, `plugins/soleur/docs/css/style.css`, `plugins/soleur/docs/_data/site.json`, `plugins/soleur/docs/_includes/page-freshness.njk`, `plugins/soleur/docs/pages/{getting-started,vision}.njk`, `knowledge-base/marketing/{brand-guide,marketing-strategy}.md`, `README.md`, `plugins/soleur/test/seo-aeo-drift-guard.test.ts`):**
   - Update the Segment B hero sub-line per operator decision (`Option B`, 2026-12-14): `"an AI CTO that ships, fixes and maintains your SaaS"` → `"an AI CTO and AI engineering team that ships, operates and maintains your SaaS"` on `index.njk` and sibling live `soleur.ai` / `brand-guide.md` / `README.md` / `seo-aeo-drift-guard.test.ts:1225` (with `"operates"` logged in `brand-guide.md` for Wave 3 external French-counsel review).
   - Inside `#how-it-works > .landing-section-inner` after `</ol>`: insert `<div class="how-steps-cta">` containing `<a href="/pricing/#apply" class="btn btn-primary">Apply as a Beta Tester</a>` (NO `Hero+Apply+Click` class) and `<p class="how-steps-more"><a href="/ai-cto/">What the AI CTO does, and what it never does <span aria-hidden="true">&rarr;</span></a></p>`.
   - Add `id="beta-updates" tabindex="-1"` on `<section class="beta-updates-line" id="beta-updates" tabindex="-1" aria-labelledby="beta-updates-label">` (preserving `id="homepage-beta-updates"` on `<form>`).
   - Rename honeypot in `#homepage-beta-updates` (`index.njk:83`) from `name="url"` → `name="sol_b7k2"`.
   - In `style.css`: add `.how-steps-cta` (desktop centered column, mobile `<= 560px` full-width `.btn`), `.how-steps-more a { display: inline-flex; align-items: center; min-height: 44px; }`, `#how-it-works` & `#beta-updates` `scroll-margin-top: calc(var(--header-h) + var(--space-4))`, and `.beta-updates-line { border-top: 1px solid var(--color-border); padding: var(--space-8) var(--space-5) var(--space-10); }`.
3. **Items 2, 3, 4 — `/pricing/` Form, Skip Link, JS State Machine, Error Page & Critical CSS (`plugins/soleur/docs/pages/pricing.njk`, `plugins/soleur/docs/pages/apply-error.njk`, `plugins/soleur/docs/js/apply-form.js`, `plugins/soleur/docs/css/style.css`, `plugins/soleur/docs/_includes/{base,newsletter-form}.njk`, `plugins/soleur/docs/scripts/check-critical-css-coverage.mjs`):**
   - **Mobile skip link (`pricing.njk`):** Right after `<span id="waitlist" ...></span>` and before `<div class="apply-layout">`, add `<div class="apply-mobile-skip"><a href="#apply-form-card" class="apply-mobile-skip-link">Skip to the application form <span aria-hidden="true">&darr;</span></a></div>`. Add `id="apply-form-card" tabindex="-1"` on `.apply-form-card` and `scroll-margin-top: calc(var(--header-h) + var(--space-4))` on both `.apply-form-card` and `#apply-form`.
   - **Critical CSS (`base.njk` + `check-critical-css-coverage.mjs`):** Inline **both** `.apply-mobile-skip` (`display:none` by default, `display:block` inside `@media(max-width:960px)`) **and** `.apply-mobile-skip-link` (layout/color/border/44px tap-target rules inside `@media(max-width:960px)`) in `base.njk` `<style>` (required because `check-critical-css-coverage.mjs` prefix-matches `apply-mobile-skip` and `apply-mobile-skip-*`; inline CSS is currently `3429` B gzipped vs `9216` B warn cap), and add `"apply-mobile-skip"` to `ABOVE_FOLD_PREFIXES` in `check-critical-css-coverage.mjs`.
   - **Regulated-data first (`pricing.njk`):**
     - Insert `<div class="apply-gate">` at the top of `#apply-form` (eyebrow `"Before you start"`, `#apply-regulated` fieldset with `aria-describedby="apply-regulated-hint"`, always-visible 1-line `.apply-hint`, `Yes` (`required aria-controls="apply-not-a-fit-notice apply-eligible-fields"`) / `No`, reworded `#apply-not-a-fit-notice`, persistent `#apply-not-a-fit-live`).
     - Wrap numbered Steps 1–3 (`1 Your product`, `2 Your setup` without regulated_data, `3 Why now` without email/opt-in) in `<div class="apply-eligible-fields" id="apply-eligible-fields">`.
     - Place `#apply-email` + `beta_updates_opt_in` in `<div class="apply-contact-block" id="apply-contact-block">` directly below `#apply-eligible-fields` (keeping `#apply-privacy` and submit button always visible).
     - Add `id="apply-footnote"` on `.apply-footnote`.
     - Rename honeypot (`pricing.njk:225-226`): `id="apply-sol-b7k2"`, `for="apply-sol-b7k2"`, `name="sol_b7k2"`, label `"Leave this field empty"`, `tabindex="-1"`, `autocomplete="off"`, inside `.honeypot-trap[aria-hidden="true"]`.
     - Contrast polish in `style.css`: `.apply-notice` body color `#b5b0a6` (`> 7:1` on `#241c0e`); `.apply-gate` / `.apply-gate-label` / `.apply-eligible-fields` / `.apply-contact-block` rules.
   - **Progressive enhancement (`js/apply-form.js`):**
     - Single idempotent `syncRegulated()` called on init, `change` (`regulated_data`, `beta_updates_opt_in`), `input` (`email`), and `pageshow` (after resetting `pending`/`aria-busy`):
       - When `regulated_data === "yes"`: hide `#apply-eligible-fields` (`hidden = true`) AND set `disabled = true` on every `<fieldset>` inside `#apply-eligible-fields` (preventing HTML5 validation errors and preventing pre-typed answers from submitting); show `#apply-not-a-fit-notice`; write `LIVE_TEXT` to `#apply-not-a-fit-live` only on change; hide `#apply-footnote`; set `email.required = optIn.checked`; set `#apply-email-hint` to `"Used only if you tick the beta-updates box below. Otherwise nothing is stored."` (unchecked) or `"We'll send a confirmation email via Buttondown when you submit."` (checked) and swap submit label (`"Notify me when regulated support opens"` when `optIn.checked`, `"Continue (nothing saved)"` when unchecked); if `!optIn.checked && email.value.trim() !== ""`, set `optIn.setCustomValidity("Tick this box to receive regulated-support updates, or clear your email to continue without saving.")` (else `""`).
       - When `regulated_data !== "yes"`: unhide & re-enable `#apply-eligible-fields` fieldsets; restore `email.required = true`, default `#apply-email-hint`, `"Send application"` label, `#apply-footnote` visible, clear `optIn` custom validity, clear `#apply-not-a-fit-live`, and call `syncTriggerOther()` AFTER re-enabling fieldsets.
       - On `submit`: suppress `plausible("Apply Form Submit")` when `regulated_data === "yes"` so conversion analytics stay clean; use mode-appropriate pending button copy (`"Sending request…"` / `"Continuing…"` / `"Sending application…"`).
   - **Error page polish (`plugins/soleur/docs/pages/apply-error.njk`):** Add a concise bullet under Common causes for invalid email format (e.g., dotless domains that pass HTML5 `type="email"` but fail server `EMAIL_RE`).
   - **Site-wide honeypot rename + CSP hash (`_includes/newsletter-form.njk`, `_includes/base.njk`):**
     - Rename `name="url"` → `name="sol_b7k2"` in `newsletter-form.njk:15` and `base.njk:323` (`form.querySelector('input[name="sol_b7k2"]')`), and strip the empty honeypot key from `URLSearchParams` before `fetch` to Buttondown.
     - Recompute the exact SHA-256 hash of the inline `<script>` in `base.njk:35` and verify with `bash plugins/soleur/skills/seo-aeo/scripts/validate-csp.sh` and `bun test plugins/soleur/test/seo-aeo-drift-guard.test.ts`.
4. **Item 5 — Unified CMO+CLO "Hosted" Sentence & `#9579` Guard (`llms.txt.njk`, `getting-started.njk`, `compare-soleur-vs-cursor.njk`, `compare-soleur-vs-devin.njk`, `seo-aeo-drift-guard.test.ts`):**
   - Apply the verbatim CMO+CLO agreed sentence across all 4 files (updating visible HTML AND JSON-LD twins in `getting-started.njk` lines 282/322, 290/338, 294/346, 306/370 and `compare-soleur-vs-cursor.njk` lines 80, 121/191, plus `compare-soleur-vs-devin.njk` line 84 and `llms.txt.njk` lines 36–37). Keep self-hosted BSL 1.1 plugin in its own separate sentence. Update `date:` / `last_updated:` on edited pages so the freshness guard (`seo-aeo-drift-guard.test.ts:2554`) stays green.
   - Update `plugins/soleur/test/seo-aeo-drift-guard.test.ts`:
     - Append `hand-picked beta|by application(?: only)?|closed beta|invite-only` to `NOT_YET_RE` (`:1969-1970`); NEVER add bare `\bbeta\b` or `\bapply\b`.
     - Add one isolated probe per new alternative to `PROBES.NOT_YET_RE` (`:2218-2228`) and bump `minAlternatives` to the exact measured `ablations(NOT_YET_RE).length`.
     - Add `["Hosted beta plans start at $49 per month.", "marketing"]` to `bad` (`:2363`) and the verbatim CMO+CLO sentence to `good` (`:2372`).
     - Update `llms.txt` check (`:2520-2524`) to assert both `/hand-picked beta/i` AND `/by application/i` AND `.not.toMatch(/coming soon/i)`.
     - Add `"What do I need to run Soleur?"` (`getting-started/index.html`) and `"How does pricing compare between Cursor and Soleur?"` (`compare/soleur-vs-cursor/index.html`) to the visible-equals-JSON-LD twin test (`:2571-2589`).
5. **Item 6 — Repoint 14 Pre-Cutoff Blog Posts (`plugins/soleur/docs/blog/*.md`):**
   - Update all 14 verified posts linking to `https://soleur.ai/pricing/#waitlist`:
     - 9 mid-sentence posts (`2026-10-23`, `2026-10-26`, `2026-10-27`, `2026-10-29`, `2026-11-03`, `2026-11-05`, `2026-11-10`, `2026-11-12`, `2026-11-17`): `[join the waitlist](https://soleur.ai/pricing/#waitlist)` → `[get beta updates](https://soleur.ai/#beta-updates)`.
     - 4 sentence-start posts (`2026-11-19`, `2026-12-03`, `2026-12-07`, `2026-12-08`): `[Join the waitlist](https://soleur.ai/pricing/#waitlist)` → `[Get beta updates](https://soleur.ai/#beta-updates)`.
     - 1 rollout post (`2026-12-09-ai-team-remembers-company-decisions-by-meaning.md:55`): `Explore Soleur and join the hosted workspace rollout at [soleur.ai](https://soleur.ai/pricing/#waitlist).` → `Explore Soleur and [get beta updates](https://soleur.ai/#beta-updates).`
   - Preserve each post's `date:` frontmatter (`BlogPosting.datePublished < CUTOFF`) and surrounding dated-record prose unchanged.
6. **Contract Test & Legal Register (`plugins/soleur/test/apply-form-contract.test.ts`, `knowledge-base/legal/article-30-register.md`):**
   - In `apply-form-contract.test.ts`: assert `contract.honeypotField === "sol_b7k2"` (and `!== "url"`), assert no `<input>`/`<select>`/`<textarea>` in any built HTML form on `soleur.ai` carries `name="url"`, assert `#apply-regulated` appears before `#apply-product-name` in `pricing/index.html`, and assert `#beta-updates` exists on `index.html`.
   - In `knowledge-base/legal/article-30-register.md`: in-cell update to PA-41 `(g) TOMs` item (3) (`sol_b7k2`) and Art. 5(1)(c) regulated-first short-circuit (conditioned on PR merge, per CLO Ruling 2).

## Files to Edit

### PR 1 (Server Additive-First + Design Artifacts)
- `apps/web-platform/app/api/apply/apply-form-contract.json`
- `apps/web-platform/app/api/apply/apply.ts`
- `apps/web-platform/test/api-apply-route.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md`
- `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen` *(already updated in planning)*
- `knowledge-base/product/design/icp-realignment/design-partner-application.pen` *(already updated in planning)*
- `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md` *(already updated in planning)*
- `knowledge-base/product/design/icp-realignment/screenshots/{01-homepage-hero-desktop,02-homepage-hero-mobile,03-beta-tester-application-desktop,04-beta-tester-application-mobile,07-application-screening-notes,17-application-inline-not-a-fit}.png` *(already updated in planning)*

### PR 2 (Docs Cutover + Server Honeypot Retirement + Guards)
- `apps/web-platform/app/api/apply/apply-form-contract.json`
- `apps/web-platform/app/api/apply/apply.ts`
- `apps/web-platform/test/api-apply-route.test.ts`
- `plugins/soleur/docs/index.njk`
- `plugins/soleur/docs/pages/pricing.njk`
- `plugins/soleur/docs/pages/apply-error.njk`
- `plugins/soleur/docs/js/apply-form.js`
- `plugins/soleur/docs/css/style.css`
- `plugins/soleur/docs/_includes/base.njk`
- `plugins/soleur/docs/_includes/newsletter-form.njk`
- `plugins/soleur/docs/scripts/check-critical-css-coverage.mjs`
- `plugins/soleur/docs/llms.txt.njk`
- `plugins/soleur/docs/pages/getting-started.njk`
- `plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk`
- `plugins/soleur/docs/pages/compare-soleur-vs-devin.njk`
- `plugins/soleur/test/apply-form-contract.test.ts`
- `plugins/soleur/test/seo-aeo-drift-guard.test.ts`
- `knowledge-base/legal/article-30-register.md`
- 14 pre-cutoff blog posts under `plugins/soleur/docs/blog/`:
  - `plugins/soleur/docs/blog/2026-10-23-agentic-verification-checklist-shipped.md`
  - `plugins/soleur/docs/blog/2026-10-26-run-your-ai-company-on-google-antigravity.md`
  - `plugins/soleur/docs/blog/2026-10-27-audited-102-guardrails-four-portable.md`
  - `plugins/soleur/docs/blog/2026-10-29-property-test-cannot-fail-teaches-nothing.md`
  - `plugins/soleur/docs/blog/2026-11-03-first-property-test-found-real-bug.md`
  - `plugins/soleur/docs/blog/2026-11-05-map-that-cant-drift.md`
  - `plugins/soleur/docs/blog/2026-11-10-test-the-migration-not-just-the-schema.md`
  - `plugins/soleur/docs/blog/2026-11-12-map-that-only-records-what-the-agent-saw.md`
  - `plugins/soleur/docs/blog/2026-11-17-flaky-test-passed-on-retry-quarantine.md`
  - `plugins/soleur/docs/blog/2026-11-19-first-we-made-green-mean-something.md`
  - `plugins/soleur/docs/blog/2026-12-03-alarm-passed-every-rehearsal-never-rings.md`
  - `plugins/soleur/docs/blog/2026-12-07-company-notes-disappear-when-you-rephrase.md`
  - `plugins/soleur/docs/blog/2026-12-08-agent-platform-vs-ai-organization.md`
  - `plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-by-meaning.md`

## Files to Create

None (all changes edit existing files and update existing `.pen` / screenshot artifacts; planning artifacts live in `knowledge-base/project/{plans,specs}/`).

## Architecture Decision (ADR/C4)

### ADR
Amend `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md` in PR 1 with a dated `## Amendment (2026-12-14, #14090)` section recording: (1) early server-side `regulated_data === "yes"` short-circuit before full field validation (with conditional `email` validation only when `beta_updates_opt_in` is checked), and (2) the two-PR additive-first honeypot rename (`url` → `sol_b7k2` via `acceptedHoneypotFields` in PR 1 and `retiredHoneypotFields` in PR 2).

### C4 views
No C4 impact — verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS):
- **External human actors:** `betaContact` (`model.c4:138-141`, `"Beta Tester / Prospect"`) already models founders submitting `soleur.ai/pricing/` → `app.soleur.ai/api/apply` under Art. 6(1)(b) with optional Art. 6(1)(a) Buttondown opt-in (`ADR-345`).
- **External systems / vendors:** `cloudflare`, `buttondown`, `resend`, `sentry`, `plausible` are all already modeled; zero new vendors or sub-processors.
- **Containers / data stores:** `platform.webapp.api` and `platform.infra.betaApplicationsStore` (`views.c4:82`) are already modeled and unchanged in topology.
- **Actor ↔ surface access relationships:** Unchanged (`betaContact` retains zero direct read access to `beta_applications`; no new workflow, cron monitor, or Resend emitter added, so embedded counts C1–C9 remain exact).

### Sequencing
Amendment lands in PR 1 alongside the server short-circuit and `acceptedHoneypotFields`, documenting PR 2's target `retiredHoneypotFields` cutover state.

## Guard Contract

This plan modifies two existing CI guards (`plugins/soleur/test/seo-aeo-drift-guard.test.ts` `#9579 Guard 1` and `plugins/soleur/test/apply-form-contract.test.ts`).

### Guard 1 — `#9579` Hosted Availability Qualifier & `llms.txt` Parity (`plugins/soleur/test/seo-aeo-drift-guard.test.ts`)

**Property.** No built marketing page or `llms.txt` entry may state a hosted availability/price phrase without a narrow gated non-GA qualifier (`NOT_YET_RE`), and `llms.txt`'s `Pricing` and `Getting Started` entries must carry the agreed gated beta qualifier with zero `"coming soon"` phrasing.

**Assembly.** Every built HTML page under `_site/` (`marketingPages()`, `blogPages()`) plus `_site/llms.txt` flows through `assemble()` → `scanPages()` / `scanLlms()` → `violationsIn()`, which evaluates `AVAILABILITY_RE.test(s) && !NOT_YET_RE.test(s)` across visible text, JSON-LD strings, and attributes; `ablations(NOT_YET_RE)` + `PROBES.NOT_YET_RE` mechanically verify every alternation branch; the `llms.txt` test inspects `_site/llms.txt` line-by-line for `Pricing` and `Getting Started`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `"Hosted beta plans start at $49 per month."` to a marketing page (tests bare `"beta"` cannot bypass `NOT_YET_RE`) | RED |
| 2 | Delete one probe or trim one alternation from `NOT_YET_RE` without updating `PROBES.NOT_YET_RE` / `minAlternatives` (targets guard's own ablation dispatch) | RED |
| 3 | Leave `Pricing` compliant in `llms.txt.njk` while putting `"hosted version coming soon"` back on the second entry (`Getting Started`) | RED |

### Guard 2 — Apply Form Contract & Site-Wide No-`url`-Honeypot Invariant (`plugins/soleur/test/apply-form-contract.test.ts`)

**Property.** No form control anywhere in the built `soleur.ai` site uses `name="url"`, `/pricing/#apply-form` matches `apps/web-platform/app/api/apply/apply-form-contract.json` (`honeypotField === "sol_b7k2"`), and `#apply-regulated` precedes `#apply-product-name` in document order.

**Assembly.** The built Eleventy output directory `_site/` (via `builtSite()` + `walkHtmlFiles(SITE)`) parsed through `tagsOf()` / `tagAttrs()` against the single JSON oracle `apps/web-platform/app/api/apply/apply-form-contract.json`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `pricing.njk` honeypot back to `name="url"` (or rename `apply-form-contract.json` without updating `pricing.njk`) | RED |
| 2 | Point `walkHtmlFiles` at an empty/missing build or remove the `/pricing/` form action so 0 forms are checked (targets guard's own dispatch) | RED |
| 3 | Keep `pricing.njk` clean on `sol_b7k2` while leaving a second form (`index.njk` or `newsletter-form.njk`) with `name="url"`, OR move `#apply-regulated` back below `#apply-product-name` | RED |

## User-Brand Impact

- **If this lands broken, the user experiences:** A prospective SaaS founder submitting `/pricing/#apply-form` hits a `303 /apply/error/` bounce (from deploy-skew `unknown_field` or broken validation order), has their real application silently dropped to fake-success `/apply/received/` by autofill tripping the honeypot, or is a regulated-data founder forced to fill out 8+ fields before being told they are disqualified (or blocked from opting into `regulated-waitlist`).
- **If this leaks, the user's data / workflow is exposed via:** A regression in `apps/web-platform/app/api/apply/apply.ts` branch ordering could persist a regulated-data (`government, health, fintech or crypto`) founder's answers into `public.beta_applications` (violating our explicit *"stores none of your answers"* / GDPR Art. 5(1)(c) & Art. 9 exclusion commitment) or leak submitted field values/emails into Sentry `op="validate"` warnings.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** At our current 3–5 hand-picked design-partner beta stage, a single silently dropped founder application or a single regulated-data submission erroneously stored in `beta_applications` directly breaks Soleur's core grounded/accountable/honest brand promise and GDPR boundary at N=1 (affirmed by both CPO and CTO rulings on 2026-12-14; CPO plan-time sign-off granted with 5 binding conditions; `soleur:engineering:review:user-impact-reviewer` required at review time).

## Observability

Covers `apps/web-platform/app/api/apply/{apply.ts,apply-form-contract.json}` and the `soleur.ai` Eleventy publish pipeline (`.github/workflows/deploy-docs.yml`). Reuses existing Terraform alert `sentry_alert.beta_apply_failure` (`apps/web-platform/infra/sentry/issue-alerts.tf:3534-3563`, pinned by `apps/web-platform/test/sentry-beta-apply-alert-op-contract.test.ts`); zero Terraform changes required.

```yaml
liveness_signal:
  what: "GET https://app.soleur.ai/api/apply returns HTTP 405 Method Not Allowed (POST-only route live behind PUBLIC_PATHS); deploy-docs.yml Build-identity Probes A & B verify soleur.ai apex matches deployed commit SHA"
  cadence: "probed post-merge on PR 1 and PR 2 and by preflight Check 10; deploy-docs.yml runs on every push to main touching plugins/soleur/docs/**"
  alert_target: "Layer 2 pino -> Sentry mirror routed via existing Terraform Sentry issue alert sentry_alert.beta_apply_failure (apps/web-platform/infra/sentry/issue-alerts.tf:3534-3563) emailing issue_owners (ActiveMembers fallthrough); Layer 6 workflow run log for docs gates"
  configured_in: "apps/web-platform/app/api/apply/route.ts; apps/web-platform/app/api/apply/apply.ts; apps/web-platform/infra/sentry/issue-alerts.tf:3534-3563; .github/workflows/deploy-docs.yml"
error_reporting:
  destination: "Layer 2 pino -> Sentry mirror via @/server/observability (reportSilentFallback / warnSilentFallback with null first arg per #8629), tagged with Layer 5 Sentry release and shipped via Layer 3 Vector"
  fail_loud: "unexpected handler or Supabase insert errors emit reportSilentFallback(null, { feature: 'beta-apply', op: 'insert' | 'handler', extra: { code } }) and redirect the applicant 303 to https://soleur.ai/apply/error/ (never JSON, never 403, zero PII)"
failure_modes:
  - mode: "Contract or validation rejection (deploy-skew unknown_field, nul_byte, invalid beta_updates_opt_in, or regulated opt-in missing/invalid email)"
    detection: "Layer 2 pino -> Sentry mirror via warnSubmitRejected(ip, 'validate', { reason, field }) with null first arg (apply.ts:114-136), tagged with Layer 5 Sentry release and shipped via Layer 3 Vector at WARN level"
    alert_route: "Existing Terraform Sentry issue alert sentry_alert.beta_apply_failure (feature=beta-apply AND op in (insert,handler,validate)) -> email issue_owners (ActiveMembers)"
  - mode: "Honeypot false positive (autofill populates sol_b7k2 and silently redirects a real application to /apply/received/)"
    detection: "Layer 2 pino -> Sentry mirror via throttled warnSubmitRejected(ip, 'honeypot') with null first arg (apply.ts:120-127,489), tagged with Layer 5 Sentry release and shipped via Layer 3 Vector at WARN level"
    alert_route: "Non-paging searchable Sentry stream (feature:beta-apply op:honeypot; excluded from beta_apply_failure by sentry-beta-apply-alert-op-contract.test.ts to prevent bot page storms)"
  - mode: "Regulated-data opt-in Buttondown API failure (regulated_data='yes' + beta_updates_opt_in checked)"
    detection: "Layer 2 pino -> Sentry mirror via warnSilentFallback with feature=beta-apply, op=buttondown, PII-free status code only (apply.ts:457-461), tagged with Layer 5 Sentry release and Layer 3 Vector"
    alert_route: "Non-paging Sentry stream (feature:beta-apply op:buttondown); applicant still receives 303 /apply/not-a-fit/ with zero DB write"
  - mode: "Supabase insert error or unhandled handler throw on eligible application"
    detection: "Layer 2 pino -> Sentry mirror via reportSilentFallback(null, { feature: 'beta-apply', op: 'insert' | 'handler', extra: { code } }) (apply.ts:544-560, route.ts:42-47), tagged with Layer 5 Sentry release and Layer 3 Vector at ERROR"
    alert_route: "Existing Terraform Sentry issue alert sentry_alert.beta_apply_failure -> email issue_owners (ActiveMembers)"
  - mode: "Docs CSP hash mismatch after base.njk inline script edit, FOUC regression on .apply-mobile-skip, or Cloudflare Pages apex publish failure"
    detection: "Layer 6 workflow run log (validate-csp.sh, check-critical-css-coverage.mjs, screenshot-gate.mjs, and Build-identity Probes A & B in .github/workflows/deploy-docs.yml)"
    alert_route: "Layer 6 synchronous GitHub Actions check failure blocking merge/deploy (::error:: annotations on apex SHA mismatch)"
logs:
  where: "Layer 2 pino -> Sentry mirror + Layer 3 Vector -> Better Stack (structured WARN/ERROR logs carrying static reason/code and contract field name only; zero applicant email, zero free text, zero unknown client keys)"
  retention: "Sentry & Better Stack plan retention; zero applicant PII is logged or retained in observability stores"
discoverability_test:
  command: "curl -s --max-time 5 -o /dev/null -w '%{http_code}\\n' https://app.soleur.ai/api/apply"
  expected_output: "405"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14090] 1. Homepage Apply CTA: add an Apply call-to-action right after \"How it works\" on / (conversion seat). Needs a .pen update." | Phase 2 Step 2 (`index.njk`, `style.css`) + `homepage-hero-ai-engineering-department.pen` & screenshots `01`/`02` | mapped |
| 2 | "[issue #14090] 2. Mobile skip link: add \"Skip to the application form\" on /pricing/ with scroll-margin (conversion seat). Needs a .pen update." | Phase 2 Step 3 (`pricing.njk`, `style.css`, `base.njk`, `check-critical-css-coverage.mjs`) + `design-partner-application.pen` & screenshot `04` | mapped |
| 3 | "[issue #14090] 3. Regulated-data question first: move #apply-regulated to the top of the form so regulated applicants are routed before filling everything; reword the not-a-fit notice. Needs a .pen update, plus server-side ordering/validation in apps/web-platform/app/api/apply/." | Phase 1 Steps 1–4 (`apply.ts`, `api-apply-route.test.ts`, `ADR-345`) + Phase 2 Step 3 (`pricing.njk`, `apply-form.js`, `style.css`, `apply-error.njk`) + `design-partner-application.pen` & screenshots `03`/`04`/`07`/`17` | mapped |
| 4 | "[issue #14090] 4. Honeypot field name: the honeypot is name=\"url\" next to the visible product_url (autocomplete=\"url\"), so autofill can trip it and silently drop a real application. Rename it to a meaningless name on both form and server (Wave 2a contract change; apply-form-contract.test.ts and api-apply-route tests)." | Phase 1 Steps 1–3 (`acceptedHoneypotFields`) + Phase 2 Steps 1–3 & 6 (`sol_b7k2`, `retiredHoneypotFields`, `pricing.njk`, `index.njk`, `newsletter-form.njk`, `base.njk` + CSP hash, `apply-form-contract.test.ts`, `api-apply-route.test.ts`, `article-30-register.md`) | mapped |
| 5 | "[issue #14090] 5. One agreed \"hosted\" sentence: llms.txt.njk, pages/getting-started.njk (FAQ), compare-soleur-vs-cursor.njk and compare-soleur-vs-devin.njk (table rows plus JSON-LD) still promise \"hosted version coming soon\". The seo-aeo #9579 rule requires that qualifier. Get CMO and CLO to agree one sentence and apply it to all of them, plus the #9579 qualifier list." | Phase 2 Step 4 (`llms.txt.njk`, `getting-started.njk`, `compare-soleur-vs-cursor.njk`, `compare-soleur-vs-devin.njk`, `seo-aeo-drift-guard.test.ts`) + CMO+CLO agreed sentence | mapped |
| 6 | "[issue #14090] 6a. Old waitlist subscribers: move homepage-waitlist subscribers to the beta-updates list." | — | descoped — justification: Explicitly forbidden by CLO Condition 5 on `#14091` (2026-12-13) ("Do not auto-add anyone to beta-updates, beta-applicant or the newsletter. Only a fresh opt-in on the application form adds them") and superseded by the scheduled Condition 6 purge on/before 2027-01-15. |
| 7 | "[issue #14090] 6b. Repoint the 16 pre-cutoff blog posts whose \"join the waitlist\" link goes to /pricing/#waitlist, which now lands on the Beta Tester application." | Phase 2 Step 5 (all 14 verified `/pricing/#waitlist` posts in `plugins/soleur/docs/blog/` repointed to `https://soleur.ai/#beta-updates`) + Phase 2 Step 2 (`#beta-updates` anchor on `index.njk`) | mapped |
| 8 | "[brief] Also check open issue #9107 ([P2](aeo): /getting-started/ FAQ opens 'Nothing to install') to verify whether Item 5 resolves it too." | Verified in Research Reconciliation + Phase 2 Step 4 (`getting-started.njk` visible + JSON-LD twins + `Closes #9107`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `index.njk` + `style.css` (How it works CTA & `#beta-updates` anchor) | asks 1, 7 | asked |
| `pricing.njk` + `style.css` + `apply-form.js` (mobile skip link, regulated-first gate, shared contact block, honeypot `sol_b7k2`) | asks 2, 3, 4 | asked |
| `apps/web-platform/app/api/apply/{apply-form-contract.json,apply.ts}` + `api-apply-route.test.ts` (two-PR additive-first honeypot + regulated-first short-circuit) | asks 3, 4 | asked |
| `plugins/soleur/docs/_includes/{base,newsletter-form}.njk` (inline critical CSS for `.apply-mobile-skip`; site-wide `name="url"` → `name="sol_b7k2"` + CSP hash) | asks 2, 4 ("Item 4: no form field named `url`") | asked |
| `plugins/soleur/docs/scripts/check-critical-css-coverage.mjs` (`ABOVE_FOLD_PREFIXES` entry for `apply-mobile-skip`) | — | inferred — justification: Required by `cq-eleventy-critical-css-screenshot-gate` so future edits cannot drop the inlined `.apply-mobile-skip` desktop-hide rule and cause FOUC. |
| `plugins/soleur/docs/pages/apply-error.njk` (email-format bullet under Common causes) | — | inferred — justification: Spec-flow Gap 3.6 — regulated opt-in submits with dotless emails pass HTML5 `type="email"` but fail server `EMAIL_RE` and land on `/apply/error/`; without an email-format hint the user hits an unexplained error loop. |
| `llms.txt.njk`, `getting-started.njk`, `compare-soleur-vs-{cursor,devin}.njk`, `seo-aeo-drift-guard.test.ts` | asks 5, 8 | asked |
| `plugins/soleur/test/apply-form-contract.test.ts` | ask 4 ("the contract test pins the new name on both sides") | asked |
| 14 `plugins/soleur/docs/blog/*.md` files | ask 7 | asked |
| `knowledge-base/product/design/icp-realignment/*.pen` + 6 screenshots + `designer-alignment-pack.md` | asks 1–3 ("Items 1–3 are in the `.pen` file and approved by the operator before being built") | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md` | — | inferred — justification: Required by plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) because PR 1/PR 2 amend ADR-345 Decision #1 (honeypot field name and regulated-data short-circuit). |
| `knowledge-base/legal/article-30-register.md` (PA-41 in-cell update) | — | inferred — justification: Required by CLO Ruling 2 because PA-41 `(g) TOMs` item (3) currently names the retired `url` honeypot field. |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `plugins/soleur`, `knowledge-base`
- Planned files: 42 unique files (`33` code/docs/blog/legal + `9` already-updated design/screenshot artifacts; PR 1 touches `13` files = `4` server/ADR + `9` design/screenshots; PR 2 touches `32` files = `18` non-blog + `14` blog; `3` server files overlap across PR 1 & PR 2) | Estimated changed lines: ~420
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — **PR 1** (`Ref #14090`, 13 files: `4` server/ADR files + `9` updated `.pen`/screenshot/design files: `app.soleur.ai` additive-first `acceptedHoneypotFields` + early `regulated_data === "yes"` short-circuit + `ADR-345` amendment + operator-reviewable `.pen` wireframes) merged and verified live on `app.soleur.ai` BEFORE **PR 2** (`Closes #14090`, `Closes #9107`, 32 files: Items 1–6 `soleur.ai` cutover + `retiredHoneypotFields` + `#9579` guard + Article 30 PA-41). This split eliminates the guaranteed 10–20 minute Cloudflare Pages vs Docker deploy-skew outage window (`ADR-345 §3`, CTO Ruling 1).

## Acceptance Criteria

### Functional Requirements
- [ ] **FR-1 (Wireframe Artifacts — `#14090` AC #1):** `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen` and `design-partner-application.pen` reflect Items 1–3 (plus canonical `Jikigai SARL` / `legal@jikigai.com`), carry zero `fileToken`, have 6 refreshed PNG previews under `knowledge-base/product/design/icp-realignment/screenshots/`, and are approved by the operator before PR 2 builds the UI changes.
- [ ] **FR-2 (Item 1 — Homepage Apply CTA):** `plugins/soleur/docs/index.njk` renders a primary `"Apply as a Beta Tester"` button (`href="/pricing/#apply"`, without `Hero+Apply+Click`) + `"What the AI CTO does, and what it never does →"` link inside `#how-it-works` after `</ol>`, separated from `#beta-updates` (`id="beta-updates"`, `tabindex="-1"`, `scroll-margin-top: calc(var(--header-h) + var(--space-4))`) by a hairline top border; `#how-it-works` has `scroll-margin-top: calc(var(--header-h) + var(--space-4))`.
- [ ] **FR-3 (Item 2 — Mobile Skip Link on `/pricing/`):** `plugins/soleur/docs/pages/pricing.njk` renders `.apply-mobile-skip` (`"Skip to the application form ↓"` → `#apply-form-card`) at the top of `<section id="apply">` (above `.apply-layout`), visible at `<= 960px` (`>= 44px` tap target, zero horizontal overflow at `320px`) and `display: none` at `> 960px`; `.apply-form-card` carries `id="apply-form-card" tabindex="-1"` and `scroll-margin-top: calc(var(--header-h) + var(--space-4))`; `.apply-mobile-skip` is inlined in `base.njk` critical CSS and registered in `check-critical-css-coverage.mjs` `ABOVE_FOLD_PREFIXES`.
- [ ] **FR-4 (Item 3 — Regulated-Data First UI & Progressive Enhancement):** `#apply-regulated` sits at the top of `#apply-form` inside an unnumbered `"Before you start"` inset gate card with a static 1-line `.apply-hint` visible even with JS off; Steps 1–3 live inside `#apply-eligible-fields`; `Your email` + unchecked `beta_updates_opt_in` live in `#apply-contact-block` below it with `#apply-privacy` always visible. With JS on: selecting `Yes` shows the reworded `#apply-not-a-fit-notice`, announces `#apply-not-a-fit-live` once, hides & disables `#apply-eligible-fields` fieldsets, hides `#apply-footnote`, toggles `email.required = optIn.checked`, swaps submit copy (`"Continue (nothing saved)"` vs `"Notify me when regulated support opens"`), prevents email-typed-without-opt-in confusion via custom validity, suppresses `Apply Form Submit` Plausible event, and cleanly restores Steps 1–3 + `syncTriggerOther()` on `Yes → No` and `pageshow`.
- [ ] **FR-5 (Item 3 — Server Early Regulated-Data Short-Circuit):** `apps/web-platform/app/api/apply/apply.ts` enforces `rate limit → parseFormFields → active honeypot → KNOWN_FIELD_NAMES + NUL check → regulated_data === "yes" short-circuit → validateFields`. On `regulated_data === "yes"`, omits requirement for all 11 other application fields, validates `beta_updates_opt_in`, validates `email` ONLY when opted in (forwarding to Buttondown `"regulated-waitlist"` with `omitIp: true`, or `303 /apply/error/` with PII-free `op="validate"` warn on missing/bad email), performs zero DB insert / zero ops notice / zero PII logging, and returns `303 /apply/not-a-fit/`. `apply-error.njk` lists email format in Common causes.
- [ ] **FR-6 (Item 4 — Zero-Downtime Honeypot Rename):** PR 1 ships `acceptedHoneypotFields: ["url", "sol_b7k2"]` on `app.soleur.ai`; after PR 1 deploys live, PR 2 switches `apply-form-contract.json` to `"honeypotField": "sol_b7k2"` + `"retiredHoneypotFields": ["url"]` (known-and-ignored on server), renames honeypot to `name="sol_b7k2"` across `pricing.njk` (`id="apply-sol-b7k2"`), `index.njk`, `newsletter-form.njk`, and `base.njk:323` (with re-hashed CSP SHA-256), and pins in `apply-form-contract.test.ts` that zero built form controls on `soleur.ai` carry `name="url"`.
- [ ] **FR-7 (Item 5 — Single CMO+CLO Hosted Sentence + `#9579` Guard + `#9107`):** `llms.txt.njk`, `pages/getting-started.njk` (HTML + JSON-LD twins), `pages/compare-soleur-vs-cursor.njk` (table + FAQ HTML/JSON-LD), and `pages/compare-soleur-vs-devin.njk` (table) all use the verbatim CMO+CLO agreed sentence with zero `"coming soon"` phrasing (and zero `"Nothing to install"` / `"10 teams"` on `/getting-started/`, closing `#9107`). `seo-aeo-drift-guard.test.ts` updates `NOT_YET_RE`, `PROBES.NOT_YET_RE`, `minAlternatives`, positive/negative controls, and `llms.txt` assertions (both matching agreed qualifier AND rejecting `/coming soon/i`).
- [ ] **FR-8 (Item 6 — 14 Blog CTAs Repointed & Legacy Migration Excluded):** All 14 verified pre-cutoff blog posts in `plugins/soleur/docs/blog/` repointed from `/pricing/#waitlist` to `https://soleur.ai/#beta-updates` (`grep -rn '/pricing/#waitlist' plugins/soleur/docs/blog/` returns 0 lines); `<span id="waitlist">` preserved on `pricing.njk`; zero Buttondown subscriber migration executed.
- [ ] **FR-9 (Governance Docs):** `ADR-345-beta-application-intake.md` amended in PR 1; `knowledge-base/legal/article-30-register.md` PA-41 updated in-cell in PR 2; `designer-alignment-pack.md` Section 2 updated with Items 1–3 addendum.

### Non-Functional Requirements
- [ ] **Accessibility (WCAG 2.2 AA):** All new interactive elements meet `>= 44px` tap target height and `>= 4.5:1` text contrast (`.apply-notice` body `#b5b0a6` `> 7:1` on `#241c0e`; `.apply-mobile-skip-link` `#C9A962` on `#141414` = `8.19:1`); zero ARIA 1.2 violations (no `aria-expanded` on radio inputs); no programmatic focus jump on radio change; `tabindex="-1"` on `#apply-form-card` and `#beta-updates`.
- [ ] **Performance / Critical CSS:** `node plugins/soleur/docs/scripts/check-critical-css-coverage.mjs` passes under the 9 KB gzip warn cap; `node plugins/soleur/docs/scripts/screenshot-gate.mjs` passes all routes (including 320px narrow-phone zero horizontal overflow and inline-CSS-only checks).
- [ ] **Security & Privacy:** `validate-csp.sh` passes after `base.njk` script update; zero PII in Sentry `op="validate"` / `op="honeypot"` warnings (`null` first arg per `#8629`); `sentry-beta-apply-alert-op-contract.test.ts` and `csrf-coverage.test.ts` stay green.

### Quality Gates
- [ ] PR 1 verification: `apps/web-platform` unit tests (`apps/web-platform/test/api-apply-route.test.ts`, `apps/web-platform/test/migration-200-beta-applications.test.ts`, `apps/web-platform/test/sentry-beta-apply-alert-op-contract.test.ts`, `apps/web-platform/lib/auth/csrf-coverage.test.ts`) + `plugins/soleur/test/apply-form-contract.test.ts` + `tsc --noEmit` all PASS; post-merge `curl -s --max-time 5 -o /dev/null -w '%{http_code}\n' https://app.soleur.ai/api/apply` returns `405` after `web-platform-release.yml` finishes.
- [ ] PR 2 verification: Eleventy build + `validate-csp.sh` + `validate-seo.sh` + `check-critical-css-coverage.mjs` + `screenshot-gate.mjs` + `bun test plugins/soleur/test/{apply-form-contract,seo-aeo-drift-guard,segment-b-positioning-guard}.test.ts` + `apps/web-platform` `api-apply-route.test.ts` all PASS; `soleur:engineering:review:user-impact-reviewer` invoked at review time (`single-user incident`).

## Domain Review

**Domains relevant:** Engineering (CTO), Marketing (CMO), Legal (CLO), Product/UX (CPO, UX Design Lead, Spec Flow Analyzer)

### Engineering (CTO)
**Status:** reviewed
**Assessment:** Issued binding technical Rulings 1–4 (`decision-challenges.md` D1, D2, D4, D7): opaque honeypot `sol_b7k2` (`id="apply-sol-b7k2"`), strict two-PR additive-first sequence per `ADR-345 §3` (`acceptedHoneypotFields` in PR 1 → `retiredHoneypotFields` in PR 2) to eliminate the 10–20 min Cloudflare Pages vs Docker deploy-skew outage window, exact server validation order for early `regulated_data === "yes"` short-circuit, non-vacuous `#9579` `NOT_YET_RE` + ablation contract, and `single-user incident` threshold with 5 canonical failure-mode layer citations.

### Marketing (CMO)
**Status:** reviewed
**Assessment:** Issued binding Rulings 1–3 (`decision-challenges.md` D3, D5): proposed the canonical hosted-beta sentence (reconciled with CLO to include `"by application"`), confirmed exact 14 pre-cutoff blog posts repointing to `https://soleur.ai/#beta-updates` (leaving the `/vision/` link in `2026-04-22-billion-dollar-solo-founder-stack.md` untouched as dated record), confirmed `#9107` fully resolved, and approved Items 1–3 microcopy with zero banned claims.

### Legal (CLO)
**Status:** reviewed
**Assessment:** Issued binding Rulings 1–4 (`decision-challenges.md` D2, D3, D5, D8): cleared the joint CMO+CLO hosted sentence with `"by application"` gated-intake wording (forbidding bare `\bbeta\b` in `NOT_YET_RE`); approved regulated-first short-circuit as a material GDPR Art. 5(1)(c) & Art. 25 improvement provided Art. 13 `#apply-privacy` stays visible in JS-collapsed mode and `beta_updates_opt_in` remains unchecked; mandated exclusion of legacy `homepage-waitlist` subscriber move per `#14091` Condition 5; required fixing stale `Jikigai SAS` → `Jikigai SARL` in `design-partner-application.pen` and adding an in-cell PA-41 update in `article-30-register.md` (zero edits to `docs/legal/*.md`, zero `TC_VERSION` bump).

### Product/UX Gate

**Tier:** blocking (mechanical UI-surface override fired for `plugins/soleur/docs/{index,pages/pricing}.njk`)
**Decision:** reviewed (CPO conditional sign-off granted; 5 binding conditions encoded; headless pipeline auto-proceeds with wireframes ready for operator review prior to PR 2 build)
**Agents invoked:** `soleur:product:spec-flow-analyzer`, `soleur:product:cpo`, `soleur:product:design:ux-design-lead`
**Skipped specialists:** none
**Pencil available:** yes (updated `.pen` files on disk at `knowledge-base/product/design/icp-realignment/{homepage-hero-ai-engineering-department,design-partner-application}.pen`; 6 PNG verification previews rendered directly from updated `.pen` JSON via `/usr/bin/chromium` + committed `.woff2` fonts because `PEN_CLI_KEY` is absent in Doppler `soleur/dev` and Pencil MCP is unavailable)

#### Findings
- **CPO:** Affirmed `single-user incident` threshold; granted plan-time sign-off subject to 5 conditions (regulated-first JS-on/JS-off parity & Plausible hygiene; mobile skip link at top of `#apply` not `.page-hero`; zero-downtime honeypot split deploy; operator `.pen` approval + CMO/CLO hosted sentence + 14 blog repoints; post-merge live probe) plus `designer-alignment-pack.md` Section 2 addendum (completed).
- **UX Design Lead:** Specified exact DOM/CSS/ARIA/contrast and `.pen` frame geometry for Items 1–3, including `"Before you start"` unnumbered inset gate, `#apply-eligible-fields` collapse/disable, shared contact block, `#b5b0a6` notice contrast upgrade, and `.apply-mobile-skip` inline critical CSS.
- **Spec Flow Analyzer:** Identified and closed 12 edge-case gaps including `#how-it-works` & `#beta-updates` `scroll-margin-top`, `tabindex="-1"` focus targets, `fieldset.disabled = true` (preventing native HTML5 validation crashes on hidden required inputs), `syncTriggerOther()` ordering after `Yes → No` re-enable, bfcache `pageshow` restoration, `id="apply-url-trap"` heuristic collision, and `apply-error.njk` email-format cause bullet.

## Test Scenarios

### Acceptance Tests (RED phase targets)
- **T1 (`unit` — `apps/web-platform/test/api-apply-route.test.ts`):** Given `POST /api/apply` with valid Origin and body `{ regulated_data: "yes" }` only (zero other fields), when handled by `POST`, then response is `303 https://soleur.ai/apply/not-a-fit/`, zero Supabase insert, zero Buttondown call, zero ops notice, zero Sentry/pino logs.
- **T2 (`unit` — `apps/web-platform/test/api-apply-route.test.ts`):** Given `POST /api/apply` with `{ regulated_data: "yes", beta_updates_opt_in: "yes", email: "Reg@Health.Example" }` (other 11 fields omitted), when handled by `POST`, then response is `303 /apply/not-a-fit/`, `subscribeToWaitlist("reg@health.example", undefined, { tag: "regulated-waitlist", omitIp: true })` is called once, and zero Supabase insert occurs.
- **T3 (`unit` — `apps/web-platform/test/api-apply-route.test.ts`):** Given `POST /api/apply` with `{ regulated_data: "yes", beta_updates_opt_in: "yes", email: "" }` (or `"not-an-email"`), when handled by `POST`, then response is `303 /apply/error/` and `warnSilentFallback` is called with `(null, { feature: "beta-apply", op: "validate", extra: { reason: "required" | "invalid_email", field: "email" } })` with zero PII.
- **T4 (`unit` — `apps/web-platform/test/api-apply-route.test.ts`):** Given `POST /api/apply` with `regulated_data: "yes"` AND filled active honeypot (`sol_b7k2: "spam"`), when handled by `POST`, then response is `303 /apply/received/`, zero Buttondown call, and `op: "honeypot"` warning fires (honeypot precedes regulated branch).
- **T5 (`unit` — `apps/web-platform/test/api-apply-route.test.ts`, PR 2):** Given `POST /api/apply` with valid eligible fields plus stale-tab `url: "https://autofilled.example"` (and `sol_b7k2: ""`), when handled by `POST`, then response is `303 /apply/received/`, Supabase insert runs once, zero honeypot warning and zero `unknown_field` rejection occur.
- **T6 (`unit` — `plugins/soleur/test/apply-form-contract.test.ts`, PR 2):** Given the built `_site/`, when inspecting every `<form>` across all built HTML pages, then zero controls carry `name="url"`, `contract.honeypotField === "sol_b7k2"`, `#apply-regulated` precedes `#apply-product-name` in `pricing/index.html`, and `#beta-updates` exists on `index.html`.
- **T7 (`unit` — `plugins/soleur/test/seo-aeo-drift-guard.test.ts`, PR 2):** Given the built `_site/`, when running `#9579 Guard 1` and ablation checks, then all 4 Item 5 files contain zero `"coming soon"`, `llms.txt` `Pricing` and `Getting Started` match `/hand-picked beta/i` and `/by application/i`, `unpinnedAlternatives(NOT_YET_RE, probes)` is `[]`, `"Hosted beta plans start at $49 per month."` is flagged, and visible vs JSON-LD FAQ twins match on `getting-started/index.html` and `compare/soleur-vs-cursor/index.html`.
- **T8 (`integration` — Eleventy + Playwright gates, PR 2):** Given the built `_site/`, when running `validate-csp.sh`, `validate-seo.sh`, `check-critical-css-coverage.mjs`, and `screenshot-gate.mjs`, then all exit `0`: `check-critical-css-coverage.mjs` confirms both `.apply-mobile-skip` and `.apply-mobile-skip-link` exist in `base.njk` inline `<style>` under the 9 KB gzip warn cap, and `screenshot-gate.mjs` confirms zero inline-CSS FOUC regressions at `1440px` across all routes, zero horizontal overflow at `320px` on all routes, and zero overflow/privacy-line regressions on `/` at `390px` (while `R3` verifies `.apply-mobile-skip` visibility at `390px` vs hidden at `1440px` on `/pricing/`).

### Regression & Edge-Case Tests
- **R1 (`unit` — `api-apply-route.test.ts`):** Given `regulated_data: "yes"` + `unexpected_extra_field: "x"` OR NUL byte `\u0000`, when posted, then structural security pre-checks reject to `303 /apply/error/` (`op="validate"`) before the regulated short-circuit runs.
- **R2 (`unit` — `plugins/soleur/test/segment-b-positioning-guard.test.ts`):** Given all built pages + 14 repointed pre-cutoff blog posts, when running Guard 1, then zero violations occur and `grep -rn '/pricing/#waitlist' plugins/soleur/docs/blog/` returns 0 lines.
- **R3 (`e2e` — `pyramid-justified: exercises real browser native HTML5 constraint validation, fieldset.disabled serialization, bfcache pageshow, scroll-margin-top under fixed 56px header, and media-query visibility`):**
  - On `/pricing/` at `390×844`: verify `.apply-mobile-skip-link` is visible after navigating to `/pricing/#apply`, clicking scrolls `#apply-form-card` below the 56px header, and clicking `regulated_data="yes"` collapses & disables Steps 1–3, shows `#apply-not-a-fit-notice`, updates submit text on `beta_updates_opt_in` toggle, blocks email-without-opt-in submit, and restores Steps 1–3 + `trigger_other` conditional `required` when toggled back to `No`.
  - On `/` at `1440×900` and `390×844`: verify post-`"How it works"` `"Apply as a Beta Tester"` button links to `/pricing/#apply` and `/#beta-updates` scrolls cleanly below the 56px header.

### Integration Verification (for `soleur:qa`)
- **API verify (after PR 1 & PR 2 deploys):** `curl -s --max-time 5 -o /dev/null -w '%{http_code}\n' https://app.soleur.ai/api/apply` expects `405`.
- **Browser (staging/preview or live after PR 2):** Open `https://soleur.ai/` (desktop + 390px mobile), `https://soleur.ai/pricing/#apply` (390px mobile), toggle `regulated_data` `Yes → No → Yes`, verify zero console/CSP errors, and verify a repointed blog post CTA lands on `https://soleur.ai/#beta-updates`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Never merge PR 2 (`soleur.ai` cutover) before PR 1 (`app.soleur.ai` additive-first server contract) finishes deploying via `.github/workflows/web-platform-release.yml` — doing so causes a 10–20 minute window where real `/pricing/` submissions bounce to `/apply/error/` (`unknown_field`) and page `sentry_alert.beta_apply_failure`.
- Any edit to `plugins/soleur/docs/_includes/base.njk`'s inline `<script>` requires recomputing its exact SHA-256 hash in `base.njk:35` and passing `validate-csp.sh` + `seo-aeo-drift-guard.test.ts` inline-script parse check.
- Never add bare `\bbeta\b` or `\bapply\b` to `NOT_YET_RE` in `seo-aeo-drift-guard.test.ts` — that would allow priced beta tiers past `#9579` Guard 1.
- Never auto-migrate legacy `homepage-waitlist` Buttondown subscribers — prohibited by CLO Condition 5 on `#14091`.

## References

- Related issues: `#14090`, `#13980`, `#14091`, `#9107`, `#9579`
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md`
- Decision challenges & C-suite rulings: `knowledge-base/project/specs/feat-one-shot-14090-wave-2b-followups/decision-challenges.md`
- Updated wireframes & previews: `knowledge-base/product/design/icp-realignment/{homepage-hero-ai-engineering-department,design-partner-application}.pen`, `knowledge-base/product/design/icp-realignment/screenshots/{01,02,03,04,07,17}-*.png`
- Brand guide: `knowledge-base/marketing/brand-guide.md`
- Designer alignment pack: `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md`
