---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: monthly
owner: cfo
depends_on:
  - knowledge-base/operations/expenses.md
  - knowledge-base/product/pricing-strategy.md
---

# Cost Model

Derived view over the authoritative expense ledger at `knowledge-base/operations/expenses.md`. Every fixed infrastructure dollar figure in this document traces to a specific ledger row at its cited date.

> **[2026-12-12 Segment B Realignment — BYOK Per-User Model VOID]**
> **The prior BYOK per-user cost model (`$0` variable LLM inference, `$0.94/user/mo` marginal cost, `$49/mo` break-even of 8 COGS / 27–28 all-in users, and `85%` COGS / `47%` all-in margin at 50 users) is VOID as a pricing and unit-economics basis for Segment B (`#13980`).**
>
> Under the Segment B commercial model (future Soleur-Managed AI CTO execution / Model 1 with bundled credits + founder-set monthly spending limit — a new-request stop, not a guaranteed maximum final spend; in-flight/late-settled inference on Soleur-owned keys is Jikigai COGS exposure; BYOK retained only as an exception path / encryption architecture under `ADR-004`), **direct Product COGS per partner now includes variable LLM inference, isolated sandbox compute, observability, unbillable internal retry overhead, and shadow-priced human engineering/review time during beta.** On the **Customer-BYOK exception path** (active Anthropic BYOK + dark OpenRouter BYOK exception under `#14404`), the customer contracts with and pays the upstream provider directly for all dispatched, in-flight, and late-reported usage (excluded from Soleur revenue and inference COGS — `$0` Soleur inference revenue / `$0` Soleur inference COGS; see `knowledge-base/finance/opencode-byok-exception-unit-economics.md`). Fixed platform burn from `expenses.md` remains accurate as our baseline infrastructure floor, but per-customer break-even and gross margin **cannot** be extrapolated from the voided BYOK model and must be measured empirically across the first 3–5 Segment B design partners.

---

## 1. Current Baseline Monthly Burn (Fixed Platform Floor)

All rows trace directly to `knowledge-base/operations/expenses.md` (`@2026-12-09`). Monthly baseline burn splits into **R&D / Dev Tooling** (internal engineering/automation spend) and **Fixed Platform Infrastructure COGS** (shared production hosting, database, observability, email, and feature-flag infrastructure required to operate `app.soleur.ai`).

### R&D / Dev Tooling (Internal Burn)

| Line | Amount (USD/mo) | Source |
|---|---:|---|
| GitHub Copilot (Business) | 10.00 [expenses.md@2026-04-19] | `expenses.md` |
| GitHub Team (jikig-ai, 1 seat — 4-seat upgrade pending Wave 3 ops) | 4.00 [expenses.md@2026-09-22] | `expenses.md` |
| Claude Code Max 20x — seat 1 | 200.00 [expenses.md@2026-04-19] | `expenses.md` |
| Claude Code Max 20x — seat 2 | 200.00 [expenses.md@2026-04-19] | `expenses.md` |
| Anthropic API (CI) | 0.00 (unmetered) [expenses.md@2026-07-30] | `expenses.md` |
| Anthropic API (claude-eval cron fleet) | 516.00 [expenses.md@2026-09-23] | `expenses.md` (pre-#8611 funded-day run-rate; post-fix projection ~$240–340/mo unbooked until re-measured) |
| Hetzner CX33 (grok-dogfood) | 9.17 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner Primary IPv4 (grok-dogfood) | 0.54 [expenses.md@2026-07-16] | `expenses.md` |
| xAI API (Grok 4.5 dogfood) | 0.14 (accruing) [expenses.md@2026-07-16] | `expenses.md` |
| **Subtotal R&D / Dev Tooling (floor)** | **>= 939.85 [expenses.md@2026-09-23]** | Floor — CI and two HTTP-drawing crons remain partially unmetered |

### Fixed Platform Infrastructure COGS (Baseline Floor — Excludes Variable Segment B Delivery)

| Line | Amount (USD/mo) | Source |
|---|---:|---|
| Hetzner CX33 (web-1, web platform) | 9.17 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner Volume (web-1, 20 GB) | 1.24 [expenses.md@2026-07-17] | `expenses.md` |
| Hetzner Primary IPv4 (web-1) | 0.54 [expenses.md@2026-07-17] | `expenses.md` |
| Hetzner CPX22 (zot registry, hel1) | 21.05 [expenses.md@2026-08-10] | `expenses.md` |
| Hetzner Volume (registry, 60 GB) | 3.71 [expenses.md@2026-07-17] | `expenses.md` |
| Hetzner Primary IPv4 (registry) | 0.54 [expenses.md@2026-07-17] | `expenses.md` |
| Hetzner CPX22 (inngest control plane, hel1) | 21.05 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner Volume (inngest LUKS, 10 GB) | 0.62 [expenses.md@2026-09-18] | `expenses.md` *(replaces retired 10 GB volume pruned 2026-12-12, `#8285`)* |
| Hetzner Primary IPv4 (inngest) | 0.54 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner CPX12 (bastion) | 10.25 [expenses.md@2026-12-02] | `expenses.md` |
| Hetzner Primary IPv4 (bastion) | 0.54 [expenses.md@2026-11-28] | `expenses.md` |
| Supabase Pro + Custom Domain | 35.00 [expenses.md@2026-04-19] | `expenses.md` |
| Supabase Inngest project (`soleur-inngest-prd`, Micro compute) | 10.00 [expenses.md@2026-07-16] | `expenses.md` |
| Supabase compute add-on — Small (`soleur-web-platform`) | 5.00 [expenses.md@2026-09-29] | `expenses.md` |
| Plausible Analytics (Growth) | 9.00 [expenses.md@2026-04-19] | `expenses.md` (EUR 9) |
| Anthropic API (cron-ux-audit) | 15.00 [expenses.md@2026-07-30] | `expenses.md` (unverified estimate) |
| Cloudflare `soleur.ai` domain (amortized) | 5.83 [expenses.md@2026-04-19] | `expenses.md` |
| Sentry Team (error tracking + cron/uptime monitors) | 54.06 [expenses.md@2026-11-17] | `expenses.md` |
| Better Stack Responder (2 licenses × $34) | 68.00 [expenses.md@2026-11-16] | `expenses.md` |
| Better Stack (heartbeats + Logs Europe PAYG) | 20.60 [expenses.md@2026-11-16] | `expenses.md` |
| Resend Pro (50K emails/mo) | 20.00 [expenses.md@2026-06-16] | `expenses.md` (estimate) |
| Proton Mail Workspace Standard (`ops@soleur.ai` intake) | 14.00 [expenses.md@2026-07-16] | `expenses.md` (estimate) |
| Cloudflare Load Balancing (Basic, 2 endpoints) | 5.00 [expenses.md@2026-11-29] | `expenses.md` |
| Flagsmith | 45.00 [expenses.md@2026-09-22] | `expenses.md` |
| Cloudflare Workers Paid (keyward account) | 5.00 [expenses.md@2026-12-09] | `expenses.md` |
| **Subtotal Fixed Platform Infrastructure COGS** | **380.74 [expenses.md@2026-12-09]** | Active rows only (retired `$0.62` Inngest volume pruned 2026-12-12); excludes variable per-partner Segment B COGS below |

**Baseline Fixed Burn Totals (before variable Segment B delivery costs):**

- **Fixed Platform Infrastructure COGS:** `$380.74/month` `[expenses.md@2026-12-09]`
- **R&D / Dev Tooling:** `>=$939.85/month` `[expenses.md@2026-09-23]`
- **All-in Fixed Infrastructure & R&D Floor:** `>=$1,320.59/month` `[expenses.md@2026-12-09]`

Not counted (free-tier, test-mode, or sub-cent metered): Stripe (fees deducted per transaction), Buttondown (free tier up to 100 subscribers), Doppler (Free tier — audit-log upgrade pending Wave 3), LinkedIn, Bluesky, X API free tier, Cloudflare R2 (`cla-evidence`).

---

## 2. Segment B Variable Delivery Cost Model (Managed Execution)

For **future Soleur-Managed Execution (Model 1 — Coming Later / Not Available; gated on CLO L4 / `OD-03`)**, which replaces customer BYOK with **Soleur-managed execution on per-tenant Soleur-owned API keys under a founder-set monthly spending limit that stops new requests** (Jikigai does not silently bill unapproved overage fees on managed plans, while in-flight/late-settled upstream charges on Soleur-owned keys are tracked as Jikigai COGS exposure), every active design partner introduces four new variable delivery COGS components alongside transaction payment fees (five total variable lines):

| Variable COGS Component | Driver | Key Risk / Underwriting Rule |
|---|---|---|
| **1. LLM inference (managed Anthropic API + ZDR)** | Assessment scans, planning, coding, multi-agent code review, and security checks per task | **Underwrite at 100% bundled credit redemption** — never assume breakage. Anthropic Commercial + ZDR is a Wave 3 P0 gate before Paid Partner #2+. |
| **2. Unbillable internal retry overhead** | Failed tool runs, flaky test loops, or agent recovery retries | Historical internal fleet waste reached 51% before `#8611` hardening. **Future Soleur-Managed (Model 1):** internal tooling-fault retry waste on Soleur-owned keys is tracked separately as Jikigai COGS so internal retries do not consume the founder's monthly technical usage quota. **Customer-BYOK (active Anthropic BYOK & dark OpenRouter BYOK exception):** do not claim founders are never billed for internal retries — the customer pays the upstream provider directly for every dispatched request (including in-flight and late-reported usage); hosted OpenCode BYOK prohibits automatic upstream retries and logs any `attempts > 1` event as an internal reliability defect (`W39`), routed to CTO incident review + `UNKNOWN_EXPOSURE` settlement reconciliation rather than promising non-billing by a third-party provider. |
| **3. Sandbox & compute isolation** | Per-workspace compute, memory, disk, and future gVisor/managed-sandbox execution (`#9842`, `ADR-325` at 5+ concurrent tenants) | Shared host (`web-1`) suffices for partners 1–5 with cross-tenant read canary; step-up compute triggers at `>5` concurrent tenants. |
| **4. Human engineering & review time (shadow-priced)** | White-glove onboarding, beta human code/plan review, and Mon–Fri CET business-hours incident escalation across the 4-person team | Must be shadow-priced in pilot unit economics; omitting founder/engineer hours hides whether gross margin actually clears the `<40%` cost-to-serve hypothesis. |
| **5. Payment processing (Stripe fees)** | `1.5% + €0.25` EU / `2.9% + $0.30` US on collected revenue | Deducted from gross revenue; third-party customer infra is billed directly to the founder to avoid EU VAT distortion on Jikigai SARL and exclude pass-through from Soleur revenue/COGS. |

### Known Underwriting Warning (CFO Brainstorm Finding, 2026-12-11)

Notion's illustrative active-month sketch (`$599` revenue vs. `$260` direct compute/inference cost plus Stripe fees = `44.9–46.4%` cost-to-serve) **already exceeds the `<40%` cost-to-serve hypothesis before adding internal retry waste or shadow-priced human intervention**. This is why no public prices are published during beta and why Wave 3 instruments actual per-partner costs before scaling.

---

## 3. Wave 3 Operational Step-Ups (4-Person Team & Paid Partner #2+)

Operating Segment B across a 4-person team with logged JIT access requires planned tooling upgrades (tracked in Wave 3, not yet booked in `expenses.md`):

- **Better Stack:** Additional Responder seats + uptime monitors (currently at `10/10` uptime monitor capacity; 0 headroom) + executed Better Stack DPA (`#7529`).
- **Doppler:** Upgrade from Free to paid tier for secret-access audit logs across 4 team seats.
- **GitHub Team:** Expand from 1 seat to 4 seats for logged team access.
- **Anthropic Commercial + ZDR:** Commercial terms with Zero Data Retention before Paid Partner #2+.
- **Buttondown:** `+$9/mo` Basic tier once subscribers exceed 100.

---

## 4. Five Pilot Unit-Economics Metrics (Wave 3 Instrumentation)

Instrument and report these five metrics across every Segment B design partner (excluding non-ICP learning exceptions Skouer and Network Sealant) ahead of the Jan–Feb 2027 funding decision:

1. **Direct COGS split per partner:** LLM inference + sandbox compute + observability + shadow-priced human hours.
2. **Unbillable retry percentage:** Share of total inference spend consumed by internal retries vs. billable approved work.
3. **Net gross margin at 100% credit redemption:** `(Collected revenue − Stripe fees − Direct COGS) / Collected revenue`.
4. **Spend-limit hit, voluntary raise, and post-stop variance rate:** Share of partner months hitting the founder-set monthly spending limit (new-request stop), share voluntarily authorizing a limit increase, and post-stop settled variance (`A - R` / late-adjustment overage) to measure dispatched/in-flight exposure under both Model 1 (Jikigai COGS risk) and Customer-BYOK (customer-paid direct exposure).
5. **Time-to-first-merged-feature & Month-2/Month-3 retention:** Time from repo connect to first approved production merge, plus partner retention with explicit numerator/denominator.

---

## 5. Historical / Voided BYOK Reference

The pre-realignment `$49/mo` BYOK break-even tables (`8` users COGS / `27–28` users all-in, `85.3%` COGS margin / `≤47.0%` all-in margin at 50 users) and tiered slot-economics memo are **void for Segment B** and retained solely as historical record:

- `knowledge-base/operations/expenses.md` — authoritative source ledger for all fixed infrastructure rows.
- `knowledge-base/product/pricing-strategy.md` — Segment B commercial principles and 5 pricing gates.
- `knowledge-base/engineering/architecture/decisions/ADR-004-byok-encryption-model.md` — technical encryption architecture (BYOK remains an exception path).
- `knowledge-base/finance/memos/archive/2026-04-19-conversation-slot-economics-cfo-reconsult.md` — archived legacy `$0/$49/$149/$499` slot-economics decision record.
- **[2026-12-24 OpenRouter BYOK Exception Addendum (`W39`, Ref `#14404`)]** `knowledge-base/finance/opencode-byok-exception-unit-economics.md` — parameterized `$50/$100/$150/h` shadow-labor and `$100/$250/$500/mo` sensitivity analysis for the dark-at-merge OpenRouter BYOK exception path (`$0.00` spend authorized; preserves the Segment B void notice above and retains the `W10` Supabase EBS `WARN` verdict unpromoted).
