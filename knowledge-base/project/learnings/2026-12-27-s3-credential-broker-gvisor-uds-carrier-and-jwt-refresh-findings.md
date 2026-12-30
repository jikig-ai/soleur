---
title: "S3 credential broker on gVisor: ro --host-uds=open carrier, Claude CLI --bare OAuth trap, and async UDS bridge event-loop hygiene"
date: 2026-12-27
category: integration-issues
module: apps/web-platform test/s3-credential-broker-spike
issue: 9845
tags: [gvisor, runsc, credential-broker, uds, oauth, jwt-refresh, sandbox, epic-9842]
---

# Learning: S3 credential broker on gVisor (`#9845`)

## Problem

Stage-0 Spike S3 (`#9845`, Epic `#9842`, `ADR-355`) measured three remaining Stage-1 security requirements on pinned rootless gVisor `runsc` `release-20261226.0` (`--platform=systrap --directfs=true`): hop-side Anthropic credential swapping (`api_key` + `oauth_token`), offline `600 s` tenant JWT refresh (`TTL/4`), and `ADR-325` Decision 1 gVisor carrier + Criteria 1, 5, and 6. Four concrete traps surfaced during live `runsc` execution and pre-run code review:

1. **Read-only bind-mounted UDS directory under `--network=none --host-uds=open`:** Before measurement it was unverified whether gVisor `release-20261226.0` allows `connect(2)` to host Unix domain sockets (`0600`) inside a `ro,nodev,nosuid,noexec` bind-mounted `/run/soleur-broker` directory without requiring `rw` mount permissions.
2. **Claude Code CLI `2.1.358` disables `CLAUDE_CODE_OAUTH_TOKEN` under `--bare`:** Running `claude -p --bare` works cleanly for `ANTHROPIC_API_KEY`, but exits `1` before calling `/v1/messages` when authenticated via `CLAUDE_CODE_OAUTH_TOKEN`.
3. **Synchronous `execFileSync` deadlocks a co-located Node TCP-to-UDS bridge:** When a sandbox helper opens an in-process `net.createServer` TCP-to-UDS bridge and invokes `curl`/`git`/`node` via `execFileSync`, the synchronous call blocks the Node event loop so the bridge can never accept connections (`ETIMEDOUT`).
4. **In-sandbox Node v26 bridge vs native `socat` & `tenant.ts` `TTL/4` semantics:** Running a second Node v26 runtime inside the `runsc` `systrap` sentry as a socket forwarder significantly inflated streaming `p95` tail latency, whereas native `/usr/bin/socat` (`nodelay`) with host-clock `stdout` measurement brought `p50` to `4–5 ms` (`3–4 ms` on hardened v3 runs) and Run 1 `incP95` to `+3 ms` (still leaving `54–71 ms` initial / `43–59 ms` v3 `p95` tail and `+43 ms` Run 2 / `+20/+15 ms` v3 `incP95` variance from `systrap` CLI GC, gated on S2 `cpx32` conformance). Separately, `apps/web-platform/lib/supabase/tenant.ts:980` remints at `age >= TTL/4` (**`150 s` elapsed / `450 s` remaining** for `600 s` TTL), not `150 s` remaining.

## Solution

- Verified empirically on `runsc` `release-20261226.0` that `--network=none --host-uds=open` (never `create` or `all`) permits `connect(2)` to `0600` host sockets (`model.sock`, `egress.sock`) inside a **`ro,nodev,nosuid,noexec`** bind-mounted `/run/soleur-broker` directory, preventing the sandbox from unlinking or planting files in the shared mount while enforcing L3 `--network=none` isolation structurally.
- Documented the `--bare` vs `CLAUDE_CODE_OAUTH_TOKEN` CLI incompatibility in `knowledge-base/project/s3-credential-broker-spike-results.md` and `ADR-355` as a mandatory Stage-1 `executor-query.ts` invariant (never pass `--bare` on `oauth_token` sessions; enforce `settingSources: []` and `CLAUDE_CONFIG_DIR` instead).
- Replaced `execFileSync` with async `spawn` (`execFileAsync`) in the sandbox egress helper and used native `/usr/bin/socat` (`nodelay`) for live streaming turns, achieving `7/8` pre-run passes and Conditional GO via CTO Ruling T5 (`2026-12-27`, gated on S2 `#9844` `cpx32` streaming-tail re-measurement).
- Pinned `OfflineTenantJwtBroker` to exact `tenant.ts:980` `age >= (ttlSec * 1000) / 4` (`150 s` elapsed) and `0.78–1.19 ms` `denied_jti` fail-closed termination (always verifying `isJtiDenied` before caching or pushing `jwt_refresh`).

## Key Insight

Under gVisor `--network=none --host-uds=open`, a read-only `/run/soleur-broker` directory carrying two per-session `0600` Unix domain sockets (`model.sock` and `egress.sock`) plus the public RFC 5280 Name-Constrained session CA cert keeps every real host-only credential (Anthropic `api_key`/`oauth_token`, GitHub token, CA private key, internal router-to-injector credential — distinct from the sandbox-facing per-session proxy token) structurally outside the sandbox's filesystem, `/proc`, and network namespaces with zero root `nftables` required for L3 isolation — while Stage-1 `executor-query.ts` must verify both `api_key` and `oauth_token` CLI flag compatibility (specifically avoiding `--bare` on OAuth sessions) and re-measure streaming tail latency on target `cpx32` hardware in S2 (`#9844`).
