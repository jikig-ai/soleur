---
title: "fix: clean up retired positioning outside docs build, cut over waitlist tag, and extend Guard 1"
type: fix
date: 2026-12-14
slug: 14089-retired-positioning-outside-docs
branch: feat-one-shot-14089-retired-positioning-cleanup
issue: 14089
closes: [14089, 14002]
priority: p2-medium
domain: marketing, engineering, legal
brand_survival_threshold: aggregate pattern
---

# fix: clean up retired positioning outside docs build, cut over waitlist tag, and extend Guard 1

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** Premise Validation, Mechanism Minimality, Off-Site Positioning Inventory, Test Compatibility Audit, Guard Contract, Observability, GDPR Gate, Domain Review, Implementation Phases
**Key improvements discovered during deepening:**
1. **CI blocker prevented (`scripts/sync-readme-counts.sh`):** Line 131–134 of `scripts/sync-readme-counts.sh` enforces and overwrites `README.md` line 7 (`"70 agents across engineering, finance, ..."`), gated by CI job `readme-counts`. Updating `README.md` without removing that intro-line rule from `scripts/sync-readme-counts.sh` would immediately fail CI.
2. **Sibling harness manifests & plugin README:** Structural repo sweep found four additional files carrying the exact retired `"A full AI organization across..."` description and `"company-as-a-service"` keyword (`plugins/soleur/.antigravity-plugin/plugin.json`, `.codex-plugin/plugin.json`, `.devin-plugin/plugin.json`, and `plugins/soleur/README.md`).
3. **Sibling `AI organization` web-app surfaces:** Dry-run of the off-site Guard 1 regex over `apps/web-platform/{app,components}` surfaced three additional user-facing `"AI organization"` strings (`app/(auth)/signup/page.tsx`, `app/(dashboard)/dashboard/page.tsx`, `components/kb/empty-state.tsx`) plus two hardcoded `mailto:jean@soleur.ai` links in `upgrade-at-capacity-modal.tsx`.
4. **Redirect-latch test preservation:** Removing `Subscribe` / `Resubscribe` from `billing-section.tsx` breaks three tests in `billing-section-redirect-latch.test.tsx` that clicked `Subscribe` to test the redirect latch and ~8s escalation; repointing them to `Manage Subscription` (`subscriptionStatus="active"`) preserves 100% of the latch/escalation coverage on the live portal path.
5. **Compile-time enforcement of CLO Ruling R1:** Narrowing `WaitlistTag` in `apps/web-platform/app/api/waitlist/waitlist.ts` to drop `"pricing-waitlist"` makes any future write to the retired Buttondown tag a TypeScript compile error (`tsc --noEmit`), backed by Guard 1's source scan.
6. **Affected-paths wiring for Guard 1:** Registering `apps/web-platform/app/`, `apps/web-platform/components/`, `apps/web-platform/supabase/templates/`, and `infra/github/soleur-marketplace-manifest.json` in `AFFECTED_PLUGINS_SOLEUR_PATHS` (`scripts/lib/test-affected-paths.sh`) ensures `--affected` runs always execute Guard 1 on future off-site edits.
7. **Offline deterministic banner regeneration:** Both `plugins/soleur/docs/fonts/cormorant-garamond-500.woff2` and `inter.woff2` are committed in-repo and `/usr/bin/chromium` is installed, allowing crisp, pixel-exact regeneration of `x-banner-1500x500.png` (1500×500) and `linkedin-cover-1128x191.png` (1128×191) alongside their source `.pen` files (`brand-x-banner.pen`, `brand-linkedin-cover.pen`).

## Overview

PR #14082 (Wave 2b) and PR #14128 moved the public website (`soleur.ai`) and legal corpus to Segment B positioning (*Your AI Engineering Department*, led by a persistent AI CTO, zero public prices during beta). However, user-facing copy outside the Eleventy docs build still exposes retired `$49/$149/$499` tier prices, broken `/pricing` links (`#14002`), `"company-as-a-service"` / `"AI organization"` copy, legacy CaaS social banners, and a live Buttondown writer (`cta-banner.tsx` → `POST /api/waitlist` `WAITLIST_TAG = "pricing-waitlist"`) whose cutover is mandated by CLO Binding Ruling R1 (`#14128` / `#14091`) prior to the 2027-01-15 Condition 6 purge.

This plan cleans every off-site surface in one atomic PR, aligns every companion test and count-sync script, regenerates the two public profile banners from updated `.pen` sources, and extends Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`) to fail if retired prices, `company-as-a-service`, `pricing-waitlist`, broken `/pricing` links, or `"AI organization"` copy reappear in `apps/web-platform/{app,components}`, Supabase auth templates, plugin/marketplace manifests, or READMEs.

## Stack Skills

- `soleur:nextjs-react`
- `soleur:typescript-node`
- `soleur:gdpr-gate`

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified via `gh issue view`:**
  - `#14089` — `OPEN` (no closing PRs). Primary target.
  - `#14002` — `OPEN` (no closing PRs). Folded in cleanly (`upgrade-copy.ts` removes all 5 broken `/pricing` links).
  - `#13980` — `OPEN` (parent Segment B realignment program). Referenced via `Ref #13980`.
  - `#14091` — `OPEN` (Wave 2b post-merge obligations; Buttondown draft + Condition 6 purge by 2027-01-15). Prerequisite (1) of `compliance-posture.md` row `#14091 / #14089` is discharged when `#14089` merges; purge itself remains tracked in `#14091`.
  - `#14128` — `MERGED` (TC_VERSION `2.6.2`, CLO Ruling R1 recorded).
- **Collision pre-check (`collision-precheck.sh`):**
  - `#14089` matched only draft PR `#14160` (`headRefName: feat-one-shot-14089-retired-positioning-cleanup`), which is THIS branch's own draft PR. Zero foreign collisions.
  - `#14002` returned zero collisions (`exit=0`).
- **Cited paths verified at HEAD:**
  - Confirmed `apps/web-platform/components/shared/cta-banner.tsx` (not `components/blog/cta-banner.tsx`).
  - Confirmed all 12 cited files exist and still carry the exact retired strings reported in `#14089` and `#14002`.
  - Confirmed `apps/web-platform/app/pricing` does not exist (the 5 `/pricing` links in `upgrade-copy.ts` are genuine 404s on `app.soleur.ai`).
- **ADR corpus checked:**
  - `ADR-345` (`beta-application-intake.md`): defines `beta-updates`, `beta-applicant`, `regulated-waitlist` Buttondown tags and `subscribeToWaitlist` in `apps/web-platform/app/api/waitlist/waitlist.ts`. Cutting over `WAITLIST_TAG` to `"beta-updates"` aligns directly with ADR-345.
  - `ADR-182` (`keyless-manifests-and-a-dedicated-marketplace-source.md`): `infra/github/soleur-marketplace-manifest.json` must remain keyless with `.name = "soleur-marketplace"`, single `.plugins[0]` entry, and `git-subdir` source (`scripts/marketplace-manifest-validate.sh`).
  - `ADR-242` (`test-affected-paths.sh`): adding newly-scanned off-site paths to `AFFECTED_PLUGINS_SOLEUR_PATHS` ensures Guard 1 runs under `--affected` mode when those paths change.

### Property List & Cut List (Phase 0.6b Mechanism Minimality)

**Property List:**
1. Zero signed-in beta testers see retired tier prices (`$49/mo`, `$149/mo`, `$499/mo`), retired tier names (`Solo`, `Startup`, `Scale`), self-serve checkout buttons, or 404 `/pricing` links on billing settings or at-capacity modals/banners, while grandfathered Stripe accounts retain Billing Portal & Invoice access.
2. Zero live code paths write to Buttondown tag `"pricing-waitlist"`; shared-document banner visitors opt into `"beta-updates"` with GDPR Art. 5(1)(b)/6(1)(a)/13 aligned consent copy and the canonical `https://soleur.ai/legal/privacy-policy/` link.
3. Zero off-site public metadata, plugin/marketplace manifests, READMEs, auth email templates, or social profile banners carry retired CaaS positioning (`company-as-a-service`, `full AI organization`, `70 agents across engineering, finance, ...`, `Build a Billion-Dollar Company. Alone.`, `60+ Agents · 8 Departments · 1 Founder`).
4. Automated CI guard (Guard 1) fails immediately if any retired tier price, `company-as-a-service`, `pricing-waitlist`, broken `/pricing` link, or `"AI organization"` copy reappears across `apps/web-platform/{app,components}`, `apps/web-platform/supabase/templates`, plugin/marketplace manifests, or READMEs.

**Cut List (mechanisms rejected before implementation):**
- *New runtime feature flag for self-serve billing checkout* → Property 1 → Cut: CMO ruled neutral Beta Program copy directly; adding a Flagsmith flag + Doppler env mirror + `server.ts` wiring for retired tier checkout is YAGNI (existing `POST /api/checkout` route stays untouched for Wave 3 billing; no new flag needed).
- *Separate sibling test file importing from `segment-b-positioning-guard.test.ts`* → Property 4 → Cut: Importing a `.test.ts` file executes top-level `describe`/`beforeAll` hooks in Bun; extending `segment-b-positioning-guard.test.ts` directly reuses `PRICE_RULES`, `CAAS_ANY`, and `scanSentences` with zero duplication.
- *Editing `docs/legal/*.md` in this PR* → Property 2 → Cut: PR `#14128` already disclosed `beta-updates` as active and qualified `pricing-waitlist` as pending `#14089` cutover prior to the 2027-01-15 Condition 6 purge (`#14091`). Editing `docs/legal/` now would trigger an unnecessary `TC_VERSION` bump before the subscriber purge actually runs.

### Relevant Files & Institutional Learnings

- `knowledge-base/marketing/brand-guide.md` (§Positioning, §Claim-Plus-Control Rule & Banned Claims, §Profile Banner, §LinkedIn Company Page) — authoritative Segment B voice and banned-claims list.
- `plugins/soleur/docs/index.njk` (lines 71–89) — canonical `beta-updates` consent notice verbatim: `"Occasional Soleur beta updates by email. Unsubscribe any time. Sent through Buttondown. Privacy Policy."` linking `/legal/privacy-policy/`.
- `scripts/sync-readme-counts.sh` (lines 130–141) — CI job `readme-counts` checks `README.md` intro line and `"What is Soleur?"` line plus `plugins/soleur/README.md` tables; must be updated alongside `README.md` (`knowledge-base/project/learnings/2026-04-02-readme-count-sync-automation.md`).
- `knowledge-base/project/learnings/2026-03-10-x-banner-session-error-prevention.md` — banner typography 1% sizing rule (primary headline 12–16% height, secondary 8–12%, tertiary 4–6%), safe zones (center 60% width / 80% height), and offline font verification (`plugins/soleur/docs/fonts/{cormorant-garamond-500,inter}.woff2` are already committed).
- `knowledge-base/project/learnings/workflow-patterns/2026-12-11-segment-b-pivot-cross-workspace-contradictions-and-playwright-auth.md` — cross-surface positioning contradictions caught by structural sweeps rather than spot checks.

### Test Compatibility Audit (All Existing Tests Pinned Against Target Files)

| Test file | Pinned assertions affected | Required update |
|---|---|---|
| `apps/web-platform/test/billing-section.test.tsx` | Asserts `/Solo/`, `/\$49\/mo/`, `Subscribe` button, `Resubscribe` button | Assert `"Current Plan"` (not `Solo`/`$49/mo`), neutral Beta Program empty/cancelled states with `hello@soleur.ai`, zero `Subscribe`/`Resubscribe` buttons |
| `apps/web-platform/test/billing-section-redirect-latch.test.tsx` | 3 tests click `Subscribe` on `subscriptionStatus: null` | Switch those 3 tests to `subscriptionStatus="active"` clicking `Manage Subscription` (mocking `/api/billing/invoices`), preserving 100% redirect-latch + ~8s escalation coverage |
| `apps/web-platform/test/upgrade-copy.test.ts` | Asserts `"Upgrade to Startup — $149/mo"`, `"Upgrade to Scale — $499/mo"`, `targetTier: "startup"/"scale"`, `href: "/pricing"`, `"Solo"` | Update to assert neutral beta capacity copy, `targetTier: null`, zero `$149/$499`, `mailto:hello@soleur.ai`, `cta.href === "/dashboard/settings/billing"` |
| `apps/web-platform/test/api-waitlist-subscribe.test.ts` | Asserts `tags: ["pricing-waitlist"]` (lines 118, 147) and `test.each` includes `"pricing-waitlist"` (line 480) | Update default tag assertions to `["beta-updates"]`; narrow `test.each` to `["beta-updates", "beta-applicant", "regulated-waitlist"]` |
| `apps/web-platform/test/shared-cta-banner-waitlist.test.tsx` | Asserts button `^join$`, `joining`, `/no spam. we email you once/i`, `soleur.ai/pages/legal/privacy-policy.html` | Update to `Get beta updates`, `Sending`, `/occasional soleur beta updates by email/i`, `https://soleur.ai/legal/privacy-policy/`, and Segment B header `"Your AI Engineering Department"` |
| `apps/web-platform/test/email-brand-compliance.test.ts` | Asserts gold `#C9A962`, forge-ink `#1A1612`, `border-radius: 0`, `{{ .ConfirmationURL }}` on `confirmation.html` & `magic-link.html` | Compatible unchanged (verify GREEN) |
| `scripts/marketplace-manifest-validate.sh` + `.test.sh` | Asserts `.name`, `.owner`, `.plugins.length === 1`, no `version`, `git-subdir` on `infra/github/soleur-marketplace-manifest.json` | Compatible unchanged (verify GREEN) |
| `plugins/soleur/test/{codex-plugin,devin-plugin,components,marketing-content-drift}.test.ts` | None pin retired `"company-as-a-service"` or `"AI organization"` text | Compatible unchanged (verify GREEN) |

### GDPR / Compliance Gate Advisory (`soleur:gdpr-gate`, Phase 2.7)

> **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

Ran `gdpr-gate.sh` over planned paths (`6 examined, 1 matched`: `apps/web-platform/app/api/waitlist/waitlist.ts`) and evaluated all 5 mandatory v1 checks + `legal-consent.md` (LC-01..LC-05):
- `GDPR-Art-6`: **0 findings.** Lawful basis remains Art. 6(1)(a) double opt-in consent (`type` omitted in `waitlist.ts` payload, pinned by `api-waitlist-subscribe.test.ts`). Cutover from `"pricing-waitlist"` to `"beta-updates"` with matching consent text cures the CLO Ruling R1 Art. 5(1)(b)/6(1)(a) mismatch.
- `GDPR-Art-5e` / `GDPR-Art-17` / `GDPR-Art-17-caller`: **0 findings.** No schema migrations, no new tables, no new FKs.
- `GDPR-Chapter-V`: **0 findings.** Buttondown is already disclosed under EU SCCs Module 2 with active tag `beta-updates` in `docs/legal/` and `compliance-posture.md` (PR `#14128`).
- `GDPR-Art-9`: **0 Critical findings.** Email address only; no special-category data.
- `LC-01..LC-05`: **0 findings.** `localStorage` writes only `"1"` after confirmed 2xx submit (never email); consent is optional, standalone, names purpose, processor (Buttondown), one-click withdrawal (`"Unsubscribe any time"`), and links canonical `https://soleur.ai/legal/privacy-policy/`.

## Proposed Solution & Implementation Phases

### Phase 1: Web-App Billing & Concurrency Capacity Copy (CMO Ruling + `#14002`)

1. **`apps/web-platform/components/settings/billing-section.tsx`**
   - Grandfathered `active` / `past_due` / `unpaid` branch: replace `"Solo — $49/mo"` with `"Current Plan"`. Preserve status badge, billing period end, `Manage Subscription`, `Cancel Subscription`, `Reactivate`, `Update Payment Method`, `Resolve Payment`, Invoices list, and `CancelRetentionModal`.
   - No-subscription (`!isActive && !isCancelled && !isPastDue && !isUnpaid`) branch: replace `"No active subscription"` + `"Subscribe to access the full Soleur platform."` + `Subscribe` button with neutral Beta Program copy (zero dollar amounts, zero self-serve checkout CTA):
     - Heading/label: `"Beta Program"`
     - Body: `"Your account is enrolled in the Soleur beta. Commercial terms are agreed directly with each beta partner — email hello@soleur.ai if you have billing or plan questions."` (with `<a href="mailto:hello@soleur.ai">hello@soleur.ai</a>`).
   - Cancelled (`isCancelled`) branch: keep `"Your subscription ended{formattedPeriodEnd ? \` on ${formattedPeriodEnd}\` : \"\"}."` and replace `Resubscribe` button with neutral beta contact copy pointing to `mailto:hello@soleur.ai` (zero dollar amounts, zero self-serve checkout CTA).
   - Remove unused `handleSubscribe` helper so no dead checkout trigger remains in `BillingSection`.

2. **`apps/web-platform/components/concurrency/upgrade-copy.ts`**
   - Update comment header to note supersession of pre-Segment-B pricing copy (`#14089` / 2026-12-14 CMO ruling).
   - `defaultStateCopyFor(tier, cap)`: preserve the exhaustive `switch (tier)` (`const _exhaustive: never = tier;`) for type safety while returning neutral Segment B beta capacity copy across every branch with `targetTier: null` and `secondaryLink: null`:
     - `title`: `cap === 1 ? "Your conversation is working." : cap === 2 ? "Both conversations are working." : \`All ${cap} of your conversations are working.\``
     - `subhead`: `"Your beta workspace currently runs up to ${cap} ${cap === 1 ? "conversation" : "conversations"} in parallel. Existing work will finish normally — if you need more parallel capacity, email our team and we'll adjust your quota."`
     - `primaryCtaLabel`: `"Email us for more capacity"`
     - `targetTier`: `null`
     - `secondaryLink`: `null`
   - `ERROR_COPY.secondaryLink.href`: change `"mailto:jean@soleur.ai"` → `"mailto:hello@soleur.ai"`.
   - `adminOverrideCopy(cap)`: change `primaryCtaHref` `"mailto:jean@soleur.ai"` → `"mailto:hello@soleur.ai"`.
   - `AT_CAPACITY_BANNER`: `{ message: "Active conversations are running at your workspace's parallel capacity.", cta: { label: "Billing settings", href: "/dashboard/settings/billing" } }` (removes broken `/pricing` link and retired `"per plan — see pricing"` copy).
   - `downgradeBannerCopy(_newTier)`: `{ message: "Your parallel conversation capacity has been updated. Running conversations will finish; new ones start as soon as there's room.", cta: { label: "Billing settings", href: "/dashboard/settings/billing" } }` (removes retired `"Solo"`/`"Startup"`/`"Scale"` display and broken `/pricing` link).

3. **`apps/web-platform/components/concurrency/upgrade-at-capacity-modal.tsx`**
   - Replace both hardcoded `"mailto:jean@soleur.ai"` hrefs (default `targetTier === null` branch and `EnterpriseCapBody`) with `"mailto:hello@soleur.ai"`.
   - Update `EnterpriseCapBody` copy to neutral custom-quota wording without `"Enterprise contract"` if triggered (`"Your workspace is at its current parallel ceiling. Reach out and we'll size a custom quota against your usage."` + `"Email us for a custom quota"`).

4. **`knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-conversation-slot.md`**
   - Update frontmatter `status: superseded` and add a concise supersession notice at the top citing `#14089` and the 2026-12-14 CMO ruling (preserving historical artifact integrity without presenting retired `$149/$499` tiers or `/pricing` links as active truth).

5. **Unit tests (`billing-section.test.tsx`, `billing-section-redirect-latch.test.tsx`, `upgrade-copy.test.ts`)**
   - Update assertions per the Test Compatibility Audit table above.

### Phase 2: CLO Ruling R1 Waitlist Cutover (`waitlist.ts` + `cta-banner.tsx`)

1. **`apps/web-platform/app/api/waitlist/waitlist.ts`**
   - Change `export const WAITLIST_TAG = "beta-updates";` (was `"pricing-waitlist"`).
   - Narrow `export type WaitlistTag = "beta-updates" | "beta-applicant" | "regulated-waitlist";` (removing `"pricing-waitlist"` so TypeScript refuses any future write to the retired tag).
   - Update module comments and JSDoc to reference `"beta-updates"` (Art. 30 PA-6) with zero remaining `"pricing-waitlist"` references.

2. **`apps/web-platform/components/shared/cta-banner.tsx`**
   - `PRIVACY_POLICY_URL`: `"https://soleur.ai/legal/privacy-policy/"` (replaces legacy `.html` URL).
   - Header: `Built with <span className="font-medium text-soleur-accent-gold-fg">Soleur</span> — Your AI Engineering Department.`
   - Label (`htmlFor="waitlist-email"`): `"Not ready to apply yet? Get occasional Soleur beta updates."`
   - Button: label `"Get beta updates"`, `loadingLabel="Sending"`.
   - Consent line (verbatim match with `plugins/soleur/docs/index.njk:86`): `Occasional Soleur beta updates by email. Unsubscribe any time. Sent through Buttondown. <a href={PRIVACY_POLICY_URL} className="text-soleur-accent-gold-fg underline">Privacy Policy</a>.`
   - Keep `JOINED_KEY = "soleur:shared:waitlist-joined"` and double-opt-in success message (`"You're on the list ✓ — check your inbox to confirm."`) unchanged so returning visitors who already subscribed remain suppressed cleanly.

3. **Unit tests (`api-waitlist-subscribe.test.ts`, `shared-cta-banner-waitlist.test.tsx`)**
   - Update assertions per the Test Compatibility Audit table above, plus add an explicit assertion on `cta-banner.tsx` verifying the canonical `https://soleur.ai/legal/privacy-policy/` href and aligned consent copy.

### Phase 3: Web-App Metadata, Sibling `AI organization` Copy, and Supabase Auth Emails

1. **`apps/web-platform/app/layout.tsx`** & **`apps/web-platform/app/manifest.ts`**
   - Update `description` to `"Your Soleur dashboard — review engineering output, approve changes, and manage your AI Engineering Department."`

2. **Sibling `AI organization` web-app surfaces:**
   - `apps/web-platform/app/(auth)/signup/page.tsx`: `"Get started with Soleur — your AI Engineering Department"`
   - `apps/web-platform/app/(dashboard)/dashboard/page.tsx`: H1 `"Tell your AI CTO what you're building."` and subtitle `"Describe what you want to ship or fix and your AI Engineering Department will get to work."`
   - `apps/web-platform/components/kb/empty-state.tsx`: `"Start a conversation and your AI Engineering Department gets to work — producing plans, architecture notes, and fixes that appear here automatically."`

3. **`apps/web-platform/supabase/templates/confirmation.html`** & **`apps/web-platform/supabase/templates/magic-link.html`**
   - Replace `Soleur &mdash; your AI organization<br>` with `Soleur &mdash; your AI Engineering Department<br>`. Keep all gold/forge-ink/0px-corner styling intact.

### Phase 4: Plugin Manifests, READMEs, and `scripts/sync-readme-counts.sh`

1. **All 6 plugin & marketplace manifests:**
   - `plugins/soleur/.claude-plugin/plugin.json`: Segment B `description` (`"Your AI Engineering Department — an AI CTO and specialized engineering workflows with compounding git-tracked memory, plus optional multi-domain specialists."`); replace `"company-as-a-service"` keyword with `"ai-cto"` and `"ai-engineering"`.
   - `plugins/soleur/.antigravity-plugin/plugin.json`, `plugins/soleur/.codex-plugin/plugin.json`, `plugins/soleur/.devin-plugin/plugin.json`: Same Segment B `description`, remove `"company-as-a-service"` from `keywords` (add `"ai-cto"`, `"ai-engineering"`), and update `interface.shortDescription` (`"Your AI Engineering Department, with compounding project memory"`) and `interface.defaultPrompt[2]` (`"Help me ship and maintain my SaaS with Soleur"`) on Antigravity & Codex manifests.
   - `.claude-plugin/marketplace.json`: Top-level `description` → `"Soleur plugin marketplace. Provides the Soleur AI Engineering Department plugin for Claude Code."`; `plugins[0].description` → `"Your AI Engineering Department — an AI CTO, engineering agents, skills, and MCP servers with compounding git-tracked memory. Includes soleur:ux-audit for recurring live-UI UX review."`
   - `infra/github/soleur-marketplace-manifest.json`: `plugins[0].description` → `"Your AI Engineering Department — an AI CTO, engineering agents, skills, and MCP servers with compounding git-tracked memory."` Preserve every field asserted by `scripts/marketplace-manifest-validate.sh`.

2. **`README.md`, `plugins/soleur/README.md`, and `scripts/sync-readme-counts.sh`:**
   - `README.md`: Remove line 7 (`"70 agents across engineering, finance, legal, marketing, operations, product, sales, and support -- compounding your company knowledge with every session."`); update line 16 to `"Soleur's self-hosted plugin bundles **70 agents**, **4 commands**, and **114 skills** — led by engineering workflows with optional specialists across other company functions — compounding your project knowledge with every session."`; rename line 252 `## Your AI Organization` → `## Specialist Domains (Self-Hosted Plugin)`.
   - `plugins/soleur/README.md`: Rewrite line 3 to `"Your AI Engineering Department — self-hosted multi-agent plugin with compounding project memory and optional cross-functional specialists."`
   - `scripts/sync-readme-counts.sh`: Remove the retired `root README intro line` (`^[0-9]+ agents across`) check/sed block and unused `build_domain_list`/`DOMAIN_LIST` function/variable; keep syncing `README.md` `"What is Soleur?"` counts and all `plugins/soleur/README.md` table + domain counts. Verify `bash scripts/sync-readme-counts.sh --check` exits `0`.

### Phase 5: Public Profile Banners & Guard 1 Off-Site Extension

1. **Banner `.pen` sources & regenerated PNGs:**
   - Update `knowledge-base/product/design/brand/brand-x-banner.pen` (1500×500) and `knowledge-base/product/design/brand/brand-linkedin-cover.pen` (2256×382 2× canvas) with Segment B copy:
     - Wordmark (X banner only): `S O L E U R` (Inter 500, `#C9A962`, 52px, letter-spacing 4)
     - Headline: `Your AI Engineering Department.` (Cormorant Garamond 500, `#FFFFFF`, 76px on X / 72px on LinkedIn)
     - Divider: `#C9A962` at 0.4 opacity
     - Sub-line: `AI CTO for SaaS Founders · You Approve Every Change` (Inter 500, `#A3A3A3`, 26px on X / 30px on LinkedIn)
   - Render `plugins/soleur/docs/images/x-banner-1500x500.png` (exact `1500x500`) and `plugins/soleur/docs/images/linkedin-cover-1128x191.png` (exact `1128x191`) offline via headless `/usr/bin/chromium` using committed local `.woff2` fonts (`plugins/soleur/docs/fonts/cormorant-garamond-500.woff2` and `inter.woff2`) and zero network calls. Verify exact dimensions (`file` / `identify`) and visually inspect both rendered PNGs via `read_file`.
   - Update `knowledge-base/marketing/brand-guide.md` lines 369 and 383 to reflect the refreshed Segment B banner copy.

2. **Extend Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`) + `scripts/lib/test-affected-paths.sh`:**
   - Add `scanOffSiteSources(root = REPO_ROOT)` exporting structured `{ scanned: string[]; violations: Violation[] }` covering the structural assembly defined in `## Guard Contract` below.
   - Add live guard tests (`non-vacuous floor + identity checks`, `zero off-site positioning violations`) and synthetic temp-dir mutation harness tests proving every rule + dispatch floor + second-member check goes RED.
   - Register `apps/web-platform/app/`, `apps/web-platform/components/`, `apps/web-platform/supabase/templates/`, and `infra/github/soleur-marketplace-manifest.json` in `AFFECTED_PLUGINS_SOLEUR_PATHS` (`scripts/lib/test-affected-paths.sh`) so `--affected` mode selects Guard 1 on any future edit to those directories/files.

## Files to Edit

- `apps/web-platform/components/settings/billing-section.tsx`
- `apps/web-platform/components/concurrency/upgrade-copy.ts`
- `apps/web-platform/components/concurrency/upgrade-at-capacity-modal.tsx`
- `apps/web-platform/app/api/waitlist/waitlist.ts`
- `apps/web-platform/components/shared/cta-banner.tsx`
- `apps/web-platform/app/layout.tsx`
- `apps/web-platform/app/manifest.ts`
- `apps/web-platform/app/(auth)/signup/page.tsx`
- `apps/web-platform/app/(dashboard)/dashboard/page.tsx`
- `apps/web-platform/components/kb/empty-state.tsx`
- `apps/web-platform/supabase/templates/confirmation.html`
- `apps/web-platform/supabase/templates/magic-link.html`
- `apps/web-platform/test/billing-section.test.tsx`
- `apps/web-platform/test/billing-section-redirect-latch.test.tsx`
- `apps/web-platform/test/upgrade-copy.test.ts`
- `apps/web-platform/test/api-waitlist-subscribe.test.ts`
- `apps/web-platform/test/shared-cta-banner-waitlist.test.tsx`
- `plugins/soleur/.claude-plugin/plugin.json`
- `plugins/soleur/.antigravity-plugin/plugin.json`
- `plugins/soleur/.codex-plugin/plugin.json`
- `plugins/soleur/.devin-plugin/plugin.json`
- `.claude-plugin/marketplace.json`
- `infra/github/soleur-marketplace-manifest.json`
- `README.md`
- `plugins/soleur/README.md`
- `scripts/sync-readme-counts.sh`
- `knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-conversation-slot.md`
- `knowledge-base/marketing/brand-guide.md`
- `knowledge-base/product/design/brand/brand-x-banner.pen`
- `knowledge-base/product/design/brand/brand-linkedin-cover.pen`
- `plugins/soleur/docs/images/x-banner-1500x500.png`
- `plugins/soleur/docs/images/linkedin-cover-1128x191.png`
- `plugins/soleur/test/segment-b-positioning-guard.test.ts`
- `scripts/lib/test-affected-paths.sh`

## Files to Create

None (all deliverables edit existing files and extend Guard 1 in place).

## Open Code-Review Overlap

Checked open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) against every planned file:
- `#3564` (*review: establish Core Web Vitals infrastructure for apps/web-platform*) — touches `layout.tsx`. **Disposition: Acknowledge.** Unrelated telemetry/CWV infrastructure; our edit only updates `metadata.description`.
- `#2197` (*refactor(billing): SubscriptionStatus type + hoist single-instance throttle doc + Sentry breadcrumb UUID policy*) — touches `billing-section.tsx` / billing types. **Disposition: Acknowledge.** Unrelated type refactor; remains open for its own cycle.
- `#2194` (*refactor(dashboard): decompose DashboardLayout into hooks and subcomponents*) — unrelated layout refactor. **Disposition: Acknowledge.**
- `#2193` (*refactor(billing): unify past_due and unpaid banners into shared component*) — touches `billing-section.tsx`. **Disposition: Acknowledge.** Unrelated UI deduplication; our edit keeps `past_due` and `unpaid` banners untouched and only updates copy/CTA branches.

## User-Brand Impact

- **If this lands broken, the user experiences:** A signed-in beta tester opening Billing Settings or hitting conversation capacity sees retired `$49/$149/$499` tier prices and clicks a dead 404 `/pricing` link; a shared-document visitor submitting their email is tagged into retired Buttondown bucket `pricing-waitlist` under stale early-access consent copy and a legacy `.html` privacy link; or a grandfathered Stripe subscriber loses access to Billing Portal / Invoices if the active branch is broken.
- **If this leaks, the user's data / consent posture is exposed via:** Unaligned GDPR Art. 5(1)(b) / Art. 6(1)(a) marketing collection if `/api/waitlist` continues tagging signups into `"pricing-waitlist"` (which is scheduled for Condition 6 purge on 2027-01-15) or if `subscribeToWaitlist` accidentally sends `type` and bypasses Buttondown double opt-in.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Showing retired `$49/$149/$499` prices, broken `/pricing` 404 links, and stale CaaS positioning erodes founder trust across the beta cohort and leaves an open CLO R1 consent-tag mismatch prior to the 2027-01-15 purge, but does not expose customer secrets, credentials, or private tenant data on a single-user breach vector (double opt-in and same-origin/rate-limit controls remain intact).

## Observability

```yaml
liveness_signal:
  what: "POST /api/waitlist route availability (HTTP 405 on GET confirms route mounted and public bypass intact) and Guard 1 CI check (bun test plugins/soleur/test/segment-b-positioning-guard.test.ts)"
  cadence: "per-PR and merge-queue CI run for Guard 1; continuous serving on app.soleur.ai for /api/waitlist"
  alert_target: "Sentry web-platform project (warnSilentFallback feature=waitlist-subscribe) and GitHub Actions CI required status check (test)"
  configured_in: "apps/web-platform/app/api/waitlist/route.ts:POST and .github/workflows/ci.yml"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (apps/web-platform/server/observability.ts warnSilentFallback)"
  fail_loud: "POST /api/waitlist returns HTTP 502 {error: \"upstream_unavailable\"} and emits warnSilentFallback({ feature: \"waitlist-subscribe\", op: \"subscribe\" }) on Buttondown failure or missing BUTTONDOWN_API_KEY; BillingSection renders role=\"alert\" on /api/billing/portal error"

failure_modes:
  - mode: "Buttondown rejects tag beta-updates or BUTTONDOWN_API_KEY missing/expired"
    detection: "Sentry issue tagged feature=waitlist-subscribe op=subscribe + HTTP 502 response on POST /api/waitlist (Layer 1: route.ts:79 warnSilentFallback; Layer 2: pino log waitlist-subscribe)"
    alert_route: "Sentry web-platform alert channel (operator email)"
  - mode: "Retired tier price, CaaS copy, broken /pricing href, or pricing-waitlist tag reintroduced in web-app, manifests, templates, or README"
    detection: "Guard 1 off-site source scanner fails CI (plugins/soleur/test/segment-b-positioning-guard.test.ts) on PR and merge queue"
    alert_route: "GitHub PR required check failure blocking merge"
  - mode: "README component count sync drifts after README.md edit"
    detection: "CI job readme-counts (bash scripts/sync-readme-counts.sh --check) exits 1"
    alert_route: "GitHub PR required check failure blocking merge"

logs:
  where: "Structured pino JSON logs on web-platform container stdout (child logger waitlist-subscribe; status codes only, zero email/IP PII)"
  retention: "Docker container log rotation on web host + Sentry event retention (30 days)"

discoverability_test:
  command: curl -sS --max-time 5 -o /dev/null -w '%{http_code}\n' -X GET https://app.soleur.ai/api/waitlist
  expected_output: "405"
```

## Guard Contract

### Guard 1 — Off-Site Segment B Positioning Guard

**Property.** No tracked source file under `apps/web-platform/{app,components}`, no Supabase auth email template under `apps/web-platform/supabase/templates`, no plugin or marketplace manifest (`plugins/soleur/.{claude,antigravity,codex,devin}-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `infra/github/soleur-marketplace-manifest.json`), and neither repository README (`README.md`, `plugins/soleur/README.md`) contains a retired Soleur tier price (`$49`/`$149`/`$499` in any currency or `"founder pricing"`), `"company-as-a-service"`, `"pricing-waitlist"`, a broken relative `/pricing` link in app/component code, or retired `"AI organization"` / `"agents across engineering, finance"` positioning copy.

**Assembly.** Three structural walkers/inventories executed inside `scanOffSiteSources(root)` in `plugins/soleur/test/segment-b-positioning-guard.test.ts`, wired into `AFFECTED_PLUGINS_SOLEUR_PATHS` (`scripts/lib/test-affected-paths.sh`):
1. Recursive `lstat`-safe directory walk of `apps/web-platform/app/` and `apps/web-platform/components/` for all `.ts` and `.tsx` files (non-vacuous floor `>= 50` files + identity checks for `billing-section.tsx`, `upgrade-copy.ts`, `cta-banner.tsx`, `waitlist.ts`, `layout.tsx`, `manifest.ts`). Every new page or component added under those trees joins automatically.
2. Recursive directory walk of `apps/web-platform/supabase/templates/` for all `.html` files (identity checks for `confirmation.html`, `magic-link.html`). Every new auth email template joins automatically.
3. Dynamic manifest discovery (`plugins/soleur/.*-plugin/plugin.json` across all dot-plugin directories + `.claude-plugin/marketplace.json` + `infra/github/soleur-marketplace-manifest.json`) plus both READMEs (`README.md`, `plugins/soleur/README.md`), asserting non-empty population and identity of all 6 manifests and 2 READMEs. Every new harness plugin manifest under `plugins/soleur/.<harness>-plugin/plugin.json` joins automatically without editing a static list.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reintroduce `"Solo — $49/mo"` or `href: "/pricing"` in a `.tsx`/`.ts` file under `apps/web-platform/components/` | RED |
| 2 | Point `scanOffSiteSources` at an empty temp root (or delete a required manifest / drop `apps/web-platform/components/`) — targets the guard's own dispatch / non-vacuity floor | RED |
| 3 | Place a compliant first component file (`a-clean.tsx`) followed by a second offending file (`z-bad.tsx` with `"company-as-a-service"` or `"pricing-waitlist"` or `"your AI organization"`), and a compliant first plugin manifest followed by a second offending `.foo-plugin/plugin.json` carrying `"company-as-a-service"` | RED |
| 4 | Add `"company-as-a-service"` to a manifest keyword or `"AI organization"` to a Supabase `.html` template or `"70 agents across engineering, finance"` to `README.md` | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14089] Billing and upgrade copy: decide with the CPO/CMO what beta testers see while public tiers are retired (hide behind a flag, or neutral copy without amounts)." + "[brief] billing-section.tsx: neutral Beta Program copy with zero dollar amounts for beta testers ... preserve Stripe Billing Portal & Invoices for grandfathered active/past-due/unpaid accounts replacing Solo — $49/mo with Current Plan" | Phase 1 (`billing-section.tsx`, `billing-section.test.tsx`, `billing-section-redirect-latch.test.tsx`) | mapped |
| 2 | "[issue #14002] upgrade-copy.ts links See all plans / See pricing to the relative path /pricing (5 places) ... point the links at the in-app billing settings" + "[brief] upgrade-copy.ts: strip $149/mo, $499/mo, Solo/Startup/Scale, CaaS multi-department copy, and all 5 broken /pricing links (also closing #14002); align support email to hello@soleur.ai; neutral beta capacity copy (targetTier: null). Check knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-conversation-slot.md too!" | Phase 1 (`upgrade-copy.ts`, `upgrade-at-capacity-modal.tsx`, `upgrade-copy.test.ts`, `2026-04-19-concurrency-enforcement-conversation-slot.md`) | mapped |
| 3 | "[brief / CLO Ruling R1 #14128] cta-banner.tsx + waitlist.ts: cut over WAITLIST_TAG from pricing-waitlist to beta-updates with Segment B copy ... button Get beta updates, privacy URL https://soleur.ai/legal/privacy-policy/, matching index.njk consent text" | Phase 2 (`waitlist.ts`, `cta-banner.tsx`, `api-waitlist-subscribe.test.ts`, `shared-cta-banner-waitlist.test.tsx`) | mapped |
| 4 | "[issue #14089] Rewrite the manifest descriptions/keywords, the README lead, the app metadata and the auth-email header in the brand-guide Segment B voice." | Phase 3 (`layout.tsx`, `manifest.ts`, `confirmation.html`, `magic-link.html`, sibling `AI organization` UI strings) & Phase 4 (6 plugin/marketplace manifests, `README.md`, `plugins/soleur/README.md`, `scripts/sync-readme-counts.sh`) | mapped |
| 5 | "[issue #14089] Regenerate the two banners." (`x-banner-1500x500.png`, `linkedin-cover-1128x191.png`) | Phase 5 (`brand-x-banner.pen`, `brand-linkedin-cover.pen`, `x-banner-1500x500.png`, `linkedin-cover-1128x191.png`, `brand-guide.md`) | mapped |
| 6 | "[issue #14089] Extend Guard 1's retired-tier-price and CaaS rules to a source scan of apps/web-platform/{app,components} and the three manifests." + "Guard 1, or a sibling test, fails if either reappears." | Phase 5 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`, `scripts/lib/test-affected-paths.sh`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/components/settings/billing-section.tsx` | asks 1 | asked |
| `apps/web-platform/components/concurrency/upgrade-copy.ts` | asks 2 | asked |
| `apps/web-platform/components/concurrency/upgrade-at-capacity-modal.tsx` | — | inferred — justification: renders `upgrade-copy.ts` `targetTier: null` CTA with hardcoded `mailto:jean@soleur.ai` (lines 220, 303), which must align to `hello@soleur.ai` to satisfy CMO's support-email alignment ask without leaving split addresses in the same modal |
| `knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-conversation-slot.md` | asks 2 ("Check knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-conversation-slot.md too!") | asked |
| `apps/web-platform/app/api/waitlist/waitlist.ts` | asks 3 | asked |
| `apps/web-platform/components/shared/cta-banner.tsx` | asks 3 | asked |
| `apps/web-platform/app/layout.tsx`, `apps/web-platform/app/manifest.ts` | asks 4 | asked |
| `apps/web-platform/app/(auth)/signup/page.tsx`, `apps/web-platform/app/(dashboard)/dashboard/page.tsx`, `apps/web-platform/components/kb/empty-state.tsx` | — | inferred — justification: dry-run of the Guard 1 off-site scan over `apps/web-platform/{app,components}` surfaced these 3 sibling `"your AI organization"` strings; cleaning them makes the Guard 1 `"AI organization"` invariant hold across the whole `app/` and `components/` trees without carve-outs |
| `apps/web-platform/supabase/templates/{confirmation,magic-link}.html` | asks 4 | asked |
| `plugins/soleur/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `infra/github/soleur-marketplace-manifest.json` | asks 4 | asked |
| `plugins/soleur/.{antigravity,codex,devin}-plugin/plugin.json`, `plugins/soleur/README.md` | — | inferred — justification: structural sibling manifests/README carrying identical `"company-as-a-service"` keyword and `"A full AI organization across..."` description; Guard 1's dynamic manifest discovery (`plugins/soleur/.*-plugin/plugin.json`) requires all harness manifests to be clean |
| `README.md` | asks 4 | asked |
| `scripts/sync-readme-counts.sh` | — | inferred — justification: CI required check `readme-counts` runs `scripts/sync-readme-counts.sh --check`, which currently enforces line 7 (`"70 agents across engineering, finance, ..."`); updating `README.md` without removing that check breaks CI |
| `knowledge-base/product/design/brand/{brand-x-banner,brand-linkedin-cover}.pen`, `plugins/soleur/docs/images/{x-banner-1500x500,linkedin-cover-1128x191}.png`, `knowledge-base/marketing/brand-guide.md` | asks 5 | asked |
| `plugins/soleur/test/segment-b-positioning-guard.test.ts` | asks 6 | asked |
| `scripts/lib/test-affected-paths.sh` | — | inferred — justification: wires the newly-scanned off-site paths into `AFFECTED_PLUGINS_SOLEUR_PATHS` so `--affected` runs execute Guard 1 on future edits to `apps/web-platform/{app,components}`, `supabase/templates`, or `infra/github/soleur-marketplace-manifest.json` |
| 5 companion test files (`billing-section.test.tsx`, `billing-section-redirect-latch.test.tsx`, `upgrade-copy.test.ts`, `api-waitlist-subscribe.test.ts`, `shared-cta-banner-waitlist.test.tsx`) | — | inferred — justification: existing unit tests assert on the exact retired strings (`$49/mo`, `$149/mo`, `$499/mo`, `/pricing`, `pricing-waitlist`, `pages/legal/privacy-policy.html`) being removed; updating them in lockstep keeps the test suite green and preserves redirect-latch + double-opt-in coverage |

### Split Assessment

- Subsystems touched: 6 — `apps/web-platform`, `plugins/soleur`, `infra`, `scripts`, `knowledge-base`, root (`README.md`, `.claude-plugin`)
- Planned files: 34 | Estimated changed lines: ~380
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: single PR (split evaluated against the 4-subsystem / 25-file threshold and declined: every off-site surface edit is a small 1–15 line mechanical copy update tightly coupled to the single Guard 1 acceptance gate in `#14089`; splitting would require shipping Guard 1 with temporary exemptions or deferring enforcement across multiple PRs, whereas shipping atomically keeps diff size modest at ~380 lines and closes `#14089` + `#14002` + CLO Ruling R1 prerequisite in one merge).

## Acceptance Criteria

- [ ] `grep -rn '\$49/mo\|\$149/mo\|\$499/mo' apps/web-platform/{app,components}` returns nothing.
- [ ] `grep -rni 'company-as-a-service' plugins/soleur/.claude-plugin plugins/soleur/.antigravity-plugin plugins/soleur/.codex-plugin plugins/soleur/.devin-plugin .claude-plugin infra/github README.md plugins/soleur/README.md` returns nothing.
- [ ] `grep -rn 'pricing-waitlist' apps/web-platform/{app,components}` returns nothing; `WAITLIST_TAG` equals `"beta-updates"` and `WaitlistTag` excludes `"pricing-waitlist"`.
- [ ] `grep -rn 'href.*"/pricing"' apps/web-platform/{app,components}` returns nothing (closes `#14002`).
- [ ] `grep -rni 'AI organization' apps/web-platform/{app,components,supabase/templates} plugins/soleur/.claude-plugin plugins/soleur/.antigravity-plugin plugins/soleur/.codex-plugin plugins/soleur/.devin-plugin .claude-plugin infra/github README.md plugins/soleur/README.md` returns nothing.
- [ ] `cta-banner.tsx` displays Segment B copy (`"Your AI Engineering Department"`, `"Not ready to apply yet? Get occasional Soleur beta updates."`, `"Get beta updates"`), links `https://soleur.ai/legal/privacy-policy/`, and matches `plugins/soleur/docs/index.njk` consent wording verbatim.
- [ ] `billing-section.tsx` renders neutral Beta Program copy with zero dollar amounts and no self-serve `Subscribe`/`Resubscribe` checkout CTAs for beta/cancelled accounts, while preserving `"Current Plan"`, Stripe Billing Portal, and Invoices for grandfathered `active`/`past_due`/`unpaid` accounts.
- [ ] `plugins/soleur/docs/images/x-banner-1500x500.png` (`1500x500`) and `plugins/soleur/docs/images/linkedin-cover-1128x191.png` (`1128x191`) are regenerated with Segment B copy matching updated `brand-x-banner.pen` and `brand-linkedin-cover.pen` (zero legacy CaaS headlines/metrics).
- [ ] `plugins/soleur/test/segment-b-positioning-guard.test.ts` (Guard 1) scans `apps/web-platform/{app,components}`, `apps/web-platform/supabase/templates`, all plugin/marketplace manifests, and both READMEs, with passing harness mutation tests covering every row in `## Guard Contract`.
- [ ] All verification suites pass:
  - `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts`
  - `npm --prefix apps/web-platform run test:ci -- test/billing-section.test.tsx test/billing-section-redirect-latch.test.tsx test/upgrade-copy.test.ts test/api-waitlist-subscribe.test.ts test/shared-cta-banner-waitlist.test.tsx test/shared-cta-banner-close.test.tsx test/email-brand-compliance.test.ts`
  - `cd apps/web-platform && npx tsc --noEmit`
  - `bash scripts/sync-readme-counts.sh --check`
  - `bash scripts/marketplace-manifest-validate.sh infra/github/soleur-marketplace-manifest.json`

## Domain Review

**Domains relevant:** marketing, legal, engineering, product

### Marketing (CMO)

**Status:** reviewed
**Assessment:** CMO ruled (2026-12-14) on all `#14089` copy: neutral Beta Program copy with zero dollar amounts in `billing-section.tsx` (`"Current Plan"` for grandfathered Stripe accounts); strip `$149/mo`, `$499/mo`, `Solo`/`Startup`/`Scale`, CaaS multi-department copy, and all 5 broken `/pricing` links in `upgrade-copy.ts` with `targetTier: null` and `hello@soleur.ai`; cut over `cta-banner.tsx` to Segment B `"Your AI Engineering Department"`, `"Get beta updates"`, canonical `https://soleur.ai/legal/privacy-policy/`, and `index.njk` consent text; align manifests, READMEs, metadata, auth emails, and social banners to `brand-guide.md`.

### Legal (CLO)

**Status:** reviewed
**Assessment:** CLO Binding Ruling R1 (`#14128` / `#14091`) mandates retiring or cutting over `cta-banner.tsx` + `apps/web-platform/app/api/waitlist/waitlist.ts` (`WAITLIST_TAG`) away from `"pricing-waitlist"` with GDPR Art. 5(1)(b) / Art. 6(1)(a) aligned consent copy before the 2027-01-15 Condition 6 purge. Cutting `WAITLIST_TAG` to `"beta-updates"`, narrowing `WaitlistTag` to exclude `"pricing-waitlist"`, preserving Buttondown double opt-in (omitting `type`), and aligning consent copy + canonical Privacy Policy URL discharges prerequisite (1) of `compliance-posture.md` row `#14091 / #14089`. `soleur:gdpr-gate` returned 0 findings (0 Critical).

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Binding CTO rulings obtained via `soleur-engineering-cto` (Rule interface, 2026-12-14, zero dissents) and persisted in `knowledge-base/project/specs/feat-one-shot-14089-retired-positioning-cleanup/decision-challenges.md` (`T1`–`T7`):
- **T1:** Remove `Subscribe`/`Resubscribe` directly with neutral Beta Program copy (no new Flagsmith flag; keep `/api/checkout` intact for Wave 3).
- **T2:** Narrow `WaitlistTag` union in `waitlist.ts` to drop `"pricing-waitlist"` (compile-time enforcement of CLO Ruling R1).
- **T3:** Extend Guard 1 directly inside `plugins/soleur/test/segment-b-positioning-guard.test.ts` and register newly-scanned off-site paths in `AFFECTED_PLUGINS_SOLEUR_PATHS` (`scripts/lib/test-affected-paths.sh`).
- **T4:** Leave `docs/legal/` and Eleventy mirrors untouched in `#14089` (PR `#14128` `TC_VERSION 2.6.2` already discloses `beta-updates` and `#14089` cutover; retire legacy tag text in `#14091` at Condition 6 purge).
- **T5:** Remove retired root README intro-line rule (`scripts/sync-readme-counts.sh:130-134`) and unused `build_domain_list`/`DOMAIN_LIST` while keeping `"What is Soleur?"` and `plugins/soleur/README.md` count checks.
- **T6:** Ship all 34 planned files (~380 lines) as a single atomic PR so Guard 1 lands at full strength with zero carve-outs.
- **T7:** `brand_survival_threshold: aggregate pattern` (no single-user breach or account/payment lockout vector; cohort-level pricing/404/consent-tag alignment).

### Product/UX Gate

**Tier:** advisory
**Decision:** auto-accepted (pipeline)
**Agents invoked:** none (copy-only / CTA-removal changes on existing surfaces with zero layout redesign, covered by `ui-surface-terms.md` Excluded clause; CMO already ruled exact copy; committed `.pen` wireframes already exist for every touched surface)
**Skipped specialists:** none
**Pencil available:** yes (committed `.pen` artifacts referenced: `knowledge-base/product/design/brand/brand-x-banner.pen`, `knowledge-base/product/design/brand/brand-linkedin-cover.pen`, `knowledge-base/product/design/billing/subscription-management.pen`, `knowledge-base/product/design/billing/upgrade-modal-at-capacity.pen`, `knowledge-base/product/design/shared-document/cta-banner-waitlist.pen`)

#### Findings

- All web-platform component edits (`billing-section.tsx`, `cta-banner.tsx`, `upgrade-copy.ts`, `upgrade-at-capacity-modal.tsx`, `signup/page.tsx`, `dashboard/page.tsx`, `empty-state.tsx`) are pure copy replacements or CTA removals within existing layouts — zero new pages, zero new interactive flows, zero structural/chrome changes.
- Both social profile banners have committed `.pen` source files (`knowledge-base/product/design/brand/brand-x-banner.pen` and `brand-linkedin-cover.pen`) that are updated in lockstep with their rendered PNGs.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given `BillingSection` rendered with `subscriptionStatus="active"`, when inspecting rendered text, then `"Current Plan"` is shown, `"Solo"` and `"$49/mo"` are absent, and `Manage Subscription` + `Cancel Subscription` remain functional.
- **[unit]** Given `BillingSection` rendered with `subscriptionStatus={null}` or `"cancelled"`, when inspecting rendered controls, then neutral Beta Program copy and `hello@soleur.ai` appear, zero dollar amounts appear, and no `Subscribe`/`Resubscribe` button exists.
- **[unit]** Given `defaultStateCopyFor(tier, cap)` for every `PlanTier` (`free`, `solo`, `startup`, `scale`, `enterprise`), when evaluated, then `targetTier` is `null`, `secondaryLink` is `null`, and no `$149`, `$499`, `Solo`, `Startup`, `Scale`, or `/pricing` string appears; `AT_CAPACITY_BANNER.cta.href` and `downgradeBannerCopy().cta.href` both equal `"/dashboard/settings/billing"`.
- **[unit]** Given a valid POST to `/api/waitlist`, when `subscribeToWaitlist` calls Buttondown v1 API, then payload `tags` equals `["beta-updates"]`, `type` is omitted (double opt-in preserved), and `WaitlistTag` rejects `"pricing-waitlist"` at compile time.
- **[unit]** Given `CtaBanner` rendered in idle state, when inspecting header, form, and footer, then `"Your AI Engineering Department"`, `"Get beta updates"`, `"Occasional Soleur beta updates by email. Unsubscribe any time. Sent through Buttondown."`, and `https://soleur.ai/legal/privacy-policy/` appear.
- **[integration]** Given `scanOffSiteSources(REPO_ROOT)` in `plugins/soleur/test/segment-b-positioning-guard.test.ts`, when executed against the cleaned repo, then `scanned.length >= 60`, all identity files are present, and `violations` is `[]`.

### Regression & Mutation Tests

- **[unit]** Given `BillingSection` with `subscriptionStatus="active"` and `Manage Subscription` clicked, when `/api/billing/portal` resolves `{ url }`, then the button stays latched disabled; when it errors, `loading` resets and `role="alert"` renders; when pending >8s, `"Still working…"` appears (`billing-section-redirect-latch.test.tsx`).
- **[unit]** Given synthetic temp-dir fixtures for Guard 1 `scanOffSiteSources`, when mutated per Mutation Matrix rows 1–4 (reintroduced `$49/mo`, `/pricing` href, empty directory, second-member offending component/manifest, `pricing-waitlist`, `company-as-a-service`, `AI organization`, `70 agents across engineering, finance`), then each mutation produces the expected non-empty violation rule(s).
- **[integration]** Given updated `README.md` and `plugins/soleur/README.md`, when running `bash scripts/sync-readme-counts.sh --check`, then exit code is `0` and all component counts match the filesystem.
- **[integration]** Given updated `infra/github/soleur-marketplace-manifest.json`, when running `bash scripts/marketplace-manifest-validate.sh infra/github/soleur-marketplace-manifest.json`, then exit code is `0`.
- **[integration]** Given updated `confirmation.html` and `magic-link.html`, when running `email-brand-compliance.test.ts`, then all gold/forge-ink/sharp-corner assertions pass.

## Dependencies & Risks

- **Post-merge external social profile upload:** Regenerated `x-banner-1500x500.png` and `linkedin-cover-1128x191.png` are committed in the repo, but updating the live `@soleur_ai` X profile banner and LinkedIn Company Page cover requires authenticated external sessions (tracked as a post-merge operator follow-up, not a blocker for code merge).
- **Local `test-all.sh --affected` runner-changed degrade:** Because `scripts/lib/test-affected-paths.sh` is a closure leaf, editing it triggers a full local battery run when running `scripts/test-all.sh --affected`; target fast suites directly during RED/GREEN iteration and let CI / full verification confirm all legs.
- **Condition 6 purge remains in `#14091`:** This PR eliminates the last live writer to `"pricing-waitlist"` (CLO Ruling R1 prerequisite 1); sending Buttondown draft `em_47ngazb8ap898b9cd71374d361` and executing the 2027-01-15 subscriber purge remain operator-gated in `#14091`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Filled and verified above.
- Never import `PRICE_RULES` or helpers from `segment-b-positioning-guard.test.ts` into a second `.test.ts` file — Bun executes top-level `describe()`/`beforeAll()` blocks on import. Keep `scanOffSiteSources` inside `segment-b-positioning-guard.test.ts`.
- Do NOT touch `docs/legal/*.md` or `plugins/soleur/docs/pages/legal/*.md` in this PR; those are SHA-pinned (`TC_VERSION` 2.6.2) and already accurately state `beta-updates` is active and `pricing-waitlist` cutover is tracked in `#14089`.

## References

- Target issues: `#14089`, `#14002`
- Related issues & PRs: `#13980`, `#14091`, PR `#14082`, PR `#14128`
- Governing ADRs: `knowledge-base/engineering/architecture/decisions/ADR-345-beta-application-intake.md`, `ADR-182-keyless-manifests-and-a-dedicated-marketplace-source.md`, `ADR-242`
- Brand guide: `knowledge-base/marketing/brand-guide.md`
