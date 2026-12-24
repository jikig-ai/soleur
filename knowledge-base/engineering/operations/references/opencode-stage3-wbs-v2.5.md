---
title: "Stage-3 WBS v2.5 Recalibration — OpenRouter Hosted OpenCode"
date: 2026-12-23
issue: 14404
related_issues: [13980, 14416, 14417, 14514, 9773]
status: active
baseline_authority: knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/wbs-estimate.md
---

# Stage-3 WBS v2.5 Recalibration — OpenRouter Hosted OpenCode

**Authority & Governance:** This document recalibrates Stage-3 PR D (`W27`–`W40`) from authoritative WBS v2.4 (`knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/wbs-estimate.md`, 2026-12-22) and completed `§PR B` + `§PR C` actuals (`knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/evidence/actuals.md`, noting that `actuals.md` §PR C contains baseline-column transcription discrepancies vs authoritative v2.4 — e.g. `W07`/`W08`/`W44`/`W10`/`W12`/`W22` — so v2.4 is the sole baseline authority here). Reviewed and approved with conditions by CFO (`2026-12-23`) and CTO (`2026-12-23`).

*Informational & planning basis only; this document authorizes `$0.00` incremental spend, no credentials, no flag flips, no monitor arming, and no vendor tier upgrades.*

---

## Mandatory Accounting & Estimation Rules (Preserved Verbatim from WBS v2.4)

1. **Zero-summing rule:** Never publish or sum phase or full-program headline totals, never invent `likely` midpoints, never include `PERF-09` per-unit contingencies (`W02 +1d`, `W03 +2d`, `W14 +2d`), and never sum `UNESTIMATED` (`W29`, `W45`) or `bounded-low-confidence` (`W02`, `W05`, `W22`) rows.
2. **Exact 45-package conservation:** Packages `W01`–`W45` remain conserved across `§PR A`/`§PR B`/`§PR C`/`§Stage-2.5a`/`§PR D`/`§Ongoing operations`/`§Future Phase 2`. Non-engineering decision/approval tracks `D1`–`D10` remain strictly separate from `W*` packages.
3. **Conservative same-shape recalibration:** Tightening is capped at `<= 25%` and applied **only** to packages whose primitive work shape recurred directly in `§PR B` + `§PR C` (`W30`, `W32`, `W33`, `W34`). Never extrapolate agent elapsed minutes (`min/480`) linearly into human-day engineering ranges, and never tighten unexercised live-provider, customer-UI/WCAG, live-canary, offboarding, unit-economics, or support-readiness packages.
4. **Hard `UNESTIMATED` locks:**
   - **`W29`:** Strictly **`UNESTIMATED`** (`PERF-06`) until `W27` completes the empirical `123+N` host and native CLI egress census and confirms zero new HCL resources.
   - **`W45` (`W45-NNNN`):** Strictly **`UNESTIMATED`** (`ARCH-09`; `0` Stage-2.5a or PR D share, artifacts, or hours).
5. **Standalone exclusions & triggered prerequisites:**
   - **`OD-08` (`#14514`, `OPEN`):** Standalone legal/engineering track explicitly excluded from `W32`; carries its own quantity-based estimate and hard-blocks PR D customer-BYOK enablement.
   - **`D7` (`#9773`, `OPEN`):** Upgraded from conditional to **TRIGGERED HARD PREREQUISITE** by the 2026-12-23 founder `G7` decision requiring repo-local Bash execution for Segment B partners in Phase 1 (governance trigger — note that the archived exact-image `docker exec` probe in `evidence/shared-sandbox-equivalent.md` remains `PENDING`, not failed; this elevation reflects the explicit `G7` scope ruling). Strictly **`UNESTIMATED; weeks-scale`**; requires its own bottom-up WBS and CTO/CFO review and is never absorbed into `W27`–`W40`.
   - **`W18` continuing operations:** Booked strictly in `§Ongoing operations` (`W18/PR D/<YYYY-MM>`), never absorbed into `W27`–`W40`.

---

## Stage-3 PR D Recalibrated Packages (`W27`–`W40`)

| Pkg | Work Class | WBS v2.4 Baseline | WBS v2.5 Recalibrated Range | Disposition & Recalibration Rationale |
|---|---|---|---|---|
| **W27** | External dep | `2.5–5.0d` | **HOLD: `2.5–5.0d`** | Live OpenRouter credential/sandbox/TLS/host & native CLI egress qualification; zero PR B/C precedent. Hard-gated on CLO L1–L3 & triggered `D7` (`#9773`). |
| **W28** | Net-new | `3.0–5.5d` | **HOLD: `3.0–5.5d`** | Net-new 9-dimension fixed-model live task basket + `attempts>1` injection; zero PR B/C precedent. Requires separate test-spend authorization before execution. |
| **W29** | Reuse w/ adaptation | `UNESTIMATED` | **HOLD: `UNESTIMATED`** | Strictly locked (`PERF-06`): `123+N` allowlist/firewall/boot-proof stays unestimated until `W27` completes empirical census. |
| **W30** | Reuse w/ adaptation | `2.5–4.5d` | **Tightened: `2.0–3.5d`** | Conservative `~20%` same-shape tightening from PR B/C TypeScript backend route/registry/verdict suites (`W01`/`W03`/`W16`/`W26`). Floor `2.0–3.5d` preserves integration of empirical `W27`/`W28` outputs across 8 suites (0 composition-root edits). |
| **W31** | Reuse w/ adaptation | `4.0–7.5d` | **HOLD: `4.0–7.5d`** | 9 customer UI surfaces (12-frame `OD-04` progressive disclosure, R1–R6, WCAG 2.2 AA); zero customer UI exercised in PR B/C; re-baseline if `D1` adds flows. |
| **W32** | Reuse w/ adaptation | `2.0–4.0d` | **Tightened: `1.75–3.25d`** | Capped `<= 20%` tightening for mechanical `docs/legal/*` + 6 Eleventy mirrors + `legal-doc-shas.ts` re-pin proved in PR C & Stage-2.5a, retaining `3.25d` ceiling for post-`2027-01-10` CLO `D4` wording & 1–2 CLO review cycles. Explicitly excludes standalone `OD-08` (`#14514`). |
| **W33** | Reuse w/ adaptation | `1.0–2.0d` | **Tightened: `0.75–1.5d`** | Conservative `-25%` same-shape tightening anchored to PR B `W05` & PR C `W24` ADR/C4/NFR parity actuals; floor `0.75–1.5d` preserves review-round overhead. |
| **W34** | Reuse w/ adaptation | `1.5–3.0d` | **Tightened: `1.25–2.5d`** | Conservative `-17%` same-shape tightening anchored to PR B `W06` & PR C `W25` cross-package regression/build/shard delta actuals; floor `1.25–2.5d` accounts for new PR D UI/provider surfaces. |
| **W35** | Reuse w/ adaptation | `2.0–4.0d` | **HOLD: `2.0–4.0d`** | Live canary, rollback matrix, separate-actor alert injection, real-vs-synthetic customer-journey verification; never exercised in PR B/C. |
| **W36** | Net-new | `1.5–3.0d` | **Split — Stage-3 live residual: `0.5–1.0d`** *(v2.4 `1.5–3.0d` preserved)* | Stage-2.5a delivers dark `scripts/followthroughs/openrouter-dpa-transition-14416.sh`, mutation suite, and sweeper dry-run + post-merge `#14416` enrollment (`earliest=2027-01-03T00:00:00Z`). Stage-3 retains `0.5–1.0d` for live post-`2027-01-03`/`2027-01-10` sweeper verification, output-tail inspection, and `D4` CLO handoff (cannot be `0d`). |
| **W37** | Reuse w/ adaptation | `2.0–3.5d` | **Split — Stage-3 live residual: `0.5–1.25d`** *(v2.4 `2.0–3.5d` preserved)* | Stage-2.5a delivers generalized `cwv-field-rum-9178.sh` profiles, `T47b` exit-3 auth unification, `openrouter-cwv-field-rum-14417.sh` wrapper, and full test/pin suites (`#14417` stays unenrolled). Stage-3 retains `0.5–1.25d` for post-`W31` live deploy enrollment (`earliest=<deploy>+1d`), real `SENTRY_ACTIONS_RO_TOKEN` 5-vital + scrub-proof sampling, and `D3` verdict handoff (cannot be `0d`). |
| **W38** | Reuse w/ adaptation | `3.0–5.0d` | **HOLD: `3.0–5.0d`** | End-to-end offboarding completion state machine (`OD-05`/`OD-12`, 300s propagation, retention/backup independent read-back); not exercised end-to-end in PR B/C. |
| **W39** | Reuse w/ adaptation | `1.5–3.0d` | **HOLD: `1.5–3.0d`** | Exception unit economics (`OD-06` `<40%` cost-to-serve / `>=60%` net margin at 100% redemption, `OD-10` two-tier cohort ceiling, shadow labor, `W10`/`W18` measured inputs, Segment B underwriting warning); full CFO rigor required, zero tightening. |
| **W40** | Reuse w/ adaptation | `1.0–2.0d` | **HOLD: `1.0–2.0d`** | Non-code Segment B support readiness (owner, 4 templates, clock/timezone, escalation dry run); zero PR B/C precedent. |

*No headline total is published across `W27`–`W40` (zero-summing rule).*

---

## Ongoing Operations & Live `expenses.md` Headroom (`W18` / `W39`)

Refreshed from live `knowledge-base/operations/expenses.md` (`2026-12-22`, PR `#14530`):

- **`W18/PR D/<YYYY-MM>` continuing ops:** `0.25–0.50` ops-eng days per 30-day window; `$0.00/mo` born-paused; `$1.56–$3.00/mo` armed ceiling (hard-gated on separate CFO + `OD-09` approval).
- **Better Stack heartbeats:** **`18 active of 23`** (moving to **`19/20`** active slots once `factory_runner_stg` arms, leaving **1 active slot** before a `+$20.00/mo` 10-pack cliff — superseding v2.4's stale `18/20` reference).
- **Better Stack uptime monitors:** **`10/10`** (`0` free headroom).
- **Sentry cron monitors:** **`29` declared (`28` billable x `$0.78/mo`, `$75/mo` PAYG cap)**.
- **Better Stack Logs Europe PAYG:** **`4 GB/mo` baseline (`3 GB` included + `1 GB` extra at `$0.60/GB` whole-GB increments)**. A full `512 MiB` (`0.5 GiB`) post-outage Vector outbox drain fits inside `W18`'s 1–2 whole-GB PAYG allowance (`$0.60–$1.20/mo`) without breaching the `$1.56–$3.00/mo` armed envelope.
- **Hetzner volumes & standby capacity:** Active `20 GiB` `workspaces-luks` volume is `$1.24/mo` (`512 MiB` outbox cap = `2.50%`, `$0.00/mo` incremental cost); `web-2` (`$22.83/mo`) remains `approved-not-billing`.

---

## Non-Engineering Tracks (`D1`–`D10`) — Status Delta

- **`D1`–`D3`, `D5`–`D6`, `D8`–`D10`:** Unchanged from WBS v2.4 (remain separate from `W*`).
- **`D4` (Legal / CLO):** Stage-2.5a completes DPA Schedule 4 TOM 7 / TOM 4 / TOM 9 + Article 30 Resilience lockstep + live OD-12 backup-window verification (`2026-12-23-od12-backup-window-verification-14404.md`). Post-`2027-01-10` CLO live public OpenRouter DPA read-back (`#14416`) and standalone `OD-08` (`#14514`) remain hard Stage-3 gates.
- **`D7` (`#9773` per-tenant executor):** **TRIGGERED HARD PREREQUISITE** per 2026-12-23 founder `G7` decision requiring Phase-1 repo-local Bash execution (`UNESTIMATED; weeks-scale`; requires separate bottom-up WBS & CTO/CFO review before PR D customer-BYOK enablement).

---

## Distinct `§Stage-2.5a` Actuals Window (Append-Only; Never Mixed Into `§PR D` or Archived `§PR C`)

| Deliverable | Scope Covered (Dark, `$0.00` Spend) | Status |
|---|---|---|
| `W36` (dark slice) | `scripts/followthroughs/openrouter-dpa-transition-14416.sh` + mutation suite + sweeper dry-run + post-merge `#14416` enrollment (`earliest=2027-01-03T00:00:00Z`) | Complete in PR #14603; live `0.5–1.0d` residual stays in Stage-3 |
| `D4` / TOM 7+9 | DPA Schedule 4 TOM 7 (25 WORM functions / 25 ledgers), TOM 4 precision, TOM 9 + Art. 30 Resilience live-backup alignment, `check-tom4-rls-posture.sh` A17/A21 + mutations | Complete in PR #14603 |
| `W10` / `W17` | `--mode=supabase-ebs` driver wired + live `soleur-dev` EBS benchmark + `opencode-telemetry-outbox.ts` `w17-outbox-v2` (`512 MiB` + explicit drained-segment rotation) | Complete in PR #14603 (results in `opencode-w10-capacity-results.md`) |
| `OD-12` | Live read-only Supabase (7-day daily physical backups, `pitr_enabled=false`) + Hetzner (`backup_window=null`, `0` snapshots/backups) verification record | Complete in PR #14603 (`2026-12-23-od12-backup-window-verification-14404.md`) |
| `D2` (WBS v2.5) | Stage-3 WBS v2.5 recalibration (`W27`–`W40`, `W29`/`W45` locked `UNESTIMATED`, CFO/CTO guardrails, `expenses.md` refresh) | Complete in PR #14603 (this document) |
| `W37` (dark slice) | `cwv-field-rum-9178.sh` profiles + `T47b` exit-3 auth unification + `openrouter-cwv-field-rum-14417.sh` wrapper + tests/dataset pins (`#14417` unenrolled) | Complete in PR #14603; live `0.5–1.25d` residual stays in Stage-3 |

---

## Distinct `§Stage-2.5b` Actuals Window (Append-Only; Never Mixed Into `§PR D`, `§Stage-2.5a`, or Archived `§PR C`)

Preserves 45-package conservation (`W29`/`W45`/`D7` remain `UNESTIMATED`), `$0.00` incremental spend, `#14417` unenrolled, `OPENCODE_PRODUCTION_ROUTES` `UNVERIFIED`, and `TC_VERSION = "2.6.2"` untouched.

| Deliverable | Scope Covered (Dark, `$0.00` Spend) | Status |
|---|---|---|
| `W38` | Migration `212_opencode_offboarding_state.sql` (2 tables, 26 WORM parity, 6 `STABLE` read-back RPCs, 3 mutating/atomic RPCs) + `server/opencode-offboarding.ts` + `account-delete.ts` step `1.1` CLO Art. 17(3)(e) legal-hold pause & step `3.9997` atomic advisory-locked anonymisation + consolidated `GET /api/services/opencode/status` & zero-row-guarded `safe_lifecycle` API routes + 5 census gates & CLO `C1` DSAR metadata lockstep | Complete (dark-at-merge) in PR #14629 |
| `W31` | Server-owned `server/opencode-ui-copy-projection.ts` + dark-gated `/dashboard/settings/services` SSR (`rolloutEnabled \|\| presence.hasAnyRows`) + 7 modular `components/settings/opencode/*` surfaces (18 frames) + `<OpencodeRefusalBanner>` + `"PR D"` API scrub + StrictMode-safe WS provenance lattice (`unavailable > estimated > reported`) & 7-code OpenCode refusals across all 4 chat surfaces | Complete (dark-at-merge) in PR #14629; live enablement waits on Stage-3 PR D (`#9773`, `#14514`, `#14416`) |
| `W39` | Live-recomputed `knowledge-base/finance/opencode-byok-exception-unit-economics.md` (`$50/$100/$150/h` shadow labor, `$100/$250/$500/mo` `OD-10` bands, `<40%` cost-to-serve check, Segment B warning, `attempts>1` defect treatment, vendor headroom cliffs, `W10` EBS `WARN` unpromoted) + `cost-model.md` cross-link | Complete (`$0.00` spend) in PR #14629; exact founder figure-lock residual stays deferred until `W28` live run measurement |
| `W40` | Zero-SSH `opencode-byok-support.md` runbook (CET/CEST non-SLA subordinate to Art. 33 72h & Art. 12(3)/(4)), 4 placeholder-only customer templates with `Say / Never say` tables, `opencode-w40-dark-dry-run-evidence.md`, and repo-wide `test/opencode-w40-support-dry-run.test.ts` | Complete (dark tabletop + synthetic dry run) in PR #14629 |
