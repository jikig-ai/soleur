---
last_updated: 2026-12-09
last_reviewed: 2026-06-02
review_cadence: monthly
owner: cfo
depends_on:
  - knowledge-base/operations/expenses.md
  - knowledge-base/product/pricing-strategy.md
---

# Cost Model

Derived view over the authoritative expense ledger at `knowledge-base/operations/expenses.md`. Every dollar figure in this document traces to a specific ledger row at the cited date. This is not a second ledger — categories and derived totals are maintained here; row-by-row expense detail stays in the ledger.

> **[2026-06-02 Review note]** Monthly review against `expenses.md@2026-05-21`. One material change since the 2026-04-19 basis: **Sentry Team ($29/mo) moved from free-tier to active** (org `jikigai-eu`, renewal 2026-06-17), so it now counts as product COGS. Product COGS rises **$81.08 → $110.08**, all-in burn **$491.08 → $520.08**, and COGS-scope break-even shifts **2 → 3 users**. All-in break-even (11 users) and per-user marginal cost (~$1.50) are unchanged. Unchanged component lines retain their `@2026-04-19` anchors; re-derived totals and the Sentry line are anchored `@2026-05-21`.

> **[2026-06-11 Review note]** Out-of-cycle update against `expenses.md@2026-06-11`: PR #5161 backfilled 14 Sentry cron monitors (40 total active), realizing **~$11/mo of the $50 PAYG cap** (#3958) that was previously listed as un-drawn step-up exposure. Sentry line rises **$29.00 → $40.00**, product COGS **$110.08 → $121.08**, all-in burn **$520.08 → $531.08**. Gross-price break-evens are unchanged (⌈121.08 ÷ 49⌉ = 3; ⌈531.08 ÷ 49⌉ = 11), but the Stripe-net all-in break-even shifts **11 → 12 users** (⌈531.08 ÷ 48⌉). Margins at 50-user scale shift <0.5 pt (all-in 78.77% → 78.32%). PAYG estimate (~14 × $0.78) to be verified against the actual 2026-06-17 invoice.

> **[2026-06-16 Review note]** Out-of-cycle update against `expenses.md@2026-06-16`: the 2026-06-15 outbound-email cold-sending go-live (#5325, PR #5365) added a dedicated `outbound.soleur.ai` Resend sending subdomain, forcing a **Resend free-tier → Pro ($20/mo) upgrade** (a second sending domain exceeds the 1-domain free tier). Resend moves from not-counted to product COGS. Product COGS rises **$121.08 → $141.08** (+16.4%), all-in burn **$531.08 → $551.08**. The all-in **gross-price** break-even shifts **11 → 12 users** (⌈551.08 ÷ 49⌉); the Stripe-net all-in break-even is unchanged at **12**, and the COGS-scope break-even is unchanged at **3**. All-in margin at 50-user scale shifts **78.32% → 77.51%** (gross revenue) / **77.87% → 77.04%** (Stripe-net). The Resend Pro amount is an estimate (operator-driven billing upgrade) — verify against the next Resend invoice per the `expenses.md` caveat.

> **[2026-07-16 Review note]** Out-of-cycle correction against `expenses.md@2026-07-16` (#6538). Two defects, both ledger-accuracy not new spend. **(1) The Hetzner fleet was under-counted:** Product COGS carried only the web-1 host + its volume, omitting web-2, the zot registry, the Inngest control plane, and their volumes/IPv4s — ~$35/mo of *already-active* rows. **(2) The same cx33 SKU was priced two ways** (web-1 at $15.37 vs the registry row at $9.17); the live Hetzner catalog gives cx33 = EUR 8.49/mo net / 80 GB → USD ~9.17 at ~1.08 FX, so the $15.37 / "160 GB SSD" figures were wrong on both amount and disk. Also corrected: the registry is **cx23** (~$5.93), not cx33, since #6497/#6463 right-sized it on 2026-07-16. `grok-dogfood` (verified live via the Hetzner API 2026-07-16, previously ledgered "not born") is classified **R&D**, not COGS, per this document's own classification rule — it is an engineering accelerator that does not scale per paying user. Product COGS **$141.08 → $176.11** (+24.8%), R&D **$410.00 → $419.71**, all-in burn **$551.08 → $595.82**. COGS-scope break-even shifts **3 → 4 users** (⌈176.11 ÷ 49⌉); all-in break-even **12 → 13** at both gross ($49) and Stripe-net ($48) prices. All-in margin at 50-user scale **77.51% → 75.68%** (gross) / **77.04% → 75.17%** (Stripe-net). No new vendor, no new sub-processor — this is a re-derivation of spend that was already being drawn. web-2's rows are retained here and marked *retirement decided* (#6538/#6463); they leave COGS when the destroy lands, which will return ~$10.59/mo. **All Hetzner amounts are catalog-derived — VERIFY actual draw on the next Hetzner invoice.**

> **[2026-07-16 Review note — second pass]** Same cycle, same issue (#6538). The fleet
> sweep above found the Hetzner under-count; a second sweep of `expenses.md` for
> **`active` rows absent from this document's tables** found **three**, none of them
> new spend — and the sweep's own first report said "two", missing the third
> because it was hunting dollars and the third is worth none (**Cloudflare R2
> (cla-evidence)**: `active`, pay-per-use, sub-cent/mo — now named in the
> not-counted list above, whose scope had to widen to admit it; caught at review,
> not by the sweep). The two with dollars: **Supabase Inngest project** (`soleur-inngest-prd`, Micro compute, $10/mo,
> active since 2026-06-17 — the durable Postgres backend behind the CPX22 Inngest host
> that was *already* tabled as COGS) → **COGS**; and **Proton Mail Workspace Standard**
> ($14/mo, active) → **COGS** (rationale in the note under the COGS table — it delivers
> the disclosed `ops@soleur.ai` intake channel and is a named sub-processor, so it is
> not overhead). Product COGS **$176.11 → $200.11** (+13.6%), R&D unchanged at $419.71,
> all-in burn **$595.82 → $619.82**. **COGS-scope break-even shifts 4 → 5 users** at both
> $49 and $48; all-in break-even is **unchanged at 13**. All-in margin at 50-user scale
> **75.68% → 74.70%** (gross) / **75.17% → 74.17%** (Stripe-net); the COGS-based margin
> **92.81% → 91.83%**, which retires the "~93%" framing (§5). Both amounts are estimates
> flagged for invoice verification in `expenses.md` — VERIFY on the next Supabase and
> Proton invoices. **Method note:** the recurring defect is not any single row but that
> `expenses.md` and this document drift silently — nothing gates an `active` ledger row
> against a table line here, so the drift is only ever caught by a human re-reading both.
> Across both passes this cycle, Product COGS moved **$141.08 → $200.11 (+42%)** and the
> COGS break-even **3 → 5 users**, entirely from rows that were already billing. Gate
> proposed in **#6584**, which also carries two pre-existing gaps left un-fixed here: the
> volume rows' FX basis disagrees with the host rows' ~1.08 EUR→USD basis by ~$0.35/mo,
> and **web-1 and the registry have no Primary IPv4 row** (~$1.08/mo) though web-2,
> inngest, and grok-dogfood each do. Both need invoice verification before booking.

> **[2026-07-16 Review note — third pass, at merge]** Merging `origin/main` mid-ship
> pulled in **#6554**, which flipped **xAI API (Grok 4.5 dogfood)** from
> `approved-not-billing` → `active`. That is a live instance of the drift this cycle is
> about: an `active` ledger row with no line here. Tabled → **R&D** (an operator-dogfood
> measure suite is an engineering accelerator; same basis as the `grok-dogfood` host).
> **Booked at the actual draw (~$0.14), NOT the ledger's `100.00` amount** — that figure
> is the row's own **soft-ceiling kill-switch**, and the same row records the first
> billable batch at ≈ $0.14. See the note under the R&D table: booking the ceiling would
> overstate burn ~$100/mo and move the all-in break-even **13 → 15** on unspent money.
> R&D **$419.71 → $419.85**, all-in **$619.82 → $619.96**. **Every break-even and margin
> is unchanged** (⌈619.96 ÷ 49⌉ = ⌈619.96 ÷ 48⌉ = 13; all-in margin 74.70% / 74.17%) —
> the tabling is for completeness, not because it moves the model. Product COGS unchanged
> at $200.11. Re-derive when the first real monthly xAI draw lands.

> **[2026-07-30 Review note]** Out-of-cycle correction (#7086). **Ledger-accuracy, no new
> spend, no amount changed.** Two Anthropic rows described mechanisms that no longer exist:
> the ux-audit row cited `.github/workflows/scheduled-ux-audit.yml` (deleted in `5d3a1e11a`
> when ux-audit moved to an Inngest handler), and the CI row claimed `accruing` spend metered
> by two workflows that are dormant (`claude-code-review.yml` `disabled_manually`;
> `test-pretooluse-hooks.yml` dispatch-only) into a ledger holding 0 records.
> **Row split:** the ux-audit row is narrowed to that ONE cron and stays in **Product COGS**;
> the other 14 claude-spawning crons are tabled as a new **R&D** row (`claude-eval cron fleet`)
> — engineering/marketing automation, not per-paying-user delivery, same basis as the Max seats
> and the #6538 `grok-dogfood` precedent. **The fleet row books `UNMEASURED`, not a number.**
> A figure IS derivable (ADR-108 `SOLEUR_CLAUDE_COST` markers, no admin key) but retention is
> 3 days, so a monthly total is an extrapolation; ADR-108 §Context records ~$430/mo on the
> *shared* key, a broader scope than this row. Booking a known-wrong `15.00` fleet-wide was
> rejected — `expenses.md` feeds the operator digest's run-rate, so a wrong number propagates
> to a founder-facing artifact. **Consequence: R&D and all-in totals are now FLOORS** (`>=`)
> while the fleet row is unmeasured; Product COGS is unchanged at $223.39 and every break-even
> and margin below is unchanged, because no amount moved. Re-derive when the fleet figure lands.
>
> **Superseded 2026-09-23 (#8611):** the fleet figure has landed. It is measured, not
> UNMEASURED: **$516.00/mo**, the funded-day run-rate before #8611. The fleet is **18 Claude
> spawn sites**, not 14 crons: 16 `spawnClaudeEval` sites plus the inline spawns in
> `cron-daily-triage` and `cron-follow-through-monitor`. The re-derivation this note asked
> for is the `[2026-09-23 Review note — #8611 fleet]` at the top of this document.

> **[2026-07-17 Review note]** Out-of-cycle correction against `expenses.md@2026-07-17`
> (#6589, PR #6582). **Ledger-accuracy, not new spend** — same class as #6538, and the
> same root cause: a figure nothing gated. **The defect:** the Sentry line carried an
> **unverified estimate for five weeks**. The 2026-06-11 note booked "~$11/mo expected
> PAYG (14 backfilled × ~$0.78)" and wrote its own TODO — "verify against the actual
> 2026-06-17 invoice." That invoice came and went; the TODO was never closed, and the
> estimate hardened into a cited number carrying an `@2026-06-11` anchor. A live Sentry
> API read now closes it. **True composition is fixed and monitor-count-driven, not an
> estimate:** $29 base + $42.22 PAYG (**49** × $0.78 cron-monitor seats + **4** × $1.00
> uptime monitors) = **$71.22**. The estimate was low on both terms — it counted 40
> monitors, not 49, and omitted uptime monitors entirely. Sentry line **$40.00 →
> $71.22** (+78%), Product COGS **$200.11 → $231.33** (+15.6%), all-in burn **$619.96 →
> $651.18**. R&D unchanged at $419.85. **The all-in break-even shifts 13 → 14 users** at
> both $49 (⌈651.18 ÷ 49⌉) and $48 (⌈651.18 ÷ 48⌉) — the first break-even move since
> #6538. COGS-scope break-even is **unchanged at 5** at both prices. All-in margin at
> 50-user scale **74.70% → 73.42%** (gross) / **74.17% → 72.87%** (Stripe-net); the
> COGS-based margin **91.83% → 90.56%**, walking the retired "~93%" framing (§5) down a
> second time to **~91%**. Per-user marginal cost is unchanged (~$0.91) — Sentry is
> flat-per-monitor, not per-user. **The structural point, which outlives this
> correction:** `monitorSeats.reserved = 1` and `uptime.reserved = 1`, and Sentry sells
> no reserved monitor volume (getsentry/sentry#73359, closed unshipped). So this is the
> one COGS row with **no plan tier absorbing growth** — every scheduled workflow
> engineering ships adds $0.78/mo forever, bounded only by the $50 PAYG cap, of which
> **$7.78 (≈9 monitors) remains**. At the cap, the failure is not a bill — **every
> monitor deactivates at once at renewal and check-ins are silently dropped** (#3958),
> so the model's next Sentry event is an *observability* outage, not a cost overrun.
> Next cliff **2026-08-16** (`onDemandPeriodEnd`). The $50 → $75 cap raise attempted in
> PR #6582 is **post-merge and deliberately NOT modeled here**; the $50 cap is current,
> and if it lands the headroom re-derives, not the burn. **Method note:** #6584's
> proposed parity gate compares this document's lines to `active` ledger rows — it
> would **not** have caught this one. The row was present, tabled, and anchored; only
> its *amount* was fiction. A parity gate checks existence; this needed a gate on
> **unverified estimates that outlive their own verify-by date**. Three such estimates
> remain live and cited here: **Resend Pro** ($20, since 2026-06-16), **Proton Mail**
> ($14, since 2026-07-16), and **all Hetzner catalog-derived amounts** (~$50, since
> 2026-07-16) — each carrying a "verify on next invoice" caveat with no date and no
> owner. Filed as a scope note on #6584.

> **[2026-07-17 Review note — second pass]** Out-of-cycle correction against
> `expenses.md@2026-07-17` (#6602, expenses verify_by expiry gate). **Ledger
> accuracy, not new spend, and API-derived (not re-estimated):** a live Hetzner
> Cloud API read (`/v1/pricing`, `/v1/primary_ips`, 2026-07-17) closed the two
> pre-existing #6589 gaps flagged in the first-pass note above. **(1) Volume FX
> basis:** the four active volume rows were priced at a stale ~$0.044/GB basis;
> the live catalog is **EUR 0.0572/GB net**, so at the host rows' ~1.08 FX they
> book web-1 **0.88 → 1.24**, web-2 **0.88 → 1.24**, registry **2.64 → 3.71**,
> inngest **0.48 → 0.62** (+$1.93/mo). **(2) Missing Primary IPv4 rows:** web-1
> and the registry had no IPv4 line though the API confirms all five live hosts
> carry one billable IPv4; added at **$0.54 each** (+$1.08/mo). Product COGS
> **$231.33 → $234.34** (+1.30%), all-in burn **$651.18 → $654.19** (+0.46%).
> **Every break-even count is unchanged** — COGS-scope stays **5**
> (⌈234.34 ÷ 49⌉ = ⌈234.34 ÷ 48⌉ = 5) and all-in stays **14**
> (⌈654.19 ÷ 49⌉ = ⌈654.19 ÷ 48⌉ = 14); **neither re-derivation trigger fired**
> (subtotal shift <10% AND no ⌈burn ÷ price⌉ boundary crossed at $49 or $48), so
> per §4.1 this is a **line-and-anchor update, not a full re-derivation**.
> Precise margins nudge: all-in 50-user **73.42% → 73.30%** (gross) / **72.87% →
> 72.74%** (Stripe-net); COGS-based **90.56% → 90.44%**. Per-user marginal
> **~$0.91 → ~$0.94** (the web-1 /workspaces volume now amortizes to ~$0.11/user,
> was ~$0.08). **All Hetzner amounts remain catalog-EUR estimates** — the Cloud
> API returns catalog EUR + inventory only (invoices 404), so billed USD stays
> unverified and now carries a machine-readable `verify_by` marker (2026-08-01)
> that the new `scripts/expenses-verify-by-check.sh` gate enforces on the calendar.

> **[2026-07-17 Review note — web-2 retired, destroy applied]** web-2 (soleur-web-2,
> fsn1) was destroyed via the supervised operator-local apply on 2026-07-17
> (#6538/#6463 CLOSED; verified — 0 servers/volumes named web-2, terraform state
> clean, Cloudflare connector census 2 → 1, web-1 serving). Its three COGS rows —
> CX33 host $9.17, 20 GB volume $1.24, Primary IPv4 $0.54 = **$10.95/mo** — are
> removed from `expenses.md` and the COGS table below. (The earlier "~$10.59"
> estimate predated the #6602 volume-FX correction that re-booked the volume
> $0.88 → $1.24.) Product COGS **$234.34 → $223.39** (−$10.95, −4.67%), all-in burn
> **$654.19 → $643.24**. **Both break-evens unchanged** — COGS-scope stays **5**
> (⌈223.39 ÷ 49⌉ = ⌈223.39 ÷ 48⌉ = 5) and all-in stays **14** (⌈643.24 ÷ 49⌉ =
> ⌈643.24 ÷ 48⌉ = 14); no ⌈burn ÷ price⌉ boundary crossed. All-in margin at 50-user
> scale (Stripe-net $2,400 basis) nudges **72.74% → 73.20%**; COGS-based
> **90.24% → 90.69%**. This is the deferred B5.2 ledger removal from the #6538
> retirement, executed post-destroy-verify (the rows billed until the host died —
> see the B6.11 note in `specs/feat-6538-web2-fsn1-orphan/tasks.md`). No vendor,
> sub-processor, or classification change.

> **[2026-09-23 Review note]** Out-of-cycle update against `expenses.md@2026-09-22`:
> reaching the prior Flagsmith account limit forced an upgrade to an active **$45/month**
> subscription. Flagsmith is Product COGS because it provides the runtime feature-flag
> service used to deliver product behavior. This review also folds in four active ledger
> changes whose line items had not reached the current subtotal: the registry host repin
> (**+$15.12/month**, active since 2026-08-10) and the additive Inngest LUKS volume
> (**+$0.62/month**, active since 2026-09-18), Better Stack's paid observability plan
> (**+$68/month**, active since 2026-08-16), and Sentry's additional monitor usage
> (**+$2.34/month**). Product COGS is therefore **$223.39 → $354.47**. The refresh also incorporates the active GitHub Team subscription already
> present in the ledger (**+$4/month**) into R&D, making its measured floor **≥$423.85**
> and the measured all-in floor **$643.24 → $778.32**. The claude-eval cron fleet remains
> unmeasured. The Flagsmith increment alone is **14.5%** of the corrected pre-upgrade
> COGS subtotal ($309.47), a material change that warrants refreshing the derived model.
> COGS break-even moves **5 → 8
> users** at both $49 gross and $48 Stripe-net. All-in break-even moves to **16 users**
> at $49 gross and **17 users** at $48 Stripe-net. At 50 users, gross COGS margin becomes
> **85.53%** and measured all-in margin becomes **68.23%**; after the $50 Stripe-fee floor
> they become **85.23%** and **67.57%**.

> **[2026-09-23 Review note — #8611 fleet]** Same day, against `expenses.md@2026-09-23`,
> on top of the Flagsmith note directly above. That note's figures (Product COGS $354.47,
> R&D >= $423.85, all-in >= $778.32) are the baseline here and are not repeated. Its sentence
> "The claude-eval cron fleet remains unmeasured" is **superseded**. The only line this note
> moves is the fleet line. Product COGS is unchanged at $354.47.
>
> **The fleet is measured and booked.** The measurement uses the `SOLEUR_CLAUDE_COST`
> markers' own `cost_usd`, the CLI's `total_cost_usd`, which includes sub-agent spend. It sits
> nested at `raw.message.cost_usd` since #8344. The fleet metered **$159.81 over 30 days**.
> The key had credit on only ~9.3 of those days, so the funded-day run-rate is ~$17/day, or
> **~$516/month**, booked `516.00` / `active`. **51% ($82.04) was duplicate sessions**: a
> Cloudflare 524 made Inngest re-run the unmemoized claude-eval step. The row stays **R&D**,
> not COGS, on the same basis as the Max seats. The run-rate is booked, not the $159.81
> realized draw. The realized figure is low only because the key sat dry for ~20.7 of 30 days
> and the fleet did no work. This document models burn, and booking the exhaustion as a
> saving would break that. #8611 adds a single-flight guard, re-pins `AUDIT_MODEL` to
> `claude-opus-5-5`, and adds a per-run `--max-budget-usd` cap and a 2/hour throttle on all
> **18 Claude spawn sites**. It **projects ~$7/day ≈ $208/month**, which is **NOT booked**. It
> is a projection, to be re-measured after 14 funded days (ledger `verify_by` 2026-10-23).
>
> **The R&D subtotal is still a floor** (`>=`), for two reasons. First, `Anthropic API (CI)`
> is still `0.00 (unmetered)`. Second, the fleet figure itself is partial:
> `cron-compound-promote` and `cron-weekly-release-digest` draw the same key over HTTP and are
> not in it. `cron-daily-triage` and `cron-follow-through-monitor` emitted no marker before
> #8611. In the exhausted $50 top-up window, only $42.56 was metered.
>
> **Arithmetic.** R&D: 423.85 + 516.00 = **>= 939.85**. All-in: 359.47 + 939.85 =
> **>= 1,299.32**, up from >= 778.32 (+$521.00, +66.9%). Break-evens:
>
> - COGS-scope is unchanged at **8** on both prices.
> - All-in moves **16 → >= 27** at $49 (⌈1,299.32 ÷ 49⌉ = ⌈26.52⌉ = 27) and **17 → >= 28** at
>   $48 (⌈1,299.32 ÷ 48⌉ = ⌈27.07⌉ = 28). The +$5 Supabase compute delta crossed the 27-user
>   boundary on the $48 arm — Stripe drag splits the all-in count again (27 vs 28).
>
> Margins at 50-user scale:
>
> - COGS-based margins are 85.33% (gross) and 85.02% (Stripe-net), ~0.2 pt worse.
> - All-in: **68.23% → 46.97%** gross, from (2,450 − 1,299.32) ÷ 2,450 = 1,150.68 ÷ 2,450.
> - All-in: **67.57% → 45.86%** Stripe-net, from (2,400 − 1,299.32) ÷ 2,400 = 1,100.68 ÷ 2,400.
> - These are ceilings, because burn is a floor.
>
> **Sensitivity.** If the #8611 projection holds, the fleet costs ~$208. R&D would then be
> >= 631.85 and all-in >= 991.32. The all-in break-even would be **21** at both prices
> (⌈991.32 ÷ 49⌉ = ⌈20.23⌉ = 21; ⌈991.32 ÷ 48⌉ = ⌈20.65⌉ = 21), and the all-in margin 59.54%
> gross / 58.90% Stripe-net.
>
> **cron-ux-audit ($15, COGS) was NOT re-derived.** The #8611 plan asks for it, but
> `server/inngest/cron-budgets.ts` records **no funded run in the 2026-08-24..09-23 window**.
> That is why its per-run cap is the $10 audit-tier default. There is no marker to derive from,
> so the $15 stands, unverified since 2026-04-19, with its `verify_by` 2026-08-30 expired.
>
> **Double-count hazard for the re-measure.** The fleet's 18 spawn sites **include**
> `cron-ux-audit`, which is also ledgered separately as this $15 COGS line. It contributed $0
> to the $159.81, so the window is clean. The ledger's re-measure query (`source LIKE cron:%`)
> must exclude `source = cron:cron-ux-audit`, or that spend is booked twice, once as COGS and
> once as R&D.
>
> **Superseded 2026-09-23 (#8611 review):** three statements above need correcting. (1) "#8611
> … re-pins `AUDIT_MODEL`": the re-pin landed on main via #8601; #8611 only planned it. (2) The
> ~$208/month projection covers the **previously metered sites only**. Once `cron-daily-triage`
> and `cron-follow-through-monitor` are metered and the window's calendar mix is normalised (it
> held 2 Mondays and no 1st-of-month runs), the whole fleet is more likely **~$240–340/month**. The
> sensitivity's break-even of 21 users is therefore a **lower bound** on the post-fix count, not an
> estimate of it. (3) "its per-run cap is the $10 audit-tier default": at review, n=1 was treated as
> no data and the audit-tier default was raised to **$15**, so cron-ux-audit's cap is now $15. The
> ledger's re-measure recipe now excludes `source = cron:cron-ux-audit`.
>
> **[2026-09-28 Review note — Supabase compute Micro→Small declared]** Out-of-cycle, against
> `expenses.md@2026-09-28` (#9168, ADR-260). The prd app project (`soleur-web-platform`,
> ifsccnjhymdmidffkzhl) is moving Micro → Small compute — **+$5/mo net** (Small ≈$15/mo vs the
> Micro ~$10/mo absorbed by the Pro credit). **Declared, NOT booked:** the Terraform change in this
> PR is a zero-diff import pinned to live `instance_size = "micro"`; the `"small"` flip is a
> deliberately sequenced follow-up apply. Same rule as every phantom row in this document — the
> delta enters Product COGS when the apply runs, not before. When it lands: Product COGS
> **354.47 → 359.47** (+1.4%), all-in floor **≥1,294.32 → ≥1,299.32**; no `⌈burn ÷ price⌉`
> boundary crosses at $49 or $48 (COGS stays **8**, all-in stays **≥27**), and margins move <0.2 pt —
> so per §4.1 this will be a **line-and-anchor update, not a full re-derivation**. Same ledger
> note: the Better Stack Responder deferral's trigger ("first incident with user-visible latency
> from email-only routing") fired on 2026-09-28 (the 09-15 outage was the same risk class —
> a page that cannot reach a human — but its latency was missing detection, not delivery)
> and the seat was **still declined**
> — the $0 Slack path was chosen (ADR-260); the deferred row stands, revisit-if-insufficient. No
> line item changes.

> **[2026-09-29 Review note — Supabase compute Micro→Small LANDED]** The flip declared
> above applied today (PR #9235, apply run 36633715088): `billing/addons` now returns
> `ci_small` (2 GB, baseline_disk_io 174 MB/s — 2× Micro's 87, matching Supabase support's
> EBS-IO-balance-exhaustion diagnosis) and the vendor's opt-in email confirms **$15/mo,
> billed hourly in-arrears**. Line-and-anchor update per the note above: the COGS table
> gains the `Supabase compute add-on — Small` line at **+5.00**; Product COGS
> **354.47 → 359.47**, all-in floor **≥1,294.32 → ≥1,299.32**. One correction to the
> arithmetic it predicted: at the $48 Stripe-net price the all-in count does move —
> ⌈1,299.32 ÷ 48⌉ = ⌈27.07⌉ = **28**, not the "stays ≥27" it claimed (at $49 it does stay
> ≥27: ⌈26.52⌉). COGS-scope stays **8** on both prices; margins at 50-user scale become
> COGS 85.33% gross / 85.02% net, all-in 46.97% gross / 45.86% net (each ~0.2 pt worse, as
> predicted). The #9237 soak/arm follow-through rides on top.

> **[2026-11-17 Review note — Sentry line re-read, #12844]** Out-of-cycle, against
> `expenses.md@2026-11-17`. A live read of `GET /customers/jikigai-eu/` (period 2026-11-17 to
> 2026-12-16) puts the Sentry line at **$54.06**: $29 base + $21.06 cron (28 active monitors,
> 27 billable × $0.78) + $4.00 uptime (5 monitors, 4 billable × $1.00), accrued. The 73.56 it
> replaces was anchored `@2026-08-03`; most of the drop is the 2026-10-29 monitor prune, and only
> the $4.00/mo uptime is #12844's saving (ADR-328: Sentry keeps 1 uptime monitor, the production
> app). The 2026-11-17 invoice of $84.48 is billing lag from the prune. Totals that sum the Sentry
> line, recomputed from this file's own rows (the 22 COGS rows sum to 380.07; R&D subtotal 939.85):
> Product COGS **380.07 − 73.56 + 54.06 = 360.57**; all-in floor **360.57 + 939.85 = ≥1,300.42**
> (≥992.42 on #8611's post-fix projection, 360.57 + 631.85). Break-even: COGS ⌈360.57 ÷ 49⌉ =
> ⌈7.36⌉ = **8** and ⌈360.57 ÷ 48⌉ = ⌈7.51⌉ = **8**; all-in ⌈1,300.42 ÷ 49⌉ = ⌈26.54⌉ = **27** and
> ⌈1,300.42 ÷ 48⌉ = ⌈27.09⌉ = **28**, so no boundary moves against the 2026-11-16 basis. Margins at
> 50 users: COGS (2,450 − 360.57) ÷ 2,450 = **85.28%** gross, (2,400 − 360.57) ÷ 2,400 = **84.98%**
> net; all-in (2,450 − 1,300.42) ÷ 2,450 = **≤46.92%** gross, (2,400 − 1,300.42) ÷ 2,400 =
> **≤45.82%** net (≤58.65% on the post-fix projection). The Totals list, Break-Even, margin and
> Gate #4 sections below still read the 2026-09-29 basis (359.47 / 1,299.32), as the 2026-11-16
> correction left them, and are re-derived at the next monthly review. Projection: the 2026-12-16
> invoice is $50.06 to $55.06 (the top end if the new app monitor counts as a sixth uptime monitor
> this period), depending on whether the accrued $4.00 uptime is refunded
> (unverified); steady state **$50.06/mo** ($29 + 27 × $0.78), giving COGS 356.57 and all-in
> ≥1,296.42 (8 / 8 and 27 / 28 users); **$53.18/mo** once #12386 adds 4 host-kernel cron monitors
> ($29 + 31 × $0.78), giving COGS 359.69 and all-in ≥1,299.54 (8 / 8 and 27 / 28). That re-route
> replaces the 2026-11-16 correction's pending change (2): the 4 paused heartbeats no longer buy a
> second $20.00 Better Stack pack. The #12827 Responder 2→1 break-even figures in the 2026-11-16
> correction were derived on the 73.56 Sentry line. Re-derived on this basis: the cut gives COGS
> 326.57, **7** users at both $49 and $48 (8 on the old basis), and all-in ≥1,266.42, **26** users at
> $49 and **27** at $48.

## Monthly Burn

Monthly burn is split into two scopes: **R&D / dev tooling** (investments that accelerate engineering, not per-user product delivery) and **product COGS** (infrastructure and services consumed in running the product for paying users). This split is load-bearing for break-even math and for the gross-margin-at-scale claim in §5. Reporting a single blended number either collapses under scrutiny (the small-number framing omits real recurring costs) or misrepresents product economics (the large-number framing taxes product margins with engineering-accelerator spend). The split is defensible and carries forward cleanly into pricing conversations.

**Classification rule:** Claude Code Max 20x seats ($200/seat [expenses.md@2026-04-19]) and GitHub Copilot ($10 [expenses.md@2026-04-19]) are engineering accelerators — they make the one-founder engineering team faster, but they do not scale per paying user. Moving these to R&D reduces product COGS materially. If a decision is ever made to use these seats as a per-user service delivery mechanism, reclassification is required.

### R&D / Dev Tooling

| Line | Amount (USD/mo) | Source |
|------|----------------:|--------|
| GitHub Copilot (Business) | 10.00 [expenses.md@2026-04-19] | `expenses.md` |
| GitHub Team (jikig-ai, 1 seat) | 4.00 [expenses.md@2026-09-22] | `expenses.md` (active; invoice details pending verification) |
| Claude Code Max 20x — seat 1 | 200.00 [expenses.md@2026-04-19] | `expenses.md` |
| Claude Code Max 20x — seat 2 | 200.00 [expenses.md@2026-04-19] | `expenses.md` |
| Anthropic API (CI) | 0.00 (unmetered) [expenses.md@2026-07-30] | `expenses.md` |
| Anthropic API (claude-eval cron fleet) | 516.00 [expenses.md@2026-09-23] | `expenses.md` (measured over 16 of 18 Claude spawn sites, 2026-09-23 from the `SOLEUR_CLAUDE_COST` markers' `cost_usd` — the **pre-#8611 funded-day run-rate**; the ~$208 post-fix figure is a projection and is NOT booked — see the #8611 fleet note) |
| Hetzner CX33 (grok-dogfood, operator dogfood host) | 9.17 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner Primary IPv4 (grok-dogfood) | 0.54 [expenses.md@2026-07-16] | `expenses.md` |
| xAI API (Grok 4.5 dogfood) | 0.14 (accruing) [expenses.md@2026-07-16] | `expenses.md` (metered — see note) |
| **Subtotal R&D / Dev Tooling** | **>= 939.85 [expenses.md@2026-09-23]** | still a floor — `Anthropic API (CI)` books `0.00 (unmetered)`, and the fleet figure omits two crons that draw the key over HTTP (see the #8611 fleet note) |

> **xAI API line (#6545, tabled 2026-07-16 on merge of #6554):** `expenses.md` books this
> row's amount as **100.00**, which is its **soft-ceiling kill-switch**, not a draw — the
> same row records the first billable batch at **≈ $0.14** (2026-07-16). Tabled here at the
> **actual draw** because this document models **burn**, not authorization. (This sentence
> previously justified that by "mirroring the `Anthropic API (CI claude-code-action)` line
> below (`0.00 (accruing)`)" — that row is now `Anthropic API (CI)` at `0.00 (unmetered)`,
> which books *no measurement at all* and is therefore no longer an actual-draw precedent.
> The burn-not-authorization rule stands on its own; corrected 2026-07-30.) Booking the
> ceiling would overstate all-in burn by ~$100/mo (+16%) and move the all-in break-even
> **13 → 15 users** on money that has not been spent. Re-derive when the first real monthly
> draw lands — VERIFY on the xAI console. *(The ledger booking a ceiling in the amount
> column while a sibling metered row books the draw is the same two-ways-priced defect this
> cycle fixed for cx33; tracked in #6584.)*

> **Anthropic API (CI) line (#5086, ADR-056):** `ANTHROPIC_API_KEY` draw from CI —
> R&D, not COGS (engineering accelerator, same basis as the Max seats). Seeded
> `0.00`/**`unmetered`** — corrected 2026-07-30 from `accruing`, which asserted a
> measurement in progress. The two capture sources this line was seeded against are
> dormant (`claude-code-review.yml` is `disabled_manually`;
> `test-pretooluse-hooks.yml` is `workflow_dispatch`-only), so
> `knowledge-base/finance/api-spend-ledger.jsonl` holds **0 records** and the "first
> monthly reconciliation" has no input. Local Max-subscription loops carry **$0 marginal** and
> are deliberately not ledgered — per-loop dollars would manufacture a false
> billing surprise.
>
> **Metering gap (recorded 2026-07-30, corrected at review).** Two things were conflated
> and must not be again. **(a) The claude-eval cron fleet IS metered today.** ADR-108 emits a
> per-run `SOLEUR_CLAUDE_COST` marker on every substrate exit carrying the CLI's own
> `total_cost_usd` and `source: cron:<name>`; the ClickHouse query is committed in
> `betterstack-log-query.md`. It needs **no** `ANTHROPIC_ADMIN_KEY`. What #6297 blocks is only
> the **authoritative org-total**. Retention is 3 days, so a monthly figure is a
> cadence-weighted extrapolation, not a direct read — which is why the fleet row books
> `UNMEASURED` rather than a guess, and why any subtotal containing it is a **floor**.
> **(b) CI is partly metered.** `fix-constraints-stage-a.yml` is active and wires
> `Capture API spend`, but its agent step fires only on a red gate — a zero-yield meter, not a
> missing one. Genuinely unmetered: `ci.yml`'s `plugin-root-propagation-gate` and
> `sandbox-canary-capture-gate`. The pre-exhaustion spend-vs-budget alert is #5692;
> exhaustion is detected AT the wall by the hourly credit probe, never ahead of it.
> This gap does not touch the two `$0` claims that matter most to the model: per-user
> inference is BYOK-funded (below), and local Max loops are subscription-funded (above).
>
> **Superseded 2026-09-23 (#8611):** part (a)'s "the fleet row books `UNMEASURED`" no longer
> holds. The fleet was measured from the markers' own `cost_usd` (nested at
> `raw.message.cost_usd` since #8344; the top-level path reads 0) over a 30-day window, using
> the hot table UNION the s3 archive, so the "retention is 3 days" limit did not apply. Result:
> **$516.00/mo**, booked `active`. The fleet row no longer makes the R&D subtotal a floor. It is
> still a floor because of part (b): CI is still `unmetered`. Part (b) is unchanged. Figures
> and arithmetic are in the `[2026-09-23 Review note — #8611 fleet]` at the top of this
> document.
>
> **Superseded 2026-09-23 (#8611 review):** "The fleet row no longer makes the R&D subtotal a
> floor" is wrong. The fleet figure is itself partial — measured over 16 of 18 spawn sites, and it
> omits `cron-compound-promote` and `cron-weekly-release-digest`, which draw the same key over
> HTTP — so the fleet row is a second reason the subtotal is a floor, alongside CI.

### Product COGS

| Line | Amount (USD/mo) | Source |
|------|----------------:|--------|
| Hetzner CX33 (web-1, web platform) | 9.17 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner Volume (web-1, 20 GB) | 1.24 [expenses.md@2026-07-17] | `expenses.md` (FX-basis corrected — #6602) |
| Hetzner Primary IPv4 (web-1) | 0.54 [expenses.md@2026-07-17] | `expenses.md` (#6589 gap added — #6602) |
| Hetzner CPX22 (zot registry, hel1) | 21.05 [expenses.md@2026-08-10] | `expenses.md` — **REPIN NOW BILLING (was cx23 @ 5.93).** This line set its own flip condition and it has fired: it read *"repin DECLARED, not billing … on the host-replace this becomes 21.05 (+15.12/mo): re-run the subtotals then, not before."* `registry-luks-recut` ran 2026-08-10 (Actions run 31437037877) and the replace happened. Verified LIVE rather than inferred from the dispatch: `soleur-registry` id=161264730 is type=cpx22, created 2026-08-10T22:16:50Z, on a fresh 60 GB volume id=106585109 (prior store id=106286457 destroyed). Subtotals re-run exactly as instructed, and the arithmetic is the one this line pre-derived, unchanged: Product COGS `223.39 → 238.51` (+6.77%), all-in `643.24 → 658.36`, and **no `ceil(burn ÷ price)` boundary crossed** at $49 or $48 — COGS stays 5 users on both, all-in stays 14 on both. That is why the break-even and margin figures elsewhere are untouched: tested, not assumed. The cx23 ledger row is `retired` the same date — the pair moves together or the host is double-counted. **VERIFY against the first Hetzner invoice covering 2026-08-10 onward.** *Superseded text, kept because it is what made this flip checkable:* `expenses.md` — **repin DECLARED, not billing.** #7309 (2026-08-06) set `var.registry_server_type` to `cpx22`, but that PR schedules no `terraform apply`, so `soleur-registry` is still a live cx23 drawing the cx23 rate and **this line is correct as it stands**. On the host-replace this becomes 21.05 (+15.12/mo): re-run the subtotals then, not before. Sizing the deferral, with the arithmetic shown so the next reader can check it rather than trust it: `+$15.12 / $223.39 = +6.77%` of Product COGS (basis-invariant — numerator and denominator carry the same FX factor, so EUR gives the same figure), and **no** `ceil(burn / price)` boundary is crossed at either $49 or $48 — COGS `223.39 -> 238.51` keeps `ceil(./49) = ceil(./48) = 5`, all-in `643.24 -> 658.36` keeps both at 14. Both limbs of the 2026-07-17 review note's test are therefore satisfied, which is why the subtotals below are untouched. **That 10% bar is a threshold set for this change, not a rule this document defines** — the 2026-07-17 note cites a `§4.1` that does not exist in this file. |
| Hetzner Volume (registry, 60 GB) | 3.71 [expenses.md@2026-07-17] | `expenses.md` (FX-basis corrected — #6602) |
| Hetzner Primary IPv4 (registry) | 0.54 [expenses.md@2026-07-17] | `expenses.md` (#6589 gap added — #6602) |
| Hetzner CPX22 (inngest control plane, hel1) | 21.05 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner Volume (inngest, 10 GB) | 0.62 [expenses.md@2026-07-17] | `expenses.md` (FX-basis corrected — #6602). **RETIRED 2026-10-09 (#8285): the ledger row is `retired`. The 0.62 stays in the derived totals until the next monthly review re-derives them (immaterial: about 0.2% of Product COGS).** |
| Hetzner Volume (inngest LUKS, 10 GB) | 0.62 [expenses.md@2026-09-18] | `expenses.md` (#6894 — the additive cutover target; bills concurrently with the row above until the backstop is retired, #8285 — retired 2026-10-09, so this is now the only Inngest volume line) |
| Hetzner Primary IPv4 (inngest) | 0.54 [expenses.md@2026-07-16] | `expenses.md` |
| Hetzner CPX12 (bastion) | 10.25 [expenses.md@2026-12-02] | `expenses.md` (ADR-327, #12866, #13113; catalog estimate) |
| Hetzner Primary IPv4 (bastion) | 0.54 [expenses.md@2026-11-28] | `expenses.md` (#12866; catalog estimate) |
| Supabase Pro + Custom Domain | 35.00 [expenses.md@2026-04-19] | `expenses.md` |
| Supabase Inngest project (`soleur-inngest-prd`, Micro compute) | 10.00 [expenses.md@2026-07-16] | `expenses.md` |
| Supabase compute add-on — Small (prd app project, `ifsccnjhymdmidffkzhl`) | 5.00 [expenses.md@2026-09-29] | `expenses.md` (live `ci_small` since 2026-09-29; Small $15/mo vs Micro ~$10/mo Pro-credited → net delta) |
| Plausible Analytics (Growth) | 9.00 [expenses.md@2026-04-19] | `expenses.md` (EUR 9) |
| Anthropic API (cron-ux-audit) | 15.00 [expenses.md@2026-07-30] | `expenses.md` (one cron; figure unverified since 2026-04-19 — see the Anthropic note below this table) |
| Cloudflare `soleur.ai` domain (amortized $70/yr ÷ 12) | 5.83 [expenses.md@2026-04-19] | `expenses.md` |
| Sentry Team (error tracking + cron monitors, $29 base + $25.06 PAYG: 27 × $0.78 cron-monitor seats + 4 × $1.00 uptime monitors accrued this period) | 54.06 [expenses.md@2026-11-17] | `expenses.md` (live-verified 2026-11-17; 50.06 steady state once uptime is 1 monitor of 1 included, ADR-328 — see the 2026-11-17 review note) |
| Better Stack Responder (2 licenses × $34) | 68.00 [expenses.md@2026-11-16] | `expenses.md` (invoice-read; 34.00 after the pending 2→1 cut, #12827) |
| Better Stack (heartbeats $20.00 + Logs Europe PAYG $0.60) | 20.60 [expenses.md@2026-11-16] | `expenses.md` (invoice-read; logs vary month to month) |
| Resend Pro (outbound + transactional email, 50K emails/mo) | 20.00 [expenses.md@2026-06-16] | `expenses.md` (estimate — verify on next invoice) |
| Proton Mail Workspace Standard (2 users — `ops@soleur.ai` intake) | 14.00 [expenses.md@2026-07-16] | `expenses.md` (estimate — confirm exact monthly rate from Proton billing) |
| Cloudflare Load Balancing (Basic, 2 endpoints) | 5.00 [expenses.md@2026-11-29] | `expenses.md` (#12983; bought 2026-11-29, charged amount not read from an invoice) |
| Flagsmith | 45.00 [expenses.md@2026-09-22] | `expenses.md` (active monthly subscription; upgraded after reaching the prior account limit) |
| Cloudflare Workers Paid (keyward account) | 5.00 [expenses.md@2026-12-09] | `expenses.md` (#13799; read from the dedicated account's subscriptions, not from an invoice) |
| **Subtotal Product COGS** | **381.36 [expenses.md@2026-12-09]** | |

> **2026-11-16 Better Stack correction.** `expenses.md` now splits Better Stack by invoice line
> (the 2026-11-14 invoice): **Better Stack Responder 68.00** (2 Responder licenses at $34) and
> **Better Stack 20.60** (heartbeats $20.00 + Logs Europe PAYG $0.60). The vendor total is **88.60**,
> or about **54.60** after the pending 2→1 license cut (#12827). Line-and-anchor update, as on
> 2026-09-29: the table gains the 20.60 line and Product COGS moves **359.47 → 380.07** (+5.7%), all-in
> floor **≥1,299.32 → ≥1,319.92**. The Per-User Summary, Break-Even, margin and Gate #4 figures below
> still read 359.47 / 1,299.32 and are re-derived at the next monthly review; their user counts do not
> change: COGS 380.07 is **8** users at both $49 and $48, all-in ≥1,319.92 is **27** at $49 and **28**
> at $48. Two pending changes each cross a boundary, so whichever lands first requires a full
> re-derivation: (1) the 2→1 cut (all-in ≥1,285.92 is **27** at $48, down from 28); (2) unpausing the 4
> paused heartbeats (+$20; with 2 licenses COGS 400.07 is **9** users at both prices and all-in
> ≥1,339.92 is **28** at $49; after the cut it is COGS 366.07, 8 users, and all-in ≥1,305.92, 27 at $49
> and 28 at $48). This supersedes the 2026-09-28 review note's "the seat was **still declined** … the
> deferred row stands". The earlier review note's "Better Stack's paid observability plan
> (**+$68/month**, active since 2026-08-16)" equals the 2-license Responder line on this invoice;
> whether the 2026-08-16 charge was that same line is not verified (see `expenses.md`).

> **2026-11-28 bastion (#12866).** Line-and-anchor update: COGS **360.57 → 367.04** (+1.79%), all-in
> floor **≥1,300.42 → ≥1,306.89**. Counts unchanged on the booked rows: COGS 8 at $49 and $48; all-in 27 at $49, 28 at $48.
> After the pending Responder cut: 333.04 (7 at both) and ≥1,272.89 (26 / 27). Earlier notes'
> projections exclude this +6.47. The retired 0.62 Inngest line remains; Totals and the sections below
> still read the 2026-09-29 basis (359.47 / 1,299.32) until the next monthly review. Near boundary: the
> unbooked web-2 rows (+22.83) or git-data rows (+22.21) would each take COGS to 9 users at $48 (#6460).

> **2026-11-29 Load Balancing (#12983).** Line-and-anchor update: COGS **367.04 → 372.04** (+1.36%), all-in floor
> **≥1,306.89 → ≥1,311.89**. Counts unchanged on the booked rows: COGS 8 at $49 and $48; all-in 27 at $49, 28 at $48. The
> 2026-11-28 note's pending-cut projection is superseded, and two counts in it move: after the cut 338.04 (7 at $49, 8 at
> $48) and ≥1,277.89 (27 / 27). Near boundary, also moved: the unbooked web-2 rows (394.87) or git-data rows (394.25) would
> each take COGS to 9 users at both prices (#6460). Totals and the sections below still read the 2026-09-29 basis (359.47 /
> 1,299.32) until the next monthly review.

> **2026-12-02 bastion type (#13113), landed.** The D3 bastion replace (run 46976006201) retired the cx23 row and booked the
> cpx12 row: 5.93 → 10.25, COGS **372.04 → 376.36** (+1.16%), all-in floor **≥1,311.89 → ≥1,316.21**. Counts unchanged: COGS 8 at $49 and $48; all-in 27
> at $49, 28 at $48. After the pending cut, 342.36 (7 / 8) and ≥1,282.21 (27 / 27). The unbooked web-2 or git-data rows still
> take COGS to 9 at both prices (399.19 / 398.57). Totals still read the 2026-09-29 basis until the next monthly review.

> **2026-12-09 keyward Workers Paid (#13799).** Line-and-anchor update: the keyward Worker's dedicated Cloudflare account
> bills Workers Paid at $5/month (the old `approved-not-billing` 0.00 row is replaced). It is COGS: it runs the git-data key
> release, a service consumed in running the product. COGS **376.36 → 381.36** (+1.33%), all-in floor **≥1,316.21 →
> ≥1,321.21**. The subtotal row read 372.04 because the 2026-12-02 note did not carry its +4.32 into the table; the rows
> sum to 381.36 now. Counts unchanged on the booked rows: COGS 8 at $49 and $48; all-in 27 at $49, 28 at $48. One pending
> projection moves: after the Responder cut, COGS is 347.36, **8** users at $49 (was 7) and 8 at $48; all-in ≥1,287.21 stays
> 27 / 27. The unbooked web-2 or git-data rows still take COGS to 9 at both prices (404.19 / 403.57). Totals still read the
> 2026-09-29 basis until the next monthly review.

> **Proton Mail is COGS, not overhead (#6538, 2026-07-16).** The row is easy to read as
> G&A — it is not. Proton delivers `ops@soleur.ai`, the company operational address that
> `gdpr-policy.md` §4.13 and `privacy-policy.md` **disclose to data subjects** as the
> intake channel, and Proton is a **named sub-processor** in the Article 30 register and
> all three policies. Inbound mail forwards to Resend Inbound for AI-assisted triage, so
> Proton is the first hop of a disclosed processing chain — a service consumed in running
> the product, and a prerequisite for delivering the statutory Article 15/17 response
> path. It fails the R&D test (the bucket is engineering accelerators; Proton does not
> make engineering faster). Flat-rate, like Supabase Pro and Sentry — COGS does not
> require per-user linearity.

> **Sentry line is monitor-count-driven, and the count is uncapped (#6589, 2026-07-17).**
> Unlike every other flat-rate COGS row, this line **moves when engineering ships a
> scheduled workflow**. `monitorSeats.reserved = 1` and `uptime.reserved = 1`
> (live-verified via the Sentry API 2026-07-17), and no purchasable reserved volume
> exists (getsentry/sentry#73359, closed unshipped) — so monitors 2..n each bill
> $0.78/mo as PAYG with no plan tier to absorb them. The $50/mo `onDemandMaxSpend`
> cap is the only ceiling, and $44.56 of the current $75 cap is drawn: **~$30.44/mo of headroom, ≈39
> more monitors**. This is not a soft limit. At renewal,
> if PAYG cannot cover all active monitors, **every monitor deactivates at once** and
> check-ins are silently dropped (#3958). Re-derive this
> line whenever the active monitor count changes.

**Totals:**

- **Product COGS:** $359.47/month [expenses.md@2026-09-29]
- **R&D / Dev Tooling:** ≥$939.85/month [expenses.md@2026-09-23] (≥$631.85 if #8611's post-fix fleet projection holds)
- **All-in recurring burn:** ≥$1,299.32/month [expenses.md@2026-09-29] (≥$991.32 if the post-fix projection holds)

Not counted (free-tier, test-mode, or metered-at-sub-cent; trigger-based upgrades listed in §4): Stripe, Buttondown, Doppler, LinkedIn, Bluesky, X API free tier, **Cloudflare R2 (cla-evidence)** — `active` and pay-per-use ($0.015/GB-mo + $0.36/M writes) but sub-cent/mo at realistic scale, so it is ledgered at 0.00 and not tabled. *(Scope of this list widened 2026-07-16 (#6538) from "free-tier or test-mode" to admit the metered-sub-cent case: R2 is `active` and fits neither prior label, so it fell through both the tables and this list. #6584's parity gate must treat this line as the authoritative not-counted set.)*

## Per-User Infrastructure Cost

The question this section answers: **what does the marginal paying user cost us in infrastructure?** At current architecture the answer is near-zero, because the hot variable cost (LLM inference) is externalized to the user's own API key.

### BYOK — Architectural Commitment

Per-user LLM inference cost is **$0** because inference runs on user-owned Anthropic API keys (Bring-Your-Own-Key). This is not a pricing choice — it is a **load-bearing architectural commitment** of the cost model. The $49/mo break-even math, the gross-margin-at-scale claim, and the scaling-triggers table all assume BYOK.

**If a managed-LLM fallback tier (e.g., Soleur-provisioned inference credits) is ever introduced, every number in this document must be re-derived.** Managed inference re-loads per-user variable cost and collapses COGS-based margins. See `engineering/architecture/decisions/ADR-004-byok-encryption-model.md` for the encryption dimension; the cost-model dimension is documented here.

### CX33 Session Capacity

The current Hetzner CX33 host (web-1: 4 shared vCPU, 8 GB RAM, 80 GB SSD, $9.17/mo [expenses.md@2026-07-16]) sustains approximately **10–12 concurrent agent sessions without Playwright**. Sessions with Playwright browser automation reduce this ceiling meaningfully; exact headroom depends on browser count. See `knowledge-base/operations/expenses.md` Hetzner CX33 notes for the operating-model assumption.

Per-user server cost at capacity (11 concurrent, amortized): **$9.17 / 11 ≈ $0.83 per concurrent user slot [expenses.md@2026-07-16]**. This is a capacity-bound number, not a per-MAU cost — a single slot serves many MAUs across time.

### Volume Amortization

Hetzner Volume (20 GB persistent storage for `/workspaces`) at $1.24/mo [expenses.md@2026-07-17] amortizes to $0.11/user/mo at 11 concurrent users. Negligible until the 20 GB cap is approached.

### Supabase Pro Headroom

Supabase Pro ($35/mo [expenses.md@2026-04-19], bundled with custom-domain add-on) offers 500 MB database, 50K MAU, 1 GB file storage, 2 GB bandwidth on-plan. Until those limits are approached, marginal user cost on Supabase is **$0**; when approached, the upgrade is to higher Pro-tier limits (not a plan change). See §4 for the scaling-trigger row.

### Per-User Summary

At current architecture and headroom:

| Component | Marginal cost/user (USD/mo) |
|-----------|-----------------------------|
| LLM inference | $0 (BYOK) |
| Server capacity (1 slot of 11 on CX33) | ~$0.83 [expenses.md@2026-07-16] |
| Persistent storage (volume amortized) | ~$0.11 [expenses.md@2026-07-17] |
| Database / auth / bandwidth (Supabase Pro headroom) | ~$0 until trigger |
| **Marginal user cost** | **~$0.94 [expenses.md@2026-07-17]** |

This is a steady-state approximation, valid while users remain within Supabase Pro limits and CX33 session capacity.

## Break-Even Analysis

Price anchor: **$49/month** per Pro tier (`product/pricing-strategy.md`). Math is burn ÷ price, rounded up.

### Gross-price arithmetic (before Stripe fees)

| Scope | Burn (USD/mo) | Price ($49) | Users to break even |
|-------|--------------:|------------:|--------------------:|
| Product COGS | 359.47 [expenses.md@2026-09-29] | 49 | ⌈359.47 ÷ 49⌉ = **8 users** |
| All-in (COGS + R&D / Dev Tooling) | ≥1,299.32 [expenses.md@2026-09-29] | 49 | **≥27 users** (⌈1,299.32 ÷ 49⌉ = ⌈26.52⌉ = 27 on the measured floor) |

### Stripe fee drag

Stripe live-mode fees: **2.9% + $0.30 per US charge**, **1.5% + EUR 0.25 per EU card charge**, no monthly minimum [expenses.md@2026-04-19]. For a $49 EU-card charge: $49 × 1.5% = $0.735, + ~$0.27 (EUR 0.25 ≈ USD 0.27) = **≈ $1.00 fee per user/mo**. US mix is higher (~$1.72 per $49 charge); using the EU-card number as the charitable floor.

Effective **net revenue per user after Stripe fees: ~$48/month** (EU floor) to ~$47.28/month (US).

### Net-price arithmetic (after Stripe fees, EU floor)

| Scope | Burn | Net price ($48) | Users to break even |
|-------|-----:|----------------:|--------------------:|
| Product COGS | 359.47 [expenses.md@2026-09-29] | 48 | ⌈359.47 ÷ 48⌉ = **8 users** |
| All-in | ≥1,299.32 [expenses.md@2026-09-29] | 48 | **≥28 users** (⌈1,299.32 ÷ 48⌉ = ⌈27.07⌉ = 28 on the measured floor) |

COGS rounds up to **8 users** at both prices. The measured all-in floor is **27 users** at $49 gross and **28** at $48 net — the +$5 Supabase compute delta (2026-09-29) pushed the $48 quotient to 27.07, so Stripe fee drag splits the count again (it had re-unified at 27/27 on the $1,294.32 floor, after splitting 16 / 17 on the pre-fleet $778.32 floor). The claude-eval cron fleet is now measured and booked at its pre-#8611 funded-day run-rate (the 2026-09-23 #8611 fleet note). All-in is still a floor, because CI is unmetered and two HTTP-drawing crons are outside the fleet figure. If #8611's ~$208/mo post-fix projection holds (previously metered sites only; the whole fleet is more likely ~$240–340/mo once daily-triage and follow-through are metered and the calendar mix is normalised), all-in is ≥$991.32 and the break-even is **≥21 users** at both prices (⌈20.23⌉ / ⌈20.65⌉) — a lower bound.

## Scaling Triggers

Each row is a trigger that forces a spend upgrade. "Upgrade delta" is the monthly increase to the next tier, not the new absolute total.

| Service | Current | Trigger | Upgrade delta (USD/mo) | Source |
|---------|---------|---------|-----------------------:|--------|
| Supabase Pro | $35.00 [expenses.md@2026-04-19] (Pro + custom domain) | Any of: 500 MB DB, 50K MAU, 1 GB file storage, 2 GB bandwidth | Pro-tier limit overages billed per-usage (DB storage ~$0.125/GB, bandwidth ~$0.09/GB, MAU ~$0.00325/MAU); no plan change until Team ($599/mo) | `expenses.md` + Supabase Pro pricing |
| Hetzner CX33 session capacity | $9.17 [expenses.md@2026-07-16] (~11 concurrent) | Sustained >10–12 concurrent agent sessions or Playwright-heavy workload | Upgrade to CX43 (~$29/mo delta TBD — verify at Hetzner pricing at trigger time) | `expenses.md` CX33 notes |
| X API | $0 [expenses.md@2026-04-19] (free tier) | First paying customer or $500 MRR (per #497) | +$100.00/mo (X API Basic) | `expenses.md` deferred row + #497 |
| Resend Pro | $20.00 [expenses.md@2026-06-16] (active; outbound + transactional, 50K emails/mo) | >50K emails/mo | Resend Scale-tier overage (delta TBD at trigger) | `expenses.md` (estimate — verify on next invoice) |
| Buttondown | $0 [expenses.md@2026-04-19] (free tier) | >100 newsletter subscribers | +$9.00/mo (Basic) | `expenses.md` |
| Plausible Analytics | $9.00 [expenses.md@2026-04-19] (Growth, EUR 9) | >10K pageviews/mo | Tier upgrade on Plausible Growth ladder — delta TBD at trigger | `expenses.md` |
| Sentry Team | $54.06 [expenses.md@2026-11-17] (active; $29 base + $25.06 PAYG accrued this period: 27 billable cron-monitor seats × $0.78 + 4 billable uptime monitors × $1.00, live-verified; $50.06 steady state with uptime at 1 monitor of 1 included, ADR-328) | Further cron-monitor growth — each new scheduled workflow adds $0.78/mo, uncapped (`reserved = 1`); each Sentry uptime monitor beyond the 1 included adds $1.00/mo (ADR-328); the 4 host-kernel cron monitors of #12386 add $3.12/mo | $49.94/mo residual PAYG headroom this period (**≈64 more monitors**) before the $75 cap (last read 2026-08-03) binds; at the cap, **all monitors deactivate at renewal** | `expenses.md` |
| Better Stack | $88.60 [expenses.md@2026-11-16] (Responder 68.00 + heartbeats/logs 20.60, invoice-read) | Active heartbeats above the next multiple of 10 (18 active of 22 today, `soleur-bastion-prd` armed 2026-12-02; the 4 paused `soleur-host-kernel-*` heartbeats are re-routed to per-host Sentry cron monitors when #12386 arms them, so they stay out of the active count and no second pack is bought: $3.12/mo on Sentry instead of $20/mo here); logs ingest above the included 3 GB. Uptime monitors: 9 of 10 included after #12844 (ADR-328) | +$20/mo per additional 10 active heartbeats; about $0.60 per extra GB of logs (PAYG) | `expenses.md` |
| Claude Code Max 20x token ceiling | $400.00 [expenses.md@2026-04-19] (2 seats, flat) | Cumulative loop usage hits the Max-20x rolling token/usage ceiling → forces a 3rd seat or API spillover | +$200/mo (seat 3) or metered API overage | #5086 exposure note — no automated quota signal exists today; re-evaluate on sustained rate-limit/slowdown symptoms |

Pre-planned upgrade exposure at "first paying customer" is **+$100/mo (X API Basic)** [expenses.md@2026-05-21]. Better Stack, Resend, and Sentry are active baseline costs counted in COGS above. Buttondown's trigger fires on volume.

## Gross Margin at Scale

Worked example: **50 paying users × $49/month = $2,450 MRR**. Two margin framings, both computed.

### Against Product COGS (the COGS-only framing)

```
Revenue:           $2,450
Product COGS:      $359.47 [expenses.md@2026-09-29]
Gross profit:      $2,090.53
Gross margin:      2,090.53 / 2,450 = 85.33%
```

### Against All-in Burn (the honest founder-economics framing)

```
Revenue:           $2,450
All-in burn floor: $1,299.32 [expenses.md@2026-09-29]
Contribution:      <= $1,150.68
Margin (all-in):   <= 1,150.68 / 2,450 = 46.97%
```

### Stripe Fee Drag

At 50 users × ~$1/user/mo Stripe fee (EU floor) = **$50/mo in fees**. Effective net revenue: $2,450 − $50 = **$2,400**.

- Adjusted COGS-based margin: ($2,400 − $359.47) / $2,400 = **85.02%**
- Adjusted all-in margin: ($2,400 − $1,299.32) / $2,400 = **≤45.86%** (≤58.70% if #8611's post-fix fleet projection holds: ($2,400 − $991.32) / $2,400)

The original "93% gross margin" claim is now **~86% on Product COGS**. It also elides R&D and dev-tooling burn. The more honest founder-economics number is a **≤47% measured all-in margin**. It was ≤68% before the claude-eval cron fleet was measured and booked on 2026-09-23 (#8611). It is still a ceiling, because CI spend is unmetered. Both should be cited side-by-side whenever the gross-margin claim is made.

## Pricing Gate #4 Status

This document addresses the **affordability** dimension of Pricing Gate #4 (`knowledge-base/product/pricing-strategy.md:152` — "Infrastructure ready | Cloud sync, hosted execution, and analytics dashboard are buildable (not necessarily built) | Not assessed"). The affordability side is now assessed: product COGS is $359.47/mo at current ledger [expenses.md@2026-09-29], break-even is **8 paying users** (COGS scope) / **at least 27 gross, 28 Stripe-net** (all-in [expenses.md@2026-09-29]), gross margins are **≤47% all-in (~85% COGS-scope)** at 50-user scale, and the BYOK architectural commitment keeps per-user variable cost near zero. **Cite the all-in figure, not the COGS-scope one** — §5 retires the "~93%" framing, and this section is the one most likely to be quoted outward.

The **buildability** dimension — whether cloud sync, hosted agent execution, and the analytics dashboard are actually buildable within a reasonable horizon — remains with **CPO / CTO**. That assessment is not closed by this document.

Pricing Gate #4 is therefore **partially addressed**, not closed. Do not cite cost-model.md as evidence that Gate #4 is green.

## Open Questions

- **Claude Code Max seat classification for external-facing framing.** The internal R&D/COGS split is defensible. Investor-facing or public cost-disclosure scrutiny may interpret $400/mo of "dev tooling" that is the literal mechanism of product delivery differently. Proposed resolution: cost-model.md is internal-first; produce an external-facing summary only when needed (e.g., investor update, pricing page justification), and keep the external framing consistent with the audit trail in `expenses.md`.
- **CX22 `telegram-bridge` R&D/COGS split.** The telegram-bridge host is not in the active recurring ledger [expenses.md@2026-04-19] and is classed historically as R&D. If/when the telegram bridge becomes a paying-customer channel, it reclassifies to COGS and this document needs a new row. Trigger: first paying customer using the telegram surface.
- **Managed-LLM-tier impact on the BYOK claim.** See §2 — any decision to offer a Soleur-provisioned inference tier forces a full re-derivation of the cost model. Who owns the trigger-decision: CPO for the product call, CFO for the cost re-derivation, CTO for the BYOK-encryption-model ADR update.
- **Cost-model review cadence ownership.** Current chain: CFO agent → budget-analyst → founder. Frontmatter `review_cadence: monthly` sets the expectation; the `/ship` Phase 5.5 COO gate catches ledger drift; strategy-review-cadence cron is the safety net. If monthly reviews do not materialize (30–60 day observation window post-merge), a follow-up PR either adds an AGENTS.md workflow gate or extends the cron target list.

## References

- `../operations/expenses.md` — source ledger; all dollar figures in this document trace here at their bracketed anchor dates.
- `../product/pricing-strategy.md` — Pricing Gate #4 definition at L152; pivot context at L25 (cost escalation under platform-first delivery).
- `../product/roadmap.md` — Phase 4.10 (Stripe live activation) and Pricing section; this document's partial Gate #4 status is reflected in the roadmap narrative sync in the same PR.
- `../engineering/architecture/decisions/ADR-004-byok-encryption-model.md` — BYOK architectural record; encryption dimension. Cost dimension is §2 of this document.
- `./memos/2026-04-19-conversation-slot-economics-cfo-reconsult.md` — tiered pricing decision record ($0 / $49 / $149 / $499); referenced, not absorbed (memo is a dated decision record with point-in-time framing).
