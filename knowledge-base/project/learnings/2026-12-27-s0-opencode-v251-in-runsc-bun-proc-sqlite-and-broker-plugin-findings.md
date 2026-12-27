---
title: "S0-OC Exact-Image OpenCode v2.5.1 in gVisor runsc — Bun /proc/self/exe, Block-Backed SQLite, Broker Plugin & Mapped Read-Only OCI Bindings"
date: 2026-12-27
category: performance-and-isolation
module: apps/web-platform/test/gvisor-canary-spike
epic: 9842
issue: 9773
adr: ADR-355-tenant-sandboxed-executor-topology.md
tags:
  - gvisor
  - runsc
  - opencode
  - bun
  - sqlite
  - stage-0-gate
---

# Learning: S0-OC Exact-Image OpenCode `v2.5.1` in gVisor `runsc` — Bun `/proc/self/exe`, Block-Backed SQLite, Broker Plugin, & OCI Mapped Bindings

## Problem

D7-01 (`#9773`) discovered that the exact production `/usr/local/bin/opencode` `v2.5.1` binary (a Bun `v1.4.4` single-file ELF inside `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`) immediately aborts with `SIGABRT` (`rc=134`) under single-level `bwrap --tmpfs /proc` because Bun compiled executables resolve `/proc/self/exe` at startup. Following dual Stage-0 failures in S1a (gVisor `8/10`) and S1b (Kata `virtiofs` `8/11`), CTO Ruling R1/R2 (`2026-12-27`) selected gVisor `runsc --platform=systrap --directfs=true` via an explicit `ADR-355` threshold amendment, **contingent on verifying exact-image OpenCode `v2.5.1` inside pinned `runsc` `release-20261226.0` at `$0.00` before `S3`/`S5`**.

Four engineering traps surfaced while building and running the `S0-OC` gate:

1. **Read-only `/usr` OCI submount trap:** Mounting a single extracted binary onto `/usr/local/bin/opencode` inside a read-only `/usr` host bind fails (`EROFS`/`ENOENT`) when `/usr/local/bin/opencode` does not exist on the host.
2. **Native `opencode.json` schema vs. Soleur's internal `opencode.model-config.v1` and two-request turn protocol:** OpenCode `v2.5.1` reads `$XDG_CONFIG_HOME/opencode/opencode.json` (`"$schema": "https://opencode.ai/config.json"`, `"npm": "@ai-sdk/openai-compatible"`), issues a title-generation `POST /v1/chat/completions` (`tools=[]`) alongside the live agent turn (`tools` containing `shell`, not `Bash`), and writes a real SQLite database at `$XDG_DATA_HOME/opencode/opencode.db`.
3. **Packed broker plugin options contract:** `/usr/local/share/soleur/opencode-broker-plugin.mjs` expects `{ pinnedProviderId, pinnedModelId, pinnedBaseUrl, forwardToBroker }` with event key `transport: "http"`, throwing typed `pluginError` codes on violation.
4. **Concurrent CPU-heavy lint/typecheck runs skew sandbox latency measurements:** Running `run-opencode-gate.ts` concurrently with `eslint-config.test.ts` + `tsc --noEmit` inflated bare `opencode --version` from `208.0 ms` to `524.0 ms` and `runsc` cold start from `782.2 ms` to `2,846.2 ms`.

## Solution

1. **Targeted `docker create <imageIdSha256>` + `docker cp` + read-only `/usr/local` directory bind:** Extract only the four pinned artifacts (`/usr/local/bin/opencode`, `/usr/local/share/soleur/opencode-broker-plugin.{mjs,sha256}`, `/etc/claude-code/managed-settings.json`) using the verified immutable image ID SHA-256, verify binary/plugin SHA-256 pre-exec, and bind `<extractDir>/usr-local -> /usr/local` (`rbind,ro,nodev,nosuid`) over the already-existing host `/usr/local` directory via validated `extraReadOnlyMappedBinds` (avoiding a 10.8 GB rootfs export while preserving exact production paths).
2. **Block-backed `XDG_DATA_HOME` for SQLite `opencode.db`:** Bind `XDG_DATA_HOME` onto verified `ext4` block storage (`assertBlockBackedFilesystem`) rather than `tmpfs` so SQLite WAL/locking is genuinely exercised under `runsc --directfs=true`.
3. **Run latency gates strictly uncontended on an idle host:** Re-running `run-opencode-gate.ts` after background lint/typecheck finished yielded clean `7/7 PASS` (`LIVE_GATE_RC=0`):
   - `OC-2`: `4.19.0-gvisor`, `opencode v2.5.1`, `0` `SIGABRT`, `0` `ENOSYS`, cold `p95 = 782.2 ms` (`bare = 208.0 ms`).
   - `OC-3`: `3/3` streaming turns, `417,792`-byte SQLite `opencode.db` on `ext4`, `0` SQLite/`ENOSYS` errors.
   - `OC-4`: `3/3` real `shell` tool round-trips (`p95 = 489.0 ms`, `+215.0 ms` vs. bare `274.0 ms`).
   - `OC-5`: `8/8` `createOpencodeBrokerPlugin` hook checks inside `runsc --network=none`.
   - `OC-6`: Peak host RAM `460.2 MiB` (`+64.6 MiB` inc., steady `309.4 MiB`, within `10%` of the `512 MiB` ceiling — flag for `S2` `#9844` `cpx32` `ADR-161` `MemoryMax` sizing), `2/2` concurrent sandboxes `0` crashes/`0` leaks, `/dev/cuse` + `mknod` blocked.

## Prevention / Downstream Carry-Forward

- **`D7-11`:** Bridge Soleur's internal `opencode.model-config.v1` descriptor to OpenCode `v2.5.1`'s native `opencode.json` schema (`@ai-sdk/openai-compatible`), handle the title-generation `tools=[]` request cleanly in broker policy, and note OpenCode's tool name is `shell` (not `Bash`).
- **`S2` (`#9844`):** Explicitly size `ADR-161` `MemoryMax` for concurrent OpenCode sessions on 4-vCPU / 8-GiB Hetzner `cpx32`, given OpenCode's `460.2 MiB` peak vs. `claude` CLI's `199.8 MiB` S1a peak.
- **Benchmark hygiene:** Never overlap latency gates with concurrent repo-wide `eslint` or `tsc` runs on the same host.
