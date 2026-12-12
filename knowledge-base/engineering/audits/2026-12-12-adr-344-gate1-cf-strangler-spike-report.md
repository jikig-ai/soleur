---
title: "ADR-344 Gate 1 Cloudflare Strangler Feasibility Spike Report"
date: 2026-12-12
issue: 14038
related: [13980, 14038]
adr: ADR-344
verdict: CONDITIONAL PASS
brand_survival_threshold: single-user incident
---

# ADR-344 Gate 1 Cloudflare Strangler Feasibility Spike Report

> **Tracking scope (`Ref #14038` — NOT `Closes #14038`):** This report delivers **Gate 1** of `#14038` (`ADR-344 §2.3 & §4`). `ADR-344` remains **`status: proposed`** until Gate 2's executable conformance suite, provisional DR verification, and live Cloudflare staging smoke complete. `#14038` stays open for Gates 2 and 3.

## Executive Verdict: `CONDITIONAL PASS` (No Restate Pivot Triggered)

All five Gate 1 technical, economic, and legal feasibility gates (`G1–G5`) **passed offline contract verification** (`47/47` tests, `1,703` assertions in `~120ms`, strict zero-dep `workerd` `tsc --noEmit` exit `0`, zero network calls, zero lockfile churn, zero edits to `apps/web-platform/infra/tunnel.tf` or `docs/legal/*`).

Per `ADR-166` and CTO Ruling T5, the Gate 1 verdict is capped honestly at **`CONDITIONAL PASS`** — NOT unconditional `PASS` — because live Cloudflare edge execution (`workerd` Workflows timeout serialization, live CF Access + Bot Fight Mode behavior, and real `jurisdiction: "eu"` provisioning) is **unverified locally** pending two operator-authorized Gate 2 entry steps:

1. **Operator (`money`, T1a):** Authorize enabling Cloudflare Workers Paid (`$5.00/mo`) on the main `Soleur` Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`) — strictly never reusing isolated `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`, `ADR-341` Guard 3).
2. **Operator (`production-mutating`, T1b):** Authorize provisioning the staging Cloudflare Factory Terraform v5 (`~> 5.30`) root (`dispatch-staging.soleur.ai`, EU R2/Queues/DO/Workflows) and running `apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live`.

Zero hard `FAIL -> PIVOT TO RESTATE` trigger fired (`G4a` marginal COGS `<= 2.0%` passed with `6.3x` headroom on the `$48/mo` Pro floor; zero unmitigable fencing bypass; CLO returned `CONDITIONAL PASS`, not `BLOCK`). The **3-node Hetzner EU Restate** fallback (`~$32.85/mo` fixed floor, `6.6x` Workers Paid) remains cleanly swappable behind the pure domain ports in `apps/factory-orchestrator/worker/src/contracts.ts` if Gate 2 live staging uncovers a blocking `workerd` defect.

## Five-Gate Feasibility Scorecard (`G1–G5`)

| Gate | Scope (`Ref #14038`) | Contract Verification | Live Runtime Status | Verdict |
|---|---|---|---|---|
| **G1** | Async Tunnel dispatch (`HTTP 202`), Cloudflare Workflows `waitForEvent`/`sendEvent` bijective codec, early-callback race, step memoization, narrowed timeout catch -> `status: "timed_out"` | `workflow-tunnel.test.ts` + Guards `G3-M1..G3-M4`, `G4-M1..G4-M5` (`PASS`) | Unverified locally (`live-staging-smoke.ts --live` armed for Gate 2) | **CONDITIONAL PASS** |
| **G2** | `MainGuardDO` (`jurisdiction: "eu"`) internal HMAC auth, atomic monotonic `fencingToken` + `guardEpoch`, `alarmCalls === 0` hibernation, Tier 1 `main-guard-admission` last-check latch + active Andon dequeue + `LOCKED`-window reconciliation, Tier 2 fail-closed `/rules/branches` preflight | `main-guard-merge.test.ts` + Guard `G2-M1..G2-M7` + concurrent `holdTransactions(2)` race (`PASS`) | Local contract verified; GitHub live ruleset `14145388` inspected (`merge_queue` active, `max_entries_to_build=1`, `max_entries_to_merge=3`) | **CONDITIONAL PASS** |
| **G3** | Cloudflare Queues (EU) + R2 (EU) async `compound_event`/`forensics_batch`, retention-class-first 30d/90d lifecycle TTL, linear-time pre-LLM redaction, `$0` novelty gate, paginated trailing-`/` Art. 17 purge, erased-tenant tombstones | `compounding-r2.test.ts` + Guard `G1-M1..G1-M5` (`PASS`) | Unverified locally (Terraform v5 EU blueprint documented in `apps/factory-orchestrator/README.md`) | **CONDITIONAL PASS** |
| **G4** | Worst-case 3-retry metered COGS (`100` storm runs/tenant/mo, 2026/2027 published CF rates, DO SQLite `5 GB` + `rowsRead`/`rowsWritten`, R2 `90d` `3x` steady-state, `$0` `waiting_approval`, DO hibernation & Queue `>64 KB`/`>128 KB` traps) | `metered-cogs.test.ts` (`PASS`; `G4a = 0.32% <= 2.0%` on `$48` Pro net; `0.03%` on `$500` Segment B) | Deterministic financial model verified against published 2026/2027 Cloudflare pricing | **PASS** |
| **G5** | Full-path CLO / GDPR & DPA check (`soleur:gdpr-gate`), Article 30 `PA-41` (`NOT LIVE`), `compliance-posture.md` multi-account/Chapter V caveats, `docs/legal/*` untouched | CLO Ruling L1 (`CONDITIONAL PASS`), `lint-legal-registers.sh` + `lint-encryption-posture.py` (`PASS`), `soleur:gdpr-gate` clean | Pre-Gate-3 active-account DPA check (`cloudflare.md` snapshot), DPIA-1, and counsel items `EC-1..EC-5` armed | **CONDITIONAL PASS** |

## Gate 2 Residual Analysis — GitHub Merge Queue `LOCKED` Window (CTO Ruling T3)

Live inspection of `jikig-ai/soleur` ruleset `14145388` confirmed GitHub enforces `merge_queue` (`grouping_strategy: ALLGREEN`, `max_entries_to_build: 1`, `max_entries_to_merge: 3`, `merge_method: SQUASH`) and rejects direct `mergePullRequest` calls on `merge_queue`-enforced branches. Because GitHub has no atomic compare-and-swap on Soleur's `fencingToken` once `main-guard-admission` posts `conclusion: "success"`, a narrow residual **`LOCKED`-window race** exists if `MainGuardDO` trips during the few seconds GitHub finalizes the squash merge.

Gate 1 bounds this race via a **two-tier risk-based merge policy** verified in `apps/factory-orchestrator/worker/src/merge-service.ts`:

1. **Tier 1 (Standard repos & normal changes):**
   - **Advisory-safe last-check latch:** `main-guard-admission` remains `in_progress` until all declared `requiredSiblingContexts` succeed (ignoring failing non-required advisory checks), then re-verifies `MainGuardDO` live immediately before posting `conclusion: "success"` bound to `${mergeGroupSha}:${baseSha}:${headSha}:${policyVersion}:${guardEpoch}:${fencingToken}`.
   - **Active Andon sweep:** `handleAndonTrip()` fails `main-guard-admission` and calls `dequeuePullRequest` on **every** queued non-repair PR while preserving the single signed active `repair_lane` PR.
   - **`LOCKED`-window reconciliation:** When `dequeuePullRequest` returns HTTP 422 (`"Pull request is not currently in a merge queue"`), `MergeService` re-queries authoritative PR state and classifies deterministically into `merged_in_locked_window_remediate` (triggers post-merge remediation/revert classification), `already_ejected_rebase_needed`, or `already_ejected_open`.
2. **Tier 2 (High-risk / `forward_fix_only` changes):**
   - Direct merge (`mergePullRequest` with `expectedHeadOid === reviewPassedSha`) is allowed **only** after a fail-closed `/rules/branches/{branch}` preflight proves `merge_queue` is not active.
   - On `merge_queue`-enforced branches, Tier 2 falls back to `serialized_merge_queue`, which refuses unless `maxEntriesToBuild === 1 && maxEntriesToMerge === 1` AND an unexpired, unrevoked, SHA-bound `ADR-309` `deployment` approval exists.
   - Automatic `git revert` is refused fail-closed unless `rollbackClass === "safe_auto_revert"`.

## Gate 4 Worst-Case 3-Retry Metered COGS Tables (2026/2027 Published Rates)

Profile (`WORST_CASE_3_RETRY_RUN_PROFILE`, `100` 3-retry storm runs/tenant/mo, `platform_compounding` included in base subscription, `168h` `waiting_approval` pause = **`$0.00`** CPU/sandbox delta):

- **Workflows:** `100` steps, `25` worker reqs, `150` CPU-ms, `0.0005` GB-mo state per run (`$0.0911/tenant/mo` unsubsidized)
- **Durable Objects (SQLite, hibernating, 1-row `repo_guard_state`):** `100` reqs, `500` rowsRead, `200` rowsWritten, `0.064` GB-s, `0.00001` GB-mo SQLite per run (`$0.0218/tenant/mo` unsubsidized)
- **Queues (EU, pointer-only `4 KB` envelope, 3 retries -> 6 ops/msg):** `6` msgs/run = `36` ops/run (`$0.0014/tenant/mo` unsubsidized)
- **R2 (EU, `$0.0185/GB-mo`, 30d `8 MB` 1x + 90d `2.1 MB` `3x` steady-state = `1.43 GB-mo`/100 runs, `$0` deletes/egress):** `22` Class A + `44` Class B ops/run (`$0.0379/tenant/mo` unsubsidized)
- **Total G4a Unsubsidized Marginal Substrate COGS:** **`$0.1523 / tenant / month`**

### G4a — Unsubsidized Marginal Substrate COGS (`<= 2.0%` Hard Ceiling at All `N >= 1`)

| Plan Tier | Monthly Net Revenue / Tenant | Unsubsidized Marginal Substrate COGS | Marginal COGS % | Gate G4a (`<= 2.0%`) |
|---|---|---|---|---|
| Pro (Stripe-net floor) | `$48.00` | `$0.1523` | `0.32%` | **PASS** |
| Startup | `$149.00` | `$0.1523` | `0.10%` | **PASS** |
| Scale | `$499.00` | `$0.1523` | `0.03%` | **PASS** |
| Segment B target | `$500.00` | `$0.1523` | `0.03%` | **PASS** |

### G4b — Actual Billed Amortized Fleet COGS (`$5.00/mo` Workers Paid Base + Account Overages)

| Active Tenants (`N`) | Actual CF Invoice / Mo | Pro (`$48` net) Amortized COGS % | Segment B (`$500`) Amortized COGS % | 3-Node Hetzner EU Restate Floor (`$32.85/mo`) |
|---|---|---|---|---|
| `1` | `$5.00` | `10.42%` | `1.00%` (break-even at `N=1`) | `$32.85` (`6.57%` Seg B / `68.44%` Pro) |
| `5` | `$5.00` | `2.08%` | `0.20%` | `$6.57/tenant` |
| `6` | `$5.00` | `1.74%` (**Pro break-even `N=6`**) | `0.17%` | `$5.48/tenant` |
| `10` | `$5.08` | `1.06%` | `0.10%` | `$3.29/tenant` |
| `20` | `$5.34` | `0.56%` | `0.05%` | `$1.64/tenant` |
| `50` | `$6.44` | `0.27%` | `0.03%` | `$0.66/tenant` |

### Billing Traps Verified in Automated Tests

- **DO Hibernation Trap:** A single pinned non-hibernating 128 MB DO consumes `331,776 GB-s/mo` (`> 10,000 GB-s/DO/mo` breach threshold). `MainGuardDO` uses lazy on-read TTL freshness (`alarmCalls === 0`), zero intervals/WebSockets, and unchanged-heartbeat no-op suppression (`0` SQLite writes within 75% TTL), keeping consumption `< 10 GB-s/DO/mo`.
- **Queue Chunk Trap:** Envelopes `> 64 KB` multiply Queue ops (`chunks * (3 + retries)`); messages `> 128,000` bytes are rejected by Cloudflare Queues. `assertMinimalOrchestratorPayload()` enforces a hard `<= 64 KB` pointer-only envelope cap across all orchestrator surfaces (`Guard 1`).

## Gate 5 CLO / GDPR & DPA Verification Summary

- **CLO Ruling L1 (`2026-12-12`):** **`CONDITIONAL PASS`** for Gate 1 offline synthetic feasibility only (zero live personal data, zero cloud resources provisioned, zero `compliance/critical` issue triggered).
- **Article 30 Register (`knowledge-base/legal/article-30-register.md`):** Appended declared-ahead-of-processing **`PA-41` (`NOT LIVE — Gate 1 spike only`)**, updated `Cloudflare Inc` Vendor Mapping, and recorded **Register Maintenance item 19 (`EC-1..EC-5`)**.
- **Compliance Posture (`knowledge-base/legal/compliance-posture.md`):** Prepended merge-conditioned audit record, preserved `Cloudflare Inc` columns 1–4 verbatim (`AUTO | 2026-03-19 | DPF + SCCs + CBPR`) while appending multi-account verification and US-importer Chapter V caveats in columns 5–6, and added one `OPEN` Active Compliance Items row for `Ref #14038`.
- **Public legal notices (`docs/legal/*` and Eleventy mirrors):** Intentionally **untouched** in Gate 1 (zero live data flows); lockstep publication (`EC-5`) is gated before Gate 3 production execution.

## Gate 1 Honest Evidence Boundary & Gate 2 Entry Preconditions

| Verification Surface | Verified in Gate 1? | Evidence / Blocker |
|---|---|---|
| Domain contracts, bijective codec, HMAC-SHA256, Tunnel non-202 taxonomy, `MainGuardDO` concurrency/hibernation, `MergeService` latch/dequeue/`LOCKED`, R2 30d/90d prefixes + Art. 17 pagination/tombstones, COGS calculator | **Yes (local contract)** | `bun test apps/factory-orchestrator/worker/` (`47/47`, `1,703` assertions), strict `tsc --noEmit` (`0` errors), `/usr/bin/node scripts/probe-health.ts` (`"status":"ok"`) |
| Live Cloudflare `workerd` Workflows `waitForEvent` timeout serialization, live EU DO/Queues/R2 provisioning, live CF Access + Bot Fight Mode over `dispatch-staging.soleur.ai` | **No (deferred to Gate 2 entry)** | Requires operator authorization `T1a` (`$5/mo` Workers Paid on `Soleur` account `66d4f93f`) and `T1b` (staging Terraform v5 apply + `live-staging-smoke.ts --live`) |
| Active-account Cloudflare DPA & Service-Specific Terms check (`cloudflare.md` snapshot), DPIA-1, external counsel `EC-1..EC-5`, lockstep `docs/legal/*` | **No (pre-Gate-3 gate)** | Requires operator authorization `L1a` before Gate 3 production customer execution |
| Gate 2 production hardening follow-ups (empirical G4 run-profile telemetry calibration, GitHub App HTTP client implementing `GitHubMergeQueuePort`, external `reconcile-by-opKey` probe on 504/524, durable cross-isolate nonce/callback-dedup inbox) | **No (Gate 2 implementation scope)** | Tracked under `Ref #14038` Gate 2 deliverable |
