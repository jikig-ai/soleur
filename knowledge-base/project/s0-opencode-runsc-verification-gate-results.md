---
title: "S0-OC Exact-Image OpenCode v2.5.1 in gVisor runsc Verification Gate — Measured Results (Ref #9773, Ref #9842)"
status: complete
date: 2026-12-27
epic: 9842
issue: 9773
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# Stage 0 Gate S0-OC Results: Exact-Image OpenCode `v2.5.1` in gVisor `runsc` (`Ref #9773`, `Ref #9842`)

## Verdict: PASS (`7/7` Pass — Dual-Engine gVisor `runsc --directfs=true` Viable at `$0.00`)

Against the 7 pre-run numeric pass/fail gates (`OC-1`–`OC-7`) locked in [ADR-355](../engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md) before measurement (CTO Rulings R1 & R2, `2026-12-27`, committed prior to execution in `59b8a7ac5e`), **exact-image `/usr/local/bin/opencode` `v2.5.1` (Bun `v1.4.4`, extracted from locally cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`) and `/usr/local/share/soleur/opencode-broker-plugin.mjs` passed 7 of 7 criteria (`LIVE_GATE_RC=0`, `flipToKataVirtioBlk: false`)** inside SHA-256-pinned `runsc` `release-20261226.0` (`--platform=systrap --rootless --ignore-cgroups --directfs=true`) on verified dm-crypt `ext4` (`/data`, `0xef53`) block storage:

- **D7-01 Existential Bun `v1.4.4` `/proc/self/exe` Risk Retired (`OC-2` PASS):** Whereas single-level `bwrap --tmpfs /proc` caused `/usr/local/bin/opencode` `v2.5.1` to abort immediately (`rc=134` `SIGABRT`), gVisor `runsc`'s sandbox-private virtual `/proc` (`uname -r = 4.19.0-gvisor`) executed `opencode --version`, `opencode run --help` (`--standalone`), and `opencode debug paths` across `5/5` runs with **`0` `SIGABRT` and `0` unhandled `ENOSYS`**, measuring **`p95 = 782.2 ms`** (`p50 = 460.8 ms`, `bare p95 = 208.0 ms`, well inside the `<= 1,500 ms` ceiling).
- **Live Streaming & Block-Backed SQLite WAL Clean (`OC-3` PASS):** `3/3` `opencode run --standalone --format json` turns against the local synthetic OpenAI-compatible SSE mock (`127.0.0.1:0`, decoy Bearer key) exited `0`, emitted parseable NDJSON (`step_start` + `text` carrying `OC_STREAM_DONE` + `step_finish`), and created a **`417,792`-byte** SQLite database (`opencode.db`) on block-backed `XDG_DATA_HOME` (`ext4` `--directfs=true`) with **`0` SQLite locking/WAL errors and `0` `ENOSYS`** (`runsc p95 = 4,749.8 ms` vs. `bare p95 = 2,593.6 ms`).
- **Real `shell` Tool Execution Inside `runsc` (`OC-4` PASS):** `3/3` `opencode run --standalone --auto --format json` turns (spike-only `--auto`; production `buildOpencodeRunArgs` never emits `--auto`) invoked OpenCode's real `shell` tool, wrote `OPENCODE_RUNSC_TOOL_OK:4.19.0-gvisor` to `/workspace`, and returned `4.19.0-gvisor` in `role: "tool"` to the local mock server at **`p95 = 489.0 ms`** (`bare p95 = 274.0 ms`, incremental delta **`+215.0 ms <= 250 ms`**, `<= 2,000 ms` ceiling, **`0` `ENOSYS`**).
- **Baked Broker Plugin Verified Inside `runsc` (`OC-5` PASS):** Inside `runsc --network=none`, `/usr/local/share/soleur/opencode-broker-plugin.mjs` matched `/usr/local/share/soleur/opencode-broker-plugin.sha256` (`6c8483ed...`), imported cleanly via ESM, and passed **`8/8`** `createOpencodeBrokerPlugin` positive and fail-closed hook assertions (`session.model.request`, `session.http.request`, `session.retry`) with **`0` `ENOSYS`**.
- **Memory Density, Concurrency, & Device-Node Rejection (`OC-6` PASS):** Non-double-counted host RAM (`sum(RssAnon) + deduped(RssFile) + max(RssShmem)`) peaked at **`460.2 MiB <= 512 MiB`** (`+64.6 MiB <= 256 MiB` incremental over `395.6 MiB` bare; steady **`309.4 MiB`**). `2/2` concurrent OpenCode `runsc` sandboxes completed with **`0` crashes and `0` cross-sandbox sentinel leaks**, and inside-sandbox `/dev/cuse` open and `mknod` failed closed (`0` forbidden host devices).
- **CTO R1 Amendment Integrity (`OC-7` PASS):** Historical `evaluateS1aResults` continues to report `FAIL (8/10)` with `ADR-325` Flip Fact F2 intact, while `evaluateS1aAmendedResults` reports `PASS (10/10)` on the recorded 2026-12-26 S1a measurements with `--directfs=false` permanently ineligible (`directfsFalseEligible: false`).

### Post-Run Routing & Status (CTO R1 & R2, `2026-12-27`)

1. **Dual-Engine gVisor `runsc --platform=systrap --directfs=true` Cleared:** Both hosted engines (`claude` CLI `2.1.321` in S1a and exact-image `opencode` `v2.5.1` in S0-OC) now have live measured proof inside pinned `runsc` `release-20261226.0` on dm-crypt `ext4` at **`$0.00`** spend.
2. **`ADR-355` Remains `status: proposed` (`#9773`, `#9842`, `#9854`, `#14404` Remain OPEN):** Proceed next to the remaining Stage-0 gates on gVisor `--directfs=true`:
   - **`S3` (`#9845`):** Anthropic + OpenRouter out-of-sandbox credential brokering & `ADR-325` Decision 1 carrier re-measurement on `runsc`;
   - **`S5` (`#9847`):** Per-sandbox netns egress policy + adversarial egress probes on `runsc`;
   - **`S0` (`#9859`):** Narrowed to Arm A (bespoke supervisor + `runsc`) vs. Arm B (`k3s + agent-sandbox + gVisor`);
   - **`S2` (`#9844`):** Target-host Hetzner EU `cpx32` (`4 vCPU / 8 GiB`) hardware-parity & `ADR-161` transient cgroup conformance (separate operator spend approval before any cloud VM);
   - **`S6` (`#9848`):** Two-tenant red-team isolation harness covering both OpenCode and Claude Code.
3. **Fallback Preservation:** Kata Containers `virtio-blk` (`S9` `#9864` + `S11` `#9866` + Robot AVV `D7-G1-AVV`) remains parked as the pre-designated escalation target ONLY if `S3`, `S5`, or `S2` (`cpx32`) trips a CTO R1 disqualifying condition; TR5 (`#14774`) remains last-resort fallback.

---

## 1. Test Environment & Provenance (Verified Live `2026-12-27T08:57:13.137Z`)

| Property | Measured Value |
|---|---|
| Host OS / Kernel | Linux `x86_64` (`7.3.10-6-omarchy`) — identical host to S1a & S1b |
| Sandbox Kernel (`uname -r` inside `runsc`) | `4.19.0-gvisor` |
| Benchmark Workspace & `XDG_DATA_HOME` Filesystem (`statfs`) | `ext4` (`0xef53`, `/dev/mapper/shared` dm-crypt `/data`) |
| `runsc` Release Pin | `release-20261226.0` (ancestor commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`, `ahead_by: 2798`) |
| `runsc` Archive SHA-256 (`gvisor-x86_64.tar.zstd`) | `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab` |
| `runsc` Binary SHA-256 | `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4` |
| Exact Production Image & Digest | `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` (`sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16`) |
| `/usr/local/bin/opencode` (`v2.5.1`, Bun `v1.4.4`) SHA-256 | `68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b` |
| `/usr/local/share/soleur/opencode-broker-plugin.mjs` SHA-256 | `6c8483edf3736596c906ace3abcf881fe944bc2ceb5f3a8056e59d34812c7c9f` |
| Synthetic API Endpoint | Local `127.0.0.1:0` OpenAI-compatible SSE mock (`mock-openai-sse.ts`, zero WAN traffic, decoy Bearer key) |
| Live Cash Spend | **`$0.00`** |

---

## 2. Verbatim Scoreboard (`OC-1`–`OC-7`)

| Gate | Dimension | Locked Threshold (`ADR-355`) | Bare Baseline | `runsc --directfs=true` Measured | Verdict |
|---|---|---|---|---|---|
| **OC-1** | Supply-chain & OCI pin integrity | All 4 SHA-256 pins + device-free OCI + block FS | — | `runsc`, `v0.478.7` digest, `opencode`, `opencode-broker-plugin.mjs`, `devices=[]`, `ext4` (`0xef53`) | **PASS** |
| **OC-2** | Bun `v1.4.4` `/proc/self/exe` & CLI startup (`N = 5`) | `p95 <= 1,500 ms`, `0` `SIGABRT`, `0` `ENOSYS`, `gvisor` kernel | `p50=132.9 ms`, `p95=208.0 ms` (`min=88.2 ms`) | `p50=460.8 ms`, **`p95=782.2 ms`** (`min=410.4 ms`), `opencode v2.5.1`, `4.19.0-gvisor`, `0` `SIGABRT`, `0` `ENOSYS` | **PASS** |
| **OC-3** | Live SSE streaming & block-backed SQLite `opencode.db` (`N = 3`) | `3/3` turns, NDJSON + sentinel, `opencode.db > 0 B`, `0` SQLite/`ENOSYS` errs | `p50=2,437.4 ms`, `p95=2,593.6 ms` | `3/3` turns, `p50=4,470.1 ms`, `p95=4,749.8 ms`, `opencode.db = 417,792 B`, `0` SQLite errs, `0` `ENOSYS` | **PASS** |
| **OC-4** | Real `shell` tool round-trip (`N = 3`) | `3/3` turns, `/workspace` file + `gvisor` in `role: "tool"`, `p95 <= 2,000 ms` or delta `<= 250 ms`, `0` `ENOSYS` | `p50=203.0 ms`, `p95=274.0 ms` | `3/3` turns, `p50=340.0 ms`, **`p95=489.0 ms`** (`+215.0 ms` delta), `/workspace` + `role: "tool"` verified `4.19.0-gvisor`, `0` `ENOSYS` | **PASS** |
| **OC-5** | Baked `opencode-broker-plugin.mjs` inside `runsc` | `.sha256` match + ESM import + `8/8` hook assertions + `0` `ENOSYS` | — | `sha=true`, `esm=true`, **`8/8`** hooks passed, `0` `ENOSYS` | **PASS** |
| **OC-6** | Host RAM, `N = 2` concurrency, & device rejection | Peak `<= 512 MiB`, inc `<= 256 MiB`, `2/2` `0` crashes/`0` leaks, `/dev/cuse` + `mknod` blocked | Peak `395.6 MiB` | Peak **`460.2 MiB`** (`+64.6 MiB` inc., steady `309.4 MiB`), `2/2` concurrent `0` crashes/`0` leaks, `/dev/cuse` + `mknod` blocked | **PASS** |
| **OC-7** | CTO R1 amendment & historical preservation | Historical S1a `FAIL (8/10)` intact, amended `PASS (10/10)`, `--directfs=false` ineligible | — | `histFail=true`, `amendedPass=true`, `goferIneligible=true` | **PASS** |

---

## 3. Scope Caveats & Downstream Notes (`D7-11` / `S2` / `S5`)

1. **Hardware & Network/Cgroup Scope Caveats (Deferred to `S2` `#9844` & `S5` `#9847`):** Measurements ran on a 16-vCPU / 30.95 GiB local host under rootless `--ignore-cgroups` and `--network=host` (for `127.0.0.1` mock SSE in `OC-3`/`OC-4`/`OC-6`; `OC-2`/`OC-5`/device probe used `--network=none`). Target-host `cpx32` (`4 vCPU / 8 GiB`) contention, `ADR-161` transient cgroups, and per-sandbox netns egress remain mandatory pre-Stage-1 gates (`S2` `#9844`, `S5` `#9847`).
2. **OpenCode Peak Memory Headroom Note (`460.2 MiB` vs. `512 MiB` ceiling):** OpenCode `v2.5.1` peak RAM (`460.2 MiB`, steady `309.4 MiB`, `+64.6 MiB` incremental over `395.6 MiB` bare) is higher than `claude` CLI's S1a peak (`199.8 MiB`) and sits within `10%` of the `512 MiB` per-sandbox ceiling (`cpx32` `8 GiB` budget). `S2` (`#9844`) must explicitly verify `ADR-161` `MemoryMax` sizing for concurrent OpenCode sessions on `cpx32`.
3. **Native `opencode.json` Schema & Tool Name Note for `D7-11`:** OpenCode `v2.5.1` reads `$XDG_CONFIG_HOME/opencode/opencode.json` using `"$schema": "https://opencode.ai/config.json"` and `"npm": "@ai-sdk/openai-compatible"`, invokes tool name `shell` (not `Bash`), and issues a title-generation request (`tools=[]`) alongside the agent turn. `D7-11` must bridge Soleur's internal `opencode.model-config.v1` descriptor to OpenCode's native `opencode.json` schema and align broker request policy with title + agent turns.
4. **Initial Contended Run Note:** An earlier run executed concurrently with full repository `eslint-config.test.ts` + `tsc --noEmit` CPU load (and before aligning `OC-5` to the packed plugin's `pinnedBaseUrl`/`forwardToBroker` options) inflated bare startup to `524 ms` / `runsc` startup to `2,846 ms`. Re-running cleanly on an idle host after fixing the `OC-5` probe signature produced the authoritative `2026-12-27T08:57:13.137Z` scoreboard above.
