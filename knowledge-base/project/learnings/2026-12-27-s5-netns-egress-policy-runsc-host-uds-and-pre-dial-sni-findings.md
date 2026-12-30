---
title: "Stage-0 Spike S5 (#9847): Zero-Network runsc/bwrap + Host UDS Two-Tier Egress Proxy, Pre-Dial SNI, and Live Probe Findings"
date: 2026-12-27
category: security-and-sandboxing
issue: 9847
epic: 9842
related_issues:
  - 9773
  - 9842
  - 9854
  - 14404
pr: 14832
adr: ADR-355-tenant-sandboxed-executor-topology.md
tags:
  - gvisor
  - runsc
  - bwrap
  - egress-proxy
  - tls-sni
  - netns
  - stage-0
---

# Stage-0 Spike S5 (`#9847`): Zero-Network `runsc`/`bwrap` + Host UDS Two-Tier Egress Proxy Findings

## Context

Stage-0 Spike S5 (`#9847`, Epic `#9842`, `ADR-355` Threat `T4`) designed, built, and verified the per-sandbox network boundary and automated adversarial egress probe suite across both the CTO R1 primary substrate (`gVisor runsc release-20261226.0 --platform=systrap --directfs=true`) and the shared-kernel `bwrap 0.13.1` fallback rung (`TR5`) at **`$0.00`** live cash spend without `sudo`.

## Key Technical Findings

1. **`runsc --network=none --host-uds=open` isolates host abstract Unix domain sockets (`\0...`) while allowing a single bind-mounted host UDS (`0700` dir / `0600` socket):**
   - Verified live (`runId: ebdf2cb969`): host positive controls confirmed `\0soleur-s5-ebdf2cb969` echoed the per-run nonce from the host netns and `127.0.0.1:40069/internal/metrics` returned `200` with loopback `Host:` and `403` with foreign `Host:`/`X-Forwarded-For`.
   - From inside both `runsc` (`4.19.0-gvisor`) and `bwrap --unshare-net` (`7.3.11-1-omarchy`), `\0soleur-s5-ebdf2cb969` returned `ECONNREFUSED` (`0` decoy hits), `127.0.0.1:40069` returned `ECONNREFUSED` (`0` decoy hits), all direct TCP/UDP/IPv6 dials to `169.254.169.254`, `10.0.1.0/24`, RFC1918/CGNAT, `[::1]`, `[fe80::1]`, and `[fd00::1]` failed fast (`<= 50 ms`, `0` timeouts), and `AF_INET SOCK_RAW` returned `EPERM`.
2. **gVisor `netstack` disqualifies in-pod netfilter/NAT sidecars (`OpenSandbox` `dns+nft`, `coder/boundary`):**
   - Verified live inside `4.19.0-gvisor`: `nft list tables` fails with `src/mnl.c:68: Unable to initialize Netlink socket: Protocol not supported` and `iptables -t nat -L` fails with `iptables: Failed to initialize nft: Protocol not supported`.
   - `Cilium toFQDNs` remains compatible only as a conditional Arm B (k3s) complement outside `netstack`, with the mandatory `socketLB.hostNamespaceOnly=true` caveat so host-cgroup `connect()` hooks do not bypass gVisor's userspace `netstack`.
3. **Existing `cron-egress-nftables.sh` scope gap for host-process proxies:**
   - `apps/web-platform/infra/cron-egress-nftables.sh` attaches only to `DOCKER-USER` (`FORWARD`) on `docker0`/`soleur-egress0` in IPv4-only `table ip filter`. It neither covers host `OUTPUT` traffic from a host-resident proxy process nor enforces the 13 IPv6 CIDRs in `egress-deny-cidrs.txt`.
   - Stage-1 production hardening must route the host proxy's outbound leg via `soleur-egress-gw` or add a dedicated `inet` host `OUTPUT` rule scoped to the proxy UID/cgroup, while Stage A of the S5 proxy enforces all 29 IPv4 + IPv6 CIDRs (plus `::/96`, `::ffff:0:0/96`, `::ffff:0:0:0/96`, and `64:ff9b::/96` NAT64) post-DNS on a single pinned lookup.
4. **Pre-dial TLS ClientHello inspection & two-tier L7 MITM boundary:**
   - Inspecting ClientHello bytes *before* dialing Stage B closes `egress-forwarder.mjs`'s fail-open missing-SNI and non-`0x16` pass-through gaps and rejects IP-literal SNI, ECH (`0xfe0d`), and legacy ESNI (`0xffce`) with `0` upstream TCP connections (verified via raw `tls.Server.on("connection")` counters).
   - Tier-1 Name-Constrained MITM (`permittedSubtrees` = allowlist, `excludedSubtrees` = `0.0.0.0/0` & `::/0`) enforces `CONNECT === SNI === Host`, blocks bare-CR/LF/NUL smuggling, hop-by-hop headers, path matrix parameters (`;`/`%3b`), query `;`/`%5fmethod` and `X-HTTP-Method*` overrides, and L7 exfiltration (`/gists`, `/graphql`, cross-repo writes), while honestly recording Tier-2 inner-`Host:` fronting and Tier-1 own-data exfiltration as accepted `ADR-355` Threat `T4` residuals.
5. **Quarantined cross-spike seam (`S6`/`S7`):**
   - While S5 stays quarantined under `apps/web-platform/test/s5-netns-egress-spike/`, `boundary-guard.test.ts` Scan 1 intentionally blocks direct TypeScript imports from outside the spike directory. S6 (`#9848`) and S7 (`#9849`) consume `run-s5-live.ts` + redacted `schemaVersion: "s5.egress.v1"` JSON (`0`/`1`/`2`/`3` exit contract) until Stage-1 graduation.

## Session Errors

1. **Partial gVisor tarball extraction (`gvisor_sentry` missing):** Extracting only `./runsc` from `gvisor-x86_64.tar.zstd` caused `runsc run` to fail with `stat .../gvisor-bin/gvisor_sentry: no such file or directory`.
   - **Prevention:** Always extract the full gVisor release tarball (`tar --zstd -xf`) so companion binaries in `gvisor-bin/` sit alongside `runsc` before invoking `runsc run`.
2. **`runsc list -q` invalid flag in `release-20261226.0`:** Using `-q` failed; gVisor `release-20261226.0` requires the long flag `runsc list --quiet`.
   - **Prevention:** Prefer long flags (`--quiet`) for `runsc` subcommands and verify flag support against the pinned release binary during initial harness smoke tests.
3. **`importClosure` signature mismatch & `resolveModuleFile` `undefined` return in `boundary-guard.test.ts`:** Passing `{ read }` instead of the 3-argument `importClosure(roots, reader, { types: true })` and checking `resolved !== null` instead of `resolved == null` failed under strict TypeScript and fail-closed edge checks.
   - **Prevention:** Read helper signatures directly from `test/approval/source-scan.ts` before authoring a new boundary guard and always treat both `null` and `undefined` as unresolved (fail-closed).
4. **Sibling `gvisor-canary-spike/boundary-guard.test.ts` Scan 1 false-positive on S5's own `boundary-guard.test.ts`:** Referencing the literal string `"../gvisor-canary-spike/runsc-pin"` in the same file as `EVASIVE_LOADER_RE` tripped the sibling spike's Scan 1 guard.
   - **Prevention:** Use synthetic sibling spike names (e.g., `"../other-spike/runsc-pin"`) in overlay mutation fixtures, and always run sibling spike `boundary-guard.test.ts` files alongside new spike guards.
5. **`direct_raw_socket_eperm` slow wall-clock (`1,178 ms`) & unescaped `/\s+/` in JS template literal:** Spawning `python3` twice inflated probe duration past the `< 500 ms` fail-fast gate, and an unescaped `/\s+/` inside a template string compiled to `/s+/`.
   - **Prevention:** Measure syscall duration inside the single probe process (not interpreter startup) and avoid backslash regex escapes inside nested JS template literals (prefer `.split(" ").filter(Boolean)` or `String.raw`).
6. **Concurrent `tsc --noEmit` processes contended on CPU/IO (~7 min wall time):** Launching two overlapping background `tsc` runs slowed typecheck severely.
   - **Prevention:** Run at most one `tsc --noEmit` invocation at a time per worktree, chained sequentially with Vitest rather than overlapping background runs.
7. **Path matrix-parameter bypass (`POST /repos/.../issues;foo=1;%5fmethod=DELETE`):** Query-string `;` checking did not inspect `;` embedded in the URL path segment before `?`.
   - **Prevention:** Reject `;` and `%3b` inside `validateOriginFormTarget`'s pathname validation in addition to splitting query parameters on `[&;]`, and test both path matrix and query-string forms in `egress-policy-proxy.test.ts`.
8. **`curl` 8.x `CONNECT` proxy refusal exits `7` (not `56`):** Tightening `curl` redirect refusal checks to `e.status === 56` + `"Received HTTP code ... from proxy"` failed on `curl` 8.x, which exits `7` with `"CONNECT tunnel failed, response 403"`.
   - **Prevention:** Support both `curl` 7.x (`status === 56`, `Received HTTP code 400/403/405 from proxy`) and `curl` 8.x (`status === 7`, `CONNECT tunnel failed, response 400/403/405`) while still requiring both the exit code and the exact proxy 4xx stderr pattern.
9. **Tier-1 `502 Bad Gateway` truncated by `tlsUpstream.once("close", hadError)` and `.once("error")` teardown exposure (caught by fix-round `typescript-reviewer`):** Calling `tlsClient.destroy()` in `tlsUpstream.once("close")` when `hadError` was true aborted the `502` response queued by `sendHttpError` before flush, and `.once("error")` left upstream sockets without a persistent error handler on secondary teardown errors; adding the regression test also hit three quick local typos (`upstreamCa`/`mintRootCa`/`tier1MitmHosts`/sync `cleanups.push`).
   - **Prevention:** Use persistent `.on("error", ...)` with an idempotency flag on all proxy upstream sockets, guard `hadError` teardown with `if (!errorSent) tlsClient.destroy()`, and include a live non-TLS-upstream handshake-failure `502` test in the unit suite.
