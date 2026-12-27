---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: monthly
owner: CRO
depends_on:
  - knowledge-base/product/business-validation.md
  - knowledge-base/product/pricing-strategy.md
---

# Segment B Design-Partner Qualification Scorecard

Operational eligibility filter and pilot-metric tagging rules for Soleur's **Segment B beachhead (Your AI Engineering Department, led by a persistent AI CTO, for non-technical founders with an existing SaaS MVP)**.

Target for the initial design-partner cohort: **10–17 external readiness assessments** → **3–5 true Segment B design partners** passing the end-to-end acceptance test.

---

## 1. Eligibility Filter (As Amended at Wireframe Review, 2026-12-11)

| Dimension | Eligible (Segment B Cohort) | Screen / Notes |
|---|---|---|
| **Founder / Team** | Non-technical solo founder or small team (`≤5` people) | EU or US geography initially. |
| **Product** | Existing **SaaS** application | **No B2B restriction** (amended 2026-12-11: B2B or B2C SaaS both eligible). |
| **Stage & Revenue** | Pre-launch (ready for users / committed launch date), beta, or **early paying customers** (`≤$10K` MRR) | Excludes idea-only greenfield (Segment A follow-up) and `$10K–$100K/mo` enterprise marquee deals (parked). |
| **Developer on Team** | Optional — **NOT a disqualifier** | Amended 2026-12-11: having an in-house developer or freelancer is asked for context only; some founders want an outside view and structured readiness/delivery. |
| **Codebase & Ownership** | Founder-controlled GitHub repository with accessible build instructions | Founder owns code, cloud accounts, domains, and billing. (`"Not sure"` triggers manual ownership verification during onboarding.) |
| **Stack (Partners 1–5)** | TypeScript/JavaScript or Python web monolith (or conventional frontend/backend) | Complex distributed architectures and unsupported runtimes are out of scope for partners 1–5. |
| **Hosting / Deploy Plane** | Deployed via tenant-owned **GitHub Actions + Environments** (`ADR-030` Approach A) | Soleur holds zero customer cloud credentials. (`"I don't know"` is reviewed during read-only assessment.) |
| **Data Classification** | **Non-regulated business data only** | **HARD DISQUALIFIER during beta:** government, health/HIPAA, or fintech/crypto regulated workloads → polite `"not a fit yet"` state. |
| **Support & Governance** | Founder agrees to written service boundaries, approvals, a monthly spending limit (pausing new work at the limit; running work finishes and any connected external provider accounts follow their own billing and spend limits), and Mon–Fri CET business-hours escalation | Legal **Gate A** (signed design-partner agreement, executed Art. 28 DPA in `tenant-dpa-register.md`, access/authorization schedule) must clear **before any partner touches production, paid or not**. |

---

## 2. Scoring Rubric (Intake Triage — 0 to 10)

Every Beta Tester application (`/pricing/#apply`) or warm referral is scored before scheduling the read-only assessment:

| Criterion | Points | Scoring Rule |
|---|---:|---|
| **Regulated data = No** | Hard gate | **Required.** `"Yes"` = automatic `"not a fit yet"` (do not store answers; optional `regulated-waitlist` opt-in only). |
| **Existing SaaS + founder-owned GitHub** | 0–3 | 3 = live/ready SaaS in founder's own GitHub org; 1 = `"Not sure"` (needs verification); 0 = no codebase yet (Segment A) or agency holds repo. |
| **Supported stack & deploy fit** | 0–2 | 2 = TypeScript/JS or Python monolith with standard GitHub Actions/CI; 1 = minor migration needed; 0 = unsupported stack / complex distributed infra. |
| **Acute trigger & timeline** | 0–3 | 3 = immediate trigger (freelancer left, launch date `<60` days, customer security questionnaire, live users hitting bugs); 1 = exploratory; 0 = no urgency. |
| **Budget & decision-maker readiness** | 0–2 | 2 = founder is sole/primary decision-maker aligned with ongoing engineering department spend; 1 = co-founder sign-off needed; 0 = expecting `$20–$49/mo` DIY tool pricing. |

- **8–10 points:** Priority fast-track → schedule 15-minute scope call and read-only assessment.
- **5–7 points:** Clarify open questions (`Not sure` on GitHub/hosting, stack verification) before committing assessment hours.
- **0–4 points or hard gate failed:** Polite decline / `"not a fit yet"` (route Segment A to future follow-up; route regulated-data founders to `regulated-waitlist` if opted in).

---

## 3. Non-ICP Learning Exceptions (Mandatory Metric Hygiene)

> **CRITICAL REPORTING RULE:** The two pre-realignment alpha accounts below remain valuable learning pilots, **but MUST be tagged as `non-ICP learning exceptions` and excluded from Segment B conversion, time-to-go-live, cost-to-serve, and Month-3 retention metrics.** Mixing them into Segment B denominators distorts validation ahead of the Jan–Feb 2027 funding decision.

| Account | Recorded Date | Actual Profile | Exception Tag | Allowed Use |
|---|---|---|---|---|
| **Skouer** | 2026-08-06 | Self-hosted CLI plugin alpha; Clever Cloud + PostgREST stack | `non-ICP learning exception` (CLI/non-standard stack) | Engineering & workflow learning only; **exclude** from Segment B cohort metrics. |
| **Network Sealant** | 2026-09-28 | Segment A greenfield profile (hosted web onboarding pending Art. 28(3) instrument) | `non-ICP learning exception` (Segment A greenfield) | Onboarding & Segment A learning only; **exclude** from Segment B cohort metrics. |

### Parked Track

- **Enterprise / Marquee track (`$10K–$100K/mo` enterprise accounts):** Explicitly **parked** as a strategic risk. Do not pursue or customize roadmap for marquee accounts until either the Jan–Feb 2027 funding decision or 3 true Segment B design partners pass the acceptance test.

---

## 4. End-to-End Acceptance Test (Counts Toward the 3–5 Partner Goal)

A qualified Segment B account counts as a validated design partner only when:

1. Read-only Production Readiness Checklist delivered from their GitHub repo.
2. Manual founder go/no-go + Legal Gate A executed before production work.
3. At least one approved change (readiness fix or feature) shipped through automated tests, security checks, human beta review, and tenant GitHub Actions deploy verification.
4. Subsequent task proves persistent AI CTO memory continuity (prior architecture and decisions applied without re-explaining).
5. Partner confirms commercial willingness to continue under the 3-part model (or documents concrete objection).
