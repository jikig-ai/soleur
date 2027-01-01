---
last_updated: 2027-01-01
last_reviewed: 2026-12-25
review_cadence: monthly
owner: CRO
depends_on:
  - knowledge-base/product/competitive-intelligence.md
competitor: DIY AI Builders (Lovable / Bolt / Cursor DIY)
tier: 0
convergence_risk: High
---

# Battlecard: DIY AI Builders (Lovable, Bolt, Cursor DIY)

> **[Freshness note]** Vendor figures must be re-verified before external citation. Lovable (`$25/mo` Pro / `$50/mo` Business, `$6.6B` valuation Dec 2025) and Replit's `$9B` valuation (Mar 2026) were last checked 2026-06-08 in `competitive-intelligence.md`. **Bolt `$25/mo` Pro and Replit `$20–$100/mo` are not in that report, so treat both prices as unverified and do not quote them.** The 2027-01-01 scheduled scan had no web access and re-verified nothing.

## Quick Facts

| Field | Value |
|---|---|
| **Alternative** | Browser-based AI app generators (**Lovable**, **Bolt**, **v0**, **Replit Agent**) and DIY coding in **Cursor**, used directly by non-technical founders to prompt an initial prototype into existence (`$0–$200/mo` + usage credits). |
| **Target Buyer** | Non-technical founders who built their first working SaaS MVP themselves and are now deciding whether to keep prompting it directly or hand off ongoing production engineering. |
| **Core Strength** | Fastest, cheapest way on earth to turn an idea into a clickable prototype (Segment A territory). |
| **Core Failure Modes** | The **"MVP-to-Production Wall"**: silent auth/RLS misconfigurations, broken database migrations, prompt loops that fix one bug while breaking two existing flows, inability to answer a first business customer's security questionnaire, credit-burn frustration, and fear of touching a live app with paying users. |

## When You Will Encounter This

- A founder says: *"I built my app with Lovable / Bolt, and now I have beta users coming — I'm terrified something is broken under the hood."*
- A founder asks: *"Why wouldn't I just keep prompting Lovable or Cursor myself?"*
- A founder asks: *"Do I have to throw away my Lovable/Bolt codebase and start over?"*

## Differentiator Table

| Dimension | DIY AI Builders (Lovable / Bolt / Cursor DIY) | Soleur (AI Engineering Department) | Advantage |
|---|---|---|---|
| **Best stage** | Idea → clickable prototype | **Existing MVP → Production & ongoing SaaS maintenance** | Complementary stages (Soleur owns Segment B) |
| **Security & launch readiness** | Prompt-driven code generation; founder has no way to audit auth, tenant isolation, secrets, or backups | Structured, read-only **Production Readiness Checklist** with explicit non-waivable safety gates and go-live blocker flags | Soleur |
| **Preventing regressions** | Easy to break working flows with a follow-up prompt | Regression tests, multi-specialist code & security review, feature flags + fix-forward, and **human Soleur team review during beta** | Soleur |
| **Who owns technical debugging** | The founder — stuck copy-pasting stack traces into chat | Persistent **AI CTO** owns technical root cause, explains tradeoffs in plain language, and escalates to Soleur's team Mon–Fri CET business hours | Soleur |
| **Ownership & lock-in** | Often tied to builder hosting/templates until manually exported | Works directly in your **founder-owned GitHub repo** and deploys through your own GitHub Actions + Environments | Soleur |
| **Spend control** | Metered credit loops can burn credits fixing the same AI-introduced bug | Upfront cost/time/risk estimate before work starts; **founder-set monthly spending limit — Soleur pauses new work at your limit until you approve more (work already running still finishes, and connected provider accounts follow their own billing limits)** | Soleur |

## Talk Tracks

### "Do I have to rebuild my Lovable/Bolt app from scratch?"

**Response:** "No. Soleur is built specifically to take over an existing TypeScript/JavaScript or Python SaaS repository in your own GitHub account. We start with a read-only production-readiness assessment so you can see exactly what is solid, what blocks a safe launch, and what each fix will cost before we change a single line."

### "Why not just keep using Lovable / Bolt myself?"

**Response:** "Lovable and Bolt are phenomenal for getting an MVP built fast — we're glad founders use them. The job changes the day real customers depend on your app. Prompting an AI builder yourself means you're the one responsible if an update leaks data between customers, breaks billing, or wipes a database table. Soleur gives you an AI Engineering Department: a persistent AI CTO that understands your whole codebase, tests every change, gets human review from our team during beta, and waits for your plain-language approval before anything ships."

### "Lovable costs $25–$50/month. Why would I pay more for Soleur?"

**Response:** "You're comparing a prototyping tool against an ongoing engineering department. Once you have paying customers or a launch date, the real alternative to Soleur isn't a prompting subscription — it's hiring a freelance developer (`$2K–$6K/mo`), an agency (`$3K–$15K+/mo`), or losing your first customers to a preventable outage or failed security check. You set a monthly spending limit so we pause starting new work once you reach it until you approve more (work already running still finishes, and any provider accounts you connect stay under their own billing limits), and we agree scope and terms one-to-one before any paid work."

## Guardrails for Reps

- **Celebrate the founder's DIY MVP** — never insult Lovable, Bolt, or "vibe-coded" apps. Frame Soleur as the natural *next stage* (MVP → Production).
- **Do not quote or confirm builder prices** without checking the vendor's live page first. "Lovable costs $25–$50/month" in the talk-track heading above is what a founder might say; it was last checked 2026-06-08.
- **Check eligibility early:** Confirm the codebase is exported to a **founder-owned GitHub repository** on a supported stack (TypeScript/JS or Python web monolith) and handles **no regulated data** (gov, health, fintech/crypto).
- **Never promise compliance certifications** when founders ask about customer security questionnaires — say Soleur runs technical readiness checks and provides honest evidence-backed findings while legal/regulatory sign-off stays with the founder and counsel.
- **Never promise unqualified spend-ceiling or zero-overage guarantees** (see `brand-guide.md` §Banned claims) — always explain that Soleur pauses starting new work at the limit while running work finishes and connected provider accounts follow their own billing limits.
