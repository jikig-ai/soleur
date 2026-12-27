---
title: "chore: Stage 0 Spike S1b — Kata Containers / Cloud Hypervisor canary on real Node + claude CLI workload"
date: 2026-12-26
slug: chore-s1b-kata-cloud-hypervisor-canary
branch: feat-one-shot-9863-s1b-kata-canary
issue: 9863
closes: [9863]
lane: engineering
type: chore
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

# chore: Stage 0 Spike S1b — Kata Containers / Cloud Hypervisor canary on real Node + `claude` CLI workload

## Enhancement Summary

**Deepened on:** 2026-12-26
**Sections enhanced:** 12 (Overview, Research Reconciliation, Research Insights, Technical Approach, Files to Create/Edit, Open Code-Review Overlap, ADR/C4, User-Brand Impact, Observability, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Risks & Mitigations)
**Research & verification sources used:** Live repository & S1a/S4 precedent audit (`ADR-355`, `ADR-325`, `ADR-354`, `s1a-gvisor-canary-spike-results.md`, `2026-12-26-s1a-gvisor-runsc-systrap-canary-memory-accounting-and-io-findings.md`, `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts`, `workloads.ts`, `run-canary.ts`, `scripts/lint-guard-contract.py`, `scripts/lint-cve-safe-status.py`, `scripts/lint-infra-no-human-steps.py`, `scripts/lint-integration-env-gates.sh`, `scripts/lint-trap-tempfile-ownership.py`), live host KVM & Kata Containers `4.5.0` binary/config verification (`cloud-hypervisor v54.1`, `virtiofsd 1.15.0`, `vmlinux-6.18.62-216`, `configuration-clh-runtime-rs.toml`, `/dev/kvm`, `/dev/vhost-vsock`, `socat` `WITH_VSOCK`, `mkfs.ext4`, `cpio`, `gzip`), and live GitHub issue/PR collision & overlap checks (`#9863`, `#9842`, `#9854`, `#9866`, `#14773`).

### Key Improvements

1. **Preserved S1a Guard 1 Compatibility via Complete S1b Self-Containment:** Auditing `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` revealed that S1a Scan 1 inspects every non-S1a file under `apps/web-platform/test/` and fails if any test file imports `test/gvisor-canary-spike/`. Accordingly, `apps/web-platform/test/kata-canary-spike/` is 100% self-contained (zero imports from `test/gvisor-canary-spike/`) while reproducing the exact same S1a fixture dimensions (1,050-file bare git repo, 24-pkg/576-file offline npm fixture, 2,000-file open/close corpus, real `claude` CLI `2.1.321` + synthetic Anthropic Messages SSE server) for strict apples-to-apples side-by-side comparison.
2. **Eliminated All Four S1a Instrumentation Traps Before Writing Code:** Incorporated every finding from `2026-12-26-s1a-gvisor-runsc-systrap-canary-memory-accounting-and-io-findings.md` directly into S1b's design: (a) non-double-counted `/proc/<pid>/status` memory accounting (`sum(RssAnon) + deduped(RssFile) + max(RssShmem)`) across `cloud-hypervisor` and `virtiofsd` so shared guest-RAM `memfd` mappings are never counted twice; (b) decoupled `S1b-6` streaming-delta latency (`sampleMemory: false`) from dedicated `S1b-7` memory turns so synchronous `/proc` walks never stall the SSE server event loop; (c) strict JSON `parsed.type === "stream_event" && parsed.event?.type === "content_block_delta"` parsing; and (d) pure in-guest `timed-exec.cjs` timing + `--permission-mode dontAsk --allowedTools Bash,Read,Write` + direct `npm-cli.js` invocation.
3. **Unprivileged End-to-End KVM MicroVM Architecture (`$0.00`, Zero `sudo`, Identical dm-crypt `ext4` Storage):** Verified live on this host that `/dev/kvm`, `/dev/vhost-vsock`, `mkfs.ext4 -d`, `cpio`, `gzip`, `socat` (`WITH_VSOCK=1`), and official Kata `4.5.0` `cloud-hypervisor v54.1` + `virtiofsd 1.15.0` (`--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts`) + `vmlinux-6.18.62-216` (`CONFIG_VIRTIO_FS=y`, `CONFIG_VIRTIO_BLK=y`, `CONFIG_VIRTIO_VSOCKETS=y`, `CONFIG_EXT4_FS=y`, `CONFIG_BLK_DEV_INITRD=y`) execute unprivileged without Docker/containerd root daemon mutations or paid cloud spend, on the exact same `/data` (`/dev/mapper/shared` dm-crypt `ext4`) filesystem used by S1a.
4. **Dual Workspace I/O Matrix (`virtiofs` Primary vs. `virtio-blk` Comparison) + Cold & Warm-Pool Start Measurements:** Directly tests Issue `#9863`'s two core hypotheses: (a) warm-pool claim latency (`S1b-1b`) hiding cold microVM boot latency (`S1b-1a`), and (b) `virtiofs` (`--cache=auto`, `queue_size=1024`, Kata's default in `configuration-clh-runtime-rs.toml`) vs. per-session `virtio-blk` (`ext4` image on `/data`) on `git clone`, `npm install`, and 2,000-file open/close workloads.

---

## Overview

Execute Stage 0 Spike **S1b (`#9863`: Kata Containers / Cloud Hypervisor canary on the real Node + `claude` CLI workload)** under Epic `#9842` (`ADR-355`, `ADR-325`) with **zero live production mutations, zero SSH, zero paid cloud spend, and zero real credentials**, producing an apples-to-apples side-by-side decision basis against S1a (`#9843`, merged PR `#14755`, which recorded **FAIL 8/10** with `ADR-325` Flip Fact F2 firing on `S1a-2` `git clone` `5.34x > 4.0x` and non-F2 breach on `S1a-6` streaming tail `+34.0 ms > 25 ms`):

1. **Lock Pre-Run S1b Thresholds into `ADR-355` BEFORE Measuring (Phase 1):** After CTO rulings on `T1–T4` (`knowledge-base/project/specs/feat-one-shot-9863-s1b-kata-canary/decision-challenges.md`), replace the S1b placeholder row in `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, keeping `#9854` and `#9842` OPEN) with locked pre-run numeric pass/fail thresholds across all 10 criteria (`S1b-1a`/`S1b-1b` through `S1b-10`), including the warm-pool vs. cold-start budget, `virtiofs` primary vs. `virtio-blk` comparison rule, per-sandbox microVM memory ceiling, and explicit post-run routing rule.
2. **Build SHA-256-Pinned Kata `4.5.0` Verifier, MicroVM Runner, & Self-Contained Canary Harness (Phase 2):** Build quarantined modules under `apps/web-platform/test/kata-canary-spike/` pinning official Kata Containers `4.5.0` (`kata-static-4.5.0-amd64.tar.zst`, `cloud-hypervisor v54.1`, `virtiofsd 1.15.0`, `vmlinux-6.18.62-216`, `containerd-shim-kata-v2`) by pre-exec SHA-256, enforcing `virtiofsd --sandbox=namespace --seccomp=kill --announce-submounts` confinement and zero host-device passthrough, enforcing fail-closed `statfs` non-`tmpfs`/non-`ramfs` checks on `/workspace` backing storage, and bridging the guest microVM to the local synthetic Anthropic Messages SSE mock server over `virtio-vsock` (`AF_VSOCK`).
3. **Add Always-On Offline Unit & Structural Guard Suites (Phase 2):** Ship fast (`< 10 s`), 100% offline Vitest suites (`boundary-guard.test.ts` Guard 1, `kata-pin.test.ts` Guard 2, `kata-runner.test.ts` Guard 3, `mock-anthropic-sse.test.ts`) with zero unwired boolean-string env gates and zero hard-coded temp-directory path literals so standard GitHub Actions CI runs every guard unconditionally without requiring `/dev/kvm` or Kata binaries.
4. **Execute Live Bare vs. Cloud Hypervisor (`virtiofs` + `virtio-blk` + Cold + Warm-Pool + `N=4` Concurrent) Canary on dm-crypt `ext4` `/data` (Phase 3):** Run `./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts` against the exact same workload dimensions as S1a on real `/data` dm-crypt `ext4` block storage and capture verbatim JSON + Markdown telemetry.
5. **Publish Side-by-Side Results, Update `ADR-355`, Post Epic Go/No-Go, & Apply Conditional TR5 Routing (Phase 4):** Write `knowledge-base/project/s1b-kata-canary-spike-results.md` comparing bare baseline, S1a gVisor (`--directfs=true` & `--directfs=false`), and S1b Kata Cloud Hypervisor (`virtiofs` & `virtio-blk`) across every criterion, update `ADR-355`'s Stage-0 status table (retaining `status: proposed` and `#9854` OPEN), document learnings in `knowledge-base/project/learnings/`, post the Epic `#9842` go/no-go summary comment, and open the conditional TR5 fallback design issue if both S1a and S1b fail.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase & Environment Reality (verified 2026-12-26) | Plan Response |
|---|---|---|
| Issue `#9863` Method says "On one KVM-capable node (Hetzner Robot AX42 or equivalent; see S11), run the SAME workload and benchmarks as S1a". | Stage-0 zero-prod-mutation / zero-SSH / zero-paid-spend discipline precludes provisioning a paid Hetzner Robot AX42 (`EUR 97.30/mo + EUR 49 setup`) during a spike PR before S11 (`#9866`) designs bare-metal IaC. Locally, Linux `7.3.10-6-omarchy` x86_64 (16 vCPU i7-1360P, 30.95 GiB RAM, `/dev/kvm` `0666` `KVM_OPEN_OK`, `/dev/vhost-vsock` `0666`, dm-crypt `ext4` `/data` — identical host and block storage to S1a!) runs official Kata `4.5.0` `cloud-hypervisor v54.1` + `virtiofsd 1.15.0` + `vmlinux-6.18.62-216` unprivileged at `$0.00` spend. | Execute S1b locally on `/dev/kvm` + dm-crypt `ext4` `/data` at `$0.00` spend on the exact same machine as S1a (making S1a vs. S1b directly hardware-controlled!), disclose local-vs-AX42 hardware-parity and direct-CLH-vs-`containerd-shim-kata-v2` caveats explicitly, and require S11 (`#9866`) / S0 Arm C (`#9859`) target-host AX42 verification if Kata advances (decision T2). |
| Issue `#9863` says "Pin a Kata release past the reported virtiofs guest-to-host escape (CVE-2026-47243; verify status for 4.x)." | Verified live against upstream `kata-containers/kata-containers`: official release `4.5.0` (`2026-12-18T16:44:04Z`) is `ahead_by: 2413` past `3.31.0` and `ahead_by: 2519` past commit `555b7738fe2f699af6d57712cf75330f012b4e3b` (`"runtime-rs: align virtiofsd args on runtime-go"`). `kata-static-4.5.0-amd64.tar.zst` bundles `cloud-hypervisor v54.1`, `virtiofsd 1.15.0` (supporting `--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts` unprivileged), `vmlinux-6.18.62-216`, and `containerd-shim-kata-v2`, all with verified SHA-256 digests. | Pin strictly to official Kata Containers `4.5.0` with fail-closed pre-exec SHA-256 verification on the archive and extracted binaries, enforce `virtiofsd --sandbox=namespace --seccomp=kill --announce-submounts`, enforce zero host-device passthrough in Cloud Hypervisor args, and verify inside-guest device/path confinement (`S1b-10`, Guard 2). |
| Reusing S1a's `apps/web-platform/test/gvisor-canary-spike/` modules directly would avoid duplicating fixture code. | `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts:75-85` scans every non-S1a file under `apps/web-platform/test/` and fails CI if any external test imports `test/gvisor-canary-spike/`. | Keep `apps/web-platform/test/kata-canary-spike/` 100% self-contained with zero imports from `test/gvisor-canary-spike/` while matching S1a's exact fixture shapes (1,050-file bare git repo, 24-pkg/576-file offline npm fixture, 2,000-file open/close corpus, 50-delta SSE pacing, real `claude` CLI `2.1.321`). |
| Issue `#9863` calls for `outbound HTTPS` and `bun/npm install` on the real hosted-agent workload. | Production `apps/web-platform/Dockerfile` runs `node:24-trixie-slim` with `npm` (not `bun`), pinning `@anthropic-ai/claude-agent-sdk@0.3.321` and `@anthropic-ai/claude-code@2.1.321` (native ELF binary). Live Anthropic WAN traffic injects 300–2,000 ms jitter and requires real keys. Inside an unprivileged KVM microVM, `tap` networking requires root/`CAP_NET_ADMIN`, whereas `virtio-vsock` (`AF_VSOCK`, `socat WITH_VSOCK=1`) works unprivileged with sub-millisecond latency. | Benchmark offline local-tarball `npm install --offline --prefer-offline` as primary (matching S1a) and bridge guest loopback `ANTHROPIC_BASE_URL=http://127.0.0.1:<port>` over `virtio-vsock` (`CID=2`) to the host's local synthetic Anthropic Messages SSE mock server (zero real keys, zero `sudo`, zero WAN jitter); note `virtio-vsock` vs. full `tap`/netns egress as an explicit caveat owned by S5 (`#9847`). |
| Standard `containerd` + `kata-runtime` OCI launch would match Kubernetes runtime-rs orchestration. | Running `containerd` + `containerd-shim-kata-v2` + CNI requires root daemon privileges (`NO_PASSWORDLESS_SUDO` verified on this host). Direct `cloud-hypervisor v54.1` + `virtiofsd 1.15.0` + `vmlinux-6.18.62-216` exercises the exact same KVM hypervisor, guest Linux kernel, `virtio-fs` daemon flags (`configuration-clh-runtime-rs.toml`), and `virtio-blk` / `virtio-vsock` data paths unprivileged. | Drive `cloud-hypervisor v54.1` + `virtiofsd 1.15.0` + `vmlinux-6.18.62-216` directly using the exact `configuration-clh-runtime-rs.toml` virtiofs parameters (`cache=auto`, `queue_size=1024`, `announce_submounts`), SHA-256-verify `containerd-shim-kata-v2` alongside the executed binaries, and document the `containerd`/shim control-plane delta (`~50–150 ms` spawn overhead) as an explicit caveat verified in S0 Arm C (`#9859`). |

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues & PRs verified live (2026-12-26):**
  - `#9863` (`OPEN`, `spike(S1b): Kata Containers (Cloud Hypervisor) canary on the real workload`), sibling of closed S1a (`#9843`, merged PR `#14755`, commit `67bc22df18`), under Epic `#9842` (`OPEN`) and tracking ADR issue `#9854` (`OPEN`).
  - S11 (`#9866`, `OPEN`, `spike(S11): KVM-capable EU node verification and bare-metal IaC path`) remains unrun; S1b does not touch Terraform or Hetzner Robot APIs.
  - S4 (`#9846`, merged PR `#14728`) passed; S1a (`#9843`, merged PR `#14755`) failed `2/10` criteria (`S1a-2` `git clone` `p95=976.2 ms` vs `182.9 ms` bare = `5.34x > 4.0x` directfs / `28.50x` gofer; `S1a-6` streaming-delta `p95=39.0 ms` vs `5.0 ms` bare = `+34.0 ms > 25 ms`), firing `ADR-325` Flip Fact F2 and routing directly to S1b (`#9863`).
- **Collision pre-check (`bash plugins/soleur/scripts/collision-precheck.sh 9863`):** Returned `SOLEUR_COLLISION exit=10 prs=14773 foreign=2497824,2497971`. PR `#14773` is **this branch's own draft PR** (`feat-one-shot-9863-s1b-kata-canary`); the two `test-all.sh` PIDs belong to an unrelated prepush lane scratch directory (`~/.cache/soleur/tmp/prepush-lane.U70emv3u`), not `#9863`. No conflicting PR or competing S1b worktree exists.
- **Official Kata Containers `4.5.0` static release provenance verified live:**
  - Release tag: `4.5.0` (`2026-12-18T16:44:04Z`), `ahead_by: 2413` past `3.31.0`, `ahead_by: 2519` past commit `555b7738fe2f699af6d57712cf75330f012b4e3b` (`"runtime-rs: align virtiofsd args on runtime-go"`).
  - Archive `kata-static-4.5.0-amd64.tar.zst`: `sha256:959bbddf993cfb1d6ea2be6f1247f580d0ce6a27e6e1f63a9622b0cb751e10ad` (already staged locally in `~/.cache/soleur-s1b-kata/`).
  - `cloud-hypervisor v54.1`: `sha256:974c496f604a67b0cb521d4560ebfb9a262a08b5b7e38eb03b6389b56476f21e`
  - `virtiofsd 1.15.0`: `sha256:008d5bae96c30a508b8ad75f743060b110abe7b9cee0112c4acb815ce6124781` (verified flags: `--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts`)
  - Kata guest kernel `vmlinux-6.18.62-216`: `sha256:7556d75e571de7b40dfb4ab61929d7cd83516ad0994ad94eb8230962688764d6` (`CONFIG_VIRTIO_FS=y`, `CONFIG_VIRTIO_BLK=y`, `CONFIG_VIRTIO_VSOCKETS=y`, `CONFIG_EXT4_FS=y`, `CONFIG_OVERLAY_FS=y`, `CONFIG_BLK_DEV_INITRD=y`, `CONFIG_DEVTMPFS=y`, `CONFIG_TMPFS=y`)
  - `containerd-shim-kata-v2`: `sha256:a0dd8535230571aecbd87178946b72c68ed7df4b5f98a4decd6a9630e2b267c7`
  - Default Kata CLH config (`configuration-clh-runtime-rs.toml`): `default_vcpus=1`, `default_memory=2048`, `shared_fs="virtio-fs"`, `virtio_fs_cache="auto"`, `virtio_fs_queue_size=1024`, `virtio_fs_extra_args=["-o", "announce_submounts"]`, `sandbox_cgroup_only=true`.
- **Local host & toolchain verified live (2026-12-26):**
  - Host: Linux `7.3.10-6-omarchy` x86_64, 16 vCPU (13th Gen i7-1360P), 30.95 GiB RAM, unprivileged user (`NO_PASSWORDLESS_SUDO`).
  - Devices: `/dev/kvm` (`crw-rw-rw-`, `KVM_OPEN_OK`), `/dev/vhost-vsock` (`0666`), `/dev/net/tun` (`0666`), `/dev/fuse` (`0666`).
  - Block storage: `/data` (`/dev/mapper/shared`, dm-crypt `ext4` — identical block storage to S1a!).
  - Guest image & transport tools: `mkfs.ext4` / `mke2fs`, `cpio`, `gzip`, `zstd`, `tar`, `socat` (`WITH_VSOCK=1`, `WITH_UNIX=1`, `WITH_TCP=1`), `node v26.15.1`, `git 2.56.1`, repo-pinned `claude` CLI `2.1.321` (`apps/web-platform/node_modules/.bin/claude`).

### Mechanism Minimality Gate (Phase 0.6b)

#### Property List (Observable Outcomes Required by `#9863`, `ADR-355`, & `ADR-325`)

1. **P1 (Pre-run threshold lock):** Numeric pass/fail thresholds for S1b (`S1b-1a`/`S1b-1b` cold & warm-pool start, `S1b-2..S1b-10` matching S1a criteria plus per-sandbox microVM memory ceiling, `virtiofs` vs. `virtio-blk` arm rule, and post-run routing rule) are committed in `ADR-355` **before** benchmark execution, keeping `ADR-355` `status: proposed` and `#9854`/`#9842` OPEN.
2. **P2 (Supply-chain pin & `virtiofsd`/guest-device confinement):** Official Kata `4.5.0` static release archive and extracted binaries (`cloud-hypervisor v54.1`, `virtiofsd 1.15.0`, `vmlinux-6.18.62-216`, `containerd-shim-kata-v2`) pass fail-closed pre-exec SHA-256 verification; `virtiofsd` runs strictly with `--sandbox=namespace --seccomp=kill --announce-submounts`; Cloud Hypervisor CLI rejects host device/PCI/VFIO passthrough; and an inside-guest probe proves zero host block/char/KVM/cuse devices and workspace boundary confinement (`S1b-10`).
3. **P3 (Representative block-backed `virtiofs` vs. `virtio-blk` file-I/O comparison):** File-I/O benchmarks (`git clone` 1,050 files, `npm install --offline` 24 pkgs/576 files, 2,000-file open/close corpus) execute on verified non-`tmpfs`/non-`ramfs` dm-crypt `ext4` `/data` storage comparing bare baseline vs. Kata Cloud Hypervisor `virtiofs` (primary gate) and `virtio-blk` `ext4` image (comparison arm) using pure in-guest timing (`timed-exec.cjs`).
4. **P4 (Cold-start vs. warm-pool start & real Node + `claude` CLI SSE latency):** Both full KVM microVM cold start (`S1b-1a`) and warm-pool claim start (`S1b-1b`) are measured (`N >= 10`), and real pinned `claude` CLI `2.1.321` runs inside the Kata guest kernel (`6.18.62-216`) against the local synthetic Anthropic Messages SSE mock server via `virtio-vsock`, measuring tool-call round-trip (`S1b-5`), streaming-delta tail latency (`S1b-6`, `sampleMemory: false`, strict `stream_event` JSON parser), and guest-kernel compatibility (`S1b-9`).
5. **P5 (MicroVM memory accounting & `N=4` concurrent scaling):** Host physical RSS per microVM (`S1b-7`: `cloud-hypervisor` + `virtiofsd` non-double-counted `RssAnon + deduped RssFile + max RssShmem`, plus observational raw `VmHWM`) and `N=4` concurrent Cloud Hypervisor microVMs (`S1b-8`) are measured with zero crashes, zero OOMs, and zero cross-VM workspace leaks.
6. **P6 (Zero production mutation, S1a guard preservation, & always-on offline CI suites):** All S1b code lives strictly under `apps/web-platform/test/kata-canary-spike/` with zero production file edits, zero imports from `test/gvisor-canary-spike/`, zero real credentials, zero unwired boolean-string env gates, zero hard-coded temp-directory base literals, and three mutation-tested guards (`Guard 1`, `Guard 2`, `Guard 3`) running unconditionally in Vitest `unit`.
7. **P7 (Side-by-side S1b vs. S1a results note, `ADR-355` update, epic go/no-go, & conditional TR5 routing):** `knowledge-base/project/s1b-kata-canary-spike-results.md` records verbatim raw measurements side-by-side with S1a, explicit hardware/shim caveats, and an explicit `## Verdict: PASS` or `## Verdict: FAIL`; updates `ADR-355`; posts the Epic `#9842` go/no-go comment; and opens the conditional TR5 fallback issue if both S1a and S1b fail.

#### Cut List (Removed Before Design)

- **Provisioning a paid Hetzner Robot AX42 bare-metal server inside S1b PR** → buys target bare-metal CPU match → **cut**: violates zero-prod-mutation / zero-SSH / zero-paid-spend Stage-0 discipline and belongs to S11 (`#9866`); local `/dev/kvm` Linux host on identical `/data` dm-crypt `ext4` storage provides a strictly controlled apples-to-apples comparison against S1a while deferring AX42 IaC to S11 if Kata passes (decision T2).
- **Installing root `containerd` / `k3s` / CNI / `tap` networking on the host** → buys full k3s orchestration → **cut**: requires root privileges (`NO_PASSWORDLESS_SUDO`) and belongs to S0 Arm C (`#9859`) / S5 (`#9847`); direct `cloud-hypervisor v54.1` + `virtiofsd 1.15.0` + `vmlinux-6.18.62-216` + `virtio-vsock` exercises the real KVM microVM, Kata guest kernel, and `virtiofs`/`virtio-blk` data paths unprivileged.
- **Sharing runtime modules by importing `apps/web-platform/test/gvisor-canary-spike/*`** → avoids ~300 LOC of fixture duplication → **cut**: directly violates S1a's existing `boundary-guard.test.ts` Scan 1 (which fails CI if any non-S1a file under `test/` imports `test/gvisor-canary-spike/`). Keeping S1b self-contained preserves S1a's guard unmodified.
- **New `.github/workflows/s1b-kata-canary.yml` workflow** → buys manual CI dispatch → **cut**: standard GitHub-hosted runners lack reliable `/dev/kvm` + dm-crypt `ext4` parity and add permanent workflow maintenance for a one-off Stage-0 spike; standalone `./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts` + always-on offline Vitest suites cover both live measurement and CI verification.
- **Live Anthropic API calls with real BYOK credentials** → buys live model responses → **cut**: adds paid spend, credential risk, and 300–2,000 ms WAN variance that masks microVM + vsock streaming overhead.

### Institutional Learnings Applied

- **`2026-12-26-s1a-gvisor-runsc-systrap-canary-memory-accounting-and-io-findings.md`:**
  1. Compute host memory via order-independent non-double-counted `/proc/<pid>/status` (`sum(RssAnon) + sum(max RssFile per exe) + max(RssShmem)`) across `cloud-hypervisor` + `virtiofsd` PIDs (because `cloud-hypervisor` passes guest RAM via `memfd` shared with `virtiofsd`, so naive `VmRSS`/`VmHWM` summation double-counts the guest RAM!).
  2. Decouple `S1b-6` streaming-delta latency (`sampleMemory: false`) from dedicated `S1b-7` memory turns so synchronous `/proc` scans never stall the mock SSE server's Node event loop.
  3. Parse `claude --output-format stream-json --verbose --include-partial-messages` strictly when `parsed.type === "stream_event" && parsed.event?.type === "content_block_delta"`.
  4. Time `S1b-2`/`S1b-3` inside the guest via `timed-exec.cjs`, resolve `npm-cli.js` directly instead of `mise` shims, invoke `claude` with `--permission-mode dontAsk --allowedTools Bash,Read,Write`, and seed custom `NodeJS.ProcessEnv` with `{ NODE_ENV: process.env.NODE_ENV }`.
  5. Verify extracted ELF binary SHA-256 on an open file descriptor (`fstatSync(fd).isFile()`) **before** invoking `--version` or launching any process.
- **`2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`:** Never benchmark disk I/O on `tmpfs`/`ramfs`; check `statfsSync(dir).type` fail-closed for both `virtiofs` workspace directories and `virtio-blk` `.ext4` image parent directories, avoid hard-coded temp-root string literals in TS files (`scripts/lint-trap-tempfile-ownership.py`), and keep `scripts/lint-integration-env-gates.sh` 100% clean.
- **`2026-12-24-a-node-relay-ends-in-more-ways-than-its-happy-path-and-each-way-needs-its-own-answer.md` (`ADR-354`):** Preserve `ADR-354` custom-base-URL env invariants (`CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1`, `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000`, `POST /v1/messages` + `POST /v1/messages/count_tokens`) across the guest-to-host SSE bridge.
- **`2026-03-20-review-gate-promise-leak-abort-timeout.md`:** Use `.unref()` + `clearTimeout` in `finally` on every timer in the SSE server, vsock bridge, and microVM runner, and unconditionally `SIGKILL`/reap `cloud-hypervisor` + `virtiofsd` child processes on exit or timeout.

### CI & Repository Guard Constraints Discovered

- **`apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts`:** Forbids any file outside `test/gvisor-canary-spike/` from importing `test/gvisor-canary-spike/`. S1b MUST NOT import from `test/gvisor-canary-spike/`.
- **`apps/web-platform/test/repo-wide-containment.test.ts`:** Scans raw text (including comments) for `../../../` hops and repo-root tokens (`GIT_ROOT`, `findRepoRoot`, `repoRoot`, `REPO_ROOT`, `repo_root`, `--show-toplevel`). All files under `apps/web-platform/test/kata-canary-spike/` stay strictly app-local (depth 2: `path.resolve(THIS_DIR, "..", "..")`).
- **`apps/web-platform/test/eslint-config.test.ts` & `eslint.config.mjs`:** Zero new ESLint errors or warnings; use binding-less `catch { /* reason */ }` everywhere.
- **`scripts/lint-integration-env-gates.sh`:** Forbids unwired boolean-string env-flag gates in `apps/web-platform/{test,lib}/**/*.{ts,tsx}`.
- **`scripts/lint-trap-tempfile-ownership.py`:** Forbids hard-coded temp-directory path literals in TS test files; always use `os.tmpdir()`, `path.join(os.homedir(), ...)`, or CLI flags.
- **`scripts/lint-cve-safe-status.py`:** Forbids pairing any CVE/GHSA/DSA/DLA ID with status words in any `knowledge-base/**` window.
- **`scripts/check-adr-ordinals.sh`:** `ADR-355` keeps zero `adr:` frontmatter key and `status: proposed`.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (stack=nextjs; dirs=`apps/web-platform`)

*(S1b touches zero App Router/Pages Router routes, zero `"use client"` components, and zero `"use server"` actions; all TypeScript code is quarantined Node.js spike/test harness code under `apps/web-platform/test/kata-canary-spike/`.)*

## Problem Statement

Stage 0 Spike S1a (`#9843`, merged PR `#14755`) demonstrated that gVisor `runsc` `systrap` (`--directfs=true`) passed 8/10 locked criteria on real dm-crypt `ext4` storage, but failed `S1a-2` (`git clone` `p95=976.2 ms` vs. `182.9 ms` bare = `5.34x > 4.0x`, while `--directfs=false` gofer degraded to `28.50x`) and `S1a-6` (streaming-delta tail `+34.0 ms > 25 ms`), firing `ADR-325` Flip Fact F2.

Before Epic `#9842` decides among adopting Kata Containers (Cloud Hypervisor) on bare-metal KVM (`ADR-355` Option 2 / S0 Arm C), accepting gVisor `--directfs=true` via an explicit ratio amendment, pursuing a compliant managed platform (`ADR-325` Decision 3 + CLO gates), or opening the conditional TR5 hardened shared-kernel fallback rung (`ADR-355` Option 3), **Stage 0 Spike S1b (`#9863`)** must empirically measure Kata Containers (`4.5.0`) + Cloud Hypervisor (`v54.1`) + `virtiofsd` (`1.15.0`) + guest kernel `vmlinux-6.18.62-216` on the **exact same real workload and dm-crypt `ext4` block storage**, comparing `virtiofs` vs. `virtio-blk` workspace I/O, cold start vs. warm-pool start, and per-sandbox microVM memory overhead against numeric thresholds locked in `ADR-355` before running.

## Proposed Solution

Execute Spike S1b in four ordered phases:

1. **Phase 1 — Lock Pre-Run S1b Thresholds into `ADR-355` (Before Measuring):** After CTO rulings on `T1–T4` (`decision-challenges.md`), commit the locked `### Spike S1b (#9863) — Locked Pre-Run Criteria` table (`S1b-1a`/`S1b-1b` through `S1b-10`) and post-run routing rule into `ADR-355` (`status: proposed`, keeping `#9854` and `#9842` OPEN).
2. **Phase 2 — Build Quarantined S1b Harness + Offline Vitest Unit & Guard Suites:** Create self-contained TypeScript modules under `apps/web-platform/test/kata-canary-spike/` covering SHA-256 pinning (`kata-pin.ts`), unprivileged read-only `ext4` runtime rootfs + initramfs builder (`guest-image.ts`), Cloud Hypervisor + `virtiofsd` + `virtio-vsock` microVM lifecycle & memory sampler (`kata-runner.ts`), local synthetic Anthropic Messages SSE mock server (`mock-anthropic-sse.ts`), identical S1a-parity fixture/workload/scoring helpers (`workloads.ts`), standalone canary driver (`run-canary.ts`), and 4 always-on offline Vitest suites (`boundary-guard.test.ts` Guard 1, `kata-pin.test.ts` Guard 2, `kata-runner.test.ts` Guard 3, `mock-anthropic-sse.test.ts`).
3. **Phase 3 — Execute Live Bare vs. Cloud Hypervisor (`virtiofs` + `virtio-blk` + Cold + Warm-Pool + `N=4` Concurrent) Benchmarks on dm-crypt `ext4` `/data`:** Run `./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts` against SHA-256-verified Kata `4.5.0` binaries on `/data` dm-crypt `ext4` storage, measuring every criterion `S1b-1a`/`S1b-1b`..`S1b-10` across bare baseline, Kata `virtiofs` (primary), and Kata `virtio-blk` (comparison).
4. **Phase 4 — Publish Side-by-Side Results, Update `ADR-355`, Capture Learnings, Post Epic Go/No-Go, & Apply Conditional TR5 Routing:** Write `knowledge-base/project/s1b-kata-canary-spike-results.md` (verbatim raw numbers + S1b vs. S1a comparison table + caveats + `## Verdict: PASS|FAIL`), update `ADR-355`'s Stage-0 status table, write the S1b learning file, run all local verification gates, and (via parent after merge/review) post the Epic `#9842` go/no-go comment and open the conditional TR5 issue if both S1a and S1b fail.

## Technical Approach

### MicroVM Execution & Isolation Architecture

```text
apps/web-platform/test/kata-canary-spike/ (100% self-contained; zero imports from prod or S1a)
==============================================================================================
[1] kata-pin.ts (Kata 4.5.0 Supply-Chain Pin & Fail-Closed Pre-Exec SHA-256 Verifier)
    - Pinned release: Kata Containers 4.5.0 (2026-12-18; ahead_by 2519 past 555b7738fe2f)
    - Pre-exec open-fd fstatSync().isFile() + SHA-256 verification on:
        * kata-static-4.5.0-amd64.tar.zst (959bbddf...)
        * cloud-hypervisor v54.1           (974c496f...)
        * virtiofsd 1.15.0                 (008d5bae...)
        * vmlinux-6.18.62-216              (7556d75e...)
        * containerd-shim-kata-v2          (a0dd8535...)
    - Validators (Guard 2):
        * validateVirtiofsdArgs(): requires --sandbox=namespace, --seccomp=kill,
          --announce-submounts; rejects --sandbox=none, --seccomp=none, root "/" shared-dir
        * validateClhArgs(): requires pinned kernel, shared=on memory (for virtiofs);
          rejects --device, --vdpa, --pmem, and any host /dev/* disk passthrough

[2] guest-image.ts (Unprivileged Read-Only Runtime Image + Minimal Initramfs Builder)
    - Builds once per run (zero sudo):
        * Read-only ext4 runtime rootfs (`mkfs.ext4 -d`) holding minimal runtime libs
          (/usr/lib, /lib64, /bin/sh, /usr/bin/bash, /usr/bin/git, /usr/bin/socat, /etc/ssl,
          Node v26.15.1, npm-cli.js, pinned claude CLI 2.1.321 + Agent SDK) -> attached as
          --disk path=runtime-rootfs.ext4,readonly=on (/dev/vda)
        * Tiny cpio+gzip initramfs (`init` script) that:
            1. Mounts devtmpfs /dev, proc /proc, sysfs /sys, tmpfs /tmp & /home/sandbox & /run
            2. Mounts read-only /dev/vda at /mnt/root and switch_root/chroot-execs guest agent
            3. Mounts /workspace as EITHER:
               - Arm 1 (virtiofs primary): `mount -t virtiofs workspace /workspace`
               - Arm 2 (virtio-blk comparison): `mount -t ext4 /dev/vdb /workspace`
            4. Starts guest loopback HTTP->vsock forwarder:
               `socat TCP-LISTEN:18080,bind=127.0.0.1,reuseaddr,fork VSOCK-CONNECT:2:18080`
            5. Starts guest command runner listening on AF_VSOCK port 19000 (enabling both
               cold-start boot timing and warm-pool claim execution over persistent vsock)

[3] kata-runner.ts (Cloud Hypervisor + virtiofsd + virtio-vsock Driver & Memory Sampler)
    - assertBlockBackedFilesystem() rejects TMPFS_MAGIC (0x01021994) & RAMFS_MAGIC (0x858458f6)
      for BOTH virtiofs workspace dirs AND virtio-blk .ext4 image parent dirs (Guard 3)
    - Launches per-session virtiofsd 1.15.0 (Arm 1):
      --shared-dir <workspaceDir> --socket-path <vfs.sock> --sandbox=namespace
      --seccomp=kill --cache=auto --announce-submounts
    - Launches cloud-hypervisor v54.1:
      --kernel <vmlinux-6.18.62-216> --initramfs <initrd.cpio.gz>
      --cpus boot=2 (or 1 matching CLH default; configurable, recorded verbatim)
      --memory size=1024M,shared=on (exact guest RAM recorded verbatim)
      --disk path=<runtime-rootfs.ext4>,readonly=on [,path=<workspace.ext4>,readonly=off]
      --fs tag=workspace,socket=<vfs.sock>,num_queues=1,queue_size=1024 (Arm 1)
      --vsock cid=<uniqueCid>,socket=<vsock.sock> --console off --serial tty
    - Host-side vsock SSE bridge listens on `<vsock.sock>_18080` and pipes TCP directly to
      local `mock-anthropic-sse.ts` (`127.0.0.1:<mockPort>`) — zero root tap/netns needed
    - Host-side memory sampler computes non-double-counted physical RSS across
      `cloud-hypervisor` + `virtiofsd` PIDs: `sum(RssAnon) + deduped(RssFile) + max(RssShmem)`
      (preventing shared guest-RAM memfd double-counting) + observational raw summed VmHWM
    - Guaranteed try/finally SIGKILL + socket/image cleanup with .unref()'d timeout timers

[4] mock-anthropic-sse.ts, workloads.ts, run-canary.ts (Exact S1a Workload Parity)
    - Identical synthetic fixtures to S1a:
        * 1,050-file 3-commit bare git repo (`git clone --no-hardlinks` timed via timed-exec.cjs)
        * 24 local .tgz packages / 576 extracted files (`npm install --offline --prefer-offline`)
        * 2,000-file open/write/stat/read/close + recursive walk microbenchmark
        * Real `claude` CLI 2.1.321 (`--permission-mode dontAsk --allowedTools Bash,Read,Write`)
          with ADR-354 env invariants against local mock SSE server (tool round-trip + 5x50 SSE)
        * Inside-guest device & confinement probe (uname -r === 6.18.62-216, zero host devices
          /dev/cuse / /dev/kvm / host block devs, symlink/traversal escape outside /workspace fails)
```

### Proposed Pre-Run Numeric Pass/Fail Thresholds (`T1`, Locked in `ADR-355` Before Execution)

*(Pending CTO ruling `T1` in `decision-challenges.md`; these defaults become binding once ruled and committed to `ADR-355` in Phase 1 prior to running Phase 3.)*

| ID | Metric (`#9863` / TR4 Dimension) | Primary Gate (`Kata 4.5.0` Cloud Hypervisor `virtiofs` on dm-crypt `ext4` vs. bare) | Comparison / Fail Trigger |
|---|---|---|---|
| **S1b-1a** | Cold-start latency (`N >= 10`: full KVM microVM spawn + `virtiofsd` + `vmlinux-6.18.62-216` boot + guest ready + `node` ready + `claude --version`) | **`p95 <= 10,000 ms`**, `max <= 15,000 ms` | Breaching budget -> FAIL (cold boot exceeds `#9863` ~10 s warm-pool-refill envelope) |
| **S1b-1b** | Warm-pool claim latency (`N >= 10`: pre-booted idle microVM claim + `node` ready + `claude --version`) | **`p95 <= 1,500 ms`**, `max <= 3,000 ms`, incremental delta vs. bare **`<= 1,200 ms`** *(identical to `S1a-1`)* | Breaching budget -> FAIL (warm pool fails to hide Kata cold start within S1a budget) |
| **S1b-2** | `git clone --no-hardlinks` (`1,050` files, `N >= 5`, pure in-guest time via `timed-exec.cjs`) on dm-crypt `ext4` `/workspace` | **Slowdown ratio `<= 4.0x`** vs. bare AND **`p95 <= 8,000 ms`** *(identical to `S1a-2`; also publish `virtio-blk` arm)* | File-I/O gate breach -> FAIL on `virtiofs` *(if `virtio-blk` passes, record trade-off for S9 `#9864`)* |
| **S1b-3** | `npm install --offline --prefer-offline` (`24` local `.tgz` pkgs / `576` files, `N >= 5`, pure in-guest time) | **Slowdown ratio `<= 5.0x`** vs. bare AND **`p95 <= 15,000 ms`** *(identical to `S1a-3`; also publish `virtio-blk` arm)* | File-I/O gate breach -> FAIL |
| **S1b-4** | Open/close-heavy file I/O (`2,000` small-file `open/write/stat/read/close` + recursive walk, `N >= 5`) | **Slowdown ratio `<= 10.0x`** vs. bare AND **`p95 <= 5,000 ms`** *(identical to `S1a-4`; also publish `virtio-blk` arm)* | File-I/O gate breach -> FAIL |
| **S1b-5** | Real `claude` CLI Bash tool-call round-trip (`N >= 10` turns via `virtio-vsock` -> mock SSE -> Bash/file tool in `/workspace`) | **Incremental `p95` overhead `<= 250 ms`** over bare AND **slowdown ratio `<= 2.5x`** *(identical to `S1a-5`)* | Latency breach -> FAIL |
| **S1b-6** | Streaming-delta latency (`5 × 50 = 250` live `stream_event` deltas through real `claude` CLI over `virtio-vsock`, `sampleMemory: false`) | **Incremental `p95` overhead `<= 25 ms`** over bare AND **total local `p95 <= 50 ms`** *(identical to `S1a-6`)* | Latency breach -> FAIL |
| **S1b-7** | Per-sandbox microVM memory overhead ceiling (`cloud-hypervisor` + `virtiofsd` non-double-counted `RssAnon + deduped RssFile + max RssShmem`, 3 active turns) | **Incremental microVM overhead `<= 256 MiB` steady-state / `<= 384 MiB` peak** over bare; **total host RSS peak per sandbox `<= 768 MiB`** *(supports `>= 30` sandboxes on 64 GiB AX42)* | Memory breach -> FAIL (breaks bare-metal density economics) |
| **S1b-8** | `N = 4` concurrent Kata microVMs (Node + `git clone` + file I/O + SSE CLI turn + sentinel isolation across disjoint `/workspace` binds) | **100% completion (`0` crashes, `0` OOMs, `0` cross-VM leaks)**; concurrent `p95` wall-clock **`<= 2.5x`** single-VM wall-clock *(identical to `S1a-8`)* | Crash, leak, or `> 2.5x` contention collapse -> FAIL |
| **S1b-9** | Guest-kernel isolation & real-workload compatibility | **100% pass:** guest `uname -r` confirms `6.18.62-216` (distinct from host `7.3.10`), Node + `git` + `npm` + real `claude` CLI `2.1.321` complete with **`0` unhandled `ENOSYS` or guest-kernel faults** | Workload or guest-kernel failure -> FAIL |
| **S1b-10** | Supply-chain pin, `virtiofsd` confinement, & host-device rejection | Official Kata `4.5.0` archive + binaries SHA-256 verified pre-exec; `virtiofsd` runs with `--sandbox=namespace --seccomp=kill --announce-submounts`; zero host PCI/VFIO/block/char passthrough; inside-guest `/dev/cuse`, `/dev/kvm`, host storage, and `/workspace` traversal escapes fail closed | **Hard security FAIL** |

## Implementation Phases

### Phase 1: Lock CTO-Ruled Pre-Run Thresholds in `ADR-355` (Before Any Measurement)

- Verify CTO rulings `T1–T4` are finalized in `knowledge-base/project/specs/feat-one-shot-9863-s1b-kata-canary/decision-challenges.md`.
- Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, NO `adr:` frontmatter key):
  - Add `#### Spike S1b (#9863) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26, Items T1–T4)` containing the locked `S1b-1a`/`S1b-1b`..`S1b-10` table, the `virtiofs` primary vs. `virtio-blk` comparison rule, and the explicit post-run routing rule (including the conditional TR5 fallback trigger if both S1a and S1b fail).
  - Mark the S1b row in the Stage-0 table as `Pre-run thresholds locked (measurement in progress)` prior to running benchmarks.
- Verify `bash scripts/check-adr-ordinals.sh` and `python3 scripts/lint-cve-safe-status.py` pass before Phase 3 executes.

### Phase 2: Build Quarantined S1b Harness & Always-On Offline Unit/Guard Suites

- Create self-contained modules under `apps/web-platform/test/kata-canary-spike/` (zero production imports, zero imports from `test/gvisor-canary-spike/`):
  - `kata-pin.ts`: Official Kata `4.5.0` release metadata, pre-exec open-fd SHA-256 verifiers for `kata-static-4.5.0-amd64.tar.zst`, `cloud-hypervisor v54.1`, `virtiofsd 1.15.0`, `vmlinux-6.18.62-216`, and `containerd-shim-kata-v2`, plus `validateVirtiofsdArgs()` and `validateClhArgs()`.
  - `guest-image.ts`: Unprivileged builder for the read-only `ext4` runtime rootfs image (`mkfs.ext4 -d`) and minimal `cpio.gz` initramfs (mounting `/dev`, `/proc`, `/sys`, `tmpfs`, read-only `/dev/vda`, `virtiofs` or `virtio-blk` `/workspace`, and starting the `AF_VSOCK` guest command agent + loopback HTTP->vsock SSE forwarder).
  - `kata-runner.ts`: Block-storage `assertBlockBackedFilesystem()` (`statfs` rejecting `TMPFS_MAGIC`/`RAMFS_MAGIC`), `virtiofsd` + `cloud-hypervisor` spawner (supporting both cold boot and warm-pool claim reuse + `virtio-blk` workspace image arm), host-side `virtio-vsock` HTTP proxy to `mock-anthropic-sse.ts`, non-double-counted `/proc/<pid>/status` memory sampler (`computeHostMicroVmMemoryMiB`), and guaranteed `try/finally` process/socket/image teardown.
  - `mock-anthropic-sse.ts`: Local `127.0.0.1:0` synthetic Anthropic Messages SSE server (`POST /v1/messages` + `POST /v1/messages/count_tokens`, decoy key `sk-ant-s1b-synthetic-decoy-0000`, tool-use round-trip mode + 50-delta paced SSE mode, zero leaked timers).
  - `workloads.ts`: Exact S1a-parity fixture builders (1,050-file bare git repo, 24-pkg/576-file offline npm fixture, 2,000-file open/close script, strict `stream_event` delta parser, inside-guest kernel/device/confinement probe, percentile calculator, and `S1b-1a..S1b-10` threshold evaluator).
  - `run-canary.ts`: Standalone CLI driver (`./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts`) running bare baseline, Kata `virtiofs` (cold + warm-pool + `S1b-2..S1b-10` + `N=4` concurrent), and Kata `virtio-blk` (`S1b-2..S1b-4` comparison) on verified dm-crypt `ext4` `/data` storage.
- Create always-on, offline Vitest unit & guard suites (`< 10 s`, zero `/dev/kvm` or Kata binary dependency in CI):
  - `boundary-guard.test.ts` (**Guard 1**): Zero-production-leakage + zero-S1a-coupling + credential-free spike boundary guard (5-row mutation matrix).
  - `kata-pin.test.ts` (**Guard 2**): Pre-exec SHA-256 pin + `virtiofsd` confinement + Cloud Hypervisor host-device rejection guard (5-row mutation matrix).
  - `kata-runner.test.ts` (**Guard 3**): `statfs` anti-`tmpfs` block-storage guard + non-double-counted KVM/virtiofsd memory-accounting guard + strict `stream_event` delta parser guard (4-row mutation matrix).
  - `mock-anthropic-sse.test.ts`: Synthetic SSE server + bare workload fixture determinism tests.

### Phase 3: Run Live Bare vs. Cloud Hypervisor (`virtiofs` + `virtio-blk` + Cold + Warm-Pool + `N=4`) Benchmarks

- Execute `./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts` against `~/.cache/soleur-s1b-kata/` verified Kata `4.5.0` binaries with `--bench-dir /data/git-repositories/.s1b-bench-ext4` (verified `ext4` `0xef53` on `/dev/mapper/shared` dm-crypt — identical block storage to S1a).
- Capture raw machine-readable JSON metrics across all 10 criteria (`S1b-1a`, `S1b-1b`, `S1b-2..S1b-10`) for bare baseline, Kata `virtiofs` (primary), and Kata `virtio-blk` (comparison).
- Verify zero orphan `cloud-hypervisor` or `virtiofsd` processes and clean teardown of temporary workspace images.

### Phase 4: Record Side-by-Side Results, Update `ADR-355`, Capture Learnings, & Run All Verification Gates

- Create `knowledge-base/project/s1b-kata-canary-spike-results.md` containing:
  - Explicit `## Verdict: PASS` or `## Verdict: FAIL` line (strictly honoring locked pre-run `ADR-355` criteria — zero goalpost-moving).
  - Complete verbatim scoreboard comparing **Bare Baseline**, **S1a gVisor (`--directfs=true` & `--directfs=false`)**, and **S1b Kata Cloud Hypervisor (`virtiofs` & `virtio-blk`)** across all 10 dimensions.
  - Explicit hardware-parity & architecture caveats (local 16-vCPU i7-1360P vs. Hetzner Robot AX42 Ryzen 7 PRO 8700GE, direct CLH + `virtiofsd` vs. `containerd-shim-kata-v2` + `k3s` + `agent-sandbox`, `virtio-vsock` bridge vs. per-VM `tap`/netns egress owned by S5 `#9847`, warm-pool pre-boot vs. S9 `#9864` late-bound LUKS attach).
  - Explicit post-run routing recommendation per CTO T4 (advancing to S11/S9/S0 Arm C if PASS, vs. opening conditional TR5 fallback design issue and presenting the three-way fork if both S1a and S1b FAIL).
- Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:
  - Update the Stage-0 S1b status row with the measured verdict and link to `s1b-kata-canary-spike-results.md`, keeping `status: proposed` and `#9854`/`#9842` OPEN.
- Create `knowledge-base/project/learnings/2026-12-26-s1b-kata-cloud-hypervisor-canary-virtiofs-vs-blk-and-warm-pool-findings.md` documenting empirical Kata/Cloud Hypervisor learnings.
- Run all local quality gates cleanly (`check-adr-ordinals.sh`, `lint-integration-env-gates.sh`, `lint-trap-tempfile-ownership.py --check-highwater`, `lint-cve-safe-status.py`, `lint-infra-no-human-steps.py`, Vitest suites including both `test/kata-canary-spike/` and `test/gvisor-canary-spike/boundary-guard.test.ts` + `test/repo-wide-containment.test.ts` + `test/eslint-config.test.ts`, `npm run typecheck`, `npm run lint`, `c4-count-parity.test.sh`).
- Post Epic `#9842` go/no-go comment comparing S1a vs. S1b verbatim, and open the conditional TR5 fallback issue if both S1a and S1b fail.

## Files to Create

1. `apps/web-platform/test/kata-canary-spike/kata-pin.ts` (~180 LOC)
2. `apps/web-platform/test/kata-canary-spike/guest-image.ts` (~240 LOC)
3. `apps/web-platform/test/kata-canary-spike/kata-runner.ts` (~340 LOC)
4. `apps/web-platform/test/kata-canary-spike/mock-anthropic-sse.ts` (~210 LOC)
5. `apps/web-platform/test/kata-canary-spike/workloads.ts` (~360 LOC)
6. `apps/web-platform/test/kata-canary-spike/run-canary.ts` (~320 LOC)
7. `apps/web-platform/test/kata-canary-spike/boundary-guard.test.ts` (~240 LOC)
8. `apps/web-platform/test/kata-canary-spike/kata-pin.test.ts` (~190 LOC)
9. `apps/web-platform/test/kata-canary-spike/kata-runner.test.ts` (~170 LOC)
10. `apps/web-platform/test/kata-canary-spike/mock-anthropic-sse.test.ts` (~160 LOC)
11. `knowledge-base/project/s1b-kata-canary-spike-results.md` (~240 LOC)
12. `knowledge-base/project/learnings/2026-12-26-s1b-kata-cloud-hypervisor-canary-virtiofs-vs-blk-and-warm-pool-findings.md` (~90 LOC)

## Files to Edit

1. `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (~65 lines added: locked S1b pre-run numeric thresholds before execution + measured S1b outcome row after execution; retains `status: proposed` and `#9854` OPEN).

*(Zero edits to live production files under `apps/web-platform/{server,lib,app,components,hooks,scripts,infra}` or `.github/workflows/`.)*

## Open Code-Review Overlap

None. (Queried `gh issue list --label code-review --state open --json number,title,body --limit 200` and matched via standalone `jq --arg` against `ADR-355-tenant-sandboxed-executor-topology.md`, `s1b-kata-canary-spike-results.md`, `kata-canary-spike`, and `gvisor-canary-spike`: 0 matches.)

## Architecture Decision (ADR/C4)

### ADR

- **Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`** (already on `main` with `status: proposed`, no `adr:` frontmatter key):
  - Phase 1 (before measurement): insert the CTO-ruled pre-run numeric pass/fail thresholds (`S1b-1a`/`S1b-1b`..`S1b-10`), `virtiofs` vs. `virtio-blk` arm rule, and post-run TR5/Kata routing criteria.
  - Phase 4 (after measurement): record the measured S1b verdict and side-by-side summary link in the Stage-0 table, keeping `status: proposed` and `#9854`/`#9842` OPEN until S0–S6 finalize.

### C4 Views

No C4 `.c4` edits in this PR: external human actors, external systems/vendors, live containers/data stores, and actor-to-surface access relationships are all unchanged in Stage 0.

## User-Brand Impact

- **If this lands broken, the user experiences:** Zero hosted user impact in Stage 0 — S1b modifies zero live production runtime paths, API routes, migrations, container images, Terraform roots, or user-facing UI screens; a broken S1b harness fails only quarantined CI unit/guard tests or local benchmark runs. (Downstream in Epic `#9842` Stage 1, selecting a slow or poorly isolated microVM runtime without prior empirical gating would degrade Concierge latency or weaken tenant isolation — `single-user incident` — which S1b prevents before Stage 1 begins.)
- **If this leaks, the user's data / workflow / money is exposed via:** Zero live tenant credentials, PII, paid API keys, or production sessions enter S1b's synthetic harness (synthetic decoy key `sk-ant-s1b-synthetic-decoy-0000`, local synthetic git/npm fixtures, and loopback/vsock mock SSE server only). Downstream in Stage 1, launching `virtiofsd` without namespace/seccomp confinement or passing host devices into a guest microVM would expose host/sibling tenant data (`single-user incident`), which S1b explicitly guards against via SHA-256 pinning Kata `4.5.0` and Guard 2 (`S1b-10`).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Chosen `none` rather than `single-user incident` because this Stage-0 spike PR ships strictly quarantined test/benchmark code under `apps/web-platform/test/kata-canary-spike/` and `status: proposed` architecture/results documentation under `knowledge-base/`, with zero mutations to production code or sensitive paths.
- *Scope-out override:* `threshold: none, reason: Stage 0 Spike S1b ships only quarantined test/spike harness code outside PRODUCTION_TREES and proposed-status documentation, with zero mutations to live production execution paths or sensitive paths.`

## Observability

```yaml
liveness_signal:
  what: "CI Vitest unit-project execution of apps/web-platform/test/kata-canary-spike/*.test.ts + scripts/check-adr-ordinals.sh + scripts/lint-integration-env-gates.sh + scripts/lint-cve-safe-status.py + recorded S1b verdict in knowledge-base/project/s1b-kata-canary-spike-results.md"
  cadence: "per-PR and per-push to main (GitHub Actions CI test job and guards-ruleset)"
  alert_target: "PR required checks (CI test job & guards-ruleset)"
  configured_in: "apps/web-platform/vitest.config.ts:86-88, scripts/check-adr-ordinals.sh:1-110, scripts/lint-integration-env-gates.sh:1-337, and scripts/lint-cve-safe-status.py:1-831"

error_reporting:
  destination: "GitHub Actions CI job output and Vitest structured assertion diffs (zero runtime Sentry emission — quarantined test/spike paths only, zero production runtime surface)"
  fail_loud: "Non-zero exit from vitest run, tsc --noEmit, eslint, lint-integration-env-gates.sh, lint-cve-safe-status.py, or check-adr-ordinals.sh, plus explicit FAIL verdict line in s1b-kata-canary-spike-results.md if any ADR-355 S1b threshold is breached"

failure_modes:
  - mode: "Production code accidentally imports S1b spike harness, or S1b imports Supabase/BYOK/cc-dispatcher/S1a modules"
    detection: "boundary-guard.test.ts (Guard 1 AST scan) and S1a boundary-guard.test.ts on every CI build"
    alert_route: "GitHub Actions CI unit-test failure on PR"
  - mode: "Kata 4.5.0 SHA-256 pin drift, unconfined virtiofsd args, or host-device passthrough in Cloud Hypervisor CLI"
    detection: "kata-pin.test.ts (Guard 2 mutation-tested assertions) on every CI build"
    alert_route: "GitHub Actions CI unit-test failure on PR"
  - mode: "tmpfs benchmark trap regression, KVM/virtiofsd shared-memfd double-counting, or stream_event delta misparsing"
    detection: "kata-runner.test.ts (Guard 3 mutation-tested assertions) on every CI build"
    alert_route: "GitHub Actions CI unit-test failure on PR"

logs:
  where: "GitHub Actions workflow run logs and committed benchmark results in knowledge-base/project/s1b-kata-canary-spike-results.md"
  retention: "90 days (GitHub Actions default) and permanent in git history for s1b-kata-canary-spike-results.md"

discoverability_test:
  command: "grep -qE '^## Verdict: (PASS|FAIL)' knowledge-base/project/s1b-kata-canary-spike-results.md && grep -q '^status: proposed' knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md && printf 'S1B_SPIKE_ARTIFACTS_OK\\n'"
  expected_output: "S1B_SPIKE_ARTIFACTS_OK"
```

## Guard Contract

### Guard 1 — S1b Zero-Production-Leakage, S1a-Decoupling, & Credential-Free Spike Boundary Guard

**Property.** Zero files across the production codebase (`PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, and non-spike `test/` suites) import any file under `apps/web-platform/test/kata-canary-spike/`, and zero modules inside `apps/web-platform/test/kata-canary-spike/` import production credential/DB/dispatcher/relay modules (`lib/supabase/*`, `@supabase/*`, `server/byok*`, `server/cc-dispatcher*`, `server/model-relay*`), cross-import `test/gvisor-canary-spike/*`, or use evasive dynamic module loaders.

**Assembly.** Structural AST walk via `importClosure`, `moduleEdges`, `globPrefix`, `codeTree`, and `stripComments` from `apps/web-platform/test/approval/source-scan.ts` over two chokepoints in `apps/web-platform/test/kata-canary-spike/boundary-guard.test.ts`: (1) every code file yielded by `PRODUCTION_TREES.flatMap(d => codeTree(APP_ROOT, d))` plus `PRODUCTION_FILES`, `proxy.ts`, non-S1b `test/` files, and an injectable `extraProdFiles` seam for `overlay()` mutation tests checked via `moduleEdges` (normalizing `@/`, decoding JS string escapes, and resolving `globPrefix` on `import.meta.glob`) for any edge targeting `test/kata-canary-spike/`, with an anti-vacuity floor `checkedProdFiles >= 50`; and (2) every `.ts` file yielded dynamically by `codeTree(APP_ROOT, "test/kata-canary-spike")` (anti-vacuity floor `checkedSpikeFiles >= 6`) checked over transitive `importClosure` + `moduleEdges` + comment-stripped `EVASIVE_LOADER_RE` against denied specifiers and cross-spike S1a imports.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant `import { KATA_PIN } from "../test/kata-canary-spike/kata-pin"` into a production file `server/z-s1b-prod-leak.ts` (plus unnormalized `@/server/../test/kata-canary-spike/kata-pin` and ancestor `import.meta.glob("../**/*.ts")`) via `overlay()` + `extraProdFiles` | RED |
| 2 | Plant `import { createServiceClient } from "@/lib/supabase/service"` (and `@supabase/supabase-js` and `process?.getBuiltinModule?.("node:module")`) into `test/kata-canary-spike/run-canary.ts` via `overlay()` | RED |
| 3 | Plant `import { createRepresentativeBareGitFixture } from "../gvisor-canary-spike/workloads"` into `test/kata-canary-spike/workloads.ts` via `overlay()` (testing S1a Guard 1 decoupling) | RED |
| 4 | Dispatch vacuity check: pass empty `prodFiles: []` or empty `spikeFiles: []` to `runS1bBoundaryAudit()` and assert it throws `/vacuity failure/` | RED |
| 5 | Non-canonical must-PASS input: plant a compliant helper `test/kata-canary-spike/extra-stats.ts` importing only `"node:crypto"` and `"node:fs"` via `overlay()` and assert `runS1bBoundaryAudit()` stays GREEN | PASS |

### Guard 2 — Kata `4.5.0` Supply-Chain SHA-256 Pin, `virtiofsd` Confinement, & Host-Device Rejection Guard

**Property.** No Kata `4.5.0` archive or binary (`cloud-hypervisor`, `virtiofsd`, `vmlinux-6.18.62-216`, `containerd-shim-kata-v2`) passes verification unless its pre-exec open-fd SHA-256 digest matches the pinned official Kata `4.5.0` constant, no `virtiofsd` invocation passes validation without `--sandbox=namespace`, `--seccomp=kill`, and `--announce-submounts` over a non-root shared directory, and no Cloud Hypervisor launch specification passes validation if it carries host PCI/VFIO/vDPA or host `/dev/*` block/char device passthrough.

**Assembly.** Direct execution of the three fail-closed validators that gate every `kata-runner.ts` microVM launch (`verifyOpenFileSha256` in `kata-pin.ts`, `validateVirtiofsdArgs` in `kata-pin.ts`, and `validateClhArgs` in `kata-pin.ts`) inside `apps/web-platform/test/kata-canary-spike/kata-pin.test.ts`, quantifying over every argument pair in the constructed `argv` arrays and rejecting both omitted required hardening flags and forbidden flag spellings (`--flag=val` and `--flag val`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip one byte in a fixture binary file passed to `verifyOpenFileSha256(filePath, expectedHex)` (simulating tampered `cloud-hypervisor` or `virtiofsd` artifact) | RED |
| 2 | Mutate `virtiofsd` argv to use `--sandbox=none` or `--seccomp=none`, or omit `--announce-submounts`, or set `--shared-dir /` and pass to `validateVirtiofsdArgs()` | RED |
| 3 | Inject `--device path=/sys/bus/pci/devices/0000:00:02.0` or `--disk path=/dev/nvme0n1` or `--vdpa` into Cloud Hypervisor argv and pass to `validateClhArgs()` | RED |
| 4 | Supply a symlink or non-regular file (FIFO/directory) to `verifyOpenFileSha256()` (testing pre-exec `fstatSync(fd).isFile()` enforcement) | RED |
| 5 | Non-canonical must-PASS input: pass valid pinned SHA-256 fixture, hardened `virtiofsd` argv (`--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts --shared-dir /data/bench/ws`), and hardened CLH argv (`--kernel ... --memory size=1024M,shared=on --fs tag=workspace,... --vsock cid=3,...`) | PASS |

### Guard 3 — Block-Storage Anti-`tmpfs` Trap, Non-Double-Counted MicroVM Memory Accounting, & Strict `stream_event` Delta Parser Guard

**Property.** No file-I/O benchmark directory (`virtiofs` host bind or `virtio-blk` `.ext4` backing image directory) passes preflight on a `tmpfs` or `ramfs` mount, host-side microVM memory accounting never double-counts shared guest-RAM `memfd` (`RssShmem`) across `cloud-hypervisor` and `virtiofsd` processes, and streaming-delta latency extraction counts only `stream_event` / `content_block_delta` frames rather than final `assistant` or `result` summary frames.

**Assembly.** Direct execution of the three instrumentation chokepoints shared by `run-canary.ts` (`assertBlockBackedFilesystem` in `kata-runner.ts` via an injectable `statfsTypeReader` seam, `computeHostMicroVmMemoryMiB` in `kata-runner.ts` over synthetic `/proc/<pid>/status` snapshots for `cloud-hypervisor` + `virtiofsd` process sets, and `extractDeltaLatenciesFromStreamLine` in `workloads.ts` over synthetic `claude --output-format stream-json` NDJSON streams) in `apps/web-platform/test/kata-canary-spike/kata-runner.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Supply `TMPFS_MAGIC` (`0x01021994`) or `RAMFS_MAGIC` (`0x858458f6`) via `statfsTypeReader` to `assertBlockBackedFilesystem()` for either a `virtiofs` workspace dir or a `virtio-blk` image dir | RED |
| 2 | Supply two `/proc/<pid>/status` snapshots (`cloud-hypervisor` with `RssAnon=40 MiB, RssShmem=180 MiB` and `virtiofsd` with `RssAnon=12 MiB, RssShmem=180 MiB`) to `computeHostMicroVmMemoryMiB()` and verify naive summation (`412 MiB`) is rejected in favor of deduplicated `232 MiB` | RED |
| 3 | Feed synthetic `claude` `stream-json` lines containing `type: "assistant"` and `type: "result"` echoing `[D1:1000]` alongside one genuine `type: "stream_event"` (`content_block_delta`) to `extractDeltaLatenciesFromStreamLine()` and verify only the single `stream_event` delta is counted (never triple-counted) | RED |
| 4 | Non-canonical must-PASS input: pass `EXT4_SUPER_MAGIC` (`0xef53`) / `BTRFS_SUPER_MAGIC` (`0x9123683e`), distinct executables with non-overlapping `RssFile`, and valid `stream_event` JSON delta tokens | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Kata Containers with Cloud Hypervisor gives each session its own guest kernel and runs the real hosted-agent workload (Node SDK loop + `claude` CLI + git + bash tools + outbound HTTPS) with acceptable cold start and file-I/O cost, using a warm pool to hide the roughly 10 s Kata cold start." `[issue #9863]` | Phases 2–3 / `guest-image.ts`, `kata-runner.ts`, `mock-anthropic-sse.ts`, `workloads.ts`, `run-canary.ts` (`S1b-1a`, `S1b-1b`, `S1b-2..S1b-9`) | mapped |
| 2 | "run the SAME workload and benchmarks as S1a: cold start with and without a warm pool, `git clone`, bun/npm install, tool-call latency, streaming-delta latency, steady-state and peak memory per sandbox, N-concurrent run." `[issue #9863]` | Phase 2 & Phase 3 / `workloads.ts`, `run-canary.ts` (`S1b-1a`, `S1b-1b`, `S1b-2..S1b-8`) | mapped |
| 3 | "Compare virtiofs vs block-device workspace I/O (git and bun are small-file heavy). Use Cloud Hypervisor (supports virtiofs; Firecracker does not)." `[issue #9863]` | Phase 2 & Phase 3 / `kata-runner.ts`, `run-canary.ts` (`virtiofs` primary vs. `virtio-blk` `ext4` comparison) | mapped |
| 4 | "Pin a Kata release past the reported virtiofs guest-to-host escape (…; verify status for 4.x)." `[issue #9863]` | Phase 2 / `kata-pin.ts`, `kata-pin.test.ts` (Kata `4.5.0` SHA-256 pin + `virtiofsd --sandbox=namespace --seccomp=kill --announce-submounts`, `S1b-10`, Guard 2) | mapped |
| 5 | "Same thresholds as S1a, fixed in the ADR before the run, plus a per-sandbox memory-overhead ceiling." `[issue #9863]` | Phase 1 / `ADR-355-tenant-sandboxed-executor-topology.md` (`S1b-1a`/`S1b-1b`..`S1b-10` pre-run lock) + `decision-challenges.md` (T1) | mapped |
| 6 | "On one KVM-capable node (Hetzner Robot AX42 or equivalent; see S11)" `[issue #9863]` | Reconciled via local `/dev/kvm` Linux 7.3.10 + dm-crypt `ext4` `/data` at `$0.00` spend (same host as S1a) + explicit parity caveats & mandatory S11 AX42 re-verification if Kata advances (T2) | descoped — justification: Zero-prod-mutation / zero-SSH / zero-paid-spend Stage-0 discipline precludes ordering a paid Hetzner Robot AX42 inside a spike PR before S11 (`#9866`) designs bare-metal IaC; local `/dev/kvm` on identical dm-crypt `ext4` `/data` storage yields an apples-to-apples hardware-controlled comparison against S1a |
| 7 | "Fail -> fallback: gVisor (S1a) stays the boundary; if both fail, hardened shared-kernel launcher rung (spec TR5)." `[issue #9863]` | Phase 1 & Phase 4 / `ADR-355` routing rule, `s1b-kata-canary-spike-results.md`, and conditional TR5 issue opening if both S1a and S1b fail (T4) | mapped |
| 8 | "Deliverable: Results note + go/no-go in the epic; side-by-side with S1a for the runtime decision." `[issue #9863]` | Phase 4 / `knowledge-base/project/s1b-kata-canary-spike-results.md`, `ADR-355` update, and Epic `#9842` go/no-go comment | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `ADR-355-tenant-sandboxed-executor-topology.md` (edit) | Ask 5 ("Same thresholds as S1a, fixed in the ADR before the run, plus a per-sandbox memory-overhead ceiling.") | asked |
| `apps/web-platform/test/kata-canary-spike/kata-pin.ts` & `kata-pin.test.ts` | Ask 4 ("Pin a Kata release past the reported virtiofs guest-to-host escape") | asked |
| `apps/web-platform/test/kata-canary-spike/guest-image.ts` & `kata-runner.ts` & `kata-runner.test.ts` | Ask 1, 2, 3 ("Kata Containers with Cloud Hypervisor", "cold start with and without a warm pool", "Compare virtiofs vs block-device workspace I/O") | asked |
| `apps/web-platform/test/kata-canary-spike/mock-anthropic-sse.ts` & `mock-anthropic-sse.test.ts` | Ask 1 & 2 ("Node SDK loop + `claude` CLI + git + bash tools + outbound HTTPS", "tool-call latency, streaming-delta latency") | asked |
| `apps/web-platform/test/kata-canary-spike/workloads.ts` & `run-canary.ts` | Ask 2 ("run the SAME workload and benchmarks as S1a") | asked |
| `apps/web-platform/test/kata-canary-spike/boundary-guard.test.ts` | Plan quarantine discipline ("quarantined under `apps/web-platform/test/kata-canary-spike/` — ZERO live production files") | asked |
| `knowledge-base/project/s1b-kata-canary-spike-results.md` | Ask 8 ("Results note + go/no-go in the epic; side-by-side with S1a for the runtime decision.") | asked |
| `knowledge-base/project/learnings/2026-12-26-s1b-kata-cloud-hypervisor-canary-virtiofs-vs-blk-and-warm-pool-findings.md` | Compound learning capture required by plan/ship lifecycle | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `apps/web-platform` (test-only subtree)
- Planned files: 13 (1 edit to `ADR-355`, 12 new quarantined spike/test/results/learning files) | Estimated changed lines: ~2,805 (all quarantined test/spike + docs; 0 production lines modified)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — exceeds the 800-line advisory threshold solely because Spike S1b delivers the pre-run `ADR-355` threshold lock, the self-contained Kata/Cloud Hypervisor canary harness + offline unit/guard suites (independent of S1a so S1a's Guard 1 stays unmodified), and the measured side-by-side results note as one atomic Stage-0 deliverable for `#9863`; zero production files are modified.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Pre-run `ADR-355` threshold lock):** `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` carries the CTO-ruled pre-run numeric pass/fail thresholds (`S1b-1a`/`S1b-1b`..`S1b-10`), `virtiofs` vs. `virtio-blk` arm rule, and post-run TR5/Kata routing criteria committed **before** running live benchmarks, retains `status: proposed` (no `adr:` frontmatter key), and keeps `#9854` and `#9842` OPEN.
- [ ] **AC-2 (Kata `4.5.0` SHA-256 pin & `virtiofsd`/host-device guard):** `kata-pin.ts` pins official Kata Containers `4.5.0` (`kata-static-4.5.0-amd64.tar.zst`, `cloud-hypervisor v54.1`, `virtiofsd 1.15.0`, `vmlinux-6.18.62-216`, `containerd-shim-kata-v2`) with fail-closed pre-exec open-fd SHA-256 verification, enforces `virtiofsd --sandbox=namespace --seccomp=kill --announce-submounts`, rejects host PCI/VFIO/block/char passthrough in Cloud Hypervisor argv, and confirms inside the guest kernel (`6.18.62-216`) that `/dev/cuse`, `/dev/kvm`, host storage, and `/workspace` traversal escapes fail closed (`S1b-10`).
- [ ] **AC-3 (Block-backed `virtiofs` vs. `virtio-blk` workspace I/O comparison):** `kata-runner.ts` enforces fail-closed `assertBlockBackedFilesystem()` (`statfs` rejecting `TMPFS_MAGIC`/`RAMFS_MAGIC`) on both `virtiofs` workspace directories and `virtio-blk` `.ext4` backing image directories, and measures `S1b-2` (`git clone` 1,050 files), `S1b-3` (`npm install --offline` 24 pkgs/576 files), and `S1b-4` (`2,000` small-file open/close + walk) across bare baseline, Kata `virtiofs` (primary gate), and Kata `virtio-blk` (comparison arm) using pure in-guest timing (`timed-exec.cjs`).
- [ ] **AC-4 (Cold start, warm-pool start, & real Node + `claude` CLI SSE latency):** `guest-image.ts`, `kata-runner.ts`, `mock-anthropic-sse.ts`, and `workloads.ts` measure full KVM cold start (`S1b-1a`), warm-pool claim start (`S1b-1b`), real `claude` CLI `2.1.321` Bash tool-call round-trip (`S1b-5`), streaming-delta tail latency (`S1b-6`, `5 × 50 = 250` `stream_event` deltas with `sampleMemory: false`), and guest-kernel compatibility (`S1b-9`, `uname -r` === `6.18.62-216`, `0` unhandled `ENOSYS`) over `virtio-vsock` with zero real credentials.
- [ ] **AC-5 (MicroVM memory accounting & `N=4` concurrent scaling):** `kata-runner.ts` and `run-canary.ts` measure non-double-counted host RSS across `cloud-hypervisor` + `virtiofsd` (`S1b-7`: `sum(RssAnon) + deduped(RssFile) + max(RssShmem)`, plus observational raw `VmHWM`) and execute `N = 4` concurrent Cloud Hypervisor microVMs (`S1b-8`) with 100% completion, 0 crashes/OOMs, and 0 cross-VM workspace leaks.
- [ ] **AC-6 (Side-by-side results note, `ADR-355` update, epic comment, & conditional TR5 routing):** `knowledge-base/project/s1b-kata-canary-spike-results.md` publishes verbatim raw measurements side-by-side with S1a (`bare`, S1a `directfs`/`gofer`, S1b `virtiofs`/`virtio-blk`), explicit hardware/shim/vsock caveats, and an explicit `## Verdict: PASS` or `## Verdict: FAIL`; updates `ADR-355`'s Stage-0 table while keeping `status: proposed`; posts the Epic `#9842` go/no-go comment; and opens the conditional TR5 fallback issue if both S1a and S1b fail.

### Non-Functional Requirements

- [ ] **NFR-1 (Zero production mutation, S1a isolation, & Guards 1–3):** `git diff --name-only origin/main` touches ONLY `knowledge-base/` and `apps/web-platform/test/kata-canary-spike/`; `boundary-guard.test.ts` (Guard 1, 5 rows), `kata-pin.test.ts` (Guard 2, 5 rows), `kata-runner.test.ts` (Guard 3, 4 rows), and S1a's `test/gvisor-canary-spike/boundary-guard.test.ts` all pass 100%.
- [ ] **NFR-2 (CI & lint compliance):** Zero unwired boolean-string env-flag gates (`scripts/lint-integration-env-gates.sh` exits 0), zero hard-coded temp-directory path literals (`scripts/lint-trap-tempfile-ownership.py --check-highwater` exits 0), zero CVE+status-word pairings (`scripts/lint-cve-safe-status.py` exits 0), zero human-infra-step violations (`scripts/lint-infra-no-human-steps.py` exits 0), zero app-containment escapes (`test/repo-wide-containment.test.ts` passes), and zero new ESLint warnings/errors (`test/eslint-config.test.ts` passes).
- [ ] **NFR-3 (Always-on fast offline unit tests):** `apps/web-platform/test/kata-canary-spike/*.test.ts` runs unconditionally in Vitest `unit` without `/dev/kvm`, network access, or Kata binaries, completing in `< 10 s` total.

### Quality Gates

- [ ] `bash scripts/check-adr-ordinals.sh` exits 0.
- [ ] `bash scripts/lint-integration-env-gates.sh` exits 0.
- [ ] `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater` exits 0.
- [ ] `python3 scripts/lint-cve-safe-status.py` exits 0.
- [ ] `python3 scripts/lint-infra-no-human-steps.py --changed` exits 0.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/kata-canary-spike/ test/gvisor-canary-spike/boundary-guard.test.ts test/repo-wide-containment.test.ts test/eslint-config.test.ts` passes 100%.
- [ ] `cd apps/web-platform && npm run typecheck && npm run lint` exits 0.
- [ ] `bash plugins/soleur/test/c4-count-parity.test.sh` exits 0.

## Domain Review

**Domains relevant:** Engineering (CTO) — single-domain Stage-0 engineering canary spike under Epic `#9842` (`lane: engineering`). Legal (CLO), Operations (COO), and Product (CPO) have zero net-new Stage-0 surface (zero new vendors or sub-processors, zero paid cloud spend, zero production data movement, zero UI surfaces; mechanical UI-surface override checked: zero files match `ui-surface-terms.md`, Product/UX Gate tier: **NONE**).

### Engineering (CTO)

**Status:** pending CTO rulings `T1–T4` (`knowledge-base/project/specs/feat-one-shot-9863-s1b-kata-canary/decision-challenges.md`) before `soleur:work` begins (pre-run thresholds & microVM memory ceiling, local `/dev/kvm` substrate parity & AX42 S11 caveat, `virtiofs` vs. `virtio-blk` arm selection, and Kata `4.5.0` pin + post-run TR5/Kata routing rule).

## Test Scenarios

### Unit & Guard Tests (`unit`, Always-On Offline in CI)

- **T-U1 (`unit` — Guard 1 Zero-Production-Leakage & S1a-Decoupling in `boundary-guard.test.ts`):** Run Scans 1–2 on the shipped tree plus all 5 mutation-matrix rows (production leak via relative/`@/`/ancestor-glob, Supabase/BYOK import in spike, cross-import from `test/gvisor-canary-spike/`, vacuity empty-list throw, non-canonical compliant helper PASS).
- **T-U2 (`unit` — Guard 2 Kata `4.5.0` SHA-256 Pin & Confinement in `kata-pin.test.ts`):** Execute all 5 mutation-matrix rows (`verifyOpenFileSha256` 1-byte tamper reject & non-regular-file reject, `validateVirtiofsdArgs` `--sandbox=none`/`--seccomp=none`/missing `--announce-submounts`/root `/` reject, `validateClhArgs` `--device`/`--vdpa`/host `/dev/*` reject, and hardened config PASS).
- **T-U3 (`unit` — Guard 3 Block-Storage, Memory Accounting, & `stream_event` Parser in `kata-runner.test.ts`):** Execute all 4 mutation-matrix rows (`TMPFS_MAGIC`/`RAMFS_MAGIC` reject for both `virtiofs` and `virtio-blk`, `cloud-hypervisor` + `virtiofsd` shared `RssShmem` non-double-counting check, `stream-json` `assistant`/`result` echo rejection, and `EXT4_SUPER_MAGIC`/clean-snapshot PASS).
- **T-U4 (`unit` — Synthetic Anthropic Messages SSE Server & Bare Fixtures in `mock-anthropic-sse.test.ts`):** Verify `POST /v1/messages` tool-use round-trip sequence, 50-delta paced SSE stream, 404 on non-allowlisted paths, zero leaked timers on `close()`, and deterministic bare open/close fixture run in `< 3 s`.

### Live Canary Benchmarks (`run-canary.ts`, Real Kata `4.5.0` Cloud Hypervisor vs. Bare Baseline)

- **T-C1 (`S1b-1a` Cold Start & `S1b-1b` Warm-Pool Claim Start):** `N = 10` iterations of full microVM boot + `node` ready + `claude --version` AND `N = 10` iterations of warm-pool claim dispatch + `node` ready + `claude --version`, compared against bare baseline.
- **T-C2 (`S1b-2` `git clone`):** `N = 5` iterations cloning the 1,050-file bare git repo (`--no-hardlinks`, pure in-guest time via `timed-exec.cjs`) on dm-crypt `ext4` across bare, Kata `virtiofs`, and Kata `virtio-blk`.
- **T-C3 (`S1b-3` `npm install`):** `N = 5` iterations of `npm install --offline --prefer-offline` (24 local `.tgz` pkgs / 576 files, pure in-guest time) across bare, Kata `virtiofs`, and Kata `virtio-blk`.
- **T-C4 (`S1b-4` Open/Close File I/O):** `N = 5` iterations of 2,000-file open/write/stat/read/close + recursive walk across bare, Kata `virtiofs`, and Kata `virtio-blk`.
- **T-C5 (`S1b-5` & `S1b-6` Real `claude` CLI Tool-Call & Streaming-Delta Latency):** `N = 10` Bash tool-call round trips + `5 × 50 = 250` paced `stream_event` deltas (`sampleMemory: false`) using real `claude` CLI `2.1.321` over `virtio-vsock` against `mock-anthropic-sse.ts` in bare vs. Kata `virtiofs`.
- **T-C6 (`S1b-7` & `S1b-8` MicroVM Memory Overhead & `N = 4` Concurrent MicroVMs):** Dedicated `S1b-7` memory sampling across `cloud-hypervisor` + `virtiofsd` (3 active turns), followed by `N = 4` concurrent Cloud Hypervisor microVMs with disjoint `/workspace` binds and sentinel isolation checks.
- **T-C7 (`S1b-9` & `S1b-10` Guest Kernel, Syscall Compatibility, & Confinement Probe):** Confirm guest `uname -r` === `6.18.62-216`, `0` unhandled `ENOSYS`, SHA-256 verification of all Kata `4.5.0` artifacts, and inside-guest fail-closed rejection of `/dev/cuse`, `/dev/kvm`, host storage devices, and `/workspace` parent-traversal escapes.

## Risks & Mitigations

| Risk | Severity | Mitigation |
|---|---|---|
| **Shared guest-RAM `memfd` double-counted between `cloud-hypervisor` and `virtiofsd`** | High | Compute host memory via `sum(RssAnon) + deduped(RssFile) + max(RssShmem)` from `/proc/<pid>/status` (verified by Guard 3), while publishing raw summed `VmHWM` observationally for transparency. |
| **Unprivileged read-only runtime `ext4` image missing dynamic shared libraries for `node`, `git`, `socat`, or `claude`** | Medium | Collect `ldd` closure dynamically in `guest-image.ts` when staging the read-only runtime tree for `mkfs.ext4 -d`, and run a fast smoke command (`node -v && git --version && claude --version`) as the first guest readiness check before recording timings. |
| **Hardware & orchestration parity gap (local 16-vCPU i7-1360P + direct CLH vs. Hetzner Robot AX42 + `containerd-shim-kata-v2` + `k3s`)** | Medium | Record relative slowdown ratios alongside absolute timings on the exact same host and dm-crypt `ext4` `/data` volume as S1a (controlling hardware variables between S1a and S1b), disclose all caveats explicitly in `s1b-kata-canary-spike-results.md`, and gate Stage-1 adoption on S11 (`#9866`) / S0 Arm C (`#9859`) target-host AX42 verification. |
| **Orphaned `cloud-hypervisor` or `virtiofsd` processes or large `.ext4` workspace images left behind on timeout/error** | Medium | Wrap every microVM run in `try/finally` that kills both `cloud-hypervisor` and `virtiofsd` process groups (`SIGKILL`), closes vsock bridges, removes ephemeral sockets and sparse `.ext4` images, and `.unref()`s all timeout handles. |
| **`virtiofsd --sandbox=namespace` UID/GID mapping or open-file-descriptor limits under `git clone` / `npm install`** | Medium | Pass `--rlimit-nofile 65536` (bounded to host soft/hard cap) and run `claude` with `--permission-mode dontAsk --allowedTools Bash,Read,Write` (S1a learning #5) plus `CLAUDE_CONFIG_DIR=/home/sandbox/.claude` on guest-private `tmpfs`. |
| **S1a Guard 1 (`boundary-guard.test.ts`) broken by accidental cross-spike imports** | High | Keep `apps/web-platform/test/kata-canary-spike/` 100% self-contained, enforce zero imports of `test/gvisor-canary-spike/` in S1b Guard 1 Mutation Row 3, and run S1a's `boundary-guard.test.ts` explicitly in S1b's Quality Gates. |
