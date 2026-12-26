---
feature: feat-d7-9773-per-tenant-executor-wbs
work_package: D7-01
issues: [9773, 9842]
related_epic: 14404
date: 2026-12-26
spend_usd: 0.00
network_mode: none
schema_version: opencode.exact-image-probe.v1
---

# D7-01 Exact-Image OpenCode v2.5.1 Runtime Probe Report

> Rendered directly from `node apps/web-platform/scripts/opencode-exact-image-probe.mjs --image ghcr.io/jikig-ai/soleur-web-platform:v0.478.7 --markdown` (`$0.00` incremental spend, `--network=none`, stripped child environment, zero live OpenRouter/Anthropic/Mistral traffic, zero self-injected Guard 2 signatures).

## Rendered Empirical Summary (`opencode.exact-image-probe.v1`)

- **Schema:** `opencode.exact-image-probe.v1`
- **HEAD SHA:** `814c83350f5caaaff520620fda2ddce99846a508`
- **Image Ref:** `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`
- **Image Digest:** `sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16`
- **Host Kernel:** `Linux 7.3.10-5-omarchy`
- **bwrap Version:** `bubblewrap 0.12.0`
- **OpenCode Version:** `opencode v2.5.1`
- **AppArmor Posture:** `unavailable_local_host` (local dev kernel lacks loaded `soleur-bwrap` profile; production Hetzner `ubuntu-26.04` AppArmor verification remains gated to `D7-03` `S1a` canary)
- **Yama ptrace_scope:** `1`
- **Seccomp Profile:** `apps/web-platform/infra/seccomp-bwrap.json`
- **Verdict:** `schemaValid: true`, `allGapsAccounted: true`, `unexpectedFails: 0`, `isolationQualified: false`, `exitCode: 0`
- **Expected Gaps Recorded:** `["G1", "G3", "G7"]`

| Gap | Mode | Status | Reason | Positive Control | Observed Detail |
|---|---|---|---|---|---|
| `G1` | `expected_gap` | `expected_gap` | `documented_expected_gap` | `true` | opencode v2.5.1 aborted under --tmpfs /proc (rc=134, stderr============================================================= Bun v1.4.4 (38afee6c8) Linux x64 Linux Kernel v7.3.10 \| glibc v2.41 CPU: sse42 ); unfiltered control passed (opencode v2.5.1) |
| `G2` | `refusal` | `pass` | `ok` | `true` | Tenant B workspace file unreachable inside Tenant A single-level bwrap mountns (rc=1; unfiltered control read sentinel) |
| `G3` | `expected_gap` | `expected_gap` | `documented_expected_gap` | `true` | UID 1001 connected to UID 1002:1001 0660 UDS; honest expected_gap: container wiring undeployed & SO_PEERCRED absent in opencode-broker-sidecar.ts (same-UID 1001 cannot separate tenants) |
| `G4` | `refusal` | `pass` | `ok` | `true` | in-container 127.0.0.1 unreachable inside --unshare-net (ECONNREFUSED); unfiltered loopback positive control returned LOOPBACK_OK |
| `G5` | `affirmative` | `pass` | `ok` | `true` | opencode v2.5.1 run --help verified (--standalone present=true); packed broker plugin present; live config schema validation remains scoped to D7-11 |
| `G6` | `refusal` | `pass` | `ok` | `true` | shim (/usr/local/bin/bwrap) denied nested unshare(CLONE_NEWUSER) with EPERM (stderr=unshare: unshare failed: Operation not permitted); raw (/usr/bin/bwrap) without shim seccomp nested unshare exit=0 |
| `G7` | `expected_gap` | `expected_gap` | `documented_expected_gap` | `true` | roots.dataDir writable to Bash inside single-level bwrap (empirical) & seccomp-bwrap.json SCMP_ACT_ALLOW verified to include [ptrace, process_vm_readv, process_vm_writev] (host yama.ptrace_scope=1); confirms D7 per-tenant executor mandate |

## Image Equivalence Audit (`web-v0.478.7..HEAD`)

Before accepting `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` as the exact runtime equivalent of `HEAD`, we verified `git diff web-v0.478.7..HEAD` across all container-runtime, sandbox, and OpenCode surfaces:

- **`apps/web-platform/Dockerfile`:** Only `+7` lines added in the `builder` stage for `#14616` browser Sentry source-map build args. Zero changes to the `cli-tools` stage, `runner` stage, `bwrap`, `bwrap-shim`, `soleur-broker` (`UID 1002`), `/usr/local/bin/opencode` (`v2.5.1`), or `/usr/local/share/soleur/opencode-broker-plugin.{mjs,sha256}`.
- **Runtime & sandbox files unchanged since `v0.478.7`:**
  - `apps/web-platform/server/opencode-launcher.ts` (`buildOpencodeBwrapArgs`, `createOpencodeRuntimeLauncher`)
  - `apps/web-platform/server/opencode-broker-sidecar.ts`
  - `apps/web-platform/infra/seccomp-bwrap.json`
  - `apps/web-platform/infra/bwrap-shim/`
- **Fail-closed image-completeness preflight verified inside the container:** `/usr/local/bin/opencode` executable, `/usr/local/bin/bwrap` shim executable, `/usr/bin/bwrap` executable, `soleur-broker` UID `1002` present, `/etc/claude-code/managed-settings.json` present, and `/usr/local/share/soleur/opencode-broker-plugin.{mjs,sha256}` present.

## Critical Empirical Findings & Wave-1 Architectural Implications

1. **`G1` Critical Finding — Bun v1.4.4 Single-File Executable Aborts Under `--tmpfs /proc`:**
   - `/usr/local/bin/opencode` (`v2.5.1`) is a **Bun v1.4.4 (`38afee6c8`) compiled single-file binary**.
   - When invoked inside single-level `bwrap` with `--tmpfs /proc` (the exact mount shape currently emitted by `buildOpencodeBwrapArgs()` in `apps/web-platform/server/opencode-launcher.ts`), Bun immediately prints its crash header and aborts (`rc=134` `SIGABRT`) because Bun compiled executables resolve `/proc/self/exe` at startup.
   - The unfiltered control inside the exact same container succeeded cleanly (`opencode v2.5.1`).
   - **Implication for `D7-03` (`S1a` gVisor `runsc` Canary) & `D7-11`:** Single-level `bwrap` with `--tmpfs /proc` is non-viable for OpenCode `v2.5.1` without exposing a real procfs mount (which reopens host/container `/proc` visibility and conflicts with Docker's masked `/proc` posture tracked in `#9860` / `#10065`). By contrast, a per-tenant **gVisor (`runsc`)** container provides an isolated, per-container virtual `/proc` filesystem (including `/proc/self/exe`) without sharing host `/proc` or sibling-tenant PIDs. `D7-03` MUST explicitly run `/usr/local/bin/opencode --version` and `opencode run --help` inside `runsc` as a first-class gate.
2. **`G3` Confirmed Gap — Undeployed Broker Wiring & Missing `SO_PEERCRED`:**
   - `UID 1001` (`nextjs`) can connect to a `2710`/`0660` UDS owned by `1002:1001` (`soleur-broker`), proving the OS-level group-gated socket mechanics work.
   - However, `soleur-opencode-broker` has zero container-deployment wiring in `apps/web-platform/infra/`, and `opencode-broker-sidecar.ts` does not inspect `SO_PEERCRED`. Even if deployed inside a shared container, all tenants share `UID 1001`, so `SO_PEERCRED` alone cannot separate tenants unless each tenant runs in an isolated executor container with its own per-tenant broker socket bind (`D7-11`).
3. **`G5` Verified CLI Surface:**
   - `/usr/local/bin/opencode run --help` exits `0` and confirms `--standalone` is supported in `v2.5.1`, and `/usr/local/share/soleur/opencode-broker-plugin.mjs` is baked into the image.
   - Full live config-schema validation of `opencode.model-config.v1` against real OpenCode `v2.5.1` provider initialization remains scoped to `D7-11` (`W27` stays blocked until `#9773` + post-`2027-01-10` `#14416` + explicit operator test-spend authorization clear).
4. **`G6` & `G7` Confirm the `D7` Per-Tenant Executor Mandate:**
   - `G6` proves `/usr/local/bin/bwrap` (shim seccomp BPF) blocks nested `unshare(CLONE_NEWUSER)` with `EPERM` (`Operation not permitted`), while raw `/usr/bin/bwrap` allows nested `unshare` (`exit=0`).
   - `G7` combines an empirical write probe (`roots.dataDir` writable to Bash inside single-level `bwrap`) with programmatic inspection of `apps/web-platform/infra/seccomp-bwrap.json` (`findAllowedSeccompSyscalls` verified `SCMP_ACT_ALLOW` includes `ptrace`, `process_vm_readv`, and `process_vm_writev`; host `kernel.yama.ptrace_scope=1`).
   - Together, `G1`, `G3`, and `G7` yield `isolationQualified: false`, empirically confirming that shared-container `bwrap` CANNOT host multi-tenant repo-local Bash for OpenCode or Claude Code.

## WBS Path Reconciliation Note

`d7-9773-per-tenant-executor-wbs-v1.0.md` (`D7-01`) originally sketched the probe path as `test/infra/opencode-sandbox-gauntlet-exact-image.mts`. During Wave-0 implementation, this was split cleanly into two files to comply with repository guardrails (`test/repo-wide-containment.test.ts`, `test/c4-render-argv-fixture.test.ts` `EXPECTED_SITES`, and direct Node ESM CLI invocation without an external TypeScript runner):

- **Executable CLI probe & pure exports:** `apps/web-platform/scripts/opencode-exact-image-probe.mjs` (registered as `operator-tool` with `{ literal: 1 }` in `apps/web-platform/test/c4-render-argv-fixture.test.ts` › `EXPECTED_SITES`)
- **App-local Vitest unit suite (Guard 2 anti-vacuity):** `apps/web-platform/test/opencode-exact-image-probe.test.ts`
