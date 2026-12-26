---
date: 2026-12-26
topic: d7-9773-per-tenant-executor-wbs
lane: cross-domain
brand_survival_threshold: single-user incident
issues: [9773, 9842]
related_epic: 14404
branch: feat-d7-9773-per-tenant-executor-wbs
pr: 14727
---

# Brainstorm: #9773 (`D7`) Per-Tenant Executor Topology — Standalone Bottom-Up WBS & Reconciliation

> **Planning & informational basis only.** Authorizes `$0.00` incremental spend, zero credentials, zero flag flips (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `FLAG_CREDENTIAL_BROKER=0`), zero monitor arming, zero vendor tier upgrades, and zero edits to Stage-3 PR D frozen legal files (`terms-and-conditions.md`, `sub-processors.md`, `article-30*-register.md`, `customer-dpa-register.md`, `TC_VERSION = "2.6.2"`, `compliance-posture.md` Vendor DPA Status cols 1–5) or WBS v2.5 (`W01`–`W45`).

## User-Brand Impact

- **Artifact:** Hosted multi-tenant agent execution boundary (`#9773` / `#9842` per-tenant executor hosting OpenCode + Claude Code sessions and repo-local Bash execution for Segment B design partners under Epic `#14404`).
- **Vector:** Cross-tenant memory/heap inspection, sibling workspace read/write, credential theft (customer BYOK OpenRouter keys, Anthropic API keys, GitHub installation tokens, or control-plane secrets), or host-kernel escape via prompt-injected or malicious repo-local Bash commands — causing silent or loud customer data exposure and regulatory breach.
- **Threshold:** `single-user incident`

## What We're Building

We are defining the authoritative standalone specification and bottom-up Work Breakdown Structure (`D7-01`–`D7-16`, at `knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md`) for **`#9773` (`D7` — per-tenant executor topology)**, reconciled against:

1. **Founder `G7` decision (`2026-12-23`):** Requires Phase-1 repo-local Bash execution for Segment B design partners, elevating `D7` (`#9773`) from conditional to a **triggered hard prerequisite** blocking Stage-3 PR D customer-BYOK enablement on Epic `#14404` (`opencode-stage3-wbs-v2.5.md`).
2. **PR `#9832` archived spec & open epic `#9842`:** Reconciles the 2026-10-08/11-18 tenant-executor-topology spec (`S0`–`S13`, `#9851`–`#9854`) with verified `HEAD` (`a225717426`) code drift — notably `realSdkQueryFactory` growing >3× to ~4,367 lines (`apps/web-platform/server/cc-dispatcher.ts`), `buildOpencodeBwrapArgs()` still unwired in `createOpencodeRuntimeLauncher()`, `soleur-opencode-broker` having zero infra wiring and no `SO_PEERCRED` check yet, and `#11637` dark-merged for GitHub egress injection.
3. **`ADR-325` (`2026-12-25` Arm D outcome from PR `#14703`) & `ADR-349`:** PR `#14703` verified Cloudflare Sandbox Arm D did **not** discharge Decision 3 (`hasNameConstraints: false`, US entrypoint `ATL`, unmeasured writes/streaming/billing), keeping self-run Approach A (`#11637`) primary and Hetzner EU (`hel1`) self-hosted execution as the Phase-1 path.

The operator locked **Full Unified Stage 1 (OpenCode + Claude Code)** with **networked / credentialed repo-local Bash (`#11637` hop + ePrivacy Q-1)**, **Stage 0 starting strictly at `$0.00`** (`S1b`/`S11` Kata on Robot `AX42` gated solely on `S1a` gVisor failure), and **Stage 1 targeting a dedicated Hetzner EU `hel1` `cpx32` cattle executor host** (`~$39.58/mo`, separate spend approval before apply).

## Why This Approach

Three WBS delivery approaches were evaluated against the locked unified Stage-1 scope:

- **Approach A (Spike-Gated Two-Wave Unified WBS):** Runs all Wave 0 software/legal drafts at `$0.00` serially before requesting external French counsel (`ePrivacy Q-1` + Art. 35(7) DPIA) or the `S1a` Hetzner Cloud canary VM. Lowest sunk-cost risk, but serializes the two longest external/hardware waits behind `S0`/`S4`.
- **Approach B (Front-Loaded Parallel Spike & Counsel Track — CHOSEN):** Keeps the exact same unified Stage-1 target on a dedicated `hel1` `cpx32` cattle executor and starts strictly at `$0.00` (`D7-01` exact-image OpenCode v2.5.1 runtime probe + brief prep), but queues the explicit operator spend-approval gates for **external French counsel (`#9853` ePrivacy Q-1 + full Art. 35(7) DPIA)** and the **small `S1a` Hetzner Cloud canary VM** immediately after `D7-01` finishes. This overlaps external counsel turnaround and hardware gVisor file-I/O measurements with `S0` (`#9859`), `S2` (`#9844`), `S3` (`#9845`), `S4` (`#9846`), and `S5` (`#9847`) so calendar time is compressed and any `S1a` I/O or ePrivacy Q-1 blocker surfaces weeks earlier.
- **Approach C (Full `#9842` Program WBS bundling Stages 0–3):** Rejected on YAGNI and `#13980` soft-freeze grounds — bundling Stage 2 (cron/eval fleet migration) and Stage 3 (multi-host ADR-068 placement) before proving Segment B demand (`0` true Segment B partners today) inflates scope with stale estimates.

## Key Decisions

| Decision | Category | Settled Choice & Rationale |
|---|---|---|
| **D1: Unified Stage 1 vs Stage 1A Split** | `operator (scope)` / `priority` | **Full Unified Stage 1 (OpenCode + Claude Code, `#9842` Stages 0–1)** before `#14404` PR D enablement. Eliminates cross-engine isolation asymmetry in DPA Schedule 4 TOM 19 and closes `#9851`'s Art. 32 shared-heap residual across both engines simultaneously. `#9842` Stages 2–3 stay decoupled from `#14404` PR D. |
| **D2: Repo-Local Bash Network Posture (`G7`)** | `operator (scope)` / `legal-risk` | **Networked / credentialed Bash in Stage 1** (`git push`, `gh`, HTTPS package installs via `#11637` ADR-325 hop inside the sandbox). Makes `ADR-325` Decision 1 carrier re-measurement (`S3` `#9845` criteria 1, 5, 6), Anthropic + OpenRouter out-of-sandbox brokering, `#13946`, and external French counsel ePrivacy Q-1 (`#9853` State C) hard Stage-1 gates. |
| **D3: Stage-0 Spend & Stage-1 Host Topology** | `operator (money)` / `scope` | **Stage 0 starts strictly at `$0.00`** (`D7-01` + software/legal brief prep), with separate explicit operator spend gates before any Hetzner Cloud canary VM or counsel engagement; `S1b`/`S11` Kata on Robot `AX42` (`~$105.08/mo + ~$52.92` setup) is gated **ONLY** on `S1a` gVisor failure. **Stage 1 targets 1 dedicated Hetzner EU `hel1` `cpx32` cattle executor** (`~$39.58/mo`, 4c/8g `ubuntu-26.04`, clean immutable Terraform cattle host avoiding `web-1` pet `24.04`/`26.04` coupling and preserving DPD §4.2 `hel1` locality; separate spend approval before apply). |
| **D4: Delivery Sequencing** | `operator (schedule)` | **Approach B — Front-Loaded Parallel Spike & Counsel Track.** Immediately after `D7-01` (`$0.00`), present explicit approval gates for external French counsel (`#9853` ePrivacy Q-1 + full Art. 35(7) DPIA) and the `S1a` Hetzner Cloud canary VM so they overlap with `S0`/`S2`/`S3`/`S4`/`S5`. |
| **D5: Standalone WBS & Zero-Summing Governance** | Technical / CFO constraint | Standalone WBS (`D7-01`–`D7-16` at `knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md`); zero edits to WBS v2.5 (`W01`–`W45` conserved, `W29`/`W45`/`D7` stay `UNESTIMATED`); zero-summing rule preserved; all Wave-1 packages downstream of unrun empirical spikes stay `UNESTIMATED`; strict 3-bucket cost separation + Kill-Switches `K1`–`K4`. |
| **D6: Runtime & Observability Guardrails** | Technical / COO / CLO constraint | Keep `buildOpencodeBwrapArgs()` unwired and `apparmor-soleur-bwrap.profile` untouched on `web-1`; enforce `SO_PEERCRED` + single-attempt `capabilityToken` on `soleur-opencode-broker` (`UID 1002`); route executor liveness to Sentry crons (`$0.78/mo`, `~$50.82/mo` headroom) avoiding Better Stack uptime (`10/10`) and heartbeat (`19/20` -> `+$20/mo` cliff); keep all frozen Stage-3 legal files at zero diff until `W32` (post-`2027-01-10` `#14416`). |
| **D7: Capital Underwriting & Pricing Floor** | CFO constraint | Unified `#9773` engineering capital is underwritten jointly across Segment B core infrastructure (`#13980`) + brand-survival risk mitigation (not OpenRouter BYOK fees alone); reconcile `~$43/mo` live `expenses.md` drift (`web-2`, `git-data`, Soleur Workers Paid, overdue retirements) and Hetzner server quota (`7/10` live -> request `10→20` before Node #2) ahead of Stage-1 provisioning. |

## Open Questions

1. **Empirical `S1a` gVisor file-I/O verdict (Wave 0 gate):** Does `runsc` systrap meet `TR4` thresholds on real Hetzner Cloud `hel1` LUKS/ext4 storage for `git clone`, `npm`/`bun` install, `opencode v2.5.1`, and `claude` CLI streaming? If it fails, CFO Kill-Switch `K1` halts and triggers a fresh Founder + CTO + CFO + CLO fork review (Robot `AX42` Kata vs hardened TR5 shared-kernel fallback vs scope re-check).
2. **External French counsel ePrivacy Q-1 & full Art. 35(7) DPIA outcome (`#9853` State C):** What specific consent, disclosure, or technical constraints does counsel impose for non-Jikigai TLS-terminating `#11637` credential brokering + hosted OpenCode/Claude repo-local Bash?
3. **Intra-tenant OpenCode `roots.dataDir` vs Bash boundary (`D7-03`):** Inside a single tenant's `runsc` sandbox, CTO will verify in `D7-01`/`D7-03` whether OpenCode's `roots.dataDir` (`opencode.db`) and single-attempt `capabilityToken` can be split from Bash via a separate in-sandbox UID/sub-boundary or if single-tenant single-attempt blast radius is explicitly documented in ADR `#9854`.
4. **Pre-spend operational/legal hygiene (parked outside `#9773` engineering critical path, due before live spend/enablement):**
   - Reconcile live `expenses.md` drift (`web-2` `$22.83`, `git-data` `$21.67`, Soleur-account Workers Paid `$5.00`, overdue retirements `-$6.24`, Hetzner `7/10` server limit check) and verify `Cloudflare Workers Paid (keyward)` renewal before `2027-01-09`.
   - Complete overdue `#9851` `E4` historical account classification (`2026-04-05`–`2026-10-09` `#9723` breach-register row) and `N1` `Jikigai SARL` vendor billing-profile alignment before any commercial DPA.
   - Verify whether `"scale"` should be removed/fail-closed in `apps/web-platform/app/api/checkout/route.ts` (`VALID_TARGET_TIERS`, `#9852` residual).
5. **Deferred out of `#14404` PR D critical path (`(out of scope)` for Stage 1):** `#9842` Stage 2 (cron/eval fleet migration, ADR-243 reconciliation, multi-node `for_each` executor pool + Hetzner `10→20` quota raise) and Stage 3 (legacy `agent-runner.ts` tool triage + ADR-068 Phase 3 GA multi-host placement).

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

*(Omitted with rationale: **Marketing** — backend sandbox/executor infrastructure with no new public marketing surface; tier/copy residuals tracked in `#9852` under CLO + CPO. **Sales** and **Support** — no pipeline/support workflow changes beyond `W40` already dark-merged in PR `#14629`; runbook updates sit in `D7-12`.)*

### Engineering (CTO)

**Summary:** Verified at `HEAD` that `buildOpencodeBwrapArgs()` is unwired (`createOpencodeRuntimeLauncher()` spawns `/usr/local/bin/opencode` directly), `soleur-opencode-broker` (`UID 1002`) has zero infra wiring and no `SO_PEERCRED` check, `infra/seccomp-bwrap.json` and `apparmor-soleur-bwrap.profile` do not block `ptrace`/`process_vm_readv`, and Claude's `realSdkQueryFactory` grew >3× to ~4,367 lines (`server/cc-dispatcher.ts`). Recommended runtime-neutral `#9842` supervisor/executor architecture starting with `$0.00` exact-image `D7-01` probe, keeping all post-spike build packages strictly `UNESTIMATED`, and excluding Cloudflare Sandbox Arm D (`hasNameConstraints: false`) and TR5 shared-kernel (`single-user incident` fallback-only).

### Finance (CFO)

**Summary:** Recomputed live baseline burn directly from `expenses.md` (`$380.74/mo` booked platform COGS vs `~$404.72`–`$424/mo` once live `web-2`/`git-data`/Soleur Workers Paid drift is reconciled; Sentry crons at `31` billable of `$75` cap leaving `~$50.82/mo` headroom; Better Stack uptime `10/10` and heartbeats `19/20` at cliff). Modeled dedicated `hel1` `cpx32` (`~$39.58/mo`, `$13.19/partner/mo` at `N=3`) as viable at `$500/mo` internal floor while Robot `AX42` (`$105.08/mo`) breaches `<40%` CTS at `N=1`. Mandated standalone `D7-*` WBS namespace, zero-summing, spike-gated `UNESTIMATED` locks, 3-bucket cost separation, `$0.00` initial Stage-0 cap, and Kill-Switches `K1`–`K4`.

### Product (CPO)

**Summary:** Confirmed Segment B (`#13980`) remains at `0` true validated partners ahead of the Jan–Feb 2027 funding window, and running `G7` repo-local Bash without `#9773` is an unconditional NO-GO under `single-user incident`. Flagged the schedule/validation-window risk of unifying Claude's 4,367-line refactor onto `#14404` PR D's critical path (operator explicitly accepted this trade-off to eliminate cross-engine split posture) and identified stale `roadmap.md` prose rows (`4.6`, `4.4a`, `4.6a`/`4.6b`, soft-freeze exception) for update when the plan lands.

### Legal (CLO)

**Summary:** Audited `#9851`/`#9852`/`#9853` against `HEAD`, identifying partial discharges alongside hard open gates: full Art. 35(7) DPIA retiring GDPR Policy §9 limb (d), external French counsel ePrivacy Q-1 (`#9853` State C for non-Jikigai `#11637` flag-on), new DPA Schedule 4 **TOM 19** + TOM 18 `ENTITLED_EGRESS_DOMAINS` qualification, `checkout/route.ts` `"scale"` guard, overdue `#9851` `E4` account classification, and `N1` `Jikigai SARL` billing alignment. Mandated zero diff on all frozen Stage-3 legal files until `W32` (post-`2027-01-10` `#14416`), Hetzner EU `hel1` locality pin, production-image proof before any isolation claim, Art. 17 cross-host erasure wiring (`workspace_tree_erasure_requests`), and `soleur:gdpr-gate` on regulated-data PRs.

### Operations (COO)

**Summary:** Audited live Hetzner fleet (`7/10` live servers vs `4/10` recorded in `expenses.md`, leaving 2–3 free slots with `factory-runner`; `cx33` unorderable in `hel1-dc2`, `cpx32` reliably orderable), flagged `web-1` (`ubuntu-24.04` pet, SSH `apparmor_bwrap_profile` → `deploy_pipeline_fix`) vs `web-2` (`ubuntu-26.04` cattle, 4 GB RAM, birth-frozen profiles) asymmetry, confirmed `Cloudflare Workers Paid (keyward)` renews `2027-01-09` (outage risk if lapsed), and mandated dedicated cattle `ubuntu-26.04` Terraform provisioning, Sentry cron alerting, `user_data` 32 KB budget compliance via image-baked scripts, and zero-SSH runbooks.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

- Author the Stage-0 / Wave-0 implementation plan via `soleur:plan` targeting `D7-01` (`$0.00` exact-image OpenCode v2.5.1 runtime probe) and the Wave-0 software/legal prep packages in `knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md`.
