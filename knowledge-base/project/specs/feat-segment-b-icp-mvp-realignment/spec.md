---
lane: cross-domain
brand_survival_threshold: single-user incident
date: 2026-12-11
status: draft
---

# Feature: Segment B ICP & MVP Company-Wide Realignment

## Problem Statement

Soleur's committed Knowledge Base, public marketing site (`soleur.ai`), Stripe pricing map (`$49/$149/$499` BYOK), legal agreements, sales battlecards, operational runbooks, and `app.soleur.ai` UX are built for an obsolete positioning: **Company-as-a-Service (CaaS) across 8 business departments for technical solo founders**. Following beta-tester and advisor interviews, Soleur's strategy in Notion and Amélie's `Soleur UX/UI Redesign` workspace pivoted the beachhead to **Segment B: Your AI Engineering Department led by a persistent AI CTO**, taking over ongoing engineering of existing B2B SaaS MVPs for non-technical founders and small teams (`<=5` people, pre-revenue or `<=$10K` MRR). Leaving the old CaaS/`$49`/BYOK framing live actively poisons downstream AI agents, undercuts the `~$1,000/mo` Segment B pricing anchor, contradicts Amélie's UX redesign, and leaves critical security, legal, and billing NFRs unbuilt before paid design partners onboard.

## Goals

- Realign all canonical Knowledge Base documents (`vision`, `brand-guide`, `marketing-strategy`, `content-strategy`, `business-validation`, `pricing-strategy`, `roadmap`, `cost-model`, `competitive-intelligence`, sales battlecards, and ops runbooks) to **Segment B as primary beachhead**, **8-department CaaS as Phase 2+ long-term vision**, and **Segment A as follow-up**.
- Synchronize Notion (`MVP — Segment B`, `Production Readiness Checklist`, `Capabilities` status reality-check, business-hours SLA) and deliver a complete technical/brand alignment package to Amélie (answering Q4, Q7, Q9, Q10, Q11, Q16).
- Immediately eliminate `$49/$149/$499` BYOK pricing and CaaS-first messaging from public `soleur.ai` P0 pages, replacing `/pricing` with the 3-part commercial model framing + paid-credited **"Request Readiness Assessment"** CTA and demoting BSL 1.1 CLI links to footer/GitHub.
- Gate **Paid Partner #2+** on closing hard P0 trust, legal, billing, and operational requirements (Anthropic ZDR, Better Stack DPA, French-counsel MSA/ToS v3 + Customer DPA, MFA AAL2, internal real-time credit/cap ledger + kill switch, pre-LLM redaction, off-hot-path WORM audit log, Segment B Takeover & Offboarding Runbook).
- Hold `app.soleur.ai` UI redesign cleanly until Amélie delivers her Figma V1 design system, while recognizing **Figma MCP** alongside Pencil `.pen` in Soleur's workflow gates.

## Non-Goals

- Implementing interim V0.5 UI changes to `app.soleur.ai` ahead of Amélie's Figma V1 wireframes (explicitly deferred to Wave 4 per operator decision).
- Building founder-facing staging environments, preview links, or UI rollback controls (explicitly dropped per Amélie's feature-flags + fix-forward UX decision; backend CI/migration safety remains internal).
- Direct multi-cloud credential custody across 7 providers (GCP/AWS/Azure/Hetzner/DO/Scaleway/OVH) — deploys use tenant-owned GitHub Actions + Environments (`ADR-030` Approach A).
- Replacing Soleur KB with Cabinet (`lib/kb-semantic/` retained).
- Targeting Jim-style `$10K-$100K/mo` enterprise/marquee customers or Segment A greenfield product generation during Q4 2026-Q1 2027.
- Building native iOS/Android or Hybrid mobile apps for V1 (PWA + Slack/email 1-tap approval links first).
- Implementing `soleur:kb-drift-audit` (recorded as a future Productize Candidate only).

## Functional Requirements

### FR1: Wave 1 — Canonical Knowledge Base & Cross-Workspace Alignment

- Rewrite canonical KB anchors to Segment B primary / CaaS Phase 2+ vision / 4-person core team + advisors / BSL 1.1 license truth: `knowledge-base/overview/vision.md`, `knowledge-base/marketing/brand-guide.md`, `knowledge-base/marketing/marketing-strategy.md`, `knowledge-base/marketing/content-strategy.md`, `knowledge-base/product/business-validation.md`, `knowledge-base/product/pricing-strategy.md`, `knowledge-base/product/roadmap.md`, and `knowledge-base/finance/cost-model.md`.
- Archive obsolete CaaS synthetic personas/research and conversation-slot CFO memos (`knowledge-base/product/research/*`, `knowledge-base/finance/memos/2026-04-19-conversation-slot-economics-cfo-reconsult.md`, `knowledge-base/product/validation/2026-07-07-agent-operated-crm-validation.md`).
- Pause scheduled CaaS/CLI blog and social publishing in `knowledge-base/marketing/campaign-calendar.md` until Wave 2 core pages ship.
- Reconcile Notion `MVP — Segment B`, `Production Readiness Checklist`, and `Capabilities` DB statuses with codebase reality and Amélie's feature-flags + fix-forward + business-hours SLA decisions.
- Deliver Amélie's alignment pack answering Q4 (business-hours Service Boundaries), Q7 (onboarding mandatory vs. optional connections), Q9 (backend cost/time estimate + credit-ledger data contract), Q10 (PWA-first + Slack/email deep links), Q11 (Next.js 16 + Tailwind + `components/ui/` + `brand-guide.md`), and Q16 (non-regulated B2B SaaS mockup scenario).

### FR2: Wave 2 — Public Website (`soleur.ai`) & Segment B Sales Enablement

- Remove `$49/$149/$499` BYOK tiers immediately from `plugins/soleur/docs/pages/pricing.njk`; replace with the 3-part commercial model framing (Platform subscription with bundled credits + capped metered execution + direct founder-billed 3P infra) and **"Request Readiness Assessment"** CTA (paid fee credited 100% to Month 1).
- Rewrite P0 public surfaces: `index.njk`, `pricing.njk`, `about.njk` (core team of 4 + advisors), `ai-cto.njk` (primary Segment B pillar), `llms.txt.njk`, and `_data/site.json`, updating `plugins/soleur/test/` marketing/SEO/AEO drift guards in the same PR.
- Reframe `vision.njk`, `company-as-a-service.njk`, `agents.njk`, and `skills.njk` as **Phase 2+ long-term vision**; demote self-hosted / BSL 1.1 CLI plugin links (`getting-started.njk`, `claude-code-plugins.njk`) to footer/GitHub only.
- Ship Segment B sales collateral under `knowledge-base/sales/`: qualification scorecard (explicitly tagging Skouer and Network Sealant as non-ICP learning exceptions in pilot metrics), investor/incubator outreach templates, rewritten `Cursor` battlecard, and net-new battlecards (Dev Agencies/Freelancers, Fractional CTOs, Lovable/Bolt/Cursor DIY, Devin/Cofounder). Demote CaaS battlecards (Polsia, NanoCorp, Paperclip, Tanka, Notion AI, Cowork) to Phase 2+.
- Any Wave 2 PR modifying page layout (beyond copy) must include `soleur:product:design:ux-design-lead` and `soleur:marketing:conversion-optimizer` review.

### FR3: Wave 3 — Paid Partner #2+ Legal, Operational & Runtime P0 Gates

- Execute Anthropic Commercial Terms + Zero Data Retention (ZDR) and Better Stack DPA (`Ref #7529`); publish Customer DPA + LLM sub-processor list (`Ref #4350`).
- Engage French counsel to finalize Segment B MSA/ToS v3 (Code civil Art. 1170 *obligation de moyens* framing, written Service Boundaries, business-hours escalation SLA, direct founder-billed 3P infra, regulated-data disqualifier warranty + indemnity, non-certification readiness disclaimer) and update legal mirrors + `LEGAL_DOC_SHAS` + Art. 30(1)/(2) registers.
- Replace `knowledge-base/engineering/operations/runbooks/alpha-tester-onboarding.md` with a **Segment B Takeover & Offboarding Runbook** (manual go/no-go gate, Mon-Fri CET escalation path, logged JIT access across 4 team seats, verifiable credential revocation and 30-day data purge).
- Upgrade operational tooling for 4-person logged JIT access and paging (Better Stack seats/monitors, Doppler audit logs, GitHub Team seats).
- Instrument the 5 CFO pilot unit-economics metrics (direct COGS split incl. shadow-priced human hours, unbillable retry %, net GM at 100% credit redemption, cap-hit/voluntary raise rate, time-to-first-merged-feature & M2 retention).
- Update `wg-ui-feature-requires-pen-wireframe` (and related skill/hook gates) so **Figma MCP** is recognized alongside Pencil `.pen` as a valid design source for Amélie-owned UI work.

### FR4: Wave 4 — Amélie Figma V1 UX & Full Segment B App Cutover

- Synchronize implementation with Amélie's Figma V1 design system (mobile-first, WCAG 2.2 AA, evolved Solar Forge dark/gold + light/dark parity, rounded cards).
- Replace the 31-route CaaS UI with the 6-destination founder architecture (`Home`, `CTO`, `Roadmap`, `To approve` with 4 approvals only, `Product`, `Settings`), removing `CRM`, `Inbox`, `Domain Leaders`, `Scope Grants`, `Routines`, `Foundations`, `API key`, `agent engine`, and client-visible debug stream.
- Deliver the separate Soleur internal operations view (white-glove reviews, escalations, KPIs) and Stripe metered-sync billing UI.

## Technical Requirements

### TR1: Managed Credit Ledger, Hard Spend Caps & Kill Switch (Wave 3)

- Replace flat-tier BYOK assumptions (`apps/web-platform/lib/stripe-price-tier-map.ts`, `lib/plan-limits.ts`, `server/byok-cap-rpc.ts`, `server/cc-cost-caps.ts`) with an internal real-time credit and monthly incremental-cap ledger synced asynchronously to Stripe.
- Enforce hard stop at the founder's authorized cap (no automatic overages), per-run token/USD circuit breakers, separation of billable vs. internal retry spend, and a persistent kill switch (beyond in-memory `abortSession` in `server/agent-session-registry.ts`).

### TR2: Security, Privacy & GDPR Compliance Gates (Wave 3)

- Enforce mandatory founder MFA (AAL2) across `apps/web-platform/`.
- Implement pre-LLM secret/PII redaction and extend `untrusted-content.ts` (`ADR-287`) to cover customer repository code, issues, and dependencies.
- Implement an off-hot-path tamper-evident agent audit log (batched/async hash-chained WORM writes or external append-only sink — zero synchronous per-tool Postgres INSERTs per `Ref #5736`).
- Promote `approval-queue` (`ADR-309`/`ADR-325`) from flag-off to enforce server-side approvals on consequential actions (deploys, schema migrations, deletions, infra changes, spend above limit).
- Every migration, auth, billing, audit-log, and readiness-results API route must pass `soleur:gdpr-gate` (`hr-gdpr-gate-on-regulated-data-surfaces`) at plan Phase 2.7, work Phase 2 exit, and ship Phase 5.5 (`GDPR-Art-6`, `GDPR-Art-5e` + Art. L123-22 10-yr invoice carve-out, `GDPR-Art-17`, `GDPR-Chapter-V`, and `GDPR-Art-9` ensuring readiness-results store metadata/findings only, never raw prod user data).

### TR3: Deployment Substrate, KB & Backend Safety Guardrails (Wave 3)

- Use tenant-owned GitHub Actions + Environments as the sole deploy plane for partners 1-5 (`ADR-030` Approach A — zero stored customer cloud credentials).
- Retain Soleur KB (`lib/kb-semantic/`, `ADR-337`) for tenant-local, zero-egress context; do not adopt Cabinet.
- Retain backend-only CI immutable re-deploy and migration verification guardrails invisible to founder UX so Amélie's fix-forward + feature-flags UX does not regress `single-user incident` protection on boot failures or schema migrations.
- Create new ADRs via `soleur:architecture create`: managed credit ledger & hard caps, off-hot-path tamper-evident agent audit log, and mandatory founder MFA (AAL2); amend `ADR-004`/`030`/`040`/`041`/`045`/`287`/`309`/`315`/`325`.
- Defer gVisor isolation (`Ref #9842`) until 5+ concurrent tenants (`ADR-325`).

### TR4: Webapp Core Web Vitals & Accessibility Observability (Wave 4)

- Wave 4 Figma V1 implementation in `apps/web-platform/` must meet WCAG 2.2 AA contrast/accessibility targets and include field Core Web Vitals observability (Sentry `browserTracingIntegration` + probe-armed `tracesSampler` or beacon fallback per `plugins/soleur/skills/plan/references/webapp-cwv-observability.md`).
