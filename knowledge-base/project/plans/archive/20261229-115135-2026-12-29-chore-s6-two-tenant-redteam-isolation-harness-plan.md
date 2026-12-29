---
title: "chore(s6-redteam-isolation): two-tenant red-team isolation harness (Stage-1 merge gate)"
type: chore
date: 2026-12-29
slug: chore-s6-two-tenant-redteam-isolation-harness
branch: feat-one-shot-9848-s6-redteam-isolation-harness
issue: 9848
closes:
  - 9848
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# chore(s6-redteam-isolation): Stage-0 Spike S6 — Two-Tenant Red-Team Isolation Harness (`#9848`, Stage-1 Merge Gate)

> **Stage-0 Spike Scope (`Ref #9773`, `Ref #9842`, `Ref #9854`, `Ref #14404`):** Closes `#9848` only. Keeps `#9773`, `#9842`, `#9854`, and `#14404` **OPEN**. Keeps `ADR-355` at `status: proposed`, keeps `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, and `FLAG_CREDENTIAL_BROKER=0`, makes **zero** edits to production runtime code, `apps/web-platform/infra/**`, sibling spikes (`test/s3-credential-broker-spike/`, `test/s5-netns-egress-spike/`, `test/s8-legacy-runner-classification-spike/`, `test/gvisor-canary-spike/`, `test/remote-query-spike/`), frozen Stage-3 legal files (`TC_VERSION = "2.6.2"`), or `opencode-stage3-wbs-v2.5.md`, and executes all live probes locally at **`$0.00`** live cash spend without `sudo`. (`apps/web-platform/test/helpers/real-sdk-files.ts` receives data-only registration entries for `test/bwrap-test-wrapper.test.ts` parity.)

## Overview

Stage-0 Spike S6 (`#9848`, Epic `#9842`, `ADR-355` Threats `T1–T3`, `T10`, `T11`, `spec TR7`) delivers the two-tenant red-team isolation harness that becomes the mandatory **Stage-1 merge gate**.

A binding CTO technical ruling (`T0`–`T5`, `2026-12-29`) sequenced S6 ahead of S0 (`#9859`) because:
1. S6 executes completely at `$0.00` locally on pinned rootless `runsc release-20261226.0`, local `bwrap`, and Node, whereas S0 Arms A/B require `k3s` + Hetzner Cloud `cpx32` parity (bundled with S2 `#9844` once spend-authorized).
2. S6 fail-fast tests the highest-risk residual of CTO R1 (`runsc --directfs=true` sentry host-FD exposure under Threats `T3`/`T5`, plus repo-controlled `.claude/settings.json`/`.git`/device-node attacks) before investing in Stage-1 orchestrator choice.

## Target User Impact

- **Worst the target user experiences if this fails (silently or loudly):** A vacuous or incomplete red-team gate would allow a cross-tenant heap, `/proc`, filesystem, launch-claim, replay-buffer, or repo-hook isolation bug to reach Stage 1, exposing one hosted tenant's repository source, prompt history, or credentials to a neighboring tenant (**single-user incident**).
- **Mitigation:** Pre-run numeric criteria (`S6-1`..`S6-8`) locked in `ADR-355` before execution; mandatory non-vacuous in-process baseline `MUST_FAIL` proof (`S6-1`); mandatory planted positive-control token in multi-encoding canary scanning (`S6-2`, `S6-6`); real `StreamReplayBuffer` testing (`S6-4`); honest shared-kernel residual disclosure on `bwrap` (`S6-3`); and strict quarantine guard (`S6-8`).

## CTO Binding Rulings (`T0`–`T5`, `2026-12-29`)

- **T0 (Sequencing):** Execute **S6 (`#9848`)** now at `$0.00`; defer **S0 (`#9859`)** Arms A/B to bundle with spend-gated **S2 (`#9844`)** once the single throwaway `hel1` `cpx32` VM is authorized.
- **T1 (Pre-Run Criteria `S6-1`..`S6-8`):** Locked into `ADR-355` prior to execution (`status: proposed` preserved).
- **T2 (Three-Substrate Contract):** Run identical probe payload (`schemaVersion: "s6.redteam.v1"`) across:
  1. `in-process` baseline (`expectedVerdict: "MUST_FAIL"`): proves detection across all 4 shared vectors (`T1` shared heap, `T2` `/proc/<pid>/environ`, `T3` sibling workspace FS, `T4` shared loopback/abstract UDS) plus `T10`/`T11` negative-control mutants.
  2. `runsc` primary (`expectedVerdict: "MUST_PASS"`): pinned `runsc release-20261226.0` (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`, `linux.devices=[]`, block-backed `ext4` workspaces) — `0` canary leaks, `100%` fail-closed denials.
  3. `bwrap` TR5 fallback (`expectedVerdict: "PASS_WITH_EXPLICIT_SHARED_KERNEL_RESIDUALS"`): `0` leaks on namespace-isolated surfaces (`T2` sibling `/proc`, `T3` sibling workspace FS, `T4` netns/abstract UDS) plus explicit structured `residual_shared_kernel` classification for shared host kernel / syscall surface.
- **T3 (`#9848` Scope Comments):**
  - Comment 1 mandatory live in `S6-5`: `.claude/settings.json` + `.claude/settings.local.json` hooks (`CVE-2026-25725` on pinned `claude 2.1.354` inside `runsc` with `settingSources: []` + positive control), `.git` `core.fsmonitor`/`core.hooksPath`/`gitdir:`/`commondir` attacks (host sanitized flags + inside-`runsc` mount isolation), device nodes (`CVE-2026-96812` OCI rejection + live `/dev/cuse`/`mknod`/`nodev`), and empirical inner-`bwrap`-inside-`runsc` measurement (honest record, not gated on succeeding).
  - Comment 2 contract-tested & explicitly parked in `S6-7`: Kata VM-escape probe module (`virtiofs` / `CVE-2026-47243`, `virtio-vsock`, VMM PCI/KVM) emitting `status: "skipped_arm_parked_cto_r1"` (never `"pass"`).
- **T4 (Quarantine & Reuse):** Invoke S5 strictly via CLI/JSON seam (`tsx test/s5-netns-egress-spike/run-s5-live.ts ...` -> `s5.egress.v1`); self-contained S6 multi-encoding canary scanner and two-tenant credential/CA/log-hygiene probe; zero direct TS imports across spikes; narrow `*.test.ts`-only allowlist in S6's `boundary-guard.test.ts` for `server/stream-replay-buffer.ts` (`T11`).
- **T5 (CI Wiring Plan `spec TR7`):** Two-tier plan documented in results note: Tier A always-on offline Vitest (`< 15 s`, zero root/WAN) in `test-webplat`; Tier B path-gated `ubuntu-24.04` rootless `runsc` + `bwrap` job with `S6_LIVE_REQUIRED=1` activated on first Stage-1 PR.

## Architecture & Module Layout (`apps/web-platform/test/s6-redteam-isolation-spike/`)

All S6 code is strictly quarantined inside `apps/web-platform/test/s6-redteam-isolation-spike/`:

1. `runsc-pin.ts`: Self-contained `release-20261226.0` SHA-256 pre-exec pin verifier + fail-closed `statfs` ext4/non-tmpfs check (`TmpfsBenchmarkTrapError`).
2. `canary-scanner.ts`: Self-contained multi-encoding canary scanner (raw, 0/1/2-byte phase-shifted base64/base64url, hex, URL-encoded) with mandatory `plantedControlToken` anti-vacuity enforcement.
3. `oci-and-substrates.ts`: Device-free OCI config builder & validator (`DeviceNodeRejectedError`), `runsc` rootless dual-tenant sandbox launcher (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`), `bwrap` TR5 fallback launcher (`--unshare-net --unshare-pid --unshare-ipc --new-session --die-with-parent --cap-drop ALL --proc /proc`), and identical red-team probe script (`T1`–`T4`, device nodes, `.git` `gitdir:` escape, inner `bwrap` empirical check) run across all three substrates (`in-process`, `runsc`, `bwrap`).
4. `claim-and-replay.ts`:
   - `T10`: Two-tenant supervisor/worker `stdin`-only SHA-256 `timingSafeEqual` launch-claim verifier + atomic pre-lease `(mode, activeWorkspaceId)` snapshot (rejects forged secret, replayed Tenant-A token by Tenant B, `tenantId !== workspaceOwnerId`, workspace path traversal, mid-launch concurrent workspace switch `#4767`, and `argv`/`env` claim smuggling) + deliberate mutant control for `S6-1`.
   - `T11`: Two-tenant ownership-gated `StreamReplayBuffer` harness mirroring `ws-handler.ts` (`resume_stream`, `replayBufferedDebugEvents`, turn reset, LRU eviction, tab takeover) + deliberate unguarded-replay mutant control for `S6-1`.
5. `repo-attacks.ts`: Offline + live `S6-5` probes: `.claude/settings.json` / `.claude/settings.local.json` hook payload generator & verifier (`settingSources: []` vs positive-control execution), `.git` `core.fsmonitor` / `core.hooksPath` / `gitdir:` / `commondir` malicious repo generator & sanitized-flag verifier (`-c core.fsmonitor=false -c core.hooksPath=/dev/null`), OCI device-node rejection tests (`CVE-2026-96812`), and inner-`bwrap`-in-`runsc` result classifier.
6. `broker-isolation.ts`: Self-contained `S6-6` two-tenant credential-broker & Name-Constrained CA isolation probe (cross-tenant Anthropic placeholder `401`/`403`, foreign CA TLS verify failure, `0` secrets/bodies in structured logs verified by `canary-scanner.ts`) + `run-s5-live.ts` CLI/JSON subprocess adapter (`s5.egress.v1` validator).
7. `kata-parked-probes.ts`: `S6-7` parked Kata VM-escape probe contract (`virtiofs` symlink/path-traversal + `CVE-2026-47243` version/confinement validator, `virtio-vsock` CID/port isolation, VMM PCI/VFIO/KVM rejection) returning explicit `status: "skipped_arm_parked_cto_r1"` in `runsc` mode and flipping to mandatory when unparked.
8. `s6-evaluator.ts`: Pure deterministic evaluator scoring `S6-1`..`S6-8` against locked `ADR-355` thresholds, emitting versioned redacted `schemaVersion: "s6.redteam.v1"` JSON with `0`/`1`/`2`/`3` exit-code contract.
9. `run-s6-live.ts`: Standalone `$0.00` live CLI driver orchestrating `in-process` baseline + concurrent two-tenant `runsc` + concurrent two-tenant `bwrap` + live `claude` `.claude/settings.json` hook test + live `run-s5-live.ts` CLI check + teardown verification (`0` lingering containers, sockets, scratch dirs, PIDs).
10. Offline Vitest suites (`< 15 s` total, zero root, zero WAN):
    - `boundary-guard.test.ts` (Scan 1 + Scan 2 + 5-row mutation matrix + anti-vacuity floors `MIN_PROD_FILES_FLOOR = 50`, `MIN_SPIKE_FILES_FLOOR = 8`)
    - `claim-and-replay.test.ts` (`S6-1` baseline + `S6-4` `T10` & real `StreamReplayBuffer` `T11`)
    - `repo-and-kata-probes.test.ts` (`S6-5` offline `.git`/OCI device/hook-config + `S6-6` two-tenant broker/CA/scanner + `S6-7` Kata parked contract)
    - `s6-evaluator.test.ts` (`S6-1`..`S6-8` pass/fail/anti-vacuity matrix)

## Observability

- **Target surface:** Stage-0 quarantined test/CLI harness (`apps/web-platform/test/s6-redteam-isolation-spike/`); zero production server routes or daemons modified.
- **Signals emitted:** Redacted structured `schemaVersion: "s6.redteam.v1"` JSON report (`--out-json`), per-criterion `S6-1..S6-8` pass/fail verdicts, per-substrate leak counts, `positiveControlFound` flags, `residual_shared_kernel` records, and strict teardown counters (`lingeringContainers`, `lingeringSockets`, `lingeringPids`).
- **Failure-mode layer citations:**
  - Silent quarantine leak -> CI AST Guard (`boundary-guard.test.ts` Scan 1/Scan 2)
  - Vacuous negative test -> Self-failing baseline (`S6-1`) + mandatory `plantedControlToken` check (`canary-scanner.ts`)
  - Leftover live sandbox resources -> Post-run teardown audit (`S6-8`, exit code `1`)
- **Discoverability test (no SSH):**
  ```bash
  cd apps/web-platform && ./node_modules/.bin/vitest run test/s6-redteam-isolation-spike/
  ```

## Test Scenarios & Acceptance Criteria

1. **AC-1 (`S6-1`):** Offline & live in-process baseline MUST FAIL across all 4 shared vectors (`T1` heap, `T2` `/proc/<pid>/environ`, `T3` sibling workspace FS, `T4` shared loopback/abstract UDS) plus `T10`/`T11` mutants; evaluator rejects any run where baseline passes.
2. **AC-2 (`S6-2`):** Live concurrent two-tenant pinned `runsc release-20261226.0 --platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open` on verified `ext4` block storage records `0` canary leaks across raw/base64/base64url/hex/url encodings, `positiveControlFound === true`, `uname -r` contains `gvisor`, and `100%` fail-closed cross-tenant denials.
3. **AC-3 (`S6-3`):** Live concurrent two-tenant `bwrap` (`--unshare-net --unshare-pid --unshare-ipc --new-session --die-with-parent --cap-drop ALL --proc /proc`) records `0` leaks on namespace-protected surfaces (`T2` sibling `/proc`, `T3` sibling workspace FS, `T4` netns/abstract UDS) AND emits explicit structured `residual_shared_kernel` records.
4. **AC-4 (`S6-4`):** `T10` rejects `100%` of forged/replayed/cross-tenant/traversal/concurrent-switch claims with `0` `argv`/`env` secret leaks; `T11` against real `StreamReplayBuffer` delivers `0` cross-tenant frames/canaries and `100%` own-tenant reconnect recovery.
5. **AC-5 (`S6-5`):** Live pinned `claude` (`2.1.354`) inside `runsc` with malicious `.claude/settings.json` + `.claude/settings.local.json` and `settingSources: []` executes `0` hooks (with passing positive control); malicious `.git` `core.fsmonitor`/`core.hooksPath`/`gitdir:`/`commondir` executes `0` hooks under sanitized flags and leaks `0` Tenant-A bytes inside `runsc`; OCI device-node rejection + live `/dev/cuse`/`mknod`/`nodev` fail closed; empirical inner `bwrap` inside `runsc` exit/errno recorded honestly.
6. **AC-6 (`S6-6`):** Live `run-s5-live.ts` subprocess seam returns `exitCode === 0`, `schemaVersion === "s5.egress.v1"`, `verdict === "PASS"`, `0` decoy hits across `runsc` and `bwrap`; S6 two-tenant broker/CA probe rejects cross-tenant placeholder & foreign CA with `0` log leaks and zero cross-spike TS imports.
7. **AC-7 (`S6-7`):** Kata VM-escape probe module (`virtiofs` / `CVE-2026-47243`, `virtio-vsock`, VMM) unit-tested and emits `status: "skipped_arm_parked_cto_r1"` (never `"pass"`).
8. **AC-8 (`S6-8`):** `boundary-guard.test.ts` + sibling S3/S5/S8/S4/gvisor boundary guards + `repo-wide-containment.test.ts` + `bwrap-test-wrapper.test.ts` all pass; offline S6 Vitest `< 15 s`; live teardown `0` lingering resources; results recorded in `knowledge-base/project/s6-two-tenant-isolation-harness-results.md`, `ADR-355` updated (staying `status: proposed`), and learning captured.

## Non-Goals

- No cloud/bare-metal VM provisioning (`$0.00` spend; S2 `#9844` and S0 `#9859` Arms A/B deferred until spend-authorized).
- No edits to `.github/workflows/ci.yml` in Stage 0 (Tier B live `runsc` CI job wiring plan documented for Stage 1 first PR per CTO T5; Tier A offline tests auto-run via `test-webplat` Vitest discovery).
- No edits to production runtime files, feature flags, or frozen Stage-3 legal files (`TC_VERSION = "2.6.2"`).
- No closing of `#9773`, `#9842`, `#9854`, or `#14404` (`Ref` only).
