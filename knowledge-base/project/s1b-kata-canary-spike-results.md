---
title: "S1b Kata Containers / Cloud Hypervisor Canary on Real Node + claude CLI Workload — Measured Results (#9863)"
status: complete
date: 2026-12-26
epic: 9842
issue: 9863
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# Stage 0 Spike S1b Results: Kata Containers `4.5.0` / Cloud Hypervisor `v54.1` Canary (`#9863`)

## Verdict: FAIL (`8/11` Pass, `3/11` Fail on `virtiofs` Primary; `virtio-blk` I/O Arm `3/3` Pass)

Against the 11 pre-run numeric pass/fail gates locked in [ADR-355](../engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md) before measurement (CTO rulings T1–T4, `2026-12-26`, committed prior to execution in `9ba1189ac4`), **official Kata Containers `4.5.0` (`cloud-hypervisor v54.1` + `virtiofsd 1.15.0` with `--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts`, `queue_size=1024`, guest kernel `vmlinux-6.18.62-216` reporting `uname -r = 6.18.62`) passed 8 of 11 criteria and failed 3 (`S1b-2`, `S1b-4`, and `S1b-7`)** on the identical dm-crypt `ext4` (`/dev/mapper/shared`, `/data`) block storage used by S1a:

- **Primary `virtiofs` File-I/O Breaches (`S1b-2` and `S1b-4`):**
  - `S1b-2` (`git clone --no-hardlinks`, 1,050 files, pure in-guest time): `virtiofs` measured **`p95 = 5,135.1 ms`** vs. **`275.6 ms`** bare (`275.553 ms` raw; **`18.64x > 4.0x`** locked ratio ceiling; `p50 = 3,969.7 ms` vs. `146.4 ms` bare = `27.12x`). By contrast, the **`virtio-blk`** per-session `ext4` image arm cleared `S1b-2` decisively at **`p95 = 471.0 ms` (`1.71x <= 4.0x`)** — **10.9x faster than `virtiofs`** and **2.1x faster than S1a gVisor `--directfs=true` (`976.2 ms`)**.
  - `S1b-4` (2,000-file open/write/stat/read/close + recursive walk): `virtiofs` measured **`p95 = 2,029.6 ms`** vs. **`191.3 ms`** bare (**`10.61x > 10.0x`** locked ratio ceiling). By contrast, **`virtio-blk`** measured **`p95 = 144.7 ms` (`0.76x <= 10.0x`)**, faster than host dm-crypt `ext4` due to guest-kernel ext4 page-cache writeback combined with Cloud Hypervisor's default buffered host I/O (`direct=off`).
- **Steady-State MicroVM Host-Memory Breach (`S1b-7`):** On a fresh per-session microVM (`--memory size=1024M,shared=on`, 3 active `claude` CLI turns), non-double-counted host RSS (`cloud-hypervisor` + `virtiofsd`: `sum(RssAnon) + deduped(RssFile) + max(RssShmem)`) cleared the total peak ceiling (**`537.1 MiB <= 768 MiB`**) and incremental peak ceiling (**`+371.1 MiB <= 384 MiB`**), **but breached the steady-state incremental ceiling at `+369.0 MiB > 256 MiB`** (`533.1 MiB` steady vs. `164.1 MiB` bare; raw summed `VmHWM = 539.2 MiB`). Without `virtio-mem` or ballooning reclamation, guest Linux page cache retains the `327 MiB` `claude` ELF + `120 MiB` `node` ELF + kernel slabs inside the guest `memfd` permanently across turns.
- **Strong Hardware-MicroVM Strengths (8/11 Passed):**
  - Cold start (`S1b-1a`) cleared at **`2,456.1 ms`** (`<= 10,000 ms`; kernel+agent boot only `1,754.2 ms`), and warm-pool claim (`S1b-1b`) cleared at **`714.6 ms`** (`+491.6 ms <= 1,200 ms`).
  - Streaming-delta tail latency (`S1b-6`, 250 live `stream_event` deltas through real `claude` CLI `2.1.321` over `virtio-vsock`) was virtually native: **`p50 = 2.0 ms`, `p95 = 3.0 ms`** (`+1.0 ms` vs. `2.0 ms` bare, `max = 20 ms`), outperforming S1a gVisor's `39.0 ms` (`+34.0 ms` FAIL) by more than an order of magnitude.
  - Real `claude` CLI Bash tool-call round-trip (`S1b-5`) passed at **`p95 = 241.0 ms`** (`p50 = 93 ms`), `npm install --offline` (`S1b-3`) passed on both `virtiofs` (`2.52x`) and `virtio-blk` (`1.23x`), `N = 4` concurrent microVMs (`S1b-8`) completed `4/4` with `0` crashes and `0` cross-VM leaks at **`2.10x <= 2.5x`** *(tight margin `< 20%`, flagged provisional per CTO T2)*, guest-kernel isolation (`S1b-9`) verified `6.18.62` with `0` `ENOSYS`, and Kata `4.5.0` supply-chain pin + confinement (`S1b-10`) passed 100%.

### Strategic Determination & Four-Way Runtime Fork (CTO T4, `ADR-355` Decision 4)

Because **both S1a (`#9843`, gVisor `runsc` `systrap`) and S1b (`#9863`, Kata `4.5.0` Cloud Hypervisor `virtiofs`) recorded FAIL** against their locked pre-run criteria:

1. **Conditional TR5 Issue Opened (`#14774`):** Per `ADR-355` Decision 4 and CTO Ruling T4, the conditional **TR5 hardened shared-kernel per-session executor fallback** design issue has been opened as **`#14774`** under Epic `#9842` (specifying TR5 concretely without pre-selecting shared-kernel execution).
2. **`ADR-355` Remains `status: proposed` (`#9854` and `#9842` Remain OPEN):** Neither runtime is auto-adopted in Stage 0; `ADR-325` Flip Fact F2 has already fired from S1a, while `ADR-325` Decision 3 managed-platform adoption remains blocked (Arm D Cloudflare Sandbox undischarged + `soleur:legal:clo` gates `#9853` unmet).
3. **Structured Four-Way Decision Basis for Epic `#9842`:**
   - **Fork (i) — TR5 Hardened Shared-Kernel Fallback (`#14774`):** Zero file-I/O penalty (`1.0x`), zero microVM RAM overhead, reuses `RemoteQuery` (`S4` `#9846` PASS) over inherited fd-3 socketpair, with explicit documentation of the shared host-kernel residual and CLO review (`ADR-311` Decision 6).
   - **Fork (ii) — Kata Containers `virtio-blk` Arm (gated on S9 `#9864` + S11 `#9866` + `virtio-mem`/balloon evaluation):** `virtio-blk` cleared every file-I/O gate (`1.71x` `git clone`, `1.23x` `npm install`, `0.76x` open/close I/O) alongside Kata's `+1.0 ms` streaming tail and hardware KVM boundary — viable only if S9 prices per-session `ext4` block-volume / `ADR-119` LUKS sync lifecycle and solves steady-state guest page-cache reclamation (or confirms 64 GiB AX42 density at `~537 MiB` steady RSS + Hetzner Robot AVV `D7-G1-AVV`).
   - **Fork (iii) — Explicit CTO Ratio Amendment for gVisor `--directfs=true`:** S1a `--directfs=true` was **5.3x faster than Kata `virtiofs`** on `git clone` (`976.2 ms` / `5.34x` vs. `5,135.1 ms` / `18.64x`), passed 2,000-file open/close (`5.49x`), used **3.3x less steady-state / 2.7x less peak host RAM** (`160.5 MiB` steady, `199.8 MiB` peak / `+31.2 MiB` overhead vs. `533.1 MiB` steady, `537.1 MiB` peak / `+371.1 MiB`), booted **8.3x faster** (`297.1 ms` vs. `2,456.1 ms`), and runs on existing Hetzner Cloud under the signed Cloud Console AVV without bare-metal IaC.
   - **Fork (iv) — Managed Sandbox Platform Contingency (`ADR-325` Decision 3 + CLO `#9853`):** Remains blocked unless a candidate satisfies both technical Decision 3 gates (RFC 5280 Name Constraints, C3/EU/unit-cost) and all `soleur:legal:clo` gates (`#9853`).

---

## 1. Test Environment & Provenance (Verified Live `2026-12-26T23:41:03Z`)

| Property | Measured Value |
|---|---|
| Host OS / Kernel | Linux `x86_64` (`7.3.10-6-omarchy`) — identical host to S1a |
| Guest MicroVM Kernel (`uname -r`) | `6.18.62` (Kata `4.5.0` `vmlinux-6.18.62-216`, `isExpectedGuestKernel: true`) |
| CPU / RAM | 13th Gen Intel(R) Core(TM) i7-1360P (`16` vCPU), `30.95 GiB` RAM |
| Benchmark Workspace Filesystem (`statfs`) | `ext4` (`0xef53`, `/dev/mapper/shared` dm-crypt `/data`) — identical storage to S1a |
| MicroVM Guest Allocation | `vcpus = 2`, `memory = 1024 MiB` (`shared=on` for `virtiofs`, `shared=off` for `virtio-blk`) |
| Kata Release & Ancestor Pin | Official Kata Containers `4.5.0` (`2026-12-18T16:44:04Z`, `ahead_by: 2413` past `3.31.0`, `ahead_by: 2519` past commit `555b7738fe2f699af6d57712cf75330f012b4e3b`) |
| Archive SHA-256 (`kata-static-4.5.0-amd64.tar.zst`) | `959bbddf993cfb1d6ea2be6f1247f580d0ce6a27e6e1f63a9622b0cb751e10ad` (verified pre-exec) |
| `cloud-hypervisor v54.1` SHA-256 | `974c496f604a67b0cb521d4560ebfb9a262a08b5b7e38eb03b6389b56476f21e` (verified pre-exec) |
| `virtiofsd 1.15.0` SHA-256 & Flags | `008d5bae96c30a508b8ad75f743060b110abe7b9cee0112c4acb815ce6124781`; `--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts`, `queue_size=1024` |
| `vmlinux-6.18.62-216` SHA-256 | `7556d75e571de7b40dfb4ab61929d7cd83516ad0994ad94eb8230962688764d6` (verified pre-exec) |
| `containerd-shim-kata-v2` SHA-256 | `a0dd8535230571aecbd87178946b72c68ed7df4b5f98a4decd6a9630e2b267c7` (verified pre-exec) |
| Node / `claude` CLI / `git` | Node `v26.15.1`, repo-pinned `@anthropic-ai/claude-code` native ELF `2.1.321`, `git 2.56.1` |
| Synthetic API Endpoint | Local `127.0.0.1` mock Anthropic Messages SSE server bridged over `virtio-vsock` (`AF_VSOCK`, zero WAN traffic, decoy key `sk-ant-s1b-synthetic-decoy-0000000000000000`) |

---

## 2. Side-by-Side Scoreboard: Bare vs. S1a gVisor vs. S1b Kata Cloud Hypervisor

*(Every S1a value is copied verbatim from [s1a-gvisor-canary-spike-results.md](./s1a-gvisor-canary-spike-results.md); every S1b value is verbatim from the authoritative `2026-12-26T23:41:03Z` run on identical hardware and `/data` dm-crypt `ext4` storage.)*

| Gate | Workload Dimension | Locked S1b Threshold (`ADR-355`) | S1b Bare Baseline | S1a gVisor (`runsc` `--directfs=true` / gofer) | S1b Kata `virtiofs` (Primary) | S1b Kata `virtio-blk` (Comparison) | S1b Verdict |
|---|---|---|---|---|---|---|---|
| **S1b-1a** | Cold start (`N=10`: VM spawn + boot + `node` + `claude --version`) | `p95 <= 10,000 ms`, `max <= 15,000 ms` | `p50=126.9 ms`, `p95=223.0 ms` | `p95=297.1 ms` (`+144.9 ms`, PASS `S1a-1`) | **`p50=1,668.4 ms`, `p95=2,456.1 ms`, `max=2,456.1 ms`** *(boot-only `p95=1,754.2 ms`)* | — | **PASS** |
| **S1b-1b** | Warm-pool claim (`N=10`: idle VM claim + `node` + `claude --version`) | `p95 <= 1,500 ms`, `max <= 3,000 ms`, delta `<= 1,200 ms` | `p50=126.9 ms`, `p95=223.0 ms` | — *(cold start already `297.1 ms`)* | **`p50=166.4 ms`, `p95=714.6 ms`, `max=714.6 ms`** (`+491.6 ms` delta) | — | **PASS** |
| **S1b-2** | `git clone --no-hardlinks` (`1,050` files, `N=5`, pure in-guest time) | **Ratio `<= 4.0x` AND `p95 <= 8,000 ms`** | `p50=146.4 ms`, `p95=275.6 ms` | `directfs`: `976.2 ms` (`5.34x`, FAIL) / gofer: `5,213.9 ms` (`28.50x`, FAIL) | **`p50=3,969.7 ms`, `p95=5,135.1 ms` (`18.64x > 4.0x`)** | **`p50=177.6 ms`, `p95=471.0 ms` (`1.71x <= 4.0x`, PASS)** | **FAIL** *(virtiofs)* |
| **S1b-3** | `npm install --offline` (`24` `.tgz` pkgs / `576` files, `N=5`) | **Ratio `<= 5.0x` AND `p95 <= 15,000 ms`** | `p50=1,449.3 ms`, `p95=2,009.9 ms` | `directfs`: `1.97x` (PASS) / gofer: `3.10x` (PASS) | **`p50=3,697.2 ms`, `p95=5,065.6 ms` (`2.52x <= 5.0x`)** | **`p50=2,443.9 ms`, `p95=2,474.2 ms` (`1.23x <= 5.0x`, PASS)** | **PASS** |
| **S1b-4** | Open/close I/O (`2,000` files `open/write/stat/read/close` + walk, `N=5`) | **Ratio `<= 10.0x` AND `p95 <= 5,000 ms`** | `p50=161.5 ms`, `p95=191.3 ms` | `directfs`: `892.0 ms` (`5.49x`, PASS) / gofer: `2,647.3 ms` (`16.29x`, FAIL) | **`p50=1,601.1 ms`, `p95=2,029.6 ms` (`10.61x > 10.0x`)** | **`p50=84.2 ms`, `p95=144.7 ms` (`0.76x <= 10.0x`, PASS)** | **FAIL** *(virtiofs)* |
| **S1b-5** | Real `claude` CLI Bash tool-call round-trip (`N=10`) | Delta `p95 <= 250 ms` AND ratio `<= 2.5x` | `p50=129.0 ms`, `p95=630.0 ms`, `mean=218.1 ms` | `p95=316.0 ms` (`+128.0 ms`, `1.68x`, PASS) | **`p50=93.0 ms`, `p95=241.0 ms`, `mean=130.0 ms`** (`-389.0 ms`, `0.38x`) | — | **PASS** |
| **S1b-6** | Streaming-delta latency (`5 x 50 = 250` live `stream_event` deltas, decoupled) | **Delta `p95 <= 25 ms` AND total `p95 <= 50 ms`** | `p50=1.0 ms`, `p95=2.0 ms`, `max=9.0 ms` | `p50=2.0 ms`, `p95=39.0 ms` (`+34.0 ms`, FAIL) | **`p50=2.0 ms`, `p95=3.0 ms`, `max=20.0 ms`** (`+1.0 ms` delta, `mean=2.00 ms`) | — | **PASS** |
| **S1b-7** | Per-sandbox host RSS (`RssAnon + deduped RssFile + max RssShmem`, 3 turns) | Inc. steady `<= 256 MiB`, inc. peak `<= 384 MiB`, total peak `<= 768 MiB` | Steady `164.1 MiB`, Peak `166.0 MiB` | Steady `160.5 MiB` (`+0.0 MiB`), Peak `199.8 MiB` (`+31.2 MiB`, PASS) | **Steady `533.1 MiB` (`+369.0 MiB > 256 MiB` FAIL)**, Peak `537.1 MiB` (`+371.1 MiB <= 384 MiB`, raw HWM `539.2 MiB`) | — | **FAIL** *(steady inc.)* |
| **S1b-8** | `N=4` concurrent microVMs (Node + `git` + file I/O + SSE CLI + sentinel) | 100% complete, 0 crashes, 0 leaks, `p95 <= 2.5x` single | — | `4/4`, `0` crashes, `0` leaks, `1.18x` (PASS) | **`4/4` complete, `0` crashes, `0` leaks**, `p95=12,706.3 ms` vs. single (`N=1`) `6,049.5 ms` (**`2.10x <= 2.5x`**, tight margin `< 20%`) | — | **PASS** *(provisional)* |
| **S1b-9** | Guest-kernel isolation & compatibility | Guest `6.18.62` *(from `vmlinux-6.18.62-216`; `-216` is Kata packaging suffix)*, `0` `ENOSYS`, 100% workloads pass | — | `4.19.0-gvisor`, `0` `ENOSYS` (PASS) | **`6.18.62` (distinct from host `7.3.10-6-omarchy`), `0` `ENOSYS`, 100% workloads passed** | — | **PASS** |
| **S1b-10** | Supply-chain pin, `virtiofsd` confinement, & device rejection | Kata `4.5.0` SHA-256 verified, `--sandbox=namespace --seccomp=kill --announce-submounts`, `0` host devices, escape blocked | — | `runsc` pin + `/dev/cuse` & `mknod` blocked (PASS) | **SHA-256 verified, `virtiofsd` hardened, `0` host devices (`/dev/cuse` & `/dev/kvm` `ENOENT`, `0` VFIO IOMMU groups), traversal blocked, host `/home` isolated** | — | **PASS** |

---

## 3. Diagnostic Findings & Honest Caveats

1. **Why `virtiofs` Failed Small-File Workloads While `virtio-blk` Excelled (`S1b-2`, `S1b-4`):** Even with Kata `4.5.0`'s default `--cache=auto --announce-submounts` and `queue_size=1024`, `virtiofs` routes every `open`/`create`/`unlink`/`rename` and metadata miss across a KVM VM-exit into vhost-user `virtiofsd` FUSE RPCs. On `git clone` (`1,050` files), that multiplied runtime to `5,135.1 ms` (`18.64x`, nearly identical to gVisor's LISAFS gofer at `5,213.9 ms` and 5.3x slower than gVisor `--directfs=true` at `976.2 ms`). Moving `/workspace` onto a dedicated `virtio-blk` `ext4` image eliminated FUSE RPCs completely, dropping `git clone` to `471.0 ms` (`1.71x`) and 2,000-file open/close to `144.7 ms` (`0.76x`). However, per CTO Ruling T3, `virtio-blk` is not a drop-in swap for `ADR-119`'s shared host LUKS workspace directory and requires S9 (`#9864`) to design per-session block-volume lifecycle, exclusive locking, crash recovery, and LUKS sync-back.
2. **Why `S1b-7` Breached Steady-State Incremental Overhead (`+369.0 MiB > 256 MiB`):** Cloud Hypervisor backs guest RAM with a shared `memfd` (`--memory size=1024M,shared=on`). When the guest runs the `327 MiB` native `claude` ELF binary and `120 MiB` `node` ELF binary from the read-only `runtime-rootfs.ext4` image, the guest Linux kernel populates its page cache inside that `memfd`, faulting `~533 MiB` of host physical pages. Even after `claude` exits between turns, the host cannot reclaim guest Linux page cache unless `virtio-mem` or `virtio-balloon` free-page reporting/deflation is configured (and even then, active sessions keep `claude`'s text pages hot). At `537.1 MiB` peak per sandbox, a 64 GiB Hetzner Robot AX42 still fits `~30` concurrent sandboxes (`~15.7 GiB` guest RAM = `30 x 537.1 MiB / 1024`), but steady-state density is `3.3x` heavier than gVisor (`160.5 MiB` steady / `199.8 MiB` peak).
3. **Why `S1b-6` Streaming Latency Beat gVisor (`+1.0 ms` vs. `+34.0 ms`):** Inside a KVM microVM, `claude` runs on a real native Linux `6.18.62` kernel without per-syscall userspace `systrap` signal interception, and `virtio-vsock` delivers SSE chunks to the host in `p50 = 2.0 ms`, `p95 = 3.0 ms` (`+1.0 ms` over `2.0 ms` bare, `max = 20 ms`).
4. **Substrate & Architecture Parity Caveats (CTO T2 — Mandatory Disclosure):**
   - **Hardware Parity:** Benchmarks ran on a local 16-vCPU Intel i7-1360P / 30.95 GiB RAM Linux `7.3.10` host with dm-crypt `ext4` (`/dev/mapper/shared`), not a Hetzner Robot AX42 (Ryzen 7 PRO 8700GE / 64 GiB / NVMe). Relative ratios control hardware identically against S1a; `S1b-8` (`N=4` concurrent `2.10x`, flagged tight margin `< 20%`) and any Kata advancement remain provisional until re-verified on an AX42 under S11 (`#9866`) / S0 Arm C (`#9859`).
   - **Control-Plane Shim Overhead:** S1b drove `cloud-hypervisor v54.1` + `virtiofsd 1.15.0` directly unprivileged (`containerd-shim-kata-v2` SHA-256 verified alongside them). Production `k3s + agent-sandbox + containerd-shim-kata-v2` adds control-plane spawn latency (`~50–150 ms`) owed to S0 Arm C (`#9859`).
   - **Networking Path:** Guest-to-host SSE ran over unprivileged `virtio-vsock` (`AF_VSOCK`), not per-VM `tap` + `nftables` netns egress policy (owed to S5 `#9847`).
   - **Warm-Pool Scope (CTO T1 Dissent):** `S1b-1b` (`714.6 ms`) measured claim dispatch on an already-bound workspace and does not include late-bound LUKS workspace attach latency (owed to S9 `#9864`).
   - **Guest-Kernel Virtual Devices (`S1b-10` Observation):** Kata's `vmlinux-6.18.62-216` compiles in `CONFIG_BLK_DEV_LOOP=y` and `CONFIG_VFIO=y`, creating guest-internal `/dev/loop0..7`, `/dev/loop-control`, and an empty `/dev/vfio` container node (`0` numeric IOMMU groups, zero host PCI devices). Host `/dev/cuse` and `/dev/kvm` returned `ENOENT`, `0` forbidden host block/char/VFIO devices were exposed, `/workspace` symlink traversal failed closed, and host `/home` was absent.
5. **Quarantined Offline Verification:** All S1b harness and test code lives strictly under `apps/web-platform/test/kata-canary-spike/` with zero production file edits and zero S1a cross-imports; all 4 offline Vitest suites (`boundary-guard.test.ts`, `kata-pin.test.ts`, `kata-runner.test.ts`, `mock-anthropic-sse.test.ts` — `21/21` tests) plus S1a's `boundary-guard.test.ts` run unconditionally in `< 7 s` without `/dev/kvm` or Kata binaries.
