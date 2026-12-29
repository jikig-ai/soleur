---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: monthly
owner: CRO
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/sales/segment-b-qualification-scorecard.md
  - knowledge-base/product/pricing-strategy.md
---

# Segment B Investor & Incubator Outreach Templates

> **SEND GATE: DO NOT SEND BEFORE WAVE 2B IS LIVE ON `soleur.ai`.**
> Wait until the Wave 2b `soleur.ai` rewrite (`Your AI Engineering Department` homepage, `/pricing/#apply` Beta Tester application form, `/ai-cto/` pillar, and live `/api/apply` route) is verified in production. Sending investors or incubator directors to a site still showing legacy CaaS copy undermines credibility immediately.

**Purpose:** Warm introduction templates for angel investors, early-stage VCs, and startup incubator/accelerator directors to source **10–17 qualified Segment B readiness assessments** (converting 3–5 true Segment B design partners).

---

## Template 1: Angel Investor / Pre-Seed VC (Warm Portfolio Intro Request)

**Subject:** Quick question — any non-technical SaaS founders stuck between MVP and production?

> Hi [Name],
>
> Hope you're well. Quick note on what our team of four is building at Soleur (`https://soleur.ai`): we're building **Your AI Engineering Department**, led by a persistent AI CTO, specifically for non-technical founders and small teams (`≤5` people) who already have a working SaaS MVP — built by a freelancer, agency, or with Lovable/Bolt/Cursor — and now need to get it safely into production and keep shipping without hiring an agency or full-time engineers.
>
> How we work during beta:
>
> - We start with a **read-only production-readiness check** on their GitHub repository so they see what could break before launch (auth, security, backups, deploy safety), with plain-language cost and time estimates.
> - **Founders stay in full control:** they approve every production release before it ships, set a monthly spending limit so new work pauses for their approval once reached (work already running still finishes, and any external provider accounts they connect follow their own billing limits), and keep full ownership of their code, GitHub repo, cloud accounts, and domains.
> - **Human review during beta:** our engineering team reviews the AI CTO's work alongside them and handles escalations during business hours (Mon–Fri, CET).
>
> We're opening **3–5 Beta Tester spots** right now for non-regulated SaaS products (TypeScript/JS or Python; no government, health, or fintech/crypto during beta). No public prices — we agree scope and terms one-to-one before any paid work.
>
> Do 1 or 2 founders in your portfolio come to mind who just lost a freelancer, are staring at a launch date, or need to harden a DIY MVP? Happy to send a 2-sentence forwardable blurb or point them to `https://soleur.ai/pricing/#apply`.
>
> Best,
> [Your name]

---

## Template 2: Startup Incubator / Accelerator Program Director

**Subject:** Read-only launch-readiness check for non-technical SaaS founders in [Program Name]

> Hi [Name],
>
> I'm reaching out because many non-technical founders coming out of [Program Name] hit the same wall right after Demo Day or early prototype validation: they built a SaaS MVP with a contractor or Lovable/Bolt, and now real users or their first business customer are asking questions about reliability and security — before they have the runway to hire a full-time CTO or pay `$5K–$15K/mo` to an agency.
>
> Our 4-person team is building **Soleur** (`https://soleur.ai`) — an AI Engineering Department led by a persistent AI CTO that takes over ongoing engineering for existing SaaS MVPs. Founders keep full ownership of their code and cloud accounts, approve every production release before it ships, set a monthly spending limit that pauses new work until they approve more (work already running still finishes, and their own provider accounts follow their own billing limits), and get human engineering review from our team during beta (Mon–Fri, CET business hours).
>
> We're selecting 3–5 Beta Testers from our current cohort window (non-regulated SaaS products on TypeScript/JS or Python, founder-owned GitHub repo; having a developer or freelancer on the team is fine). If helpful for your current batch, I'd love to offer a short office-hours slot or share our Beta Tester application link (`https://soleur.ai/pricing/#apply`) with founders who fit.
>
> Would you be open to a quick 10-minute chat this week?
>
> Best,
> [Your name]

---

## Template 3: Forwardable Blurb (For an Investor or Advisor to Paste to a Founder)

> **Forwardable intro:**
>
> Meet [Your name] from Soleur (`https://soleur.ai`). Their 4-person team is building an AI Engineering Department (led by a persistent AI CTO, with human engineering review during beta) for non-technical founders who already have a SaaS MVP and need to launch safely, fix bugs, and ship features without hiring an agency or full-time engineering team. They start with a read-only readiness check on your GitHub repo, you approve every production release before it ships, you set a monthly spending limit that pauses new work until you approve more (work already running still finishes and your own provider accounts bill under their own limits), and you keep full ownership of your code and hosting. They're taking on 3–5 Beta Testers right now (non-regulated SaaS, TypeScript/JS or Python) and agreeing terms one-to-one — short application here: `https://soleur.ai/pricing/#apply`.

---

## Sending Guardrails

1. **Wave 2b gate:** Confirm `https://soleur.ai/` shows `"Your AI Engineering Department"` and `https://soleur.ai/pricing/#apply` submits cleanly before sending a single email.
2. **No banned claims:** Never write `"fully autonomous"`, `"24/7"`, `"replace your CTO"`, `"automatic rollback"`, unqualified spend-ceiling or zero-overage guarantees (see `brand-guide.md` §Banned claims), compliance certifications, `"billion-dollar"`, `"Stop hiring"`, `"8 departments"`, `"60+ agents"`, or public prices (`$49/$149/$499`).
3. **Always state exclusions & CLO approval scoping up front:** Non-regulated SaaS only (no gov, health, fintech/crypto); TypeScript/JS or Python monoliths; Mon–Fri CET business hours during beta. When using `"You approve every change before it ships"`, scope `"ships"` to production releases via founder PR/repo merge approval (CLO Conditions C1–C2 in `signoffs.md`) — never frame it as an unmeasured runtime guarantee, and never promise a free assessment without per-partner agreement.
4. **Score every reply** through `knowledge-base/sales/segment-b-qualification-scorecard.md` and log non-ICP referrals separately.
