---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: monthly
owner: CRO
depends_on:
  - knowledge-base/product/competitive-intelligence.md
competitor: Dev Agencies & Freelancers
tier: 0
convergence_risk: Low
---

# Battlecard: Dev Agencies & Freelancers

## Quick Facts

| Field | Value |
|---|---|
| **Alternative** | Traditional software development agencies (`$3,000–$15,000+/mo` retainer or `$10K–$50K+` project blocks) and independent freelance developers (`$60–$150/hr`, typically `$2,000–$6,000/mo` part-time). |
| **Target Buyer** | Non-technical SaaS founders who need ongoing development, bug fixes, and launch readiness without hiring a full-time engineering team. |
| **Core Strength** | Familiar human relationship; can handle arbitrary custom stacks or regulated industries when vetted well. |
| **Core Failure Modes** | High fixed burn for pre-revenue / `≤$10K` MRR founders; rotating junior devs; single-person bus factor when a freelancer leaves; opaque hourly billing and scope overruns; undocumented codebases; agency-owned repos or hosting accounts. |

## When You Will Encounter This

- A founder's freelancer or agency just finished the MVP and either left, raised rates, or became unresponsive.
- A founder is comparing agency retainers (`$5K–$15K/mo`) against their runway before first paying customers.
- A founder already has a freelancer and wants an independent technical readiness check before launch (note: having a developer on the team is **not** a disqualifier).

## Differentiator Table

| Dimension | Dev Agencies & Freelancers | Soleur (AI Engineering Department) | Advantage |
|---|---|---|---|
| **Institutional memory** | Leaves when the contractor rotates or quits; rarely documented | Git-tracked engineering memory inside your own GitHub repo — architecture, decisions, readiness checks, and incident history stay with you | Soleur |
| **Budget predictability** | Hourly creep, change-order friction, or high fixed retainers | Upfront plain-language cost, time, and risk estimate before work starts; **founder-set monthly spending limit — Soleur pauses new work at your limit until you approve more (work already running still finishes, and your own provider accounts bill under their own limits)** | Soleur |
| **Approval & visibility** | Status calls and opaque technical jargon | Plain-language approval cards (**you approve every change before it ships**); clear go-live blocker checklist | Soleur |
| **Quality & security verification** | Depends entirely on the individual contractor's discipline | Automated tests, multi-specialist code & security review, plus **human review by the Soleur team during beta** | Soleur |
| **Asset ownership** | Agencies sometimes hold repos, domains, or cloud billing | Founder keeps 100% ownership of GitHub repo, cloud accounts, domains, and billing; deploys via your GitHub Actions + Environments | Soleur |
| **Regulated / exotic stacks** | Agencies can staff niche stacks or regulated compliance work | Beta is scoped to non-regulated TypeScript/JS and Python SaaS web monoliths | Agencies (outside beta scope) |

## Talk Tracks

### "I'm thinking about hiring a freelance developer instead."

**Response:** "A good freelancer can be great — until they take a full-time job, get busy with another client, or ship code you have no way to verify. With Soleur, your engineering memory lives as readable files in your own GitHub repo, every task gets a plain-language plan and cost estimate before work starts, automated tests and security checks run on every change, and our team reviews AI CTO output during beta (Mon–Fri, CET business hours). You also set a monthly spending limit so we pause starting new work once you reach it until you approve more — work already running still finishes and any provider accounts you own bill directly under your own limits, so you never get silently enrolled in unapproved extra work."

### "My agency quoted $8,000/month to maintain my MVP."

**Response:** "Agencies price for human billable hours and account-management overhead, which is hard to justify at pre-revenue or early MRR. Soleur gives you an AI Engineering Department built for this exact stage: a monthly AI CTO plan with bundled work, metered execution only after you approve each upfront estimate, a monthly spending limit that pauses new work until you approve more (work already running still finishes), and third-party hosting and any connected provider accounts billed directly in your own name under their own limits. We agree scope and terms one-to-one after a read-only readiness check — no public price tiers."

### "I already have a freelancer working part-time — does that disqualify me?"

**Response:** "Not at all. Having a developer or freelancer on the team is not a disqualifier. Several founders want an independent production-readiness check and structured engineering governance alongside existing help so they know what's safe to launch."

## Guardrails for Reps

- **Be honest about beta boundaries:** If the founder runs a regulated workload (health, government, fintech/crypto) or an unsupported stack (outside TypeScript/JS or Python web monoliths), say so immediately — do not oversell against an agency that can legally take it.
- **No public dollar prices** for Soleur during beta; agree terms per partner after the read-only assessment.
- **Pair every claim with its control** (approvals, monthly spending limit that pauses new work with the running-work/provider-billing caveat, human beta review, Mon–Fri CET business hours, founder ownership). Never promise unqualified spend-ceiling or zero-overage guarantees (see `brand-guide.md` §Banned claims).
