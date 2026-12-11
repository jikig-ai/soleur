---
title: "feat: Segment B realignment, Waves 1-2 (knowledge base and soleur.ai)"
date: 2026-12-11
slug: feat-segment-b-wave-1-2-kb-and-site-realignment
branch: feat-segment-b-icp-mvp-realignment
issue: 13980
---

# feat: Segment B realignment, Waves 1-2 (knowledge base and soleur.ai)

## Overview

Plan the first two waves of the Segment B realignment tracked in #13980.

- **Wave 1:** rewrite the canonical knowledge-base documents so they describe the new beachhead: an AI Engineering Department, led by a persistent AI CTO, for non-technical founders with an existing SaaS. The old Company-as-a-Service positioning is kept only as the long-term vision.
- **Wave 2:** rewrite the public soleur.ai pages to match the approved wireframes. The homepage gets the new hero and a How it works section. /pricing becomes the Beta Tester application page. The AI CTO page becomes the main pillar page.

Waves 2b, 3 and 4 (partner mode in the app, legal and runtime gates, the Figma V1 cutover) are out of scope.

## Research Insights

**Premise Validation (Phase 0.6).**
- #13980 is open (milestone "Phase 4: Validate + Scale").
- The collision pre-check found no other open PR naming #13980. Its three "foreign" hits are `test-all.sh` runs in unrelated worktrees, not duplicates.
- The spec still said the /pricing CTA was "Request Readiness Assessment", and its Non-Goals still deferred all app UI work to Wave 4 and allowed Slack/email approvals. Those lines contradicted the brainstorm's Reconciliation section, so they were corrected in `spec.md` before this plan was written.
- Every file path cited below was confirmed on disk by repo research.

**Property List (Phase 0.6b).**
- P1. A visitor to soleur.ai reads the Segment B offer (AI Engineering Department, led by an AI CTO, with approvals, spending limits, human review during beta, and ownership retained) and sees no public price.
- P2. A founder can apply as a Beta Tester. The team receives their eligibility answers. An applicant with regulated data sees "not a fit yet".
- P3. Agents and crons that read the canonical KB docs produce Segment B framing, not Company-as-a-Service framing.
- P4. The automated content pipeline stops producing new old-positioning content.
- P5. Machine-readable surfaces state the new positioning and publish no priced Offer: `llms.txt`, JSON-LD, meta description, `site.json`, README and manifests.
- P6. The site's copy guards pin the new positioning, so it cannot silently regress.
- P7. The designer (Amélie) receives the answers she asked for: Q4, Q7, Q9, Q10, Q11 and Q16.
- P8. Sales has Segment B collateral: a qualification scorecard and the new battlecards.

**Cut List (Phase 0.6b).**
- Rewriting the 85 historical marketing audit files and 34 distribution files. Cut: no reader treats them as current truth; they are dated records. P3 is bought by the canonical docs plus the content-pipeline inputs.
- ADR edits for "BYOK". Cut: in ADRs, BYOK names the technical key and encryption model, not the commercial tier. The billing change belongs to Wave 3.
- A new pause switch for the content crons. Cut: the generator selects topics from `seo-refresh-queue.md` and falls back to a hard-coded topic. Changing those two inputs buys P4 without a new mechanism (confirmed by the CTO ruling below, item 3).
- A Security page. Cut from Wave 2: the wireframe nav links to one, but no page exists. Point the nav item at the existing legal and security sections, or drop it, rather than authoring a new page (see Phase 2).
- App price copy (`apps/web-platform/components/concurrency/upgrade-copy.ts`, billing section). Cut: in-app plans are live Stripe prices for existing accounts and move with the billing work in Wave 3. The new /pricing page keeps a line for existing customers instead.

**Key file paths (repo research).**
- Canonical KB:
  - `knowledge-base/overview/vision.md`
  - `knowledge-base/marketing/brand-guide.md`: its `##` headings are a contract read by downstream tools, so keep Identity, Voice, Visual Direction and Channel Notes, and keep the Blog channel-note structure pinned by `plugins/soleur/test/blog-audience-contract.test.ts`.
  - `knowledge-base/marketing/marketing-strategy.md`
  - `knowledge-base/marketing/content-strategy.md`
  - `knowledge-base/product/pricing-strategy.md`
  - `knowledge-base/product/business-validation.md`
  - `knowledge-base/product/roadmap.md`: the Current State rows must keep the `| Phase N` prefix and the `N open, N closed` text, because `roadmap-reconcile.sh` parses them.
  - `knowledge-base/finance/cost-model.md`
  - `knowledge-base/product/competitive-intelligence.md`
  - `knowledge-base/sales/battlecards/*.md`
- Consumers of the canonical docs:
  - `brand-guide.md` is read by 18 agents and about 19 skills.
  - `pricing-strategy.md` and the battlecards are read and written by `apps/web-platform/server/inngest/functions/cron-competitive-analysis.ts`.
  - `roadmap.md` is read by `cron-roadmap-review.ts` and `cron-growth-audit.ts`.
- Content pipeline:
  - `cron-content-generator.ts` (STEP 1 reads `knowledge-base/marketing/seo-refresh-queue.md`; STEP 1b falls back to the hard-coded "Company-as-a-Service content for solo founders building with AI").
  - `cron-content-publisher.ts` with `scripts/content-publisher.sh` (publishes `status: scheduled` files whose `publish_date` is today).
  - `cron-campaign-calendar.ts` (rewrites `campaign-calendar.md`).
  - Two distribution files are currently `status: scheduled`: `2026-12-07-company-notes-disappear-when-you-rephrase.md` and `2026-12-08-kb-semantic-stage3-hosted-ga.md`.
- Site (`plugins/soleur/docs`):
  - The hero markup is inline in `index.njk`; numbers come from `_data/stats.js`.
  - `_data/site.json` holds `tagline` ("Stop Hiring. Start Delegating."), `description` ("One platform. 8 departments…"), `author.bio`, `nav`, `primaryCta` ("Join the waitlist" → `/pricing/#waitlist`), `footerColumns` and `footerLegal`.
  - `_includes/base.njk` holds the layout and a single JSON-LD `@graph`. Its SoftwareApplication `offers` include "Solo (Hosted version, coming soon)" at price `"49"`, the only priced Offer on the site.
  - `_includes/page-freshness.njk` hard-codes "Soleur is the Company-as-a-Service platform".
  - Pages: `pages/pricing.njk` (tier cards $49/$149/$499 plus Enterprise, a $95,000/mo comparison, FAQ and FAQPage JSON-LD, and a Buttondown waitlist form tagged `pricing-waitlist`), `pages/ai-cto.njk`, `pages/company-as-a-service.njk`, `pages/vision.njk`, `pages/agents.njk`, `pages/skills.njk`, `pages/getting-started.njk`, `pages/about.njk`, `pages/blog.njk`, and `llms.txt.njk`.
  - There is no Security page and no "How it works" anchor.
  - The Eleventy config is `eleventy.config.js` at the repo root. Build with `npm run docs:build` from the repo root.
- Gates and tests that pin copy:
  - `plugins/soleur/test/seo-aeo-drift-guard.test.ts` (about 3,300 lines). It pins: "solo founder" and "department" in the homepage meta; Company-as-a-Service in every FAQ summary (via `page-freshness.njk`); the glossary term; FAQ visible/JSON-LD parity, including "billed by Anthropic to you" and "Anthropic API key"; exactly one hosted Offer with "coming soon"/"waitlist"/"email support"; `llms.txt` Pricing and Getting Started lines "coming soon"; at least 3 pricing cards with a "Coming Soon" badge and a `#waitlist` CTA; the PILLAR_CLUSTER nav URLs; the homepage waitlist privacy id; and a negative pin on "One Command Center, 8 Departments".
  - `plugins/soleur/test/marketing-content-drift.test.ts`: the CaaS pillar H1, and the /pricing footnote with at least 2 external links and a date.
  - `plugins/soleur/test/fanout-demo-drift.test.ts`: the homepage `#departments` fan-out demo strings.
  - `plugins/soleur/test/blog-audience-contract.test.ts`: brand-guide structure.
  - `plugins/soleur/docs/scripts/screenshot-gate.mjs` with `screenshot-gate-routes.json`: asserts `#homepage-waitlist-*`, `.hero-waitlist-form-card`, `.landing-hero-plan`, `.honeypot-trap` and `.landing-cta h2` on /pricing/.
  - `check-critical-css-coverage.mjs`: above-the-fold selectors must be inlined in `base.njk` (`cq-eleventy-critical-css-screenshot-gate`).
  - App tests pin prices: `apps/web-platform/test/upgrade-copy.test.ts` and `billing-section.test.tsx` (out of scope; see Cut List).
- Redirects: /pricing keeps its URL. `apps/web-platform/infra/seo-rulesets.tf` points `/pages/pricing.html` at `/pricing/`. The app's at-capacity banner links to `/pricing`.
- Machine surfaces: `README.md` (the line under the title: "The Company-as-a-Service platform…"), `.claude-plugin/marketplace.json` and `plugins/soleur/.claude-plugin/plugin.json` ("A full AI organization across engineering, finance, …").

**Institutional learnings applied.**
- `knowledge-base/project/learnings/workflow-patterns/2026-12-11-segment-b-pivot-cross-workspace-contradictions-and-playwright-auth.md`: Notion, the designer's workspace and the repo each carried stale premises, so audit all three. Repo facts to state: the license is BSL 1.1 (not Apache-2.0).
- `2026-02-21-marketing-audit-brand-violation-cascade.md`: run a repo-wide grep of banned terms first; every banned term gets a written exception (e.g., "Company-as-a-Service" stays legitimate on the vision pages).
- `2026-10-20-docs-edits-regressed-a-guarded-prose-gate.md`: always run `seo-aeo-drift-guard.test.ts` on copy changes; the plan lists its pins explicitly.
- `2026-06-08-subject-anchored-content-drift-guards-and-plan-count-delta-verification.md`: anchor new bans to the subject (Soleur), not bare phrases.
- `2026-04-18-faq-html-jsonld-parity.md` and `2026-04-19-jsonld-dump-filter-not-enough-needs-jsonLdSafe.md`: edit the visible FAQ and its JSON-LD together, and use `jsonLdSafe`.
- `2026-06-01-jsonld-escaping-fixture-symlinks-real-blog-post-njk.md`: a new `site.json` key needs the fixture stub updated.
- `best-practices/2026-04-27-hand-extracted-critical-css-misses-globally-rendered-selectors.md`: nav and CTA changes driven by `site.json` need the critical CSS updated.
- `2026-03-26-seo-meta-description-frontmatter-coherence.md`: update `title` and `description` with every H1 change, and measure length with `wc -c`.
- `2026-03-25-waitlist-form-reuse-newsletter-pattern.md`: reuse the existing form classes and handler.
- `2026-03-18-buttondown-gdpr-transfer-mechanism-sccs-only.md`: Buttondown relies on SCCs; state that accurately in any privacy text.
- `best-practices/2026-10-28-parked-distribution-hold-for-future-dated-posts.md`: hold scheduled distribution files with the parked status, not draft.
- `2026-02-12-brand-guide-contract-and-inline-validation.md`: brand-guide `##` headings are a contract.
- `2026-03-23-strategy-review-cadence-system.md`: canonical docs carry `last_reviewed` and `depends_on` frontmatter, so update them.
- `integration-issues/2026-04-22-copywriter-citation-fabrication-needs-webfetch-gate.md`: WebFetch every cited URL in new copy.

**Community overlap (Phase 1.5b).** Five community skills overlap; built-in agents already cover the same ground: `soleur:sales:deal-architect`, `soleur:marketing:copywriter`, `soleur:marketing:conversion-optimizer`, `soleur:marketing:brand-architect` and the `soleur:seo-aeo` skill. Nothing is installed. Side finding: the discovery agent reports that claudepluginhub.com now returns an `items` array instead of `plugins`. Tracked as a follow-up (see Deferrals).

**CLAUDE.md conventions.** Never run `git add -A`. Read before editing. Docs validators must stay inside `plugins/soleur/docs/**` so CI path filters run them.

## Technical Rulings (CTO agent, 2026-12-11)

These four rulings are binding inputs to the rest of this plan.

1. **Where the application form sends its data.**
   - The static /pricing page posts a plain HTML form to a new web-platform route, `app.soleur.ai/api/apply`.
   - The route reuses the waitlist route's protections: a honeypot, a rate limit keyed only on `cf-connecting-ip`, and generic error replies. It checks every answer against an allow-list and caps the length of every text field.
   - It writes one row to a new `beta_applications` table. Row-level security denies every reader; only the server's service role can insert.
   - It then redirects the browser to the matching soleur.ai page: received, or not a fit yet.
   - Buttondown receives only an email address and a tag, and only when the applicant ticks an opt-in box.
   - The route gets its own origin allow-list for `https://soleur.ai`. Do not add soleur.ai to `PRODUCTION_ORIGINS` in `lib/auth/validate-origin.ts`.
   - The docs CSP `form-action` in `_includes/base.njk` must allow `https://app.soleur.ai`.
   - The team reviews applications in Supabase Studio. The route may also send a notice that carries no personal data. No admin screen is built.
   - Never stored: IP address, user agent or referrer, exact revenue (bands only), team size other than as a band, GitHub usernames, phone number, postal address, or which regulated category applies.
   - The "something else" free text is untrusted input. Never render it as HTML, and fence it as data before any agent reads it.
   - Retention is decided by the CLO. The privacy-policy section and the Article 30 record ship in the same PR that makes the form live.
2. **Where "not a fit yet" is decided.**
   - The browser shows the screen at once; the server re-checks every submission and makes the final call.
   - If a not-a-fit applicant opts in, only their email and the tag `regulated-waitlist` go to Buttondown's double opt-in.
   - Otherwise nothing is stored, nothing is sent, and no log line or Sentry event carries the email.
3. **Content generator.**
   - No pause switch.
   - Move every old-positioning row out of `knowledge-base/marketing/seo-refresh-queue.md` into a deferred file that the generator does not read. A "deferred" label in place is not enough, because selection ignores labels.
   - Add Segment B rows with no `generated_date`.
   - Replace the STEP 1b fallback string in `cron-content-generator.ts`.
   - **Deadline:** the queue move must be on main before **2026-12-15 10:00 UTC**, the generator's next run. If Wave 1 cannot merge by then, the queue move ships on its own in a small PR first.
   - Backstop: a Wave 2 drift guard also scans newly added blog files.
4. **Split into separate PRs.**
   - **Wave 1** stays on PR #13979: the knowledge-base rewrite, the queue move and the fallback string.
   - **Wave 2a** goes on a new branch after Wave 1: the `/api/apply` route, the migration, the privacy-policy text and the Article 30 record. It must be merged and confirmed live in production first.
   - **Wave 2b** comes next: the site rewrite, the form wiring, the drift guards and the screenshot gate.
   - The docs site and the app deploy separately, so a combined PR could put a form live that posts to a route that does not exist yet.
   - Record the storage decision as an ADR when Wave 2a starts, via `soleur:architecture`.
