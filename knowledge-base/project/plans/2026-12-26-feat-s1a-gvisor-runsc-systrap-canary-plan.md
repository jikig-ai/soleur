---
title: "feat: Stage 0 Spike S1a — gVisor runsc systrap canary on real Node + claude CLI workload"
type: feat
date: 2026-12-26
slug: feat-s1a-gvisor-runsc-systrap-canary
branch: feat-one-shot-9843-s1a-gvisor-canary
issue: 9843
closes: 9843
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

# feat: Stage 0 Spike S1a — gVisor `runsc` `systrap` canary on real Node + `claude` CLI workload

## Enhancement Summary

**Deepened on:** 2026-12-26
**Sections enhanced:** 11 (Overview, Research Reconciliation, Research Insights, Technical Approach, Files to Edit/Create, ADR/C4, User-Brand Impact, Observability, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Risks & Mitigations)
**Research & verification sources used:** Live repository & S4 precedent audit (`ADR-355`, `ADR-325`, `ADR-354`, `s4-remote-query-spike-results.md`, `test/remote-query-spike/boundary-guard.test.ts`, `test/repo-wide-containment.test.ts`, `scripts/lint-integration-env-gates.sh`, `scripts/lint-guard-contract.py`, `scripts/lint-trap-tempfile-ownership.py`), live toolchain & kernel verification (`runsc release-20261226.0`, `apps/web-platform/node_modules/.bin/claude` v2.1.321 ELF binary, `df -T` filesystem check revealing `/tmp` is `tmpfs` while `/data` is `ext4` dm-crypt and `/home` is `btrfs`), and institutional learning synthesis.

### Key Improvements

1. **Eliminated the `tmpfs` benchmark trap (`2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`):** Host verification (`df -T`) proved `/tmp` is `tmpfs` (RAM), whereas `/data` (`/dev/mapper/shared`, `ext4` on dm-crypt) and `/home` (`btrfs`) are real block-backed filesystems. The S1a benchmark harness checks `statfs` filesystem magic (`TMPFS_MAGIC = 0x01021994`, `RAMFS_MAGIC = 0x858458f6`) fail-closed and refuses to record file-I/O measurements on `tmpfs`/`ramfs`, bind-mounting a real block-backed host workspace into `/workspace` to mirror production's LUKS `ext4` volume (`ADR-119`).
2. **Scoped both gVisor filesystem modes (`--directfs=true` primary vs `--directfs=false` gofer comparison):** Verified live via `runsc flags` that `release-20261226.0` defaults `--directfs=true` (sentry accesses container filesystems directly) while `--directfs=false` routes all filesystem RPCs through the separate gofer process. S1a gates on `--directfs=true` over the real host-bind block workspace and records `--directfs=false` side-by-side so Stage 1 / S2 / S6 have empirical security-vs-I/O numbers without relying on an unrepresentative tmpfs mount.
3. **Avoided unwired CI env-gate violations (`scripts/lint-integration-env-gates.sh`) & Vitest 16 s timeouts:** Split the spike cleanly into (a) always-on, offline, fast (`< 5 s`) Vitest unit and AST boundary-guard suites (`runsc-pin.test.ts`, `mock-anthropic-sse.test.ts`, `boundary-guard.test.ts`) that pass deterministically in standard GitHub Actions CI with zero network fetches or `runsc` binary dependency, and (b) a standalone executable benchmark runner (`run-canary.ts`, invoked via `./node_modules/.bin/tsx`) that drives live `runsc --platform=systrap --rootless --ignore-cgroups` vs bare baseline with zero `process.env.<VAR> === "1"` skipped Vitest tests.
4. **Closed supply-chain & CVE-2026-96812 verification gaps:** Pinned `runsc` strictly to `release-20261226.0` with SHA-256 checksum verification (`951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab` for `gvisor-x86_64.tar.zstd`, `6b8ecf65d857759fb55a8dbf265d902873a4156de016e6c7185813b7985209a2` for `gvisor-x86_64.tar.bz2`, `a8c21358e41d75912a5e037504552dc11b927ccba54938fc3e1b5fb6be7f26fc` for `gvisor-aarch64.tar.zstd`), confirmed CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c` is an ancestor (`ahead_by: 2798, behind_by: 0`), enforced OCI config device-node stripping, and added a live inside-sandbox probe verifying `/dev/cuse` and arbitrary char/block device node opens/mknod fail closed.

### New Considerations Discovered

- `apps/web-platform/node_modules/.bin/claude` is a native dynamically-linked ELF 64-bit x86-64 executable (`2.1.321 (Claude Code)`), matching both `apps/web-platform/package.json` and `apps/web-platform/Dockerfile` (`@anthropic-ai/claude-code@2.1.321` + `@anthropic-ai/claude-agent-sdk@0.3.321`). The OCI rootfs bind-mounts the app's read-only `node_modules` and host runtime libs (`/usr`, `/lib`, `/lib64`, `/bin`, `/etc/ssl`) so the exact pinned `claude` binary and Node runtime execute inside `runsc` without mutating the host or Docker daemon.
- `scripts/lint-trap-tempfile-ownership.py` (rule `e`) flags literal `"/tmp"` strings in TypeScript test files; all spike TypeScript modules must use `os.tmpdir()` or configurable block-backed paths (never hardcoded `"/tmp"` literals).
- `apps/web-platform/test/repo-wide-containment.test.ts` scans raw text (including comments) for `../../../` hops and repo-root tokens (`GIT_ROOT`, `findRepoRoot`, `repoRoot`, `REPO_ROOT`, `repo_root`, `--show-toplevel`); all files under `apps/web-platform/test/gvisor-canary-spike/` must remain strictly app-local.
- `apps/web-platform/eslint.config.mjs` enforces a zero-new-findings ratchet (`eslint-config.test.ts`) with no `caughtErrorsIgnorePattern`; use binding-less `catch { /* reason */ }` everywhere.

*(Spec lacks valid `lane:` — branch `knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/spec.md` is absent; defaulted to `cross-domain` per Epic `#9842` / TR2 fail-closed default.)*

---

## Overview

Execute Stage 0 Spike S1a (`#9843`) under Epic `#9842` (per-tenant sandboxed executor topology) with **zero live production mutations, zero SSH, zero paid cloud spend, and zero real credentials**:

1. **Lock Pre-Run S1a Thresholds into `ADR-355` BEFORE Measuring:** After CTO rulings on `T1–T4` (`knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`), replace the S1a placeholder row in `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, keeping `#9854` OPEN) with locked pre-run numeric pass/fail thresholds across all 10 dimensions (`S1a-1` through `S1a-10`, covering all 6 TR4 metrics + open/close-heavy file I/O + N-concurrent sandboxes + syscall compatibility + CVE-2026-96812 device-node rejection) and the exact **Flip Fact F2** fail trigger (`ADR-325`).
2. **SHA-256-Pinned `runsc` Verifier + Hardened OCI Bundle Builder:** Build quarantined modules under `apps/web-platform/test/gvisor-canary-spike/` that pin `runsc` to `release-20261226.0` (verified past CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`), verify archive/binary SHA-256 digests fail-closed, construct rootless OCI bundles (`--platform=systrap --rootless --ignore-cgroups`) with zero host device passthrough (`cuse`/char/block devices stripped and rejected), and verify the host-bind `/workspace` directory resides on real block-backed storage (`statfs` rejecting `tmpfs`/`ramfs`).
3. **Offline-Reproducible Synthetic Real-Workload Canary Suite:** Run the real Node + pinned `@anthropic-ai/claude-agent-sdk@0.3.321` / `@anthropic-ai/claude-code@2.1.321` CLI + `git` + `npm` (and `bun` if installed) + bash/file tools inside `runsc --platform=systrap` vs a bare native baseline against a local synthetic Anthropic Messages SSE mock server (`127.0.0.1`, synthetic decoy API key, `ADR-354` custom-base-URL env invariants + multi-tenant SDK hygiene), measuring all 10 criteria across `--directfs=true` (primary) and `--directfs=false` (gofer comparison).
4. **Quarantine Boundary Guard & Always-On Offline CI Suites:** Enforce strict structural isolation via `boundary-guard.test.ts` (Guard 1, zero production file edits or imports, closed allowlists, 5-row mutation matrix) and pin/security unit tests (`runsc-pin.test.ts`, Guard 2; `mock-anthropic-sse.test.ts`) that run unconditionally in Vitest `unit` without network fetches, `runsc` binary dependency, or unwired `process.env.<VAR> === "1"` gates.
5. **Measured Results Write-Up, `ADR-355` Update, & Explicit Flip Fact F2 Verdict:** Publish `knowledge-base/project/s1a-gvisor-canary-spike-results.md` containing raw measured numbers (bare vs `runsc --directfs=true` vs `runsc --directfs=false`), explicit hardware-parity caveats (local Linux 7.3.10 x86_64 host vs Hetzner Cloud EU `cpx32`), `ADR-325` Flip Fact F2 verdict (given S4 `#9846` already passed in PR `#14728`), and update `ADR-355`'s Stage-0 status table (keeping `ADR-355` `status: proposed` and `#9854`/`#9842` OPEN). If S1a fails its file-I/O or runtime gate, record `## Verdict: FAIL` and open the conditional TR5 fallback-design / Flip Fact F2 follow-up tracking note.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase & Environment Reality (verified 2026-12-26) | Plan Response |
|---|---|---|
| Issue `#9843` Method says "On a throwaway cpx32 (EU), run the real workload in a runsc sandbox vs. a bare baseline". | Zero-prod-mutation / zero-SSH / zero-paid-spend Stage-0 execution discipline prohibits provisioning paid Hetzner VMs or mutating hosts during an autonomous spike PR. Locally, Linux `7.3.10-6-omarchy` x86_64 (16 vCPU, 30 GiB RAM, `ext4` dm-crypt `/data`, `btrfs` `/home`) runs `/tmp/s1a-probe/runsc release-20261226.0 --platform=systrap --rootless --ignore-cgroups` cleanly with zero `sudo` and zero Docker daemon mutations. | Execute the real `runsc` `systrap` vs bare benchmark locally on block-backed host storage via a deterministic standalone `tsx` runner (zero spend, zero host mutation), report **relative slowdown ratios** alongside absolute numbers, and explicitly document hardware-parity caveats (16-vCPU local host vs 4-vCPU / 8 GiB Hetzner `cpx32`) plus the Stage-1/S2 target-host conformance re-verification requirement (decision T2). |
| Issue `#9843` cites `bun/npm install` and "outbound HTTPS" against the real workload. | Production `apps/web-platform/Dockerfile` runs `node:24-trixie-slim` with `npm` (not `bun`), pinning `@anthropic-ai/claude-agent-sdk@0.3.321` and `@anthropic-ai/claude-code@2.1.321` (native ELF binary at `apps/web-platform/node_modules/.bin/claude`). Live Anthropic API calls require real paid credentials and introduce external WAN variance that masks gVisor overhead. | Benchmark offline local-tarball `npm install --offline --prefer-offline` as the primary production-aligned install workload (and optionally record `bun install` when host `bun` is present), and drive real `claude` CLI / Agent SDK turns against a local synthetic Anthropic Messages SSE server (`127.0.0.1`, synthetic decoy key) with zero WAN noise or real credentials. |
| Running benchmarks in standard `/tmp` scratch directories would seem natural on Linux. | `df -T /tmp /data "$HOME"` verified `/tmp` is `tmpfs` (RAM), while `/data` is `ext4` on dm-crypt (`/dev/mapper/shared`) and `/home` is `btrfs`. Learning `2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md` proved `/tmp` benchmarks measure RAM instead of block storage. | Require a non-`tmpfs`/non-`ramfs` block-backed workspace directory verified fail-closed via `statfs` filesystem magic (`TMPFS_MAGIC` / `RAMFS_MAGIC` rejected), bind-mounted as `/workspace` inside the OCI bundle so `git clone`, `npm install`, and open/close I/O measure real host-bind block storage. |
| Epic `#9842` spec cites CVE-2026-96812 ("fix at commit `573a9e7`, no release named — pin `runsc` past the fix and reject image-supplied device nodes") as unverified. | Verified empirically against `google/gvisor`: commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c` (2026-08-18, "gofer: dispatch device special file opens to the sentry") is an ancestor of `release-20261226.0` (`ahead_by: 2798, behind_by: 0`), with verified SHA-256 digests for `x86_64` and `aarch64` release assets. | Pin `runsc` strictly to `release-20261226.0` with SHA-256 verification, strip/reject all image-supplied device nodes in the OCI config builder, and verify at runtime inside `runsc` that `/dev/cuse` and arbitrary char/block device opens/mknod fail closed (`S1a-10`). |
| Naive gVisor testing might use default flags without checking filesystem mode. | Live `runsc flags` on `release-20261226.0` confirms `--directfs` defaults to `true` (sentry direct host FD access) while `--directfs=false` forces all FS ops through the gofer process (stronger boundary, higher open/close latency). | Benchmark `--directfs=true` as the primary gate configuration over host-bind `/workspace` AND record `--directfs=false` side-by-side on all file-I/O benchmarks (`S1a-2`, `S1a-3`, `S1a-4`) so Stage 1 / S2 can decide gofer-isolation tradeoffs with real numbers (decision T3). |
| Putting live `runsc` tests behind `describe.skipIf(process.env.S1A_RUNSC !== "1")` in a `.test.ts` file would look like standard opt-in testing. | `scripts/lint-integration-env-gates.sh` fails CI on any unwired `process.env.<VAR> === "1"` or `!== "1"` in `apps/web-platform/{test,lib}/**/*.{ts,tsx}`, and `vitest.config.ts:56` caps tests at `16_000 ms`. | Keep `.test.ts` files 100% always-on, offline, and fast (`< 5 s`) with zero `process.env.<VAR> === "1"` gates; execute live multi-sandbox `runsc` benchmarks via standalone `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts`. |

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues & PRs verified live:**
  - `#9843` (`OPEN`, `spike(S1a): gVisor canary on the real Node + claude CLI workload`), part of Epic `#9842` (`OPEN`) and tracking ADR issue `#9854` (`OPEN`).
  - S4 (`#9846`) merged via PR `#14728` (commit `ce197d96cf`), proving the remotability half of `ADR-325` Flip Fact F2 and landing `ADR-355` (`status: proposed`) with the reserved S1a/S1b row in its Stage-0 table.
- **Collision pre-check (`bash plugins/soleur/scripts/collision-precheck.sh 9843`):** Returned `SOLEUR_COLLISION exit=10 prs=14755 foreign=none`. Verified via `gh pr list --state open --search "9843"` that PR `#14755` (`WIP: feat-one-shot-9843-s1a-gvisor-canary`, `isDraft: true`) is **this branch's own draft PR**. No foreign PR or conflicting run exists.
- **gVisor release & CVE-2026-96812 provenance verified live:**
  - `google/gvisor` commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c` (2026-08-18, "gofer: dispatch device special file opens to the sentry") is an ancestor of `release-20261226.0` (`ahead_by: 2798, behind_by: 0`).
  - `release-20261226.0` verified asset SHA-256 digests:
    - `gvisor-x86_64.tar.zstd`: `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab`
    - `gvisor-x86_64.tar.bz2`: `6b8ecf65d857759fb55a8dbf265d902873a4156de016e6c7185813b7985209a2`
    - `gvisor-aarch64.tar.zstd`: `a8c21358e41d75912a5e037504552dc11b927ccba54938fc3e1b5fb6be7f26fc`
- **Local runtime & toolchain verified live (2026-12-26):**
  - Kernel & hardware: `Linux omarchy 7.3.10-6-omarchy #1 SMP PREEMPT_DYNAMIC x86_64`, 16 vCPU, 30 GiB RAM.
  - Filesystems (`df -T`): `/tmp` = `tmpfs`, `/data` = `/dev/mapper/shared` (`ext4`), `/home` = `/dev/mapper/omarchy_root` (`btrfs`).
  - `runsc`: `runsc version release-20261226.0`, `spec: 1.2.1`; rootless execution (`--platform=systrap --rootless --ignore-cgroups`) runs `uname -a` (`4.19.0-gvisor`), `node v26.15.1`, `git 2.56.1`, and `claude` cleanly with zero `sudo` and zero host changes.
  - Repo pins verified in `apps/web-platform/package.json` & `apps/web-platform/Dockerfile`: `@anthropic-ai/claude-agent-sdk@0.3.321`, `@anthropic-ai/claude-code@2.1.321` (`apps/web-platform/node_modules/.bin/claude` confirmed as native ELF 64-bit LSB x86-64 executable `2.1.321 (Claude Code)`), Node `>=24.5.0` (`node:24-trixie-slim` in prod), `tsx@^4.22.4`, `vitest@4.1.11`, `zod@4.6.6`.

### Mechanism Minimality Gate (Phase 0.6b)

#### Property List (Observable Outcomes Required by `#9843`, `ADR-355`, & `ADR-325` F2)

1. **P1 (Pre-run threshold lock):** Numeric pass/fail thresholds for S1a (all 6 TR4 metrics + open/close-heavy file I/O + N-concurrent sandboxes + syscall compatibility + CVE-2026-96812 device-node check) and the exact `ADR-325` Flip Fact F2 fail trigger are committed in `ADR-355` **before** running benchmark measurements, keeping `ADR-355` `status: proposed` and `#9854` OPEN.
2. **P2 (Supply-chain pin & CVE-2026-96812 enforcement):** `runsc` is pinned to `release-20261226.0` with fail-closed SHA-256 verification (covering CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`), OCI bundle generation rejects/omits host and image-supplied device nodes, and a live probe inside `runsc` proves `/dev/cuse` and char/block device opens/mknod fail closed.
3. **P3 (Representative block-backed host-bind I/O measurement):** File-I/O benchmarks (`git clone`, `npm`/`bun` install, 2,000-op open/close small-file corpus) execute on a real block-backed host bind-mount (`statfs` rejecting `tmpfs`/`ramfs` fail-closed) comparing bare baseline vs `runsc --platform=systrap --directfs=true` (primary gate) and `--directfs=false` (gofer comparison).
4. **P4 (Real Node + `claude` CLI + synthetic SSE workload parity & latency):** The real pinned `@anthropic-ai/claude-code@2.1.321` CLI / `@anthropic-ai/claude-agent-sdk@0.3.321` runs inside `runsc --platform=systrap` against a local synthetic Anthropic Messages SSE mock server (`127.0.0.1`, synthetic decoy key, `ADR-354` env invariants + multi-tenant SDK hygiene), measuring tool-call round-trip latency (`S1a-5`), p95 streaming-delta latency (`S1a-6`), and syscall compatibility (`S1a-9`) vs bare baseline.
5. **P5 (Memory & concurrency scaling):** Steady-state and peak memory per sandbox (`S1a-7`, sentry + gofer + workload RSS/HWM) and an `N`-concurrent-sandbox run (`S1a-8`, `N >= 4`) are measured under `runsc --platform=systrap` with zero crashes, zero OOMs, and zero cross-sandbox workspace leaks.
6. **P6 (Zero production mutation & always-on CI quarantine):** All spike code lives under `apps/web-platform/test/gvisor-canary-spike/` with zero production file edits, zero real credentials, zero unwired `process.env.<VAR> === "1"` gates, always-on offline Vitest unit/guard suites, and AST Guard 1 proving zero production leakage.
7. **P7 (Actionable results note & Flip Fact F2 verdict):** `knowledge-base/project/s1a-gvisor-canary-spike-results.md` records raw numbers for every metric, hardware-parity caveats, an explicit `## Verdict: PASS` or `## Verdict: FAIL` (and Flip Fact F2 / TR5 fallback determination), and updates `ADR-355`'s Stage-0 status row.

#### Cut List (Removed Before Design)

- **Terraform / Hetzner `cpx32` ephemeral VM provisioning inside S1a PR** → buys hardware-matched execution → **cut**: violates zero-prod-mutation / zero-SSH / zero-paid-spend Stage-0 discipline and drags IaC provisioning into a runtime canary; local Linux x86_64 `runsc --platform=systrap --rootless --ignore-cgroups` on block-backed storage covers P2–P5 with relative slowdown ratios + explicit hardware-parity caveats (decision T2).
- **New `.github/workflows/s1a-gvisor-canary.yml` workflow** → buys manual CI dispatch → **cut by default (decision T2)**: adds workflow maintenance surface and CI runner variance for a one-off Stage-0 spike; standalone `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts` + always-on Vitest unit/guard suites satisfy P2–P6 cleanly without workflow sprawl.
- **Docker daemon `runtime: runsc` installation / host `/etc/docker/daemon.json` edits** → buys OCI launch → **cut**: requires root/sudo and mutates host daemon; direct OCI bundle + `runsc --platform=systrap --rootless --ignore-cgroups run` exercises the exact `runsc` sentry/gofer runtime with zero host mutation.
- **Live Anthropic API calls with real BYOK keys** → buys model responses → **cut**: requires live credentials, incurs paid spend, and adds 300–2,000 ms WAN jitter that swamps gVisor's streaming-delta and tool-call overhead signal; local synthetic Anthropic Messages SSE mock server (`127.0.0.1`) is deterministic, offline, and free.
- **Vitest `describe.skipIf(process.env.S1A_RUNSC !== "1")` gated test suite** → buys opt-in live runs → **cut**: trips `scripts/lint-integration-env-gates.sh` and Vitest's 16 s `testTimeout`; standalone `run-canary.ts` runner + always-on offline Vitest unit/guard suites avoid vacuous skipped tests completely.

### Institutional Learnings Applied

- **`2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`:** Never benchmark disk/file I/O on `/tmp` (`tmpfs` RAM); check `statfs` filesystem type fail-closed (`ext4`/`btrfs` required), avoid literal `"/tmp"` strings in TS files (`lint-trap-tempfile-ownership.py` rule `e`), and keep `lint-integration-env-gates.sh` 100% clean.
- **`2026-12-24-a-node-relay-ends-in-more-ways-than-its-happy-path-and-each-way-needs-its-own-answer.md` (`ADR-354`):** Preserve `ADR-354` custom-base-URL env invariants (`CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1`, `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000`, `MODEL_RELAY_PATHS = ["/v1/messages", "/v1/messages/count_tokens"]`) in the synthetic SSE mock server and sandboxed CLI launch.
- **`2026-06-15-bash-bwrap-sandbox-mount-visibility-vs-cwd-persistence.md`:** Inside `runsc`, bind-mount ONLY the session's own `/workspace` directory (never sibling directories) and set OCI `process.cwd = "/workspace"` so file tools and bash tools share one clean sandbox-private mount view.
- **`2026-03-20-review-gate-promise-leak-abort-timeout.md`:** Every timeout timer in the SSE mock server and sandbox runner uses `.unref()` + `clearTimeout` in `finally` to prevent hung Vitest/Node processes.

### CI & Repository Guard Constraints Discovered

- **`apps/web-platform/test/repo-wide-containment.test.ts`:** Raw-text scan across all `.ts` files under `test/` (depth 2 under `test/gvisor-canary-spike/`). Zero `../../../` hops and zero tokens matching `GIT_ROOT|findRepoRoot|repoRoot|REPO_ROOT|repo_root|--show-toplevel` (even in comments). Resolve sibling paths via `new URL("./...", import.meta.url)` or `path.resolve(__dirname, "..", "..")` (depth 2 = app root).
- **`apps/web-platform/test/eslint-config.test.ts` & `eslint.config.mjs`:** Zero new ESLint errors or warnings; binding-less `catch { /* reason */ }` (never `catch (_err)` or empty `catch {}`).
- **`scripts/lint-integration-env-gates.sh`:** Forbids unwired `process.env.<VAR> === "1"` or `!== "1"` anywhere under `apps/web-platform/{test,lib}/**/*.{ts,tsx}`. Use CLI flags or `Boolean(process.env.<VAR>)` / `=== "true"` for optional debug/config vars.
- **`scripts/lint-trap-tempfile-ownership.py`:** Forbids literal `"/tmp"` strings in TS test files; always use `os.tmpdir()` or `path.join(os.homedir(), ...)` / CLI `--bench-dir`.
- **`scripts/check-adr-ordinals.sh`:** `ADR-355` must keep zero `adr:` frontmatter key and `status: proposed`.
- **`apps/web-platform/test/approval/source-scan.ts` & `.dockerignore`:** `test/` is strictly outside `PRODUCTION_TREES` and Docker images.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

*(S1a touches zero App Router/Pages Router routes, zero `"use client"` components, and zero `"use server"` actions; all TypeScript code is Node.js test/spike harness code under `apps/web-platform/test/gvisor-canary-spike/`. Verification uses `npm run typecheck`, `npm run lint`, and `./node_modules/.bin/vitest run` inside `apps/web-platform`.)*

## Problem Statement

With Stage 0 Spike S4 (`#9846`) passing in PR `#14728`, the remotability half of `ADR-325` Flip Fact F2 is proven. The decisive runtime gate before committing to Epic `#9842` Stage 1 (per-session gVisor sandboxes) is **Stage 0 Spike S1a (`#9843`)**:

Anthropic's secure-deployment guide flags that gVisor (`runsc`) can add `~2x` overhead on simple syscalls and `10–200x` slowdown on open/close-heavy file I/O. Because the hosted Concierge workload is I/O-heavy (Node + `@anthropic-ai/claude-agent-sdk` + `@anthropic-ai/claude-code` CLI + `git` + `npm` + bash/file tools on a bind-mounted workspace), S1a must empirically measure gVisor `runsc` (`systrap`, `release-20261226.0`) against a bare baseline on the real workload — using numeric pass/fail thresholds locked in `ADR-355` **before** running — to decide whether gVisor passes into Stage 1 or fails its file-I/O gate (triggering `ADR-325` Flip Fact F2 evaluation and/or the TR5 hardened shared-kernel fallback rung).

## Proposed Solution

Execute Spike S1a in five ordered phases:

1. **Lock Pre-Run S1a Thresholds in `ADR-355` (BEFORE Running Benchmarks):** After CTO rulings on `T1–T4`, edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`) to add the locked `### Spike S1a (#9843) — Locked Pre-Run Criteria` table (`S1a-1` through `S1a-10`) and exact Flip Fact F2 / TR5 failure triggers before any canary measurement executes.
2. **Build `runsc` Pin/Verifier, Hardened OCI Bundle Builder, & Block-Storage Guard:** Implement `runsc-pin.ts` (SHA-256 verification of `release-20261226.0` archive/binary + CVE-2026-96812 ancestry metadata), `oci-bundle.ts` (rootless OCI `config.json` builder stripping all host/image device nodes, forbidding `/dev/cuse`, mounting read-only system/Node/`claude` paths, private `/proc` and `/tmp`, and read-write host-bind `/workspace` with fail-closed `statfs` check rejecting `tmpfs`/`ramfs`), and `runsc-runner.ts` (`runsc --platform=systrap --rootless --ignore-cgroups` lifecycle + `/proc/<pid>/status` `VmRSS`/`VmHWM` process-tree memory sampler).
3. **Build Local Synthetic Anthropic Messages SSE Mock Server & Benchmark Workloads:** Implement `mock-anthropic-sse.ts` (local `127.0.0.1` HTTP server implementing `POST /v1/messages` with tool-use round-trip turns and paced 50-delta SSE streaming turns, zero real credentials) and `workloads.ts` + `run-canary.ts` executing all 10 criteria (`S1a-1` through `S1a-10`) comparing bare baseline vs `runsc --directfs=true` (primary) and `runsc --directfs=false` (gofer comparison).
4. **Add Always-On Offline Unit Suites & Structural Boundary Guards:** Implement `runsc-pin.test.ts` (Guard 2: SHA-256 verification, CVE-2026-96812 device-node rejection, block-storage `statfs` guard), `mock-anthropic-sse.test.ts` (SSE mock + bare workload harness determinism), and `boundary-guard.test.ts` (Guard 1: zero production leakage into `PRODUCTION_TREES`/`PRODUCTION_FILES` + closed spike import allowlist, 5-row mutation matrix).
5. **Run Live `runsc` Canary, Record Raw Results, & Update `ADR-355`:** Run `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts` on block-backed host storage (`/data` or `$HOME/.cache` verified non-`tmpfs`), write `knowledge-base/project/s1a-gvisor-canary-spike-results.md` with verbatim raw numbers, hardware-parity caveats, explicit `## Verdict: PASS|FAIL` + Flip Fact F2 determination, update `ADR-355`'s Stage-0 status row (keeping `status: proposed` and `#9854` OPEN), and run all local quality gates.

## Technical Approach

### Architecture

```text
apps/web-platform/test/gvisor-canary-spike/ (quarantined outside PRODUCTION_TREES)
===================================================================================
[1] runsc-pin.ts (Supply-Chain Pin & SHA-256 Verifier)
    - Pinned release: release-20261226.0 (ancestor: 573a9e73cf844f9196cbdf776d6a98836b5c0f5c, CVE-2026-96812)
    - Verified SHA-256 constants (x86_64 .tar.zstd/.tar.bz2, aarch64 .tar.zstd)
    - Fail-closed archive/binary verification (refuses unverified binary)

[2] oci-bundle.ts (Hardened Rootless OCI Bundle + Block-Storage Guard)
    - statfsSync(workspaceDir).type check -> FAIL-CLOSED if TMPFS_MAGIC (0x01021994) or RAMFS_MAGIC (0x858458f6)
    - OCI config.json:
        * linux.devices = [] (explicitly strips/forbids /dev/cuse and all char/block host devices)
        * process.noNewPrivileges = true, dropped capabilities, cwd = "/workspace"
        * Read-only binds: /usr, /lib, /lib64, /bin, /etc/ssl, /etc/resolv.conf, Node dir, pinned claude CLI/SDK dir
        * Sandbox-private mounts: /proc (proc), /tmp (tmpfs), /home/sandbox (tmpfs)
        * Read-write host-bind: <block-backed-workspace> -> /workspace (mirrors ADR-119 LUKS ext4 bind)

[3] mock-anthropic-sse.ts (Synthetic Local Anthropic Messages SSE Server)
    - Binds 127.0.0.1:0 (zero real API keys, synthetic decoy sk-ant-s1a-synthetic-decoy-0000)
    - Implements POST /v1/messages (ADR-354 path contract):
        * Mode A (tool_roundtrip): emits tool_use (Bash/Read/Write in /workspace) -> receives tool_result -> final text
        * Mode B (streaming_delta): emits >= 50 paced content_block_delta SSE events with server monotonic timestamps

[4] runsc-runner.ts & workloads.ts & run-canary.ts (Bare vs runsc Canary Driver)
    - Arm 0: Bare native baseline (same Node, git, npm, claude CLI, block-backed workspace, mock SSE server)
    - Arm 1 (Primary Gate): runsc --platform=systrap --rootless --ignore-cgroups --directfs=true --network=host
    - Arm 2 (Gofer Comparison): runsc --platform=systrap --rootless --ignore-cgroups --directfs=false --network=host
    - Measures S1a-1..S1a-10 + samples /proc/<pid>/status (VmRSS, VmHWM) across sentry + gofer + workload tree
    - Outputs machine-readable JSON + Markdown scoreboard compared against locked ADR-355 thresholds
```

### Proposed Pre-Run Numeric Pass/Fail Thresholds (`T1`, Locked in `ADR-355` Before Execution)

*(Pending CTO ruling T1 in `decision-challenges.md`; these defaults become binding once ruled and committed to `ADR-355` before Phase 5 runs.)*

| ID | Metric (TR4 / `#9843` Dimension) | Primary Gate (`runsc --platform=systrap --directfs=true` on block-backed host bind-mount vs bare) | Flip Fact F2 / Fail Trigger |
|---|---|---|---|
| **S1a-1** | Cold-start latency (`N >= 10` runs: `node` ready + `claude --version`) | **`p95 <= 1,500 ms`**, `max <= 3,000 ms`, and incremental delta vs bare **`<= 1,200 ms`** | Breaching budget -> FAIL (triggers TR5/Kata S1b evaluation) |
| **S1a-2** | `git clone` of representative local bare repo (`>= 1,000` files, nested dirs, `N >= 5`) on block-backed `/workspace` | **Slowdown ratio `<= 4.0x`** vs bare AND absolute **`p95 <= 8,000 ms`** *(also record `--directfs=false` gofer ratio)* | **File-I/O gate breach -> FAIL + triggers `ADR-325` Flip Fact F2** |
| **S1a-3** | `npm install --offline --prefer-offline` of representative offline tarball tree (`>= 20` packages / `>= 500` extracted files, `N >= 5`; plus optional `bun install` informational arm) on block-backed `/workspace` | **Slowdown ratio `<= 5.0x`** vs bare AND absolute **`p95 <= 15,000 ms`** *(also record `--directfs=false` gofer ratio)* | **File-I/O gate breach -> FAIL + triggers `ADR-325` Flip Fact F2** |
| **S1a-4** | Open/close-heavy file-I/O microbenchmark (`2,000` small-file `open/write/stat/read/close` + recursive walk, `N >= 5`) on block-backed `/workspace` | **Slowdown ratio `<= 10.0x`** vs bare AND wall-clock **`p95 <= 5,000 ms`** *(also record `--directfs=false` gofer ratio)* | **File-I/O gate breach -> FAIL + triggers `ADR-325` Flip Fact F2** |
| **S1a-5** | Tool-call round-trip latency (real `claude` CLI / Agent SDK `query()` -> mock SSE `tool_use` -> real Bash/file execution in `/workspace` -> `tool_result`, `N >= 10` round trips) | **Incremental `p95` overhead `<= 250 ms`** over bare AND **slowdown ratio `<= 2.5x`** | Latency breach -> FAIL |
| **S1a-6** | Streaming-delta latency (`>= 50` paced `content_block_delta` SSE chunks × `>= 5` turns through real `claude` CLI / Agent SDK) | **Incremental `p95` overhead `<= 25 ms`** over bare (total local mock `p95 <= 50 ms`) | Latency breach -> FAIL |
| **S1a-7** | Steady-state and peak memory per sandbox (`runsc` sentry + gofer + Node + `claude` CLI sampled via `/proc/<pid>/status` `VmRSS`/`VmHWM`) | **Incremental `runsc` overhead `<= 128 MiB` steady-state / `<= 256 MiB` peak**; **total sandbox peak `<= 512 MiB`** (supports `ADR-355`'s `~30` sandboxes/host target) | Memory breach -> FAIL (re-size fleet / evaluate Kata S1b or TR5) |
| **S1a-8** | N-concurrent-sandbox run (`N = 4` concurrent `runsc` sandboxes running Node + `git` + file I/O + SSE CLI turns simultaneously) | **100% completion (`0` crashes, `0` OOMs, `0` cross-sandbox contamination)**; concurrent `p95` wall-clock **`<= 2.5x`** single-sandbox wall-clock | Crash, leak, or `> 2.5x` contention collapse -> FAIL |
| **S1a-9** | Syscall & real-workload compatibility | **100% pass:** `uname -r` confirms `gvisor` sentry (`4.19.0-gvisor`), Node ESM/crypto/TLS/child_process, `git` (`init`/`clone`/`status`/`diff`/`commit`), `npm install --offline`, real `claude` CLI (`--version` + SSE turn + tool call), zero unhandled `ENOSYS` errors | Any unhandled `ENOSYS` or workload failure -> FAIL |
| **S1a-10** | Supply-chain pin & CVE-2026-96812 device-node rejection | `runsc` SHA-256 verified to `release-20261226.0` (post-`573a9e73cf844f9196cbdf776d6a98836b5c0f5c`); OCI config strips/rejects all image-supplied device nodes; inside-sandbox probe proves opening/creating `/dev/cuse` and arbitrary char/block device nodes fails closed (`EPERM`/`EACCES`/`ENOENT`/`ENXIO`) | Unverified binary or device-node open succeeds -> FAIL |

**Exact `ADR-325` Flip Fact F2 Trigger:** Given S4 (`#9846`) already recorded `PASS` in PR `#14728`, **Flip Fact F2 holds if and only if S1a fails any of the three file-I/O gates (`S1a-2`, `S1a-3`, or `S1a-4`) on the primary `--directfs=true` host-bind block-storage configuration** (or if S1a fails `S1a-9` syscall compatibility on the real Node + `claude` CLI workload). If S1a fails non-F2 gates (`S1a-1`/`S1a-5`/`S1a-6`/`S1a-7`/`S1a-8`), S1a records `FAIL` and routes to Kata S1b (`#9863`) / TR5 shared-kernel fallback evaluation without falsely claiming an F2 file-I/O breach.

### Implementation Phases

#### Phase 1: Lock Pre-Run S1a Criteria into `ADR-355` (Before Any Measurement)

- After CTO rulings on `T1–T4` are recorded in `knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`, edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, NO `adr:` frontmatter key):
  - Add `#### Spike S1a (#9843) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26)` carrying the locked `S1a-1` through `S1a-10` table and exact Flip Fact F2 / TR5 trigger.
  - Keep the S1a status row marked `In progress (pre-run thresholds locked)` until Phase 5 completes.
- Verify `bash scripts/check-adr-ordinals.sh` exits 0.

#### Phase 2: Pin Verifier, Hardened OCI Bundle Builder, & `runsc` Runner

- Create under `apps/web-platform/test/gvisor-canary-spike/`:
  - `runsc-pin.ts`: Pinned `release-20261226.0` metadata, verified SHA-256 digests (`x86_64` `.tar.zstd`/`.tar.bz2`, `aarch64` `.tar.zstd`), CVE-2026-96812 commit provenance (`573a9e73cf844f9196cbdf776d6a98836b5c0f5c`), fail-closed SHA-256 verifier for downloaded archive and extracted `runsc` binary, and optional `--download` fetcher with atomic rename.
  - `oci-bundle.ts`:
    - `assertBlockBackedFilesystem(dirPath)`: checks `fs.statfsSync(dirPath).type` against `TMPFS_MAGIC = 0x01021994` and `RAMFS_MAGIC = 0x858458f6` (fail-closed throw `TmpfsBenchmarkTrapError` on tmpfs/ramfs).
    - `buildS1aOciConfig(opts)`: builds OCI 1.0+ `config.json` with `linux.devices: []`, validates no device node paths (`/dev/cuse`, char/block `mknod` entries) exist in requested mounts or image spec (`DeviceNodeRejectedError`), sets `noNewPrivileges: true`, `cwd: "/workspace"`, sandbox-private `proc` + `tmpfs` (`/tmp`, `/home/sandbox`), read-only system/Node/`claude` binds, and read-write host-bind `/workspace`.
    - `validateOciConfigNoDevices(config)`: pure exported validator checked by Guard 2 mutation tests.
  - `runsc-runner.ts`: Spawns `runsc --root=<stateDir> --platform=systrap --rootless --ignore-cgroups --directfs=<true|false> --network=host run <containerId>` with bounded timeouts, `/proc/<pid>/status` (`VmRSS`/`VmHWM`) polling across the container's sentry + gofer + workload descendants, and guaranteed `runsc kill` + `runsc delete --force` cleanup in `finally`.

#### Phase 3: Synthetic Anthropic Messages SSE Mock Server & Real-Workload Harness

- Create under `apps/web-platform/test/gvisor-canary-spike/`:
  - `mock-anthropic-sse.ts`: Local `node:http` server on `127.0.0.1:0` serving `POST /v1/messages` (and `POST /v1/messages/count_tokens`) with:
    - Deterministic `tool_use` -> `tool_result` -> final text conversation driver (measuring real `claude` CLI / Agent SDK tool-call round-trip latency).
    - Deterministic `>= 50`-chunk paced `content_block_delta` SSE stream driver recording server-side emission timestamps so client-side per-delta delivery latency is computed accurately without clock skew (same host clock).
    - Zero real credentials; refuses non-allowlisted paths (`404`, matching `ADR-354`).
  - `workloads.ts`:
    - Fixture generators (deterministic, zero network): representative local bare git repo (`>= 1,000` files across nested directories, multiple commits), representative offline npm tarball registry/cache (`>= 20` local `.tgz` packages extracting `>= 500` files), 2,000-file open/close/stat/read/write + recursive walk harness, real Node + `claude` CLI (`apps/web-platform/node_modules/.bin/claude`) + Agent SDK invocation payload carrying `ADR-354` env invariants (`ANTHROPIC_BASE_URL`, `ANTHROPIC_API_KEY=sk-ant-s1a-synthetic-decoy-0000`, `CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1`, `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000`) and multi-tenant SDK hygiene (`CLAUDE_CONFIG_DIR=/home/sandbox/.claude`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`), plus the CVE-2026-96812 device-node probe (`/dev/cuse` open + `mknod` attempt).
    - Percentile/statistics calculator (`p50`, `p95`, `max`, `mean`, slowdown ratio) and threshold evaluator against the locked `S1a-1..S1a-10` table.
  - `run-canary.ts`: Standalone CLI runner invoked via `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts` executing all 10 criteria across bare baseline, `runsc --directfs=true`, and `runsc --directfs=false` (for `S1a-2..S1a-4`), verifying `N = 4` concurrent sandboxes (`S1a-8`), and emitting machine-readable JSON + formatted Markdown tables.

#### Phase 4: Always-On Offline Unit Suites & Structural Guards

- Create under `apps/web-platform/test/gvisor-canary-spike/`:
  - `runsc-pin.test.ts` (**Guard 2**): Unit tests verifying `release-20261226.0` SHA-256 pin (positive match, mismatch reject, unknown arch reject), `validateOciConfigNoDevices` (rejects `/dev/cuse`, rejects non-empty `linux.devices`, rejects char/block mount options, passes hardened config), and `assertBlockBackedFilesystem` (rejects `TMPFS_MAGIC` and `RAMFS_MAGIC`, accepts `EXT4_SUPER_MAGIC` / `BTRFS_SUPER_MAGIC`), including all Guard 2 mutation rows.
  - `mock-anthropic-sse.test.ts`: Unit tests verifying the local synthetic Anthropic Messages SSE server (tool-use round-trip sequence, 50-delta SSE pacing & latency calculation, 404 on non-model paths, zero leaked timers on close) and the bare-baseline microbenchmark fixture builder (`< 5 s`, 100% offline, zero `runsc` binary needed).
  - `boundary-guard.test.ts` (**Guard 1**): Reuses `apps/web-platform/test/approval/source-scan.ts` (`importClosure`, `moduleEdges`, `globPrefix`, `codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `overlay`, `stripComments`) enforcing:
    1. Scan 1 (Spike quarantine): zero files in `PRODUCTION_TREES` + `PRODUCTION_FILES` + non-spike `test/` barrels import `test/gvisor-canary-spike/` (including `@/` alias, relative traversal, escaped strings, and ancestor `import.meta.glob`).
    2. Scan 2 (Spike dependency hygiene): zero modules inside `test/gvisor-canary-spike/` import `lib/supabase/*`, `server/byok*`, `server/cc-dispatcher*`, `server/model-relay*`, or any `@supabase/*` package (keeping S1a strictly credential-free and isolated from production server modules).
    3. All 5 Mutation Matrix rows (4 RED + 1 non-canonical must-PASS).

#### Phase 5: Execute Live `runsc` Canary, Publish Results, Update `ADR-355`, & Run Quality Gates

- Run `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts --runsc <verified-runsc-path> --bench-dir <block-backed-dir>` and capture raw JSON output (verified on non-`tmpfs` block storage, e.g., `/data` `ext4` or `$HOME/.cache` `btrfs`).
- Create `knowledge-base/project/s1a-gvisor-canary-spike-results.md` containing:
  - Explicit `## Verdict: PASS` or `## Verdict: FAIL` and explicit **`ADR-325` Flip Fact F2** verdict (given S4 `#9846` passed).
  - Complete measured scoreboard comparing bare baseline vs `runsc --directfs=true` (primary gate) vs `runsc --directfs=false` (gofer comparison) across all 10 criteria `S1a-1..S1a-10`, with raw `p50`/`p95`/`max`/slowdown-ratio/MiB values and exact host environment metadata (`uname -a`, CPU, RAM, filesystem type from `statfs`, `runsc --version`, `node -v`, `git --version`, `claude --version`).
  - Honest caveats: hardware-parity difference between local Linux 7.3.10 16-vCPU host and Hetzner Cloud EU `cpx32` (4 vCPU AMD EPYC / 8 GiB RAM), `--network=host` loopback mock SSE vs full sandbox netns egress (owned by S5 `#9847`), `--ignore-cgroups` rootless vs `ADR-161` systemd transient scopes (owned by S2 `#9844`), and synthetic mock SSE vs live Anthropic WAN RTT.
  - Fallback guidance if FAIL (TR5 hardened shared-kernel launcher rung + Flip Fact F2 managed-platform re-evaluation note, if triggered).
- Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:
  - Update the S1a row in the Stage-0 table with the measured verdict & link to `s1a-gvisor-canary-spike-results.md` (keeping `status: proposed`, `#9854` OPEN, and S1b/S0/S2/S3/S5/S6 rows intact).
- Run all local gates:
  - `bash scripts/check-adr-ordinals.sh`
  - `bash scripts/lint-integration-env-gates.sh`
  - `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/gvisor-canary-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts`
  - `cd apps/web-platform && npm run typecheck && npm run lint`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `git diff --name-only origin/main` confirms zero edits to any production file.

## Files to Edit

1. `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (~55 lines added: locked S1a pre-run numeric thresholds before execution + measured S1a outcome row after execution; keeps `status: proposed` and `#9854` OPEN).

*(Zero edits to live production files under `apps/web-platform/{server,lib,app,components,hooks,scripts,infra}` or `.github/workflows/`.)*

## Files to Create

1. `apps/web-platform/test/gvisor-canary-spike/runsc-pin.ts` (~140 LOC)
2. `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts` (~210 LOC)
3. `apps/web-platform/test/gvisor-canary-spike/runsc-runner.ts` (~210 LOC)
4. `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.ts` (~200 LOC)
5. `apps/web-platform/test/gvisor-canary-spike/workloads.ts` (~320 LOC)
6. `apps/web-platform/test/gvisor-canary-spike/run-canary.ts` (~240 LOC)
7. `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts` (~150 LOC)
8. `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.test.ts` (~160 LOC)
9. `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` (~220 LOC)
10. `knowledge-base/project/s1a-gvisor-canary-spike-results.md` (~220 LOC)

## Open Code-Review Overlap

None. (Queried `gh issue list --label code-review --state open --json number,title,body --limit 200` and matched via standalone `jq --arg` against `ADR-355-tenant-sandboxed-executor-topology.md`, `s1a-gvisor-canary-spike-results.md`, and `gvisor-canary-spike`: 0 matches.)

## Architecture Decision (ADR/C4)

### ADR

- **Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`** (already on `main` with `status: proposed`, no `adr:` frontmatter key):
  - Before running S1a measurements: insert the CTO-ruled pre-run numeric pass/fail thresholds (`S1a-1..S1a-10`) and the exact `ADR-325` Flip Fact F2 / TR5 trigger.
  - After running S1a measurements: record the measured S1a outcome in the Stage-0 criteria table, keeping `status: proposed` and `#9854` OPEN until S0–S6 report.

### C4 views

No C4 `.c4` edits in this PR:
- **(a) External human actors:** Unchanged — S1a adds zero human actors or user-facing surfaces.
- **(b) External systems / vendors:** Unchanged — S1a runs locally against a synthetic loopback SSE mock server with zero paid cloud or vendor dependencies.
- **(c) Containers / data stores:** Unchanged — zero live containers, runtime topologies, or persistent stores change in Stage 0.
- **(d) Actor↔surface access relationships:** Unchanged — `executorSupervisor` and `tenantSandbox` C4 elements remain sequenced with Stage 1 once Stage-0 spikes complete and `ADR-355` flips out of `proposed`.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| **Provision a throwaway Hetzner Cloud EU `cpx32` via Terraform/SSH during this PR** | Violates zero-prod-mutation, zero-SSH, and zero-paid-spend Stage-0 execution discipline; introduces IaC/credential friction into a runtime canary. Local Linux x86_64 `runsc --platform=systrap --rootless --ignore-cgroups` on block-backed storage yields reproducible relative slowdown ratios while documenting hardware-parity caveats for Stage-1/S2 target-host conformance (T2). |
| **Add a `.github/workflows/s1a-gvisor-canary.yml` `workflow_dispatch` job** | Adds permanent CI workflow maintenance overhead for a one-off Stage-0 spike and introduces runner-image drift; standalone `tsx test/gvisor-canary-spike/run-canary.ts` plus always-on offline Vitest unit/guard suites cover both live measurement and CI verification cleanly (T2). |
| **Benchmark inside `/tmp` (`tmpfs`) or an OCI in-memory overlay (`--overlay2=all:memory`)** | Masks gVisor's host-bind filesystem overhead by measuring RAM instead of block storage (`2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`), invalidating the Flip Fact F2 file-I/O gate. Enforcing block-backed `statfs` + host-bind `/workspace` measures real production-like I/O (T3). |
| **Test only `--directfs=true` without measuring `--directfs=false` gofer mode** | Hides the security-vs-performance delta between sentry-direct access and gofer-isolated access; measuring `--directfs=true` as the primary gate while recording `--directfs=false` side-by-side equips Stage 1 / S2 with real data (T3). |
| **Put live `runsc` benchmarks in `.test.ts` behind `process.env.S1A_RUNSC === "1"`** | Trips `scripts/lint-integration-env-gates.sh` (unwired env gate) and Vitest's 16 s `testTimeout`; separating offline unit/guard `.test.ts` suites from standalone `run-canary.ts` keeps CI fast, deterministic, and vacuity-free (T4). |
| **Hit live Anthropic API during S1a benchmarks** | Requires live secrets, incurs paid spend, and injects 300–2,000 ms WAN variance that obscures gVisor's streaming-delta and tool-call overhead; local synthetic Anthropic Messages SSE mock server isolates sandbox overhead cleanly. |

## User-Brand Impact

- **If this lands broken, the user experiences:** Zero hosted user impact in Stage 0 — S1a modifies zero live production execution paths, API routes, migrations, container images, or user-facing screens; a broken S1a harness fails only local/CI spike checks. (Downstream in Epic `#9842` Stage 1, adopting an unverified or overly slow sandbox runtime would degrade Concierge responsiveness or weaken tenant isolation — `single-user incident` — which S1a prevents by gating before Stage 1.)
- **If this leaks, the user's data / workflow / money is exposed via:** Zero live tenant credentials, PII, or production sessions touch S1a's synthetic harness (synthetic decoy key `sk-ant-s1a-synthetic-decoy-0000`, synthetic local git/npm fixtures, and loopback mock SSE server only). In Stage 1, an unpatched `runsc` CVE-2026-96812 device-node escape would expose host/sibling tenant data (`single-user incident`), which S1a explicitly guards against via SHA-256 pinning `release-20261226.0` and device-node rejection (`S1a-10`).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Chosen `none` rather than `single-user incident` because this Stage-0 spike PR ships strictly quarantined test/benchmark code under `apps/web-platform/test/gvisor-canary-spike/` and `status: proposed` architecture/results docs under `knowledge-base/`, with zero edits to production runtime files or sensitive paths.
- *Scope-out override:* `threshold: none, reason: Stage 0 Spike S1a ships only test/spike harness code outside PRODUCTION_TREES and proposed-status documentation, with zero mutations to live production execution paths or sensitive paths.`

## Observability

```yaml
liveness_signal:
  what: "CI Vitest unit-project execution of apps/web-platform/test/gvisor-canary-spike/*.test.ts + scripts/check-adr-ordinals.sh + scripts/lint-integration-env-gates.sh + recorded S1a verdict in knowledge-base/project/s1a-gvisor-canary-spike-results.md"
  cadence: "per-PR and per-push to main (GitHub Actions CI test job and guards-ruleset)"
  alert_target: "PR required checks (CI test job & guards-ruleset)"
  configured_in: "apps/web-platform/vitest.config.ts:86-88, scripts/check-adr-ordinals.sh:1-110, and scripts/lint-integration-env-gates.sh:1-337"

error_reporting:
  destination: "GitHub Actions CI job output and Vitest structured assertion diffs (zero runtime Sentry emission — test/spike paths only, zero production runtime surface)"
  fail_loud: "Non-zero exit from vitest run, tsc --noEmit, eslint, lint-integration-env-gates.sh, or check-adr-ordinals.sh, plus explicit FAIL verdict line in s1a-gvisor-canary-spike-results.md if any ADR-355 S1a threshold is breached"

failure_modes:
  - mode: "Production code accidentally imports S1a spike harness or spike imports Supabase/BYOK server modules"
    detection: "boundary-guard.test.ts (PRODUCTION_TREES + spike dependency AST scan) on every CI build"
    alert_route: "GitHub Actions CI unit-test failure on PR"
  - mode: "runsc SHA-256 pin drift, CVE-2026-96812 device-node bypass in OCI builder, or tmpfs benchmark trap regression"
    detection: "runsc-pin.test.ts (Guard 2 mutation-tested assertions) on every CI build"
    alert_route: "GitHub Actions CI unit-test failure on PR"
  - mode: "Unwired process.env.<VAR> === '1' gate, literal '/tmp' tempfile violation, or ADR-355 ordinal/frontmatter drift"
    detection: "scripts/lint-integration-env-gates.sh, scripts/lint-trap-tempfile-ownership.py, and scripts/check-adr-ordinals.sh"
    alert_route: "GitHub Actions guards-ruleset failure on PR"

logs:
  where: "GitHub Actions workflow run logs and committed benchmark results in knowledge-base/project/s1a-gvisor-canary-spike-results.md"
  retention: "90 days (GitHub Actions default) and permanent in git history for s1a-gvisor-canary-spike-results.md"

discoverability_test:
  command: "grep -qE '^## Verdict: (PASS|FAIL)' knowledge-base/project/s1a-gvisor-canary-spike-results.md && grep -q '^status: proposed' knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md && printf 'S1A_SPIKE_ARTIFACTS_OK\\n'"
  expected_output: "S1A_SPIKE_ARTIFACTS_OK"
```

## Guard Contract

### Guard 1 — S1a Zero-Production-Leakage & Credential-Free Spike Boundary Guard

**Property.** Zero files across the entire production codebase (`PRODUCTION_TREES`, `PRODUCTION_FILES`, and non-spike `test/` barrels) import any file under `apps/web-platform/test/gvisor-canary-spike/`, and zero modules inside `apps/web-platform/test/gvisor-canary-spike/` import production credential/DB/dispatcher modules (`lib/supabase/*`, `@supabase/*`, `server/byok*`, `server/cc-dispatcher*`, `server/model-relay*`) or use evasive dynamic module loaders.

**Assembly.** Structural AST walk via `importClosure`, `moduleEdges`, `globPrefix`, `codeTree`, and `stripComments` from `apps/web-platform/test/approval/source-scan.ts` over two chokepoints: (1) every code file yielded by `PRODUCTION_TREES.flatMap(d => codeTree(APP_ROOT, d))` plus `PRODUCTION_FILES` (plus `proxy.ts` if present, non-spike `test/` files, and an injectable `extraProdFiles` seam for `overlay()` mutation tests) checked via `moduleEdges` (normalizing `@/`, decoding JS string escapes, and resolving `globPrefix` on `import.meta.glob`) for any edge targeting `test/gvisor-canary-spike/`, with an anti-vacuity floor `checkedProdFiles >= 50`; and (2) every `.ts` file yielded by `codeTree(APP_ROOT, "test/gvisor-canary-spike")` (anti-vacuity floor `checkedSpikeFiles >= 6`) checked over transitive `importClosure` + `moduleEdges` + comment-stripped `EVASIVE_LOADER_RE` against denied production/credential specifiers (`lib/supabase/*`, `@supabase/*`, `server/byok*`, `server/cc-dispatcher*`, `server/model-relay*`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant `import { RUNSC_PIN } from "../test/gvisor-canary-spike/runsc-pin"` into a second production file `server/z-s1a-prod-leak.ts` (plus unnormalized `@/server/../test/gvisor-canary-spike/runsc-pin` and root ancestor `import.meta.glob("../**/*.ts")`) via `overlay()` + `extraProdFiles` | RED |
| 2 | Plant `import { createServiceClient } from "@/lib/supabase/service"` (and `@supabase/supabase-js` and `process?.getBuiltinModule?.("node:module")`) into `test/gvisor-canary-spike/run-canary.ts` via `overlay()` | RED |
| 3 | Plant `import { resolveKeyOwnerThenLease } from "@/server/byok-resolver"` into `test/gvisor-canary-spike/workloads.ts` via `overlay()` | RED |
| 4 | Dispatch vacuity check: pass empty `prodFiles: []`, unreadable `prodFiles`, or empty `spikeFiles: []` to `runS1aBoundaryAudit()` and assert it throws `/vacuity failure/` | RED |
| 5 | Non-canonical must-PASS input: plant a compliant helper `test/gvisor-canary-spike/extra-stats.ts` importing only `"node:crypto"` and `"node:fs"` via `overlay()` and assert `runS1aBoundaryAudit()` stays GREEN | PASS |

### Guard 2 — `runsc` SHA-256 Pin, CVE-2026-96812 Device-Node Rejection, & Block-Storage Benchmark Guard

**Property.** No `runsc` binary executes unless its SHA-256 matches the pinned `release-20261226.0` digest (post-CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`), no OCI bundle passes validation if it carries any device node entry (`/dev/cuse` or any `linux.devices` / `dev` mount option), and no file-I/O benchmark runs on a `tmpfs` or `ramfs` mount.

**Assembly.** Direct execution of the three fail-closed validators that gate every `run-canary.ts` launch (`verifySha256Digest` in `runsc-pin.ts`, `validateOciConfigNoDevices` in `oci-bundle.ts`, and `assertBlockBackedFilesystem` in `oci-bundle.ts` driven through an injectable `statfsTypeReader` seam) in `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts`, verifying both canonical pass cases and adversarial mutations across every validator entry point.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip one hex byte in a fixture buffer passed to `verifySha256Digest(buf, expectedHex)` (simulating tampered `runsc` archive/binary) | RED |
| 2 | Inject `{ path: "/dev/cuse", type: "c", major: 10, minor: 203 }` into `ociConfig.linux.devices` or a `/dev/cuse` bind mount into `ociConfig.mounts` and pass to `validateOciConfigNoDevices()` | RED |
| 3 | Supply `TMPFS_MAGIC` (`0x01021994`) or `RAMFS_MAGIC` (`0x858458f6`) via `statfsTypeReader` to `assertBlockBackedFilesystem()` (simulating the `/tmp` tmpfs benchmark trap) | RED |
| 4 | Non-canonical must-PASS input: pass valid `EXT4_SUPER_MAGIC` (`0xef53`) / `BTRFS_SUPER_MAGIC` (`0x9123683e`), matching SHA-256 digest, and device-free OCI config with `noNewPrivileges: true` | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "gVisor (`runsc`, systrap platform) runs the real hosted-agent workload (Node SDK loop + `claude` CLI + git + bash tools + outbound HTTPS) with acceptable overhead" `[issue #9843]` | Phases 2–3 / `oci-bundle.ts`, `runsc-runner.ts`, `mock-anthropic-sse.ts`, `workloads.ts`, `run-canary.ts` | mapped |
| 2 | "run the real workload in a runsc sandbox vs. a bare baseline: cold start, `git clone` of a representative workspace, bun/npm install, tool-call round-trip latency, streaming-delta latency, steady-state and peak memory per sandbox, and an N-concurrent-sandbox run." `[issue #9843]` | Phase 3 & Phase 5 / `workloads.ts`, `run-canary.ts` (`S1a-1` through `S1a-9`) | mapped |
| 3 | "Numeric pass/fail thresholds are fixed in the ADR draft BEFORE the run (cold-start budget, slowdown ratio for clone/install, memory per sandbox, p95 streaming latency). Record raw numbers either way." `[issue #9843]` | Phase 1 / `ADR-355-tenant-sandboxed-executor-topology.md` (`S1a-1..S1a-10` pre-run lock) + `decision-challenges.md` (T1) | mapped |
| 4 | "On a throwaway cpx32 (EU)" `[issue #9843]` | Reconciled via local zero-spend / zero-SSH / zero-prod-mutation `runsc` execution on block-backed storage + explicit hardware-parity disclosure (T2) | descoped — justification: Zero-prod-mutation / zero-SSH / zero-paid-spend Stage-0 execution discipline precludes provisioning a paid Hetzner cloud VM during an autonomous spike PR; local Linux x86_64 `runsc --platform=systrap --rootless --ignore-cgroups` yields portable slowdown ratios and absolute measurements with hardware-parity caveats recorded for Stage-1/S2 host conformance |
| 5 | "Fail -> fallback: Hardened shared-kernel launcher rung (spec TR5), documented honestly as shared-kernel; open the conditional fallback-design issue." `[issue #9843]` & "explicit Flip Fact F2 verdict" `[brief / ADR-325]` | Phase 1 & Phase 5 / `ADR-355` Flip Fact F2 + TR5 fail trigger & `s1a-gvisor-canary-spike-results.md` verdict section | mapped |
| 6 | "Deliverable: Results note under `knowledge-base/project/` plus a go/no-go line in the epic." `[issue #9843]` | Phase 5 / `knowledge-base/project/s1a-gvisor-canary-spike-results.md` + `ADR-355` S1a status row (parent posts epic go/no-go line on merge) | mapped |
| 7 | "SHA256-pinned `runsc` `release-20261226.0` downloader/verifier + CVE-2026-96812 device-node rejection check" `[brief / Epic #9842 spec]` | Phase 2 & Phase 4 / `runsc-pin.ts`, `oci-bundle.ts`, `runsc-pin.test.ts` (`S1a-10`, Guard 2) | mapped |
| 8 | "quarantine boundary guard under `apps/web-platform/test/gvisor-canary-spike/` with 0 production file edits" `[brief]` | Phase 4 / `boundary-guard.test.ts` (Guard 1) + zero production files in `## Files to Edit` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (edit) | Ask 3 ("Numeric pass/fail thresholds are fixed in the ADR draft BEFORE the run") & Ask 5 ("Flip Fact F2 verdict") | asked |
| `apps/web-platform/test/gvisor-canary-spike/runsc-pin.ts` & `runsc-pin.test.ts` | Ask 7 ("SHA256-pinned `runsc` `release-20261226.0` downloader/verifier + CVE-2026-96812 device-node rejection check") | asked |
| `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts` & `runsc-runner.ts` | Ask 1 & Ask 2 ("run the real workload in a runsc sandbox vs. a bare baseline") & Ask 7 ("CVE-2026-96812 device-node rejection check") | asked |
| `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.ts` & `mock-anthropic-sse.test.ts` | Ask 1 & Ask 2 ("Node SDK loop + `claude` CLI + git + bash tools + outbound HTTPS", "tool-call round-trip latency, streaming-delta latency") | asked |
| `apps/web-platform/test/gvisor-canary-spike/workloads.ts` & `run-canary.ts` | Ask 2 ("cold start, `git clone` of a representative workspace, bun/npm install, tool-call round-trip latency, streaming-delta latency, steady-state and peak memory per sandbox, and an N-concurrent-sandbox run") | asked |
| `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` | Ask 8 ("quarantine boundary guard under `apps/web-platform/test/gvisor-canary-spike/` with 0 production file edits") | asked |
| `knowledge-base/project/s1a-gvisor-canary-spike-results.md` | Ask 6 ("Results note under `knowledge-base/project/`") & Ask 3 ("Record raw numbers either way.") | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `apps/web-platform` (test-only subtree)
- Planned files: 11 (1 edit to `ADR-355`, 10 new spike/results files) | Estimated changed lines: ~2,125 (all quarantined test/spike + docs; 0 production lines modified)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — exceeds the 800-line advisory threshold solely because Spike S1a delivers the pre-run `ADR-355` threshold lock, the self-contained `runsc` OCI/SSE canary harness + offline unit/guard suites, and the measured results note as one atomic Stage-0 deliverable for `#9843`; splitting the pre-run lock from the measurement harness would fracture `#9843`'s single-PR evidence chain, and zero production files are modified.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Pre-run `ADR-355` threshold lock):** `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` carries the CTO-ruled pre-run numeric pass/fail thresholds (`S1a-1..S1a-10`) and exact `ADR-325` Flip Fact F2 / TR5 trigger committed **before** running canary measurements, retains `status: proposed` (no `adr:` frontmatter key), and keeps `#9854` OPEN.
- [ ] **AC-2 (`runsc` SHA-256 pin & CVE-2026-96812 check):** `runsc-pin.ts` pins `release-20261226.0` with verified SHA-256 digests (`951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab` x86_64 zstd, `6b8ecf65d857759fb55a8dbf265d902873a4156de016e6c7185813b7985209a2` x86_64 bz2, `a8c21358e41d75912a5e037504552dc11b927ccba54938fc3e1b5fb6be7f26fc` aarch64 zstd), documents CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c` ancestry, fails closed on digest mismatch, strips/rejects all host and image-supplied device nodes in OCI `config.json`, and confirms inside `runsc` that `/dev/cuse` and arbitrary char/block device opens/mknod fail closed (`S1a-10`).
- [ ] **AC-3 (Block-backed host-bind I/O enforcement):** `oci-bundle.ts` verifies the host-bind `/workspace` directory via `statfs` magic (rejecting `TMPFS_MAGIC` and `RAMFS_MAGIC` fail-closed) and measures `S1a-2` (`git clone`), `S1a-3` (`npm install --offline`, plus optional `bun`), and `S1a-4` (`2,000` small-file open/close/stat/read/write + walk) across bare baseline, `runsc --directfs=true` (primary gate), and `runsc --directfs=false` (gofer comparison).
- [ ] **AC-4 (Real Node + pinned `claude` CLI + synthetic SSE execution):** `mock-anthropic-sse.ts` + `workloads.ts` execute the real Node runtime and pinned `@anthropic-ai/claude-code@2.1.321` / `@anthropic-ai/claude-agent-sdk@0.3.321` inside `runsc --platform=systrap --rootless --ignore-cgroups` against the local synthetic Anthropic Messages SSE mock server (zero real API keys, `ADR-354` env invariants + multi-tenant SDK hygiene), measuring cold start (`S1a-1`), tool-call round-trip latency (`S1a-5`), streaming-delta p95 latency (`S1a-6`), and syscall compatibility (`S1a-9`, including `uname -r` confirming `gvisor`).
- [ ] **AC-5 (Memory & N-concurrent-sandbox scaling):** `runsc-runner.ts` + `run-canary.ts` measure steady-state and peak memory per sandbox (`S1a-7`, sentry + gofer + workload `VmRSS`/`VmHWM`) and execute `N = 4` concurrent `runsc` sandboxes (`S1a-8`) with 100% completion, 0 crashes/OOMs, and 0 cross-sandbox workspace leaks.
- [ ] **AC-6 (Results note, `ADR-355` update, & explicit Flip Fact F2 verdict):** `knowledge-base/project/s1a-gvisor-canary-spike-results.md` records verbatim raw measurements for all 10 criteria (`bare`, `runsc --directfs=true`, and `runsc --directfs=false` for file I/O), host environment & hardware-parity caveats, an explicit `## Verdict: PASS` or `## Verdict: FAIL` line, and an explicit `ADR-325` Flip Fact F2 determination (noting S4 `#9846` passed); `ADR-355`'s Stage-0 table is updated with the S1a verdict while remaining `status: proposed`.

### Non-Functional Requirements

- [ ] **NFR-1 (Zero production mutation & Guard 1):** `git diff --name-only origin/main` touches ONLY `knowledge-base/` and `apps/web-platform/test/gvisor-canary-spike/`; `boundary-guard.test.ts` (Guard 1) passes all 5 mutation-matrix rows and `runsc-pin.test.ts` (Guard 2) passes all 4 mutation-matrix rows.
- [ ] **NFR-2 (CI & lint compliance):** Zero unwired `process.env.<VAR> === "1"` / `!== "1"` gates (`scripts/lint-integration-env-gates.sh` exits 0), zero literal `"/tmp"` strings in TS files (`scripts/lint-trap-tempfile-ownership.py --check-highwater` exits 0), zero app-containment escapes (`test/repo-wide-containment.test.ts` passes), and zero new ESLint warnings/errors (`test/eslint-config.test.ts` passes).
- [ ] **NFR-3 (Always-on fast offline unit tests):** `apps/web-platform/test/gvisor-canary-spike/*.test.ts` runs unconditionally in Vitest `unit` without network access or pre-installed `runsc` binary, completing in `< 10 s` total.

### Quality Gates

- [ ] `bash scripts/check-adr-ordinals.sh` exits 0.
- [ ] `bash scripts/lint-integration-env-gates.sh` exits 0.
- [ ] `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater` exits 0.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/gvisor-canary-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts` passes 100%.
- [ ] `cd apps/web-platform && npm run typecheck && npm run lint` exits 0 with zero errors/warnings introduced.
- [ ] `bash plugins/soleur/test/c4-count-parity.test.sh` exits 0.

## Domain Review

**Domains relevant:** Engineering (CTO), Operations (COO), Product (CPO), Legal (CLO) — carried forward from Epic `#9842` brainstorm/spec (`knowledge-base/project/specs/archive/20261118-115528-feat-tenant-executor-topology/spec.md`) plus pending CTO technical rulings `T1–T4` (`knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`).

### Engineering (CTO)

**Status:** pending CTO rulings `T1–T4` before `soleur:work` begins (pre-run thresholds + F2 trigger, execution substrate & hardware-parity disclosure, `--directfs` filesystem matrix, quarantine boundary).

### Legal (CLO) / Operations (COO) / Product (CPO)

**Status:** reviewed (carry-forward from Epic `#9842` spec; zero net-new Stage-0 S1a legal/ops/product surface — zero new sub-processors, zero production data movement, zero paid spend, zero UI surfaces). Product/UX Gate tier: **NONE** (mechanical UI-surface override checked: zero files match `ui-surface-terms.md`).

## Test Scenarios

### Unit & Guard Tests (`unit`, Always-On Offline in CI)

- **T-U1 (`unit` — Guard 2 SHA-256 Pin & CVE-2026-96812 Device-Node Guard in `runsc-pin.test.ts`):** Verify `release-20261226.0` SHA-256 matcher accepts exact digest and rejects 1-byte tamper, unknown arch, or empty input; verify `validateOciConfigNoDevices` rejects `/dev/cuse` in `linux.devices` or `mounts`, rejects any char/block device mount option, and accepts the hardened default OCI config; verify `assertBlockBackedFilesystem` rejects `TMPFS_MAGIC` (`0x01021994`) and `RAMFS_MAGIC` (`0x858458f6`) and accepts `EXT4_SUPER_MAGIC` (`0xef53`) and `BTRFS_SUPER_MAGIC` (`0x9123683e`).
- **T-U2 (`unit` — Synthetic Anthropic Messages SSE Server & Bare Fixture Harness in `mock-anthropic-sse.test.ts`):** Verify local HTTP server serves `POST /v1/messages` tool-use round-trip sequence (`tool_use` -> `tool_result` -> final text) and 50-delta paced SSE stream with monotonic timing metadata, rejects non-model paths with HTTP 404, cleans up all timers/sockets on `close()`, and runs the deterministic bare open/close microbenchmark cleanly in `< 3 s`.
- **T-U3 (`unit` — Guard 1 Zero-Production-Leakage & Spike Boundary Guard in `boundary-guard.test.ts`):** Execute Scans 1–2 on the shipped tree and all 5 Guard 1 mutation-matrix rows (production leak via relative/`@/`/ancestor-glob, Supabase import in spike, BYOK import in spike, vacuity empty-list throw, non-canonical compliant helper PASS).

### Live Canary Benchmarks (`run-canary.ts`, Real `runsc release-20261226.0` vs Bare Baseline)

- **T-C1 (`S1a-1` Cold Start):** `N = 10` iterations of Node readiness + `claude --version` in bare vs `runsc --platform=systrap --directfs=true`.
- **T-C2 (`S1a-2` `git clone`):** `N = 5` iterations cloning representative `>= 1,000`-file bare git repo into block-backed `/workspace` across bare, `runsc --directfs=true`, and `runsc --directfs=false`.
- **T-C3 (`S1a-3` `npm` / `bun` install):** `N = 5` iterations of `npm install --offline --prefer-offline` (plus `bun install` informational arm) on `>= 20` local synthetic tarballs (`>= 500` extracted files) in block-backed `/workspace` across bare, `runsc --directfs=true`, and `runsc --directfs=false`.
- **T-C4 (`S1a-4` Open/Close File-I/O):** `N = 5` iterations of `2,000` small-file `open/write/stat/read/close` + recursive walk on block-backed `/workspace` across bare, `runsc --directfs=true`, and `runsc --directfs=false`.
- **T-C5 (`S1a-5` & `S1a-6` Real `claude` CLI / SDK Tool-Call & Streaming-Delta Latency):** `>= 10` tool-call round trips + `>= 5` × `50`-delta SSE turns using real `apps/web-platform/node_modules/.bin/claude` / Agent SDK against `mock-anthropic-sse.ts` in bare vs `runsc --directfs=true`.
- **T-C6 (`S1a-7` & `S1a-8` Memory & N-Concurrent Sandboxes):** Sample sentry + gofer + workload `VmRSS`/`VmHWM` during idle and active runs, then launch `N = 4` concurrent `runsc` sandboxes with disjoint `/workspace` binds and assert 100% completion, 0 cross-sandbox leaks, and bounded wall-clock ratio.
- **T-C7 (`S1a-9` & `S1a-10` Syscall Compatibility & CVE-2026-96812 Runtime Probe):** Verify `uname -r` reports `gvisor`, zero unhandled `ENOSYS` across Node/git/npm/`claude`, and live inside-sandbox probe fails closed on `/dev/cuse` open and `mknod`.

## Risks & Mitigations

| Risk | Severity | Mitigation |
|---|---|---|
| **Hardware-parity gap (local 16-vCPU host vs Hetzner Cloud EU `cpx32` 4-vCPU / 8 GiB)** | Medium | Record relative slowdown ratios (`runsc / bare`) as the primary hardware-portable signal alongside absolute numbers; disclose exact host specs and caveat explicitly in `s1a-gvisor-canary-spike-results.md` and `ADR-355`; require target-host conformance verification on `cpx32` during Stage 1 / S2 (`#9844`). |
| **`tmpfs` benchmark trap inflating file-I/O performance** | High | Enforce `assertBlockBackedFilesystem()` (`statfs` rejecting `TMPFS_MAGIC` and `RAMFS_MAGIC`) fail-closed before every file-I/O benchmark and record the exact `df -T` filesystem type in results JSON/Markdown. |
| **`--directfs=true` vs `--directfs=false` gofer security/performance divergence** | Medium | Gate primary thresholds on `--directfs=true` (gVisor's documented default) while measuring and publishing `--directfs=false` side-by-side on all file-I/O workloads so S2/S6 can decide whether gofer isolation is affordable. |
| **Rootless `--network=host` vs full sandbox netns (`--network=sandbox`) difference** | Low | S1a isolates compute/syscall/file-I/O/CLI overhead using loopback mock SSE; full sandbox netns egress filtering and latency are explicitly scoped to S5 (`#9847`) and noted as a caveat in results. |
| **Real `claude` CLI telemetry/update network attempts or config writes inside read-only rootfs** | Medium | Set `CLAUDE_CONFIG_DIR=/home/sandbox/.claude` (writable sandbox-private `tmpfs`), `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `DISABLE_AUTOUPDATER=1`, `DISABLE_TELEMETRY=1`, `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, and `ANTHROPIC_BASE_URL=http://127.0.0.1:<port>` so the CLI runs 100% offline against the mock server. |
| **Leaked `runsc` container state or scratch directories on crash/interrupt** | Medium | Wrap every sandbox execution in `try/finally` calling `runsc kill` + `runsc delete --force` and removing ephemeral bundle/workspace dirs, with bounded timeouts and `.unref()`'d timers. |
