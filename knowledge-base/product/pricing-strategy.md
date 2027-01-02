---
last_updated: 2027-01-01
last_reviewed: 2026-12-25
review_cadence: quarterly
owner: CPO
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/marketing/marketing-strategy.md
  - knowledge-base/product/competitive-intelligence.md
  - knowledge-base/product/business-validation.md
---

# Soleur Pricing Strategy

## Status

**No public prices during beta.** The legacy 4-tier BYOK model (`$49 / $149 / $499 / Enterprise`) is **retired from public positioning** (removed from `soleur.ai` by the Price Takedown PR and tracked for billing/Stripe replacement in Wave 3 under `#13980`). Existing legacy accounts, if any, retain their active arrangement and reach `hello@soleur.ai` via `#existing-customers`.

For the **Segment B beachhead (Your AI Engineering Department, led by a persistent AI CTO)**, commercial terms — including any readiness-assessment fee — are **decided one-to-one with each design partner before any paid work begins**. This document records the **commercial principles**, **internal budget hypothesis**, **Segment B competitive price anchors**, and **validation gates**. Do **not** publish dollar tier tables or fixed monthly prices on `soleur.ai` or in outbound copy until design-partner unit economics validate.

---

## Three-Part Commercial Model (Principles Only)

Every Segment B engagement follows three structural principles, described in plain words on `/pricing/` without public dollar figures:

1. **Monthly AI CTO plan (base continuity):** Covers the persistent AI CTO relationship, ongoing architectural memory in the founder's repository, readiness tracking, planning, and scoped business-hours support (Mon–Fri, CET). Includes a defined bundle of execution work.
2. **Approval-gated metered engineering execution (future Soleur-Managed Execution / Model 1 — Coming Later / Not Available):** Additional engineering work beyond the monthly bundle is billed by usage — **only after founder approval** of an upfront plain-language plan and estimate, and **pausing new billable work once recorded spend and active reservations reach the monthly spending limit the founder sets**, until the founder approves raising it. Soleur does not silently bill unapproved overage fees on managed plans (already-dispatched upstream inference turns may complete; Model 1 commercial tail-absorption rules are finalized in Wave 3 MSA/ToS v3). By contrast, on **Customer-BYOK** accounts, the customer pays their upstream model provider directly for all dispatched, in-flight, and late-reported usage (including any resulting overage).
3. **Transparent third-party infrastructure:** Hosting, domains, databases, monitoring, and transactional email stay in **founder-owned accounts billed directly to the founder** under each provider's own billing and spend limits, with **zero pass-through billing** from Soleur. Direct founder billing preserves founder ownership and avoids EU VAT pass-through distortion on Jikigai SARL.

### Hard Commercial Rules

- **Founder-set monthly spending limit (Model 1 — new-request stop):** Every Model 1 partner sets a monthly spending limit. Once recorded spend plus reserved/in-flight exposure reaches the limit, Soleur pauses starting new billable work until the founder explicitly approves raising it (enforced server-side by the Wave 3 reservation-aware credit/spend ledger + kill switch, failing closed on unknown exposure; white-glove monitored during initial partner onboarding). Reaching the limit stops **new requests** — Soleur does not promise instantaneous mid-turn cutoffs or a guaranteed ceiling on final settled provider charges when already-dispatched upstream model calls or late provider adjustments settle.
- **BYOK separation (existing Anthropic BYOK, self-hosted BSL 1.1 CLI & gated design-partner exceptions):** For Customer-BYOK accounts (existing Anthropic BYOK accounts, self-hosted BSL 1.1 CLI, and time-bounded customer-BYOK design-partner exceptions such as `#14404` PR D), Soleur spending limits are **stop-new-requests** checks only (`$0` Soleur inference revenue / `$0` Soleur inference COGS). The customer pays their upstream model provider directly for all dispatched, in-flight, and late-reported usage and taxes — including any overage past the configured limit — and should also configure an independent provider-side spend limit in their provider console.
- **No silent Soleur overage billing and no revenue share:** Unlike autonomous CaaS platforms that take a 20% revenue cut, founders approve extra work before it starts and keep 100% of their revenue, IP, and infrastructure. Soleur never silently bills unapproved overage fees on managed plans, and never promises zero overage on Customer-BYOK third-party provider invoices (see `brand-guide.md` §Banned claims).
- **Unbillable retry separation (Model 1 vs. Customer-BYOK):** On future **Soleur-Managed (Model 1)** plans (Soleur-owned keys), internal tooling-fault retry waste is tracked separately as Jikigai COGS so internal retries do not consume the founder's monthly technical usage quota. On **Customer-BYOK** accounts, the customer pays their upstream provider directly for every dispatched request; hosted OpenCode BYOK prohibits automatic upstream retries and treats any `attempts > 1` event as an internal reliability defect (`W39`, routed to CTO incident review + `UNKNOWN_EXPOSURE` settlement reconciliation) rather than promising non-billing by a third-party provider.
- **Commercial terms per partner:** Whether an engagement includes a paid readiness assessment (e.g., credited toward Month 1) and exact monthly figures are negotiated individually per design partner until 3–5 paid pilots validate fully loaded direct COGS.
- **Internal budget hypothesis (NOT a public price):** Notion's internal Segment B working hypothesis is roughly `~$1,000/month` total founder spend (unvalidated). Do not publish this figure on `soleur.ai`.
- **Self-hosted CLI plugin (BSL 1.1):** Free to self-host under the BSL 1.1 license (founder supplies their own model key / coding harness). Positioned in the site footer and GitHub for technical builders — not as the primary commercial funnel.

---

## Segment B Competitive Price Anchors

Segment B founders do **not** anchor Soleur against `$20/mo` IDE autocomplete subscriptions. They anchor against the real cost of getting an existing SaaS MVP safely into production and keeping it maintained:

| Alternative | Typical Market Anchor | Strengths | Where Founders Hit Pain |
|---|---|---|---|
| **Dev Agencies / Software Houses** | `$3,000–$15,000+/month` retainer or `$10K–$50K+` project blocks | Turnkey team, human accountability | High burn for pre-revenue / `≤$10K` MRR founders; slow change requests; rotating junior devs; agency lock-in or handover friction. |
| **Freelance Full-Stack Developers** | `$60–$150/hour` (`$2,000–$6,000/month` part-time) | Flexible, familiar | Single point of failure; disappears mid-launch; inconsistent tests/security; founder cannot evaluate code quality. |
| **Fractional CTOs** | `$2,000–$8,000/month` (`$150–$350/hour`) | High-level architectural judgment & advisor credibility | Advisory-only — still requires hiring engineers to actually build, fix, and deploy. |
| **DIY AI Builders (Lovable, Bolt, Cursor DIY)** | `$0–$200/month` + metered credits *(Cursor and Lovable last checked 2026-06-08; no Bolt price in the CI report; re-verify before external citation)* | Fastest way to generate an initial prototype | Non-technical founders get stuck on auth, RLS, migrations, production incidents, and regressions once real users arrive. |
| **Autonomous Coding Agents (Devin / Cofounder)** | `$20–$500/month` + usage credits *(Devin `$20/mo` Core last checked 2026-06-08; Cofounder `$20/mo` Pro last checked 2026-07-22; the `$500` upper bound is not in the CI report, so treat it as unverified; re-verify before external citation)* | Cloud execution, async PRs | Devin is developer-oriented (requires technical triage/review); Cofounder compresses memory in proprietary cloud rather than founder-owned git-native engineering governance. |

> **[Staleness note]** Specific vendor tier prices carried from `knowledge-base/product/competitive-intelligence.md` (last web-verified 2026-06-08, except Cofounder on 2026-07-22) must be re-verified against live vendor pages before any external citation. Never add a Soleur public price during automated competitive-analysis cascades.
>
> **2027-01-01 scan: no prices re-checked.** The scan had no web access, so every vendor price above is carried forward unchanged. The Cursor price re-check due 2026-12-31 was not done by this scan and is overdue. The agency, freelancer and fractional-CTO ranges are category benchmarks; the CI report gives no source or check date for them.

---

## Unit Economics & Underwriting Guardrails (Finance Alignment)

Moving from BYOK to **Soleur-managed execution** fundamentally changes Soleur's cost structure (see `knowledge-base/finance/cost-model.md`; for the Customer-BYOK exception path, see `knowledge-base/finance/opencode-byok-exception-unit-economics.md`, `W39`):

- **Managed COGS now includes variable costs:** LLM inference, isolated sandbox compute, observability, internal retry overhead, and **shadow-priced human engineering/review time** during beta.
- **Underwrite at 100% credit redemption:** Never price bundled credits assuming breakage; model gross margin assuming partners consume 100% of included work.
- **Track 5 pilot unit-economics metrics (Wave 3 instrumentation):**
  1. Direct COGS split per partner (inference + sandbox + observability + shadow-priced human hours)
  2. Unbillable retry percentage
  3. Net gross margin at 100% credit redemption (target cost-to-serve `<40%` — current working hypothesis to validate)
  4. Spend-limit hit, voluntary limit-raise, and post-stop settled variance rate
  5. Time-to-first-merged-feature and Month-2/Month-3 retention

---

## What Must Be True Before Publishing Public Pricing

Do not restore public price tiers on `soleur.ai` until all five Segment B validation gates pass:

| Gate | Criteria | Status |
|---|---|---|
| **1. Acceptance test proven** | 3–5 true Segment B design partners (excluding non-ICP learning exceptions) pass the end-to-end takeover acceptance test | Not started |
| **2. Managed unit economics verified** | Direct COGS (inference + sandbox + human time + retries) measured across live partner months at 100% credit redemption | Not started |
| **3. Willingness-to-pay validated** | 3+ design partners convert to paid ongoing monthly terms under the 3-part model | Not started |
| **4. Runtime spend governance live** | Internal reservation-aware credit/spend ledger, fail-closed stop-new-requests gate at founder spending limit (`UNKNOWN` exposure != `$0`, with in-flight reservation and late-settlement reconciliation), and persistent kill switch deployed (Wave 3) | Not started |
| **5. Legal & tax gates cleared** | French-counsel Segment B MSA/ToS v3, Customer DPA, Anthropic ZDR, and EU/US VAT/tax treatment confirmed (Wave 3) | Not started |

---

## Historical Context (Archived / Superseded)

- The prior `$49/$149/$499` BYOK tier model and conversation-slot economics were superseded on 2026-12-11 by the Segment B realignment (`#13980`). Historical records are preserved in `knowledge-base/finance/memos/archive/` and `knowledge-base/product/research/archive/`.
- In-app Stripe tier mappings (`apps/web-platform/lib/stripe-price-tier-map.ts`) remain unchanged during Waves 0–2b and migrate in Wave 3 when the managed credit ledger ships.
