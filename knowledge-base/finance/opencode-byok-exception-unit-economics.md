---
title: "OpenRouter BYOK Exception Unit Economics (W39 — Parameterized Sensitivity)"
date: 2026-12-24
issue: 14404
related_issues: [13980, 9773, 14514, 14416]
owner: cfo
status: dark-at-merge
depends_on:
  - knowledge-base/operations/expenses.md
  - knowledge-base/finance/cost-model.md
  - knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md
---

# OpenRouter BYOK Exception Unit Economics (`W39`, Ref `#14404`)

**Status:** Dark at merge (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`). **Incremental spend authorized by this document: `$0.00`.**

> **Segment B Boundary Warning (`#13980`):** This analysis models the **OpenRouter BYOK exception path** (`Soleur BYOK Execution (OpenRouter)`) only. Per `knowledge-base/finance/cost-model.md`, **Segment B** (Soleur-managed execution with bundled credits) remains the primary commercial model and its prior BYOK per-user model is **VOID** as a Segment B pricing basis. No public prices are published or authorized here.

---

## 1. Live Ledger & Capacity Anchors (Recomputed 2026-12-24)

Recomputed directly from `knowledge-base/operations/expenses.md` (45 active rows, raw sum `$1,673.80/mo` across all categories) and `knowledge-base/finance/cost-model.md`:

- **Fixed Platform Infrastructure COGS Floor:** `$380.74/mo` (`expenses.md@2026-12-09`), anchored by:
  - Hetzner `CX33` (`web-1`): `$9.17/mo` + `workspaces-luks` (20 GB): `$1.24/mo`
  - Supabase Pro + Custom Domain (`$35.00/mo`) + Inngest Micro (`$10.00/mo`) + `soleur-web-platform` Small compute add-on (`$5.00/mo`)
  - Better Stack Responder (`$68.00/mo`) + Heartbeats / Logs Europe PAYG (`$20.60/mo`)
  - Sentry Team (`$54.06/mo`, `$75/mo` shared PAYG cap)
  - Flagsmith (`$45.00/mo`)
- **R&D / Dev Tooling Floor:** `>=$939.85/mo` (`expenses.md@2026-09-23`).
- **Incremental Infrastructure Spend for `W38` + `W31` + `W39` + `W40`:** **`$0.00`** while dark; once enabled for 1–5 cohort partners on existing `web-1` + `workspaces-luks` + Supabase Small:
  - **Hetzner compute/disk delta:** `$0.00/mo` (`512 MiB` outbox is `2.50%` of the existing `20 GiB` `workspaces-luks` volume).
  - **Supabase compute delta:** `$0.00/mo` (`W10` measured `soleur-dev` Micro WAL at `0.0438 MiB/s` and disk I/O at `0.0344 MB/s`, `<2.5%` of Micro limits).
  - **W10 Capacity Verdict Preservation:** Host-local outbox is **`PASS`** (`429.3h` S1 / `143.1h` S2 at measured `579 B/ev`; `202.3h` S1 / `67.4h` S2 at conservative `1.2 KiB/ev`). Live Supabase EBS remains **`WARN`** (`rpcCommitP99Ms=344.913 ms > 200 ms` WARN threshold over WAN RTT; checkpoint sync `UNMEASURED`) — explicitly **not** promoted to `PASS` and must be re-verified from Hetzner `hel1` before live enablement.
  - **Variable observability (`W18` envelope):** Better Stack Logs Europe PAYG is `$0.60–$1.20/mo` nominal per partner (a full `512 MiB` outage drain fits within 1–2 whole-GB increments); the combined `W18` armed observability ceiling (Better Stack Logs + Sentry cron monitors) is `$1.56–$3.00/mo`, gated on separate CFO + `OD-09` approval.
  - **Variable LLM inference:** `$0.00` on Soleur's P&L (customer contracts and pays OpenRouter directly under BYOK; excluded from Soleur revenue/COGS to avoid EU VAT pass-through distortion on Jikigai SARL).

---

## 2. Parameterized Per-Partner Cost-to-Serve Sensitivity Matrix

Evaluated against the `OD-06` **`<40%` cost-to-serve** hypothesis across:

- **Illustrative internal platform fee bands (`OD-10`, not public prices):** `$100/mo`, `$250/mo`, `$500/mo`
- **Shadow-priced engineering/support labor:** `$50/h`, `$100/h`, `$150/h`
- **Monthly operational & support touch-time per partner:** `1.0h` (low), `2.5h` (base), `5.0h` (high)
- **Direct variable infra:** `$1.20/mo` nominal Better Stack Logs PAYG (`+$1.80/mo` sensitivity at `$3.00/mo` armed ceiling)
- **Stripe processing (conservative US card rate `2.9% + $0.30`; EU is `1.5% + €0.25`):** `$3.20` (`$100/mo`), `$7.55` (`$250/mo`), `$14.80` (`$500/mo`)

| Fee Band | Shadow Labor Rate | Support Hours / Mo | Direct Infra | Shadow Labor | Stripe (US) | Total Monthly Cost | Cost-to-Serve % | Clears `<40%`? |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| `$100/mo` | `$50/h` | `1.0h` | `$1.20` | `$50.00` | `$3.20` | `$54.40` | `54.4%` | **NO** |
| `$100/mo` | `$50/h` | `2.5h` | `$1.20` | `$125.00` | `$3.20` | `$129.40` | `129.4%` | **NO** |
| `$100/mo` | `$100/h` | `1.0h` | `$1.20` | `$100.00` | `$3.20` | `$104.40` | `104.4%` | **NO** |
| `$100/mo` | `$100/h` | `2.5h` | `$1.20` | `$250.00` | `$3.20` | `$254.40` | `254.4%` | **NO** |
| `$100/mo` | `$150/h` | `1.0h` | `$1.20` | `$150.00` | `$3.20` | `$154.40` | `154.4%` | **NO** |
| `$100/mo` | `$150/h` | `5.0h` | `$1.20` | `$750.00` | `$3.20` | `$754.40` | `754.4%` | **NO** |
| `$250/mo` | `$50/h` | `1.0h` | `$1.20` | `$50.00` | `$7.55` | `$58.75` | `23.5%` | **YES** |
| `$250/mo` | `$50/h` | `2.5h` | `$1.20` | `$125.00` | `$7.55` | `$133.75` | `53.5%` | **NO** |
| `$250/mo` | `$100/h` | `1.0h` | `$1.20` | `$100.00` | `$7.55` | `$108.75` | `43.5%` | **NO** |
| `$250/mo` | `$100/h` | `2.5h` | `$1.20` | `$250.00` | `$7.55` | `$258.75` | `103.5%` | **NO** |
| `$250/mo` | `$150/h` | `1.0h` | `$1.20` | `$150.00` | `$7.55` | `$158.75` | `63.5%` | **NO** |
| `$250/mo` | `$150/h` | `5.0h` | `$1.20` | `$750.00` | `$7.55` | `$758.75` | `303.5%` | **NO** |
| `$500/mo` | `$50/h` | `1.0h` | `$1.20` | `$50.00` | `$14.80` | `$66.00` | `13.2%` | **YES** |
| `$500/mo` | `$50/h` | `2.5h` | `$1.20` | `$125.00` | `$14.80` | `$141.00` | `28.2%` | **YES** |
| `$500/mo` | `$100/h` | `1.0h` | `$1.20` | `$100.00` | `$14.80` | `$116.00` | `23.2%` | **YES** |
| `$500/mo` | `$100/h` | `2.5h` | `$1.20` | `$250.00` | `$14.80` | `$266.00` | `53.2%` | **NO** |
| `$500/mo` | `$150/h` | `1.0h` | `$1.20` | `$150.00` | `$14.80` | `$166.00` | `33.2%` | **YES** |
| `$500/mo` | `$150/h` | `2.5h` | `$1.20` | `$375.00` | `$14.80` | `$391.00` | `78.2%` | **NO** |
| `$500/mo` | `$150/h` | `5.0h` | `$1.20` | `$750.00` | `$14.80` | `$766.00` | `153.2%` | **NO** |

---

## 3. CFO Underwriting Takeaways

1. **Human touch-time dominates BYOK exception economics:** Even with `$0.00` variable LLM inference and `$1.20/mo` direct log ingest, **`$100/mo` never clears `<40%` cost-to-serve** under any modeled labor rate (`54.4%`–`754.4%`).
2. **Minimum viable touch-time ceiling:** At `$100/h` shadow labor, clearing `<40%` at `$250/mo` requires `<= 0.91h/mo` of support/ops time; at `$500/mo`, clearing `<40%` requires `<= 1.84h/mo` (`<= 1.22h/mo` at `$150/h`).
3. **Why `W38` + `W31` + `W40` self-service is load-bearing:** Self-service local revocation, four-layer offboarding read-back, and placeholder-ready support templates exist specifically to drive partner touch-time below `1.0h/mo`.
4. **Fixed-floor amortization remains separate:** The `$380.74/mo` fixed platform COGS floor is shared across all workspaces and is not allocated to individual dark-phase BYOK exception trials. Revisit fixed-floor allocation and Wave 3 tooling step-ups (Better Stack seats, Doppler paid, GitHub Team 4 seats) before Paid Partner #2+.
5. **`attempts>1` mismatch accounting & defect treatment:** Any run where upstream attempts exceed `1` (`upstreamAttempts !== 1`) is classified as an internal reliability defect, never silently billed as normal billable usage, and routed to CTO incident review + `UNKNOWN_EXPOSURE` settlement reconciliation before resuming new requests.
6. **Vendor headroom cliffs (`opencode-stage3-wbs-v2.5.md`):** Live `expenses.md` headroom cliffs remain active constraints prior to Paid Partner #2+: Better Stack heartbeats at `18/23` (moving to `19/20` active slots once `factory_runner_stg` arms, leaving `1` slot before a `+$20.00/mo` 10-pack cliff), Better Stack uptime monitors at `10/10` (`0` headroom), Sentry cron monitors at `29` declared (`28` billable within `$75/mo` shared PAYG cap), and standby `web-2` (`$22.83/mo`) remaining `approved-not-billing`. Exact founder figure lock remains deferred until `W28` measures live cost per run before Partner #1.
