# Tasks: Retired Positioning Outside Docs Build (#14089, #14002)

Branch: `feat-one-shot-14089-retired-positioning-cleanup`
Plan: `knowledge-base/project/plans/2026-12-14-14089-retired-positioning-outside-docs-plan.md`

## Phase 1: Web-App Billing & Concurrency Capacity Copy (Closes #14002)

- [ ] **1.1** Update `apps/web-platform/components/settings/billing-section.tsx`: replace `"Solo — $49/mo"` with `"Current Plan"` on active/past_due/unpaid accounts (preserving Billing Portal, Invoices, and CancelRetentionModal); replace no-subscription and cancelled `Subscribe`/`Resubscribe` checkout buttons with neutral Beta Program copy + `hello@soleur.ai` (zero dollar amounts); remove unused `handleSubscribe`.
- [ ] **1.2** Update `apps/web-platform/components/concurrency/upgrade-copy.ts`: strip `$149/mo`, `$499/mo`, `Solo`/`Startup`/`Scale`, CaaS multi-department copy, and all 5 broken `/pricing` links; return neutral beta capacity copy (`targetTier: null`, `secondaryLink: null`) across exhaustive `defaultStateCopyFor`; align support email to `mailto:hello@soleur.ai`; point `AT_CAPACITY_BANNER.cta` and `downgradeBannerCopy().cta` to `/dashboard/settings/billing`.
- [ ] **1.3** Update `apps/web-platform/components/concurrency/upgrade-at-capacity-modal.tsx`: replace both hardcoded `mailto:jean@soleur.ai` links with `mailto:hello@soleur.ai` and neutralize `EnterpriseCapBody` copy.
- [ ] **1.4** Mark `knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-conversation-slot.md` as `status: superseded` with top pointer to `#14089` and 2026-12-14 CMO ruling.
- [ ] **1.5** Update unit tests (`apps/web-platform/test/billing-section.test.tsx`, `apps/web-platform/test/billing-section-redirect-latch.test.tsx`, `apps/web-platform/test/upgrade-copy.test.ts`), repointing redirect-latch and ~8s escalation tests to `Manage Subscription` (`subscriptionStatus="active"`).

## Phase 2: CLO Ruling R1 Waitlist Cutover (`waitlist.ts` + `cta-banner.tsx`)

- [ ] **2.1** Update `apps/web-platform/app/api/waitlist/waitlist.ts`: cut over `WAITLIST_TAG` from `"pricing-waitlist"` to `"beta-updates"`, narrow `WaitlistTag` union to exclude `"pricing-waitlist"`, and clean comments/JSDoc.
- [ ] **2.2** Update `apps/web-platform/components/shared/cta-banner.tsx`: set `PRIVACY_POLICY_URL` to `"https://soleur.ai/legal/privacy-policy/"`, update header (`"Your AI Engineering Department"`), label (`"Not ready to apply yet? Get occasional Soleur beta updates."`), button (`"Get beta updates"`, `loadingLabel="Sending"`), and consent copy matching `plugins/soleur/docs/index.njk` verbatim.
- [ ] **2.3** Update `apps/web-platform/test/api-waitlist-subscribe.test.ts` and `apps/web-platform/test/shared-cta-banner-waitlist.test.tsx` to assert `beta-updates`, double opt-in preservation, aligned consent copy, and canonical privacy URL.

## Phase 3: Web-App Metadata, Sibling `AI organization` Copy, and Auth Emails

- [ ] **3.1** Update `apps/web-platform/app/layout.tsx` and `apps/web-platform/app/manifest.ts` descriptions to Segment B (`"Your Soleur dashboard — review engineering output, approve changes, and manage your AI Engineering Department."`).
- [ ] **3.2** Update sibling `AI organization` copy in `apps/web-platform/app/(auth)/signup/page.tsx`, `apps/web-platform/app/(dashboard)/dashboard/page.tsx`, and `apps/web-platform/components/kb/empty-state.tsx`.
- [ ] **3.3** Update `apps/web-platform/supabase/templates/confirmation.html` and `apps/web-platform/supabase/templates/magic-link.html` footers from `your AI organization` to `your AI Engineering Department` while keeping gold/forge-ink/0px branding intact.

## Phase 4: Plugin Manifests, READMEs, and `sync-readme-counts.sh`

- [ ] **4.1** Update `plugins/soleur/.claude-plugin/plugin.json`, `plugins/soleur/.antigravity-plugin/plugin.json`, `plugins/soleur/.codex-plugin/plugin.json`, and `plugins/soleur/.devin-plugin/plugin.json` descriptions, keywords (remove `"company-as-a-service"`, add `"ai-cto"`, `"ai-engineering"`), and Codex/Antigravity `interface` strings.
- [ ] **4.2** Update `.claude-plugin/marketplace.json` and `infra/github/soleur-marketplace-manifest.json` descriptions in Segment B voice while keeping all `scripts/marketplace-manifest-validate.sh` invariants intact.
- [ ] **4.3** Update `README.md` (remove line 7 CaaS intro line, reword line 16 keeping `**NN agents**, **N commands**, and **NN skills**`, rename `## Your AI Organization`), `plugins/soleur/README.md` (reword line 3), and `scripts/sync-readme-counts.sh` (remove retired `root README intro line` rule and unused `build_domain_list`/`DOMAIN_LIST`). Verify `bash scripts/sync-readme-counts.sh --check` passes.

## Phase 5: Public Profile Banners & Guard 1 Off-Site Extension

- [ ] **5.1** Update `knowledge-base/product/design/brand/brand-x-banner.pen` and `knowledge-base/product/design/brand/brand-linkedin-cover.pen` with Segment B headline (`"Your AI Engineering Department."`) and sub-line (`"AI CTO for SaaS Founders · You Approve Every Change"`).
- [ ] **5.2** Deterministically render `plugins/soleur/docs/images/x-banner-1500x500.png` (`1500x500`) and `plugins/soleur/docs/images/linkedin-cover-1128x191.png` (`1128x191`) offline via headless Chromium + committed local `.woff2` fonts; verify exact pixel dimensions and visually inspect both PNGs.
- [ ] **5.3** Update `knowledge-base/marketing/brand-guide.md` lines 369 and 383 to reflect the refreshed Segment B banner copy.
- [ ] **5.4** Extend `plugins/soleur/test/segment-b-positioning-guard.test.ts` (Guard 1) with `scanOffSiteSources`, live identity/floor assertions, and synthetic mutation harness tests covering all 4 Guard Contract mutation rows; register newly-scanned paths in `AFFECTED_PLUGINS_SOLEUR_PATHS` (`scripts/lib/test-affected-paths.sh`).
- [ ] **5.5** Run full verification: Guard 1 Bun suite, all touched web-platform Vitest suites, `tsc --noEmit`, `sync-readme-counts.sh --check`, `marketplace-manifest-validate.sh`, and acceptance grep sweeps.
