---
title: "CFO Financial Approval Artifact — Epic #14081 Web-1 Replacement Rehearsal Cap & Ledger Reconciliation"
date: 2026-12-27
owner: cfo
status: approved-with-conditions
refs: [14081, 6964, 6460, 7184, 7437, 13198]
depends_on:
  - knowledge-base/operations/expenses.md
  - knowledge-base/finance/cost-model.md
---

# CFO Financial Approval Artifact — Epic #14081 Rehearsal Cap & Ledger Reconciliation

> **Scope & Spend Posture (`Ref #14081`):** Informational financial reconciliation and pre-production approval artifact ONLY. Merging this document authorizes **$0.00** in immediate spend and **ZERO** live cloud or production mutations. Any future disposable cloud rehearsal create or live server replacement remains strictly **HOLD** pending separate verbatim per-command operator authorization (`hr-menu-option-ack-not-prod-write-auth`) and same-day evidence.

---

## 1. Purpose & Preconditions Addressed (F-01 through F-07)

The operator's 2026-12-22 governance ruling on Epic `#14081` / PR `#14414` approved a **€10.00 not-to-exceed (NTE) rehearsal spend cap** (maximum **72-hour wall-clock** including tax, snapshots, egress, and cleanup) **strictly conditioned on reconciling the stale expense ledger and derived cost model first**. This artifact satisfies CFO preconditions F-01 through F-07:

- **F-01 / F-02 (Standardized catalog quotes & disclaimers):** Live `2026-12-27` Hetzner `hel1` net catalog quotes from `/v1/pricing` and `/v1/server_types` with explicit caveat that the Hetzner API returns identical `net` and `gross` fields (not a VAT-adjusted invoice quote).
- **F-03 (Encoded financial preconditions before any rehearsal create):** Rehearsal spend schedule, worst-case VAT-inclusive ceiling, cleanup budget/deadline/owner/evidence, and explicit HOLD gates encoded below.
- **F-04 / F-05 (Full fleet & renewal reconciliation):** `knowledge-base/operations/expenses.md` and `knowledge-base/finance/cost-model.md` reconciled against live `2026-12-27` Hetzner `/v1/servers`, `/v1/volumes`, `/v1/primary_ips`, `/v1/images?type=snapshot`, and `/v1/pricing`.
- **F-06 / F-07 (Server selection & cap discipline):** Replacement server size remains **UNDECIDED** until right before any live replacement (`cpx22` is NOT an approved server selection; 2 web hosts, zero 3rd Load Balancer endpoint).

---

## 2. Reconciled Baseline Monthly Burn (Retiring Stale Figures)

The prior derived figures (`$380.74` Fixed COGS, `>=$939.85` R&D, `>=$1,320.59` all-in floor, and `$1,512.60` raw ledger active sum) are **retired**. Reconciled against `knowledge-base/operations/expenses.md@2026-12-27` and `knowledge-base/finance/cost-model.md@2026-12-27`:

| Burn Component | Prior Stale Figure | Reconciled 2026-12-27 | Delta | Notes |
|---|---:|---:|---:|---|
| Fixed Platform Infrastructure COGS | `$380.74/mo` | **`$414.59/mo`** | `+$33.85/mo` | Flipped live `web-2` (`+$19.59`) and `git-data` (`+$18.97`) from `approved-not-billing`/omitted to `active`; added amortized `rundevoo.run` (`+$1.77`); reconciled `cpx22` live catalog `EUR 19.49 -> EUR 16.49` (`-$6.48` on `registry` + `inngest`); `+$19.59 + $18.97 + $1.77 - $6.48 = +$33.85` exact (retiring the deleted plaintext web-1 volume `-$1.24` reduces the raw `expenses.md` active sum below, since prior `cost-model.md` already excluded it) |
| R&D / Dev Tooling (conservative floor) | `>=$939.85/mo` | **`>=$1,039.71/mo`** | `+$99.86/mo` | Aligned `xAI API` row with `expenses.md` `$100.00` soft ceiling (was stale `$0.14` in `cost-model.md`); conservatively retained `grok-dogfood` (`$9.71`, absent from `prd_terraform` `/v1/servers` on 2026-12-27, pending invoice confirmation). Lower bound excluding unconfirmed `grok-dogfood` & xAI cap above `$0.14` measured draw: `>=$930.14/mo` |
| **All-in Fixed Infrastructure & R&D Floor** | `>=$1,320.59/mo` | **`>=$1,454.30/mo`** | `+$133.71/mo` | Lower bound: `>=$1,344.73/mo` |
| Raw `expenses.md` `active` table sum | `$1,512.60` | **`$1,542.90`** | `+$30.30` | Exact bridge: `$1,542.90 − $83.60` annual domain amortization (`soleur.ai` + `rundevoo.run`) `− $5.00` cancelled legacy Cloudflare LB (`#13198`, kept `active` pending invoice read) `= $1,454.30` |

### Fleet & Invoice Reconciliation Items Tracked Open (No Fabricated Invoice Reads)

| Item | 2026-12-27 Live API / Repo Status | Open Invoice / Owner Action |
|---|---|---|
| Plaintext web-1 volume (`hcloud_volume.workspaces["web-1"]`) | Confirmed **ABSENT** in `/v1/volumes`; destruction record `status: complete` (`2026-10-08`) | Flipped `retired` in `expenses.md` |
| `web-2` (`cpx22`, 20 GB volume, IPv4) & `git-data` (`cpx22`, 10 GB LUKS volume, managed IPv4) | Confirmed **RUNNING / ATTACHED** in `/v1/servers`, `/v1/volumes`, `/v1/primary_ips` | Flipped `active` in `expenses.md` at live `EUR 16.49/mo net` (`$17.81` @ 1.08 FX); verify actual invoice VAT (`#7437`, `verify_by=2027-02-01`) |
| `grok-dogfood` (`cx33` + IPv4, `$9.71/mo`) | **ABSENT** from `prd_terraform` `/v1/servers` on `2026-12-27` | Conservatively retained `active` until confirmed absent on Hetzner invoice email (`#6460`) |
| Legacy Cloudflare Load Balancing (`$5.00/mo`, period ended `2026-12-21`) | Cancelled `cancel_at_period_end=true` on `2026-11-30`; excluded from forward burn | Stays `active` in `expenses.md` until owner signed-in invoice read confirms `$0.00` after `2026-11-21` (`#13198`) |
| Period-end SaaS renewals (`Better Stack` `2026-12-14`, `Sentry` `2026-12-16`, `Soleur CF LB` `2026-12-18`, `Keyward Workers Paid` `2027-01-09`) | No billing API available in repo | Verify next invoice emails (`#12827` Better Stack 2→1 license cut pending; `Keyward Workers Paid` renewal watched as outage risk) |
| Overdue `verify_by` markers (`#7184`) | 32 expired markers prior to this PR; reconciled Hetzner rows refreshed to `2027-02-01` (17 remaining, `anomalies=0`) | Remaining unrefreshed invoice-only markers (9 unchanged Hetzner rows and 8 non-Hetzner rows) stay tracked in `#7184` until invoice read |

---

## 3. Live Hetzner `hel1` Catalog Quotes & Server-Size Options (2026-12-27)

Read live via read-only Hetzner API (`/v1/pricing` and `/v1/server_types`, `2026-12-27`). **Server selection for live web-1 replacement remains UNDECIDED until immediately before replacement** (`cpx22` is NOT approved; 2 web hosts total; no 3rd LB endpoint).

| Server Type | vCPU / RAM / Disk | `hel1` Availability (2026-12-27) | `hel1` Net Monthly (EUR) | `hel1` Net Hourly (EUR) | Est. USD/mo (@1.08 FX, excl. VAT) | Replacement Posture |
|---|---|---|---:|---:|---:|---|
| `cx33` (current `web-1`) | 4 shared / 8 GB / 80 GB | **Unavailable** (0/3 EU DCs) | `EUR 8.49` | `EUR 0.0136` | `$9.17` | Cannot be created while out of stock |
| `cx43` | 8 shared / 16 GB / 160 GB | **Unavailable** (0/3 EU DCs) | `EUR 15.99` | `EUR 0.0256` | `$17.27` | Cannot be created while out of stock |
| `cpx22` | 2 shared AMD / 4 GB / 80 GB | **Available** (3/3 EU DCs) | `EUR 16.49` | `EUR 0.0264` | `$17.81` | **Not approved** — halves RAM (8 GB -> 4 GB) vs `web-1` |
| `cpx32` | 4 shared AMD / 8 GB / 160 GB | **Available** (3/3 EU DCs) | `EUR 29.99` | `EUR 0.0481` | `$32.39` | **Not approved** — matches 4 vCPU / 8 GB (`+$23.22/mo` vs `cx33`) |

> **Pricing Caveats:** (1) `available: true` is a point-in-time indicator, never a capacity reservation. (2) Hetzner API returns identical `net` and `gross` for this account; VAT sensitivity is modeled below at `+20%` upper bound pending invoice confirmation. (3) Live auxiliary rates (`hel1` net): block volume `EUR 0.0572/GB/mo`, snapshot/image `EUR 0.0143/GB/mo`, Primary IPv4 `EUR 0.50/mo`.

---

## 4. €10.00 NTE / 72-Hour Disposable Rehearsal Spend Schedule

Under the 2026-12-22 operator governance ruling and CTO follow-up Item 2:

- **Research boundary:** Any disposable cloud rehearsal is **supplemental provider research ONLY** — different-ID disposable evidence is **nonreusable for AC2**, and **NO disposable host may ever attach to or mutate `hcloud_volume.workspaces_luks`**.
- **Authorization boundary:** Separate verbatim pre-create operator approval (`hr-menu-option-ack-not-prod-write-auth`) is mandatory before creating any disposable cloud resource.
- **Hard financial & wall-clock caps:** **EUR 10.00 NTE** total (including tax/VAT, snapshots, egress, and cleanup) and **72 hours maximum wall-clock** from resource creation to verified destruction.

### Worst-Case 72-Hour Cost Schedule (Single Disposable `cpx32` + 20 GB Synthetic Volume + IPv4 + Snapshot)

| Line Item | Basis (`2026-12-27` Live Net Rate) | 72h Net Cost (EUR) | Max Full-Month Cap (EUR) | 72h Incl. 20% VAT Ceiling (EUR) |
|---|---|---:|---:|---:|
| Disposable server (`cpx32`, worst-case tier; `cpx22` is `EUR 1.90` net) | `72h × EUR 0.0481/hr` | `EUR 3.46` | `EUR 29.99` | `EUR 4.16` |
| Disposable synthetic 20 GB block volume (pro-rated `72/730` of `EUR 1.144/mo`) | `20 GB × EUR 0.0572/GB/mo` | `EUR 0.11` | `EUR 1.14` | `EUR 0.14` |
| Disposable Primary IPv4 (pro-rated `72/730` of `EUR 0.50/mo`) | `EUR 0.50/mo` | `EUR 0.05` | `EUR 0.50` | `EUR 0.06` |
| Optional 20 GB synthetic snapshot (pro-rated `72/730` of `EUR 0.286/mo`) | `20 GB × EUR 0.0143/GB/mo` | `EUR 0.03` | `EUR 0.29` | `EUR 0.03` |
| Egress traffic (EU `hel1` includes 20 TB/mo free) | Within included 20 TB allowance | `EUR 0.00` | `EUR 0.00` | `EUR 0.00` |
| **Total 72h Worst-Case Rehearsal Draw** | **All components combined** | **`EUR 3.65`** | — | **`EUR 4.39`** |
| **Unallocated Buffer Under EUR 10.00 NTE Cap** | `EUR 10.00 − EUR 4.39` | — | — | **`EUR 5.61` headroom** |

### Cleanup Budget, Deadline, Owner, and Teardown Evidence

- **Cleanup budget:** `EUR 0.00` incremental cost (automated teardown via disposable-root destroy within the 72-hour wall-clock cap; contingency buffer `EUR 5.61` covers any brief retry/re-create strictly within the `EUR 10.00` NTE ceiling).
- **Hard teardown deadline:** `<= 72 hours` from initial resource creation timestamp (target teardown within 4 hours of completing the probe).
- **Accountable owner:** Founder (**Jean**), per the 2026-12-22 sole-accountable-owner ruling.
- **Required teardown evidence:**
  1. Automated destroy run log showing `0` remaining rehearsal resources;
  2. Post-destroy read-only Hetzner API readback (`/v1/servers`, `/v1/volumes`, `/v1/primary_ips`, `/v1/images?type=snapshot`) confirming zero surviving rehearsal servers, volumes, IPs, or snapshots;
  3. Follow-up verification on the next Hetzner invoice confirming total rehearsal charge `<= EUR 10.00` incl. tax, booked in `expenses.md` `## One-Time` as `retired` once invoiced.

---

## 5. CFO Sign-Off Record

- **CFO Review Status:** **`APPROVED WITH CONDITIONS`** (`soleur:finance:cfo`, `2026-12-27`, `$0.00` variance across independent line-by-line recomputation of `expenses.md`, `cost-model.md`, reconciliation bridge, and 72h worst-case rehearsal schedule; F-01 through F-07 satisfied).
- **CLO Internal Compliance Review:** **`PASS`** (`soleur:legal:clo`, `2026-12-27`, non-mutating 4-file documentation PR only; public-repo hygiene `LC-02` and standing pre-dispatch gates `G1`–`G7` preserved).
- **Binding Standing Conditions & Operator Financial Authorization:** Rehearsal cap (`EUR 10.00` NTE / `72h`) was conditionally approved on `2026-12-22` pending this reconciliation; **merging this document releases `$0.00` in spend**, and **zero live Hetzner rehearsal create or production server replacement may execute without separate verbatim pre-create operator authorization (`hr-menu-option-ack-not-prod-write-auth`)**. Keep invoice trackers `#7437`, `#6460`, `#13198`, `#12827`, `#7184`, and `#7995` open until actual invoice reads land.
