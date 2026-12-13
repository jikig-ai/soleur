---
lane: cross-domain
brand_survival_threshold: single-user incident
date: 2026-12-11
status: draft
---

# Feature: Segment B ICP & MVP Company-Wide Realignment

## Problem Statement

Soleur's committed Knowledge Base, public marketing site (`soleur.ai`), Stripe pricing map (`$49/$149/$499` BYOK), legal agreements, sales battlecards, operational runbooks, and `app.soleur.ai` UX are built for an obsolete positioning: **Company-as-a-Service (CaaS) across 8 business departments for technical solo founders**. Following beta-tester and advisor interviews, Soleur's strategy in Notion and the external UX designer's `Soleur UX/UI Redesign` workspace pivoted the beachhead to **Segment B: Your AI Engineering Department led by a persistent AI CTO**, taking over ongoing engineering of existing SaaS MVPs for non-technical founders and small teams (`<=5` people, pre-revenue or `<=$10K` MRR). Leaving the old CaaS/`$49`/BYOK framing live actively poisons downstream AI agents, undercuts the `~$1,000/mo` Segment B pricing anchor, contradicts the UX redesign, and leaves critical security, legal, and billing NFRs unbuilt before paid design partners onboard.

## Goals

- Realign all canonical Knowledge Base documents (`vision`, `brand-guide`, `marketing-strategy`, `content-strategy`, `business-validation`, `pricing-strategy`, `roadmap`, `cost-model`, `competitive-intelligence`, sales battlecards, and ops runbooks) to **Segment B as primary beachhead**, **8-department CaaS as Phase 2+ long-term vision**, and **Segment A as follow-up**.
- Synchronize Notion (`MVP — Segment B`, `Production Readiness Checklist`, `Capabilities` status reality-check, business-hours SLA) and deliver a complete technical/brand alignment package to the external UX designer (answering Q4, Q7, Q9, Q10, Q11, Q16).
- Immediately eliminate `$49/$149/$499` BYOK pricing and CaaS-first messaging from public `soleur.ai` P0 pages, replacing `/pricing` with an **"Apply as a Beta Tester"** application page (no public prices; commercial terms decided per partner, Reconciliation 2026-12-11) and demoting BSL 1.1 CLI links to footer/GitHub.
- Gate **Paid Partner #2+** on closing hard P0 trust, legal, billing, and operational requirements (Anthropic ZDR, Better Stack DPA, French-counsel MSA/ToS v3 + Customer DPA, MFA AAL2, internal real-time credit/cap ledger + kill switch, pre-LLM redaction, off-hot-path WORM audit log, Segment B Takeover & Offboarding Runbook).
- Ship a design-partner mode in the current app (FR2b) as the bridge until the external UX designer delivers the Figma V1 design system; Figma + `.pen` mirror, workflow gates unchanged (Reconciliation 2026-12-11).

## Non-Goals

- A full app redesign ahead of Figma V1 (the design-partner mode in FR2b hides off-ICP surfaces behind a flag; it is not a redesign).
- Building founder-facing staging environments, preview links, or UI rollback controls (explicitly dropped per the UX designer's feature-flags + fix-forward decision; backend CI/migration safety remains internal).
- Direct multi-cloud credential custody across 7 providers (GCP/AWS/Azure/Hetzner/DO/Scaleway/OVH) — deploys use tenant-owned GitHub Actions + Environments (`ADR-030` Approach A).
- Replacing Soleur KB with Cabinet (`lib/kb-semantic/` retained).
- Targeting `$10K-$100K/mo` enterprise/marquee customers or Segment A greenfield product generation during Q4 2026-Q1 2027.
- Building native iOS/Android or Hybrid mobile apps for V1 (PWA first; Slack/email notify and deep-link to the approval card, approvals happen in the web app).
- Implementing `soleur:kb-drift-audit` (recorded as a future Productize Candidate only).

## Functional Requirements

### FR1: Wave 1 — Canonical Knowledge Base & Cross-Workspace Alignment

- Rewrite canonical KB anchors to Segment B primary / CaaS Phase 2+ vision / 4-person core team + advisors / BSL 1.1 license truth: `knowledge-base/overview/vision.md`, `knowledge-base/marketing/brand-guide.md`, `knowledge-base/marketing/marketing-strategy.md`, `knowledge-base/marketing/content-strategy.md`, `knowledge-base/product/business-validation.md`, `knowledge-base/product/pricing-strategy.md`, `knowledge-base/product/roadmap.md`, and `knowledge-base/finance/cost-model.md`.
- Archive obsolete CaaS synthetic personas/research and conversation-slot CFO memos (`knowledge-base/product/research/*`, `knowledge-base/finance/memos/2026-04-19-conversation-slot-economics-cfo-reconsult.md`, `knowledge-base/product/validation/2026-07-07-agent-operated-crm-validation.md`).
- Pause scheduled CaaS/CLI blog and social publishing in `knowledge-base/marketing/campaign-calendar.md` until Wave 2 core pages ship.
- Reconcile Notion `MVP — Segment B`, `Production Readiness Checklist`, and `Capabilities` DB statuses with codebase reality and the feature-flags + fix-forward + business-hours SLA decisions.
- Deliver the designer alignment pack answering Q4 (business-hours Service Boundaries), Q7 (onboarding mandatory vs. optional connections), Q9 (backend cost/time estimate + credit-ledger data contract), Q10 (PWA-first + Slack/email deep links), Q11 (Next.js 16 + Tailwind + `components/ui/` + `brand-guide.md`), and Q16 (non-regulated SaaS mockup scenario).

### FR1b: Program Governance (Reconciliation 2026-12-11)

- **Soft freeze:** no new off-ICP engineering work starts (multi-harness adapters, team workspaces, CaaS-vision skills such as CRM, email triage, invoice, marketing and community, the multi-host cutover beyond its current rung); in-flight work finishes.
- **Linear plans, GitHub executes:** Linear holds team-facing epics and cycles; GitHub issues stay the execution unit for agents and PR automation, linked from Linear; `roadmap.md` summarizes Linear milestones.
- **Marquee-customer track parked** as a strategic risk; re-evaluate after the Jan–Feb funding decision or once 3 design partners pass the acceptance test.

### FR2: Wave 2 — Public Website (`soleur.ai`) & Segment B Sales Enablement

- Remove `$49/$149/$499` BYOK tiers immediately from `plugins/soleur/docs/pages/pricing.njk`; replace with an **"Apply as a Beta Tester"** application page: no public prices, the 3-part commercial model described in words only, and an application form screening the eligibility filter (SaaS product with no B2B requirement, stage incl. "early paying customers", MRR band, team size, developer on the team asked as information only and never a disqualifier, founder-owned GitHub, supported host, no regulated data, trigger with a free-text "something else", launch date) with a kind "not a fit yet" state. Commercial terms, including any assessment fee, are decided per partner (Reconciliation 2026-12-11). Notify the existing waitlist directly.
- Homepage hero: "Your AI Engineering Department", no audience label and no sample approval card, primary CTA "Apply as a Beta Tester", each claim paired with its control ("You approve every feature before it ships", spending limits, human review during beta, ownership retained); banned claims: "replace your CTO", "fully autonomous", "24/7", "automatic rollback", any compliance certification. Wireframes: `knowledge-base/product/design/` (homepage hero, design-partner application).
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
- Design tooling (Reconciliation 2026-12-11): the designer's Figma is the source for her V1; agents keep producing `.pen` wireframes for agent-built surfaces (Figma + `.pen` mirror). `wg-ui-feature-requires-pen-wireframe` is **not** amended.
- Legal **Gate A** applies before **any** design partner touches production, paid or not: signed design-partner agreement (service boundaries, regulated-data warranty, IP assignment of deliverables, exit/offboarding), executed Art. 28 DPA recorded in `knowledge-base/legal/tenant-dpa-register.md`, access and authorization schedule, #3723 disclosures and register entries, outside-counsel review. The remaining legal items above form **Gate B** before the first paid pilot.

### FR2b: Wave 2b — Design-Partner Mode in the Current App (bridge to Figma V1)

- Behind a flag scoped to design-partner workspaces, apply the UX audit's "Remove" decisions: CTO-only chat (no Concierge/domain-leader routing), hide domain leaders, CRM, Inbox, Routines, Scope Grants, agent-engine and API-key settings, client-visible debug stream, Foundations, floating chat button; fix the "Install app" banner. Code is hidden, not deleted.
- Minimal partner-mode Home: product card (live URL, "Open my app", status), launch readiness (% ready, blockers left, launch date), beta review status ("in addition to Soleur's AI review, your project is also being reviewed by the Soleur team"), pending approvals, budget used vs limit.
- Readiness checklist items carry risk, effort, cost estimate and a "blocks go-live" flag; the 4 approval cards (initial assessment scope, feature/bug fix plan, extra spend or delay, infrastructure spend/account creation) each show what, why, cost, time and risk.
- Wireframes: `knowledge-base/product/design/` (partner-mode Home, approval card). The Figma V1 (FR4) replaces this mode.

### FR4: Wave 4 — Figma V1 UX & Full Segment B App Cutover

- Synchronize implementation with the Figma V1 design system (mobile-first, WCAG 2.2 AA, evolved Solar Forge dark/gold + light/dark parity, rounded cards).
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

- Use tenant-owned GitHub Actions + Environments as the sole deploy plane for partners 1-5 (`ADR-030` Approach A — zero stored customer cloud credentials). Deploys happen only via merge to the default branch or an existing `workflow_dispatch` in the customer repo; Soleur never calls cloud APIs. Partners 1-5 limited to TypeScript/JavaScript and Python web monoliths.
- **New least-privilege customer-facing GitHub App** (Ruled by CTO agent, 2026-12-11), separate from Soleur's operator App: contents/pull_requests/issues/checks write, actions write (dispatch only), administration read; no administration/secrets/workflows/pages/organization_projects write. The current App holds those write scopes (verified via `gh api /apps/soleur-ai`, 2026-12-11). Verify each customer's Environment required reviewers via administration read at onboarding.
- Approvals are decided only inside an authenticated web-app session; email, Slack and push notify and deep-link to the approval card (Ruled by CTO agent, 2026-12-11).
- Before design partner #1: `approval-queue` on for partner tenants, a rehearsed revert-PR path per tenant (internal safety net, not a founder feature), a cross-tenant read canary on the shared host, customer production credentials never entering the sandbox, and tested offboarding (App uninstall + token revocation).
- Retain Soleur KB (`lib/kb-semantic/`, `ADR-337`) for tenant-local, zero-egress context; do not adopt Cabinet.
- Retain backend-only CI immutable re-deploy and migration verification guardrails invisible to founder UX so the fix-forward + feature-flags UX does not regress `single-user incident` protection on boot failures or schema migrations.
- Create new ADRs via `soleur:architecture create`: managed credit ledger & hard caps, off-hot-path tamper-evident agent audit log, and mandatory founder MFA (AAL2); amend `ADR-004`/`030`/`040`/`041`/`045`/`287`/`309`/`315`/`325`.
- Defer gVisor isolation (`Ref #9842`) until 5+ concurrent tenants (`ADR-325`).

### TR4: Webapp Core Web Vitals & Accessibility Observability (Wave 4)

- Wave 4 Figma V1 implementation in `apps/web-platform/` must meet WCAG 2.2 AA contrast/accessibility targets and include field Core Web Vitals observability (Sentry `browserTracingIntegration` + probe-armed `tracesSampler` or beacon fallback per `plugins/soleur/skills/plan/references/webapp-cwv-observability.md`).
