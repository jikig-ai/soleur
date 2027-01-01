---
title: "chore(9866): Stage-0 Spike S11 — KVM-capable EU node verification and bare-metal IaC path"
type: chore
date: 2026-12-31
slug: chore-s11-kvm-eu-node-iac-spike
branch: feat-one-shot-9866-s11-kvm-eu-iac
issue: 9866
closes: 9866
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# Stage-0 Spike S11 (`#9866`): KVM-Capable EU Node Verification and Bare-Metal IaC Path

> Spec lacks `spec.md` with explicit `lane:` — defaulted to `cross-domain` (TR2 fail-closed; domain sweep spanned Engineering/CTO, Legal/CLO, Operations/COO, and Finance/CFO).

## Enhancement Summary

**Deepened on:** `2026-12-31`
**Sections enhanced:** 6 (`Research Insights`, `Technical Approach`, `Implementation Phases`, `Guard Contract`, `Acceptance Criteria`, `Quality Gates`)
**Research & review agents used:** `Repo & Learnings Researcher`, `soleur:engineering:cto` (`T1`–`T4`), `soleur:legal:clo` (`L1`–`L6`), `soleur:engineering:infra:terraform-architect`, `soleur:operations:coo` + `soleur:finance:cfo`, `Deepen-Plan Verification & Realism Researcher` (§4.45 verify-the-negative + precedent-diff), `soleur:product:spec-flow-analyzer` + Plan Review seat (`F1`–`F15`)

### Key Improvements
1. **Eliminated 4 guaranteed CI-breaking repo-wide guard landmines (`F1`–`F4`):** Caught before implementation that `repo-wide-containment.test.ts` (raw-text scan of `REPO_ROOT`/`GIT_ROOT`/`--show-toplevel`/`../../../` and `["..", "..", ".."]`), `r2-p4-fence.test.sh` CZ (`*.test.ts` bare `terraform init` & JSDoc `*` lines), `bwrap-test-wrapper.test.ts` (literal `@anthropic-ai/claude-agent-sdk` / `"claude"`), and `r2-legacy-endpoint-shrink.test.ts` (`.ts` comments/regexes/templates carrying `r2.cloudflarestorage.com`) would fail CI unless all negative test needles are assembled dynamically at runtime.
2. **Pinned the exact 7-gate `S11-1..S11-7` Locked Pre-Run Criteria table (`F8`):** Eliminated gate-ID drift between Phase 1's `ADR-355` commit, `s11-evaluator.ts`, and `s11-kvm-eu-iac-results.md`.
3. **Hardened module contracts against vacuous assertions and host-dependent SHA-256 drift (`F9`–`F13`):** Added comment-stripped balanced-brace HCL block parsing, per-resource `scaleway_baremetal_server` iteration, `data.scaleway_baremetal_offer` `subscription_period = "hourly"` placement, `new URL()` strict origin pinning (`https://api.scaleway.com`), `stat.isCharacterDevice()` + `accessSync` + `fsDeps` DI seam on `/dev/kvm`, deterministic SHA-256 hashing strictly over redacted non-host-dependent payloads (`environmentReceipt` separated), fail-closed `assertNoPiiOrSecretsRecursive` (`charCodeAt` loop), and fail-closed `S11-7` input validation.
4. **Corrected ESLint ratchet scope & added missing verification commands (`F5`–`F6`):** Corrected `eslint.test-dirs.config.mjs` to `apps/web-platform/eslint.config.mjs` (`apps/web-platform/test/eslint-config.test.ts` 192-finding shrink-only ratchet), added `--max-warnings 0` ESLint + `infra-validation-detect.test.sh` to `QG-2` and `tasks.md` 2.9, and documented the `hr-tf-variable-no-operator-mint-default` (`\boperator\b`) adjacent-line lint hazard for `ADR-355`.

### New Considerations Discovered
- `apps/web-platform/test/s11-kvm-eu-iac-spike/*.ts` is scanned by `apps/web-platform/eslint.config.mjs` (`BASELINE_FINDINGS = 192`), `repo-wide-containment.test.ts`, `bwrap-test-wrapper.test.ts`, `r2-legacy-endpoint-shrink.test.ts`, `r2-p4-fence.test.sh` CZ, and `fixture-env-adoption.test.sh` (keep zero `git` spawns in S11 `.ts` files).
- `scripts/pqc-public-claim-guard.test.sh` does NOT scan `knowledge-base/project/s11-kvm-eu-iac-results.md` or `ADR-355`, and S11 edits zero files in `SURFACES` / `CPO-3` / `public-security-claim-ledger.md` / `encryption-posture-ledger.json`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — note: S11 touches Node/TypeScript test modules under `apps/web-platform/test/s11-kvm-eu-iac-spike/` only, with zero React/UI/app-router edits)

## Overview

Execute Stage-0 Spike S11 (`#9866`, Epic `#9842`, `ADR-355`) at strictly **`$0.00` incremental spend** (zero paid bare-metal orders, zero live cloud mutations, zero production infra root changes, zero legal-corpus edits) to answer `#9866`'s architectural and infrastructure-as-code question: **can a KVM-capable EU bare-metal node be provisioned, verified, and immutably redeployed reproducibly within Soleur's infrastructure and GDPR Article 28 rules?**

Architectural context locked prior to S11:
- **S1b (`#9863`)** measured Kata Containers `4.5.0` / Cloud Hypervisor `v54.1` on real dm-crypt `ext4`: primary `virtiofs` **FAILED** (`18.64x` `git clone`, `10.61x` 2,000-file open/close, `+369.0 MiB` steady RSS), while `virtio-blk` cleared `3/3` file-I/O gates (`1.71x`, `1.23x`, `0.76x`) behind open S9 block-volume lifecycle and `virtio-mem`/balloon work.
- **CTO Ruling R1 (`2026-12-27`)**, **`S0-OC` (`7/7` PASS)**, and **bundled live `hel1` `cpx32` S2 Phase B + S0 conformance (`run_id=52849563741`, CTO T1–T4 `2026-12-31`, closing `#9844`, `#9859`, `#14941`)** selected **Arm A (`bespoke supervisor + pinned runsc release-20261226.0 --platform=systrap --directfs=true --overlay2=root:self` in `ADR-161` system-bus scopes + persistent `uds-bridge.cjs`) on Hetzner Cloud** for Stage 1 while keeping **Arm C (Kata Containers on KVM bare metal)** parked as a conditional escalation fallback.
- S11 delivers: (1) locked pre-run `S11-1..S11-7` criteria in `ADR-355`; (2) a quarantined offline IaC conformance, synthesized HCL/`cloud-init`/`installimage`/stock-preflight validator, local `/dev/kvm` substrate probe, deterministic evaluator (`schemaVersion: "s11.kvm-iac.v1"`), and Guard 1/Guard 2 Vitest suite strictly under `apps/web-platform/test/s11-kvm-eu-iac-spike/`; (3) a rigorous machine-verifiable `$0.00` provisioning design note (`knowledge-base/project/s11-kvm-eu-iac-results.md`); and (4) an append-only `ADR-355` results, CLO legal governance, and go/no-go verdict addendum (`NO-GO` Hetzner Robot `AX42` under current IaC rules / `CONDITIONAL GO (PARKED)` Scaleway Elastic Metal `EM-B220E-NVMe` / `PRIMARY: STAY ON ARM A (gVisor on Hetzner Cloud)`), preserving `ADR-355` at `status: proposed`, keeping `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` OPEN, and closing `#9866` per CTO Ruling T4 with explicit `liveBaremetalBootVerified=false` and `armCUnparkBlocked=true` non-waivable pre-unpark gates.

## Problem Statement

Epic `#9842` and `ADR-355` retain Arm C (`Kata Containers / Cloud Hypervisor` on KVM bare metal) as the pre-designated escalation fallback if Stage-1 Arm A (`gVisor runsc` on Hetzner Cloud) ever hits an unmitigable disqualifier or Stage-2 enterprise demand requires hardware microVM isolation. Until S11 runs:
1. No verified, machine-checked assessment proves whether **Hetzner Robot `AX42`** or **Scaleway Elastic Metal `EM-B220E-NVMe`** (vs. **Hetzner Cloud** and **hyperscaler nested virtualization**) can satisfy Soleur's six IaC hard rules (`hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-prod-host-config-change-immutable-redeploy`, `hr-no-ssh-fallback-in-runbooks`, `hr-every-new-terraform-root-must-include-an`, `hr-tf-variable-no-operator-mint-default`), EU residency pin, per-DC stock preflight, `ADR-119` guest-side LUKS2 + Doppler bootstrap, private networking (`vSwitch` MTU 1400 vs. Scaleway VPC + encrypted tunnel), and GDPR Article 28 DPA/AVV posture (`D7-G1-AVV` vs. net-new sub-processor `#9853`).
2. Ordering a paid bare-metal server now while Arm C is parked under CTO Ruling R1 has zero value of information and would violate Stage-0's `$0.00` S11 spend cap and CFO Kill-Switch `K1`/`K3`.
3. Conversely, leaving S11 as unverified prose risks repeating stale pricing/schema mistakes (such as assuming Hetzner Robot has a maintained Terraform Registry provider, assuming `reinstall_on_config_changes = true` alone reinstalls Scaleway servers on `cloud_init` edits, or assuming Hetzner's `2026-03-19` Cloud Console AVV automatically covers Robot dedicated servers).

## Proposed Solution

Implement S11 strictly at `$0.00` spend in three sequenced phases under binding CTO Rulings `T1`–`T4` and CLO Rulings `L1`–`L6` (`2026-12-31`):
1. **Lock Pre-Run `S11-1..S11-7` Criteria in `ADR-355`** (separate pre-run commit before implementation/execution, preserving `status: proposed` and all existing S0–S10 rows verbatim).
2. **Build the Quarantined Offline S11 IaC Conformance & Verification Suite** strictly under `apps/web-platform/test/s11-kvm-eu-iac-spike/` (`0` prod/infra/workflow/legal/expense edits, `0` committed `*.tf` or `.pr-plan-skip` files to avoid tripping `r2-state-move.test.sh` Guard 3 or `infra-validation-detect.test.sh`, `<= 2` `..` parent hops to stay app-local outside `REPO_WIDE_SUITES`, zero Claude SDK imports to keep `real-sdk-files.ts` untouched):
   - Primary-source candidate capability & IaC-rule conformance catalog (`candidate-matrix.ts`) covering all 4 compute options (Hetzner Robot `AX42`, Scaleway Elastic Metal `EM-B220E-NVMe`, Hetzner Cloud `cpx32`, hyperscaler nested virt) plus local `/dev/kvm` & CPU virtualization substrate probe (`kvm-substrate-probe.ts`, returning structured `available | unavailable` cleanly on both KVM hosts and KVM-less CI runners).
   - Synthesized offline IaC blueprint generator & conformance validator (`iac-prototype.ts`) generating both the canonical Scaleway Elastic Metal HCL + `cloud-init.yml.tftpl` + `tests/*.tftest.hcl` blueprint AND the Hetzner Robot `installimage` + `POST_INSTALL` NoCloud + vSwitch Netplan `MTU 1400` diagnostic comparison inside `os.tmpdir()`, verifying: Soleur R2 backend (`66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`, `use_lockfile = false`, zero legacy ID, zero `/*` in backend block), EU-only zone/location `validation {}` (`fr-par-1/2`, `nl-ams-1/2`, `pl-waw-2`; `FSN`/`NBG`/`HEL`), hourly-only `subscription_period` validation, `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` immutable-redeploy enforcement, `data.scaleway_baremetal_offer.stock != "empty"` precondition, `ADR-119` three-arm `blkid -o value -s TYPE` + `blkid -p` + `wipefs` guard (banning `isLuks`-inversion), Class A LUKS2 `--type luks2 --cipher aes-xts-plain64 --key-size 512`, `doppler secrets get --plain` single-key read + `ADR-119` §(f) branch-inheritance disclosure, `chattr +i` covered mountpoint guard, `xtrace` exit `78` guard, zero `provisioner` / `remote-exec` blocks, and optional offline `terraform fmt -check` execution when `terraform` is present on `PATH`.
   - Hermetic fail-closed Scaleway stock-preflight logic & evaluator (`stock-preflight.ts`) mirroring `tests/scripts/lib/stock-preflight-gate.sh`'s 4-class error taxonomy (`stock | config | unreachable | malformed`) and pinned `https://api.scaleway.com` endpoint.
   - Deterministic S11 verdict evaluator & CLO C2 recursive redacting serializer (`s11-evaluator.ts`, `schemaVersion: "s11.kvm-iac.v1"`) enforcing locked `S11-1..S11-7` thresholds, hard-coding `liveBaremetalBootVerified: false` and `armCUnparkBlocked: true` for `$0.00` offline runs, embedding the vetted CLO `L1`–`L6` legal matrix and COO/CFO unit-economics matrix, and emitting a deterministic SHA-256 conformance verdict line.
   - Guard 1 (`boundary-guard.test.ts`, memoized `source-scan.ts` Scan 1 + Scan 2 + anti-vacuity floors + 5-row mutation matrix) and Guard 2 (`iac-conformance.test.ts`, >= 10 mutation rows proving every IaC/LUKS/EU-pin/R2/stock-preflight/redeploy defect drives the validator RED plus non-canonical must-PASS rows).
3. **Run Offline Verification & Publish S11 Design Note + Append-Only `ADR-355` Verdict:**
   - Execute the offline Vitest suite + local `/dev/kvm` probe + `r2-legacy-endpoint-shrink.test.ts` + `r2-state-move.test.sh` + `r2-p4-fence.test.sh` + `repo-wide-containment.test.ts` + `bwrap-test-wrapper.test.ts` + `lint-infra-no-human-steps.py`.
   - Write `knowledge-base/project/s11-kvm-eu-iac-results.md` (with machine-verifiable `S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A` marker + SHA-256 digest, 4-option matrix, IaC hard-rule conformance table, LUKS2/Doppler/networking/ready-time budget model, vetted CLO Art. 28/DPA/AVV section, and COO/CFO unit economics).
   - Append S11 results, CTO Rulings `T1`–`T4`, CLO Legal Governance Addendum (`L1`–`L6`), and `Stage-0 Spike Status Summary` row to `ADR-355-tenant-sandboxed-executor-topology.md` (strictly append-only, `status: proposed` preserved).

## Research Insights

### Phase 0.6 — Premise Validation (Verified Live `2026-12-31`)

- **Cited GitHub issues (`gh issue view`):** `#9866` (`OPEN`), `#9842` (`OPEN`), `#9854` (`OPEN`), `#9773` (`OPEN`), `#14404` (`OPEN`), `#9853` (`OPEN`). All premises hold; zero stale/closed blockers.
- **Collision precheck (`plugins/soleur/scripts/collision-precheck.sh 9866`):** Found PR `#15096` (`WIP: feat-one-shot-9866-s11-kvm-eu-iac`, our own draft PR for this branch) and two sibling-worktree `test-all.sh` processes (`feat-14331-o1-state-pair`); no competing `#9866` PR exists.
- **Prior ADRs & precedents:**
  - `ADR-355` (`status: proposed`): S1b failed `virtiofs` (`18.64x` git clone, `10.61x` open/close, `+369.0 MiB` steady RSS), `virtio-blk` passed `3/3` I/O (`1.71x`, `1.23x`, `0.76x`); CTO R1 (`2026-12-27`) + `S0-OC` (`7/7` PASS) + S0/S2 live `hel1` `cpx32` (`52849563741`, CTO T1–T4 `2026-12-31`) selected Arm A (`runsc` on Hetzner Cloud) for Stage 1 and parked Arm C (`Kata` on KVM bare metal).
  - `ADR-120` (`accepted`, `2026-07-17`): Scoped Hetzner Robot (`GEX44`) outside Cloud TF strictly to a `<= 1-week` operator R&D soak with zero private-net join and zero Concierge edge, explicitly stating Doppler holds `HCLOUD_TOKEN` only and any durable Robot host requires revisiting automation.
  - `ADR-119` (`luks-at-rest-for-the-live-workspaces-volume.md`): Documents both the `isLuks`-inversion wipe trap (requiring `blkid -o value -s TYPE` discrimination) and Doppler root-to-branch config inheritance (`prd_<store>` inherits ~116 `prd` secrets unless a separate Doppler project or strict `doppler secrets get <KEY> --plain` single-key read is used).
- **Local host check (`2026-12-31`):** `/dev/kvm` present (`crw-rw-rw- 1 root kvm 10, 232`), `Intel VT-x` (`13th Gen Intel Core i7-1360P`), Linux `7.3.11-2-omarchy`, `terraform v1.17.3` installed; `hcloud`/`scw` CLIs absent.
- **Primary-source vendor verification (`2026-12-31`):**
  - **Hetzner Cloud (`hcloud`):** Official FAQ confirms nested virtualization (`/dev/kvm`) is NOT supported on standard Cloud VMs.
  - **Hetzner Robot (`AX42`):** AMD Ryzen 7 PRO 8700GE (8c/16t), 64 GB DDR5, 2×512 GB NVMe, `fsn1`/`hel1` (EU-only); native `/dev/kvm` (AMD-V); live catalog `EUR 99.00/mo` excl. VAT + `EUR 49.00` setup (`ADR-355` Cost Impacts cites `EUR 97.30/mo + EUR 49` -> `97.30 × 1.08 = $105.08/mo` net, reconciling prior CFO model); NO official Terraform provider (`gen0sec/hetzner-robot` v0.1.0 is absent from the official Terraform Registry, requiring local Go build + `dev_overrides`); NO native `cloud-init` user-data API (requires Rescue System SSH + `installimage` + `POST_INSTALL` NoCloud seed + reboot); vSwitch (`VLAN 4000–4091`, `eu-central` only) requires explicit `MTU 1400` and cannot be created/attached on the Robot side by `hetznercloud/hcloud`; Robot AVV coverage (`D7-G1-AVV`) is unverified on the `2026-03-19` Cloud Console AVV (`dpa-verification-memo.md`).
  - **Scaleway Elastic Metal (`EM-B220E-NVMe`):** AMD EPYC 7232P (8c/16t), 64 GiB DDR4 ECC, 2×1.02 TB NVMe, `fr-par-1`/`fr-par-2` (EU-only); native `/dev/kvm` (AMD-V); official first-party `scaleway/scaleway` (`>= 2.91.0`) Terraform provider with `scaleway_baremetal_server` (`cloud_init` up to 127,998 chars, `private_network`, `reinstall_on_config_changes = true` — **critical verified nuance:** updating `cloud_init` alone does NOT trigger reinstall even when `reinstall_on_config_changes = true`, requiring `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` or explicit `-replace`), `data.scaleway_baremetal_offer.stock` (`available | low | empty`), hourly billing `EUR 0.333/hr` excl. VAT with `EUR 0` commitment/setup fee (or `EUR 119.99/mo` + `EUR 119.99` 1-month commitment fee); cross-provider networking to Hetzner Cloud requires encrypted tunnel (Cloudflare Tunnel or WireGuard); net-new GDPR Art. 28 sub-processor (`Scaleway SAS`, `#9853`).
  - **Hyperscaler nested virtualization (AWS/GCP/Azure):** Supports `/dev/kvm` + native TF/`cloud-init`, but 4–5x cost (`~$400–600+/mo`), double-VM-exit nested-virt penalty compounding S1b's file-I/O overhead, and US-headquartered GDPR Chapter V importer + net-new sub-processor.

### Phase 0.6b — Mechanism Minimality Gate (Property List & Cut List)

**Property List (discrete observable outcomes):**
1. **P1 (Primary-source KVM & vendor capability record):** Every candidate compute substrate (Hetzner Robot `AX42`, Scaleway `EM-B220E-NVMe`, Hetzner Cloud, hyperscalers) has a verified, primary-source capability, cost, and `/dev/kvm` record plus a local `/dev/kvm` substrate check, at `$0.00` incremental spend.
2. **P2 (Repo IaC hard-rule conformance proof):** Every repo IaC rule (`hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-prod-host-config-change-immutable-redeploy`, `hr-no-ssh-fallback-in-runbooks`, `hr-every-new-terraform-root-must-include-an`, `hr-tf-variable-no-operator-mint-default`), EU-pin, per-DC stock preflight, `ADR-119` LUKS2/Doppler bootstrap, and private-networking contract is evaluated deterministically and backed by a mutation-tested offline conformance validator.
3. **P3 (Zero-blast-radius Stage-0 quarantine):** Zero production runtime, production infra, CI workflow, expense ledger, or legal files are modified, and zero repo-wide Terraform/Vitest containment registries (`r2-state-move.test.sh`, `r2-legacy-endpoint-shrink.test.ts`, `r2-p4-fence.test.sh`, `infra-validation-detect.test.sh`, `repo-wide-containment.test.ts`, `bwrap-test-wrapper.test.ts`) are broken or bloated.
4. **P4 (Vetted Art. 28 / DPA / AVV & unit-economics governance):** Accurate CLO-vetted Art. 28/DPA/AVV/Chapter V/`#9853` posture (`D7-G1-AVV` vs. Scaleway net-new sub-processor, `disclosed_as: "not-publicly-claimed"`, CLO C2 redaction) and COO/CFO `expenses.md`-recomputed unit economics are embedded verbatim in the design note and `ADR-355`.
5. **P5 (Honest, non-waivable go/no-go & Arm C unpark gate):** `ADR-355` carries locked pre-run `S11-1..S11-7` criteria, immutable post-run results, explicit `liveBaremetalBootVerified=false` and `armCUnparkBlocked=true` flags, and keeps `ADR-355` at `status: proposed` and `#9842`/`#9854`/`#9773`/`#14404`/`#9853` OPEN.

**Cut List (mechanisms cut before implementation):**
- **Committed Terraform root under `infra/stage0-s11-kvm-baremetal/` + `.pr-plan-skip`** → buys P2 → **CUT** (CTO T2 + Repo Research): `plugins/soleur/test/r2-state-move.test.sh` Guard 3, `plugins/soleur/test/infra-validation-detect.test.sh`, and `.github/workflows/infra-validation.yml` impose an 11-registry maintenance burden and permanent `.pr-plan-skip` warnings for a parked fallback arm with `$0.00` spend; synthesizing HCL blueprints in `os.tmpdir()` inside `apps/web-platform/test/s11-kvm-eu-iac-spike/` satisfies P2 and P3 cleanly at zero CI tax.
- **Committed raw `*.tf` files inside `apps/web-platform/test/s11-kvm-eu-iac-spike/`** → buys P2 → **CUT** (Repo Research + CTO T2): `git ls-files -- apps/*.tf` in `r2-state-move.test.sh` Guard 3 matches ALL depths under `apps/`, failing `violation EXTRA` on any unregistered `soleur-terraform-state` backend; `os.tmpdir()` synthesis + optional local `terraform fmt -check` avoids this trap completely.
- **Claude SDK / `real-sdk-files.ts` / `repo-wide-suites.ts` registration** → buys nothing in S11 → **CUT** (Repo Research): S11 never imports `@anthropic-ai/claude-agent-sdk` or spawns `claude` (`bwrap-test-wrapper.test.ts` exact bidirectional census fails if unused rows exist) and keeps all relative imports `<= 2` `..` hops (`repo-wide-containment.test.ts` stays green with zero `REPO_WIDE_SUITES` edits).
- **Paid bare-metal server provisioning (`AX42` / `EM-B220E`) in Stage 0** → buys live boot timing → **CUT / GATED** (brief `$0.00` cap + CTO T3/T4 + CFO K1/K3): Arm A is already selected for Stage 1 on live `cpx32`; live bare-metal boot/destroy is locked as a non-waivable pre-unpark gate if Arm C ever unparks.

### Research Reconciliation — Spec vs. Codebase

| Spec / Brief Claim | Verified Codebase / Primary-Source Reality | Plan Response |
|---|---|---|
| Hetzner Robot `AX42` monthly rate (`~EUR 46–49/mo` or `expenses.md` `$105.08/mo`) | Live Hetzner catalog (`2026-12-31`): `AX42` starts at **`EUR 99.00/mo` excl. VAT + `EUR 49.00` setup** (`ADR-355` Cost Impacts cites `EUR 97.30/mo + EUR 49` -> `97.30 × 1.08 = $105.08/mo` net). `expenses.md` has **zero `AX42` row** (only `GEX44` at `$198.72/mo` `approved-not-billing`). | Cite live `EUR 99.00/mo + EUR 49.00` setup alongside `ADR-355`'s `EUR 97.30/mo` (`$105.08/mo` @ 1.08 FX) and recomputed `expenses.md` Fixed COGS (`$414.59/mo`), never fabricating an `expenses.md` `AX42` row. |
| `gen0sec/hetzner-robot v0.1.0` community Terraform provider | Absent from the official Terraform Registry; requires local Go build + Terraform `dev_overrides` — structurally unsuitable for reproducible CI applies. | Document primary-source verification in `S11-1` / `candidate-matrix.ts` as a hard Robot IaC disqualifier. |
| Scaleway `reinstall_on_config_changes = true` handles all `cloud_init` updates | Verified Terraform Registry `scaleway_baremetal_server` docs: `reinstall_on_config_changes = true` triggers on install-time fields (`ssh_key_ids`, `user`, `password`, `os`), NOT `cloud_init` alone. | Enforce `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` (plus `data.scaleway_baremetal_offer.stock != "empty"` precondition) in `S11-3` prototype and Guard 2 mutation matrix. |
| Hetzner `prd_<store>` Doppler branch config isolates LUKS key from `prd` | `ADR-119` §(f) proves a `prd_<store>` branch config still inherits all ~116 root `prd` secrets; true isolation requires a separate Doppler project (`#6167`) or strict `doppler secrets get <KEY> --plain` single-key reads (never `doppler run`/`secrets download`). | Encode single-key `doppler secrets get --plain` + `ADR-119` §(f) separate-project recommendation in `S11-4` and Guard 2. |
| Committing `.tf` or `.pr-plan-skip` under `apps/web-platform/test/s11-kvm-eu-iac-spike/` is isolated from infra guards | `r2-state-move.test.sh` Guard 3 scans `apps/*.tf` at ALL depths; `infra-validation-detect.test.sh` scans `find apps infra -name .pr-plan-skip`; `r2-p4-fence.test.sh` CZ scans `*.ts` under `apps/` for `terraform init` without `-backend=false`; `r2-legacy-endpoint-shrink.test.ts` scans ALL tracked files outside `knowledge-base/` for `r2.cloudflarestorage.com` + `backend "s3"`. | Synthesize all `.tf` fixtures in `os.tmpdir()` at test runtime (zero committed `*.tf` or `.pr-plan-skip`), assemble negative R2 host strings dynamically in TS, always include `-backend=false` on any `terraform init` string, and verify all 4 repo-wide guards green. |

### Key Institutional Learnings Applied

- `2026-12-26-counsel-brief-code-rederivation-and-hetzner-robot-avv-gate.md`: `D7-G1-AVV` hard gate — `2026-03-19` Hetzner Cloud Console AVV does NOT automatically verify Robot dedicated coverage.
- `2026-07-07-immutable-redeploy.md`: `-replace` destroys before create; verify per-DC stock first and handle local NVMe wipe semantics (zero sole-copy state on chassis-bound NVMe).
- `2026-07-03-cloud-init-32kb-cap-bake-and-extract-not-compress.md` & `2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md`: Compare Hetzner Cloud 32 KiB `base64gzip` cap vs. Scaleway 127,998-char `cloud_init` cap vs. Hetzner Robot absence of native `user_data`.
- `2026-12-30-s9-warm-pool-luks-attach-rootless-runsc-and-guard-hardening.md` & `2026-12-31-s10-session-resume-spike-phase-a-and-fix-round-learnings.md`: Memoized `diskReader` in `boundary-guard.test.ts`, synthetic `../other-spike/...` mutation fixtures, `fixture-env-adoption.test.sh` (keep zero `git` spawns in S11 `.ts` files), `apps/web-platform/eslint.config.mjs` + `apps/web-platform/test/eslint-config.test.ts` (`BASELINE_FINDINGS = 192` shrink-only ratchet — use `charCodeAt()` loop instead of `[\x00-\x1f]` regexes so `no-control-regex` stays 0), `<= 2` `..` parent hops (`repo-wide-containment.test.ts`), and `git merge-base origin/main HEAD` diff anchoring.
- **Deepen-Plan §4.45 Verify-the-Negative & CI Guard Landmines (`F1`–`F6`):**
  - **Landmine 1 (`repo-wide-containment.test.ts`):** Raw-text scan (code, strings, regexes, AND comments) fails if ANY file in `apps/web-platform/test/s11-kvm-eu-iac-spike/` contains literal `REPO_ROOT`, `GIT_ROOT`, `repoRoot`, `findRepoRoot`, `repo_root`, `--show-toplevel`, `../../../`, OR `["..", "..", ".."]`. Assemble all Scan 2 detector regexes and Mutation Row 4's 3-hop fixture dynamically at runtime (`Array.from({ length: 3 }, () => "." + ".").join("/")`, `["REPO", "ROOT"].join("_")`, `["--show", "toplevel"].join("-")`) and never repeat those literals in comments.
  - **Landmine 2 (`r2-p4-fence.test.sh` CZ):** Greps all `apps/` files (exempting `*.test.sh`/`*.test.js`, NOT `*.test.ts`; skipping only `#` and `//` lines, NOT JSDoc `*` lines) for `terraform init` without `-backend=false`. Assemble `["terraform", "init"].join(" ")` dynamically in Scan 2 and Mutation Row 4; never write bare `terraform init` on any non-`//` line without `-backend=false` on the same line.
  - **Landmine 3 (`bwrap-test-wrapper.test.ts`):** Exact bidirectional census with `REAL_SDK_FILES` fires if runtime code writes `@anthropic-ai/claude-agent-sdk`, `claude-agent-sdk`, or `"claude"` alongside `child_process`. Rely on Scan 2's strict external-package allowlist (or assemble `["@anthropic-ai", "claude-agent-sdk"].join("/")` dynamically) so `real-sdk-files.ts` stays untouched.
  - **Landmine 4 (`r2-legacy-endpoint-shrink.test.ts`):** Does NOT strip comments on `.ts` files; ANY occurrence of `r2.cloudflarestorage.com` in a `.ts` file containing `backend "s3"` without an immediately preceding literal 32-hex account ID (including template literals, regexes, or comments) fails CI. Assemble `["r2", "cloudflarestorage", "com"].join(".")` and `["4d5ba6f096b2686f", "bdd404167dd4e125"].join("")` dynamically in all S11 `.ts` files.
  - **Landmine 5 (`lint-infra-no-human-steps.py` on `ADR-355`):** The linter matches human-actor tokens (including hyphen-bounded words inside rule IDs such as `hr-tf-variable-no-operator-mint-default`) when paired on the same or adjacent non-blank line with host-mutation verbs (disk encryption, block-device attach, restart, or direct state actuation). Keep those rule-ID citations separated by a blank line from infra-verb examples in `ADR-355`, and never place direct remote-login host examples inside fenced blocks.
- **Phase 1.8 Skill Description Budget Check:** Skipped — zero `SKILL.md` edits in this plan.

## Technical Approach

### Locked Pre-Run S11 Criteria (`S11-1..S11-7`, CTO Rulings `T1`–`T4`, `2026-12-31`)

This exact 7-gate table is committed to `ADR-355` in Phase 1 (before S11 harness implementation/execution) and encoded verbatim in `s11-evaluator.ts › S11_CRITERIA`:

| # | Dimension | Locked Pre-Run Pass Threshold (`$0.00` Offline Verification) | Fail Trigger / Routing |
|---|---|---|---|
| **S11-1** | Primary-source candidate KVM & vendor/provider capability verification + local `/dev/kvm` probe | All 4 compute candidates (`hetzner-robot-ax42`, `scaleway-em-b220e-nvme`, `hetzner-cloud-cpx32`, `hyperscaler-nested-virt`) carry primary-source-verified `/dev/kvm` support, Terraform Registry provider provenance (`gen0sec/hetzner-robot` unpublished; `scaleway/scaleway` first-party), live verified catalog pricing (`AX42` `EUR 99.00/mo + EUR 49` setup / `ADR-355` `EUR 97.30/mo` = `$105.08/mo` net @ 1.08 FX; Scaleway `EUR 0.333/hr` zero-commitment or `EUR 119.99/mo + EUR 119.99` commitment; `expenses.md` `$414.59/mo` Fixed COGS), AND read-only local `/dev/kvm` + `/proc/cpuinfo` probe completes cleanly (degrading gracefully on KVM-less CI runners) | Missing candidate, unverified/stale pricing, or broken local substrate probe -> **FAIL** |
| **S11-2** | Repo IaC hard-rule conformance matrix | Deterministic conformance matrix evaluates all 4 candidates against all 6 repo IaC hard rules (`hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-prod-host-config-change-immutable-redeploy`, `hr-no-ssh-fallback-in-runbooks`, `hr-every-new-terraform-root-must-include-an`, `hr-tf-variable-no-operator-mint-default`) + `ADR-120` non-applicability to durable production; proves Hetzner Robot `AX42` fails zero-SSH/immutable-redeploy/provider-provenance while Scaleway `EM-B220E-NVMe` passes every hard rule | Unchecked rule, false Robot pass, or unaddressed `ADR-120` boundary -> **FAIL** |
| **S11-3** | Quarantined offline HCL/`cloud-init` prototype, EU-pin, stock-preflight, & R2 backend validation | `iac-prototype.ts` synthesizes compliant Scaleway `EM-B220E-NVMe` HCL (`main.tf`, `variables.tf`, `baremetal.tf`, `luks.tf`, `outputs.tf`, `cloud-init.yml.tftpl`, `tests/kvm-eu-pin.tftest.hcl`) and compact Hetzner Robot diagnostic comparison (`installimage.conf`, `post-install-nocloud.sh`, Netplan `MTU 1400`) strictly in `os.tmpdir()` (`0` tracked `*.tf`/`.pr-plan-skip`); `validateBaremetalIacBlueprint` (`MIN_IAC_RULES_FLOOR = 12`, comment-stripped balanced-brace block parsing, per-resource iteration) passes Scaleway (`0` violations) and rejects Robot on all 4 structural rule defects; enforces literal Soleur R2 backend (`use_lockfile = false`, zero `/*`, zero legacy ID), EU-only `validation {}` (`fr-par-1/2`, `nl-ams-1/2`, `pl-waw-2`), `data.scaleway_baremetal_offer` `subscription_period = "hourly"`, `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }`, `stock != "empty"` precondition, `cloud_init.length <= 127_998`, optional `terraform fmt -check` (failing loudly on non-`ENOENT` errors), and 4-class fail-closed `stock-preflight.ts` (`stock | config | unreachable | malformed`, strict `https://api.scaleway.com` origin pin) | Blueprint violation, missing `replace_triggered_by`, vacuous check floor, or stock-preflight bypass -> **FAIL** |
| **S11-4** | `ADR-119` LUKS2/Doppler bootstrap, networking, PQC posture, & ready-time budget | Blueprint enforces `xtrace` exit `78`, all 3 `blkid -o value -s TYPE` + `blkid -p` + `wipefs` arms (actively rejecting `isLuks`-inversion), Class A LUKS2 `--type luks2 --cipher aes-xts-plain64 --key-size 512 --batch-mode --key-file -`, `chattr +i` covered mountpoint, `RequiresMountsFor=`, `doppler secrets get <KEY> --plain` single-key read (rejecting `doppler run`/`secrets download` + disclosing `ADR-119` §(f) branch inheritance / `#6167` separate-project option), local-NVMe cattle-scratch / zero-sole-copy-state rule, hybrid-first TLS 1.3 / OpenSSH KEX (`ADR-343`), vSwitch `MTU 1400` vs. Scaleway 10 Gbps VPC + encrypted cross-provider tunnel comparison, and explicit bare-metal ready-time budget model | `isLuks` inversion, `doppler run` leak, weak LUKS cipher, unaddressed NVMe `-replace` wipe, or missing ready-time budget -> **FAIL** |
| **S11-5** | Deterministic verdict evaluator, CLO `L1`–`L6` legal matrix, COO/CFO unit economics, & CLO C2 redaction | `s11-evaluator.ts` (`schemaVersion: "s11.kvm-iac.v1"`) deterministically emits `S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A`, computes canonical sorted-key SHA-256 strictly over the redacted non-host-dependent conformance payload (separating `environmentReceipt`), enforces both recursive `redactS11Payload` scrubbing AND fail-closed `assertNoPiiOrSecretsRecursive` (`charCodeAt` control-char check, `WeakSet` cycle guard, ISO-8601 & SHA-256 preservation, planted positive controls), pins `disclosed_as: "not-publicly-claimed"`, and embeds vetted CLO `L1`–`L6` legal posture (`D7-G1-AVV` vs. Scaleway net-new Art. 28 sub-processor `#9853`) and COO/CFO `$414.59/mo` Fixed COGS + CTS (`N=1`/`N=3`/`N=10`) + `P1`–`P4` unpark gates | Non-deterministic verdict/hash, redaction leak or false-positive corruption, premature public claim, or missing legal/economics matrix -> **FAIL** |
| **S11-6** | Strict Stage-0 quarantine, Guard 1/Guard 2 mutation matrices, & repo-wide CI gate parity | `0` edits to `apps/web-platform/{server,lib,app,infra}/`, `infra/`, `.github/workflows/`, `docs/legal/**`, Eleventy mirrors, `knowledge-base/legal/**`, `expenses.md`, `real-sdk-files.ts`, or `repo-wide-suites.ts`; Guard 1 (`boundary-guard.test.ts`, >= 5 rows) + Guard 2 (`iac-conformance.test.ts`, >= 10 RED + non-canonical PASS) pass offline in `< 10 s` at `$0.00` spend with `0` `os.tmpdir()` scratch leftovers; `r2-legacy-endpoint-shrink.test.ts`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `infra-validation-detect.test.sh`, `repo-wide-containment.test.ts`, `bwrap-test-wrapper.test.ts`, `eslint --max-warnings 0`, `pqc-public-claim-guard.test.sh`, and `lint-infra-no-human-steps.py` all pass | Quarantine breach, prod/infra/legal mutation, repo-wide guard failure, or offline suite `>= 10 s` -> **FAIL** |
| **S11-7** | Append-only `ADR-355` governance, fail-closed Arm C unpark gate, & issue discipline | `s11-evaluator.ts` fails closed on any input claiming `liveBaremetalBootVerified: true` at `$0.00` or `armCUnparkBlocked: false` while `!liveBaremetalBootVerified`; `knowledge-base/project/s11-kvm-eu-iac-results.md` and append-only `ADR-355` S11 addendum + CLO Legal Governance Addendum (`L1`–`L6`) + `Stage-0 Spike Status Summary` row are committed with anchor-only legal citations; `ADR-355` remains `status: proposed`; `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` remain OPEN (`Closes #9866` only per CTO T4) | Premature `ADR-355` status flip, missing unpark block, forged live-boot flag, or stray close ref -> **FAIL** |

### Architecture

All executable S11 artifacts live in a single quarantined test directory (`apps/web-platform/test/s11-kvm-eu-iac-spike/`) with a clean layered design mirroring sibling Stage-0 spikes (`s0-cpx32-conformance-spike`, `s9-warm-pool-luks-spike`, `s10-session-resume-spike`):

1. **`candidate-matrix.ts`**: Typed, Zod-validated (`zod/v4`) primary-source candidate catalog for all 4 compute substrates (`hetzner-robot-ax42`, `scaleway-em-b220e-nvme`, `hetzner-cloud-cpx32`, `hyperscaler-nested-virt`), encoding verified hardware/KVM support, Terraform provider provenance, native `cloud-init` capability, immutable redeploy mechanics, EU-pin & stock-probe APIs, networking/MTU, local-NVMe vs. detached-volume durability, live verified EUR/USD pricing + `expenses.md` Fixed COGS (`$414.59/mo`) CTS model (`N=1`, `N=3`, `N=10`), and CLO-vetted Art. 28/DPA/AVV/Chapter V/`#9853` posture.
2. **`kvm-substrate-probe.ts`**: Read-only local `/dev/kvm` and CPU virtualization (`vmx`/`svm`) detector using `stat.isCharacterDevice()` + `accessSync("/dev/kvm", constants.R_OK | constants.W_OK)` inside `try/catch` and parsing `/proc/cpuinfo` strictly on `^flags\s*:` lines with `/\b(vmx|svm)\b/` (zero privileged ops, zero `sudo`, zero writes), with an optional read-only `fsDeps` injection seam so unit tests deterministically exercise all 4 host states (accessible KVM, `EACCES`, non-char-device spoof, and KVM-less `ENOENT` CI runner). Returns `{ devKvmPresent, devKvmAccessible, cpuVirtFlag, kernelRelease, hostArch, localSubstrateVerified, liveBaremetalBootVerified: false }`.
3. **`iac-prototype.ts`**:
   - Synthesizes the complete **Scaleway Elastic Metal `EM-B220E-NVMe` canonical HCL blueprint** (`main.tf`, `variables.tf`, `baremetal.tf`, `luks.tf`, `outputs.tf`, `cloud-init.yml.tftpl`, `tests/kvm-eu-pin.tftest.hcl`, formatted canonically for `terraform fmt -check`, with `subscription_period = "hourly"` placed on `data "scaleway_baremetal_offer"`) AND a compact (~40–60 LOC) **Hetzner Robot `AX42` diagnostic comparison** (`installimage.conf` + `post-install-nocloud.sh` + Netplan `VLAN 4000 / MTU 1400`) purely in memory / `os.tmpdir()` (zero tracked `*.tf` files in git; R2 host and legacy ID assembled dynamically at runtime per Landmine 4; any `terraform init` invocation strictly carries `-backend=false` on the same line per Landmine 2).
   - Implements a structural **IaC Rule Conformance Validator** (`validateBaremetalIacBlueprint(files, checks = IAC_RULE_CHECKS)` with injectable `checks` exercising `MIN_IAC_RULES_FLOOR = 12` live) using comment-stripped balanced `{ ... }` block extraction (never naive whole-file `.includes()`) and per-resource iteration over EVERY `resource "scaleway_baremetal_server"` block:
     - `hr-every-new-terraform-root-must-include-an`: Soleur R2 backend `bucket = "soleur-terraform-state"`, literal Soleur endpoint (`66d4f93f7397f196544e9fe84c3557c2` + dynamic R2 host suffix) on its own line inside `backend "s3"`, `use_lockfile = false`, zero `/*` block comments inside raw `backend "s3"`, zero legacy account ID.
     - `hr-all-infrastructure-provisioning-servers` & `hr-no-ssh-fallback-in-runbooks`: Zero `provisioner "remote-exec"` / `provisioner "file"` / `connection { type = "ssh" }`, zero Rescue-mode SSH/`installimage` dependency on the compliant Scaleway blueprint, and explicit structural FAIL detection when evaluated against the Hetzner Robot Rescue+SSH blueprint (`ssh-provisioner-forbidden`, `no-official-registry-provider`, `no-native-cloud-init`, `non-atomic-replace-setup-fee`).
     - `hr-fresh-host-provisioning-reachable-from-terraform-apply`: Native `cloud_init = templatefile(...)` (`<= 127_998` chars), pinned provider `version` constraint, zero manual console steps, off-box boot telemetry markers (`stage=start`, `stage=kvm_verify`, `stage=luks_provision`, `stage=complete`), and `user-data` self-shred.
     - `hr-prod-host-config-change-immutable-redeploy`: Every `scaleway_baremetal_server` block declares `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` (verified to hash the real `cloud_init` local/template, closing Scaleway's `cloud_init` non-reinstall gap!), `data.scaleway_baremetal_offer.kvm.stock != "empty"` precondition, and explicit cattle-scratch / zero-sole-copy-state invariant on local NVMe RAID1.
     - `hr-tf-variable-no-operator-mint-default`: Provider-minted `random_password` (40 chars, `special = false`) + `doppler_secret` + `doppler_service_token` (asserting `create_before_destroy` is NOT `true`), zero static secret `default` values in `variables.tf`, and zero sensitive attributes in `outputs.tf`.
     - EU-pin `validation {}` with `alltrue([... contains(["fr-par-1", "fr-par-2", "nl-ams-1", "nl-ams-2", "pl-waw-2"], ...)])` (rejecting non-EU zones) and `subscription_period == "hourly"` validation.
     - `ADR-119` LUKS2 & Doppler bootstrap (comment-stripped shell check): `case "$-" in *x*) exit 78 ;; esac`, all 3 `blkid -o value -s TYPE` arms (`crypto_LUKS` -> open, empty + `blkid -p` + `wipefs` clean -> format, `*` -> fail-closed exit; actively rejecting `if ! cryptsetup isLuks` inversion!), `--type luks2 --cipher aes-xts-plain64 --key-size 512 --batch-mode --key-file -`, `chattr +i` covered mountpoint guard, `RequiresMountsFor=` drop-in, `doppler secrets get <KEY> --plain` single-key read (rejecting `doppler run` / `doppler secrets download` per `ADR-119` §(f)), and hybrid PQC-compatible TLS/SSH posture (`ADR-343`).
   - Provides `runTerraformFmtCheck(dir)` using `spawnSync("terraform", ["fmt", "-check", "-recursive", dir], { env: { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: dir }, timeout: 15_000 })` (stripped of `TF_VAR_*`/`AWS_*`/`SCW_*`/`DOPPLER_*`), returning `status: "skipped_no_terraform_binary"` ONLY on `ENOENT` and failing loudly on any non-zero exit, timeout, or permission error.
4. **`stock-preflight.ts`**: TypeScript implementation of the fail-closed Scaleway bare-metal stock-preflight gate mirroring `tests/scripts/lib/stock-preflight-gate.sh` (`ORDERABLE` on `available`; `LOW_STOCK_BLOCK_REPLACE` on `low` when required `action === "replace"` — never defaulting `action`; `BLOCKED` `class=stock` on `empty`, `class=config` on invalid offer regex `/^[A-Za-z0-9-]+$/`, non-EU zone, or `0` exact offer matches, `class=unreachable` with sanitized `/^[a-z_]{1,64}$/` code on non-2xx/transport error, `class=malformed` on invalid JSON, `> 1` duplicate offer matches, or failed `new URL(baseUrl)` exact `origin === "https://api.scaleway.com"` pin + empty port/userinfo). Note explicitly that HCL `precondition` rejects `"empty"` unconditionally while CI preflight additionally blocks `"low"` on `-replace`.
5. **`s11-evaluator.ts`**: Deterministic gate evaluator (`S11-1` through `S11-7`, `schemaVersion: "s11.kvm-iac.v1"`, `zod/v4`) with locked `S11_CRITERIA` constants, both recursive `redactS11Payload` scrubbing AND a final fail-closed `assertNoPiiOrSecretsRecursive` barrier (using S10's `charCodeAt` control-char loop for `eslint-config.test.ts` `no-control-regex` compliance, `WeakSet` cycle guard with `try/finally`, ISO-8601 UTC & word-bounded 64-hex SHA-256 preservation, plus Scaleway `scw-` / `SCW_SECRET_KEY=` patterns), mandatory `disclosed_as: "not-publicly-claimed"`, fail-closed `S11-7` input validation (rejecting `liveBaremetalBootVerified: true` at `$0.00` or `armCUnparkBlocked: false` while `!liveBaremetalBootVerified`), and canonical sorted-key JSON SHA-256 hashing (`sortKeysCanonical` skipping `undefined` values, computed **strictly over the redacted deterministic conformance payload** with host-dependent `environmentReceipt` `{ localKvmProbe, terraformFmtCheck, generatedAt }` separated outside the hash so dev-laptop and CI-runner digests match identically).
6. **`run-s11-offline.ts`**: Thin (~40–50 LOC) CLI driver orchestrating local `/dev/kvm` probe + `os.tmpdir()` blueprint synthesis/validation/optional `terraform fmt -check` (cleaned in `try/finally` with `0` scratch leftovers) + `s11-evaluator.ts` and printing the redacted `s11.kvm-iac.v1` JSON + deterministic `S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A` SHA-256 line at `$0.00` spend.
7. **Test Suites (`*.test.ts`)**:
   - `boundary-guard.test.ts` (Guard 1 — quarantine & zero-prod/infra/legal leakage + 5-row mutation matrix)
   - `iac-conformance.test.ts` (Guard 2 — blueprint synthesis, Scaleway PASS, Hetzner Robot NO-GO, >= 10 mutation rows + non-canonical must-PASS rows + stock-preflight matrix + local `/dev/kvm` probe contract)
   - `s11-evaluator.test.ts` (locked `S11-1..S11-7` evaluation, deterministic verdict, CLO C2 recursive redaction with planted positive controls, `liveBaremetalBootVerified=false` / `armCUnparkBlocked=true` fail-closed checks)

### Implementation Phases

#### Phase 1: Lock Pre-Run S11 Criteria (`S11-1..S11-7`) in `ADR-355`
- Append the locked pre-run `#### Spike S11 (#9866) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-31, Items T1–T4)` table to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` BEFORE creating/running S11 code (preserving `status: proposed` and all S0–S10 rows verbatim).
- Commit Phase 1 separately so pre-run lock provenance is verifiable in git history (matching S4/S1a/S1b/S9/S10 discipline).

#### Phase 2: Quarantined Offline S11 IaC Conformance Harness, Evaluator, & Guards
- Implement `candidate-matrix.ts`, `kvm-substrate-probe.ts`, `iac-prototype.ts`, `stock-preflight.ts`, `s11-evaluator.ts`, and `run-s11-offline.ts` under `apps/web-platform/test/s11-kvm-eu-iac-spike/`.
- Implement Guard 1 (`boundary-guard.test.ts`), Guard 2 (`iac-conformance.test.ts`), and `s11-evaluator.test.ts`.
- Verify all offline Vitest suites pass in `< 10 s`, zero TypeScript errors, zero ESLint errors, and all repo-wide guards (`r2-legacy-endpoint-shrink.test.ts`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `repo-wide-containment.test.ts`, `bwrap-test-wrapper.test.ts`, `infra-validation-detect.test.sh`) remain green.

#### Phase 3: Offline Verification Run, Provisioning Design Note, & Append-Only `ADR-355` Verdict
- Run `run-s11-offline.ts` at `$0.00` spend (`0` WAN/cloud mutations) to capture the deterministic `s11.kvm-iac.v1` JSON verdict, SHA-256 digest, local `/dev/kvm` substrate reading, and `terraform fmt -check` receipt.
- Author `knowledge-base/project/s11-kvm-eu-iac-results.md` containing:
  - Machine-verifiable verdict header (`S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A`, SHA-256 digest, `liveBaremetalBootVerified=false`, `armCUnparkBlocked=true`, `$0.00` spend).
  - 4-option compute & KVM verification table (Hetzner Robot `AX42`, Scaleway `EM-B220E-NVMe`, Hetzner Cloud `cpx32`, hyperscaler nested virt) + local `/dev/kvm` check.
  - Repo IaC hard-rule conformance matrix (`hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-prod-host-config-change-immutable-redeploy`, `hr-no-ssh-fallback-in-runbooks`, `hr-every-new-terraform-root-must-include-an`, `hr-tf-variable-no-operator-mint-default`, `ADR-120` non-applicability).
  - Scaleway canonical HCL / `cloud-init` / LUKS2 (`blkid` guard + `ADR-119` §(f) Doppler single-key read) / EU-pin / stock-preflight / cross-provider encrypted networking / ready-time budget design note, contrasted with Hetzner Robot's `installimage` + Rescue SSH + vSwitch `MTU 1400` + `EUR 49` setup friction.
  - Vetted CLO `L1`–`L6` Art. 28 / DPA / AVV / Chapter V / `#9853` legal posture section verbatim (citing records by symbol/section anchor only).
  - COO/CFO `expenses.md`-recomputed (`$414.59/mo` Fixed COGS) unit-economics & CTS table (`N=1`, `N=3`, `N=10`) + Kill-Switch `K1`–`K4` & 4 sequential Arm C unpark gates (`P1`–`P4`).
- Append S11 results addendum, CLO Legal Governance Addendum (`L1`–`L6`), `Stage-0 Spike Status Summary` row, and `Consequences` / `Cost Impacts` / `NFR Impacts` S11 citations to `ADR-355-tenant-sandboxed-executor-topology.md` (preserving `status: proposed`).
- Verify `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` and `scripts/pqc-public-claim-guard.test.sh` pass cleanly.

## Files to Create

- `apps/web-platform/test/s11-kvm-eu-iac-spike/candidate-matrix.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/kvm-substrate-probe.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/stock-preflight.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/s11-evaluator.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/run-s11-offline.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/boundary-guard.test.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/iac-conformance.test.ts`
- `apps/web-platform/test/s11-kvm-eu-iac-spike/s11-evaluator.test.ts`
- `knowledge-base/project/s11-kvm-eu-iac-results.md`

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` *(append-only S11 pre-run criteria, post-run verdict, CLO legal governance addendum, and Stage-0 status table row; `status: proposed` preserved)*

*(Explicitly ZERO edits to `apps/web-platform/server/**`, `apps/web-platform/lib/**`, `apps/web-platform/app/**`, `apps/web-platform/infra/**`, `infra/**`, `.github/workflows/**`, `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `knowledge-base/legal/**`, `knowledge-base/operations/expenses.md`, `apps/web-platform/test/helpers/real-sdk-files.ts`, or `apps/web-platform/test/repo-wide-suites.ts`.)*

## Open Code-Review Overlap

None — queried open `code-review`-labeled issues (`gh issue list --label code-review --state open --limit 200`); zero open issues reference `ADR-355`, `s11-kvm-eu-iac`, or `#9866`.

## Infrastructure (IaC)

*(Required by plan Phase 2.8 because S11 designs and evaluates a bare-metal Terraform/IaC provisioning path. S11 itself performs ZERO live cloud/bare-metal provisioning and ZERO edits to `apps/web-platform/infra/` or `infra/` at `$0.00` spend; the specification below is the exact IaC contract validated offline by `iac-prototype.ts` and required before any future Arm C unpark.)*

### Terraform changes

- **Stage-0 S11 (`$0.00`):** Zero changes to any production or disposable Terraform root under `apps/web-platform/infra/` or `infra/`. All HCL templates are synthesized in `os.tmpdir()` inside `apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts` (zero tracked `*.tf` or `.pr-plan-skip` files, avoiding `r2-state-move.test.sh` Guard 3 and `infra-validation-detect.test.sh` churn).
- **Future Promoted Root (ONLY if parked Arm C unparks under Gate P1–P4):** New disjoint root `infra/arm-c-scaleway-kvm/` using:
  - Soleur account R2 remote backend (`bucket = "soleur-terraform-state"`, `key = "arm-c-scaleway-kvm/terraform.tfstate"`, literal `endpoints = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }`, `use_lockfile = false`, serialized exclusively by workflow-level concurrency group `terraform-apply-arm-c-scaleway-kvm`).
  - Official providers pinned with `~>` constraints: `scaleway/scaleway` (`~> 2.91`), `hashicorp/random` (`~> 3.0`), `DopplerHQ/doppler` (`~> 1.21`), `hashicorp/tls` (`~> 4.0`).
  - Sensitive provider credentials via Doppler `prd_terraform` (`SCW_ACCESS_KEY`, `SCW_SECRET_KEY`, `SCW_DEFAULT_PROJECT_ID`, `DOPPLER_TOKEN`); all per-host secrets (`KVM_LUKS_KEY`, scoped read token, WireGuard/host keys) provider-minted via `random_password`, `doppler_service_token`, and `tls_private_key` per `hr-tf-variable-no-operator-mint-default`.
  - Hetzner Robot `AX42` is ruled **NO-GO** for durable Terraform provisioning due to absent official Terraform Registry provider, absent native `cloud-init` API (Rescue SSH + `installimage`), and `EUR 49` setup friction on replacement.

### Apply path

- **Stage-0 S11 (`$0.00`):** Offline validation only (zero applies, zero downtime, zero blast radius).
- **Future Promoted Scaleway Root (if Arm C unparks):** Cloud-init-only first boot (`scaleway_baremetal_server` with `cloud_init = templatefile(...)` and `partitioning = jsonencode(...)`) + immutable host replacement via `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` (or explicit stock-gated `-replace` on hourly zero-commitment billing, NOT relying on `reinstall_on_config_changes = true` alone because Scaleway does not reinstall on `cloud_init` edits). Because bare-metal local NVMe RAID1 is chassis-bound and wiped on replace/reinstall, local NVMe holds strictly encrypted ephemeral cattle scratch (zero sole-copy tenant state; durable state stays on `git-data`/Supabase/R2).

### Host fan-out

- Zero `terraform_data` SSH provisioners under `apps/web-platform/infra/` or anywhere in S11. Neither S11 nor the Scaleway blueprint uses SSH provisioners; readiness telemetry flows strictly off-box via Better Stack Logs / Sentry (`hr-no-ssh-fallback-in-runbooks`).

### Distinctness / drift safeguards

- EU-residency `validation {}` using `alltrue([for h in values(...) : contains(["fr-par-1", "fr-par-2", "nl-ams-1", "nl-ams-2", "pl-waw-2"], h.zone)])` + hourly-only `subscription_period == "hourly"` validation + `data.scaleway_baremetal_offer.kvm.stock != "empty"` precondition + `dev != prd` disjoint R2 state key + separate Doppler project (`#6167`) or `doppler secrets get <KEY> --plain` single-key LUKS unlock (respecting `ADR-119` §(f) root-to-branch inheritance) + three-arm `blkid -o value -s TYPE` guard (banning `isLuks`-inversion).

### Vendor-tier reality check

- **Hetzner Cloud (`hcloud`):** Zero `/dev/kvm` nested virtualization support (vendor FAQ).
- **Hetzner Robot (`AX42`):** Live catalog `EUR 99.00/mo` excl. VAT + `EUR 49.00` setup (`ADR-355` `EUR 97.30/mo` = `$105.08/mo` net @ 1.08 FX); `AX42` available in `FSN`/`HEL` only (never `NBG`), multi-week `HEL` backlogs, no instant-orderable stock boolean, no native `cloud-init`, and Better Stack uptime (`10/10`) / heartbeat (`18/20`) limits require routing any future Arm C monitoring to Sentry cron monitors (`+$0.78/mo`).
- **Scaleway Elastic Metal (`EM-B220E-NVMe`):** Hourly `EUR 0.333/hr` excl. VAT (`EUR 0` commitment fee, `~EUR 243.09/mo`) or monthly `EUR 119.99/mo` + `EUR 119.99` 1-month commitment fee (Scaleway forbids downgrading monthly → hourly); `fr-par-1`/`fr-par-2` stock probed via `data.scaleway_baremetal_offer.stock`.

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-355`** (`knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`, append-only, preserving `status: proposed` and all existing S0–S10 rows verbatim):
  1. Phase 1 commit: Lock `S11-1..S11-7` pre-run criteria (`CTO Rulings T1–T4`, `2026-12-31`).
  2. Phase 3 commit: Append S11 results, go/no-go verdict (`NO-GO` Robot `AX42` / `CONDITIONAL GO (PARKED)` Scaleway `EM-B220E-NVMe` / `PRIMARY: STAY ON ARM A`), CLO Legal Governance Addendum (`L1`–`L6`), and `Stage-0 Spike Status Summary` row.

### C4 views

- **No C4 impact** — verified by reading all three LikeC4 model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (`Passed: 13, Failed: 0, ALL TESTS PASSED`).
- **Actor / System / Container / Access-Relationship Enumeration Checked:**
  - External human actors (`founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser`): unchanged; zero user-facing surface in S11.
  - External systems (`hetzner`, `cloudflare`, `doppler`, `sentry`, `betterstack`, `github`, `anthropic`): unchanged; Scaleway and Hetzner Robot are NOT provisioned or connected (Arm C remains parked, `model.c4:56` explicitly documents `ADR-355` as `proposed` with no runtime change and deliberately unmodeled).
  - Containers & data stores (`platform.infra.hetzner`, `platform.infra.workspacesVolume`, `platform.infra.gitDataStore`, `platform.engine.*`): unchanged; zero live hosts, networks, or volumes created.
  - Access relationships: unchanged; any future Arm C unpark PR promoting a Scaleway or Robot root MUST add the new external system/container/edges to `model.c4` + `views.c4` and regenerate C4 assets.

### Sequencing

- `ADR-355` remains `status: proposed` across all Stage-0 spikes until `#9854` finalizes across technical + legal (`#9853`) records. Live paid bare-metal boot/destroy conformance is sequenced strictly behind Arm C unparking (Gates `P1`–`P4`).

## User-Brand Impact

- **If this lands broken, the user experiences:** Zero direct live user impact during Stage 0 because S11 is an offline test/design-note spike with zero production runtime, infra, or UI changes; indirectly, an erroneous S11 IaC verdict (e.g., falsely certifying Hetzner Robot Rescue-SSH as rule-compliant or missing Scaleway's `cloud_init` non-reinstall trap / `isLuks` wipe hazard) would cause a broken or data-destroying bare-metal deployment if Arm C is ever unparked.
- **If this leaks, the user's [data / workflow / money] is exposed via:** Zero live user data, credentials, or spend can leak from S11 (`$0.00` spend, synthesized-only fixtures, CLO C2 recursive redaction, zero legal/infra mutations); if a future Arm C unpark skipped `D7-G1-AVV` or Scaleway Art. 28 onboarding (`#9853`), customer workspace data would be processed without an executed Art. 28 DPA/AVV.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Ruled `none` jointly by CTO (`T1` item 4) and CLO (`L5`) strictly for this `$0.00` offline Stage-0 spike PR because zero production runtime, production infra, credentials, personal data, or published legal surfaces are touched; parent `ADR-355`, Epic `#9842`, `#9773`, `#9853`, and any future Arm C unpark / live bare-metal provisioning PR remain locked at `single-user incident`.
- *Scope-out override:* `threshold: none, reason: Stage-0 Spike S11 modifies only quarantined offline test modules under apps/web-platform/test/s11-kvm-eu-iac-spike/ and internal knowledge-base docs (ADR-355 proposed + s11-kvm-eu-iac-results.md) with $0.00 spend, zero production/infra/legal edits, and zero personal data.`

## Observability

```yaml
liveness_signal:
  what: "S11 deterministic offline conformance verdict marker (S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A) and SHA-256 digest in knowledge-base/project/s11-kvm-eu-iac-results.md, verified continuously on every PR by offline Vitest suites under apps/web-platform/test/s11-kvm-eu-iac-spike/"
  cadence: "per-PR and on main push via CI web-platform unit project (future promoted Arm C host telemetry routes to Sentry cron monitors + Better Stack Logs boot-stage events, avoiding Better Stack's 10/10 uptime and 18/20 heartbeat cliffs)"
  alert_target: "GitHub Actions required checks (CI unit test failure / boundary-guard failure)"
  configured_in: "apps/web-platform/vitest.config.ts (unit project auto-includes test/**/*.test.ts)"

error_reporting:
  destination: "GitHub Actions CI check annotations and Vitest structured assertion output (zero live production runtime, so zero Sentry runtime DSN consumption in Stage 0)"
  fail_loud: "Non-zero exit code from Vitest Guard 1/Guard 2/evaluator suites or run-s11-offline.ts emitting explicit violated gate IDs (S11-1..S11-7) and rule IDs on stdout"

failure_modes:
  - mode: "Production code or non-S11 test imports apps/web-platform/test/s11-kvm-eu-iac-spike/ (quarantine breach)"
    detection: "Guard 1 boundary-guard.test.ts Scan 1 AST closure sweep fails CI with exact violating file and specifier"
    alert_route: "GitHub PR required check failure blocking merge"
  - mode: "IaC conformance blueprint drifts from repo hard rules (legacy R2 ID, isLuks inversion, missing replace_triggered_by, non-EU zone, or SSH provisioner)"
    detection: "Guard 2 iac-conformance.test.ts fails CI with exact rule violation code; r2-legacy-endpoint-shrink.test.ts and r2-state-move.test.sh catch any tracked .tf drift repo-wide"
    alert_route: "GitHub PR required check failure blocking merge"
  - mode: "Serialized S11 report leaks synthetic secret pattern or flips liveBaremetalBootVerified/armCUnparkBlocked prematurely"
    detection: "s11-evaluator.test.ts recursive CLO C2 redaction positive-control and fail-closed gate assertions fail CI"
    alert_route: "GitHub PR required check failure blocking merge"

logs:
  where: "CI job stdout/stderr and deterministic redacted JSON artifact printed by run-s11-offline.ts (no persistent host log sink created in Stage 0)"
  retention: "GitHub Actions log retention (90 days) and committed redacted design note in git history"

discoverability_test:
  command: "grep -o 'S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A' knowledge-base/project/s11-kvm-eu-iac-results.md"
  expected_output: "S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A"
```

## Encryption Posture

*(S11 creates zero live stores or network connections at `$0.00` spend; this declaration specifies the verified encryption posture enforced by S11's offline IaC conformance blueprint for parked Arm C unpark, strictly adhering to `ADR-140`, `ADR-119`, `ADR-343`, and `pqc-posture-defaults.md`.)*

```yaml
at_rest:
  - store: "s11_blueprint.scaleway_baremetal_nvme_luks (unprovisioned Stage-0 offline blueprint; local NVMe RAID1 cattle scratch)"
    mechanism: "luks"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts › renderScalewayCloudInit (pins cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 with three-arm blkid TYPE discriminator and /dev/mapper/kvm-data mount)"
    defends_against: "Physical drive seizure, RMA replacement, or chassis decommission recovery of residual microVM rootfs/scratch blocks on local NVMe"
    does_not_defend: "Compromised unlocked host root, leaked Doppler unlock token, or unencrypted root-disk leakage if a write path bypasses /mnt/kvm-data (#13173 write-path audit mandatory prior to personal data)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:stage-0-zero-spend-arm-c-parked-requires-pre-unpark-live-boot-conformance"
  - store: "s11_blueprint.r2_terraform_state (unprovisioned Stage-0 blueprint; Soleur account R2 bucket soleur-terraform-state)"
    mechanism: "provider-managed:Cloudflare R2 AES-256-GCM server-side encryption (https://developers.cloudflare.com/r2/reference/data-security/, retrieved 2026-12-31; location hint WEUR, Soleur account 66d4f93f...)"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts › renderScalewayMainTf (literal Soleur R2 endpoint 66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com; Cloudflare R2 Data Security attestation retrieved 2026-12-31)"
    defends_against: "Raw physical media read of Terraform state objects at Cloudflare R2 storage nodes"
    does_not_defend: "Compromised R2 API credentials or Terraform state readers accessing provider-minted sensitive attributes stored in terraform.tfstate"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:stage-0-zero-spend-unprovisioned-blueprint"

in_transit:
  - connection: "s11_blueprint.arm_c_baremetal -> hetzner_control_plane_and_doppler_r2 (unprovisioned Stage-0 blueprint)"
    enforced_at: "apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts › validateBaremetalIacBlueprint"
    tls: "TLS 1.3 with hybrid X25519MLKEM768 KEX where endpoint supports it, preserving classical TLS 1.2+ fallback for compatibility; OpenSSH diagnosis channel retains hybrid mlkem768x25519-sha256 with classical curve25519-sha256 fallback (ADR-343)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "ADR-343 Wave 4 ledger baseline (Cloudflare R2 & Tunnel endpoints verified X25519MLKEM768; Stage-0 blueprint pins TLS 1.3 hybrid-first without capping TLS 1.2; live Scaleway API KEX probe deferred until Arm C unparks)"
    does_not_defend: "Compromised endpoint credentials, rogue internal process on an unlocked host, or unpinned third-party API downgrade if certificate verification were disabled"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — S11 Quarantine & Zero-Production/Infra/Legal Leakage Guard (`boundary-guard.test.ts`)

**Property.** No production file, non-S11 test, production infra root, workflow, or legal file depends on `apps/web-platform/test/s11-kvm-eu-iac-spike/`, and no S11 module escapes its closed dependency/parent-hop/hygiene boundary (`<= 2` `..` hops, zero `server/`/`lib/`/sibling-spike/SDK imports, zero privileged exec calls, zero bare `terraform init` without `-backend=false`, zero literal legacy R2 account IDs).

**Assembly.** Structural chokepoints across `apps/web-platform/test/approval/source-scan.ts` (`codeTree`, `moduleEdges`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `overlay`) wrapped in `memoizedDiskReader`: (a) Scan 1 dynamically enumerates every file in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, and non-S11 `test/` suites and checks all static/dynamic/escaped/glob import edges against `test/s11-kvm-eu-iac-spike/`; (b) Scan 2 dynamically enumerates every file in `codeTree(APP_ROOT, "test/s11-kvm-eu-iac-spike")` and verifies transitive imports, chained `..` parent-hop depth (`<= 2`, matching `repo-wide-containment.test.ts`), absence of dynamically-assembled repo-root helper tokens / Claude SDK imports / bare `terraform init` without `-backend=false` / legacy R2 account ID or non-literal R2 host next to `backend "s3"`, absence of `web-1` host literals, and absence of process-spawn calls (`execFileSync`/`execFile`/`spawnSync`/`spawn`/`execSync`/`exec`) to `sudo`/`mount`/`cryptsetup` (anchoring on spawn callees so `iac-prototype.ts` cloud-init string templates do not false-positive); (c) anti-vacuity floors (`MIN_PROD_FILES_FLOOR >= 50`, `MIN_SPIKE_FILES_FLOOR >= 9`) assert the walk actually scanned real files. All forbidden needles in `boundary-guard.test.ts` are constructed dynamically from split strings at runtime so Guard 1 itself never trips `repo-wide-containment.test.ts`, `r2-p4-fence.test.sh` CZ, `bwrap-test-wrapper.test.ts`, or `r2-legacy-endpoint-shrink.test.ts`.

**Anchor.** External repo-wide CI gates (`plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, `plugins/soleur/test/r2-state-move.test.sh`, `plugins/soleur/test/r2-p4-fence.test.sh`, `apps/web-platform/test/repo-wide-containment.test.ts`, `apps/web-platform/test/bwrap-test-wrapper.test.ts`, and git merge-base diff checks against `origin/main`) independently verify the same quarantine boundaries outside this file.

**Threat model.** accidental drift (ordinary static/dynamic/re-exported/escaped imports, accidental parent-hop creep, accidental bare `terraform init` or legacy R2 literal; accepted residual: adversarial runtime string eval/codegen beyond `EVASIVE_LOADER_RE` is covered by code review).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Synthetic production file (`server/fake-consumer.ts`) imports `../test/s11-kvm-eu-iac-spike/s11-evaluator` (Scan 1 quarantine breach) | RED (`scan1-prod-imports-spike`) |
| 2 | Empty file list passed to scanner (targets Guard 1's own dispatch / anti-vacuity floor) | RED (`anti-vacuity-floor`) |
| 3 | Second S11 module added after a compliant first module importing `../../server/byok` (proves check inspects every member, not only the first) | RED (`scan2-forbidden-internal-import`) |
| 4 | S11 module adds a 3-hop parent literal (`../../../knowledge-base/foo`) or bare `terraform init` without `-backend=false` (precondition true — valid TS syntax inside spike — property violated) | RED (`scan2-parent-hop-escape` / `scan2-bare-terraform-init`) |
| 5 | Non-canonical compliant S11 module importing allowed `node:crypto` + `zod/v4` + sibling `./candidate-matrix` and invoking `terraform init -backend=false` (harness must-PASS check proving guard is not stub-reject-all) | PASS (0 violations) |

### Guard 2 — S11 Bare-Metal IaC Conformance & Anti-Vacuity Gate (`iac-conformance.test.ts`)

**Property.** The Scaleway Elastic Metal `EM-B220E-NVMe` blueprint passes every Soleur IaC hard-rule invariant while any single hard-rule violation (Hetzner Robot Rescue+SSH, legacy/missing R2 backend endpoint, non-EU zone, monthly commitment lock, missing `replace_triggered_by`, missing stock precondition, `isLuks`-inversion wipe bug, `doppler run` secret-inheritance leak, weak LUKS cipher, or missing `xtrace` exit-78 guard) drives `validateBaremetalIacBlueprint` RED.

**Assembly.** Every HCL file, `cloud-init.yml.tftpl`, and stock-preflight decision flows through two single structural entrypoints in `apps/web-platform/test/s11-kvm-eu-iac-spike/`: `validateBaremetalIacBlueprint(files)` in `iac-prototype.ts` (evaluating all synthesized HCL + cloud-init artifacts collectively, never stopping at the first file) and `evaluateScalewayStockResponse(input)` in `stock-preflight.ts`. Every check is registered in a typed `IAC_RULE_CHECKS` array with a `MIN_IAC_RULES_FLOOR = 12` assertion so a truncated check list fails immediately.

**Anchor.** `s11-evaluator.ts` consumes the live `validateBaremetalIacBlueprint` and `evaluateScalewayStockResponse` outputs directly to compute gates `S11-2`, `S11-3`, and `S11-4`, and `run-s11-offline.ts` binds the result into the SHA-256 conformance digest recorded in `knowledge-base/project/s11-kvm-eu-iac-results.md`.

**Threat model.** accidental drift (HCL/cloud-init template regressions, silent weakening of `blkid` or EU-pin checks, or vacuous rule lists; accepted residual: full live Scaleway API schema divergence beyond offline HCL validation is gated by `liveBaremetalBootVerified=false` and `armCUnparkBlocked=true` until pre-unpark live conformance runs).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace `blkid -o value -s TYPE` three-arm guard with `if ! cryptsetup isLuks "$DEV"; then cryptsetup luksFormat` (`ADR-119` wipe hazard) | RED (`luks-isluks-inversion`) |
| 2 | Pass empty blueprint file map `{}` or truncated check list `< MIN_IAC_RULES_FLOOR` (targets Guard 2's own dispatch / vacuity floor) | RED (`blueprint-empty` / `rule-floor-breach`) |
| 3 | Add a SECOND `scaleway_baremetal_server` resource or second zone entry (`us-east-1`) after a compliant EU first entry (`fr-par-1`) | RED (`eu-pin-violation`) |
| 4 | Keep `reinstall_on_config_changes = true` (precondition holds) while deleting `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` (Scaleway `cloud_init` non-reinstall trap) | RED (`immutable-redeploy-missing-replace-trigger`) |
| 5 | Inject `provisioner "remote-exec"` / Rescue SSH `installimage` (Hetzner Robot blueprint) or `doppler run` instead of `doppler secrets get --plain` or omit literal Soleur R2 endpoint / add `/*` inside `backend "s3"` | RED (`ssh-provisioner-forbidden` / `doppler-branch-inheritance-leak` / `r2-backend-noncompliant`) |
| 6 | Non-canonical compliant Scaleway blueprint targeting `nl-ams-1` (different valid EU zone + different compliant mapper label) | PASS (0 violations) |

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Operations (COO), Finance (CFO) *(Product: NONE — zero user-facing pages, components, or flows touched)*

### Engineering (CTO — Binding Rulings `T1`–`T4`, `2026-12-31`)

**Status:** reviewed (Rule interface)
**Assessment:**
- **T1 (Locked Pre-Run `S11-1..S11-7` Criteria):** Approved 7-gate `$0.00` pre-run suite in `ADR-355` with four tightenings: live verified `AX42` price (`EUR 99.00/mo + EUR 49` setup; `ADR-355` `EUR 97.30/mo`), Scaleway `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }` (because `reinstall_on_config_changes = true` does not reinstall on `cloud_init` changes), `ADR-119` §(f)–(g) `blkid` + Doppler branch-inheritance disclosure + Class A LUKS2 512-bit / hybrid PQC KEX, and `brand_survival_threshold: none` for S11 PR (`single-user incident` locked on any unpark PR).
- **T2 (Quarantine Placement):** Strictly `apps/web-platform/test/s11-kvm-eu-iac-spike/` with `os.tmpdir()` HCL synthesis (zero `apps/web-platform/infra/`, `infra/`, tracked `*.tf`, or `.pr-plan-skip` files; runtime-assembled negative R2 host strings).
- **T3 (Go/No-Go Architecture Verdict):** `NO-GO` Hetzner Robot `AX42` under current IaC rules; `CONDITIONAL GO (PARKED)` Scaleway `EM-B220E-NVMe` (sole rule-compliant EU KVM bare-metal path, parked behind 4 non-waivable unpark gates); `PRIMARY: STAY ON ARM A (gVisor on Hetzner Cloud)`.
- **T4 (`#9866` Disposition):** `Closes #9866` on `$0.00` `7/7` pass while keeping `ADR-355` `status: proposed`, `#9842`/`#9854`/`#9773`/`#14404`/`#9853` OPEN, and `liveBaremetalBootVerified=false` / `armCUnparkBlocked=true` explicitly recorded.

### Legal (CLO — Internal v1 Rulings `L1`–`L6` & Conditions `S11-CLO-C1`–`S11-CLO-C6`, `2026-12-31`)

**Status:** reviewed
**Assessment:**
- **L1 (`QUARANTINED / ZERO-TRIGGER`):** Zero personal data, zero live servers, zero WAN customer egress, zero edits to `docs/legal/**`, Eleventy mirrors, `knowledge-base/legal/**`, `LEGAL_DOC_SHAS`, `TC_VERSION` (`2.6.2`), or `scripts/encryption-posture-ledger.json`; `disclosed_as: "not-publicly-claimed"`; CLO C2 recursive redaction on synthesized-only fixtures; anchor-only citations; `#9853` & `D7-G1-AVV` stay OPEN.
- **L2 (Hetzner Cloud vs. Robot `D7-G1-AVV`):** Cloud covered by `2026-03-19` Cloud Console AVV; Robot is same entity (`Hetzner Online GmbH`, EU-only) but Robot coverage is UNVERIFIED on file (`D7-G1-AVV`) and requires written verification/addendum, scope-note updates, conservative 30-day notice if active DPAs exist and DCs/TOMs widen, and `#13173` local-NVMe write-path verification before any personal data.
- **L3 (Scaleway Elastic Metal):** Net-new Art. 28 sub-processor (`Scaleway SAS`); blocked on 6 pre-personal-data gates (`#9853`, MSA/DPA, sub-processor chain/Chapter V check, 30-day advance notice, atomic lockstep legal updates, DPIA/TOM extension, CLO attestation).
- **L4 (Hyperscalers):** Net-new Art. 28 sub-processor AND US-parented Chapter V importer (DPF + EU SCCs Modules 2/3 + TIA + all L3 gates).
- **L5–L6:** `brand_survival_threshold: none` (explicit Stage-0 scope-out) for S11 PR only; `ADR-355` / `#9842` / `#9773` / `#9853` remain `single-user incident`; `#9853` remains OPEN.

### Operations (COO) & Finance (CFO — `2026-12-31`)

**Status:** reviewed
**Assessment:**
- Independently recomputed `expenses.md` Fixed Platform Infrastructure COGS = **`$414.59/mo`** (all-in fixed + R&D floor `>=$1,454.30/mo`), Stage-0 cumulative sandbox spend = **`~$0.21`** (`<=$0.211` VAT-incl., `4.2%` of `#14941` `$5.00` cap, `ZERO_ORPHANS_OK`).
- S11 incurs **`$0.00`** incremental spend and **zero** `expenses.md` edits (`#6453` phantom-row discipline; Kill-Switches `K1`–`K4` PASS).
- Confirmed Arm A (`1× cpx32`, `$39.58/mo` VAT-incl.) dominates at `N=1..5` (`6.6%`/`2.2%` of `$599` anchor; `$0` setup; lowest ops labor). Reconciled `AX42` live catalog (`EUR 99.00/mo + EUR 49` setup) / `ADR-355` (`EUR 97.30/mo = $105.08/mo` net @ 1.08 FX) vs. Scaleway `EM-B220E-NVMe` (`EUR 119.99/mo + EUR 119.99` commitment = `$168.47/mo` VAT-incl. 12-mo amortized; hourly `EUR 0.333/hr` viable only for `<140h` disposable tests) vs. hyperscalers (`$400–600+/mo`, disqualified).
- Flagged Better Stack headroom cliffs (`10/10` uptime, `18/20` heartbeats): any future Arm C monitoring MUST route to Sentry cron monitors (`+$0.78/mo`). Locked 4 sequential unpark gates (`P1`–`P4`) before any future bare-metal spend.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #9866] Can a KVM-capable EU node be provisioned reproducibly within our infrastructure rules (hr-all-infrastructure-provisioning-servers, hr-fresh-host-provisioning-reachable-from-terraform-apply, hr-prod-host-config-change-immutable-redeploy, no SSH fallback)?" | Phase 2 (`iac-prototype.ts`, `iac-conformance.test.ts`), Phase 3 (`s11-kvm-eu-iac-results.md`), `ADR-355` `S11-2`/`S11-3` | mapped |
| 2 | "[issue #9866] Verify `/dev/kvm` and CPU virtualization flags on candidate hosts from rescue/boot: Hetzner Robot AX42 first; Scaleway Elastic Metal EM-B220E as the alternative. (Hetzner Cloud: vendor FAQ says VMs are not possible. AWS/GCP/Azure nested virt works but costs about 4-5x and carries a performance penalty; not a candidate unless the others fail.)" | Phase 2 (`candidate-matrix.ts`, `kvm-substrate-probe.ts`), `S11-1` (primary-source candidate verification + local `/dev/kvm` substrate check; live paid bare-metal boot gated on Arm C unpark + spend auth per `$0.00` brief & CTO T2/T4) | mapped |
| 3 | "[issue #9866] Prototype the provisioning path for Robot: order/boot/rescue through the community Terraform provider (gen0sec/hetzner-robot v0.1.0, imported by no one) or the Robot API directly, `installimage` for the OS, first-boot configuration without a documented cloud-init, LUKS/Doppler bootstrap, vSwitch to the Cloud Network (eu-central only). Decide how this satisfies the fresh-host readiness gate and immutable redeploy." | Phase 2 (`iac-prototype.ts` Robot diagnostic comparison + Scaleway rule-compliant prototype, `iac-conformance.test.ts`), Phase 3 (`s11-kvm-eu-iac-results.md`), `S11-3`/`S11-4` | mapped |
| 4 | "[issue #9866] A new Terraform root needs the every-root guards (hr-every-new-terraform-root-must-include-an); state whether the EU-pin and per-DC stock probes have a Robot equivalent." | Phase 2 (`iac-prototype.ts`, `stock-preflight.ts`, Guard 2), `## Infrastructure (IaC)`, `S11-2`/`S11-3` | mapped |
| 5 | "[issue #9866] If a second provider is chosen: new Art. 28 sub-processor entry, DPA, and TOM annex update (see the legal task #9853). Hetzner stays on the existing signed DPA." | CLO Rulings `L1`–`L6` (correcting Robot `D7-G1-AVV` nuance vs. Scaleway net-new sub-processor), `candidate-matrix.ts`, `s11-evaluator.ts`, `s11-kvm-eu-iac-results.md`, `ADR-355` Legal Addendum (`S11-5`, zero edits to `docs/legal/**`/`knowledge-base/legal/**`) | mapped |
| 6 | "[issue #9866] Deliverable: Provisioning design note + go/no-go for ADR and S1b." | Phase 3 (`knowledge-base/project/s11-kvm-eu-iac-results.md` + `ADR-355` append-only verdict), `S11-5`/`S11-7` | mapped |
| 7 | "[brief] Execute Stage-0 Spike S11 (#9866: KVM-capable EU node verification and bare-metal IaC path) under Epic #9842 and ADR-355 at $0.00 incremental spend. Preserve ADR-355 at status: proposed and keep #9842, #9854, #9773, #14404, and #9853 OPEN (zero close references to them)." | Phase 1–3, `S11-6`/`S11-7`, CTO T4 (`Closes #9866` only), CLO `S11-CLO-C1`–`C6`, CFO `K1`–`K4` | mapped |
| 8 | "[brief] Produce a rigorous, machine-verifiable $0.00 S11 design note, quarantined offline verification/IaC-conformance harness (tests + evaluator), and append-only ADR-355 locked pre-run criteria + results + go/no-go verdict for ADR-355 and parked Arm C / S1b." | Phase 1 (`ADR-355` pre-run criteria), Phase 2 (`apps/web-platform/test/s11-kvm-eu-iac-spike/*`), Phase 3 (`s11-kvm-eu-iac-results.md` + `ADR-355` results & verdict) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` | asks 6–8 ("append-only ADR-355 locked pre-run criteria + results + go/no-go verdict for ADR-355 and parked Arm C / S1b") | asked |
| `knowledge-base/project/s11-kvm-eu-iac-results.md` | asks 6, 8 ("rigorous, machine-verifiable $0.00 S11 design note", "Provisioning design note + go/no-go for ADR and S1b") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/candidate-matrix.ts` | asks 2, 5, 8 ("Evaluate Hetzner Robot AX42 vs. Scaleway Elastic Metal EM-B220E vs. Hetzner Cloud vs. hyperscaler nested virt", "Art. 28 sub-processor/DPA posture") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/kvm-substrate-probe.ts` | ask 2 ("Verify `/dev/kvm` and CPU virtualization flags" + CTO T1/T2 local `/dev/kvm` check) | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts` | asks 1, 3, 4, 8 ("Prototype the provisioning path", "every-root guards", "quarantined offline verification/IaC-conformance harness") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/stock-preflight.ts` | ask 4 ("state whether the EU-pin and per-DC stock probes have a Robot equivalent") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/s11-evaluator.ts` | ask 8 ("quarantined offline verification/IaC-conformance harness (tests + evaluator)") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/run-s11-offline.ts` | ask 8 ("machine-verifiable $0.00 S11 design note, quarantined offline verification/IaC-conformance harness") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/boundary-guard.test.ts` | — | inferred — justification: enforces Stage-0 quarantine contract (`0` prod/infra/legal leaks) and repo-wide CI invariants (`r2-legacy-endpoint-shrink`, `r2-p4-fence`, `repo-wide-containment`, `bwrap-test-wrapper`) matching all 11 sibling Stage-0 spikes |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/iac-conformance.test.ts` | ask 8 ("quarantined offline verification/IaC-conformance harness (tests + evaluator)") | asked |
| `apps/web-platform/test/s11-kvm-eu-iac-spike/s11-evaluator.test.ts` | ask 8 ("quarantined offline verification/IaC-conformance harness (tests + evaluator)") | asked |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 11 | Estimated changed lines: ~1,900 (code + tests + design note + `ADR-355` addendum — over the 800-line advisory threshold due to self-contained offline HCL/cloud-init templates, mutation-matrix tests, and the comprehensive provisioning design note)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — despite > 800 estimated lines, all 11 files belong to one atomic, zero-prod-blast-radius Stage-0 spike (`#9866`) following the exact single-PR pattern of sibling Stage-0 spikes S4–S10 (`s9-warm-pool-luks-spike`, `s10-session-resume-spike`, `s0-cpx32-conformance-spike`), where splitting the evaluator from its design note and `ADR-355` verdict would leave orphaned unverified spike artifacts on `main`.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (`S11-1` Pre-Run Criteria Locked Before Execution):** `ADR-355-tenant-sandboxed-executor-topology.md` receives an append-only `#### Spike S11 (#9866) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-31, Items T1–T4)` table (`S11-1..S11-7`) committed prior to S11 harness implementation/execution, preserving `status: proposed` and all existing S0–S10 rows verbatim.
- [ ] **AC-2 (`S11-1` Primary-Source Candidate Matrix & Local `/dev/kvm` Probe):** `candidate-matrix.ts` + `kvm-substrate-probe.ts` accurately encode all 4 compute options (Hetzner Robot `AX42` at live `EUR 99.00/mo + EUR 49` setup / `ADR-355` `EUR 97.30/mo`, Scaleway `EM-B220E-NVMe` at `EUR 0.333/hr` zero-commitment or `EUR 119.99/mo + EUR 119.99` commitment, Hetzner Cloud `cpx32` no `/dev/kvm`, hyperscalers 4–5x + US Chapter V) and probe local `/dev/kvm` & CPU flags read-only without failing on KVM-less CI runners.
- [ ] **AC-3 (`S11-2`/`S11-3` Offline IaC Prototype & Hard-Rule Conformance):** `iac-prototype.ts` synthesizes both the compliant Scaleway `EM-B220E-NVMe` HCL/`cloud-init` blueprint and the non-compliant Hetzner Robot Rescue+SSH+`installimage`+vSwitch `MTU 1400` blueprint in `os.tmpdir()`; `validateBaremetalIacBlueprint` passes the Scaleway blueprint (`0` violations) and fails the Robot blueprint on `hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-prod-host-config-change-immutable-redeploy`, and `hr-no-ssh-fallback-in-runbooks`.
- [ ] **AC-4 (`S11-3`/`S11-4` Scaleway `cloud_init` Immutable Redeploy, EU-Pin, Stock Preflight, & `ADR-119` LUKS2/Doppler):** `iac-prototype.ts` + `stock-preflight.ts` enforce `lifecycle { replace_triggered_by = [terraform_data.cloud_init_hash] }`, `data.scaleway_baremetal_offer.stock != "empty"` precondition, EU-only `validation {}` (`fr-par-1/2`, `nl-ams-1/2`, `pl-waw-2`), hourly-only `subscription_period`, Soleur literal R2 backend (`66d4f93f...`, `use_lockfile = false`, zero `/*`), `ADR-119` three-arm `blkid -o value -s TYPE` guard (rejecting `isLuks`-inversion), Class A LUKS2 `aes-xts-plain64 --key-size 512`, `doppler secrets get --plain` single-key read (rejecting `doppler run`/`secrets download`), `chattr +i`, `xtrace` exit `78`, hybrid PQC-compatible TLS/SSH, and 4-class fail-closed stock-preflight taxonomy (`stock | config | unreachable | malformed`).
- [ ] **AC-5 (`S11-5` Deterministic Evaluator, CLO Legal Matrix, & COO/CFO Economics):** `s11-evaluator.ts` evaluates `S11-1..S11-7`, hard-codes `liveBaremetalBootVerified: false` and `armCUnparkBlocked: true` for `$0.00` runs, applies CLO C2 recursive redaction across nested objects/arrays/strings (proven with planted positive controls), pins `disclosed_as: "not-publicly-claimed"`, and emits deterministic verdict `S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A` with SHA-256 digest.
- [ ] **AC-6 (`S11-7` Design Note & Append-Only `ADR-355` Verdict):** `knowledge-base/project/s11-kvm-eu-iac-results.md` and the append-only `ADR-355` S11 addendum + CLO Legal Governance Addendum (`L1`–`L6`) + `Stage-0 Spike Status Summary` row are committed with zero line-number citations on legal records, exact vetted CLO wording, COO/CFO `expenses.md`-recomputed `$414.59/mo` baseline + CTS table, and explicit `Closes #9866` only (zero close references to `#9842`, `#9854`, `#9773`, `#14404`, or `#9853`).

### Non-Functional Requirements

- [ ] **NFR-1 (Quarantine & Zero Blast Radius):** Zero edits to `apps/web-platform/{server,lib,app,infra}/`, `infra/`, `.github/workflows/`, `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `knowledge-base/legal/**`, `knowledge-base/operations/expenses.md`, `apps/web-platform/test/helpers/real-sdk-files.ts`, or `apps/web-platform/test/repo-wide-suites.ts`; zero tracked `*.tf` or `.pr-plan-skip` files added anywhere under `apps/` or `infra/`.
- [ ] **NFR-2 (NFR Register Assessment):** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` (`NFR-011`, `NFR-014`, `NFR-016`, `NFR-024`, `NFR-026`, `NFR-027`, `NFR-034`, `NFR-036`): zero production NFR statuses change in Stage 0; S11 design note maps future Arm C unpark requirements onto `NFR-026` (TLS 1.3 hybrid KEX / WireGuard), `NFR-027` (`ADR-119` LUKS2 local NVMe + `#13173` write-path audit), and `NFR-014` (Doppler single-key / separate project).
- [ ] **NFR-3 (Offline CI Determinism & Performance):** Targeted Vitest suite (`cd apps/web-platform && npm run test:ci -- test/s11-kvm-eu-iac-spike/`) passes 100% offline at `$0.00` spend in `< 10 s` with zero WAN calls, zero root privileges, and zero lingering `os.tmpdir()` scratch directories.

### Quality Gates

- [ ] **QG-1 (Guard 1 & Guard 2 Mutation Matrices):** `boundary-guard.test.ts` (>= 5 rows incl. dispatch floor + non-canonical PASS) and `iac-conformance.test.ts` (>= 10 RED mutation rows + non-canonical PASS) pass 100%.
- [ ] **QG-2 (Repo-Wide Gate Parity):** All affected repo-wide gates pass without modification:
  - `cd apps/web-platform && ./node_modules/.bin/eslint test/s11-kvm-eu-iac-spike/ --max-warnings 0`
  - `cd apps/web-platform && npm run test:ci -- test/s11-kvm-eu-iac-spike/ test/repo-wide-containment.test.ts test/bwrap-test-wrapper.test.ts test/eslint-config.test.ts`
  - `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`
  - `bash plugins/soleur/test/r2-state-move.test.sh` (or targeted Guard 3 check)
  - `bash plugins/soleur/test/r2-p4-fence.test.sh` (or targeted CZ check)
  - `bash plugins/soleur/test/infra-validation-detect.test.sh`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `bash scripts/pqc-public-claim-guard.test.sh`
  - `cd apps/web-platform && NODE_OPTIONS="--max-old-space-size=4096" ./node_modules/.bin/tsc --noEmit --incremental false`
- [ ] **QG-3 (Code Review & Compound):** Multi-agent review (`soleur:review`) and `soleur:compound` complete before shipping.

## Test Scenarios

- **TS-1 (`unit` — `boundary-guard.test.ts`):** Given the live `apps/web-platform` source tree, when Guard 1 runs Scan 1 + Scan 2 + all 5 mutation-matrix rows (production import of S11, empty file-list vacuity floor, second S11 file importing `../../server/byok`, 3-hop parent escape / bare `terraform init`, and non-canonical compliant S11 module), then the live tree passes with `0` violations, all 4 RED rows fail with their exact expected codes, and the non-canonical row passes.
- **TS-2 (`unit` — `iac-conformance.test.ts`):** Given synthesized Scaleway `EM-B220E-NVMe` HCL + `cloud-init.yml.tftpl` and Hetzner Robot `AX42` Rescue+`installimage`+vSwitch blueprints in `os.tmpdir()`, when `validateBaremetalIacBlueprint` executes, then Scaleway passes `0` violations (and `terraform fmt -check` passes when `terraform` is installed), Hetzner Robot fails with exact IaC-rule violation codes (`ssh-provisioner-forbidden`, `no-official-registry-provider`, `no-native-cloud-init`, `non-atomic-replace-setup-fee`), and all 10+ mutation rows (`isLuks` inversion, empty blueprint, second non-EU zone `us-east-1`, dropped `replace_triggered_by`, dropped stock precondition, `doppler run` inheritance leak, legacy R2 ID, `/*` inside `backend "s3"`, missing `xtrace` exit-78, weak LUKS `--key-size 256`) drive the validator RED while a non-canonical `nl-ams-1` Scaleway blueprint passes.
- **TS-3 (`unit` — `iac-conformance.test.ts`):** Given hermetic synthesized Scaleway bare-metal offer API responses (`available`, `low` on create vs. `low` on `-replace`, `empty`, unknown offer, non-EU zone `us-east-1`, unpinned base URL, malformed JSON, network error), when `evaluateScalewayStockResponse` runs, then each maps deterministically to the 4-class fail-closed taxonomy (`ORDERABLE`, `LOW_STOCK_BLOCK_REPLACE`, `stock`, `config`, `malformed`, `unreachable`).
- **TS-4 (`unit` — `s11-evaluator.test.ts`):** Given a complete `$0.00` S11 measurement payload, when `evaluateS11Spike` and `serializeS11Report` run, then all 7 gates (`S11-1..S11-7`) evaluate deterministically to `NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A`, `liveBaremetalBootVerified` is strictly `false`, `armCUnparkBlocked` is strictly `true`, `disclosed_as` is strictly `"not-publicly-claimed"`, and CLO C2 recursive redaction scrubs planted synthetic tokens, PEM keys, emails, and IPv4/IPv6 addresses across nested objects/arrays while a positive control proves the scanner catches unredacted fixtures.
- **TS-5 (`integration` — `run-s11-offline.ts`):** Given the local Linux host, when `run-s11-offline.ts` executes end-to-end with zero network calls and `$0.00` spend, then it probes local `/dev/kvm` & CPU flags read-only, runs synthesized blueprint validation + optional `terraform fmt -check` in `os.tmpdir()`, removes all temporary directories cleanly (`0` scratch leftovers), and prints the redacted `s11.kvm-iac.v1` JSON + deterministic `S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A` SHA-256 line.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| **Adopt Hetzner Robot `AX42` with an `ADR-120`-style SSH/Rescue waiver for production** | Violates `hr-all-infrastructure-provisioning-servers`, `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-prod-host-config-change-immutable-redeploy`, and `hr-no-ssh-fallback-in-runbooks`; `ADR-120` explicitly limits its waiver to `<= 1-week` operator R&D dogfood; `gen0sec/hetzner-robot` is unpublished on the Terraform Registry; `EUR 49` setup fee penalizes immutable replace; `D7-G1-AVV` unverified. |
| **Create a parked Terraform root under `infra/stage0-s11-kvm-baremetal/` with `.pr-plan-skip`** | Triggers 11+ repo-wide registries (`r2-state-move.test.sh` Guard 3, `infra-validation-detect.test.sh`, `infra-validation.yml`) and recurring lockfile/CI maintenance for a parked fallback arm with `$0.00` spend (rejected by CTO T2). |
| **Order a paid live bare-metal server (`AX42` or `EM-B220E`) in Stage 0** | Violates S11's `$0.00` cap and CFO Kill-Switch `K1`/`K3` with zero value of information because Stage-1 Arm A (`cpx32` + `runsc`) is already selected and live-verified. Live boot/destroy conformance is properly locked as a non-waivable pre-unpark gate if Arm C ever unparks. |
| **Adopt hyperscaler nested virtualization (AWS/GCP/Azure)** | 4–5x cost (`~$400–600+/mo`, breaching `<40%` CTS even at `$1,000/mo` anchor), double-VM-exit nested-virt overhead compounding S1b file-I/O latency, and US-parented Chapter V importer + net-new Art. 28 sub-processor (`#9853`). |
| **Prose-only design note without offline conformance harness & Guard Contracts** | Unverified prose drifts immediately (as proved by stale `AX42` pricing and Scaleway `reinstall_on_config_changes` assumptions caught during planning) and breaks parity with sibling Stage-0 spikes S0–S10. |

## Dependencies & Risks

- **Risk 1 (Offline HCL vs. live Scaleway API drift):** Synthesizing HCL in `os.tmpdir()` without live provider schema download does not prove runtime Scaleway API behavior. *Mitigation:* Hard-code `liveBaremetalBootVerified: false` and `armCUnparkBlocked: true` in `s11-evaluator.ts` and lock live paid boot/destroy conformance as non-waivable Gate P1–P4 before any Arm C unpark.
- **Risk 2 (Repo-wide Terraform / Vitest containment guards):** `r2-legacy-endpoint-shrink.test.ts`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `repo-wide-containment.test.ts`, and `bwrap-test-wrapper.test.ts` scan `apps/web-platform/test/` files aggressively. *Mitigation:* Zero committed `*.tf` or `.pr-plan-skip` files, runtime-assembled negative R2 host strings, `-backend=false` on every `terraform init` string, `<= 2` `..` parent hops, zero Claude SDK references, and running all 5 repo-wide guards in Phase 2 verification.
- **Risk 3 (High host CPU load from sibling sessions):** Running full repo test suites locally contends heavily on CPU. *Mitigation:* Run only targeted Vitest and affected repo-wide guard tests locally; rely on CI required checks for the full repo suite.
- **Risk 4 (Deferred Arm C unpark tracking):** Live paid bare-metal boot/destroy conformance, Scaleway Art. 28 sub-processor onboarding (`#9853`), and `D7-G1-AVV` remain explicitly tracked under open `#9854`, `#9842`, and `#9853` — zero silent deferrals.

## References

- Issue `#9866` (Stage-0 Spike S11 — closes on `$0.00` completion per CTO T4)
- Related open issues (MUST stay OPEN, zero close refs): `#9842`, `#9854`, `#9773`, `#14404`, `#9853`
- `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`)
- `knowledge-base/engineering/architecture/decisions/ADR-120-robot-gpu-dogfood-outside-cloud-tf.md`
- `knowledge-base/engineering/architecture/decisions/ADR-119-luks-at-rest-for-the-live-workspaces-volume.md`
- `knowledge-base/project/s1b-kata-canary-spike-results.md`
- `knowledge-base/project/s0-s2-cpx32-conformance-results.md`
- `knowledge-base/project/s10-session-resume-results.md`
- `knowledge-base/project/specs/feat-one-shot-9866-s11-kvm-eu-iac/decision-challenges.md`
- `knowledge-base/project/specs/feat-one-shot-9866-s11-kvm-eu-iac/tasks.md`
