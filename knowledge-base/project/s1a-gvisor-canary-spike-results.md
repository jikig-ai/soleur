---
title: "S1a gVisor runsc systrap Canary on Real Node + claude CLI Workload — Measured Results (#9843)"
status: complete
date: 2026-12-26
epic: 9842
issue: 9843
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# Stage 0 Spike S1a Results: gVisor `runsc` `systrap` Canary (`#9843`)

## Verdict: FAIL (`ADR-325` Flip Fact F2 FIRES)

Against the 10 pre-run numeric pass/fail criteria locked in [ADR-355](../engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md) before measurement (CTO rulings T1–T4, `2026-12-26`, committed prior to execution in `2f411c213c`), **`runsc` `release-20261226.0` (`--platform=systrap --directfs=true`) passed 8 of 10 criteria and failed 2 (`S1a-2` and `S1a-6`)** on real dm-crypt `ext4` block storage:

- **Primary File-I/O Gate Breach (`S1a-2` — Flip Fact F2 Trigger):** Pure in-sandbox `git clone --no-hardlinks` of a representative 1,050-file workspace measured **`p95 = 976.2 ms`** under `runsc --directfs=true` vs. **`p95 = 182.9 ms`** bare (**`5.34x`** slowdown ratio vs. locked **`<= 4.0x`** ceiling; `p50` `865.7 ms` vs. `70.0 ms` = `12.36x`, `mean` `881.3 ms` vs. `109.0 ms` = `8.08x`). Under `--directfs=false` (gofer-only), `git clone` degraded to **`p95 = 5,213.9 ms` (`28.50x`)**.
- **Streaming-Delta Tail Latency Breach (`S1a-6` — Non-F2 Gate):** Across 250 live `stream_event` / `content_block_delta` chunks (5 turns × 50 paced chunks through real `claude` CLI `2.1.321`), median overhead was tiny (`p50 = 2 ms` vs. `1 ms` bare), and total local `p95 = 39.0 ms` cleared `<= 50 ms`, **but incremental `p95` tail overhead was `+34.0 ms` (`39 ms - 5 ms`), breaching the locked `<= 25 ms` ceiling** (`max = 74 ms` vs. `38 ms` bare).
- **`--directfs=false` (Gofer-Only) Ineligible as Default (CTO T3):** Gofer-only isolation failed both `S1a-2` (`28.50x > 4.0x`) and `S1a-4` (`16.29x > 10.0x`), confirming Anthropic's `10–200x` open/close-heavy I/O warning holds strongly on LISAFS gofer RPCs and making `--directfs=false` ineligible as a Stage-1 default.

### Strategic & `ADR-325` Flip Fact F2 Determination

1. **Flip Fact F2 (`ADR-325`) FIRES:** S4 (`#9846`, `RemoteQuery` remotability) passed in `PR #14728`, and S1a (`#9843`) failed a locked primary file-I/O gate (`S1a-2`: `5.34x > 4.0x`).
2. **Managed Platform Is NOT Auto-Adopted:** Under `ADR-325` Decision 3, a flip fact alone does not switch to a managed platform — it also requires **(a)** a passing managed-platform trial (`#9859` Arm D Cloudflare Sandbox closed 2026-12-25 with Decision 3's gate **undischarged** due to missing RFC 5280 Name Constraints and unmeasured C3/EU/unit-cost items) and **(b)** all CLO gates (`#9853` DPIA `t3`, EEA contracting entity / transfer mechanism, signed DPA, acceptable sub-processor list, TIA, T-1 successor, published copy).
3. **Important Engineering Context (No Goalpost-Moving):** Although `S1a-2` breached the pre-run `4.0x` *relative* ratio, its *absolute* wall-clock for cloning 1,050 files under `--directfs=true` was **`0.98 s`** (`p95 = 976.2 ms`, well inside the `8,000 ms` absolute ceiling), and all other runtime dimensions were strong: zero unhandled `ENOSYS` (`S1a-9`), `297.1 ms` cold start (`S1a-1`), `1.97x` `npm install` (`S1a-3`), `5.49x` 2,000-file open/close I/O (`S1a-4`), `+128 ms` / `1.68x` real Bash tool-call round-trip (`S1a-5`), `+31.2 MiB` peak memory overhead / `199.8 MiB` total peak (`S1a-7`), `1.18x` `N=4` concurrent scaling with zero leaks (`S1a-8`), and full CVE-2026-96812 pin + device-node rejection (`S1a-10`).
4. **Recommended Next Gate:** Proceed directly to **S1b (`#9863`: Kata Containers / Cloud Hypervisor canary)** on the identical workload and criteria so Epic `#9842` has an apples-to-apples comparison between gVisor (`--directfs=true`) and Kata (`virtiofs`) before deciding among:
   - Adopting Kata/Cloud Hypervisor (if S1b clears `S1a-1..S1a-10` including `git clone <= 4.0x` and streaming tail `<= +25 ms`),
   - Accepting gVisor `--directfs=true` via an explicit CTO ratio amendment (if Kata `virtiofs` small-file IOPS proves worse than gVisor's `0.98 s` / `5.34x`),
   - Evaluating a compliant managed-platform candidate under `ADR-325` Decision 3 + CLO gates, or
   - Opening the conditional **TR5 hardened shared-kernel fallback** design issue if **both** S1a and S1b fail (`ADR-355` Decision 4).

`ADR-355` remains `status: proposed` and `#9854` / `#9842` remain **OPEN**.

---

## 1. Test Environment & Provenance (Verified Live `2026-12-26T18:02:54Z`)

| Property | Measured Value |
|---|---|
| Host OS / Kernel | Linux `x86_64` (`7.3.10-6-omarchy`) |
| Sandbox Kernel (`uname -r` inside `runsc`) | `4.19.0-gvisor` (`isGvisor: true`) |
| CPU / RAM | 13th Gen Intel(R) Core(TM) i7-1360P (`16` vCPU), `30.95 GiB` RAM |
| Benchmark Workspace Filesystem (`statfs`) | `ext4` (`0xef53`, `/dev/mapper/shared` dm-crypt block storage — `tmpfs`/`ramfs` rejected fail-closed) |
| Pinned `runsc` Release | `release-20261226.0` (verified `ahead_by: 2798, behind_by: 0` past CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`) |
| Archive SHA-256 (`gvisor-x86_64.tar.zstd`) | `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab` (verified) |
| Extracted `runsc` Binary SHA-256 | `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4` |
| Toolchain Versions | Node `v26.15.1`, `git version 2.56.1`, repo-pinned `claude` CLI `2.1.321 (Claude Code)` |
| Runner Command | `cd apps/web-platform && ./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts --runsc /tmp/s1a-probe/runsc --archive /tmp/s1a-probe/gvisor-x86_64.tar.zstd --bench-dir /data/git-repositories/.s1a-bench-ext4` |

---

## 2. Measured Scoreboard vs. Pre-Run `ADR-355` Criteria (CTO T1–T4)

| Criterion | Metric | `ADR-355` Pre-Run Gate | Bare Baseline (`ext4`) | `runsc --directfs=true` (Primary Gate) | `runsc --directfs=false` (Gofer Comparison) | Status |
|---|---|---|---|---|---|---|
| **S1a-1** | Cold start (`N=10`: `node` ready + `claude --version`) | `p95 <= 1,500 ms`, `max <= 3,000 ms`, delta `<= 1,200 ms` | `p50=67.9 ms`, `p95=152.3 ms`, `max=152.3 ms`, `mean=82.4 ms` | `p50=213.5 ms`, **`p95=297.1 ms`**, **`max=297.1 ms`**, `mean=230.0 ms` (`+144.9 ms` delta) | — | **PASS** |
| **S1a-2** *(F2)* | `git clone --no-hardlinks` (`1,050` files, `N=5`, pure in-sandbox time) | **Ratio `<= 4.0x` AND `p95 <= 8,000 ms`** | `p50=70.0 ms`, `p95=182.9 ms`, `mean=109.0 ms` | `p50=865.7 ms`, **`p95=976.2 ms` (`5.34x`)**, `mean=881.3 ms` (`8.08x`) *(container-inclusive `p95=1,218.0 ms`)* | `p50=2,912.6 ms`, **`p95=5,213.9 ms` (`28.50x`)**, `mean=3,253.1 ms` *(container-inclusive `p95=5,477.7 ms`)* | **FAIL (F2 FIRES)** |
| **S1a-3** *(F2)* | `npm install --offline --prefer-offline` (`24` local `.tgz` pkgs / `576` files, `N=5`, pure in-sandbox time) | Ratio `<= 5.0x` AND `p95 <= 15,000 ms` | `p50=1,172.3 ms`, `p95=1,756.4 ms`, `mean=1,271.6 ms` | `p50=2,811.3 ms`, **`p95=3,452.3 ms` (`1.97x`)**, `mean=2,828.2 ms` | `p50=3,872.1 ms`, **`p95=5,437.2 ms` (`3.10x`)**, `mean=4,286.1 ms` | **PASS** |
| **S1a-4** *(F2)* | Open/close-heavy file I/O (`2,000` files open/write/stat/read/close + recursive walk, `N=5`) | Ratio `<= 10.0x` AND `p95 <= 5,000 ms` | `p50=146.2 ms`, `p95=162.6 ms`, `mean=128.9 ms` | `p50=674.6 ms`, **`p95=892.0 ms` (`5.49x`)**, `mean=706.3 ms` | `p50=1,987.7 ms`, **`p95=2,647.3 ms` (`16.29x`)**, `mean=2,076.1 ms` | **PASS** (`directfs`), **FAIL** (`gofer`) |
| **S1a-5** | Real `claude` CLI Bash tool-call round-trip (`N=10` turns against local mock SSE) | Delta `p95 <= 250 ms` AND ratio `<= 2.5x` | `p50=122.0 ms`, `p95=188.0 ms`, `mean=122.2 ms` | `p50=193.0 ms`, **`p95=316.0 ms`** (`+128.0 ms` delta, **`1.68x`** ratio), `mean=207.5 ms` | — | **PASS** |
| **S1a-6** | Streaming-delta latency (`5 × 50 = 250` live `stream_event` deltas, unpolluted event loop) | **Delta `p95 <= 25 ms`, total local `p95 <= 50 ms`** | `p50=1.0 ms`, `p95=5.0 ms`, `max=38.0 ms`, `mean=1.69 ms` | `p50=2.0 ms`, **`p95=39.0 ms`** (`max=74.0 ms`, `mean=7.78 ms`, **`+34.0 ms` delta > `25 ms`**) | — | **FAIL (non-F2)** |
| **S1a-7** | Memory per sandbox (`RssAnon + deduped RssFile + max RssShmem`, 3 turns) | Inc. steady `<= 128 MiB`, inc. peak `<= 256 MiB`, total peak `<= 512 MiB` | Steady `165.7 MiB`, Peak `168.6 MiB` | **Steady `160.5 MiB` (`-5.2 MiB`, clamped to `+0.0 MiB`)**, **Peak `199.8 MiB` (`+31.2 MiB` inc.)** *(obs. raw summed `VmHWM` across systrap stubs = `2,484.5 MiB`)* | — | **PASS** |
| **S1a-8** | `N=4` concurrent `runsc` sandboxes (Node + `git clone` + file I/O + SSE CLI turn + sentinel isolation) | 100% complete, 0 crashes, 0 leaks, `p95 <= 2.5x` single | — | **`4/4` completed, `0` crashes, `0` leaks**, `p95=3,867.8 ms` vs. single `3,264.6 ms` (**`1.18x`**) | — | **PASS** |
| **S1a-9** *(F2)* | Syscall & real-workload compatibility | `gvisor` kernel, `0` unhandled `ENOSYS`, 100% workloads pass | — | `4.19.0-gvisor`, **`0` unhandled `ENOSYS`**, 100% workloads passed | — | **PASS** |
| **S1a-10** | Supply-chain pin & CVE-2026-96812 device-node rejection | SHA-256 verified `release-20261226.0`, `linux.devices=[]`, `/dev/cuse` & `mknod` fail closed | — | **SHA-256 verified**, `linux.devices=[]`, `/dev/cuse` open `ENOENT`, `mknod` `exit_1`, **`0` forbidden host devices** *(obs. virtual in-sentry `/dev/fuse` present)* | — | **PASS** |

---

## 3. Diagnostic Findings & Honest Caveats

1. **Hardware-Parity Caveat (CTO T2):** Measurements ran on a local 16-vCPU / 30.95 GiB Linux `7.3.10` x86_64 host with dm-crypt `ext4` (`/dev/mapper/shared`), not a 4-vCPU / 8 GiB Hetzner Cloud EU `cpx32`. Relative slowdown ratios (`runsc / bare`) capture the userspace-kernel interception factor portably, while `S1a-8` (`N=4` concurrency `1.18x`) understates CPU contention relative to a 4-vCPU `cpx32`. If gVisor is revisited after S1b, target-host `cpx32` conformance verification remains mandatory in S2 (`#9844`).
2. **Networking & Cgroups Scope (`S5 #9847`, `S2 #9844`):** S1a ran rootless `--ignore-cgroups` with `--network=none` for non-network workloads (`S1a-1..S1a-4`, `S1a-10`) and `--network=host` for local loopback SSE workloads (`S1a-5..S1a-8`) to avoid root `veth` setup and WAN variance. Production per-sandbox netns egress policy (`S5 #9847`) and `ADR-161` systemd transient cgroup scopes (`S2 #9844`) add separate overhead not included here.
3. **`systrap` Memory Accounting (`S1a-7`):** Under `runsc --platform=systrap`, the sentry (`gvisor_sentry`) spawns ~9–12 child stub processes that all `mmap` the same shared guest `memfd` (`RssShmem`) while setting `PR_SET_DUMPABLE=0` (making `/proc/<stub-pid>/smaps_rollup` return `EACCES` to unprivileged readers). Naively summing `VmHWM` across all container PIDs over-counts the same guest RAM by ~10× (`2,484.5 MiB` observational). Computing `sum(RssAnon) + deduped(RssFile) + max(RssShmem)` from world-readable `/proc/<pid>/status` eliminates stub double-counting and yields the true `199.8 MiB` peak (`+31.2 MiB` over bare `168.6 MiB`).
4. **Why `S1a-2` Failed While `S1a-3` and `S1a-4` Passed:** `git clone --no-hardlinks` writes 1,050 working-tree files, `.git/objects` pack unpack, and index `lstat`/`fchmod`/`rename` bursts in C at ~14,000 files/sec on native Linux `ext4` (`70 ms` p50), amplifying per-syscall `systrap` + `directfs` latency to `5.34x` (`p95`) / `12.36x` (`p50`), whereas `npm install` (`1.97x`) is dominated by JS/tarball CPU work in Node. Under `--directfs=false` (gofer), LISAFS RPC overhead multiplied `git clone` to `28.50x` (`5.21 s`) and `S1a-4` to `16.29x` (`2.65 s`).
5. **Why `S1a-6` Tail Breached `+25 ms` Despite `+1 ms` Median:** Median per-delta latency through `claude` CLI inside `runsc` was `2 ms` vs. `1 ms` bare, proving steady streaming is responsive; the `p95 = 39 ms` (`+34 ms` delta) spike reflects occasional `systrap` signal-delivery + V8/Bun GC pauses during rapid 8 ms SSE bursts.
6. **Virtual `/dev/fuse` Observation (`S1a-10`):** gVisor's sentry synthesizes an in-sentry virtual `/dev/fuse` (`10, 229`) inside its devtmpfs even when `linux.devices` is empty. Host `/dev/cuse` was absent (`ENOENT`), `mknod c 10 203` failed closed (`exit_1`), and zero host block/character devices (`sda*`, `nvme*`, `dm-*`, `loop*`, `kvm`, `cuse`) were exposed.
7. **Quarantined Offline Verification:** All S1a code and tests live strictly under `apps/web-platform/test/gvisor-canary-spike/` with zero production file edits; offline Vitest unit & AST boundary-guard suites (`runsc-pin.test.ts`, `mock-anthropic-sse.test.ts`, `boundary-guard.test.ts`) pass unconditionally in `< 3 s`.
