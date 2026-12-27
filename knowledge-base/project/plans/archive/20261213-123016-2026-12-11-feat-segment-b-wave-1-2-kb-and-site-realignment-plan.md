---
title: "feat: Segment B realignment, Waves 0-2 (knowledge base and soleur.ai)"
date: 2026-12-11
slug: feat-segment-b-wave-1-2-kb-and-site-realignment
branch: feat-segment-b-icp-mvp-realignment
issue: 13980
closes: none
type: feature
domain: cross-domain
lane: cross-domain
priority: P0
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: Segment B realignment, Waves 1-2 (knowledge base and soleur.ai)

## Overview

Plan the first two waves of the Segment B realignment tracked in #13980.

- **Wave 1:** rewrite the canonical knowledge-base documents so they describe the new beachhead: an AI Engineering Department, led by a persistent AI CTO, for non-technical founders with an existing SaaS. The old Company-as-a-Service positioning is kept only as the long-term vision.
- **Wave 2:** rewrite the public soleur.ai pages to match the approved wireframes. The homepage gets the new hero and a How it works section. /pricing becomes the Beta Tester application page. The AI CTO page becomes the main pillar page.

Out of scope: the spec's partner mode in the app (FR2b), Wave 3 (legal and runtime gates) and Wave 4 (the Figma V1 cutover).

**Naming.** In this plan, "Wave 2a" and "Wave 2b" are the two PRs of the site wave (spec FR2), per CTO Ruling 4: 2a is the intake route, 2b is the site rewrite. They are not the spec's FR2b (partner mode in the app), which the issue body also calls "Wave 2b". "Wave 0" is the content-queue hold (Ruling 5).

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
- P7. The external UX designer receives the answers requested: Q4, Q7, Q9, Q10, Q11 and Q16.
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

**Community overlap (Phase 1.5b).** Five community skills overlap; built-in agents already cover the same ground: `soleur:sales:deal-architect`, `soleur:marketing:copywriter`, `soleur:marketing:conversion-optimizer`, `soleur:marketing:brand-architect` and the `soleur:seo-aeo` skill. Nothing is installed. Side finding: the discovery agent reports that claudepluginhub.com now returns an `items` array instead of `plugins`. Already tracked as #13242.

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

**Ruling 5 (CTO agent, 2026-12-11, generator window).** Wave 1 cannot merge by Tue 2026-12-15 (about 15 canonical rewrites plus CPO sign-off, with a weekend in between), so the queue move ships first as **Wave 0**, its own small PR. The generator's STEP 2 (`content-writer`) and the growth strategist both read `brand-guide.md`, which stays Company-as-a-Service until Wave 1 merges. Any topic picked before then would be written in the old voice and posted to social channels the same day (STEP 3 writes `status: scheduled`). So:

- **Wave 0:** move every old-positioning row out of the queue; add no selectable rows; change STEP 1b to file the usual `[Scheduled] Content Generator - {{RUN_DATE}}` issue (label `scheduled-content-generator`) and stop, without calling `/soleur:growth plan`.
- **Wave 1:** add the Segment B rows and restore the growth-plan call in STEP 1b with a Segment B fallback string.
- Empty-queue runs are healthy (commit step returns `no-changes`, class B). One known side effect: `cron-artifact-age.sh` allows this cron 13 days, so if Wave 1 has not merged by about 2026-12-24, one "[CI] Cron artifact staleness detected" issue opens; it closes itself when articles resume. The Wave 0 PR body says so.
- No test pins the STEP 1b string. `apps/web-platform/test/server/inngest/cron-content-generator.test.ts` pins `seo-refresh-queue`, `content-writer`, `social-distribute`, `validate-blog-links`, `PERSISTENCE: Do NOT run git add`, `scheduled-content-generator`, `MILESTONE RULE:` and `@11ty/eleventy`; all must survive.

**Ruling 6 (sequencing, 2026-12-11, from the CPO review; compatible with Rulings 4 and 5).** The CPO found a high-risk window: once Wave 1 merges, agents write Segment B copy that sends people to a /pricing page still showing $49/$149/$499, while the JSON-LD and footer still say Company-as-a-Service. The brainstorm also promised the prices would come down within days. So:

- A **price takedown PR** ships now, in parallel with Wave 1: copy only, no new form, no new route. It removes the tier cards, the priced JSON-LD Offer, the $49 FAQ answers and the `llms.txt` price line, and updates the drift guards that pin them. The existing waitlist form stays as the call to action. This respects Ruling 4, which only forbids a form that posts to a route not yet live.
- **The generator stays stopped until Wave 2b.** The Segment B queue rows and the restored STEP 1b growth-plan call move from Wave 1 to Wave 2b. Ruling 5's side effect follows: one "[CI] Cron artifact staleness detected" issue around 2026-12-24 if 2b is not live by then, closed automatically when articles resume.
- **Wave 2a may be built in parallel with Wave 1.** It shares no files with Wave 1. The only ordering rule left is that 2a is live in production before 2b merges.
- Outreach templates written in Wave 1 carry "do not send before Wave 2b is live".
- **Merge-order gate:** the price takedown is merged and live on soleur.ai before Wave 1 merges (a Wave 1 acceptance criterion checks the live page).
- **Competitive-analysis rows:** until Wave 2b merges, `cron-competitive-analysis.ts` writes new queue rows to the deferred file only, so the generator cannot restart before 2b (CTO plan-review gap); Wave 2b lifts the rule.

## Files to Edit / Create

Five PRs. Wave 0 and the price takedown ship first; Wave 1 and Wave 2a can run in parallel; Wave 2b merges last, after 2a is confirmed live.

### Wave 0 — content-queue hold (new branch `feat-segment-b-wave-0-content-queue`; deployed and live before 2026-12-15 10:00 UTC)

Edit:

- `knowledge-base/marketing/seo-refresh-queue.md`: move every topic row without a `generated_date` into the deferred file, from every section, including the three `## Stale Comparison Pages Flagged for Regeneration` tables and `## Auto-Discovered Topics`, not only Priority 1 and 2. Leave the headings, the `## Priority 3: Monitoring` and `## Refresh Schedule` sections and the frontmatter in place. Add a dated review note naming the deferred file and #13980.
- Other queue consumers, checked: `cron-growth-execution.ts` (`0 10 1,15 * *`) also runs at 2026-12-15 10:00 and edits `plugins/soleur/docs/`, but only for Priority 1 stale pages; every Priority 1 row is `[DONE]`, so it takes its existing "No stale pages found" exit. `cron-competitive-analysis.ts` (`0 9 1 * *`, next run 2027-01-01) writes the queue, `pricing-strategy.md`, `content-strategy.md` and the battlecards; it is handled in Wave 1.
- `apps/web-platform/server/inngest/functions/cron-content-generator.ts`: STEP 1b becomes "create issue `[Scheduled] Content Generator - {{RUN_DATE}}` with label `scheduled-content-generator` and stop". Keep the eight pinned strings listed in Ruling 5.
- `apps/web-platform/test/server/inngest/cron-content-generator.test.ts`: add one assertion that the prompt no longer contains `Company-as-a-Service content for solo founders` and that STEP 1b names the stop path (written first, failing).

Create:

- `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md`: the moved rows verbatim, with a header saying they are deferred until the Phase 2+ vision content resumes. The name deliberately avoids the `seo-refresh-queue` substring; before merge, `git grep -n 'marketing/archive' apps/web-platform/server plugins/soleur/skills plugins/soleur/agents` must show no consumer that reads this folder.

### Price takedown (new branch `feat-segment-b-price-takedown`; merged and live on soleur.ai before Wave 1 merges)

Edit (copy only; no layout change beyond removing the tier cards):

- `plugins/soleur/docs/pages/pricing.njk`: remove the $49/$149/$499 and Enterprise cards, the $95,000/mo comparison and its footnote, FAQ answers about BYOK billing, and the "early access and founder pricing" promise; say hosted plans are being reworked for the beta; keep "Pricing" in the title; add the `#existing-customers` line near the top (the app's at-capacity banner points here). Keep the waitlist form (`#waitlist`), with new signups tagged `beta-updates` instead of `pricing-waitlist`. Edit the visible FAQ and its JSON-LD together.
- `plugins/soleur/docs/pages/pricing.njk` frontmatter: `title`, `description` (it renders into the meta tag), and `ogImage: pricing-og.png` with `ogImageAlt` ("Every department. One price.", and the image shows a price): drop the image reference or point it at the default social image; a grep cannot see text inside an image.
- `plugins/soleur/docs/pages/getting-started.njk`: remove "founder pricing starts at $49/month" from the FAQ answer and its JSON-LD twin.
- `plugins/soleur/docs/_includes/base.njk`: remove the priced Offer from the SoftwareApplication JSON-LD.
- `plugins/soleur/docs/llms.txt.njk`: remove the price from the Pricing line.
- `plugins/soleur/test/seo-aeo-drift-guard.test.ts` (the "exactly one hosted Offer", "≥3 pricing cards with Coming Soon" and `llms.txt` Pricing pins become "no priced Offer" and "no price on /pricing/"), `marketing-content-drift.test.ts` (the /pricing footnote pin), `plugins/soleur/docs/scripts/screenshot-gate-routes.json` (`.landing-hero-plan` on /pricing/).

### Wave 1 — canonical knowledge base (PR #13979, this branch)

Edit (rewrite to Segment B primary, Company-as-a-Service as the Phase 2+ vision, core team of 4 plus advisors, BSL 1.1):

- `knowledge-base/overview/vision.md`
- `knowledge-base/marketing/brand-guide.md` (keep every `##` heading and the Blog channel-note structure pinned by `plugins/soleur/test/blog-audience-contract.test.ts`; add the banned-claims list and the claim-plus-control rule; apply the copywriter's list: positioning reason, hero tone, scoping words allowed, no agent counts on the homepage, retire "Stop hiring. Start delegating.", reverse the beachhead table, plugin and "agentic software factory" exceptions)
- `knowledge-base/marketing/marketing-strategy.md`
- `knowledge-base/marketing/content-strategy.md` (source of the new queue rows, written in the customer's search words: "technical cofounder", "fractional CTO alternative", "maintain my Lovable app")
- `knowledge-base/marketing/recruitment-messaging-templates.md` (drop the "non-engineering 70%" pitch)
- `knowledge-base/product/pricing-strategy.md` (no public prices; principles only: founder-set hard cap, no automatic overage, third parties billed to the founder or passed through at cost; terms per partner)
- `knowledge-base/product/business-validation.md` (Segment B is an unvalidated hypothesis; the test is 3 design partners passing the acceptance test; the June Company-as-a-Service verdict becomes history)
- `knowledge-base/product/roadmap.md` (keep the `| Phase N` row prefix and `N open, N closed` text; record the soft freeze, "Linear plans, GitHub executes", and the parked marquee track). `cron-growth-audit.ts` also writes this file (its Step 5.6), so rebase on `origin/main` immediately before merge and re-run `roadmap-reconcile.sh`.
- `knowledge-base/finance/cost-model.md` (mark the BYOK per-user model void; COGS now includes inference, sandbox compute and human time)
- `knowledge-base/product/competitive-intelligence.md`
- `knowledge-base/sales/battlecards/tier-0-cursor.md` (rewrite for Segment B)
- `knowledge-base/sales/battlecards/tier-0-anthropic-cowork.md`, `tier-3-nanocorp.md`, `tier-3-notion-ai.md`, `tier-3-paperclip.md`, `tier-3-polsia.md`, `tier-3-tanka.md` (header note: Phase 2+ vision competitor; not used for Segment B deals)
- `knowledge-base/marketing/distribution-content/2026-12-07-company-notes-disappear-when-you-rephrase.md`, `2026-12-08-kb-semantic-stage3-hosted-ga.md` (`status: parked`; dates already passed)
- `knowledge-base/marketing/campaign-calendar.md` (regenerated view reflects the parked files and the pause)
- `apps/web-platform/server/inngest/functions/cron-competitive-analysis.ts` and its test (prompt, before its 2027-01-01 09:00 UTC run; if Wave 1 has not merged by 2026-12-30, this edit ships alone, as Wave 0 did): until Wave 2b merges, every queue row it adds goes to the deferred file, so the generator does not restart early (Ruling 6); `pricing-strategy.md` edits never add a public price; battlecards follow the Segment B tiers. Keep every string its test pins.

Create:

- `knowledge-base/sales/segment-b-qualification-scorecard.md` (eligibility filter as amended at wireframe review; Skouer and Network Sealant tagged as non-ICP learning exceptions in pilot metrics)
- `knowledge-base/sales/segment-b-outreach-templates.md` (investor and incubator introductions; header: do not send before Wave 2b is live)
- `knowledge-base/sales/battlecards/tier-0-dev-agencies-freelancers.md`, `tier-0-fractional-cto.md`, `tier-0-diy-ai-builders.md` (Lovable, Bolt, Cursor DIY), `tier-0-devin-cofounder.md`. Before creating them, read how `cron-competitive-analysis.ts` enumerates and rewrites battlecards, so the new files follow its naming and frontmatter and are not overwritten or orphaned.
- `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md` (answers Q4, Q7, Q9, Q10, Q11, Q16 for the designer; Q10 follows the CTO ruling: notifications deep-link, approvals only in the web app)

Archive (`git mv` via `soleur:archive-kb` conventions, after grepping each file's inbound references and updating them):

- `knowledge-base/product/research/` (18 files: synthetic personas and interview-guide findings)
- `knowledge-base/finance/memos/2026-04-19-conversation-slot-economics-cfo-reconsult.md`
- `knowledge-base/product/validation/2026-07-07-agent-operated-crm-validation.md`

Outside the repo (agent-executed with the Notion and GitHub tools; each write is shown to the operator as a diff before it is applied, because these are shared team pages):

- Notion: `MVP — Segment B`, `Production Readiness Checklist`, `Capabilities` statuses, and the ICP page (drop the B2B requirement; a developer on the team is no longer a disqualifier).
- Notion, designer workspace: post the alignment pack.
- GitHub milestone "Phase 4: Validate + Scale": rewrite the description and exit criteria to match `roadmap.md` (the current text still tests "$49/month" willingness to pay).

Other crons that touch these files, with their disposition: `cron-growth-execution.ts` (Priority 1 rows are all `[DONE]`, so it exits with "No stale pages found"); `cron-seo-aeo-audit` (Mondays 11:00, auto-merging SEO PRs under `plugins/soleur/docs/`): left running, because its edits are keyword and schema fixes on pages that stay consistently old-positioning until 2b; any collision with Wave 2b's `base.njk` or `site.json` edits is resolved at 2b's rebase, and Guard 1 then covers its later PRs. `campaign-calendar`, `feature-tweet` and `social-distribute` read the brand guide but publish nothing on their own while the generator is stopped.

### Wave 2a — application intake route (new branch; may run in parallel with Wave 1; merged and live in production before Wave 2b)

Route behaviour, every outcome a **303 redirect, never JSON** (a plain HTML form shows a JSON body as a dead end):

| Input | Redirect | Side effects |
|---|---|---|
| Honeypot filled (checked first, before any other validation) | `https://soleur.ai/apply/received/` | none |
| Missing, null or foreign `Origin` | `/apply/error/` | `warnSilentFallback` with `{ reason: "origin" }` only; never `rejectCsrf`, which answers 403 JSON |
| Rate limited (`cf-connecting-ip` only) | `/apply/error/` | none |
| Body over the size cap, a non-string field, a repeated key, a value outside the contract | `/apply/error/` | none |
| Regulated data "yes" | `/apply/not-a-fit/` | if the opt-in box is ticked, Buttondown double opt-in with the email and tag `regulated-waitlist` only; nothing stored, nothing logged with the email |
| Valid application | `/apply/received/` | one insert; Buttondown (`beta-applicant` tag) only if the opt-in box is ticked; the team notice |
| Insert fails or anything throws | `/apply/error/` | Sentry with the error code only, never the raw Supabase error (its details can contain the email) |

The error page is one static page (no reason parameter) that lists the common causes in plain words: an answer missing ("if you picked Something else, describe it"), too many tries, a browser privacy setting, and a contact address. A repeat submission from the same email simply adds a second row; the team sees both. The email is lower-cased before insert. The body is read only after checking `content-length` against a cap, each field must be a string, and the contract is parsed once at module load. The team notice is an email to the ops address through the existing Resend client (`getResend()` in `server/notifications.ts`; Resend is already a modeled sub-processor), per AP-005 (email for ops, not Discord). It is awaited inside `try/catch`, carries no personal data ("1 new Beta Tester application"); a failure reports through `warnSilentFallback` with the error code only and never changes the redirect. The docs site serves `Referrer-Policy: strict-origin-when-cross-origin` (checked 2026-12-11 with `curl -sI https://soleur.ai/`), so browsers send `Origin: https://soleur.ai`. The product URL field is named `product_url`, never `url` (the honeypot's name).

Create:

- `apps/web-platform/app/api/apply/route.ts` (HTTP-method exports only, per `cq-nextjs-route-files-http-only-exports`)
- `apps/web-platform/app/api/apply/apply.ts` (contract parsing, caps, throttle, not-a-fit decision, Buttondown and notice calls; mirrors `app/api/waitlist/waitlist.ts`)
- `apps/web-platform/app/api/apply/apply-form-contract.json` (field names, allowed values, required flags, length caps, and the four redirect targets). It is a **test oracle**: the route validates against it, and a Wave 2b docs test asserts that the built `/pricing/` form and the built `/apply/*` pages match it. Changes are additive first (the server accepts old and new values before the page changes), recorded in the ADR. Add its path to the docs filter in `.github/workflows/ci.yml` so a contract-only change runs the docs tests.
- `apps/web-platform/supabase/migrations/200_beta_applications.sql` and `200_beta_applications.down.sql` (ordinal provisional). ADR-344 is already claimed on a pushed branch (`feat-one-shot-keyward-b3-git-data-unavailable-13891`), so ordinals are checked across all refs, not only `origin/main`, at the last rebase: `git fetch -q origin && git for-each-ref --format='%(refname)' refs/remotes/origin | xargs -I{} git ls-tree --name-only {} <dir>/ | sort -u | tail`, for both the migrations and the ADR directory.
- `apps/web-platform/test/api-apply-route.test.ts`
- `apps/web-platform/test/migration-200-beta-applications.test.ts` (static SQL checks, like `migration-122-inbox-item.test.ts`: `ENABLE ROW LEVEL SECURITY`, no `CREATE POLICY` for anon or authenticated, `REVOKE ALL … FROM anon, authenticated`, and a lawful-basis annotation on every column)
- Behaviour is proved separately by a rolled-back probe against the **dev** Supabase project, run in the Wave 2a work phase and recorded in the spec folder: `BEGIN; SET LOCAL ROLE anon; SELECT … ; ROLLBACK;`, the same for `authenticated` and for INSERT, UPDATE and DELETE, and one service-role insert.
- `apps/web-platform/server/ops-notice.ts` (one exported function that sends the fixed-text ops email through `getResend()`; importing it pulls in neither the cron module nor Octokit).
- `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md` (ordinal provisional)

Edit:

- `apps/web-platform/lib/routes.ts` (add `/api/apply` to the public, unauthenticated paths next to `/api/waitlist`; today the path answers 307 to /login)
- `apps/web-platform/lib/auth/validate-origin.ts` and its test: `validateOrigin(request, extraOrigins?: ReadonlySet<string>)` checks against `getAllowedOrigins()` merged with `extraOrigins`, so every existing caller keeps today's behaviour, including the development origins. The apply route passes `new Set(["https://soleur.ai"])` plus, in development, the local docs origin, and rejects a missing Origin itself (as `/api/waitlist` does). `PRODUCTION_ORIGINS` is unchanged (Ruling 1); `lib/auth/csrf-coverage.test.ts` passes without an `EXEMPT_ROUTES` entry.
- `apps/web-platform/app/api/waitlist/waitlist.ts`: the Buttondown helper takes a `tag` parameter (`"pricing-waitlist" | "beta-updates" | "beta-applicant" | "regulated-waitlist"`) and an option to omit `ip_address`; the apply route never sends the IP (Ruling 1). The waitlist route's behaviour is unchanged.
- `docs/legal/privacy-policy.md` and its mirror `plugins/soleur/docs/pages/legal/privacy-policy.md`, plus `apps/web-platform/lib/legal/legal-doc-shas.ts`. `check-tc-document-sha.sh` asks for a TC_VERSION assessment on any change: the new section covers applicants, who are not account holders, so it does not change what existing users agreed to and does not bump TC_VERSION; the assessment is written in the PR.
- `knowledge-base/legal/article-30-register.md` (new processing activity: Beta Tester applications; amend Processing Activity 6 for the `beta-updates`, `beta-applicant` and `regulated-waitlist` tags)
- `knowledge-base/legal/compliance-posture.md` (add the missing Buttondown row to Vendor DPA Status; see GDPR findings)
- `knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4` (see Architecture Decision)

### Wave 2b — soleur.ai rewrite (new branch after Wave 2a is live)

First step, before any page is built: `soleur:product:design:ux-design-lead` updates `design-partner-application.pen` with the error page, the simplified not-a-fit page (no second form; it says "if you ticked the box, check your inbox to confirm"), the inline not-a-fit state on /pricing, and the pricing column with the commercial-model paragraph, FAQ and existing-customers line (overriding designer note 07, which allowed only "Pricing, one to one"). The operator approves the updated frames before build (`wg-ui-feature-requires-pen-wireframe`).

Edit:

- `plugins/soleur/docs/index.njk` (new hero and How it works section per `homepage-hero-ai-engineering-department.pen`; drop or reframe the `#departments` fan-out demo). Calls to action: Apply in the hero and the nav; How it works as a scroll link; the self-hosted link in the footer only. The waitlist form leaves the hero and becomes one quiet text line below How it works ("Not ready? Get beta updates", tag `beta-updates`).
- `knowledge-base/marketing/seo-refresh-queue.md` (add Segment B rows with no `generated_date`), `apps/web-platform/server/inngest/functions/cron-content-generator.ts` with its test (restore the STEP 1b growth-plan call with a Segment B fallback string; the test asserts inside the prompt text, not the whole source file, because a code comment also says "STEP 1b"), and `cron-competitive-analysis.ts` (lift the "rows go to the deferred file" rule). Moved here from Wave 1 by Ruling 6.
- `plugins/soleur/docs/pages/pricing.njk` (Beta Tester application per the updated `design-partner-application.pen`: no prices; the form posting to `https://app.soleur.ai/api/apply`; the `#existing-customers` line kept; `id="waitlist"` kept as an alias anchor on the apply section so old links still land; an FAQ and FAQPage JSON-LD edited together). The commercial model in words: one monthly plan that includes a set amount of AI CTO work; extra work billed by use, only after you approve it, never above the monthly limit you set; hosting, domains and email services in your name, or passed through at cost; "No public prices during beta. We agree scope and terms with you on a call, before any paid work." Form, in this order: product name (required); product URL (optional); stage, including "early paying customers" and confirming it is a SaaS product (required); MRR band, set to $0 for pre-launch (required); team size band (required); developer on the team (optional, information only); code on GitHub in the founder's own account, with "Not sure" (required); hosting, with "I don't know" (required); regulated data (required; "Yes" shows the not-a-fit notice at once with JS on); trigger, with free text required only for "Something else" (required); launch date (optional); email (required, last); the opt-in box for beta updates (never pre-ticked). Real radio inputs and `maxlength` equal to the server caps, so the form works with JS off. The point-of-collection notice (controller, purpose, retention, rights, privacy-policy link) sits above the submit button.
- `plugins/soleur/docs/pages/about.njk` (core team of 4 plus advisors), `pages/ai-cto.njk` (main pillar, with a service-boundaries section whose heading includes "Security")
- `plugins/soleur/docs/pages/vision.njk`, `company-as-a-service.njk`, `agents.njk`, `skills.njk`: keep the URLs and H1s, do not noindex or redirect; add a Phase 2+ vision banner and a link to `/ai-cto/`.
- `plugins/soleur/docs/pages/getting-started.njk`, `claude-code-plugins.njk` (self-hosted BSL 1.1 plugin; the price was already removed by the takedown PR)
- `plugins/soleur/docs/llms.txt.njk` (new positioning; keep the Getting Started line), `_data/site.json` (tagline, description, `author.bio`, `nav` including the mobile menu, `primaryCta`, footer with "Developers: self-hosted plugin docs"; nav and footer "Security" point at the service-boundaries anchor on `/ai-cto/`), `_data/stats.js`, `_data/fanoutDemo.js`, `_data/pillars.js`
- `plugins/soleur/docs/_includes/base.njk` (CSP `form-action` adds `https://app.soleur.ai` and keeps `'self'`, because Chrome checks `form-action` across the redirect back; critical CSS for the new hero and nav), `_includes/page-freshness.njk`
- `README.md` (first line under the title)
- Tests and gates: `plugins/soleur/test/seo-aeo-drift-guard.test.ts` (remove the price pins the takedown added, which Guard 1 now owns, and update the positioning pins), `marketing-content-drift.test.ts`, `fanout-demo-drift.test.ts`, `plugins/soleur/docs/scripts/screenshot-gate-routes.json`, and the JSON-LD fixture stub for any new `site.json` key

Create:

- `plugins/soleur/docs/pages/apply-received.njk`, `apply-not-a-fit.njk`, `apply-error.njk` (the redirect targets; generic copy with no personal data, so the wireframe's "reply to `you@company.com`" and product-name lines become "the email you gave us"; all three `noindex` and kept out of the sitemap). Received says "We reply within 2 business days (Mon–Fri, CET)", that a repeat submission is fine and the team sees the latest, and that production access needs a signed agreement first. Not a fit yet carries one reason, "if you ticked the box, check your inbox to confirm", the self-hosted link, "Picked Yes by mistake? Go back" and a contact address. Error lists the common causes and a contact address and links back to `/pricing/#apply`.
- `plugins/soleur/docs/js/apply-form.js` (progressive enhancement; the server decides either way): the inline not-a-fit notice, a pending state on the submit button, and one Plausible event, `Apply Form Start`; the result pages count as page-view goals. The docs site has no external JS today (its three inline scripts are CSP-hashed), so also edit `eleventy.config.js` to pass `plugins/soleur/docs/js/` through; `script-src 'self'` already allows the file, so no new hash is needed.
- `plugins/soleur/test/apply-form-contract.test.ts` (reads `apps/web-platform/app/api/apply/apply-form-contract.json`; asserts the built `/pricing/` form's names, values, `required` and `maxlength`, and that every redirect target is a built page)
- `plugins/soleur/test/segment-b-positioning-guard.test.ts` (see Guard Contract; reuses the existing `_site/` build through the `SEO_AEO_SKIP_BUILD` pattern rather than starting a second Eleventy build, which would worsen #3531), registered wherever `scripts/lint-orphan-test-suites.sh` requires

After merge (Wave 2b): notify the existing waitlist. The agent drafts the email through the Buttondown API as a draft to the `pricing-waitlist` and `homepage-waitlist` tags: sent in a named founder's name; says plainly that the $49 hosted tier is not coming in that form and releases the "founder pricing" promise; offers two paths (apply if you fit, or keep using the free self-hosted plugin); unsubscribe link at the top. Before the draft is written, `soleur:legal:clo` confirms the message fits what those subscribers consented to. Sending waits for the operator's go-ahead, because it goes to people outside the company.

Not edited, with the reason recorded:

- `plugins/soleur/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`: they describe the self-hosted CLI plugin, which still ships every department. Accurate as written.
- Blog posts that name competitor prices or the historical BYOK layer (`blog/2026-03-26-soleur-vs-polsia.md`, `blog/2026-04-23-agents-that-use-apis-not-browsers.md`): dated records, not Soleur offers.
- Every pre-cutoff blog post keeps its old positioning (27 of 48 describe Company-as-a-Service, 10 say "8 departments", 16 link "join the waitlist" to `/pricing/#waitlist`). They are dated records: Guard 1 exempts their article body but scans their layout chrome. Repointing the old waitlist CTAs is tracked in #14090.
- Secondary pages still using old positioning (`ai-cmo.njk`, `ai-agents-for-solo-founders.njk`, `solo-founder-ai-stack.njk`, `agentic-engineering.njk`, `compare-soleur-vs-*.njk`, `community.njk`, `glossary.njk`): none states a Soleur price; they get the new `page-freshness` footer now and a full pass in #14001, ordered by traffic.

## Open Code-Review Overlap

Five open issues mention files this plan touches:

- #3531 (`marketing-content-drift.test.ts` docs build exceeds the 5 s hook timeout): **Acknowledge.** Wave 2b runs this suite; a timeout there is the known flake, not a regression. Not fixed here.
- #2965 (build-time critical-CSS extractor for `base.njk`): **Acknowledge.** Wave 2b keeps hand-maintained critical CSS and runs `check-critical-css-coverage.mjs`; the extractor is a separate decision.
- #3649 (PR-A2 content brief scheduled for a coordinated launch, touching `content-strategy.md` and distribution content): **Acknowledge.** Wave 1 rewrites `content-strategy.md`; the brief's distribution file is checked for old positioning and parked if it has any. The issue stays open.
- #10240 (campaign calendar refresh on PR 10140): **Acknowledge.** Wave 1 regenerates the calendar view; that issue's own refresh is unrelated.
- #8594 (review-reminder enumeration): matched only on the word "battlecards". Not related.

## User-Brand Impact

Carried forward from the brainstorm's User-Brand Impact framing (threshold `single-user incident`).

**If this lands broken, the user experiences:**

- A founder submits the Beta Tester form on soleur.ai and lands on an error page, a 404, or a page that says "received" when nothing was stored. Their application is lost and nobody follows up.
- A founder reads soleur.ai and sees either the old $49/$149/$499 tiers next to the new offer, or a claim the service does not honour ("fully autonomous", "24/7", "automatic rollback", a compliance certification), and hands over a production repository on that basis.
- The content generator posts an old-positioning article to Discord, X, Bluesky and LinkedIn the same day it writes it.

**If this leaks, the user's data is exposed via:**

- The new `beta_applications` table: an RLS policy that lets the anon or authenticated role read rows would expose every applicant's email, company stage, MRR band and free-text answer.
- A log line or Sentry event carrying an applicant's email or free text (the "not a fit yet" path must store and log nothing).
- The "something else" free text rendered as HTML (stored XSS in whatever tool the team uses to read it) or passed unfenced to an agent (prompt injection).

**Brand-survival threshold:** single-user incident

CPO sign-off is required at plan time before `soleur:work` begins on Wave 2a or 2b (`requires_cpo_signoff: true`); it is recorded in `specs/feat-segment-b-icp-mvp-realignment/signoffs.md`. `soleur:engineering:review:user-impact-reviewer` runs at review time on every PR of this plan.

## GDPR / Compliance

`soleur:gdpr-gate` ran at plan Phase 2.7 (plan-time mode, no diff). Trigger: `apps/web-platform/app/api/apply/*.ts`, a new migration, and the `single-user incident` threshold. No Critical finding.

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

### `GDPR-Art-6` — every `beta_applications` column needs a lawful-basis annotation

**Severity:** Important. **Article:** Art. 6. **Location:** plan section Wave 2a, `200_beta_applications.sql`.
**What to do:** annotate each column `-- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract`. The Buttondown opt-in is a separate processing on Art. 6(1)(a) consent, recorded under the existing Processing Activity 6, not in this table.

### `GDPR-Art-5e` — no retention period yet

**Severity:** Important. **Article:** Art. 5(1)(e). **Location:** CTO Ruling 1 ("Retention is decided by the CLO").
**What to do:** `soleur:legal:clo` sets the period before Wave 2a merges. It is written in the migration comment, the ADR, the privacy-policy section and the Article 30 entry, and the table carries a `created_at` the purge keys on. If the purge is a new scheduled job (pg_cron or an Inngest cron), the Wave 2a plan update adds the `## Task Design` section that gate requires.

### `GDPR-Art-17` — erasure by email

**Severity:** Suggestion. **Article:** Art. 17. No foreign key to `public.users` (applicants are not users), so the FK check does not fire. Record the erasure route in the privacy policy: a request to the contact address deletes every row with that lower-cased email through the service role, and removes the Buttondown subscriber if one exists.

### `GDPR-Chapter-V` — Buttondown has no Vendor DPA row

**Severity:** Important (pre-existing gap, widened by this plan). **Articles:** 44–49. **Location:** `knowledge-base/legal/compliance-posture.md` § Vendor DPA Status lists no Buttondown row, although Processing Activity 6 and the privacy policy already use it.
**What to do:** Wave 2a adds the row (SCCs only, per `2026-03-18-buttondown-gdpr-transfer-mechanism-sccs-only.md`) and amends Processing Activity 6 for the `beta-applicant` and `regulated-waitlist` tags. Supabase (eu-west-1) and Plausible (EU) add no transfer. The team notice is a fixed-text email through Resend (already a sub-processor) with no personal data. The apply route calls the Buttondown helper without `ip_address`, so Buttondown receives only the email and a tag.

### `GDPR-Art-9` — no special-category column

**Severity:** none fired. The regulated-data answer is never stored: a "yes" stores nothing, so the column would always read "no" and is dropped. Suggestion: the "something else" free text can still carry special-category data by accident; cap it, add the hint "Please don't include personal or customer data", and never render it as HTML.

### Layer checks (advisory)

- **LC (Art. 13):** the form shows, at the point of collection, who the controller is, the purpose, the retention period, the rights, and a link to the privacy policy. The opt-in box is never pre-ticked.
- **F (frontend):** `apply-form.js` writes no browser storage. The one Plausible event (`Apply Form Start`) carries no answer values.
- **AP (API):** rate limit keyed on `cf-connecting-ip` only, honeypot, allow-lists, length caps, generic errors, and 303 redirects that never put personal data in a query string.
- **Art. 35:** no DPIA trigger (small scale, no special-category data, no profiling). The Article 30 entry records that reasoning.

## Observability

Covers the Wave 0 `cron-content-generator.ts` edit, the Wave 1 `cron-competitive-analysis.ts` hold (CTO Ruling 6), and the Wave 2a `/api/apply` route. Wave 1 docs and Wave 2b static pages are verified through Layer 6 CI workflow run logs and drift guards.

```yaml
liveness_signal:
  what: "GET https://app.soleur.ai/api/apply answers 405 (route deployed, public path allowed by lib/routes.ts); the content generator files its '[Scheduled] Content Generator - <date>' issue every Tue/Thu; cron-competitive-analysis files its monthly '[Scheduled] Competitive Analysis - <date>' issue"
  cadence: "route: probed at Wave 2a post-merge and by preflight Check 10 (Layer 6 workflow run log); generator: Tue and Thu 10:00 UTC (cron 0 10 * * 2,4); competitive-analysis: monthly 1st 09:00 UTC (cron 0 9 1 * *)"
  alert_target: "Layer 1 sentry-correlation + inngest-heartbeat (cron heartbeat watchdog, maxGapDays 9 for generator; Sentry cron monitor scheduled-competitive-analysis); Layer 2 pino → Sentry mirror for route errors"
  configured_in: "apps/web-platform/app/api/apply/route.ts; apps/web-platform/server/inngest/functions/cron-content-generator.ts; apps/web-platform/server/inngest/functions/cron-competitive-analysis.ts"
error_reporting:
  destination: "Layer 2 pino → Sentry mirror via @/server/observability (reportSilentFallback / warnSilentFallback), the same path /api/waitlist uses"
  fail_loud: "an insert failure reports to Layer 2 pino → Sentry mirror with the Supabase error code only (no email, no free text) and redirects the applicant to an error state that tells them their application was not saved and how to reach the team"
failure_modes:
  - mode: "Supabase insert fails"
    detection: "Layer 2 pino → Sentry mirror event tagged feature=beta-apply, op=insert (error code only, null first arg to reportSilentFallback per #8629)"
    alert_route: "Sentry issue alert to the team (Layer 1 sentry-correlation)"
  - mode: "Buttondown opt-in call fails"
    detection: "Layer 2 pino → Sentry mirror via warnSilentFallback with feature=beta-apply, op=buttondown (no email)"
    alert_route: "Sentry (Layer 1 sentry-correlation)"
  - mode: "Origin missing, null or foreign"
    detection: "Layer 2 pino → Sentry mirror via warnSilentFallback (throttled per cf-connecting-ip) with feature=beta-apply, op=origin, reason only (no email, no answers); the route never calls rejectCsrf"
    alert_route: "Sentry (Layer 1 sentry-correlation); a burst after a docs change means real applicants are being rejected (for example a stricter Referrer-Policy)"
  - mode: "Rate limited"
    detection: "303 to /apply/error/; counted in the in-memory throttle, no Layer 2 pino/Sentry log line"
    alert_route: "none (expected abuse control)"
  - mode: "CSP form-action loses https://app.soleur.ai (browser blocks every submission; the server sees nothing)"
    detection: "Layer 6 workflow run log — segment-b-positioning-guard pins form-action in the built base layout (mutation row 8)"
    alert_route: "Layer 6 failed required check on the docs PR that drops it"
  - mode: "Team notice email fails"
    detection: "Layer 2 pino → Sentry mirror via warnSilentFallback with feature=beta-apply, op=notice, Resend error code only"
    alert_route: "Sentry (Layer 1 sentry-correlation); the applicant's redirect is unaffected"
  - mode: "Route missing or behind the auth middleware after deploy"
    detection: "Layer 6 workflow run log / post-merge discoverability probe returns 404 or a 307 to /login instead of 405"
    alert_route: "Wave 2a post-merge verification blocks Wave 2b"
  - mode: "Generator picks an old-positioning topic"
    detection: "Layer 6 workflow run log — the generator's PR diff adds a blog file; segment-b-positioning-guard (Wave 2b) fails CI on it, so the auto-merge stops"
    alert_route: "Layer 6 failed required check on the generator PR; a red bot PR pages nobody, so the real route is the `[ci/bot-pr-reaper]` GitHub issue (~2h, `cron-bot-pr-reaper`) then the `sentry_alert.stale_bot_pr` email (48h). While it is blocked, the one-open-PR gate logs `SOLEUR_CRON_OPEN_PR_SKIP` (WARN, Better Stack) on each skipped run."
  - mode: "Competitive-analysis cascade subagent writes to withheld seo-refresh-queue.md during Wave 1→2b hold"
    detection: "Layer 2 pino → Sentry mirror event op=safe-commit-paths-dropped emitted by _cron-safe-commit.ts (plus PR body warning) when COMPETITIVE_ANALYSIS_ALLOWED_PATHS drops the withheld path"
    alert_route: "Sentry (Layer 1 sentry-correlation) + PR review visibility; mitigated by forwarding the hold override verbatim into Task cascade prompts"
logs:
  where: "Layer 2 pino → Sentry mirror (errors and warnings); no applicant data is ever logged"
  retention: "Sentry plan retention; nothing personal is retained there because nothing personal is sent"
discoverability_test:
  command: "curl -s -o /dev/null -w %{http_code} https://app.soleur.ai/api/apply"
  expected_output: "405"
```

## Encryption Posture

```yaml
at_rest:
  - store: "supabase.prd public.beta_applications (new table, Wave 2a)"
    mechanism: "provider-managed:Supabase storage-layer encryption at rest"
    evidence: "knowledge-base/legal/article-30-register.md Processing Activity 1 (g)(2) 'Encryption at rest at storage layer (Supabase managed)'; re-verify against Supabase's published security documentation at work time and record the URL and retrieval date in the ADR"
    defends_against: "a stolen or decommissioned disk; a raw storage snapshot read outside Supabase"
    does_not_defend: "a leaked service-role key; an RLS policy that grants the anon or authenticated role SELECT; anyone with Supabase Studio access to the project"
    disclosed_as: "docs/legal/privacy-policy.md Section 11 (Security)"
    live_verification: "unavailable: provider-managed encryption cannot be observed from outside; the RLS deny is verified by the rolled-back role probe on the dev project (Wave 2a)"
in_transit:
  - connection: "applicant browser -> app.soleur.ai /api/apply"
    enforced_at: "Cloudflare edge TLS for app.soleur.ai; the form action is an https:// URL in plugins/soleur/docs/pages/pricing.njk"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised browser or extension on the applicant's machine"
    disclosed_as: "docs/legal/privacy-policy.md Section 11 (Security)"
  - connection: "Cloudflare edge -> web-platform origin"
    enforced_at: "Cloudflare SSL mode Strict for app.soleur.ai (rule 'Strict SSL for app.soleur.ai' in seo-config-rules.tf)"
    tls: "HTTPS, origin certificate verified by Cloudflare"
    cert_verification: "on"
    does_not_defend: "Cloudflare itself reading the request in clear at the edge (covered by its DPA)"
    disclosed_as: "docs/legal/privacy-policy.md Section 11 (Security)"
  - connection: "web-platform server -> Resend (team notice, no personal data)"
    enforced_at: "apps/web-platform/server/ops-notice.ts through the existing Resend client"
    tls: "HTTPS"
    cert_verification: "on"
    does_not_defend: "nothing personal is sent, so there is nothing to defend"
    disclosed_as: "not applicable: no personal data"
  - connection: "web-platform server -> Supabase (insert)"
    enforced_at: "existing service-role Supabase client used by other server routes (HTTPS to the project URL)"
    tls: "HTTPS"
    cert_verification: "on"
    does_not_defend: "misuse of the service-role key by the server process itself"
    disclosed_as: "docs/legal/privacy-policy.md Section 11 (Security)"
  - connection: "web-platform server -> Buttondown API (opt-in only)"
    enforced_at: "apps/web-platform/app/api/waitlist/waitlist.ts (existing subscribe helper, given a tag parameter; the apply route omits ip_address)"
    tls: "HTTPS"
    cert_verification: "on"
    does_not_defend: "Buttondown's own handling of the email after receipt (covered by its DPA and SCCs)"
    disclosed_as: "docs/legal/privacy-policy.md Section 5 (Third-Party Services)"
```

## Architecture Decision (ADR/C4)

### ADR

Create `ADR-345-beta-application-intake.md` (ordinal provisional; `soleur:ship` re-checks it) via `soleur:architecture` in Wave 2a. Decision: the static soleur.ai form posts cross-origin to a web-platform route that stores answers in a deny-all-RLS Supabase table, with Buttondown receiving only an email and a tag on explicit opt-in; no admin screen; applications are not imported into the beta CRM (ADR-102) automatically. The ADR also records: the second origin allow-list (`validateOrigin`'s `extraOrigins` parameter, merged with the default set), the shared `apply-form-contract.json` and its additive-first change rule, the ops email notice (AP-005), and Supabase Studio access as the widest path to applicant data (revisit with an admin screen at about 20 applications a week or a second reviewer). Alternatives Considered: Buttondown-only storage (answers would sit in a marketing vendor), a hosted form vendor such as Tally or Typeform (a new sub-processor), a mailto link (no screening, no structure), and an `EXEMPT_ROUTES` entry instead of the allow-list parameter (it would remove origin checking from the route).

### C4 views

Checked against `model.c4`, `views.c4` and `spec.c4`:

- External human actor: the applicant is already modeled as `betaContact` ("Beta Tester / Prospect"). Its description gains the application path.
- External system: **Buttondown is not modeled** (0 matches in all three files), although `/api/waitlist` and the docs newsletter forms already send to it. Add `buttondown = system "Buttondown"` tagged `#external`.
- Container and store: `webapp` and the `supabase` database exist; add the `beta_applications` store to the Supabase listing.
- New edges: `betaContact -> webapp` (application form POST, submitted from the Cloudflare-hosted soleur.ai page), `webapp -> supabase` (insert, service role only), `webapp -> buttondown` (opt-in email and tag), `webapp -> resend` (ops notice, no personal data), `betaContact -> buttondown` (docs newsletter and waitlist forms, existing but unmodeled). If the docs site is modeled as its own element at work time, the form edge starts there instead.
- Add the `include` lines in `views.c4` so the new element renders. Then run `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The ADR and C4 edits ship in the Wave 2a PR, with the route they describe.

## Guard Contract

### Guard 1 — Segment B positioning guard (`plugins/soleur/test/segment-b-positioning-guard.test.ts`, Wave 2b)

**Property.** No page that the soleur.ai build publishes after the Wave 2b merge states a Soleur price, carries a priced Offer in JSON-LD, presents Company-as-a-Service as Soleur's current offer outside the Phase 2+ vision pages, or makes a banned claim; and the built CSP `form-action` keeps `https://app.soleur.ai`. Banned claims include, outside the vision pages: "fully autonomous", "24/7", "replace your CTO", "automatic rollback", compliance claims, "secures", "runs your", "billion-dollar", "Stop hiring", "8 departments" and "60+ agents".

**Assembly.** The chokepoint is the Eleventy build output (`_site/`), not the sources: every rendered `.html` file, `llms.txt`, and every `<script type="application/ld+json">` block inside them. Scanning output covers text injected by `_data/*.js`, `site.json`, `_includes/*.njk` and page frontmatter alike. The vision pages (`/vision/`, `/company-as-a-service/`, `/agents/`, `/skills/`) are exempt from the Company-as-a-Service rule only while they carry the Phase 2+ vision marker. Blog posts are in scope when their frontmatter `date` is on or after the Wave 2b merge date; older posts are dated records. A second input covers what the build does not publish: files under `knowledge-base/marketing/distribution-content/` with a `publish_date` after the cutoff and `status` other than `parked`, and `knowledge-base/sales/segment-b-outreach-templates.md`. The guard reuses the existing `_site/` build (`SEO_AEO_SKIP_BUILD` pattern). Guard 1 is the only owner of the price rule: Wave 2b deletes the price pins the takedown PR added to `seo-aeo-drift-guard.test.ts`. The set of required pages (`/`, `/pricing/`, `/about/`, `/ai-cto/`, `/llms.txt`) is asserted by identity, not by count.

**Mutation matrix.**

| # | Edit | Expected |
|---|------|----------|
| 1 | Restore an Offer with `"price": "49"` in `_includes/base.njk` JSON-LD | RED |
| 2 | Put "$49/month" back in the getting-started FAQ answer | RED |
| 3 | Point the guard's build-output glob at an empty directory (own dispatch) | RED (required-page identity fails) |
| 4 | `/` compliant, then add "fully autonomous" to `/about/` (second member after a compliant first) | RED |
| 5 | Remove the Phase 2+ marker from `/company-as-a-service/` while it still says Company-as-a-Service | RED |
| 6 | Add a blog post dated after the cutoff that says "Soleur is the Company-as-a-Service platform" | RED |
| 7 | Move a banned phrase from page body into `site.json` `description` (reaches every page's meta) | RED |
| 8 | Remove `https://app.soleur.ai` from `form-action` in `_includes/base.njk` | RED |
| 9 | Add a distribution-content file dated after the cutoff, `status: draft`, saying "Stop hiring. Start delegating." | RED |

**Harness rows.**

| # | Edit | Expected |
|---|------|----------|
| H1 | Disable the JSON-LD extraction step in the suite, then feed the priced-Offer fixture | the fixture case goes RED |
| H2 | Must-PASS: "Escalation runs in business hours, not 24/7" (negated mention) | PASS |
| H3 | Must-PASS: a pre-cutoff comparison post that quotes a competitor's $49 price | PASS |
| H4 | The suite exits non-zero when it scans 0 files | RED |

**Anchor.** The banned list lives in the test; the brand guide's banned-claims section is its human-readable copy. No cross-check: one diff could edit both, so it would prove nothing (plan-review cut). Review is the anchor.

## Deferrals

| Item | Why deferred | Tracking |
|---|---|---|
| Positioning pass over secondary soleur.ai pages | No Soleur price on them; the new footer and guard cover them meanwhile | #14001 |
| App "See pricing" links to a non-existent `/pricing` route on app.soleur.ai (pre-existing) | Not changed by this plan; price copy moves with Wave 3 | #14002 |
| 3-step mobile wizard for the application form | Needs data; decide after about 30 form starts | #14003 |
| Linear epics and cycles for Segment B | Team-process setup; Wave 1 records the decision in `roadmap.md` | #14004 |
| claudepluginhub `items` response shape | Found by community discovery; unrelated to this plan | #13242 |
| Partner mode in the app (spec FR2b), Wave 3, Wave 4 | Separate plans under #13980 | #13980 |

## Operator Decisions (2026-12-11)

Copy changes to the approved wireframes, raised by the copywriter and the CPO, decided by the operator at plan time:

1. **Control line:** "You approve every change before it ships" (was "every feature"), because fix plans also go through an approval card.
2. **Hero sub-line** "an AI CTO that ships, secures and runs your SaaS": kept for now, but `soleur:marketing:cmo` and `soleur:legal:clo` review it before Wave 2b merges, since "secures" and "runs" have no matching control yet (no MFA, ZDR unsigned, business-hours escalation). The same review covers the control line from decision 1: "You approve every change before it ships" is a promise whose runtime enforcement (approval queue on for partner tenants, founder-gated merges) is a Wave 3 gate before partner #1, so the review either confirms the wording holds for the beta's white-glove process or scopes it.
3. **Uptime strings** in How it works ("Keep your app online", "we keep it running") become "Watches your app and fixes what breaks, with your approval. During beta the Soleur team responds Mon–Fri, CET business hours."
4. **Reply time and owner:** the received page says "We reply within 2 business days (Mon–Fri, CET)". The operator reviews applications until a triage owner is named.
5. **Founder-stated check:** none recorded ("I do not have a check").

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | [issue #13980] "Wave 1 canonical KB docs rewritten" | Wave 1 Edit list | mapped |
| 2 | [issue #13980] "obsolete CaaS research archived" | Wave 1 Archive list | mapped |
| 3 | [issue #13980] "CaaS/CLI auto-publishing paused" | Wave 0; Wave 1 parked distribution files | mapped |
| 4 | [issue #13980] "Notion + designer alignment pack delivered" | Wave 1 `designer-alignment-pack.md`; Wave 1 Notion writes | mapped |
| 5 | [issue #13980] "Wave 2 P0 `soleur.ai` pages live (`$49/mo` removed, 3-part model + Readiness Assessment CTA, 4-person team, BSL/CLI in footer/GitHub) with passing drift-guard tests" | Price takedown PR; Wave 2a; Wave 2b. The CTA follows the issue's Reconciliation: "`/pricing` becomes a design-partner application page (no public prices)" | mapped |
| 6 | [issue #13980] "Segment B sales battlecards committed" | Wave 1 sales files | mapped |
| 7 | [issue #13980] "Wave 3 Paid Partner #2+ gates cleared" | — | descoped — justification: separate plan under #13980; this plan covers Waves 1-2 only, per the brief's plan path |
| 8 | [issue #13980] "Wave 4 `app.soleur.ai` cut over to Figma V1" | — | descoped — justification: waits for the designer's Figma V1; separate plan |
| 9 | [issue #13980] "New Wave 2b: design-partner mode in the current app" | — | descoped — justification: app work (spec FR2b), separate plan; see Naming note in Overview |
| 10 | [brief] "DEADLINE: old-positioning rows must leave knowledge-base/marketing/seo-refresh-queue.md on main before 2026-12-15 10:00 UTC — if Wave 1 cannot merge in time, ship the queue move as its own small PR first." | Wave 0 | mapped |
| 11 | [brief] "GDPR gate for /api/apply" | GDPR / Compliance section; Wave 2a legal files | mapped |
| 12 | [brief] "Domain Review (carry forward brainstorm assessments; Product/UX gate BLOCKING, wireframes already approved; copywriter + conversion-optimizer)" | Domain Review section | mapped |
| 13 | [brief] "User-Brand Impact (single-user incident, requires_cpo_signoff)" | User-Brand Impact section; frontmatter | mapped |
| 14 | [spec FR2] "Notify the existing waitlist directly." | Wave 2b after-merge Buttondown draft | mapped |
| 15 | [spec FR1b] "Soft freeze … Linear plans, GitHub executes … Marquee-customer track parked" | Wave 1 `roadmap.md`; #14004 | mapped |
| 16 | [spec FR2] "Reframe `vision.njk`, `company-as-a-service.njk`, `agents.njk`, and `skills.njk` as **Phase 2+ long-term vision**; demote self-hosted / BSL 1.1 CLI plugin links" | Wave 2b Edit list | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Wave 0 queue move, deferred file, STEP 1b stop path and its test | ask 10 | asked |
| Price takedown PR | ask 5 ("`$49/mo` removed"); spec Goal "Immediately eliminate `$49/$149/$499` BYOK pricing" | asked |
| Wave 1 canonical docs, recruitment templates, battlecards, scorecard, outreach templates | asks 1, 6; spec FR2 "qualification scorecard … investor/incubator outreach templates" | asked |
| Wave 1 archive moves | ask 2 | asked |
| Wave 1 parked distribution files and calendar | ask 3 | asked |
| Designer alignment pack, Notion writes | ask 4 | asked |
| GitHub milestone description | — | inferred — justification: `wg-every-feature-listed-in-a-roadmap-phase`; the Phase 4 milestone still tests "$49/month" willingness to pay and would contradict the rewritten `roadmap.md` |
| Wave 2a route, helper, migration, `lib/routes.ts` | ask 5 via the Reconciliation's application page | inferred — justification: dependency; the application form needs a receiver (CTO Ruling 1) |
| Wave 2a tests | — | inferred — justification: `cq-write-failing-tests-before`; the RLS deny and no-personal-data-in-logs properties rot without them |
| Wave 2a privacy policy, mirror, SHAs, Article 30, Buttondown vendor row | ask 11 | asked |
| ADR-345 and C4 edits | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; new storage and a new cross-origin edge |
| Wave 2b pages, `site.json`, `base.njk`, `llms.txt`, README | asks 5, 16 | asked |
| Result pages (received, not a fit, error) and `apply-form.js` | spec FR2 "with a kind 'not a fit yet' state" | asked (error page inferred — justification: dependency; a plain form post needs a landing page for every outcome) |
| Wireframe update for the error page, not-a-fit page, inline notice and pricing column | — | inferred — justification: `wg-ui-feature-requires-pen-wireframe`; these states have no approved frame |
| `apply-form-contract.json` and `apply-form-contract.test.ts` | — | inferred — justification: dependency; two deployables share one form and nothing else stops them drifting |
| `validateOrigin` `extraOrigins` parameter | — | inferred — justification: dependency; Ruling 1 forbids adding soleur.ai to `PRODUCTION_ORIGINS`, and `csrf-coverage.test.ts` fails any POST route without `validateOrigin` |
| Ops email notice (`ops-notice.ts`) | — | inferred — justification: Ruling 1 "may also send a notice"; Operator Decision 4 makes the operator the reviewer, who needs to know an application arrived |
| `cron-competitive-analysis.ts` prompt edit | ask 3 (paused until Segment B core pages ship) | asked — its next run would otherwise add selectable rows and restart the generator before 2b |
| Plausible `Apply Form Start` event | — | inferred — justification: #14003 decides the wizard after about 30 form starts; nothing else counts them |
| Segment B positioning guard | ask 5 "with passing drift-guard tests" | asked |
| `eleventy.config.js` passthrough | — | inferred — justification: dependency; the docs site serves no external JS today |
| Waitlist email draft | ask 14 | asked |
| Generator restore and Segment B queue rows (Wave 2b) | ask 3 (the pause ends when "Segment B core pages ship", spec FR1) | asked |

### Split Assessment

- Subsystems touched: 6 — `knowledge-base`, `apps/web-platform`, `plugins/soleur`, `docs`, `README.md`, `eleventy.config.js`
- Planned files: about 95 (Wave 0: 4; price takedown: 7; Wave 1: about 45 including 20 archive renames; Wave 2a: about 15; Wave 2b: about 28) | Estimated changed lines: about 6,000, most of it Wave 1 prose
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — already split into five PRs at the seams above. Wave 1 and Wave 2b each stay over 25 files: Wave 1's count is mostly renames, and Wave 2b's pages and drift guards must change in one commit because the guards pin the current copy.

## Acceptance Criteria

### Wave 0 (before 2026-12-15 10:00 UTC)

- [ ] On `origin/main`, no topic row in `knowledge-base/marketing/seo-refresh-queue.md` (every table outside `## Priority 3: Monitoring` and `## Refresh Schedule`) lacks a `generated_date`; the moved rows exist verbatim in `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md`.
- [ ] `cron-content-generator.ts` no longer contains `Company-as-a-Service content for solo founders`; STEP 1b files the audit issue and stops; `cron-content-generator.test.ts` passes with all eight pinned strings.
- [ ] The deployed web-platform build contains the change before 2026-12-15 10:00 UTC (deploy verified, not just merged: an emptied queue against the old deployed build would fall back to the old Company-as-a-Service topic).

#### Wave 0 post-merge

- [ ] Deploy check before 10:00 UTC: the running web-platform release includes the Wave 0 merge commit (compare the deployed version endpoint or release tag with `git log origin/main -1`).
- [ ] `gh issue list --label scheduled-content-generator --state all --search "2026-12-15" --json title` shows `[Scheduled] Content Generator - 2026-12-15`, and `gh pr list --search "content generator" --state all --json title,createdAt` shows no article PR from that run.
- [ ] The growth-execution issue for 2026-12-15 says "No stale pages found".

### Price takedown

- [ ] The built site has no `$49`, `$149`, `$499` or `$95,000` on `/pricing/` or `/getting-started/`, no price in `llms.txt`, and no JSON-LD Offer with a `price`.
- [ ] `seo-aeo-drift-guard.test.ts`, `marketing-content-drift.test.ts` and the screenshot gate pass with the updated pins.
- [ ] `/pricing/` no longer promises "founder pricing", keeps "Pricing" in its title, carries the `#existing-customers` line, and its waitlist form tags new signups `beta-updates`.

### Wave 1

- [ ] Before merge: the price takedown is live (`curl -s https://soleur.ai/pricing/ | grep -c -E '\$(49|149|499)'` prints `0`).
- [ ] `cron-competitive-analysis.ts`'s prompt sends new queue rows to the deferred file, never adds a public price, and its test passes with every existing pin.
- [ ] The nine canonical docs and the battlecards describe Segment B as primary and Company-as-a-Service only as the Phase 2+ vision; each carries an updated `last_reviewed`.
- [ ] `blog-audience-contract.test.ts` passes (brand-guide headings unchanged); `roadmap-reconcile.sh` parses `roadmap.md`.
- [ ] `business-validation.md` states Segment B as an unvalidated hypothesis with the 3-partner acceptance test.
- [ ] The archive moves leave no inbound reference to the old paths outside `archive/`, `plans/` and `specs/`.
- [ ] The scorecard tags Skouer and Network Sealant as non-ICP learning exceptions; the four new battlecards follow the naming that `cron-competitive-analysis.ts` reads.
- [ ] The designer pack answers Q4, Q7, Q9, Q10, Q11 and Q16, and records the wireframe deviations (generic result-page copy).
- [ ] The two scheduled distribution files read `status: parked`.
- [ ] The Notion pages and the Phase 4 milestone description match `roadmap.md`; each Notion write was shown as a diff before it was applied.
- [ ] CPO sign-off is recorded in `knowledge-base/project/specs/feat-segment-b-icp-mvp-realignment/signoffs.md`, which `soleur:ship` folds into the PR body.

### Wave 2a

- [ ] Route tests cover every row of the Wave 2a behaviour table, assert that no response is JSON and no response is a 403, and assert `rejectCsrf` is never called.
- [ ] `validate-origin.test.ts`: with no `extraOrigins`, every existing caller's result is unchanged in both production and development; with `extraOrigins`, the extra origin passes and the development origins still pass in development.
- [ ] A body over the size cap, a non-string field and a repeated key each answer 303 to the error page without reading the whole body.
- [ ] The Buttondown helper is called with the right tag and without `ip_address`; the `/api/waitlist` tests still pass unchanged.
- [ ] The ops notice is awaited; a failing Resend call still answers 303 to received and reports the error code only.
- [ ] `.github/workflows/ci.yml`'s docs filter includes `apps/web-platform/app/api/apply/apply-form-contract.json`.
- [ ] The PR body records the TC_VERSION assessment for the privacy-policy change (applicants are not account holders; no bump).
- [ ] The regulated-data path performs no insert and no log or Sentry call that carries the email (test asserts both).
- [ ] `migration-200-beta-applications.test.ts` passes its static SQL checks.
- [ ] The rolled-back dev-project probe shows anon and authenticated cannot SELECT, INSERT, UPDATE or DELETE, and the service role can insert; its output is saved in `knowledge-base/project/specs/feat-segment-b-icp-mvp-realignment/wave-2a-rls-probe.md`.
- [ ] A forced insert error produces a Sentry/log payload with no email (test inspects the captured payload), and a test passes an event whose message and request body contain an email and the free text through `scrubSentryEvent` (`server/sentry-scrub.ts`) and finds neither.
- [ ] Every column carries a `-- LAWFUL_BASIS:` annotation; the CLO's retention period appears in the migration comment, the ADR, the privacy policy and the Article 30 entry.
- [ ] Privacy policy and its mirror are updated together and `legal-doc-shas-guard.test.ts` passes; the Buttondown Vendor DPA row exists.
- [ ] ADR-345 is written; the C4 tests and `c4-count-parity.test.sh` pass.
- [ ] `soleur:gdpr-gate` at work Phase 2 exit reports no Critical finding.

#### Wave 2a post-merge

- [ ] `curl -s -o /dev/null -w %{http_code} https://app.soleur.ai/api/apply` prints `405`.
- [ ] Honeypot probe (stores nothing, sends no notice): `curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -X POST -H 'Origin: https://soleur.ai' --data-urlencode '<honeypot-field>=x' https://app.soleur.ai/api/apply` prints `303 https://soleur.ai/apply/received/` (proves the public path, the origin allow-list and the redirect).

### Wave 2b

- [ ] Before build: `design-partner-application.pen` carries frames for the error page, the simplified not-a-fit page, the inline not-a-fit state and the expanded pricing column, and the operator approved them.
- [ ] The homepage hero and How it works match the approved wireframe with Operator Decisions 1-4 applied; `/pricing/` and the three `/apply/*` pages match the updated frames.
- [ ] CMO and CLO reviewed the hero sub-line (Operator Decision 2); their verdict is recorded in `specs/feat-segment-b-icp-mvp-realignment/signoffs.md`.
- [ ] `segment-b-positioning-guard.test.ts` passes, and each mutation-matrix and harness row was driven red (or green for must-PASS rows) once during development, recorded in `specs/feat-segment-b-icp-mvp-realignment/guard-1-mutations.md`.
- [ ] The application form works with JavaScript off (Playwright run with JS disabled reaches the received page against a local app).
- [ ] `apply-form-contract.test.ts` passes: the built `/pricing/` form's names, allowed values, `required` flags and `maxlength` equal the contract, and every redirect target in the contract is a built page.
- [ ] `/apply/*` pages are `noindex` and absent from `sitemap.xml`; every nav and footer link resolves to a built page.
- [ ] The Segment B queue rows exist, the generator's STEP 1b growth-plan call is restored (its test asserts inside the prompt text), and `cron-competitive-analysis.ts` no longer routes rows to the deferred file.
- [ ] The vision pages keep their URLs and H1s, carry the Phase 2+ banner and link to `/ai-cto/`; the `/ai-cto/` service-boundaries heading contains "Security".
- [ ] `soleur:engineering:review:user-impact-reviewer` ran on the PR.

#### Wave 2b post-merge

- [ ] Playwright on the live site fills the form on `https://soleur.ai/pricing/`, sets the honeypot field, submits, and lands on `/apply/received/` (proves the Origin header, CSP `form-action` across the redirect and the 303 itself; the honeypot branch returns before field validation, so the deployed form contract is proven by the CI contract test, not by this probe) without storing a row.
- [ ] The CLO confirmed the waitlist email fits the subscribers' consent; the email exists as a Buttondown draft in a named founder's name, releases the founder-pricing promise and offers both paths; sending it waited for the operator's go-ahead.
- [ ] The next content-generator run after the merge opens an article PR whose topic is a Segment B queue row, and Guard 1 passes on it.

## Domain Review

**Domains relevant:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

Non-Product domains are carried forward from the brainstorm's Domain Assessments (both records, 2026-12-11), which ran the domain leaders on the same scope earlier today. They were not re-spawned.

### Marketing

**Status:** reviewed (carried forward)
**Assessment:** Vision and brand guide are the cascade root. P0 public surfaces: hero, `site.json`, /pricing, README, `llms.txt`; /ai-cto becomes the pillar with boundaries. Outreach templates pitch the inverse of the offer. Ban "replace your CTO", "fully autonomous", "24/7", "automatic rollback" and compliance claims; pair every claim with its control. The SEO drift guard pins Company-as-a-Service and must change in the same PR.

### Engineering

**Status:** reviewed (carried forward, plus CTO Rulings 1-5 in this plan)
**Assessment:** Intake route design, generator handling and PR split are ruled above. Runtime gates (least-privilege App, caps, MFA, audit log) belong to Wave 3.

### Operations

**Status:** reviewed (carried forward)
**Assessment:** Better Stack has 10/10 monitors and no headroom, so Wave 2a adds no uptime monitor; liveness uses the probe and Sentry. Runbook replacement is Wave 3.

### Legal

**Status:** reviewed (carried forward, plus the GDPR gate above)
**Assessment:** The privacy-policy section, Article 30 entry and Buttondown vendor row ship with the route. Retention needs the CLO. No public claim may outrun contracted obligations (hero sub-line, Operator Decision 2).

### Sales

**Status:** reviewed (carried forward)
**Assessment:** Scorecard, outreach templates, Cursor rewrite and four new battlecards; Skouer and Network Sealant tagged as non-ICP exceptions.

### Finance

**Status:** reviewed (carried forward)
**Assessment:** `cost-model.md`'s BYOK basis is void; no public prices; principles only in `pricing-strategy.md`.

### Support

**Status:** reviewed (carried forward)
**Assessment:** The received page states a business-hours reply time; written support boundaries are Wave 3.

### Product/UX Gate

**Tier:** blocking (mechanical override: new `pages/*.njk` result pages, the rebuilt /pricing form and the homepage hero)
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:marketing:copywriter, soleur:marketing:conversion-optimizer
**Skipped specialists:** none
**Pencil available:** yes — the approved `.pen` wireframes are committed under `knowledge-base/product/design/icp-realignment/` (`homepage-hero-ai-engineering-department.pen` 49 KB, `design-partner-application.pen` 220 KB) with screenshots 01-07; the operator approved them on 2026-12-11 after two revision rounds, so `soleur:product:design:ux-design-lead` was not re-run.
**Brainstorm-recommended specialists:** soleur:product:design:ux-design-lead (covered: approved wireframes), soleur:marketing:conversion-optimizer (invoked), soleur:marketing:copywriter (invoked)

#### Findings

- **spec-flow-analyzer:** 4 P0 gaps, all folded into Wave 2a/2b: JSON error bodies would strand a plain-form user (now 303 redirects everywhere, plus an error page); a down app leaves a dead end (the error page now lists causes and a contact address; saving answers in `sessionStorage` was cut at plan review); result pages cannot show the email or product name without leaking them into URLs (generic copy); the not-a-fit opt-in had no email to send (now the main form's opt-in box, sent in the same POST). P1/P2 folded: no-JS form, reply time, `#waitlist` alias anchor, Security nav target, `noindex`, CSP `'self'` kept. The app `/pricing` link issue is pre-existing (#14002).
- **CPO:** sign-off withheld until the plan carried User-Brand Impact, Guard Contract, Deferrals and acceptance criteria (now written); conditions folded: price takedown before Wave 1 merges, generator off until 2b, 2a in parallel (Ruling 6), team notice always sent, reply time and Gate A line on the received page, `business-validation.md` as an unvalidated hypothesis, deferral issues filed. Hero sub-line "secures and runs": CMO and CLO review before Wave 2b (Operator Decision 2). At plan review the CPO granted sign-off (recorded in `signoffs.md`).
- **copywriter:** brand-guide rules that the Wave 1 rewrite must change (positioning reason, hero tone, hedge ban, agent counts, "Stop hiring. Start delegating.", beachhead table, plugin exception, "agentic software factory" exception); copy tensions resolved as Operator Decisions 1-3; the banned-phrase set feeds Guard 1; the commercial model wording is in the Wave 2b pricing entry.
- **conversion-optimizer:** field order and required/optional split, `product_url` instead of `url` (honeypot clash), "I don't know" hosting option, CTA hierarchy, waitlist moved below How it works, Plausible event names, and no wizard in Wave 2b (#14003).

## Test Scenarios

- Wave 0: unit test on the prompt string (no old fallback; stop path present; eight pins intact).
- Price takedown: drift-guard suites against a fresh `npm run docs:build`; a grep of `_site/` for `$49|$149|$499` returns nothing on the price pages.
- Wave 2a, `api-apply-route.test.ts`: valid application → 303 received, one insert, one ops notice; regulated "yes" → 303 not-a-fit, no insert, no Sentry/log call with the email; regulated "yes" with the opt-in ticked → Buttondown with `regulated-waitlist` only; each invalid field → 303 error; over-length free text → 303 error; missing, `null` or foreign Origin → 303 error, `warnSilentFallback` with the reason only, `rejectCsrf` not called; 6th request in the window → 303 error; honeypot filled (with every other field invalid) → 303 received, no insert; insert throws → 303 error and a Sentry event with the error code only; opt-in ticked → Buttondown called with email and `beta-applicant`, no `ip_address`; notice failure → still 303 received; oversized body, non-string field, repeated key → 303 error.
- Wave 2a, `migration-200-beta-applications.test.ts`: static SQL checks only (RLS enabled, no policy for anon or authenticated, `REVOKE ALL`, a lawful-basis annotation per column). Behaviour is the dev-project probe.
- Wave 2b, Guard 1: every mutation-matrix and harness row above.
- Wave 2b, browser: Playwright with JS on and off, against the local build and a local app, through apply → received, apply (regulated) → not-a-fit, and the error page (JS off, "Something else" with no text); screenshot gate on `/`, `/pricing/`, `/apply/received/`. Against production, only the honeypot path.
