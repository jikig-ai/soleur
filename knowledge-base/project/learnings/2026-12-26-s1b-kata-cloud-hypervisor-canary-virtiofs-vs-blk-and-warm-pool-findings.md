---
title: "S1b Kata 4.5.0 / Cloud Hypervisor v54.1 Canary — virtiofs vs. virtio-blk I/O, KVM Guest Page-Cache RSS, & Unprivileged MicroVM Learnings"
date: 2026-12-26
category: performance-and-isolation
module: apps/web-platform/test/kata-canary-spike
epic: 9842
issue: 9863
adr: ADR-355-tenant-sandboxed-executor-topology.md
tags:
  - kata-containers
  - cloud-hypervisor
  - virtiofs
  - virtio-blk
  - kvm
  - benchmarking
  - stage-0-spike
---

# Learning: S1b Kata `4.5.0` / Cloud Hypervisor `v54.1` Canary — `virtiofs` vs. `virtio-blk`, KVM Guest Page-Cache RSS, & Unprivileged MicroVM Harness Gotchas

## Problem

While executing Stage 0 Spike S1b (`#9863`, Epic `#9842`, `ADR-355`) to benchmark official Kata Containers `4.5.0` (`cloud-hypervisor v54.1` + `virtiofsd 1.15.0` + `vmlinux-6.18.62-216`) unprivileged on `/dev/kvm` over dm-crypt `ext4` (`/data`), six operational and architectural traps surfaced across the first run and empirical comparison against S1a gVisor:

1. **Cloud Hypervisor `v54.1` fails closed without explicit `image_type=raw` on `--disk`:** Passing `--disk path=...,readonly=on` exited immediately with `ParsingConfig(Validation(ImageTypeRequired))`.
2. **`virtiofs` small-file I/O is 10–18x slower than native (`virtio-blk` is 10x faster than `virtiofs`):** Even with Kata `4.5.0`'s default `--cache=auto --announce-submounts` and `queue_size=1024`, `virtiofsd` over vhost-user FUSE RPCs measured `5,135.1 ms` (`18.64x`) on 1,050-file `git clone` and `2,029.6 ms` (`10.61x`) on 2,000-file open/close — 5.3x slower than S1a gVisor `--directfs=true` (`976.2 ms`), whereas `virtio-blk` (`ext4` image) ran the identical workloads in `471.0 ms` (`1.71x`) and `144.7 ms` (`0.76x`).
3. **KVM guest Linux page cache pins host RSS permanently without `virtio-mem`/ballooning (`S1b-7`):** Loading the `327 MiB` native `claude` ELF + `120 MiB` `node` ELF inside the guest kernel faulted `~533 MiB` of host physical RAM into the guest `memfd` (`+369.0 MiB` steady-state overhead over `164.1 MiB` bare), which persisted across turns even after `claude` exited.
4. **Guest `socat VSOCK-LISTEN:19000` startup race & cross-UID `git safe.directory`:** Emitting `S1B_GUEST_READY` after a fixed `20 ms` sleep raced `socat`'s socket bind on ~20% of cold boots, and guest UID 0 cloning a host-UID-1000 `virtiofs` bare repo exited `128` (`detected dubious ownership`).
5. **Variadic `claude --allowedTools` swallows the positional prompt if placed last:** Passing `--allowedTools Bash,Read,Write "prompt"` consumed `"prompt"` as a tool name and exited `1` (`Input must be provided either through stdin or as a prompt argument`).
6. **Kata `vmlinux-6.18.62-216` packaging suffix vs. `uname -r` and `CONFIG_VFIO=y` empty `/dev/vfio`:** The official Kata kernel binary filename carries `-216`, while compiled `uname -r` reports `6.18.62`, and `CONFIG_VFIO=y` + `CONFIG_BLK_DEV_LOOP=y` create guest-internal `/dev/loop0..7` and an empty `/dev/vfio` container (`0` numeric IOMMU groups) inside `devtmpfs`.

## Solution

1. **Always specify `image_type=raw`** on every Cloud Hypervisor `v54+` `--disk` argument (`path=...,readonly=on|off,image_type=raw`).
2. **Active vsock readiness handshake (`waitForVsockAgentReady`):** After `S1B_GUEST_READY`, actively probe `CONNECT 19000\n` -> `OK` in a bounded retry loop before returning a VM handle (eliminated 100% of cold-start and `N=4` concurrency startup races).
3. **Explicit `-c safe.directory=*` and canonical `claude` CLI flag order:** Always pass `-c safe.directory=*` when guest root clones host-owned `virtiofs` repos, and place `--no-session-persistence --model <id>` between `--allowedTools <tools>` and the final positional prompt (matching S1a).
4. **Separate empty guest-kernel device nodes from host passthrough devices:** Inspect `/dev/vfio` for numeric IOMMU groups (`/^\d+$/`) rather than flagging the empty guest-kernel `CONFIG_VFIO=y` container directory, and record guest-internal `/dev/loop*` observationally.
5. **Preserve sibling spike boundary guards:** Because S1a's `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` rejects any external test file importing `test/gvisor-canary-spike/`, keep S1b 100% self-contained under `apps/web-platform/test/kata-canary-spike/` and test S1a's guard alongside S1b's in CI.
6. **Avoid raw parent-traversal literals (`../../../`) even in JSDoc comments** under `apps/web-platform/test/`, because `test/repo-wide-containment.test.ts` scans raw source text including comments and will reclassify the test into `REPO_WIDE_SUITES`.

## Key Insight

Comparing gVisor and Kata Cloud Hypervisor on the **exact same hardware and dm-crypt `ext4` block storage** exposes a clean architectural trade-off:
- **Kata `virtiofs` is NOT faster than gVisor `--directfs=true` on small-file agent workloads (`18.64x` vs. `5.34x` `git clone`)** and costs 3.3x more steady-state RAM (`533 MiB` vs. `161 MiB`).
- **Kata's real wins are streaming tail latency (`+1.0 ms` vs. `+34.0 ms`), hardware KVM isolation, and `virtio-blk` (`1.71x` `git clone`, `0.76x` open/close I/O)** — meaning Kata only wins over gVisor if Stage 1 commits to per-session `virtio-blk` workspace images (S9 `#9864`) and guest memory reclamation (`virtio-mem`/ballooning), rather than `virtiofs` host-directory sharing.

## Tags
category: performance-and-isolation
module: apps/web-platform/test/kata-canary-spike
