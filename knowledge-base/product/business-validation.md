---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: quarterly
owner: CPO
depends_on: []
---

# Business Validation: Soleur — Segment B (AI Engineering Department)

## Status: Unvalidated Hypothesis (2026-12-12 Realignment)

**Verdict: HYPOTHESIS — VALIDATE WITH 3–5 SEGMENT B DESIGN PARTNERS.**

Following beta-tester and advisor interviews (Nov–Dec 2026), Soleur pivoted its initial beachhead from **Company-as-a-Service (8 departments for solo founders)** to **Segment B: Your AI Engineering Department, led by a persistent AI CTO, taking over ongoing engineering of an existing SaaS product for non-technical founders and small teams (`≤5` people, pre-revenue or `≤$10K` MRR)**. The 8-department Company-as-a-Service platform stays our **Phase 2+ long-term vision**, and **Segment A (Idea → MVP)** is the follow-up segment.

**Segment B is currently an unvalidated hypothesis.** The validation test is concrete: **3 design partners passing the Segment B end-to-end acceptance test** (onboard an eligible existing SaaS repo, complete a read-only production-readiness assessment, deliver founder-approved changes through tests/review/deploy verification, and demonstrate persistent AI CTO architectural continuity across subsequent tasks), alongside willingness-to-pay evidence under the three-part commercial model.

**Non-ICP learning exceptions:** Current early testers **Skouer** (self-hosted CLI alpha on Clever Cloud + PostgREST) and **Network Sealant** (Segment A greenfield profile) remain active learning pilots, but are explicitly tagged as **non-ICP exceptions** and excluded from Segment B conversion and retention metrics.

---

## Gate-by-Gate Assessment (Segment B)

| Gate | Result | Summary (2026-12-12) |
|---|---|---|
| **1. Problem** | **PASS (directional)** | Non-technical founders who built a SaaS MVP with a freelancer, agency, or DIY AI tool (Lovable, Bolt, Cursor) hit an acute wall at launch: security/auth fears, broken releases, departed contractors, and high agency retainers. |
| **2. Customer (ICP)** | **CONDITIONAL PASS** | Tightly scoped operational eligibility filter: non-technical founder/small team (`≤5`), existing SaaS (B2B or B2C), pre-revenue or `≤$10K` MRR, founder-owned GitHub repo, TypeScript/JS or Python web monolith for partners 1–5, no regulated data (gov, health, fintech/crypto). Having an in-house developer is not a disqualifier. Named external Segment B pipeline must grow to 10–17 audits via angel/VC/incubator intros. |
| **3. Competitive Landscape** | **CONDITIONAL PASS** | Segment B competes against real engineering spend — dev agencies (`$3K–$15K+/mo`), freelancers (`$2K–$6K/mo`), fractional CTOs (advisory-only), DIY AI builders (Lovable/Bolt/Cursor DIY), and autonomous coding agents (Devin, Cofounder). Soleur differentiates on continuous AI CTO ownership + git-tracked memory in the founder's repo + founder approvals + founder-set monthly spending limits (pausing new work without approval) + human team review during beta. |
| **4. Demand Evidence** | **UNVALIDATED (FLAG)** | Zero true Segment B design partners have passed the end-to-end acceptance test yet (Skouer and Network Sealant are non-ICP exceptions). Beta Tester intake (`/api/apply`, Wave 2a) and public Segment B positioning (Wave 2b) are in progress. |
| **5. Business Model** | **UNVALIDATED (CONDITIONAL)** | No public prices during beta; 3-part commercial model (monthly AI CTO plan + approval-gated metered execution + direct founder-billed 3P infra) with terms agreed per partner. Internal `~$1,000/mo` founder budget hypothesis and `<40%` cost-to-serve target are unvalidated; moving from BYOK to managed execution re-introduces variable inference, sandbox, retry, and human-review COGS (see `knowledge-base/finance/cost-model.md`). Note: `#14404` PR D (if/when enabled after gates clear) is a time-bounded customer-BYOK exception (stop-new-requests, direct provider billing) and does not substitute for Model 1 managed-billing unit-economics validation. |
| **6. Minimum Viable Scope** | **CONDITIONAL (IN PROGRESS)** | Core team of 4 + advisors operates the deployed web platform (`app.soleur.ai`) and self-hosted BSL 1.1 CLI engine. However, multi-tenant Segment B readiness still requires: Wave 2a/2b site & intake, Wave 2b partner mode in app (`FR2b`), and Wave 3 trust/legal/billing P0 gates (Gate A legal before any partner touches production; Anthropic ZDR, Better Stack DPA, MFA AAL2, reservation-aware credit/spend-limit ledger with fail-closed stop-new-requests enforcement, least-privilege customer GitHub App, Takeover & Offboarding Runbook before Paid Partner #2+). |

---

## Segment B Acceptance Test & Validation Protocol

### End-to-End Acceptance Test (Definition of Proof)

A true Segment B design partner counts as validated only when all five hold:

1. **Read-only onboarding:** Soleur connects to the founder's existing GitHub repository, maps architecture/dependencies into the repo's git-tracked knowledge base, and delivers a plain-language Production Readiness Checklist with risk, effort, cost estimate, and go-live blocker flags.
2. **Manual go/no-go + Legal Gate A:** Soleur's team approves takeover feasibility; the founder signs the design-partner agreement, Art. 28 DPA, and access/service-boundaries schedule before any production work begins.
3. **Approved delivery loop:** The AI CTO proposes a feature or readiness-gap fix plan (what, why, cost, time, risk); the founder approves it in the web app; engineering agents implement, test, and run security checks; changes deploy through the founder's own GitHub Actions + Environments (`ADR-030` Approach A) and pass post-deploy verification.
4. **Persistent continuity:** On subsequent tasks, the AI CTO retrieves and applies the prior architectural decisions, readiness findings, and operational history without the founder re-explaining the codebase.
5. **Commercial willingness-to-pay:** The partner validates ongoing recurring value and agrees to paid terms under the 3-part commercial model (or provides concrete evidence of why not).

### Validation Targets (Design-Partner Cohort)

- **10–17 external readiness assessments** sourced via angel investors, VCs, incubators, and `soleur.ai/pricing/#apply`.
- **3–5 true Segment B design partners** passing the acceptance test above (excluding Skouer and Network Sealant).
- **Zero unapproved consequential actions** (hard requirement).
- **Measured direct unit economics** (inference + sandbox + observability + unbillable retries + shadow-priced human engineering hours) at 100% credit redemption ahead of the Jan–Feb 2027 funding decision.

### Kill / Re-Evaluation Criteria

- If fewer than 3 of 10–17 qualified assessments convert to active design partners, re-examine offer framing, eligibility scope, or assessment friction before expanding engineering scope.
- If human engineering intervention and retry waste keep direct cost-to-serve structurally above target even after workflow tuning, re-price or narrow supported stacks before scaling past partner #5.
- The enterprise marquee-customer track (`$10K–$100K/mo`) stays **parked** until either the Jan–Feb funding decision or 3 design partners pass the acceptance test.

---

## Competitive Context (Segment B Summary)

Full competitive analysis lives in `knowledge-base/product/competitive-intelligence.md` and battlecards in `knowledge-base/sales/battlecards/`:

- **Primary Segment B alternatives (Tier 0 for deals):** Dev Agencies & Freelancers, Fractional CTOs, DIY AI Builders (Lovable, Bolt, Cursor DIY), and Autonomous Coding Agents (Devin, Cofounder).
- **Phase 2+ vision competitors (not used for Segment B deals):** Anthropic Cowork, Polsia, NanoCorp, Notion AI Custom Agents, Paperclip, Tanka.
- **License truth:** Soleur's self-hosted CLI repository is licensed under **BSL 1.1** (since v3.1.0+, not Apache-2.0) and is positioned in the site footer/GitHub as a developer secondary surface.

---

## Historical Record: June 2026 Company-as-a-Service Validation Verdict

*Preserved for institutional continuity — superseded as primary beachhead on 2026-12-11 (`#13980`).*

- **2026-03-22 & 2026-06-08 CaaS validation:** Evaluated "Company-as-a-Service (8 departments for solo founders)" with a `$49/mo` BYOK hypothesis. Five+ founder conversations validated broad solo-founder pain but rejected CLI/plugin delivery, prompting the web-platform build (`app.soleur.ai`, deployed June 2026). The June 2026 re-validation held a `PIVOT` verdict because external adoption, activation across `2+` non-engineering domains, and willingness-to-pay remained unmeasured (zero external paid conversions).
- **Why we narrowed to Segment B in Dec 2026:** Follow-up founder and advisor interviews showed that non-technical founders with an existing SaaS have immediate, budgeted engineering pain (launch safety, broken MVPs, security questionnaires, contractor churn) that anchors at engineering-department value rather than `$49` consumer tools. Winning engineering takeover first builds the trust, revenue, and codebase memory required to unlock the 8-department CaaS vision in Phase 2+.
- **Archived research:** Synthetic CaaS personas and interview-guide findings from March 2026 are archived under `knowledge-base/product/research/archive/` (moved in Wave 1).
