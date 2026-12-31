---
title: "Stage-0 Bundled S2 Phase B + S0 (Arm A vs. Arm B) EU Hetzner cpx32 Conformance Results & CTO Ruling"
date: 2026-12-31
status: complete
issues: ["#9844", "#9859", "#14941", "#9854", "#9842", "#9773", "#14404"]
adr: ADR-355
---

# Stage-0 Bundled S2 Phase B + S0 (Arm A vs. Arm B) EU Hetzner `cpx32` Conformance Results & CTO Ruling

**Verdict (Ruled by CTO agent, 2026-12-31, Items T1–T4):**
- **S2 Phase B (`#9844`):** **CONDITIONAL PASS / ACCEPTED (closing `#9844`)** — preserving the verbatim raw runner evaluation **`FAIL (runsc_git_clone_ratio_exceeds_6x)`** (`1,281.71 ms / 169.53 ms = 7.56x` raw; `~6.83x` cold-start-adjusted) with zero retroactive threshold edits, because absolute `p95` (`1,281.71 ms`) cleared the `2,000 ms` UX ceiling by **35.9% (`718 ms` headroom)** and outperformed local `S2-4` (`1,936.4 ms`) by `1.51x`, every other live `hel1` `cpx32` gate (`coldStartP95=123.87 ms`, `S0-OC 465/312 MiB` clean under `MemoryMax=1024M`, `256M` OOM clean kill, `S2-8` `uds-native` `p50=0 ms / incP95=0 ms / brokeredP95=1 ms / 0 drops / CUT_SHORT RST`, `S5` host `inet OUTPUT` nftables, `S6` pre-LUKS two-tenant parity) passed decisively, and the four uninstrumented target-substrate checks (`D7-14-A..D`) are locked as non-waivable Stage-1 canary gates. **Persistent pure-JS `uds-native` bridge (`uds-bridge.cjs`) is locked mandatory for Stage 1** (`socat` retired).
- **S0 (`#9859`):** **ARM A SELECTED FOR STAGE 1 (closing `#9859`)** — **`bespoke supervisor + pinned runsc release-20261226.0 --platform=systrap --directfs=true --overlay2=root:self` in `ADR-161` system-bus scopes + `uds-native` persistent bridge**. **Arm B** (`k3s v1.35.12+k3s1 + containerd-shim-runsc-v1 + agent-sandbox v1.0.15 + gVisor RuntimeClass`) booted cleanly in `106.44 s` at **`762.51 MiB` idle control-plane RSS**, failed the `S0-6` 12-month TCO threshold (`EUR 6,180/yr` vs. `<= EUR 2,193/yr` bar; leaving only `322 MiB` headroom above the `5,120 MiB` slice cap on empirical `7,741 MiB` RAM), and remains pre-validated as a future Stage-2 (`32 GiB` dedicated fleet, `> 100` concurrent sessions) option behind a runtime-neutral `SandboxRuntimeBackend` (gated on a dedicated `WarmPool` `SandboxClaim` `p95 <= 1,500 ms` + `ADR-119` LUKS mount check prior to cutover).
- **Spend Authorization (`#14941`):** **CLOSED** — cumulative live spend across all 3 runs is **`~$0.21 USD` (`<= $0.211 USD` upper bound, exact `$0.2108`) VAT-incl.** against the `$5.00 USD` hard NTE cap, with 6-endpoint **`ZERO_ORPHANS_OK endpoints_checked=6 surviving_resources=0`** confirmed on every run and `knowledge-base/operations/expenses.md` reconciled to `retired`.
- **`ADR-355` Status Discipline:** `ADR-355` remains **`status: proposed`** and `#9854`, `#9842`, `#9773`, `#14404`, `#9851`, `#9852`, `#9853`, `#9865`, `#9866`, `#9867`, `#14774` remain **OPEN** until `#9854` finalizes across Stage-0 technical + legal records.

---

## 1. Execution Provenance, Spend, & Zero-Orphan Teardown Audit

All live runs executed zero-SSH on disposable EU Hetzner Cloud `hel1` `cpx32` (`4 vCPU / 8 GiB`, `ubuntu-26.04`) via `.github/workflows/stage0-cpx32-conformance.yml` (`web-platform-infra-apply` operator approval gate for create, unattended `infra-privileged` `if: always()` teardown + 6-endpoint paginated readback):

| Run | Workflow Run ID | Commit SHA | Outcome | Host Runtime | Worst-Case Spend (VAT-incl. USD) | 6-Endpoint Teardown Receipt |
|---|---|---|---|---|---|---|
| 1 | `52724457907` | `f706d23f94` | Safe-aborted pre-apply (plan-shape `public_net` computed fields; fixed in PR #14992) | `0 min` (no VM created) | `$0.00` | `ZERO_ORPHANS_OK endpoints_checked=6 surviving_resources=0` |
| 2 | `52792276553` | `0d7162d2cb` | Provisioned cleanly; `cloud-init.sh` self-shredded `$0` at startup (fixed in PR #15023); poll timed out at 75 min triggering automatic teardown | `~80 min` (`16:33Z`–`17:53Z`, `2` billed hrs) | `<= $0.1405` | `ZERO_ORPHANS_OK endpoints_checked=6 surviving_resources=0` (`job 163455824764`) |
| 3 | **`52849563741`** | **`ab7a8c9b2169bcb4657eea9904f6ff09231af9be`** | **All 5 empirical stages ran cleanly (`09:22:09Z`–`09:28:52Z`)**; raw runner exited non-zero solely on `runsc_git_clone_ratio_exceeds_6x` | **`~6m 43s`** (`1` billed hr) | **`<= $0.0703`** | **`ZERO_ORPHANS_OK endpoints_checked=6 surviving_resources=0`** (`job 163902219181`, `09:28:49Z`) |
| **Total** | — | — | **3/3 zero-orphan verified** | **3 billed hrs** | **`<= $0.211 USD` (`~$0.21`, exact `$0.2108`; `4.2%` of `$5.00` cap)** | **0 surviving resources across all 6 Hetzner endpoints** |

---

## 2. Verbatim Live Better Stack ClickHouse Dataset (`run_id=52849563741`)

Source: Better Stack Logs source `2457081` (`t520508_soleur_inngest_vector_prd_3_logs`), host `soleur-stage0-cpx32-52849563741`, commit `ab7a8c9b2169bcb4657eea9904f6ff09231af9be`, queried `2026-12-31T09:29Z`:

| Timestamp (UTC) | Stage | Verbatim Payload (`message` / `message_json`) |
|---|---|---|
| `09:23:25.402506` | `start` | `status=started repo_sha=ab7a8c9b2169bcb4657eea9904f6ff09231af9be` |
| `09:24:42.543654` | `baseline` | `{"cpus":4,"fsMagicHex":"0xef53","k3sInstalledBeforeStage":false,"kernelRelease":"7.0.0-56-generic","nativeGitCloneP50Ms":157.99,"nativeGitCloneP95Ms":169.53,"status":"ok","totalMemMiB":7741}` |
| `09:24:59.693060` | `arm_a_s2` | `{"coldStartMaxMs":123.87,"coldStartP95Ms":123.87,"hostPersistenceVerified":true,"oom256mCleanKill":true,"preK3sConfirmed":true,"runscGitCloneP50Ms":1179.02,"runscGitCloneP95Ms":1281.71,"s0OcClean":true,"s0OcEnvelopeMode":"synthetic_s0_oc_rss_envelope","s0OcPeakRssMiB":465,"s0OcSteadyRssMiB":312,"status":"ok","streamingUdsNative":{"brokeredP95Ms":1,"cutShortRstPropagated":true,"deltasMeasured":250,"drops":0,"incrementalP95Ms":0,"p50Ms":0,"sampleMemoryDisabled":true,"transport":"uds-native"}}` |
| `09:25:01.300884` | `s5_nftables` | `{"blockedImds":true,"blockedIpv6LinkLocal":true,"blockedRfc1918":true,"hostAllowlistedOutputOk":true,"nftCountersVerified":true,"status":"ok","tableCreatedAndFlushed":true}` |
| `09:25:01.470339` | `s6_parity` | `{"canaryLeaks":0,"deviceNodesBlocked":true,"inner_bwrap_disabled":true,"positiveControlFound":true,"preK3sConfirmed":true,"stage0_pre_luks_cpx32_parity":true,"status":"ok"}` |
| `09:26:47.942359` | `arm_b_k3s` | `{"agentSandboxVersion":"v1.0.15","bringupSeconds":106.44,"idleControlPlaneRssMiB":762.51,"k3sVersion":"v1.35.12+k3s1","runtimeClass":"gvisor","status":"ok"}` |
| `09:26:48.127811` | `checkpoint` | `status=failed reason=emit_stage_failed_summary` *(caused by `summary.status="failed"` under prior `emit_checkpoint_json` `status=="ok"` check; fixed offline per CTO T3)* |
| `09:26:48.316982` | `benchmark` | `status=failed reason=bundled_runner_nonzero detail=... error: timed out waiting for the condition on pods/stage0-gvisor-smoke stage0-cpx32 runner fatal: Stage-0 bundled evaluation failed gates: runsc_git_clone_ratio_exceeds_6x` *(note: `kubectl wait --for=condition=Ready ... \|\| true` timed out only because `busybox -- uname -a` exited `Succeeded` immediately; `arm-b-k3s-setup.sh` verified `gvisor`/`4.19` in pod logs and exited `0`)* |

---

## 3. Pre-Run Gate Scoreboard (Verbatim Raw Result vs. CTO T1–T2 Disposition)

### S2 Phase B (`#9844`) + Carried-Forward S5 & S6 on Live `hel1` `cpx32`

| Gate | Metric | Measured (`52849563741`) | Pre-Run Locked Threshold | Raw Runner Verdict | CTO Disposition |
|---|---|---|---|---|---|
| **Baseline** | Host & NVMe `ext4` baseline | `4 vCPU / 7,741 MiB`, `7.0.0-56-generic`, `ext4 (0xef53)`, `k3sInstalledBeforeStage=false`, native `git clone` `p50=157.99 ms`, `p95=169.53 ms` | Non-RAM `ext4`, pre-k3s | **PASS** | **PASS** |
| **S2-7 (Cold start)** | `runsc release-20261226.0` (`systrap --directfs=true`) in `systemd-run --scope` | **`p95=123.87 ms`**, **`max=123.87 ms`** | `p95 <= 1,500 ms`, `max <= 3,000 ms` | **PASS** (`12.1x` headroom) | **PASS** |
| **S2-7 (`S0-OC` & OOM)** | `465 MiB` peak / `312 MiB` steady under `MemoryHigh=infinity`, `MemoryMax=1024M`, `MemorySwapMax=0`, `TasksMax=256`, `OOMPolicy=stop`; `256M` OOM kill | `s0OcClean=true` (`559 MiB` headroom `>= 500 MiB`), `oom256mCleanKill=true`, `hostPersistenceVerified=true` | `0` OOM on `1024M`, clean kill on `256M` | **PASS** | **PASS** |
| **S2-7 / S0-2 (`git clone` `ext4`)** | `1,050` files `--no-hardlinks` (`N=7`) under `runsc` `directfs=true` | **`p50=1,179.02 ms`** (`7.46x`), **`p95=1,281.71 ms`** (**`7.56x` raw**; `~6.83x` excl. `123.87 ms` scope/boot inside timer); **abs `1,281.71 ms <= 2,000 ms` (`35.9%` headroom)** | `p95 <= 2,000 ms` **AND** `ratioP95 <= 6.0x` | **FAIL (`runsc_git_clone_ratio_exceeds_6x`)** | **CONDITIONAL PASS (CTO T1)** — bare NVMe denominator artifact (`169.53 ms` vs. `396.8 ms` dm-crypt); abs `1.28 s` beats local `1.94 s`; LUKS pure in-sandbox clone carried into `D7-14-C` |
| **S2-8 / S0-3 (CTO T5 streaming)** | `uds-native` (`uds-bridge.cjs`), `250` deltas, `sampleMemoryDisabled=true` | **`p50=0 ms`**, **`incP95=0 ms`**, **`brokeredP95=1 ms`**, **`drops=0`**, **`cutShortRstPropagated=true`** | `p50 <= 5 ms`, `incP95 <= 15 ms`, `brokeredP95 <= 50 ms`, `0` drops, `RST=true` | **PASS** | **PASS — `uds-bridge.cjs` locked mandatory for Stage 1** |
| **S5-cpx32** | Host `inet OUTPUT` nftables probe (pre-k3s) | `tableCreatedAndFlushed`, `blockedImds`, `blockedRfc1918`, `blockedIpv6LinkLocal`, `hostAllowlistedOutputOk`, `nftCountersVerified` = all `true` | `6/6` `true` | **PASS** | **PASS** |
| **S6-cpx32** | Pre-LUKS two-tenant `runsc` parity (pre-k3s, inner `bwrap` disabled) | `canaryLeaks=0`, `positiveControlFound=true`, `deviceNodesBlocked=true`, `inner_bwrap_disabled=true`, `preK3sConfirmed=true` | `0` leaks, device blocked | **PASS** | **PASS** |
| **S2-7 (Uninstrumented in runner)** | `BindsTo=` kill-all cascade & `N=4` 4-vCPU concurrent dual-engine on `cpx32` | Not instrumented inside `run-cpx32-bundled.mjs` (CTO dissent recorded) | Required pre-external-tenant | Unmeasured on `cpx32` | **Carried forward as non-waivable Stage-1 gates `D7-14-A`, `D7-14-B`, `D7-14-D`** |

### S0 (`#9859`) Arm A vs. Arm B Density & 12-Month TCO Analysis (`ADR-355` `S0-6`)

| Dimension | Arm A (`bespoke supervisor + runsc`) | Arm B (`k3s v1.35.12+k3s1 + agent-sandbox v1.0.15 + gVisor`) |
|---|---|---|
| **Control-plane bringup** | `< 1 s` (host systemd unit; zero k3s/CNI/cert stack) | **`106.44 s`** (`<= 300 s`, adds ~1.8 min per immutable redeploy) |
| **Idle control-plane RSS** | `~35 MiB` (`<= 128 MiB`, Phase A measured) | **`762.51 MiB`** (`<= 2,048 MiB`, `21.8x` Arm A; `+727.51 MiB` RAM tax) |
| **Launch latency** | **`123.87 ms`** cold `p95` & `max` (no WarmPool needed) | `WarmPool` `SandboxClaim` unmeasured (precondition for any future Stage-2 re-entry) |
| **Nominal 8 GiB density (`6,656 MiB` usable)** | `21` steady (`309.4 MiB`) / `14` peak (`465 MiB`) | `19` steady / `12` peak (`-2` sessions) |
| **Empirical `hel1` `cpx32` (`7,741 - 1,536 = 6,205 MiB` usable)** | **`1,050 MiB` spare headroom** above `5,120 MiB` `soleur-sandboxes.slice` ceiling | Only **`322.49 MiB` spare headroom** above `5,120 MiB` — zero safe margin for `WarmPool` standby pods alongside `4 × 1,024 MiB` bursts |
| **Projected 32 GiB Stage-2 density (`29,696 MiB` usable)** | `95` steady / `63` peak (`28` at `1,024 MiB` cap) | `93` steady / `62` peak (`28` at `1,024 MiB` cap — `2.57%` overhead, viable for Stage 2) |
| **12-Month TCO (`cpx32` co-located, `EUR 35/mo` compute + `120 EUR/hr` ops)** | `420 + 12 * 1.5 * 120` = **`EUR 2,580 / yr`** | `420 + 12 * 4.0 * 120` = **`EUR 6,180 / yr`** (`+139.5%`; sensitivity at `2.0 hr/mo` = `EUR 3,300/yr`, still `+27.9%`) |
| **`S0-6` Selection Bar (`Arm B <= 0.85 * Arm A = EUR 2,193/yr`)** | **SELECTED FOR STAGE 1** | **REJECTED FOR STAGE 1** (pre-validated & parked for Stage 2 `> 100` concurrent sessions) |

---

## 4. Binding CTO Rulings (2026-12-31, Items T1–T4) & Mandatory Stage-1 `D7-14` Carry-Forward Gates

- **Ruled by CTO agent, 2026-12-31 (T1):** Preserve raw runner `FAIL (runsc_git_clone_ratio_exceeds_6x)` verbatim; grant **Conditional PASS / ACCEPT** to S2 Phase B (`#9844`, closing `#9844`) at `$0.00` further Stage-0 VM spend, locking `uds-bridge.cjs` (`uds-native`) mandatory for Stage 1 and carrying four non-waivable pre-external-tenant gates into Stage-1 `D7-14` on live `hel1` `cpx32` with real `ADR-119` LUKS and real `soleur-runsc-supervisor.service`:
  - **`D7-14-A` (`BindsTo=` kill-all):** `SIGKILL` of `soleur-runsc-supervisor.service` leaves `0` surviving sandbox PIDs immediately + post-restart union reconciler leaves `0` stale `runsc` state dirs.
  - **`D7-14-B` (`N=4` 4-vCPU contention):** `4/4` concurrent dual-engine (`claude` + `opencode`) sandboxes under `soleur-sandboxes.slice` (`MemoryMax=5120M`, `MemoryHigh=infinity`, `maxActiveSessions=4`) finish with `0` OOMs/crashes/leaks and `p95 <= 2.5x` single-sandbox wall-clock.
  - **`D7-14-C` (LUKS pure in-sandbox `git clone`):** Pure in-sandbox `timed-exec.cjs` `1,050`-file `git clone` on real `ADR-119` LUKS `ext4` clears `p95 <= 2,000 ms` (with LUKS ratio logged verbatim).
  - **`D7-14-D` (Live `claude` CLI in `runsc` over `uds-bridge.cjs`):** `>= 250` deltas through real `claude` CLI inside `runsc` via `uds-bridge.cjs` clears `p50 <= 5 ms`, `0` drops, `incP95 <= 15 ms`, `brokeredP95 <= 50 ms`, and `CUT_SHORT` TCP `RST`.
- **Ruled by CTO agent, 2026-12-31 (T2):** Select **Arm A (`bespoke supervisor + pinned runsc release-20261226.0 --platform=systrap --directfs=true --overlay2=root:self` in `ADR-161` system-bus scopes + `uds-native` persistent bridge)** for Stage 1 and close `#9859`. Keep `SandboxRuntimeBackend` runtime-neutral for Stage 2 (`> 100` concurrent sessions on `32 GiB` hosts); any future Arm B re-entry requires a dedicated `WarmPool` `SandboxClaim` `p95 <= 1,500 ms` + `ADR-119` LUKS mount conformance gate.
- **Ruled by CTO agent, 2026-12-31 (T3):** Fix the two operational defects surfaced by run `52849563741` in the same PR, verified strictly offline (`$0.00` spend): (a) `.github/workflows/stage0-cpx32-conformance.yml` ClickHouse poller selecting `JSONExtractRaw(raw, 'message_json')` alongside `message` so Better Stack's auto-split `json={...}` checkpoints reconstruct cleanly for `report_sha256` verification; (b) `infra/stage0-cpx32-conformance/cloud-init.sh` `emit_checkpoint_json` permitting `stage == "summary"` to emit `status=failed` payloads while keeping `status=ok` mandatory for data stages.
- **Ruled by CTO agent, 2026-12-31 (T4):** Close `#9844`, `#9859`, and `#14941` on this PR; keep `ADR-355` at `status: proposed` and keep `#9854`, `#9842`, `#9773`, `#14404`, `#9851`, `#9852`, `#9853`, `#9865`, `#9866`, `#9867`, `#14774` OPEN until `#9854` finalization.

### CTO Dissent (Recorded Verbatim)
1. `run-cpx32-bundled.mjs` omitted `N=4` concurrency, `BindsTo=` kill-all, an inside-`runsc` `claude` CLI turn, and Arm B `WarmPool` `SandboxClaim` timing despite `conformance-evaluator.ts` modeling them, and wrapped `runsc` cold-start inside the `git clone` timer. Option A1 is granted on marginal value-of-information only; `D7-14-A..D` are non-waivable hard Stage-1 gates.
2. Arm B's validation covers control-plane bringup (`106.44 s`), idle RSS (`762.51 MiB`), and gVisor `RuntimeClass` pod execution (`4.19`), not `WarmPool` `SandboxClaim` latency — making a dedicated `WarmPool` gate mandatory before any Stage-2 Arm B cutover.
