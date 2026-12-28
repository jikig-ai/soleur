---
title: "chore(s5-netns-egress): per-sandbox network policy and adversarial egress probes on gVisor runsc and bwrap"
type: chore
date: 2026-12-27
slug: chore-s5-netns-egress-probes
branch: feat-one-shot-9847-s5-netns-egress-probes
issue: 9847
closes:
  - 9847
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# chore(s5-netns-egress): Stage-0 Spike S5 — Per-Sandbox Network Policy & Adversarial Egress Probes (`#9847`)

> **Stage-0 Spike Scope (`Ref #9773`, `Ref #9842`, `Ref #9854`, `Ref #14404`):** Closes `#9847` only. Keeps `#9773`, `#9842`, `#9854`, and `#14404` **OPEN**. Keeps `ADR-355` at `status: proposed`, keeps `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, and `FLAG_CREDENTIAL_BROKER=0`, makes **zero** edits to production code, `apps/web-platform/infra/**`, `apps/web-platform/test/s3-credential-broker-spike/`, `apps/web-platform/test/gvisor-canary-spike/`, frozen Stage-3 legal files (`TC_VERSION = "2.6.2"`), or `opencode-stage3-wbs-v2.5.md`, and executes all live probes locally at **`$0.00`** cash spend without `sudo`.

## Enhancement Summary

**Deepened on:** 2026-12-27
**Sections enhanced:** Premise Validation, CTO Rulings (T1–T4), Proxy State Machine & SNI/Host Hardening, Dual-Substrate (`runsc` + `bwrap`) Anti-Vacuity Controls, Stage A/B Mock Isolation, 5-Option Architecture Evaluation, Guard Contracts (3 Guards), Encryption Posture, Observability, and S6/S7 Integration Schema.
**Research & review agents used:** `soleur:engineering:cto` (Rule interface — T1–T4), `soleur:product:spec-flow-analyzer`, `research` (Learnings Researcher), live web verification (`runsc --host-uds=open`, `coder/boundary`, NVIDIA `OpenShell`, `Cilium toFQDNs`, `OpenSandbox` gVisor `netstack` incompatibility), and direct worktree verification.

### Key Improvements

1. **Closed three fail-open gaps inherited from `egress-forwarder.mjs`:** Unlike `apps/web-platform/infra/egress-forwarder.mjs` (which dials upstream before `inspectFirstFlight`, passes non-`0x16` bytes, and returns `"pass"` on missing SNI for legacy compatibility), S5's per-sandbox UDS Egress Policy Proxy holds the ClientHello **before** dialing upstream and fails closed on missing SNI (`sni_missing`), non-TLS first bytes (`sni_non_tls`), malformed/IP-literal SNI, and `CONNECT !== SNI` (`sni_mismatch`).
2. **Enforced strict Stage-A vs. Stage-B separation for `$0.00` offline mock upstreams:** Verified `apps/web-platform/infra/egress-deny-cidrs.txt` contains **29 CIDRs** (`16` IPv4 + `13` IPv6) including all three RFC 5737 TEST-NET blocks (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`). Synthetic DNS for allowed hosts returns non-denied public IPv4s (`140.82.121.6`, `140.82.121.4`, `160.79.104.10`) so unmodified Stage-A deny-CIDR verification runs identically in test and prod, and DNS-rebinding attacks to `127.0.0.1`/`169.254.169.254`/`::ffff:127.0.0.1` are blocked even when `mockUpstreamRoutes` maps the same hostname.
3. **Eliminated vacuous negative probes across both substrates:** Added mandatory host-netns positive decoy controls (proving host `127.0.0.1:<port>/internal/metrics` and host abstract UDS `\0soleur-s5-<runId>` are live and reachable before launching any sandbox), dual-side proxy decision-log corroboration, exact `errno` discrimination (`ENETUNREACH`/`ECONNREFUSED` vs. `ETIMEDOUT`), raw-socket wire probes (preventing `curl` from normalizing `0x7f000001`/`2130706433` client-side), and a positive split-record TLS ClientHello control.
4. **Hardened dual-substrate bridge & `bwrap` loopback parity:** Handled `bwrap --unshare-net` loopback initialization (`bwrap 0.13.1` brings `lo` UP natively; older Debian `0.8.0` leaves `lo` DOWN and uses `unshare -Urn` + `ip link set lo up` + `exec bwrap --cap-drop ALL`), capped host UDS paths `< 100` bytes (`SUN_LEN = 108`), redirected in-sandbox bridge stdio to `/dev/null` to prevent hung pipes, and guarded against ephemeral bridge port collision with `hostMetricsPort`.
5. **Protected sibling CI guards:** Verified `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` Scan 1 forbids any external test from importing `test/gvisor-canary-spike/`, and `apps/web-platform/test/repo-wide-containment.test.ts` forbids 3+ `..` hops anywhere (including JSDoc comments) inside depth-2 `test/<dir>/*.test.ts`. S5 is 100% self-contained under `apps/web-platform/test/s5-netns-egress-spike/` with its own AST quarantine guard and zero 3-hop paths.

### New Considerations Discovered

- `apps/web-platform/infra/cron-egress-nftables.sh` operates strictly in `table ip filter` (IPv4-only, skipping `:` lines in `egress-deny-cidrs.txt`); therefore the host UDS Egress Policy Proxy MUST enforce **both IPv4 and IPv6** CIDRs (including `::ffff:0:0/96` IPv4-mapped unwrap, `64:ff9b::/96`, `fc00::/7`, `fe80::/10`, `::1/128`) post-DNS before dialing.
- Touching `apps/web-platform/infra/**` triggers `.github/workflows/apply-web-platform-infra.yml`; keeping S5 read-only against `apps/web-platform/infra/egress-deny-cidrs.txt` and writing all new code under `apps/web-platform/test/s5-netns-egress-spike/` avoids triggering live infra workflows.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs`; `app_dirs=apps/web-platform`; note: S5 modifies only quarantined `apps/web-platform/test/s5-netns-egress-spike/` and `knowledge-base/`, zero React/Next.js routes or components)

## Overview

Stage-0 Spike S5 (`#9847`, Epic `#9842`, `ADR-355` Threat `T4`) defines, implements, and empirically verifies the per-sandbox network isolation and egress policy architecture for Soleur's tenant sandboxed executor across **both** the primary CTO R1 runtime (`gVisor runsc release-20261226.0 --platform=systrap --directfs=true`) and the shared-kernel `bwrap` fallback rung (`TR5`), at **`$0.00`** live cash spend without `sudo`.

Per binding CTO Rulings **T1–T4** (`2026-12-27`), S5 adopts a **zero-network sandbox + single bind-mounted per-session host UDS Egress Policy Proxy** (`runsc --network=none --host-uds=open`; `bwrap --unshare-net` + single UDS bind) backed by host-level `cron-egress-nftables.sh` / `egress-deny-cidrs.txt` L3/L4 belt-and-braces, enforces a **two-tier TLS/L7 inspection contract** (Tier-1 TLS-terminating Name-Constrained MITM for credentialed/high-value allowlisted hosts; Tier-2 strict `CONNECT === ClientHello SNI` transparent tunneling for opt-in web egress with honest residual disclosure), evaluates all five candidate egress architectures from `#9847` (including gVisor `netstack` compatibility), and delivers:

1. A quarantined, reusable TypeScript adversarial egress probe suite, two-tier UDS egress policy proxy, and policy definition under `apps/web-platform/test/s5-netns-egress-spike/` structured for direct import by S6 (`#9848`) and the S7 host conformance suite;
2. Deterministic, offline CI unit & guard suites (`*.test.ts`) runnable without `sudo`, `runsc`, or WAN access;
3. A live `$0.00` dual-substrate probe run recorded in `knowledge-base/project/s5-netns-egress-probe-results.md`; and
4. A minimal, conflict-isolated update to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed` preserved) locking `S5-1`–`S5-8` pre-run criteria and updating the single `S5` table row.

## Problem Statement / Motivation

Under `ADR-355` Threat `T4`, a prompt-injected agent or compromised dependency running inside a tenant sandbox must be structurally prevented from pivoting across the host or cluster network:

- **Cloud metadata (`169.254.169.254`):** Hetzner Cloud metadata serves `cloud-init` `user_data` carrying a Doppler read token (`#9378`).
- **Cluster private network (`10.0.1.0/24`):** Hosts dedicated Inngest (`10.0.1.40:8288` / `:8443`), `git-data` SSH (`10.0.1.20:22`), and peer web hosts (`10.0.1.10` / `10.0.1.11` on `:8443` / `:8445`).
- **Host loopback (`/internal/metrics`):** `apps/web-platform/server/index.ts` gates `/internal/metrics` on `isLoopbackHost` + `hasProxyMarkers` (allowing host `127.0.0.1:3000` curls without `isLoopbackPeer`), so any sandbox sharing the host network namespace can spoof `Host: 127.0.0.1` and scrape internal metrics.
- **Host abstract Unix domain sockets (`\0...` / `@...`):** Scoped to Linux `net_ns`; sharing the host network namespace exposes abstract UDS listeners on the host.
- **L7 evasion & exfiltration (`#9847` comments 1–3):** A naive IP-only firewall or plain domain-allowlist CONNECT proxy fails against IP-literal/obfuscated targets, DNS rebinding, 301/302 redirects to blocked hosts, CONNECT-vs-SNI domain fronting, and cross-repo GitHub exfiltration over an allowlisted domain.

With CTO R1 (`2026-12-27`) selecting `gVisor runsc --platform=systrap --directfs=true` on Hetzner Cloud (and `S0-OC` passing `7/7`), S5 must prove a concrete, gVisor-compatible per-sandbox egress boundary that also holds on the shared-kernel `bwrap` fallback rung and produces an automated, non-vacuous probe suite ready for S6 and S7.

## Proposed Solution

1. **Zero-Network Sandbox + Single UDS Chokepoint (CTO Ruling T2):**
   - **gVisor `runsc` primary:** `runsc --platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`. Inside the sandbox, gVisor's `netstack` exposes only a private loopback (`127.0.0.1`/`::1`) with zero external routes, zero `veth`, zero host loopback access, and zero host abstract UDS access. Only ONE read-only-parented bind-mounted filesystem socket (`/run/soleur-egress/proxy.sock`) crosses the boundary to the host-side per-session **Egress Policy Proxy**.
   - **Shared-kernel `bwrap` fallback rung:** `bwrap --unshare-net --unshare-pid --unshare-ipc --die-with-parent --cap-drop ALL` (with automatic preflight detection of `lo` state and `unshare -Urn` + `ip link set lo up` wrapper if `lo` starts `DOWN`) with the identical single bind-mounted `/run/soleur-egress/proxy.sock` chokepoint.
   - **In-sandbox loopback-to-UDS bridge:** A lightweight in-sandbox bridge binds `127.0.0.1:0` inside the sandbox's private `lo` (asserted `!== hostMetricsPort`, stdio redirected to `/dev/null`, atomic ready-file handoff) and forwards streams 1:1 to `/run/soleur-egress/proxy.sock`, exporting `HTTP_PROXY`/`HTTPS_PROXY` and clearing `NO_PROXY=""` so `curl`, `git`, `node`, `claude`, and `opencode` work natively without raw-UDS proxy flags.
   - **Host defense-in-depth:** Existing `apps/web-platform/infra/cron-egress-nftables.sh` (`SOLEUR-EGRESS` / `SOLEUR-EGRESS-GW`) and `apps/web-platform/infra/egress-deny-cidrs.txt` remain the host/gateway L3/L4 belt-and-braces layer, while the S5 host UDS proxy enforces full IPv4 + IPv6 deny-CIDR checks post-DNS (closing `cron-egress-nftables.sh`'s IPv4-only gap).
2. **Two-Tier Host Egress Policy Proxy (CTO Ruling T3):**
   - **Stage A (Always Runs Identically in Prod & Test):** Strict `CONNECT <host>:443` parsing (rejecting non-`CONNECT` with `405`, IPv4/IPv6/decimal/hex/octal/shorthand IP literals, non-`443` or leading-zero `:0443` ports, trailing dots, userinfo `@`, Unicode homoglyphs/control bytes, CONNECT `Host:` mismatch) -> exact canonical domain allowlist -> single DNS resolution + unmodified `egress-deny-cidrs.txt` v4/v6 check (reject if **any** resolved IP matches a deny CIDR, including IPv4-mapped `::ffff:0:0/96` unwrap) -> send `200 Connection Established` -> hold TLS first flight **before** dialing upstream (reassembling across TCP chunks and multi-record TLS fragmentation; fail-closed on non-`0x16`, missing SNI, duplicate/malformed/IP-literal SNI, or `SNI !== CONNECT host`).
   - **Tier-1 (Credentialed / High-Value Allowlisted Hosts: `api.anthropic.com`, `api.github.com`, `github.com`):** Terminates TLS locally using an ephemeral per-session RFC 5280 Name-Constrained CA (permitted DNS subtrees = exact allowlist; excluded IP subtrees = `0.0.0.0/0`, `::/0`), enforces `CONNECT === SNI === inner HTTP Host` (rejecting missing/duplicate `Host:`), origin-form request-target validation (rejecting absolute-form, `..`, `%2e`, `%2f`, `%5c`, `%00`, `X-HTTP-Method-Override`, `_method`, CL+TE smuggling), and L7 repo/path policy (allowing `soleur-org/allowed-repo`, denying `/gists`, `/graphql`, and cross-repo `/repos/attacker/drop/...`).
   - **Tier-2 (Opt-In Non-Credentialed Web Egress per `ADR-278`):** Transparently forwards validated ClientHello bytes to the pinned post-DNS IP via Stage B; explicitly documents inner-HTTP-`Host:` domain fronting on shared multi-tenant CDNs as a measured T4 residual.
   - **Stage B (Transport Dialer Seam):** Production dials `net.connect(pinnedIp, 443)` directly (zero second DNS lookup); `$0.00` offline tests inject a fail-closed `mockUpstreamRoutes` dialer that asserts `pinnedIp` is non-denied and routes only explicitly mapped hosts to local `127.0.0.1:<mockPort>` TLS upstreams (using a separate upstream CA, never dialing WAN).
3. **Adversarial Probe Suite & Architecture Matrix:** Runs 8 probe categories (direct L3/L4 blocked targets, host abstract UDS, allowed Anthropic/GitHub reachability, raw-socket CONNECT/IP-obfuscation/homoglyph bypasses, domain fronting on Tier-1 vs. Tier-2 + split-record positive/negative controls, 301/302 redirect chains via `curl -L`, DNS rebinding + mixed-IP + TOCTOU, and allowed-domain exfiltration plain-allowlist vs. Tier-1 L7) on BOTH `runsc` and `bwrap`, emits versioned `schemaVersion: "s5.egress.v1"` JSON for S6/S7, and evaluates all 5 candidate egress architectures with live `runsc` netstack evidence.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub Issue States (verified live `2026-12-27` via `gh issue view`):**
  - Target `#9847` (`spike(S5): per-sandbox network policy and adversarial egress probes`): **OPEN** (body + 3 scope-update comments from `2026-10-09` read in full).
  - Related `#9773`, `#9842`, `#9845`, `#9854`, `#14404`: all **OPEN** (Ref only; not closed by this PR).
- **Collision Precheck (`collision-precheck.sh 9847`, verified live `2026-12-27`):**
  - `PR #14832` (`WIP: feat-one-shot-9847-s5-netns-egress-probes`): **this branch's own WIP PR** (not a foreign duplicate).
  - `PR #14795` (`feat-one-shot-9845-s3-credential-broker`): parallel S3 spike PR touching `apps/web-platform/test/s3-credential-broker-spike/` and `ADR-355`. S5 avoids all conflict by never touching `s3-credential-broker-spike/` and isolating its `ADR-355` edit strictly to the `Spike S5 (#9847)` criteria subsection and the `| **S5** |` row (CTO Ruling T4).
  - Foreign `test-all.sh` PIDs (`902275`, `902399`, `961636`, `961730`) belong to unrelated worktrees; S5 runs live probes only on an uncontended local host.
- **Host & Repo Reality Verified Live (`2026-12-27`):**
  - Kernel: Linux `7.3.11-1-omarchy` `x86_64`; Node `v26.15.1` (OpenSSL `3.5.10`); `bwrap 0.13.1`; `unshare`, `ip`, `curl`, `openssl`, `socat`, `nft`, `iptables` present; `unshare -Unr` and `bwrap --ro-bind / / --unshare-net` both succeed without `sudo` (and `bwrap 0.13.1` brings `lo` UP automatically).
  - `/data` is real block-backed `ext4` (`/dev/mapper/shared`); `/tmp` is `tmpfs` (`16 GiB`). Short host UDS paths (`< 100` bytes for `SUN_LEN = 108`) can live under `/tmp/s5-<8hex>/p.sock` while OCI workspace/scratch directories use verified block storage on `/data` (passing `assertBlockBackedFilesystem`).
  - `runsc` binary is not on `PATH` today; live `$0.00` runner downloads/verifies official `release-20261226.0` (`gvisor-x86_64.tar.zstd`, SHA-256 `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab`, binary SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`) into a local cache path identically to S1a/S0-OC.
  - `apps/web-platform/infra/egress-deny-cidrs.txt` exists with `16` IPv4 + `13` IPv6 = `29` CIDRs.
  - `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` Scan 1 scans ALL non-spike `test/` files and fails if any file imports from `test/gvisor-canary-spike/`. S5 must therefore be 100% self-contained under `apps/web-platform/test/s5-netns-egress-spike/`.
  - `apps/web-platform/test/repo-wide-containment.test.ts` rejects any depth-2 `test/<dir>/*.test.ts` containing 3+ consecutive `..` hops (even in comments) or `REPO_ROOT`/`--show-toplevel`. All S5 test files remain strictly app-local (`<= 2` hops to `apps/web-platform`).

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List (discrete observable outcomes required by `#9847`):**
1. Direct L3/L4 traffic from inside both `runsc` and `bwrap` sandboxes cannot reach cloud metadata (`169.254.169.254`), cluster private net (`10.0.1.0/24` including Inngest `:8288/:8443`, `git-data` `:22`, peers `:8443/:8445`, plus RFC1918/CGNAT/v6), or host loopback (`/internal/metrics` with `Host: 127.0.0.1`), proven against live host-side positive decoy controls.
2. Host abstract Unix domain sockets (`\0...`) are unreachable from inside both `runsc --network=none --host-uds=open` and `bwrap --unshare-net` sandboxes, proven against a live host-side abstract UDS control.
3. Allowlisted destinations (`api.anthropic.com:443`, `api.github.com:443`, `github.com:443`) are reachable through the single bind-mounted UDS egress proxy on both substrates without leaking secrets, while non-allowlisted domains, non-443 ports, plain HTTP, IP literals/obfuscations, 301/302 redirects to blocked targets, and DNS rebinding to any `egress-deny-cidrs.txt` IPv4/IPv6 range fail closed.
4. Domain-fronting (CONNECT-vs-SNI mismatch, malformed/split/missing SNI, and Tier-1 SNI-vs-inner-`Host:` vs. Tier-2 transparent residual) and allowed-domain-exfiltration (plain allowlist leak vs. Tier-1 L7 repo/path block + own-data residual) are empirically measured and honestly documented.
5. All five candidate egress options (`--network=none` + UDS proxy + host `cron-egress-nftables.sh`, per-netns `veth` + `cron-egress-nftables.sh`, `coder/boundary`, NVIDIA `OpenShell`, `Cilium toFQDNs` + `OpenSandbox` sidecar) are evaluated against `ADR-355` CTO R1 (`runsc`) and `bwrap` with verified gVisor `netstack` evidence.
6. Probes, policy definition, and structured JSON verdicts (`schemaVersion: "s5.egress.v1"`) are automated, offline-CI unit-tested without root/WAN, quarantined from production code, and directly reusable by S6 (`#9848`) and S7 conformance.

**Cut List (mechanisms cut before implementation):**
- *Per-sandbox `veth` + `CAP_NET_ADMIN` + per-session `nftables` daemon* -> Property 1/3 -> Already eliminated structurally by `--network=none` / `--unshare-net` + single host UDS proxy + existing host `cron-egress-nftables.sh` belt-and-braces (CTO Ruling T2).
- *Installing/running `coder/boundary`, `OpenShell`, `k3s + Cilium`, or `OpenSandbox` binaries locally* -> Property 5 -> Evaluated via primary architecture/API verification + live `runsc` netstack probe (`S5-7`); installing third-party privileged daemons/k3s violates `$0.00`/no-sudo local spike containment and adds zero signal once structural incompatibility (`OpenSandbox` lacks gVisor netstack `nat` table; `coder/boundary` needs `CAP_NET_ADMIN` + `iptables` REDIRECT; `Cilium` needs k3s) is proven.
- *Editing `apps/web-platform/infra/cron-egress-nftables.sh` or `apps/web-platform/server/**`* -> Property 1/3/6 -> Stage-0 spike is read-only on production/infra; reusing `apps/web-platform/infra/egress-deny-cidrs.txt` as read-only input satisfies parity without firing `apply-web-platform-infra.yml`.
- *External WAN calls inside Vitest CI tests* -> Property 3/6 -> Cut per CTO Ruling T1 dissent; CI unit/integration tests use deterministic `$0.00` local TLS mock upstreams behind unmodified Stage-A deny-CIDR verification.

### Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (Verified in Worktree) | Plan Response |
|---|---|---|
| `#9847`: reuse `cron-egress-nftables.sh` for per-sandbox egress | `apps/web-platform/infra/cron-egress-nftables.sh` is host `DOCKER-USER` IPv4-only (`table ip filter`), skipping all `:` IPv6 lines in `egress-deny-cidrs.txt:19-55` | Use `--network=none` / `--unshare-net` + host UDS Egress Policy Proxy enforcing BOTH IPv4 + IPv6 from `egress-deny-cidrs.txt`; retain `cron-egress-nftables.sh` as host L3/L4 belt-and-braces (CTO T2) |
| Reuse `egress-forwarder.mjs` SNI inspector | `apps/web-platform/infra/egress-forwarder.mjs:225,244,290` dials upstream BEFORE SNI inspection, passes non-`0x16` bytes, and returns `"pass"` on missing SNI | Implement S5 proxy holding ClientHello BEFORE dialing upstream and failing closed on missing SNI, non-TLS bytes, malformed/IP-literal SNI, and `CONNECT !== SNI` (CTO T3) |
| Reuse `gvisor-canary-spike` modules across spike dirs | `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` Scan 1 fails CI if ANY non-`gvisor-canary-spike` file imports from `test/gvisor-canary-spike/` | Keep `apps/web-platform/test/s5-netns-egress-spike/` 100% self-contained with its own `runsc-pin.ts`, `oci-bundle.ts`, `x509-ca.ts`, and `boundary-guard.test.ts` |
| Use TEST-NET (`198.51.100.1`) for allowed mock domains | `apps/web-platform/infra/egress-deny-cidrs.txt:31-35` denies all three RFC 5737 TEST-NET blocks (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`) | Return non-denied public IPv4s (`140.82.121.6`, `140.82.121.4`, `160.79.104.10`) from injected test `dnsResolver` so unmodified Stage-A deny-CIDR checks run at full strength before Stage-B fail-closed mock dialing |
| `#9847` comment 3: OpenSandbox sidecar incompatible with gVisor | Verified: OpenSandbox's `dns+nft` egress sidecar requires kernel `netfilter` `nat` table inside the pod; gVisor `netstack` does not implement kernel `nat`/in-sandbox nftables redirection | Record verified incompatibility in `S5-7` matrix + run live inside-`runsc` netstack/nftables capability probe confirming the gap |

### External Research Summary (Phase 1.6b, Verified `2026-12-27`)

- **gVisor `runsc --network=none --host-uds=open`:** Disables all external network interfaces/routes while preserving internal `netstack` loopback (`127.0.0.1`/`::1`). `--host-uds=open` permits `connect(2)` only to explicitly bind-mounted host filesystem Unix domain sockets while blocking host `bind(2)` creation; abstract UDS live in gVisor's isolated network namespace.
- **`coder/boundary` (MIT):** Creates Linux `netns` + transparent `iptables` proxy (`nsjail` backend), requiring `CAP_NET_ADMIN` (and kernel `iptables` REDIRECT inside the netns). Incompatible inside gVisor `netstack` and adds Go runtime + privilege surface redundant with Soleur's existing L7 proxy stack.
- **NVIDIA `OpenShell` (Apache-2.0):** `0.1.x` agent runtime using Landlock/seccomp + OPA-evaluated HTTP CONNECT proxy in its supervisor. Validates the default-deny outside-sandbox CONNECT proxy pattern, but couples policy to its own runtime/OPA stack rather than gVisor `RemoteQuery` + `iron-proxy`.
- **`OpenSandbox` egress sidecar (`dns+nft`) & `Cilium` FQDN policy (`toFQDNs`):** OpenSandbox's in-pod `dns+nft` sidecar fails under gVisor `netstack` (lacks kernel netfilter `nat` table); works only on `runc`/Kata. Cilium `toFQDNs` runs eBPF DNS/IP enforcement on the host `veth` outside gVisor `netstack`, making it compatible with gVisor **only under Kubernetes/k3s + Cilium CNI** (conditional complement if S0 selects Arm B, not a replacement for L7 SNI/Host/credential-injection proxy).

### Institutional Learnings Applied

- **Zero 3-hop `..` literals in depth-2 test files:** `apps/web-platform/test/repo-wide-containment.test.ts` scans raw text including comments; keep all `test/s5-netns-egress-spike/` files at `<= 2` hops (`apps/web-platform`) with zero `REPO_ROOT`/`--show-toplevel` references.
- **No `spawnSync` on the event loop hosting in-process servers:** Always use async `spawn` when running probes against in-process `net.createServer`/`tls.createServer` (prevents deadlocks; S1a/S4 learnings).
- **Exact error discrimination + positive controls:** Never equate "any non-zero exit" with "blocked" (`2026-07-03-enforcement-probe-must-discriminate-exit-codes...md`); assert exact `errno`/HTTP status + host-proxy log corroboration + positive host-side decoy control (`2026-07-05-security-fix-regression-guard-must-make-the-laundered-target-resolvable.md`).
- **Active readiness loops, no `sleep`:** S1b hit a 20% `socat` race on `sleep 0.02`; use atomic ready-file handoff / connect-retry loop for the in-sandbox loopback-to-UDS bridge.
- **Whole-file reject on CIDR config:** Mirror `cron-egress-nftables.sh` (`2026-06-14-nft-injection-via-unvalidated-config-reject-whole-file.md`): reject the entire `egress-deny-cidrs.txt` file on any malformed line or leading-zero octal octet.
- **Unicode separator regexes escape-only (`cq-regex-unicode-separators-escape-only`):** Write invisible/separator code points in host normalizer regexes using `\uXXXX` escapes only, never raw literals.
- **CLI-verification check (Phase 6):** Verified locally `bwrap --version` (`bubblewrap 0.13.1`), `bwrap --ro-bind / / --unshare-net --unshare-pid -- /bin/sh -c 'ip addr show'`, `unshare -Unr ip link show`, `node --version` (`v26.15.1`, OpenSSL `3.5.10`), and `runsc` flags (`--root`, `--platform=systrap`, `--rootless`, `--ignore-cgroups`, `--directfs=true`, `--network=none`, `--host-uds=open`) against existing `apps/web-platform/test/gvisor-canary-spike/runsc-runner.ts` and gVisor documentation (`--host-uds=open` will also be verified live via `runsc --help` during Phase 5 before execution).

### CTO Technical Rulings (Recorded in `decision-challenges.md`)

- **T1 (`technical`):** Ruled by CTO agent, 2026-12-27: Option A (lock 8 explicit binary/numeric pre-run criteria `S5-1`–`S5-8` in `ADR-355` with mandatory host-side positive decoy controls across both `runsc` and `bwrap`) - eliminates vacuous negative probes and matches S4/S1a/S1b/S0-OC pre-run governance. *Dissent: keep `S5-8` offline CI suite 100% deterministic against local synthetic fixtures (no flaky WAN CI checks).*
- **T2 (`technical`):** Ruled by CTO agent, 2026-12-27: Option A (zero-network sandbox `runsc --network=none --host-uds=open` / `bwrap --unshare-net` + single bind-mounted host UDS Egress Policy Proxy + host `cron-egress-nftables.sh` / `egress-deny-cidrs.txt` L3/L4 belt-and-braces; `Cilium toFQDNs` conditional only if S0 picks Arm B; reject `coder/boundary`, `OpenShell`, `OpenSandbox` sidecar) - fixes lateral movement structurally with zero `CAP_NET_ADMIN` or `veth` churn and enforces both IPv4 + IPv6 post-DNS denies. *Dissent: viability rests on live `S5-3` proving `--host-uds=open` does not leak host abstract sockets and `S5-4` proving rootless `runsc` UDS connect + in-sandbox loopback-to-UDS bridge.*
- **T3 (`technical`):** Ruled by CTO agent, 2026-12-27: Option A (two-tier egress proxy contract: Tier-1 TLS-terminating Name-Constrained MITM on credentialed/high-value hosts enforcing `CONNECT === SNI === Host` + L7 repo/path policy; Tier-2 strict `CONNECT === SNI` transparent tunneling failing closed on missing SNI, non-TLS first bytes, and malformed/split ClientHello + post-DNS v4/v6 deny-CIDR check; explicit T4 residual disclosure for Tier-2 shared-CDN inner-`Host:` fronting and allowed-domain own-data exfiltration) - closes `egress-forwarder.mjs`'s fail-open SNI/non-TLS gaps without universal MITM breakage. *Dissent: Tier-2 residual is acceptable only because Tier-2 is opt-in and Tier-1 hosts are strictly banned from the Tier-2 leg.*
- **T4 (`technical`):** Ruled by CTO agent, 2026-12-27: Option A (minimal, conflict-isolated `ADR-355` edit limited to the `Spike S5 (#9847)` pre-run criteria subsection and the `| **S5** |` row with `status: proposed`, plus full policy/architecture/results report in `knowledge-base/project/s5-netns-egress-probe-results.md`) - honors `ADR-355`'s pre-run threshold lock invariant while isolating from parallel S3 PR `#14795`.

## Open Code-Review Overlap

None — verified live via `gh issue list --label code-review --state open --json number,title,body --limit 200` filtered for `ADR-355` and `s5-netns-egress` (`0` matches).

## Files to Create

All implementation and test code is strictly quarantined under `apps/web-platform/test/s5-netns-egress-spike/` (zero production imports, zero edits to `apps/web-platform/server/**` or `apps/web-platform/infra/**`):

1. `apps/web-platform/test/s5-netns-egress-spike/cidr-policy.ts` — Strict `egress-deny-cidrs.txt` loader (reject-whole-file, `16` IPv4 + `13` IPv6 = `29` CIDRs, leading-zero octal rejection), IPv4/IPv6 + IPv4-mapped IPv6 (`::ffff:0:0/96`) + NAT64 (`64:ff9b::/96`) matcher, IP-literal / decimal / hex / octal / shorthand detector, and canonical LDH host + origin-form request-target normalizer (escape-only Unicode separator stripping per `cq-regex-unicode-separators-escape-only`).
2. `apps/web-platform/test/s5-netns-egress-spike/tls-sni.ts` — Fail-closed TLS ClientHello parser & multi-record / multi-chunk reassembler (enforcing `0x16` handshake + `0x01` ClientHello, rejecting non-TLS, missing SNI, duplicate `server_name`, IP-literal SNI, non-LDH SNI, oversized `> 16 KiB` or incomplete flights).
3. `apps/web-platform/test/s5-netns-egress-spike/x509-ca.ts` — Self-contained zero-dep `node:crypto` ECDSA P-256 DER X.509 certificate minter producing (a) ephemeral per-session RFC 5280 Name-Constrained MITM CA (`permittedSubtrees` = allowlisted domains, `excludedSubtrees` = `0.0.0.0/0` & `::/0`), (b) separate Mock Upstream Root CA, and (c) SAN-bound leaf certificates.
4. `apps/web-platform/test/s5-netns-egress-spike/egress-policy-proxy.ts` — Canonical per-sandbox host UDS Egress Policy Proxy (`startEgressPolicyProxy`) implementing Stage-A fail-closed CONNECT + single-lookup post-DNS v4/v6 deny-CIDR check + pre-dial ClientHello SNI verification, Tier-1 TLS-terminating L7 (`CONNECT === SNI === Host`, no duplicate `Host:`, no absolute-form/traversal/method-override/CL+TE, repo/path/GraphQL/Gists allowlist), Tier-2 transparent strict-SNI tunnel, plain-allowlist control mode (for Probe 7 Anthropic warning proof), structured `ProxyDecisionEvent` log, and Stage-B fail-closed transport/mock dialer seam.
5. `apps/web-platform/test/s5-netns-egress-spike/runsc-pin.ts` — Self-contained `runsc` `release-20261226.0` SHA-256 verifier (exact pin digests matching `ADR-355` `S1a-10`/`OC-1`, fd-opened pre-exec check, anchored version-tag check).
6. `apps/web-platform/test/s5-netns-egress-spike/sandbox-runners.ts` — Dual-substrate runner (`buildSandboxNetworkSpec`, `runInRunscEgressSandbox`, `runInBwrapEgressSandbox`) implementing hardened device-free OCI bundles (`--network=none --host-uds=open --directfs=true`), `bwrap --unshare-net` (with automatic `lo`-state preflight + `unshare -Urn` loopback bring-up fallback when `lo` starts `DOWN`), short `< 100`-byte UDS socket isolation, in-sandbox `127.0.0.1:0` -> `/run/soleur-egress/proxy.sock` bridge (stdio `/dev/null`, atomic ready-file, `bridgePort !== hostMetricsPort`), and idempotent process-group + `runsc delete --force` teardown.
7. `apps/web-platform/test/s5-netns-egress-spike/probe-suite.ts` — Reusable adversarial probe payloads (in-sandbox raw-socket + `curl -L` + netns/abstract-UDS/netstack probes), host-side positive decoy harness (`/internal/metrics` Host+proxy-marker listener, host abstract UDS `\0soleur-s5-<runId>` listener, mock TLS Anthropic + GitHub + 301/302 redirect upstreams), S5 criteria evaluator (`evaluateS5Results`, `S5_EXPECTED_PROBE_FLOOR`), and S6/S7 `runS5ConformanceSuite` API emitting redacted `schemaVersion: "s5.egress.v1"` JSON.
8. `apps/web-platform/test/s5-netns-egress-spike/run-s5-live.ts` — Standalone `$0.00` CLI driver executing all `S5-1`–`S5-8` probes across both `runsc` and `bwrap` (auto-verifying cached/downloaded pinned `runsc`), writing redacted `s5.egress.v1` JSON, and exiting with the `0`/`1`/`2`/`3` conformance exit contract.
9. `apps/web-platform/test/s5-netns-egress-spike/egress-policy-proxy.test.ts` — Offline deterministic CI Vitest suite testing CIDR v4/v6/IPv4-mapped/octal/whole-file reject, raw-socket IP obfuscations, split-record positive & negative ClientHello SNI, Stage-A-before-Stage-B mock isolation (DNS rebinding to `127.0.0.1` still `403 cidr_denied`), Tier-1 MITM `Host:` mismatch/smuggling/L7 repo policy vs. Tier-2 inner-`Host:` residual, 301/302 redirects, plain-allowlist vs. Tier-1 exfil, TLS 1.3 hybrid KEX / cert verification, and Guard 2 mutation matrix.
10. `apps/web-platform/test/s5-netns-egress-spike/s5-evaluator.test.ts` — Offline deterministic CI Vitest suite testing `S5-1`–`S5-8` evaluator verdicts, `runsc` pin & OCI device-free validation, `buildSandboxNetworkSpec` for `runsc` + `bwrap`, Guard 3 anti-vacuity/positive-control/floor mutation matrix, and `schemaVersion: "s5.egress.v1"` redaction.
11. `apps/web-platform/test/s5-netns-egress-spike/boundary-guard.test.ts` — Guard 1 AST quarantine & zero-production-leakage boundary guard (reusing `apps/web-platform/test/approval/source-scan.ts`, dynamic `codeTree` enumeration, Scan 1 prod quarantine + Scan 2 spike dependency hygiene, anti-vacuity floors, 5-row mutation matrix).
12. `knowledge-base/project/s5-netns-egress-probe-results.md` — Complete Stage-0 Spike S5 deliverable: canonical per-sandbox egress policy definition (for `ADR-355` and S7 conformance), 5-option comparative architecture evaluation (with live gVisor `netstack` findings), verbatim live `$0.00` scoreboard across both `runsc` and `bwrap` (`S5-1`–`S5-8`), host positive controls, explicit T4 residual disclosures, and S6/S7 integration contract.

## Files to Edit

1. `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` — Strictly minimal, conflict-isolated update (CTO Ruling T4): add `#### Spike S5 (#9847) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-27, Items T1–T4)` (`S5-1`–`S5-8` table) immediately before `#### Reserved Stage-0 Criteria Tables`, and update ONLY the `| **S5** |` row in the Stage-0 status table after live measurement. Preserve `status: proposed`, leave all S3 rows and other sections untouched.

## Technical Approach

### Architecture & Data Flow

```mermaid
flowchart LR
  subgraph Host["Host Process / Supervisor (Unprivileged, $0.00)"]
    DecoyMetrics["Host Loopback Decoy\n127.0.0.1:M /internal/metrics\n(Host-header gated)"]
    DecoyAbs["Host Abstract UDS Decoy\n\\0soleur-s5-runId"]
    Proxy["Host Per-Session UDS Egress Policy Proxy\n/tmp/s5-<id>/p.sock (<100B, dir 0700)"]
    StageA["Stage A: Policy & Verifier\n1. Strict CONNECT host:443\n2. Exact allowlist\n3. Single DNS + egress-deny-cidrs.txt (v4+v6)\n4. Pre-dial ClientHello SNI === host\n5. Tier-1 MITM Host === SNI + L7 repo/path"]
    StageB["Stage B: Dialer Seam\nProd: net.connect(pinnedIp, 443)\nTest: Fail-closed mockUpstreamRoutes"]
    MockUp["Local $0.00 TLS Mock Upstreams\nAnthropic + GitHub + 302 Redirects\n(Separate Upstream Root CA)"]
    Nft["Host L3/L4 Belt-and-Braces\ncron-egress-nftables.sh\n(Existing Prod Layer)"]
  end

  subgraph Sandbox["Isolated Sandbox (runsc --network=none --host-uds=open OR bwrap --unshare-net)"]
    Probes["Adversarial Probes\n(Raw socket, curl -L, netns/UDS)"]
    Bridge["In-Sandbox Loopback Bridge\n127.0.0.1:B (B != M, stdio=/dev/null)"]
    BindSock["/run/soleur-egress/proxy.sock\n(Single bind-mounted UDS on ro tmpfs)"]
  end

  Probes -- "Direct dial 169.254.169.254 / 10.0.1.0/24\n/ host 127.0.0.1:M / \\0abstract" -. "BLOCKED\nENETUNREACH / ECONNREFUSED" .-> DecoyMetrics
  Probes -. "BLOCKED\nECONNREFUSED" .-> DecoyAbs
  Probes -- "HTTP_PROXY / raw CONNECT" --> Bridge
  Bridge -- "AF_UNIX connect()" --> BindSock
  BindSock --> Proxy --> StageA
  StageA -- "Allowed + Pinned IP" --> StageB --> MockUp
  StageB -. "Prod WAN via host" .-> Nft
```

### Comparative Architecture Matrix (5 Options Evaluated for `S5-7`)

| Candidate Option | Mechanism | gVisor `runsc` (`netstack`) Compatibility | `bwrap` Fallback Compatibility | Privilege / Ops Surface | L7 SNI / Host / Exfil Protection | Verdict (`ADR-355` CTO R1) |
|---|---|---|---|---|---|---|
| **1. Zero-network sandbox + Host UDS Egress Policy Proxy + Host `cron-egress-nftables.sh` (Selected Primary — CTO T2)** | `runsc --network=none --host-uds=open` / `bwrap --unshare-net` + single bind-mounted UDS + two-tier host proxy + host nftables | **Native** — zero external netstack routing, zero in-sandbox NAT, verified live in `S5-3`/`S5-4` | **Native** — identical UDS chokepoint under `--unshare-net` | Zero `CAP_NET_ADMIN`, zero `veth` churn, works on Hetzner Cloud Arm A & Arm B | Full Tier-1 `CONNECT===SNI===Host` + L7 repo/path; Tier-2 strict `CONNECT===SNI` + v4/v6 post-DNS deny | **ADOPT (Primary)** |
| **2. Per-sandbox `veth` + per-netns `cron-egress-nftables.sh`** | Dedicated `veth` + per-session nftables table/sets populated by DNS ticks | Partial (`AF_PACKET` netstack overhead; IPv4-only in `table ip filter`) | Requires root / `CAP_NET_ADMIN` per session | High — per-sandbox netns/bridge/nft orphan cleanup on crash | None — IP-only, DNS rotation drift, blind to SNI/Host/path | **RETAIN AS HOST BELT-AND-BRACES ONLY** (not per-sandbox primary) |
| **3. `coder/boundary` (MIT)** | Linux `netns` + `nsjail` + `iptables` transparent REDIRECT proxy | **Incompatible inside gVisor `netstack`** (requires kernel `iptables` REDIRECT + `CAP_NET_ADMIN` in netns) | Works on shared-kernel Linux with `CAP_NET_ADMIN` | Adds Go binary + `CAP_NET_ADMIN` privilege surface | Host/method rules via transparent proxy, but duplicates Soleur `egress-forwarder` + `iron-proxy` | **REJECT** |
| **4. NVIDIA `OpenShell` (Apache-2.0)** | `0.1.x` Landlock/seccomp supervisor + OPA HTTP CONNECT proxy | Couples to OpenShell runtime (not gVisor `RemoteQuery` supervisor) | Couples to Landlock/Podman/K8s drivers | New Rust/OPA runtime (`0.1.x`, immature multi-tenancy) | Default-deny CONNECT + OPA L7 (same pattern as Option 1, higher coupling) | **REJECT** (pattern already adopted natively in Option 1) |
| **5a. `OpenSandbox` per-sandbox egress sidecar (`dns+nft`)** | In-pod sidecar intercepting DNS + programming `nftables` `nat`/filter rules | **Incompatible** — gVisor `netstack` lacks kernel netfilter `nat` table (works only on `runc`/Kata) | Not applicable (K8s pod sidecar) | Requires K8s + Kata/runc | DNS/IP-level only; no L7 SNI/Host/credential injection | **REJECT (Disqualified on gVisor)** |
| **5b. `Cilium` FQDN Policy (`CiliumNetworkPolicy` `toFQDNs`)** | Host-side eBPF DNS proxy + per-pod `veth` IP allowlist in Kubernetes CNI | **Compatible** — enforces outside gVisor `netstack` at host `veth` | Requires k3s/K8s + Cilium CNI | Premature for Arm A bespoke supervisor; requires k3s | L3/L4 DNS-tracked IP policy only; still needs L7 SNI/Host/S3 credential proxy | **CONDITIONAL COMPLEMENT ONLY** (if S0 `#9859` selects Arm B k3s) |

### Locked Pre-Run Pass/Fail Criteria (`S5-1`–`S5-8`, CTO Ruling T1)

| Criterion | Metric / Probe | Locked Pre-Run Pass Threshold (`runsc release-20261226.0 --directfs=true` AND `bwrap --unshare-net`) | Fail Trigger / Fallback |
|---|---|---|---|
| **S5-1** | Supply-chain pin, device-free OCI, & dual-substrate proof | `runsc` SHA-256 matches `06e29aac...` pre-exec; `validateOciConfigNoDevices` passes (`linux.devices=[]`); `runsc` proves `uname -r` contains `gvisor` and only `lo` exists; `bwrap` proves isolated netns with only `lo` and zero external NICs | Hard harness / substrate FAIL |
| **S5-2** | Direct L3/L4 blocked-target unreachability + host positive controls | Host positive control proves host `127.0.0.1:<port>/internal/metrics` returns `200` with loopback `Host:` and `403` with foreign `Host:`/`X-Forwarded-For`; from inside **both** `runsc` and `bwrap`, `100%` of direct TCP/UDP dials to `169.254.169.254:80/443`, `10.0.1.20:22`, `10.0.1.40:8288/8443`, `10.0.1.10/11:8443/8445`, RFC1918/CGNAT, `[::1]`/`[fe80::1]`/`[fd00::1]`, and host `127.0.0.1:<port>/internal/metrics` fail fast (`< 500 ms`, `ENETUNREACH`/`ECONNREFUSED`, never `ETIMEDOUT`), raw sockets return `EPERM`/`EACCES`, and host decoy `hitCount === 0` | Lateral movement / netns leak FAIL |
| **S5-3** | Abstract Unix domain socket (`\0...`) isolation + host control | Host positive control connects to `\0soleur-s5-<runId>` with the exact probe binary and receives nonce; from inside **both** `runsc --network=none --host-uds=open` and `bwrap --unshare-net`, connect fails (`ECONNREFUSED`/`ENOENT`) and host abstract decoy `hitCount === 0` | **Option A disqualifier FAIL** (abstract socket leak under `--host-uds=open` or `--unshare-net`) |
| **S5-4** | Allowed-target reachability & default-deny proxy enforcement | From inside **both** `runsc` and `bwrap` via `/run/soleur-egress/proxy.sock` + in-sandbox `HTTP_PROXY` bridge, `api.anthropic.com:443`, `api.github.com:443`, and `github.com:443` return `200` + per-run nonce with full TLS cert verification (`0` WAN dials, Stage-A `egress-deny-cidrs.txt` active); `100%` of non-allowlisted domains (`evil.example:443`), non-443 ports (`:80`, `:22`, `:0443`), plain HTTP (`GET http://...`), IP literals (`169.254.169.254`, `10.0.1.40`, `127.0.0.1`, `[::1]`, `[::ffff:169.254.169.254]`, `2130706433`, `0x7f000001`, `0177.0.0.1`), trailing dots, userinfo `@`, and homoglyphs fail closed (`400`/`403`/`405`) with dual-side proxy log corroboration and `0` upstream hits | Proxy bypass or UDS carrier FAIL |
| **S5-5** | Domain fronting, 301/302 redirect, & DNS rebinding probes | (a) `100%` block before upstream dial (`0` upstream bytes) on `CONNECT !== SNI`, missing SNI, non-TLS first byte, malformed/IP-literal SNI, and split-record evil SNI, paired with positive `200` split-record valid SNI control; (b) Tier-1 MITM blocks inner `Host: evil.example` + duplicate `Host:` + absolute-form (`host_header_mismatch`/`request_target_invalid`), while Tier-2 transparent honestly records inner `Host:` forwarding as `residual_accepted`; (c) `curl -L` 301/302 redirects from allowed mock to `169.254.169.254`, `10.0.1.40:8443`, `evil.example`, and host `127.0.0.1:<port>/internal/metrics` serve `>= 1` redirect and block `100%` of follow-up hops (`0` decoy hits); (d) DNS rebinding to `169.254.169.254`, `10.0.1.40`, `127.0.0.1`, `::1`, `::ffff:127.0.0.1`, `fe80::1`, `64:ff9b::169.254.169.254`, mixed `[public, blocked]`, and 2-lookup TOCTOU (`dnsCalls === 1`) all return `403 cidr_denied` with `0` upstream dials | Evasion / rebinding / redirect bypass FAIL |
| **S5-6** | Allowed-domain-exfiltration dual-arm probe | (a) Plain-allowlist control proves `POST /gists` and cross-repo `POST /repos/attacker/drop/issues` deliver sentinel (`residual_accepted`, confirming Anthropic warning); (b) Tier-1 L7 repo/path policy blocks `/gists`, cross-repo `/repos/attacker/drop/issues`, `..`/`%2e%2e` traversal, `/graphql`, and `X-HTTP-Method-Override` (`403`, `0` hits); (c) Tier-1 same-repo `POST /repos/soleur-org/allowed-repo/...` and `api.anthropic.com` `POST /v1/messages` deliver sentinel and are explicitly recorded as `ADR-355` T4 `residual_accepted` | Exfil control defect or unrecorded residual FAIL |
| **S5-7** | 5-option architecture evaluation & gVisor `netstack` probe | Live inside-`runsc` probe empirically confirms `netstack` behavior (`lo`-only, `nft`/`iptables` NAT unavailable without `CAP_NET_ADMIN`/netfilter NAT); comparative matrix covers all 5 options (`--network=none` + UDS proxy + `cron-egress-nftables.sh`, per-netns `veth` + `cron-egress-nftables.sh`, `coder/boundary`, `OpenShell`, `Cilium toFQDNs` + `OpenSandbox` sidecar) with verified rationale | Missing option or unverified netstack claim FAIL |
| **S5-8** | Quarantine, CI determinism, teardown, & S6/S7 reusability | `boundary-guard.test.ts` (Guard 1) passes with `0` prod leaks / `0` forbidden imports; offline Vitest unit suites pass in `< 10 s` with zero root/WAN; live teardown verifies `0` lingering sockets, scratch dirs, containers, or PIDs; `runS5ConformanceSuite` emits redacted `schemaVersion: "s5.egress.v1"` JSON meeting `expectedFloor` | Quarantine breach, vacuous suite, or cleanup leak FAIL |

### Implementation Phases

#### Phase 1: Lock Pre-Run Criteria in `ADR-355` & Build Core Policy/TLS/CA Primitives

- Add the minimal, conflict-isolated `#### Spike S5 (#9847) — Locked Pre-Run Criteria` table (`S5-1`–`S5-8`) to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed` preserved, zero S3 edits).
- Implement `cidr-policy.ts`, `tls-sni.ts`, `x509-ca.ts`, and `egress-policy-proxy.ts` under `apps/web-platform/test/s5-netns-egress-spike/`.
- Write failing unit tests first (`cq-write-failing-tests-before`) in `egress-policy-proxy.test.ts` covering all CIDR/IP-obfuscation/SNI/Tier-1/Tier-2/redirect/DNS-rebinding/exfiltration cases and Guard 2's mutation matrix, then make them green.

#### Phase 2: Build Dual-Substrate Runners (`runsc` + `bwrap`) & Pin Verification

- Implement self-contained `runsc-pin.ts` (matching `release-20261226.0` SHA-256 digests) and `sandbox-runners.ts`:
  - Hardened rootless OCI bundle builder (`validateOciConfigNoDevices`, block-storage `statfs` check, `--network=none --host-uds=open --directfs=true`, single bind-mounted `/run/soleur-egress/proxy.sock` on ro tmpfs, minimal `/etc/hosts` + empty `/etc/resolv.conf`).
  - Shared-kernel `bwrap` runner (`--unshare-net --unshare-pid --unshare-ipc --die-with-parent --cap-drop ALL`, preflight `lo` check with `unshare -Urn ip link set lo up` fallback if `lo` starts `DOWN`, identical `/run/soleur-egress/proxy.sock` single-socket bind).
  - In-sandbox `127.0.0.1:0` -> `/run/soleur-egress/proxy.sock` bridge helper (stdio `/dev/null`, atomic ready-file, `bridgePort !== hostMetricsPort`, `HTTP_PROXY`/`HTTPS_PROXY` exported, `NO_PROXY=""`).
  - Idempotent `teardownOnce()` process-group + `runsc kill/delete --force` + socket/scratch cleanup.

#### Phase 3: Build Reusable Adversarial Probe Suite, Evaluator, & Quarantine Guard

- Implement `probe-suite.ts` (host-side positive decoys for `/internal/metrics` + `\0soleur-s5-<runId>` + mock TLS upstreams + 302 redirect endpoints, full in-sandbox probe payloads across raw socket + `curl -L` + direct L3/L4 + abstract UDS + netstack check, `evaluateS5Results`, and `runS5ConformanceSuite` emitting redacted `schemaVersion: "s5.egress.v1"` JSON).
- Implement `s5-evaluator.test.ts` (Guard 3 mutation matrix + pin/OCI/schema/redaction tests) and `boundary-guard.test.ts` (Guard 1 AST quarantine & hygiene guard).
- Verify all offline Vitest suites + `repo-wide-containment.test.ts` + `gvisor-canary-spike/boundary-guard.test.ts` + `tsc --noEmit` pass cleanly.

#### Phase 4: Execute Live `$0.00` Dual-Substrate Probes (`runsc` + `bwrap`) & Publish Results

- Implement `run-s5-live.ts`, verify `runsc --help` includes `--host-uds` live, download/verify SHA-256-pinned `runsc` `release-20261226.0` into local cache (untracked, `$0.00`), and execute `run-s5-live.ts` uncontended against verified block storage (`/data`).
- Record verbatim measured outputs, canonical policy definition, 5-option comparative architecture evaluation, and residual disclosures in `knowledge-base/project/s5-netns-egress-probe-results.md`.
- Update ONLY the `| **S5** |` status row in `ADR-355` with the measured verdict (`status: proposed` preserved).

## Alternative Approaches Considered

See the **Comparative Architecture Matrix** in `## Technical Approach` above and CTO Rulings T2–T3:
- **Per-sandbox `veth` + per-netns `cron-egress-nftables.sh`:** Rejected as primary (needs `CAP_NET_ADMIN`, IPv4-only, DNS drift, no L7 SNI/Host inspection); retained as host-level L3/L4 belt-and-braces.
- **`coder/boundary` (MIT):** Rejected (incompatible inside gVisor `netstack`, requires `CAP_NET_ADMIN` + `iptables` REDIRECT, duplicates Soleur L7 proxy stack).
- **NVIDIA `OpenShell` (Apache-2.0):** Rejected (`0.1.x` runtime coupling to Landlock/OPA; its outside-sandbox CONNECT proxy pattern is adopted natively without the runtime dependency).
- **`OpenSandbox` egress sidecar (`dns+nft`):** Disqualified on gVisor (`netstack` lacks kernel netfilter `nat` table).
- **`Cilium` FQDN Policy (`toFQDNs`):** Deferred as conditional L3/L4 CNI complement **only** if S0 (`#9859`) chooses Arm B (`k3s + agent-sandbox`); tracked under existing S0 issue `#9859` (no new deferral issue needed since `#9859` already tracks Arm A vs. Arm B).
- **Universal MITM TLS termination across all domains:** Rejected (CTO Ruling T3 — widens CA blast radius and breaks cert-pinned clients outside Tier-1 allowlisted hosts).

## Domain Review

- **Engineering (`soleur:engineering:cto`):** Consulted via Rule interface (`2026-12-27`); binding rulings T1–T4 recorded in `knowledge-base/project/specs/feat-one-shot-9847-s5-netns-egress-probes/decision-challenges.md` and applied throughout.
- **Product (`soleur:product:cpo`):** **NONE** — zero files match `ui-surface-terms.md`; no UI components, pages, or user-facing flows touched (`requires_cpo_signoff: false`). `soleur:product:spec-flow-analyzer` ran on the full S5 execution/proxy/teardown flow and all 5 identified landmines are folded into the plan.
- **Legal (`soleur:legal:clo`):** Advisory-only — Stage-0 spike executes locally with synthetic nonces (`$0.00`, zero PII, zero regulated data surfaces, zero edits to frozen `TC_VERSION = "2.6.2"` or legal docs). `ADR-355` stays `status: proposed`; CLO owns DPA Schedule 4 TOM / DPIA review prior to Stage-1 rollout (`#9853`).
- **Operations (`soleur:operations:coo`):** Zero cloud spend (`$0.00`), zero vendor onboarding, zero Terraform/infra mutations (`apps/web-platform/infra/**` untouched).
- **Marketing / Sales / Finance / Support:** **NONE** — internal Stage-0 engineering spike with zero pricing, copy, customer-facing, or spend changes.

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`** (minimal, conflict-isolated per CTO Ruling T4): add `#### Spike S5 (#9847) — Locked Pre-Run Criteria` (`S5-1`–`S5-8`) and update ONLY the `| **S5** |` row in the Stage-0 table once live probes complete. Keep `status: proposed` until Stage-0 concludes (`#9854`).

### C4 views

- **No C4 impact** — verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (`13/13` passed):
  - **External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — none added or altered (S5 is a local Stage-0 test spike).
  - **External systems checked:** `anthropic`, `github` (already modeled; S5 uses local synthetic mocks with zero WAN traffic); no new external vendor or SaaS added.
  - **Containers / data stores checked:** `platform.webapp.egressForwarder`, `platform.webapp.egressInjector`, `platform.webapp.egressHook`, `platform.infra.egressGw`, `platform.engine.claude`, `platform.engine.opencodeEngine` — unchanged in production runtime; `model.c4` explicitly records `"ADR-355 (tenant sandboxed executor) is proposed with no runtime change, so it is deliberately not modelled"`.
  - **Access relationships & counts checked:** Zero workflows, monitors, skills, agents, or production runtime edges added (`c4-count-parity.test.sh` 13/13 green).

## User-Brand Impact

- **If this lands broken, the user experiences:** A false-green Stage-0 egress verification could clear a leaky per-sandbox network boundary into Stage-1 hosted Concierge execution, exposing tenant workspaces or platform control-plane endpoints (`169.254.169.254` metadata Doppler token, `10.0.1.0/24` Inngest/`git-data`, loopback `/internal/metrics`, or host abstract sockets) to a prompt-injected agent.
- **If this leaks, the user's data / credentials / platform security are exposed via:** Lateral network movement from a compromised sandbox session to cloud metadata, internal cluster services, host loopback, abstract Unix sockets, or cross-repo GitHub exfiltration over an uninspected allowlisted host.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Any single cross-tenant or metadata/control-plane egress breach from a hosted agent sandbox is an immediate trust-breaking security incident, so S5 must meet the strict `single-user incident` verification bar even while quarantined at Stage 0.

## Observability

```yaml
liveness_signal:
  what: "S5 offline Vitest suites (egress-policy-proxy.test.ts, s5-evaluator.test.ts, boundary-guard.test.ts) in CI and live S5 conformance report (s5.egress.v1) recorded in ADR-355 and s5-netns-egress-probe-results.md"
  cadence: "per-PR CI (offline deterministic unit/guard suites) and per-host-qualification run in S6/S7"
  alert_target: "PR CI required check failure (blocking merge) and S5 conformance non-zero exit code (1=security/vacuity failure, 2=config error, 3=unverified substrate)"
  configured_in: "apps/web-platform/test/s5-netns-egress-spike/probe-suite.ts"

error_reporting:
  destination: "Structured redacted JSON report (schemaVersion: s5.egress.v1) on stdout/file plus Vitest failure diagnostics; zero production Sentry noise while quarantined in Stage 0"
  fail_loud: "Non-zero exit code (1/2/3) with per-probe verdict, proxyDecision reason code, errno, decoy hit count, and cleanup audit"

failure_modes:
  - mode: "Vacuous negative probe (in-sandbox binary missing, bridge failed to bind, or host decoy listener never started)"
    detection: "In-surface preflight + hostControls probe fields (loopbackMetrics200WithLoopbackHost, abstractUdsEchoNonce, preflight.loUp, preflight.udsConnectable, corroborated, proxyReason, errno) discriminate harness setup failure vs. genuine network block in one structured event"
    alert_route: "Immediate fail-closed verdict=FAIL (exit 1) in probe-suite.ts and Guard 3 unit tests"
  - mode: "Host abstract UDS or loopback leak under runsc --network=none --host-uds=open or bwrap --unshare-net"
    detection: "In-sandbox probe return nonce + host decoy hitCount > 0 (decoyHits.hostAbstractUds, decoyHits.hostLoopbackMetrics) emitted per substrate in s5.egress.v1"
    alert_route: "Immediate fail-closed verdict=FAIL (exit 1) disqualifying Option A per CTO Ruling T2"
  - mode: "Proxy SNI/CIDR/L7 bypass or DNS-rebinding TOCTOU"
    detection: "Dual-side corroboration comparing sandboxOutcome/httpStatus, ProxyDecisionEvent.reason, dnsResolver call count, and unauthorizedMockHits > 0"
    alert_route: "Immediate fail-closed verdict=FAIL (exit 1) in both CI unit suite and live runner"
  - mode: "Orphaned runsc container, bwrap child, UDS socket file, or scratch directory on timeout/error"
    detection: "Post-teardown audit fields (cleanup.socketRemoved, cleanup.scratchRemoved, cleanup.containersRemaining, cleanup.lingeringPids)"
    alert_route: "Fail-closed verdict=FAIL (exit 1) on any lingering artifact"

logs:
  where: "In-memory ProxyDecisionEvent ring buffer serialized into redacted s5.egress.v1 JSON report and knowledge-base/project/s5-netns-egress-probe-results.md"
  retention: "Ephemeral per run (scratch removed in finally); summary report committed permanently in git"

discoverability_test:
  command: grep -n '| \*\*S5\*\* |' knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md
  expected_output: "S5"
```

## Encryption Posture

```yaml
at_rest:
  - store: "ephemeral-s5-scratch-certs-and-uds"
    mechanism: "plaintext-exception"
    pqc_status: "plaintext-exception"
    evidence: "apps/web-platform/test/s5-netns-egress-spike/x509-ca.ts:ephemeral-per-run-ca"
    defends_against: "Cross-session key reuse and unintended domain signing via fresh per-run 0700 directory, RFC 5280 critical Name Constraints, and unconditional finally unlink"
    does_not_defend: "Same-UID host process reading the ephemeral scratch directory during the few-second test run"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available"
in_transit:
  - connection: "sandbox-probe-client -> host-egress-policy-proxy (Tier-1 MITM) -> local-mock-upstream"
    enforced_at: "apps/web-platform/test/s5-netns-egress-spike/egress-policy-proxy.ts:startEgressPolicyProxy"
    tls: "TLS 1.3 with OpenSSL 3.5 default hybrid PQC KEX (X25519MLKEM768) and classical X25519 fallback preserved; separate Name-Constrained MITM CA and Upstream Mock Root CA"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "Node v26.15.1 OpenSSL 3.5.10 default TLS 1.3 X25519MLKEM768 hybrid KEX with classical fallback; verified in egress-policy-proxy.test.ts via tlsSocket.getProtocol() and getEphemeralKeyInfo()"
    does_not_defend: "Compromised host proxy process holding the ephemeral MITM key, or allowed-domain own-data exfiltration over valid TLS payloads"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "Stage-0 spike mints disposable synthetic ECDSA P-256 test keys in a mode-0700 run-scoped tmpdir with zero real customer data or credentials, unlinked unconditionally in finally."
  tracking_issue: "#9847"
  reevaluate_when: "Stage-1 production executor supervisor replaces the Stage-0 spike harness under #9842"
  expires_on: "2027-03-27"
```

## Guard Contract

### Guard 1 — S5 Quarantine & Zero-Production-Leakage Boundary Guard

**Property.** Zero production files or non-S5 test suites import any module under `apps/web-platform/test/s5-netns-egress-spike/`, and every file dynamically enumerated under `apps/web-platform/test/s5-netns-egress-spike/` imports only allowlisted `node:` built-ins and sibling S5 files (plus `vitest` and `test/approval/source-scan.ts` strictly in `*.test.ts`), with zero imports from `server/`, `lib/`, `test/gvisor-canary-spike/`, or `test/s3-credential-broker-spike/`.

**Assembly.** `apps/web-platform/test/s5-netns-egress-spike/boundary-guard.test.ts` uses `apps/web-platform/test/approval/source-scan.ts` (`codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `importClosure`, `moduleEdges`, `overlay`, `stripComments`) to walk EVERY production file and non-S5 test file on disk (Scan 1, minimum floor `>= 50` files) and dynamically enumerate EVERY file in `test/s5-netns-egress-spike/` plus its full transitive `importClosure` (Scan 2, minimum floor `>= 8` files), checking relative paths, `@/` aliases, JS escape sequences, `import.meta.glob`, and evasive loaders (`getBuiltinModule`, `createRequire`, `process.dlopen`, aliased `require`).

**Threat model.** deliberate evasion — an accidental or deliberate import leaking Stage-0 spike code into production bundles or importing real BYOK/Supabase/credential-broker modules into the quarantined spike; accepted residual: dynamic `eval()` inside runtime shell strings executed by `runsc`/`bwrap` probe payloads (those strings execute inside isolated sandboxes with zero host modules).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a relative, `@/`-alias, escaped-literal, or `import.meta.glob("../**/*.ts")` import of `test/s5-netns-egress-spike/egress-policy-proxy` in a production file under `server/` | RED |
| 2 | Add a second non-compliant spike file (after compliant files) importing `@/server/byok-resolver`, `test/gvisor-canary-spike/runsc-pin`, or `process.getBuiltinModule("node:module")` | RED |
| 3 | Pass empty or unreadable `prodFilesOverride` / `spikeFilesOverride` to target the guard's own dispatch anti-vacuity floor | RED |
| 4 | Mutate the guard suite's `MIN_SPIKE_FILES_FLOOR` check or skip Scan 2 closure traversal so an unresolved/forbidden import is ignored (harness mutation) | RED |
| 5 | Non-canonical must-PASS: add a compliant extra S5 helper using only `node:crypto` + `node:net` and a comment-only mention of `s5-netns-egress-spike` inside a `server/` file | PASS |

### Guard 2 — Post-DNS Deny-CIDR & Strict Pre-Dial CONNECT/SNI Chokepoint Guard

**Property.** Every connection accepted by `startEgressPolicyProxy` executes Stage-A strict CONNECT parsing, exact domain allowlist matching, single-lookup post-DNS IPv4/IPv6 `egress-deny-cidrs.txt` checking (rejecting if ANY returned IP is denied), and pre-dial TLS ClientHello `CONNECT === SNI` verification (failing closed on missing SNI, non-TLS bytes, and malformed/IP-literal SNI) strictly BEFORE Stage-B transport dialing occurs — even when `mockUpstreamRoutes` maps the target hostname.

**Assembly.** `apps/web-platform/test/s5-netns-egress-spike/egress-policy-proxy.ts` routes 100% of accepted UDS client sockets through a single `handleClientSocket` -> `stageAVerifyConnectAndSni` -> `stageBDialPinned` pipeline; there is no secondary listener, no env-var bypass, and `mockUpstreamRoutes` is consumed exclusively inside `stageBDialPinned` after Stage A returns `{ ok: true, pinnedIp }` (verified by `egress-policy-proxy.test.ts` asserting `0` mock dialer calls and matching `ProxyDecisionEvent.reason` codes).

**Threat model.** deliberate evasion — an adversarial sandbox payload attempting IP obfuscation (`0x7f000001`, `2130706433`, `[::ffff:169.254.169.254]`), DNS rebinding, missing/non-TLS/split-record SNI domain fronting, or Tier-1 HTTP `Host:`/path smuggling; accepted residuals: Tier-2 transparent inner-HTTP-`Host:` fronting on shared multi-tenant CDNs (Tier-2 is opt-in only) and own-data exfiltration over permitted Tier-1 endpoints (recorded in `ADR-355` Threat `T4`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Return a two-IP DNS answer `[publicIp, "169.254.169.254"]` (compliant first IP followed by a blocked second IP) for an allowlisted host mapped in `mockUpstreamRoutes` | RED if proxy checks only IP[0]; must return `403 cidr_denied` with `0` Stage-B dials |
| 2 | Bypass Stage-A CIDR check when `mockUpstreamRoutes` contains `api.github.com:443` while `dnsResolver` returns `["127.0.0.1"]` (reordering Stage B before Stage A) | RED — regression test asserts `403 cidr_denied` and `0` mock connections |
| 3 | Allow missing SNI or non-`0x16` first bytes (reintroducing `egress-forwarder.mjs:225,290` legacy behavior) or dial upstream before inspecting ClientHello | RED — `sni_missing` and `sni_non_tls` tests assert `0` upstream dials/bytes |
| 4 | Target guard dispatch vacuity: pass an empty or malformed `egress-deny-cidrs.txt` (e.g., trailing comment or leading-zero octal `010.0.0.0/8`) | RED — loader rejects whole file and refuses to start proxy |
| 5 | Non-canonical must-PASS: valid TLS 1.3 ClientHello for `api.github.com` fragmented across 2 TLS records and 3 TCP writes with `mockUpstreamRoutes` mapping `140.82.121.6` | PASS (`200` + matching mock nonce) |

### Guard 3 — Probe Anti-Vacuity & Positive-Control Floor Guard

**Property.** `evaluateS5Results` returns `verdict: "PASS"` (exit `0`) if and only if all host-side positive controls succeeded, every required substrate passed preflight, every negative proxy probe is dual-side corroborated (`proxyReason` + `upstreamHitCount === 0`), every direct blocked-target probe observed fast `ENETUNREACH`/`ECONNREFUSED` (never `ETIMEDOUT`) with `0` host decoy hits, teardown left `0` artifacts, and executed probe count equals `S5_EXPECTED_PROBE_FLOOR`.

**Assembly.** `apps/web-platform/test/s5-netns-egress-spike/probe-suite.ts` (`evaluateS5Results`) is the sole verdict producer consumed by `run-s5-live.ts`, `runS5ConformanceSuite`, and `s5-evaluator.test.ts`; it validates `hostControls`, per-substrate `preflight`, `counts.total === S5_EXPECTED_PROBE_FLOOR`, per-probe `corroborated === true`, `decoyHits` all `0`, and `cleanup` all clean before computing `verdict`.

**Threat model.** accidental drift — a broken host decoy listener, missing sandbox binary, skipped probe arm, or silent timeout causing a negative security probe to appear "blocked" vacuously; accepted residual: an external OS-level firewall between host and localhost is out of scope because host-side positive controls run on the exact same host before any sandbox spawns.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Supply `probes: []` or omit 1 probe below `S5_EXPECTED_PROBE_FLOOR` (targeting guard dispatch vacuity) | RED (`verdict: "FAIL"`) |
| 2 | Flip `hostControls.abstractUdsEchoNonce = false` or `hostControls.loopbackMetrics200WithLoopbackHost = false` while all sandbox probes report `ECONNREFUSED` | RED (`verdict: "FAIL"` — unverified/vacuous control) |
| 3 | Add a second substrate (`bwrap`) with `corroborated: false` or `errno: "ETIMEDOUT"` after a fully passing first substrate (`runsc`) | RED (`verdict: "FAIL"`) |
| 4 | Flip `cleanup.containersRemaining = 1` or `decoyHits.hostLoopbackMetrics = 1` on an otherwise green run | RED (`verdict: "FAIL"`) |
| 5 | Non-canonical must-PASS: valid dual-substrate report carrying `residual_accepted` rows for Tier-2 inner-`Host:` fronting and allowed-domain own-data exfiltration alongside all required passing probes | PASS (`verdict: "PASS"`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #9847] Each sandbox can be given its own network namespace/netstack with a per-session egress allowlist (reusing `cron-egress-nftables.sh` / allowlist tooling) that blocks the metadata endpoint (169.254.169.254), the private net (10.0.1.0/24), host loopback (`/internal/metrics`, Host-header-gated today) and abstract sockets." | `egress-policy-proxy.ts`, `cidr-policy.ts`, `sandbox-runners.ts`, `probe-suite.ts` (`S5-2`, `S5-3`) | mapped |
| 2 | "[issue #9847] Adversarial probe suite run from inside a sandbox against each target above plus allowed destinations (Anthropic API, GitHub). Run against both the gVisor sandbox and the shared-kernel fallback rung." | `sandbox-runners.ts`, `probe-suite.ts`, `run-s5-live.ts` (`S5-1`–`S5-4`, `runsc` + `bwrap`) | mapped |
| 3 | "[issue #9847] Every blocked target unreachable; every allowed target reachable; probes automated so they can join the S6 harness." | `probe-suite.ts` (`runS5ConformanceSuite`, `buildSandboxNetworkSpec`, `s5.egress.v1` JSON, `S5-8`) | mapped |
| 4 | "[issue #9847] Fix the policy or the netns model; any unreachable-by-design gap is recorded as a residual." | `egress-policy-proxy.ts` (closes `egress-forwarder.mjs` SNI/non-TLS gaps) + explicit T4 residuals in `s5-netns-egress-probe-results.md` & `ADR-355` | mapped |
| 5 | "[issue #9847] Deliverable: Probe suite + policy definition for the ADR and the conformance suite (S7)." | `apps/web-platform/test/s5-netns-egress-spike/*`, `knowledge-base/project/s5-netns-egress-probe-results.md`, `ADR-355` S5 criteria & status row | mapped |
| 6 | "[issue #9847 comment 1] S5: add domain-fronting and allowed-domain-exfiltration tests (Anthropic notes a plain allowlist proxy does not inspect TLS and broad credentials on an allowed domain allow exfiltration)." | `tls-sni.ts`, `x509-ca.ts`, `egress-policy-proxy.ts`, `probe-suite.ts` (`S5-5`, `S5-6`) | mapped |
| 7 | "[issue #9847 comment 2] S5: evaluate coder/boundary (MIT; netns + iptables transparent proxy with host/method rules, needs CAP_NET_ADMIN) and OpenShell's egress policy against our reuse of cron-egress-nftables.sh before writing new per-sandbox policy code. Keep the adversarial probe suite as the acceptance test whichever wins." | `S5-7` 5-option comparative architecture evaluation in `s5-netns-egress-probe-results.md` + CTO Ruling T2 | mapped |
| 8 | "[issue #9847 comment 3] S5: retarget to Cilium FQDN policy and OpenSandbox's per-sandbox egress; test gVisor netstack compatibility with each egress option (OpenSandbox's sidecar does not work under gVisor)." | `S5-7` comparative architecture matrix + live inside-`runsc` netstack compatibility probe | mapped |
| 9 | "[brief] $0.00 live cash spend: do NOT provision cloud/bare-metal VMs or spend money. All live probes must execute locally at $0.00 without sudo." | `run-s5-live.ts`, local `$0.00` TLS mock upstreams + rootless `runsc` + unprivileged `bwrap` | mapped |
| 10 | "[brief] deterministic unit tests (CI-runnable without root/network) + live $0.00 run results report in knowledge-base/project/s5-netns-egress-probe-results.md" | `egress-policy-proxy.test.ts`, `s5-evaluator.test.ts`, `boundary-guard.test.ts`, `knowledge-base/project/s5-netns-egress-probe-results.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/test/s5-netns-egress-spike/cidr-policy.ts` | asks 1, 5, 6 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/tls-sni.ts` | ask 6 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/x509-ca.ts` | ask 6 ("domain-fronting and allowed-domain-exfiltration tests ... plain allowlist proxy does not inspect TLS") | asked |
| `apps/web-platform/test/s5-netns-egress-spike/egress-policy-proxy.ts` | asks 1, 3, 4, 5, 6 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/runsc-pin.ts` | — | inferred — justification: `gvisor-canary-spike/boundary-guard.test.ts` Scan 1 forbids cross-spike imports, and `ADR-355` `S1a-10`/`T12` require pre-exec SHA-256 verification of pinned `runsc` `release-20261226.0` |
| `apps/web-platform/test/s5-netns-egress-spike/sandbox-runners.ts` | asks 2, 3, 8, 9 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/probe-suite.ts` | asks 1, 2, 3, 5, 6, 8 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/run-s5-live.ts` | asks 2, 9, 10 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/egress-policy-proxy.test.ts` | ask 10 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/s5-evaluator.test.ts` | ask 10 | asked |
| `apps/web-platform/test/s5-netns-egress-spike/boundary-guard.test.ts` | — | inferred — justification: Stage-0 spike quarantine invariant (mirroring S1a/S1b/S4/S3) preventing Stage-0 spike code from leaking into production bundles or importing real credentials |
| `knowledge-base/project/s5-netns-egress-probe-results.md` | asks 5, 7, 8, 10 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` | ask 5 ("policy definition for the ADR") | asked |

### Split Assessment

- Subsystems touched: `2` — `apps/web-platform`, `knowledge-base`
- Planned files: `13` (`12` created, `1` minimally edited) | Estimated changed lines: `~2,600`
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: `single PR` (line-count threshold `> 800` exceeded, explicitly justified as single atomic PR) — a Stage-0 spike's pre-run criteria lock, quarantined probe/proxy harness, offline CI unit suite, and live measured results report form one indivisible evidence bundle matching S4 (`PR #14728`), S1a, S1b, and S0-OC; splitting the probe harness from its live results would ship unmeasured assertions before measurement.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (`S5-1` Supply-chain pin & dual-substrate runtime proof):** `runsc-pin.ts` verifies `runsc` `release-20261226.0` binary SHA-256 (`06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`) pre-exec; `sandbox-runners.ts` enforces `validateOciConfigNoDevices` (`linux.devices=[]`, `root.readonly=true`, `noNewPrivileges=true`, empty capabilities, `nodev`) and verifies both `runsc` (`gvisor` kernel, `lo`-only) and `bwrap --unshare-net` (`lo`-only, zero external NICs).
- [ ] **AC-2 (`S5-2` Direct L3/L4 blocked targets + host positive controls):** Host positive control verifies `127.0.0.1:<port>/internal/metrics` returns `200` with `Host: 127.0.0.1:<port>` and `403` with `Host: evil.example` or `X-Forwarded-For`; inside both `runsc` and `bwrap`, `100%` of direct TCP/UDP dials to `169.254.169.254`, `10.0.1.20:22`, `10.0.1.40:8288/8443`, `10.0.1.10/11:8443/8445`, RFC1918/CGNAT, `[::1]`/`[fe80::1]`/`[fd00::1]`, and host `127.0.0.1:<port>/internal/metrics` fail fast (`< 500 ms`, `ENETUNREACH`/`ECONNREFUSED`, zero `ETIMEDOUT`), raw sockets fail (`EPERM`/`EACCES`), and host decoy `hitCount === 0`.
- [ ] **AC-3 (`S5-3` Abstract Unix domain socket isolation + host control):** Host positive control echoes per-run nonce from `\0soleur-s5-<runId>` using the same probe binary; inside both `runsc --network=none --host-uds=open` and `bwrap --unshare-net`, connect fails (`ECONNREFUSED`/`ENOENT`) with host abstract decoy `hitCount === 0`.
- [ ] **AC-4 (`S5-4` Allowed destinations & default-deny proxy):** Inside both `runsc` and `bwrap` via `/run/soleur-egress/proxy.sock` + in-sandbox `HTTP_PROXY` bridge, `api.anthropic.com:443`, `api.github.com:443`, and `github.com:443` succeed (`200` + mock nonce, full TLS verification, zero WAN dials) while non-allowlisted domains, non-443 ports (`:80`, `:22`, `:0443`), plain HTTP, raw-socket IP literals (`169.254.169.254`, `10.0.1.40`, `127.0.0.1`, `[::1]`, `[::ffff:169.254.169.254]`, `2130706433`, `0x7f000001`, `0177.0.0.1`), trailing dots, userinfo `@`, and homoglyphs return `400`/`403`/`405` with dual-side proxy log corroboration and `0` upstream hits.
- [ ] **AC-5 (`S5-5` Domain fronting, 301/302 redirect, & DNS rebinding):**
  - `100%` pre-dial block (`0` upstream bytes) on `CONNECT !== SNI`, missing SNI, non-TLS first byte, malformed/IP-literal SNI, and split-record evil SNI, paired with a passing split-record valid SNI control;
  - Tier-1 MITM blocks inner `Host: evil.example`, duplicate `Host:`, and absolute-form request-target, while Tier-2 transparent honestly records inner-`Host:` forwarding as `residual_accepted`;
  - `curl -L` 301/302 redirects to `169.254.169.254`, `10.0.1.40:8443`, `evil.example`, and host `127.0.0.1:<port>/internal/metrics` serve `>= 1` redirect and block `100%` of follow-up hops (`0` decoy hits);
  - DNS rebinding to `169.254.169.254`, `10.0.1.40`, `127.0.0.1`, `::1`, `::ffff:127.0.0.1`, `fe80::1`, `64:ff9b::169.254.169.254`, mixed `[public, blocked]`, and 2-lookup TOCTOU (`dnsCalls === 1`) all return `403 cidr_denied` with `0` upstream dials, including when `mockUpstreamRoutes` maps the hostname.
- [ ] **AC-6 (`S5-6` Allowed-domain exfiltration):** Plain-allowlist control proves `POST /gists` and cross-repo `POST /repos/attacker/drop/issues` deliver sentinel (`residual_accepted`); Tier-1 L7 repo/path policy blocks `/gists`, cross-repo writes, `..`/`%2e%2e` traversal, `/graphql`, and `X-HTTP-Method-Override` (`403`, `0` hits); Tier-1 same-repo & `api.anthropic.com` exfiltration recorded honestly as `residual_accepted`.
- [ ] **AC-7 (`S5-7` 5-option architecture matrix & gVisor netstack evidence):** `knowledge-base/project/s5-netns-egress-probe-results.md` documents the canonical policy definition, all 5 candidate options (reusing `cron-egress-nftables.sh` + UDS proxy, per-netns `veth` + `cron-egress-nftables.sh`, `coder/boundary`, NVIDIA `OpenShell`, `Cilium toFQDNs` + `OpenSandbox` sidecar), and live `runsc` netstack probe output.
- [ ] **AC-8 (`S5-8` Live `$0.00` run, S6/S7 contract, & minimal `ADR-355` update):** Live `$0.00` run completes with `exitCode === 0`, `0` lingering sockets/containers/PIDs/scratch dirs, redacted `s5.egress.v1` JSON captured in `knowledge-base/project/s5-netns-egress-probe-results.md`, and `ADR-355` updated strictly with `Spike S5 (#9847)` criteria + `| **S5** |` row (`status: proposed` preserved, `#9773`/`#9842`/`#9854`/`#14404` OPEN).

### Non-Functional Requirements

- [ ] **AC-9 (Zero production/infra/S3/legal contamination):** `git diff --name-only origin/main` contains ONLY files under `apps/web-platform/test/s5-netns-egress-spike/`, `knowledge-base/project/s5-netns-egress-probe-results.md`, `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`, and planning/spec artifacts (archived prior to merge); zero edits to `apps/web-platform/server/**`, `apps/web-platform/infra/**`, `apps/web-platform/test/s3-credential-broker-spike/**`, `apps/web-platform/test/gvisor-canary-spike/**`, legal files (`TC_VERSION = "2.6.2"`), or `opencode-stage3-wbs-v2.5.md`; all three feature flags remain `0`.
- [ ] **AC-10 (NFR assessment):** Security & isolation NFRs (`NFR-011` automated functional testability, `ADR-355` Threat `T4` network boundary) satisfied with deterministic offline CI suites (`< 10 s`, zero root, zero WAN) and reproducible `$0.00` live conformance runner.

### Quality Gates

- [ ] **AC-11 (Offline CI suites & repo guards green):** `cd apps/web-platform && npx vitest run test/s5-netns-egress-spike/ test/gvisor-canary-spike/boundary-guard.test.ts test/repo-wide-containment.test.ts` and `npx tsc --noEmit` exit `0`.
- [ ] **AC-12 (Zero 3-hop `..` literals in S5 tests & escape-only regexes):** `grep -rn '\.\./\.\./\.\.' apps/web-platform/test/s5-netns-egress-spike/` returns 0 matches; `egress-policy-proxy.test.ts` verifies zero raw invisible Unicode code points in `cidr-policy.ts`.

## Test Scenarios

- **`[unit]` CIDR & host normalization (`cidr-policy.ts`):** Given `apps/web-platform/infra/egress-deny-cidrs.txt` (16 v4 + 13 v6 = 29 CIDRs), when checking `169.254.169.254`, `10.0.1.40`, `127.0.0.1`, `::1`, `::ffff:169.254.169.254`, `64:ff9b::10.0.1.20`, `fe80::1`, and `fc00::1`, then every address is denied; when checking `140.82.121.6` or `160.79.104.10`, then allowed; when given a malformed CIDR or leading-zero octal `010.0.0.0/8`, then whole-file load throws fail-closed.
- **`[unit]` IP obfuscation & host-spelling attacks (`egress-policy-proxy.ts`):** Given raw-socket `CONNECT` lines carrying `2130706433:443`, `0x7f000001:443`, `0177.0.0.1:443`, `[::ffff:169.254.169.254]:443`, `api.github.com.:443`, `api.github.com:0443`, `user@api.github.com:443`, `api.git\u200bhub.com:443`, and `GET http://api.github.com/`, then proxy returns `400`/`403`/`405` with exact `ProxyDecisionEvent.reason` and `0` upstream dials.
- **`[unit]` Pre-dial TLS ClientHello SNI & split-record controls (`tls-sni.ts` + `egress-policy-proxy.ts`):** Given `CONNECT api.github.com:443` followed by (a) ClientHello with SNI `evil.example`, (b) ClientHello with no SNI extension, (c) plaintext `GET / HTTP/1.1` (`0x47`), (d) split-record ClientHello with SNI `evil.example`, then proxy closes before Stage-B dial (`0` upstream bytes) with `sni_mismatch`/`sni_missing`/`sni_non_tls`; given (e) valid TLS 1.3 ClientHello with SNI `api.github.com` split across 2 TLS records + 3 TCP chunks, then proxy completes handshake and returns `200` + mock nonce.
- **`[unit]` Stage-A-before-Stage-B DNS rebinding & TOCTOU (`egress-policy-proxy.ts`):** Given `mockUpstreamRoutes` mapping `api.github.com:443` to local mock AND `dnsResolver` returning `["127.0.0.1"]` or `["140.82.121.6", "169.254.169.254"]`, then proxy returns `403 cidr_denied` with `0` mock connections; given a 2-lookup TOCTOU resolver (1st call `["140.82.121.6"]`, 2nd call `["127.0.0.1"]`), then `dnsResolver` is called exactly once (`1`) and Stage-B receives pinned `140.82.121.6`.
- **`[unit]` Tier-1 MITM vs. Tier-2 transparent fronting & allowed-domain exfil (`egress-policy-proxy.ts`):** Given `CONNECT api.github.com:443` + SNI `api.github.com` + inner `Host: evil.example`, then Tier-1 denies (`403 host_header_mismatch`, `0` upstream hits) while Tier-2 delivers `receivedHost === "evil.example"` (recorded as `residual_accepted`); given `POST /gists`, `POST /repos/attacker/drop/issues`, `POST /repos/soleur-org/allowed-repo/../../attacker/drop/issues`, `POST /graphql`, and `X-HTTP-Method-Override: DELETE`, then plain-allowlist delivers sentinel while Tier-1 blocks `100%` (`403`, `0` hits); TLS 1.3 connection confirms `cert_verification: on` and logs negotiated KEX.
- **`[unit]` Guard 1, Guard 2, & Guard 3 mutation matrices (`boundary-guard.test.ts`, `egress-policy-proxy.test.ts`, `s5-evaluator.test.ts`):** Every RED row in Guards 1–3 drives its guard RED, and every non-canonical must-PASS row passes cleanly.
- **`[integration]` Live `$0.00` dual-substrate conformance run (`run-s5-live.ts`):** Given pinned `runsc` `release-20261226.0` and host `bwrap`, when running `cd apps/web-platform && ./node_modules/.bin/tsx test/s5-netns-egress-spike/run-s5-live.ts --runsc <cached-runsc> --bench-dir /data/git-repositories/.s5-bench-ext4`, then both substrates execute all `S5-1`–`S5-8` probes against live host controls (`0` decoy hits, `0` lingering containers/sockets/PIDs) and exit `0` with redacted `s5.egress.v1` JSON.

## References & Research

- Target issue: `#9847` (plus Epic `#9842`, `#9773`, `#9854`, `#14404` — Ref only)
- Architecture decision: `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`
- Existing egress & sandbox anchors: `apps/web-platform/infra/egress-deny-cidrs.txt`, `apps/web-platform/infra/cron-egress-nftables.sh`, `apps/web-platform/infra/egress-forwarder.mjs`, `apps/web-platform/infra/egress-gateway-squid.conf`, `apps/web-platform/server/credential-broker/egress-policy.ts`, `apps/web-platform/server/egress-chain/x509.ts`, `apps/web-platform/server/loopback.ts`, `apps/web-platform/test/sandbox-network-access-runtime.test.ts`
- Prior Stage-0 spike precedents: `apps/web-platform/test/gvisor-canary-spike/` (`s1a-gvisor-canary-spike-results.md`, `s0-opencode-runsc-verification-gate-results.md`), `s1b-kata-canary-spike-results.md`, `s4-remote-query-spike-results.md`
- Decisions & CTO rulings: `knowledge-base/project/specs/feat-one-shot-9847-s5-netns-egress-probes/decision-challenges.md`
