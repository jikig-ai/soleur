---
title: "Stage-0 Spike S2 (#9844) Results — runsc Host-Level Supervisor, ADR-161 Cgroup Scopes, Workspace Bind Performance, & cpx32 Conformance (Phase A — $0.00)"
status: phase-a-complete-pending-phase-b-cpx32
date: 2026-12-29
issue: "#9844"
epic: "#9842"
tracking_adr: "ADR-355"
spend_usd: 0.00
---

# Stage-0 Spike S2 (`#9844`) — Phase-A Results Report (`$0.00`)

> **Verdict (CTO Ruling `T3`, 2026-12-29):** **`PHASE-A PASS (6/6); PENDING PHASE-B CPX32 CONFORMANCE`**.
> Issue `#9844` remains **OPEN** (`Ref #9844`, never `Closes #9844`), `ADR-355` remains `status: proposed`, and incremental cloud spend for PR 1 is strictly **`$0.00`**. Overall S2 `PASS` (closing `#9844` and discharging CTO T5 `S3-2` streaming-tail + CTO R1 tight-margin parity) requires Phase B (`S2-7`–`S2-8`) passing on a spend-authorized throwaway Hetzner Cloud EU `cpx32` (`ubuntu-26.04`, 4 vCPU / 8 GiB) in PR 2 after Operator Hold **`O1`** (`operator (money)`, up to `$5.00` hard USD NTE cap, est. `~$0.26` incl. `+20%` VAT ceiling for `<= 4 h` TTL).

## Executive Summary

1. **Host-level `runsc` supervisor (`S2-1` PASS):** Direct pinned `runsc` `release-20261226.0` (`--platform=systrap --ignore-cgroups --network=none --host-uds=open`, SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`) launched inside per-session `ADR-161` systemd transient scopes via a multiplexed `python3` kernel `SO_PEERCRED` (`=iII` + double-stat `/proc/<pid>/stat` starttime) control socket and domain-separated raw-byte Ed25519 single-use launch claims rejected `8/8` adversarial authN mutations (`100%`) and launched sandboxes at **`250.6 ms` p95** (`+39.5 ms` orchestration delta vs. bare `runsc` `211.2 ms` p95, `authMs = 3.3 ms`, `stateFsyncMs = 4.6 ms` — well within `<= 1,500 ms` ready / `<= 250 ms` delta).
2. **`ADR-161` transient scopes & critical kernel `memory.high` livelock discovery (`S2-2` PASS via CTO Ruling `T5`):**
   - Active cgroup v2 readback verified direct kernel limits (`memory.max`, `memory.swap.max=0`, `pids.max=256`, `OOMPolicy=stop`, `cgroup.controllers` including `memory pids`) with `~/.config/systemd/user.control/` unchanged (`--runtime` slice properties).
   - Dual fork-bomb proof passed both inside-sandbox OCI `RLIMIT_NPROC` (`pids.peak <= 256`) and host cgroup v2 `pids.max` (`pids.events max` delta `= 24 >= 1`).
   - **Real Linux cgroup v2 kernel finding (CTO Ruling `T5`, `2026-12-29`):** Under `MemorySwapMax=0`, setting `MemoryHigh < MemoryMax` (`192M/256M`, and even an `8 MiB` gap `248M/256M`) trapped un-reclaimable gVisor sentry `memfd`/anonymous allocations in indefinite kernel `mem_cgroup_handle_over_high()` throttle sleep (`30 s` / `12 s` watchdog timeouts, `Result=success`, `oom_kill` delta `= 0`), independently corroborating `ADR-161`'s `high=200 MB / max=256 MB / swap=0` hang and matching all existing production server units in `apps/web-platform/infra/` (which omit per-unit `MemoryHigh`). Per binding **CTO Ruling `T5`**, Stage-1 per-sandbox scopes omit `MemoryHigh` (`MemoryHigh=infinity` / cgroup v2 `memory.high=max`) while retaining `MemoryMax=1024M`, `MemorySwapMax=0`, `TasksMax=256`, `OOMPolicy=stop`, `CPUWeight=100`, `BindsTo=soleur-runsc-supervisor.service`, and fleet-slice `MemoryHigh=4608M / MemoryMax=5120M / TasksMax=1024`. Under the amended policy, the live `MemoryMax=256M` OOM probe killed the entire sandbox scope cleanly (`Result=oom-kill`, `SubState=stop-sigterm`, hierarchical slice `oom_kill` delta `>= 1`, `swapCurrentBytes = 0`, `0` lingering scopes) in `~1.3 s`.
3. **Parent-death reaping & decoupled hot-restart reconciliation (`S2-3` PASS):** Child-PID-only parent `SIGKILL` reaped sandboxes + scopes in **`196.0 ms` p95 / max** (`<= 1,500 / 2,000 ms`, `0` orphaned PIDs/containers/scopes). Crash-restart union-sweep reconciliation (`persisted state ∪ backend.listRuntimeSandboxes()`) reaped dead-caller orphans and phantom `phase: "launching"` records in **`156.8 ms`** (`<= 3,000 ms`, `0` orphans), spared verified live non-zombie `(callerPid, callerStarttime)` peers, and reaped the spared peer in **`192.8 ms`** (`<= 2,000 ms`) via its `.unref()` post-reconcile watcher once the peer died.
4. **Single-tenant workspace bind isolation & block-backed `ext4` I/O (`S2-4` PASS uncontended; contention sensitivity recorded honestly):**
   - `bigint` `statfs` rejected `TMPFS_MAGIC` (`0x01021994n`) and `RAMFS_MAGIC` (`0x858458f6n`) fail-closed; sibling tenant workspaces returned `ENOENT`; `#9767` ID-regex, symlink, `..` traversal, cross-workspace swap, and trailing-separator escapes failed closed before launch (`0` sandboxes started).
   - On real dm-crypt `ext4` (`0xef53`, `1,050` files, `5` timed `git clone --no-hardlinks` iterations + 1 warmup/arm): `runsc --directfs=true --overlay2=root:self` (Stage-1 default) measured **`1,076.1 ms` p95 (`4.06x` vs. native `264.7 ms`, `<= 6.0x & <= 2,000 ms`, host persistence `true`)** and `--directfs=true --overlay2=none` measured **`1,447.8 ms` p95 (`5.47x`, host persistence `true`)**, while `--directfs=false` (gofer) measured **`3,390.3 ms` (`12.81x`)** and informational `--overlay2=all:memory` measured **`1,073.2 ms` (`4.05x`, host persistence `false`)**. Under heavy host CPU contention (`load average 12–33` from concurrent sibling CI suites), `systrap` `git clone` tail latency degraded sharply (`2.4–6.6 s`), underscoring why uncontended Phase-B `S2-7` verification on a dedicated 4-vCPU `cpx32` is mandatory.
5. **`web-1` / `web-2` `ADR-122` posture audit (`S2-5` PASS) & Quarantine (`S2-6` PASS):** `apps/web-platform/infra/lib/docker-run-tuple.py check` returned `docker-run-tuple:ok tuples=3 posture=78e61dbd9b8a` (`0` `--cap-add` across `canary`, `prod`, and `first-boot`), confirming `--cap-add SYS_ADMIN` remains removed post-`#9873`/`#9874`. All 14 spike files are strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`, offline Vitest suites (`23/23` tests incl. Guards 1–3) pass in **`3.6–6.2 s` (`< 10 s`)**, and `ADR-355` stays `status: proposed`.

## Verbatim Phase-A Scoreboard (`S2-1`–`S2-6`)

Captured on `Linux 7.3.11-1-omarchy x86_64`, `systemd 262`, pinned `runsc` `release-20261226.0`, real dm-crypt `ext4` (`/data`, `0xef53`), isolated `systemd --user` slice `soleur-s2-sandboxes.slice`, `$0.00` cloud spend:

| Gate | Status | Locked Threshold | Verbatim Phase-A Measurement |
|---|---|---|---|
| **S2-1** | **PASS** | `100%` authN rejection; `N >= 10`; ready `p95 <= 1,500 ms`, `max <= 3,000 ms`, delta `<= 250 ms` | `8/8` (`100%`) authN rejections; `10` interleaved trials; bare `p95 = 211.2 ms`, supervised `p95 = 250.6 ms` (`max = 250.6 ms`), delta **`+39.5 ms`** (`auth = 3.3 ms`, `stateFsync = 4.6 ms`, `launch = 242.3 ms`) |
| **S2-2** | **PASS** *(CTO T5)* | Direct cgroup v2 readback (`memory.high=max`, `memory.max=1024M`, `memory.swap.max=0`, `pids.max=256`, `OOMPolicy=stop`), `~/.config/systemd/user.control/` unchanged; dual fork-bomb proof; live `MemoryMax=256M` OOM (`Result=oom-kill`, slice `oom_kill` delta `>= 1`, `swap = 0`, `0` watchdog timeouts, `0` lingering scopes) | `cgroupV2ReadbackVerified = true`, `userControlDirUnchanged = true`; guest `RLIMIT_NPROC` blocked (`pids.peak = 256`); host `pids.max` blocked (`pids.events max` delta `= 24`); OOM `Result=oom-kill` + slice `oom_kill` delta `= 1..2`, `swapCurrentBytes = 0`, `watchdogTimedOut = false`, `lingeringScopes = 0` *(pre-amendment `192M/256M` & `248M/256M` livelock observations preserved below)* |
| **S2-3** | **PASS** | Parent `SIGKILL` reap `p95 <= 1,500 ms` / `max <= 2,000 ms` (`0` orphans); crash-restart union reconcile `<= 3,000 ms` (`0` orphans); live peer spared + post-reconcile death reap `<= 2,000 ms` | Parent kill reap **`p95 = 196.0 ms` / `max = 196.0 ms`** (`0` PID/container/scope orphans); crash reconcile **`156.8 ms`** (`0` orphans, `phantomLaunchingCleaned = true`); `livePeerPreserved = true`; post-reconcile watcher reap **`192.8 ms`** |
| **S2-4** | **PASS** | `bigint` `statfs` blocks tmpfs/ramfs; sibling `ENOENT`; `#9767` indirection blocked pre-launch; `directfs=true` (`overlay2=none` & `root:self`) `<= 6.0x & <= 2,000 ms` with host persistence `true`; `overlay2=all:memory` persistence `false` | `ext4 (0xef53)`, `1,050` files, `5` iters (+1 warmup): `native-bind p50=156.9 / p95=264.7 ms`; `directfs=true/overlay=root:self` **`p50=1,015.9 / p95=1,076.1 ms (4.06x, persist=true)`**; `directfs=true/overlay=none` **`p50=1,070.0 / p95=1,447.8 ms (5.47x, persist=true)`**; `directfs=false/overlay=none` `p50=3,337.2 / p95=3,390.3 ms (12.81x, persist=true)`; `directfs=true/overlay=all:memory` `p50=886.1 / p95=1,073.2 ms (4.05x, persist=false)` |
| **S2-5** | **PASS** | `docker-run-tuple.py check` returns `tuples=3 posture=78e61dbd9b8a` (`0` `--cap-add`); `ADR-122` boot controls verified | `docker-run-tuple:ok tuples=3 posture=78e61dbd9b8a`, `capAdd = 0`, `seccomp-bwrap.json` + `apparmor-soleur-bwrap.profile` + `99-bwrap-userns.conf` + `bwrap-userns-sysctl.service` verified (`web-1 = ubuntu-24.04`, `web-2 = ubuntu-26.04`) |
| **S2-6** | **PASS** | `0` prod runtime edits; Guard 1 AST quarantine green; offline suite `< 10 s`; `ADR-355` stays `proposed` | `prodRuntimeFilesEdited = 0`, Guard 1 `boundary-guard.test.ts` PASS (`6/6`), full S2 offline suite `23/23` PASS in **`3,604 ms`** (live measured in `run-s2-live.ts`, `< 10,000 ms`), `ADR-355` `status: proposed` |
| **S2-7** | **PENDING PHASE B** | Spend-gated Hetzner EU `cpx32` (`ubuntu-26.04`, 4c/8g) parity | Deferred to PR 2 pending Operator Hold `O1` (`run-s2-cpx32-conformance.ts` shipped & offline-tested) |
| **S2-8** | **PENDING PHASE B** | Mandatory CTO T5 `S3-2` streaming-tail on `cpx32` (`socat` vs. pure-JS `.cjs` `node:http` UDS bridge) | Deferred to PR 2 pending Operator Hold `O1` (`uds-streaming-bridge.ts` verified offline at `250/250` deltas, `0` drops, true TCP `RST` `CUT_SHORT` fidelity) |

*Canonical Phase-A SHA-256 reference (`s2-phase-a-local`, `2026-12-29T11:30:42.497Z`, uncontended 6/6 capture):* `141180034870672c0fe20790f006ee80c0ba5c0b8b04ad4f291c02339fce7801`. *Measured `S2-6` live Vitest verification run (`2026-12-29T11:34:24.554Z`):* `offlineSuiteDurationMs = 3,604.1 ms` (6233 ms under load 11.2; 9516 ms under load 33.2).

### Preserved Pre-Amendment `S2-2` Kernel Livelock Evidence (`2026-12-29`)

| Probe Config (`MemorySwapMax=0`, `OOMPolicy=stop`) | Outcome | Peak Memory | `Result` | Slice `oom_kill` Delta |
|---|---|---|---|---|
| `MemoryHigh=192M / MemoryMax=256M` (original pre-run probe) | `30 s` watchdog timeout | `208 MiB` | `success` | `0` |
| `MemoryHigh=248M / MemoryMax=256M` (`8 MiB` gap diagnostic) | `12 s` timeout | `256.0 MiB` | `success` | `0` |
| `MemoryHigh=infinity (omitted) / MemoryMax=256M` (CTO T5 amended) | Clean OOM kill in **`1,342 ms`** | `256.0 MiB` | `oom-kill` (`stop-sigterm`) | `2` |

## Supervisor API Specification (Stage-1 Contract Feeding `ADR-355`)

### Control Socket & Authentication (`peercred-server.ts` + `launch-claim.ts`)

- **Transport:** Host-local `AF_UNIX` `SOCK_STREAM` (`0700` dir / `0600` socket via `umask 0177` locally; `0750 root:soleur-app` / `0660` cross-UID mode on `web-1`/`web-2`), `< 100`-byte `sun_path`, `lstat` + `S_ISSOCK` verified before stale `ECONNREFUSED` unlink, `64`-connection cap, `5,000 ms` initial-frame read timeout, `64 KiB` pre-allocation cap, zero trailing bytes allowed post-launch.
- **Kernel Peer AuthN (`TASTE-2`):** Zero-dependency `python3` stdlib `selectors` acceptor extracts kernel-atomic `(pid, uid, gid)` via `struct.unpack("=iII", sock.getsockopt(SOL_SOCKET, SO_PEERCRED, 12))`, rejects `pid <= 0` or unmapped `0xffffffff`, checks `uid ∈ allowedCallerUids`, and double-stats `/proc/<pid>/stat` field 22 (`starttime`) both before and after `/proc/<pid>/cgroup` to eliminate PID-reuse TOCTOU.
- **Signed Single-Use Launch Claim:** Control plane holds Ed25519 private key; host supervisor holds verify-only public key (Threat `T6`). Envelope `{ payloadJson, signatureBase64 }` is verified over domain-separated raw UTF-8 bytes `Buffer.concat(["soleur-s2-launch-claim-v1\0", payloadJson])` **before** `JSON.parse` + `z.strictObject`:
  - `protocolVersion: 1`, `jti`, strict regex `tenantId` / `workspaceId` (`/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$/`), `canonicalWorkspacePath`, optional `subrepoRelPath` (passed strictly via container `process.cwd`, never changing host bind root), `callerUid === peer.uid`, `0 < expiresAtMs - issuedAtMs <= 30_000`, `issuedAtMs <= now + 5_000`, `now <= expiresAtMs`, and strict restart floor `issuedAtMs >= supervisorStartedAtMs`.
  - Synchronous consume in a capped (`10,000`) fail-closed `JtiReplayCache` (`replay_cache_saturated`, never evicting live `jti`).
- **`#9767` Workspace Bind-Source Confinement:** Validates `tenantId`/`workspaceId` before path join, resolves `realTenantRoot = realpathSync(tenantRoot)`, walks every segment downward with `lstatSync` rejecting symlinks, verifies trailing-separator prefix confinement, enforces fail-closed `bigint` `statfs` (`0xef53n`, rejecting `0x01021994n`/`0x858458f6n`), and binds strictly the workspace root with `"bind"` (never `"rbind"`), `nodev,nosuid`.

### Runtime-Agnostic Backend Seam & S0 (`#9859`) Runtime Comparison (`TASTE-1`)

`S2SupervisorDaemon` delegates runtime mechanics through a 4-method `SandboxRuntimeBackend` interface (`launch(spec)`, `reap(handle)`, `listRuntimeSandboxes()`, optional `inspectResources(handle)`):

| Candidate Backend | Strengths | Trade-offs / S0 (`#9859`) Handoff Notes |
|---|---|---|
| **`DirectRunscBackend`** *(built & verified in S2)* | Zero root daemon dependency locally (`$0.00` unprivileged `systemd --user`); PID-0 `ADR-161` cgroup v2 enforcement without experimental `runsc -systemd-cgroup`; `+39.5 ms` orchestration overhead; simple atomic state + union reconciler. | Supervisor owns OCI bundle lifecycle, `runsc delete --force`, and scope teardown directly; no built-in OCI image pull/layer store (Stage-1 uses host rootfs / pinned read-only binds). |
| **`ContainerdRunscBackend`** *(`io.containerd.runsc.v1`, S0 Arm A comparison)* | Standard CRI/OCI image unpacking, shim-v2 process supervision, `SystemdCgroup = true` integration, mature multi-container event stream. | Requires root `containerd.service` daemon + shim-v2 recovery testing (unmeasured in S2); extra shim memory/latency hop per sandbox. Must be measured live in S0 if Arm A selects `containerd`. |
| **`AgentSandboxClaimAdapter`** *(`k3s` + `agent-sandbox`, S0 Arm B/C comparison)* | Declarative `SandboxClaim` CRDs, warm-pool pod scheduling, native Kubernetes network/storage primitives. | Shrinks S2 supervisor to a thin claim translator; introduces `k3s` control-plane RAM overhead (~500–800 MiB) on an 8-GiB single host and requires S0 Arm B TCO/latency comparison. |

## Trade-Offs, Residuals, & Stage-1 Sizing Caveats

1. **`BindsTo=soleur-runsc-supervisor.service` Deploy Blast Radius vs. Decoupled Hot-Restart (`TASTE-3`):**
   - Under CTO `T2`, attaching `BindsTo=soleur-runsc-supervisor.service` on system-bus scopes guarantees zero surviving sandbox PIDs immediately if the supervisor dies or is stopped (verified in Phase B `S2-7` alongside post-restart `runsc delete --force` state cleanup).
   - **Stage-1 deploy trade-off:** Any restart or upgrade of `soleur-runsc-supervisor.service` terminates all active tenant sandboxes on that host (recovering cleanly via `ADR-355` `T13` DB history replay, losing only in-turn prompt cache). Stage-1 deploys should either drain active sessions per `ADR-143` before restarting the supervisor unit or evaluate decoupling `BindsTo=` in favor of `S2-3`'s hot-restart union reconciler (which proved live-peer preservation + `192.8 ms` post-reconcile death reaping).
2. **`--directfs=true` Sentry Blast-Radius Residual (`ADR-355` Threats `T3`/`T5`):**
   - `S2-4` re-confirmed `--directfs=false` (gofer) fails I/O at `12.81x` (`3,390 ms`), whereas `--directfs=true --overlay2=root:self` clears at `4.06x` (`1,076 ms`). Adopting `--directfs=true` keeps the documented sentry privilege residual (direct host-FD access inside sentry on sentry RCE), mitigated by pinned `runsc` `release-20261226.0`, `noNewPrivileges`, empty capabilities, `RLIMIT_NPROC=256`, and zero device nodes.
3. **CPO & CTO `T5` Memory/PID Sizing Caveats for Stage 1:**
   - `MemoryMax=1024M` and `TasksMax=256` / `RLIMIT_NPROC=256` are locked as **Stage-1 co-located 4-vCPU / 8-GiB `cpx32` / enforcement-probe ceilings** (keeping `<= 4` concurrent sandboxes safely under the `4608M` fleet slice `MemoryHigh`).
   - Because `ADR-161` observed desktop `claude + tsc + vitest` reaching `3.85 GiB` on large TypeScript monorepos and CTO `T5` removes per-sandbox `MemoryHigh` soft-reclaim headroom, Stage 1 must (a) surface `Result=oom-kill` distinctly as an out-of-memory limit message to tenants, (b) enforce explicit supervisor admission concurrency capping (`<= 4` on `cpx32`) + fleet slice `memory.events high` telemetry, and (c) measure real monorepo build/test peak RSS & PID counts in Phase B (`S2-7`) before locking tenant-facing defaults on dedicated Stage-2 hosts.

## `web-1` / `web-2` `ADR-122` Posture Audit (`S2-5`)

| Control | Current `main` (`web-1` `ubuntu-24.04` / `web-2` `ubuntu-26.04`) | Stage-1 Dual-Path (Canary `runsc` + Legacy `bwrap`) | Post-Stage-2 Tightening (Zero In-Container `bwrap`) |
|---|---|---|---|
| Container `--cap-add SYS_ADMIN` | **Removed (`0` across all 3 tuples, `posture=78e61dbd9b8a`)** | **Unchanged (`0` `--cap-add`)** | **Unchanged (`0` `--cap-add`)** |
| AppArmor (`soleur-bwrap`) | Delivered at boot via `soleur-host-bootstrap.sh` (`apparmor_parser -r`) | Retained for non-canary / cron `bwrap` callers | Drop custom `userns` allowance; revert to minimal Docker default profile |
| Seccomp (`soleur-bwrap.json`) | Delivered at boot (`/etc/docker/seccomp-profiles/soleur-bwrap.json`) | Retained for non-canary / cron `bwrap` callers | Drop `unshare(CLONE_NEWUSER)` / `pivot_root` / `mount` exemptions |
| Host `userns` sysctl | `99-bwrap-userns.conf` + `bwrap-userns-sysctl.service` (`userns=0`) | Retained while in-container `bwrap` remains active | Remove override; restore Ubuntu `26.04` `apparmor_restrict_unprivileged_userns=1` default |
| Supervisor mount in app container | None | Single host UDS dir (`0750`/`0660`, zero Docker socket, zero host `/proc`) | Same minimal supervisor UDS bind only |

## Phase-B (`cpx32` Conformance — PR 2) Blueprint & Spend Hold (`O1`)

- **Operator Hold `O1` (`operator (money)`):** Pending explicit spend authorization for up to **`$5.00` hard USD NTE cap** (live `2026-12-27` Hetzner `hel1` `cpx32` net rate `EUR 0.0481/hr` + IPv4 `EUR 0.50/mo` -> estimated **`~$0.26` incl. `+20%` VAT ceiling** for `<= 4 h` TTL).
- **Zero-SSH IaC delivery (PR 2, upon `O1` approval):** Disjoint Terraform root `apps/web-platform/infra/s2-cpx32-conformance/` (R2 backend, EU location validation `["hel1", "fsn1", "nbg1"]`, `/v1/server_types` stock + `/v1/servers < 9` slot preflight, deny-all public firewall, zero private-net/volume attachment, zero SSH/`remote-exec`, ingest-only `BETTERSTACK_LOGS_TOKEN` via `curl -q -K -` stdin) + dedicated CI workflow `.github/workflows/s2-cpx32-conformance.yml` (`timeout-minutes: 90`, `scripts/betterstack-query.sh` polling + external SHA-256 verification, separate `teardown` job `needs: run, if: always()` + `teardown_only: true` recovery arm + 4-collection Hetzner API zero-orphan audit) executing `apps/web-platform/test/s2-runsc-supervisor-spike/run-s2-cpx32-conformance.ts` verbatim.
- **If `O1` is declined or deferred:** `#9844` remains OPEN, CTO T5 (`S3-2` streaming-tail) and CTO R1 tight-margin `cpx32` gates remain UNDISCHARGED, and Stage-1 production merge / flag-enablement stays HARD-BLOCKED.
