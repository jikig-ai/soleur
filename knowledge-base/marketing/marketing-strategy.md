---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: quarterly
owner: CMO
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/product/competitive-intelligence.md
  - knowledge-base/product/business-validation.md
  - knowledge-base/marketing/content-strategy.md
  - knowledge-base/product/pricing-strategy.md
---

# Soleur Marketing Strategy

## Executive Summary

Soleur is **Your AI Engineering Department** — led by a persistent **AI CTO** — taking over the ongoing engineering of existing SaaS products for non-technical founders and small teams (`≤5` people, pre-revenue or `≤$10K` MRR). The 8-department **Company-as-a-Service (CaaS)** platform remains our explicit **Phase 2+ long-term vision**, and **Segment A (Idea → MVP)** is the follow-up segment. Soleur is built and operated by a **core team of 4 plus advisors**.

**Strategic imperative:** Segment B is an **unvalidated hypothesis** until **3 design partners pass the end-to-end acceptance test** (onboard an existing repository, run a read-only readiness assessment, deliver approved changes through tests and deploy verification, and retain architectural memory across tasks). Marketing exists to support that proof — not vanity traffic. Every marketing action serves two goals:

1. **Source 10–17 qualified external Segment B audits** (via angel/VC/incubator introductions, founder networks, and `soleur.ai`) to convert 3–5 true Segment B design partners.
2. **Eliminate positioning contradiction** across `soleur.ai`, machine surfaces (`llms.txt`, JSON-LD, README), and outbound channels — removing the `$49/$149/$499` BYOK price anchor immediately and replacing CaaS-first messaging with the Segment B AI Engineering Department offer.

**Content pause (ended 2026-12-13):** Wave 2b put the `soleur.ai` Segment B rewrite and Guard 1 live, so automated blog generation resumed with Segment B topics first. Legacy CaaS distribution posts stay parked; new content must pass Guard 1.

---

## Strategic Positioning

### Positioning Statement

For **non-technical founders and small teams (`≤5` people) with an existing SaaS product** who need to get safely to production, fix what breaks, and keep shipping without hiring an agency or full-time engineering team, **Soleur** is **Your AI Engineering Department**, led by a persistent **AI CTO**. Unlike **freelancers and dev agencies** (expensive, rotating context, billing friction), **fractional CTOs** (advisory-only, high hourly rates), or **DIY AI builders like Lovable, Bolt, and Cursor** (great for prototypes, leaving non-technical founders stranded when production breaks), Soleur delivers continuous, accountable engineering over a git-tracked memory in your own repository — with **founder approval before every production release ships**, **upfront estimates and founder-set monthly spending limits (pausing new work at the limit; running work finishes and connected provider accounts follow their own billing limits)**, **human review by the Soleur team during beta**, and **full founder ownership of code, cloud accounts, and domains**.

### Three Segment B Differentiators

1. **Continuous AI CTO + compounding engineering memory.** Architecture decisions, readiness findings, and incident history live as readable markdown inside the founder's GitHub repository. Context does not walk out the door when a freelancer leaves or reset between AI prompts.
2. **Accountable engineering lifecycle paired with explicit controls.** Read-only assessment → plain-language plan with cost, time, and risk estimate → founder approval → sandboxed implementation, tests, and security checks → deploy via tenant-owned GitHub Actions + Environments → scoped monitoring with Mon–Fri CET business-hours escalation.
3. **Founder ownership and transparent boundaries.** No proprietary platform lock-in, no revenue share, upfront cost estimates with founder-set monthly spending limits that pause new work at your limit (running work finishes; connected provider accounts follow their own billing limits), and explicit written service boundaries (including regulated-data exclusions during beta).

### Messaging Hierarchy

| Level | Message | Paired Control |
|---|---|---|
| Hero H1 | "Your AI Engineering Department" | Led by a persistent AI CTO, reviewed by the Soleur team during beta. |
| Hero Sub-line | "The technical co-founder you never had to hire: an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS." | "You approve every change before it ships." |
| How It Works | "Get access to an agentic software factory" | "Watches your app and fixes what breaks, with your approval. During beta the Soleur team responds Mon–Fri, CET business hours." |
| Commercial Model | "No public prices during beta. We agree scope and terms with you on a call, before any paid work." | Monthly AI CTO plan + approval-gated metered execution with a founder-set monthly spending limit (pauses new work at your limit; running work finishes and any connected external provider accounts follow their own billing and spend limits) + 100% direct founder-owned third-party infrastructure accounts (zero pass-through billing). |
| Ownership | "You keep your code, your GitHub repo, your cloud accounts, and your domains." | Deploys flow through your own GitHub Actions and Environments; verifiable offboarding at any time. |
| Phase 2+ Vision | "Company-as-a-Service — expanding from engineering to every business department over the same compounding memory." | Kept strictly on `/vision/`, `/company-as-a-service/`, `/agents/`, `/skills/` with an explicit Phase 2+ banner. |

### Key Objections and Responses

| Objection | Response |
|---|---|
| "I built my MVP with Lovable / Bolt / Cursor — why not keep patching it myself?" | Those tools are strong for getting a prototype on screen. Getting an app safely to paying customers requires security checks, regression tests, deployment verification, and ongoing maintenance. Soleur takes over that engineering discipline while keeping you in charge of product decisions and budget. |
| "Can an AI safely touch my production codebase?" | Nothing ships without your approval, every change runs through automated tests and security checks, and during beta the Soleur team reviews AI CTO work alongside you. You also keep full ownership of your repo and hosting. |
| "What if a runaway task blows through my budget?" | Every task is estimated in plain language before it runs, and you set a monthly spending limit. Once your limit is reached, we pause starting new work until you explicitly approve raising it. Work already in progress still finishes, and any external model or cloud provider accounts you connect stay under each provider's own billing and spend limits (we recommend setting a limit inside those accounts too). |
| "I already have a freelancer or part-time developer." | Having a developer on the team is not a disqualifier. Some founders use Soleur for an independent readiness assessment and structured delivery alongside existing help. |
| "What about pricing?" | There are no public prices during beta. We review your product and agree scope and commercial terms one-to-one before any paid work starts. |
| "Do you handle health, government, or fintech/crypto products?" | Not during beta — regulated data workloads are excluded so we can maintain strict safety boundaries while validating with our first design partners. |
| "What happened to the self-hosted CLI plugin?" | The self-hosted BSL 1.1 CLI library remains available on GitHub and in our developer docs (linked in the site footer) for technical builders. |

---

## Target Audience

### Primary Beachhead: Segment B

- **Who:** Non-technical solo founders or small teams (`≤5` people), EU or US.
- **Product:** Existing SaaS product (B2B or B2C; no B2B restriction).
- **Stage & Revenue:** Pre-launch (ready to onboard users with a target launch date), beta, or early paying customers (`≤$10K` MRR).
- **Triggers:**
  - Freelancer, agency, or technical co-founder just left.
  - First business customer sent a security questionnaire.
  - App broke or slowed down with real users.
  - A concrete launch date is set and the founder wants to know what could break.
- **Disqualifiers (beta cohort):** Regulated data (government, health, fintech/crypto), unsupported stack (partners 1–5 scoped to TypeScript/JavaScript and Python web monoliths), or non-founder-owned code/accounts. Having an in-house developer is **not** a disqualifier.

---

## Channel Strategy

### Principle: Warm Introductions First, Organic Search Second, Zero Paid Ads

During design-partner validation (3–5 true Segment B partners), warm founder introductions outperform cold traffic by an order of magnitude. No paid acquisition until organic conversion and partner retention validate.

| Channel | Role | Priority | Notes |
|---|---|---|---|
| **Angel investors, VCs & startup incubators** | Warm introductions to portfolio founders hitting the MVP → Production wall | **P0** | Primary source for 10–17 external readiness assessments. Uses `knowledge-base/sales/segment-b-outreach-templates.md` (**do not send before Wave 2b is live**). |
| **Website (`soleur.ai`)** | Convert referrals & search visitors to Beta Tester applications (`/pricing/#apply`) | **P0** | Price takedown live first; full Segment B rewrite + `/api/apply` in Wave 2a/2b. |
| **LinkedIn (Jean Deruelle personal + Company)** | Reach non-technical founders, angels, and incubator directors directly | **P1** | Founder-language stories on MVP readiness, handover risks, and engineering controls. |
| **Organic Search / Blog (`soleur.ai/blog/`)** | Capture high-intent founder queries ("technical cofounder", "fractional CTO alternative", "maintain my Lovable app") | **P1** | Resumes after Wave 2b ships; General register per `brand-guide.md > ### Blog`. |
| **X/Twitter (`@soleur_ai`)** | Founder build-in-public updates and amplification | **P2** | Respect banned-claims list and claim-plus-control rule. |
| **GitHub / Discord / Self-hosted BSL 1.1 docs** | Secondary technical-builder surface | **P3** | Footer/GitHub only; never the primary commercial funnel. |

---

## KPIs and Validation Gates

| Metric | Target (Design-Partner Phase) | Source |
|---|---|---|
| External qualified Segment B assessments delivered | 10–17 | Application intake (`beta_applications`) + sales pipeline |
| True Segment B design partners passing end-to-end acceptance test | **3–5** (excluding non-ICP learning exceptions Skouer & Network Sealant) | `knowledge-base/sales/segment-b-qualification-scorecard.md` |
| Checklist-to-paid conversion | ≥30% (hypothesis) | Partner pipeline |
| Time to go-live | ≤30 days (hypothesis) | Partner onboarding tracking |
| Unapproved consequential actions | **0** (hard requirement) | Approval logs |
| Month-3 retention | ≥70% (hypothesis; report numerator/denominator) | Cohort tracking |
| Application form starts (wizard decision trigger) | ~30 starts → evaluate 3-step mobile wizard (#14003) | Plausible `Apply Form Start` |

---

## What This Strategy Does NOT Include

1. **Paid advertising** before Segment B retention and unit economics validate.
2. **Public price tables or `$49/$149/$499` BYOK tiers** during beta.
3. **CaaS-first outbound or new automated CaaS blog posts** while Wave 0–2b executes.
4. **Enterprise marquee marketing** (`$10K–$100K/mo` track parked until after the Jan–Feb funding decision or 3 partners pass the acceptance test).
5. **Compliance certification claims** (`SOC 2`, `ISO 27001`, `HIPAA`, `GDPR certified`), `"24/7"` / `"fully autonomous"` promises, or unqualified spend-ceiling / zero-overage guarantees (see `brand-guide.md` §Banned claims).

---

## Cascade Documents

| Document | Path | Contents |
|---|---|---|
| Brand Guide | `knowledge-base/marketing/brand-guide.md` | Segment B voice, claim-plus-control rule, banned claims, channel notes |
| Content Strategy | `knowledge-base/marketing/content-strategy.md` | Segment B content pillars, founder search queries, pause/resume rules |
| Recruitment Templates | `knowledge-base/marketing/recruitment-messaging-templates.md` | Direct beta-tester recruitment templates (do not send before Wave 2b) |
| Sales Scorecard | `knowledge-base/sales/segment-b-qualification-scorecard.md` | Eligibility filter, Skouer & Network Sealant non-ICP exception tags |
| Sales Outreach | `knowledge-base/sales/segment-b-outreach-templates.md` | Angel, VC, and incubator introduction templates (do not send before Wave 2b) |
| Pricing Strategy | `knowledge-base/product/pricing-strategy.md` | Commercial principles (no public prices), Segment B competitive anchors |
| SEO Refresh Queue | `knowledge-base/marketing/seo-refresh-queue.md` | Held empty during Wave 0–2a; Segment B rows added in Wave 2b |
| Campaign Calendar | `knowledge-base/marketing/campaign-calendar.md` | Reflects parked legacy distribution files during the realignment pause |
