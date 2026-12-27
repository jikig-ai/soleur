---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: quarterly
owner: CPO
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/product/business-validation.md
---

# Vision

> "Your AI Engineering Department — led by a persistent AI CTO that takes your existing SaaS from MVP to production, with you in control of every change and every dollar."

---

## Mission

Soleur gives non-technical founders and small teams an accountable **AI Engineering Department**, led by a persistent **AI CTO**, that takes over the ongoing engineering of an existing SaaS product — making it safer to launch, delivering founder-approved features and fixes, verifying releases, and supporting scoped maintenance without requiring the founder to recruit or manage an engineering team.

Engineering ownership means accountable execution of agreed work within written service and support boundaries — never a transfer of legal, product, or infrastructure ownership. The founder keeps their source code, GitHub repositories, cloud accounts, domains, and final approval authority over every consequential change.

The name Soleur is a portmanteau of Solo and Solar — entrepreneur energy and light to better the world.

---

## Beachhead & Long-Term Trajectory

### Primary Beachhead: Segment B (MVP → Production)

**Target:** Non-technical solo founders or small teams (`≤5` people) with an existing SaaS product (pre-revenue or `≤$10K` MRR) who need to launch safely, fix what breaks, and ship ongoing improvements without hiring an agency or full-time engineering team. Having an in-house developer or freelancer is not a disqualifier — some founders want an outside technical view and structured delivery.

**Core offer:** A persistent AI CTO backed by specialized engineering agents and human review from the Soleur team during beta. Soleur connects to the founder's GitHub repository, runs a read-only production-readiness assessment, builds a prioritized remediation and feature roadmap with time and cost estimates, implements approved changes through tests and security checks, ships through the founder's existing CI/CD (tenant-owned GitHub Actions + Environments), and monitors production with Mon–Fri CET business-hours escalation.

**Channels:** Direct founder/angel/VC/incubator introductions, `soleur.ai`, LinkedIn, X/Twitter, founder-language blog content.

### Follow-Up Segment: Segment A (Idea → MVP)

Non-technical founders who have an idea but no codebase yet and want an opinionated, supported stack to build their first SaaS MVP. Addressed after Segment B validates with 3–5 design partners passing the end-to-end acceptance test.

### Phase 2+ Long-Term Vision: Company-as-a-Service (CaaS)

Once Soleur proves reliable, accountable AI engineering delivery for Segment B founders, the platform expands horizontally across the rest of the company — marketing, legal, operations, product, finance, sales, and support — sharing the same compounding, git-tracked institutional memory. The 8-department Company-as-a-Service platform remains our explicit **Phase 2+ long-term vision**, not the current beta offer.

### Secondary Channel: Self-Hosted CLI Plugin (BSL 1.1)

Technical builders who live in terminal coding harnesses can self-host Soleur's full multi-domain agent library under the **BSL 1.1** license. It is linked from the site footer and GitHub as a developer-facing secondary surface, not the primary commercial funnel.

---

## Value Proposition

### Claim-Plus-Control Positioning

Every capability claim Soleur makes is paired with the control that backs it:

- **Persistent AI CTO + coordinated engineering agents** — paired with **human review by the Soleur team during beta**.
- **Ships features, fixes bugs, and closes readiness gaps** — paired with **"You approve every change before it ships"** (plan, cost, time, and risk shown before work runs).
- **Managed execution without hiring an agency or full-time engineers** — paired with **founder-set monthly spending limits that pause new billable work until you approve raising the limit**.
- **Works directly in your existing codebase and hosting** — paired with **full founder ownership** of source code, GitHub org, cloud accounts, and domains.
- **Watches your app and fixes what breaks, with your approval** — paired with **Mon–Fri, CET business-hours response** during beta (never "24/7" or "fully autonomous").

### Commercial Model Principles (No Public Prices During Beta)

Commercial terms are agreed one-to-one with each beta partner before any paid work begins. Every engagement follows three principles:

1. **Monthly AI CTO plan** including a set amount of AI CTO work and ongoing architectural continuity.
2. **Approval-gated metered execution** for extra engineering work — billed by use only after founder approval, pausing new billable work once recorded spend and pending reservations reach the founder's monthly spending limit until the founder approves raising it (already-dispatched upstream inference turns may finish before a pause takes effect; Model 1 commercial settlement terms are finalized in Wave 3 MSA/ToS v3).
3. **Transparent third-party infrastructure** — hosting, domains, and email providers remain directly in the founder's own accounts under each provider's own billing and spend limits, with zero pass-through billing from Soleur.

*(Bring-Your-Own-Key encryption remains a technical architecture option and exception path under `ADR-004`, not the primary commercial model for Segment B. Where Bring-Your-Own-Key (BYOK) applies — existing Anthropic BYOK accounts, self-hosted BSL 1.1 CLI, or gated design-partner exceptions under `ADR-004` / `#14404` — Soleur enforces stop-new-requests limits only; the customer pays their model provider directly for all usage on their key, including in-flight turns and late-reported adjustments.)*

---

## Key Differentiators

### 1. Continuous Engineering Relationship & Compounding Memory

Freelancers rotate and chat tools forget everything between prompts. Soleur maintains a git-tracked knowledge base inside the founder's repository — architecture decisions, readiness findings, incident history, and domain context — backed by local semantic recall (`ADR-337`) with zero third-party search vendors. Every approved task makes the next assessment, plan, and review faster and safer.

### 2. Accountable Lifecycle, Not Isolated Code Generation

DIY AI builders generate prototypes quickly and leave founders stranded when production breaks. Soleur runs an end-to-end engineering lifecycle — read-only assessment, plain-language plan with cost/time/risk estimate, founder approval, sandboxed implementation, regression tests, multi-specialist code and security review, release verification, and post-deploy health checks.

### 3. Founder Ownership & Explicit Service Boundaries

No proprietary lock-in, no revenue share, and no black-box cloud custody of customer credentials. Deploys flow through the founder's own GitHub Actions and Environments (`ADR-030` Approach A). Service boundaries, regulated-data exclusions (no government, health, or fintech/crypto workloads during beta), and offboarding terms are written down before production work begins.

### 4. Team-Backed Beta Execution

Soleur is built and operated by a **core team of 4 plus advisors** (not a solo side project). During beta, human engineers review AI CTO output and handle business-hours escalations while the platform earns autonomy through measured evidence.

### 5. PWA-First Web Experience

Founders review readiness checklists, discuss tradeoffs with their AI CTO, and approve consequential changes from any browser or mobile device. Notifications via email or Slack deep-link straight to the authenticated approval card in the web app.

---

## Long-Term Horizon

First: prove that an AI Engineering Department led by a persistent AI CTO can safely take over, launch, and maintain real SaaS products for non-technical founders (3–5 design partners passing the Segment B acceptance test).

Next: expand to Segment A (idea to production-ready MVP on an opinionated stack) and, in Phase 2+, grow into the full Company-as-a-Service platform where the same compounding knowledge base connects engineering to every other business department.
