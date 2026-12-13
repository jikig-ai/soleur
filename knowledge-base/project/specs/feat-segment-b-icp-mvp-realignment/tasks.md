# Tasks: Segment B ICP & MVP Realignment (Waves 0–2)

Plan: `knowledge-base/project/plans/2026-12-11-feat-segment-b-wave-1-2-kb-and-site-realignment-plan.md`
Issue: `#13980` | Lane: `cross-domain` | CPO sign-off: `signoffs.md` (Granted 2026-12-11)

Five PRs per CTO Rulings 4–6: Wave 0 and Price takedown ship first; Wave 1 and Wave 2a can run in parallel (Price takedown must be live on `soleur.ai` before Wave 1 merges); Wave 2b merges last, after Wave 2a is confirmed live in production.

## Phase 1: Wave 0 — Content-Queue Hold (`feat-segment-b-wave-0-content-queue`, live before 2026-12-15 10:00 UTC)

- [x] 1.1 Create worktree `feat-segment-b-wave-0-content-queue` from `origin/main` via `worktree-manager.sh`.
- [x] 1.2 Write failing unit test in `apps/web-platform/test/server/inngest/cron-content-generator.test.ts` asserting the prompt no longer contains `Company-as-a-Service content for solo founders`, STEP 1b names the stop path, and all eight pinned strings remain intact.
- [x] 1.3 Move every topic row without a `generated_date` out of `knowledge-base/marketing/seo-refresh-queue.md` (all sections outside `## Priority 3: Monitoring` and `## Refresh Schedule`, including stale comparison tables and `## Auto-Discovered Topics`) verbatim into `knowledge-base/marketing/archive/2026-12-11-caas-content-queue-deferred.md`, adding a dated review note referencing `#13980`.
  - [x] 1.3.1 Verify `git grep -n 'marketing/archive' apps/web-platform/server plugins/soleur/skills plugins/soleur/agents` shows no consumer reads that folder.
- [x] 1.4 Update `apps/web-platform/server/inngest/functions/cron-content-generator.ts` STEP 1b to file `[Scheduled] Content Generator - {{RUN_DATE}}` (label `scheduled-content-generator`) and stop without calling `/soleur:growth plan`, keeping all eight pinned strings.
- [ ] 1.5 Run affected test suite (`cron-content-generator.test.ts`), review, ship, merge, and verify CI's required `test` check on the pushed head and production deploy before 2026-12-15 10:00 UTC. (PR `#14035` reviewed, armed in merge queue)

## Phase 2: Price Takedown (`feat-segment-b-price-takedown`, live on `soleur.ai` before Wave 1 merges)

- [x] 2.1 Create worktree `feat-segment-b-price-takedown` from `origin/main` via `worktree-manager.sh`.
- [x] 2.2 Update `plugins/soleur/docs/pages/pricing.njk` (remove `$49/$149/$499` and Enterprise cards, `$95,000/mo` comparison/footnote, BYOK billing FAQ, and "early access and founder pricing" promise; keep "Pricing" in title; add `#existing-customers` line near top; tag `#waitlist` signups `beta-updates`; drop/replace `pricing-og.png` and frontmatter; edit visible FAQ and JSON-LD together).
- [x] 2.3 Remove `"founder pricing starts at $49/month"` from `plugins/soleur/docs/pages/getting-started.njk` (visible FAQ + JSON-LD), remove priced Offer from `plugins/soleur/docs/_includes/base.njk` SoftwareApplication JSON-LD, and remove the price from `plugins/soleur/docs/llms.txt.njk`.
- [x] 2.4 Update drift-guard pins in `plugins/soleur/test/seo-aeo-drift-guard.test.ts`, `plugins/soleur/test/marketing-content-drift.test.ts`, and `plugins/soleur/docs/scripts/screenshot-gate-routes.json`.
- [ ] 2.5 Run `npm run docs:build`, verify `_site/` grep for `\$49|\$149|\$499|\$95,000` returns zero on price pages, run affected drift-guard suites and screenshot gate, review, ship, merge, and confirm `curl -s https://soleur.ai/pricing/ | grep -c -E '\$(49|149|499)'` prints `0`. (PR `#14036` reviewed, armed in merge queue)

## Phase 3: Wave 1 — Canonical Knowledge Base (`feat-segment-b-icp-mvp-realignment`, PR `#13979`)

- [ ] 3.1 Confirm Wave 0 (`PR #14035`) is merged to `main` and Price takedown (`PR #14036`) is live on `soleur.ai` before merging Wave 1.
- [x] 3.2 Rewrite canonical KB docs to Segment B primary / CaaS Phase 2+ vision / 4-person team + advisors / BSL 1.1 with updated `last_reviewed`:
  - [x] 3.2.1 `knowledge-base/overview/vision.md`
  - [x] 3.2.2 `knowledge-base/marketing/brand-guide.md` (preserve `##` headings and Blog channel-note structure for `blog-audience-contract.test.ts`; add banned-claims list, claim-plus-control rule, and copywriter list)
  - [x] 3.2.3 `knowledge-base/marketing/marketing-strategy.md` and `knowledge-base/marketing/content-strategy.md`
  - [x] 3.2.4 `knowledge-base/marketing/recruitment-messaging-templates.md`
  - [x] 3.2.5 `knowledge-base/product/pricing-strategy.md` and `knowledge-base/product/business-validation.md`
  - [x] 3.2.6 `knowledge-base/product/roadmap.md` (preserve `| Phase N` prefix and `N open, N closed` text; record soft freeze, Linear-plans/GitHub-executes, parked marquee track; rebase before merge and run `roadmap-reconcile.sh`)
  - [x] 3.2.7 `knowledge-base/finance/cost-model.md` and `knowledge-base/product/competitive-intelligence.md`
- [x] 3.3 Update and create sales collateral (after checking how `cron-competitive-analysis.ts` reads battlecards):
  - [x] 3.3.1 Rewrite `knowledge-base/sales/battlecards/tier-0-cursor.md` and add Phase 2+ header notes to `tier-0-anthropic-cowork.md`, `tier-3-nanocorp.md`, `tier-3-notion-ai.md`, `tier-3-paperclip.md`, `tier-3-polsia.md`, `tier-3-tanka.md`.
  - [x] 3.3.2 Create `tier-0-dev-agencies-freelancers.md`, `tier-0-fractional-cto.md`, `tier-0-diy-ai-builders.md`, `tier-0-devin-cofounder.md`.
  - [x] 3.3.3 Create `knowledge-base/sales/segment-b-qualification-scorecard.md` (tagging Skouer and Network Sealant as non-ICP learning exceptions) and `knowledge-base/sales/segment-b-outreach-templates.md` ("do not send before Wave 2b is live").
- [x] 3.4 Create `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md` answering Q4, Q7, Q9, Q10, Q11, Q16 and recording wireframe deviations.
- [x] 3.5 Park scheduled distribution files (`2026-12-07-company-notes-disappear-when-you-rephrase.md`, `2026-12-08-kb-semantic-stage3-hosted-ga.md` -> `status: parked`) and refresh `knowledge-base/marketing/campaign-calendar.md`.
- [x] 3.6 Update `apps/web-platform/server/inngest/functions/cron-competitive-analysis.ts` and its test (new queue rows go to deferred file until Wave 2b; never add public price; follow Segment B tiers; preserve existing pins).
- [x] 3.7 Archive obsolete CaaS artifacts via `git mv` (`knowledge-base/product/research/*`, `knowledge-base/finance/memos/2026-04-19-conversation-slot-economics-cfo-reconsult.md`, `knowledge-base/product/validation/2026-07-07-agent-operated-crm-validation.md`) and update all inbound references outside `archive/`, `plans/`, `specs/`.
- [x] 3.8 External alignment (show diff to operator before each shared-page write): update Notion (`MVP — Segment B`, `Production Readiness Checklist`, `Capabilities`, ICP page, designer workspace alignment pack) and GitHub milestone `Phase 4: Validate + Scale`.
- [ ] 3.9 Run affected suites (`blog-audience-contract.test.ts`, `roadmap-reconcile.sh`, `cron-competitive-analysis` test, KB link/index checks), review (including `soleur:engineering:review:user-impact-reviewer`), verify CI's required `test` check on the pushed head, and ship PR `#13979`.

## Phase 4: Wave 2a — Application Intake Route (`feat-segment-b-wave-2a-apply-intake`, PR `#14040`, live before Wave 2b)

- [x] 4.1 Obtain `soleur:legal:clo` retention period decision and re-verify migration + ADR ordinals across all `refs/remotes/origin/*`. (Recorded in `signoffs.md`: 12 months from `created_at`, `TC_VERSION` 2.6.1 unchanged)
- [x] 4.2 Write failing unit/static tests first: `apps/web-platform/test/api-apply-route.test.ts`, `apps/web-platform/test/migration-200-beta-applications.test.ts`, and `validate-origin` test updates.
- [x] 4.3 Create `apps/web-platform/app/api/apply/apply-form-contract.json`, `apply.ts`, `route.ts` (HTTP exports only, 303 redirects everywhere), and `apps/web-platform/server/ops-notice.ts`.
- [x] 4.4 Update `apps/web-platform/lib/routes.ts`, `apps/web-platform/lib/auth/validate-origin.ts` (`extraOrigins`), `apps/web-platform/app/api/waitlist/waitlist.ts` (`tag` + omit `ip_address`), and `.github/workflows/ci.yml` docs path filter.
- [x] 4.5 Create `apps/web-platform/supabase/migrations/200_beta_applications.sql` + `.down.sql` (provisional ordinal; RLS deny-all, `REVOKE ALL`, `-- LAWFUL_BASIS:` per column, CLO retention comment) and run rolled-back dev Supabase RLS probe saved to `knowledge-base/project/specs/feat-segment-b-icp-mvp-realignment/wave-2a-rls-probe.md`.
- [x] 4.6 Update `docs/legal/{privacy-policy,data-protection-disclosure,gdpr-policy}.md`, `plugins/soleur/docs/pages/legal/{privacy-policy,data-protection-disclosure,gdpr-policy}.md`, `apps/web-platform/lib/legal/legal-doc-shas.ts` (record TC_VERSION assessment in PR body), `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md` (Buttondown LLC AUTO row), and `scripts/encryption-posture-ledger.json`.
- [x] 4.7 Create `ADR-345-beta-application-intake.md` (provisional ordinal) and update `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}` (`betaContact`, `buttondown`, `beta_applications`, edges).
- [ ] 4.8 Run affected tests (`api-apply-route.test.ts`, `migration-200-beta-applications.test.ts`, `validate-origin.test.ts`, `csrf-coverage.test.ts`, `waitlist` tests, `legal-doc-shas-guard.test.ts`, C4 tests + `c4-count-parity.test.sh`), run `soleur:gdpr-gate`, review (`user-impact-reviewer`), verify CI's required `test` check, ship, and verify post-merge `405` + honeypot `303` probes. (PR `#14040` reviewed 12/12 + 4/4 fix verifiers, armed in merge queue)

## Phase 5: Wave 2b — `soleur.ai` Rewrite (new branch, after Wave 2a is live)

- [x] 5.1 Pre-build gates: invoke `soleur:product:design:ux-design-lead` to update `design-partner-application.pen` (error page, simplified not-a-fit page, inline not-a-fit state, expanded pricing column) and `homepage-hero-ai-engineering-department.pen` (CLO-approved hero sub-line + control line) and get operator approval. *(2026-12-12 `soleur:legal:clo` Operator Decision 2 ruling already recorded in `signoffs.md`: enforce Wave 2b conditions C1–C2 on control line. Operator approved the updated wireframes 2026-12-13, commit `963f00fcdc`.)*
- [x] 5.2 Rewrite `plugins/soleur/docs/index.njk`, `pages/pricing.njk`, `pages/about.njk`, `pages/ai-cto.njk`, `pages/vision.njk`, `pages/company-as-a-service.njk`, `pages/agents.njk`, `pages/skills.njk`, `pages/getting-started.njk`, `pages/claude-code-plugins.njk`, `llms.txt.njk`, `_data/{site.json,stats.js,fanoutDemo.js,pillars.js}`, `_includes/{base.njk,page-freshness.njk}`, `eleventy.config.js`, and `README.md`.
- [x] 5.3 Create `pages/apply-received.njk`, `pages/apply-not-a-fit.njk`, `pages/apply-error.njk` (`noindex`, absent from sitemap), and `plugins/soleur/docs/js/apply-form.js`.
- [x] 5.4 Restore content pipeline: add Segment B queue rows to `knowledge-base/marketing/seo-refresh-queue.md`, restore STEP 1b in `cron-content-generator.ts` + test, and lift deferred-only rule in `cron-competitive-analysis.ts`.
- [x] 5.5 Write `plugins/soleur/test/apply-form-contract.test.ts` and `plugins/soleur/test/segment-b-positioning-guard.test.ts` (Guard 1), register with orphan-test linter, exercise every mutation-matrix and harness row (recording results in `guard-1-mutations.md`), and update `seo-aeo-drift-guard.test.ts`, `marketing-content-drift.test.ts`, `fanout-demo-drift.test.ts`, `screenshot-gate-routes.json`, and JSON-LD fixture stub.
- [ ] 5.6 Verify locally: `npm run docs:build`, `check-critical-css-coverage.mjs`, affected docs/guard suites, Playwright JS-on and JS-off E2E + screenshot gate, review (`user-impact-reviewer`), CI's required `test` check, and ship.
- [ ] 5.7 Post-merge: run live honeypot Playwright probe; obtain CLO consent check and create Buttondown draft for existing `pricing-waitlist`/`homepage-waitlist` subscribers (wait for operator go-ahead before sending); verify next content-generator run opens a Segment B article PR that passes Guard 1.
