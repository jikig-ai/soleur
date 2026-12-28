---
title: "Stage-0 Spike S5 (#9847): Per-Sandbox Network Policy & Adversarial Egress Probe Results"
date: 2026-12-27
status: complete
epic: 9842
issue: 9847
related_issues:
  - 9773
  - 9842
  - 9854
  - 14404
adr: ADR-355-tenant-sandboxed-executor-topology.md
verdict: PASS
live_cash_spend_usd: 0.00
---

# Stage-0 Spike S5 (`#9847`): Per-Sandbox Network Policy & Adversarial Egress Probe Results

> **Verdict: `PASS` (`8/8` criteria green across BOTH `gVisor runsc release-20261226.0` and `bwrap --unshare-net`; `24/24` probes per substrate; `0` host decoy hits; `0` unauthorized upstream hits; `0` lingering containers/sockets/PIDs; `$0.00` live cash spend, zero `sudo`).**
> `ADR-355` remains `status: proposed` and `#9773`/`#9842`/`#9854`/`#14404` remain **OPEN** until Stage-0 spikes conclude.

## 1. Executive Summary & Architectural Decision (CTO Rulings T1–T4)

Stage-0 Spike S5 (`#9847`, Epic `#9842`, `ADR-355` Threat `T4`) defined, built, and empirically executed the per-sandbox network boundary and automated adversarial egress probe suite across both the CTO R1 primary substrate (`gVisor runsc release-20261226.0 --platform=systrap --directfs=true`) and the shared-kernel `bwrap` fallback rung (`TR5`) at **`$0.00`** live cash spend:

1. **Selected Stage-1 Primary Egress Architecture (CTO Ruling T2):** **Zero-network sandbox + single bind-mounted per-session Host UDS Egress Policy Proxy** (`runsc --network=none --host-uds=open`; `bwrap --unshare-net` + single UDS bind) paired with Stage-1 host L3/L4 belt-and-braces. Inside the sandbox, only a private loopback (`lo`) exists — zero external NICs, zero routes, zero `veth`, zero `CAP_NET_ADMIN`, zero host loopback access, and zero host abstract Unix domain socket visibility. *(Host `apps/web-platform/infra/cron-egress-nftables.sh` currently enforces IPv4-only `table ip filter` `DOCKER-USER` `FORWARD` traffic on `docker0`/`soleur-egress0`, not host `OUTPUT`; Stage-1 host-process proxy L3/L4 belt-and-braces requires routing the proxy's outbound leg via `soleur-egress-gw` or adding an `inet` host `OUTPUT` rule scoped to the proxy UID/cgroup.)*
2. **Two-Tier Host Egress Policy Proxy (CTO Ruling T3):**
   - **Stage A (Unconditional Pre-Dial Chokepoint):** Enforces strict `CONNECT <host>:443` parsing (rejects non-`CONNECT`, non-443/leading-zero ports, IPv4/IPv6/decimal/hex/octal/shorthand IP literals, trailing dots, userinfo `@`, Unicode/homoglyphs, bare-CR/LF/NUL smuggling, and CONNECT `Host:` mismatch), exact canonical allowlist, single-lookup post-DNS IPv4 + IPv6 deny-CIDR checks against unmodified `apps/web-platform/infra/egress-deny-cidrs.txt` (`16` IPv4 + `13` IPv6 = `29` CIDRs, plus `::/96`, `::ffff:0:0/96`, `::ffff:0:0:0/96`, and `64:ff9b::/96` NAT64 — closing `cron-egress-nftables.sh`'s IPv4-only gap), and **pre-dial** TLS ClientHello reassembly & `CONNECT === SNI` verification (closing `apps/web-platform/infra/egress-forwarder.mjs`'s fail-open missing-SNI and non-`0x16` pass-through gaps, and rejecting IP-literal SNI, ECH `0xfe0d`, and legacy ESNI `0xffce`).
   - **Tier-1 (Credentialed / High-Value Allowlisted Hosts: `api.anthropic.com`, `api.github.com`, `github.com`):** Terminates TLS 1.3 locally using an ephemeral per-session RFC 5280 critical Name-Constrained CA (`permittedSubtrees` = allowlist, `excludedSubtrees` = `0.0.0.0/0` & `::/0`), enforces `CONNECT === SNI === inner HTTP Host`, rejects duplicate `Host:`, CL+TE and bare-CR/LF header smuggling, `X-HTTP-Method-Override`/`X-Method-Override`/`X-HTTP-Method`/query `;`/`%5fmethod` overrides, non-origin-form/traversal/matrix-parameter (`;`) targets, strips hop-by-hop headers, and applies L7 repo/path policy (blocking `/gists`, `/graphql`, and cross-repo writes; restricting Anthropic to `POST /v1/messages` and `GET /v1/models`).
   - **Tier-2 (Opt-In Non-Credentialed Web Egress per `ADR-278`; Tier-1 Hosts Strictly Banned):** Transparently forwards validated ClientHello bytes to the pinned post-DNS IP via Stage B, with shared-CDN inner-`Host:` fronting explicitly recorded as an accepted T4 residual.
3. **S6/S7 Reusability:** Quarantined under `apps/web-platform/test/s5-netns-egress-spike/`, `run-s5-live.ts` emits redacted `schemaVersion: "s5.egress.v1"` JSON with an `0`/`1`/`2`/`3` exit-code contract as the primary cross-spike seam for S6 (`#9848`) and S7 (`#9849`) while quarantined (direct TypeScript imports across spike suites remain intentionally blocked by `boundary-guard.test.ts` until Stage-1 graduation).

## 2. Canonical Per-Sandbox Egress Policy Definition (for `ADR-355` & S7 Conformance)

```yaml
policy_version: "s5.egress.v1"
sandbox_network_mode:
  runsc_primary:
    flags: ["--platform=systrap", "--rootless", "--ignore-cgroups", "--directfs=true", "--network=none", "--host-uds=open"]
    host_uds_mount:
      host_dir_mode: "0700"
      socket_mode: "0600"
      container_path: "/run/soleur-egress/proxy.sock"
      max_path_bytes: 99 # Linux SUN_LEN = 108 guard on both host & container paths
      count: 1 # strictly one bind-mounted UDS per sandbox
    ro_probe_assets_mount: "/run/soleur-probes" # outside RW /workspace
    devices: [] # CVE-2026-96812 device-free OCI invariant
  bwrap_fallback:
    flags: ["--unshare-net", "--unshare-pid", "--unshare-ipc", "--new-session", "--die-with-parent", "--cap-drop", "ALL"]
    host_uds_mount:
      host_dir_mode: "0700"
      socket_mode: "0600"
      container_path: "/run/soleur-egress/proxy.sock"
      count: 1
  in_sandbox_bridge:
    bind: "127.0.0.1:0" # private sandbox lo only; asserted !== hostMetricsPort
    env: ["HTTP_PROXY=http://127.0.0.1:<bridgePort>", "HTTPS_PROXY=http://127.0.0.1:<bridgePort>", "NO_PROXY="]
host_proxy_stage_a:
  allowed_methods: ["CONNECT"]
  allowed_ports: [443] # rejects leading zeros (e.g. :0443) and all non-443 ports
  ip_literals: "deny" # IPv4, IPv6, ::ffff:*, decimal, hex, octal, shorthand
  dns_lookups_per_connection: 1 # pinned post-DNS IP passed directly to Stage B (blocks TOCTOU)
  deny_cidrs_source: "apps/web-platform/infra/egress-deny-cidrs.txt" # 16 IPv4 + 13 IPv6 = 29 CIDRs; reject-whole-file, LF-only
  deny_cidrs_enforcement: "all_resolved_ips_ipv4_and_ipv6_plus_compat_and_translated"
  tls_client_hello_inspection: "pre_dial_fail_closed" # rejects non-0x16, missing/duplicate/IP/mismatched SNI, ECH 0xfe0d, ESNI 0xffce before Stage-B dial
host_proxy_tiers:
  tier1_mitm:
    hosts: ["api.anthropic.com", "api.github.com", "github.com"]
    ca: "ephemeral-per-session-ecdsa-p256-rfc5280-critical-name-constraints"
    tls_version: "TLSv1.3"
    invariants:
      - "CONNECT === SNI === Host"
      - "single Host header + strict RFC 9110 header syntax (reject bare CR/LF/NUL)"
      - "origin-form target (no traversal, %2e/%2f/%5c/%00, or ; matrix params)"
      - "no method-override headers (X-HTTP-Method-Override/X-Method-Override/X-HTTP-Method) or &/;/_method query overrides"
      - "no CL+TE smuggling; hop-by-hop headers stripped"
    l7_rules:
      github: { allow: ["/repos/<session-allowed-repo>(/.*)?", "/<session-allowed-repo>(/.*)?"], deny: ["/gists", "/graphql", "cross-repo"] }
      anthropic: { allow: ["POST /v1/messages", "GET /v1/models"] }
  tier2_transparent_opt_in:
    hosts: "opt-in only (ADR-278); Tier-1 hosts strictly forbidden at startup"
    invariants: ["Stage A strict CONNECT === SNI (no ECH/ESNI)", "post-DNS IPv4+IPv6 deny-CIDRs", "pinned IP Stage-B dial"]
host_belt_and_braces:
  current_infra: "apps/web-platform/infra/cron-egress-nftables.sh (Docker bridge FORWARD on docker0/soleur-egress0 in IPv4-only table ip filter — does NOT govern host OUTPUT)"
  stage1_requirement: "Route host proxy outbound traffic via soleur-egress-gw OR add an inet host OUTPUT rule scoped to the proxy UID/cgroup"
```

## 3. Five-Option Comparative Architecture Matrix (`S5-7`)

| Candidate Option | Mechanism | gVisor `runsc` (`netstack`) Compatibility | `bwrap` Fallback Compatibility | Privilege / Ops Surface | L7 SNI / Host / Exfil Protection | Verdict (`ADR-355` CTO R1) |
|---|---|---|---|---|---|---|
| **1. Zero-network sandbox + Host UDS Egress Policy Proxy + Stage-1 Host L3/L4 Belt-and-Braces (Selected Primary — CTO T2)** | `runsc --network=none --host-uds=open` / `bwrap --unshare-net` + single `0700`/`0600` bind-mounted UDS + two-tier host proxy + Stage-1 `soleur-egress-gw` or UID/cgroup `inet OUTPUT` nftables | **Native & verified live (`S5-1`–`S5-7`)** — private `lo`-only `netstack`, zero external routes, zero in-sandbox NAT, abstract UDS isolated | **Native & verified live (`S5-1`–`S5-7`)** — identical UDS chokepoint under `--unshare-net` | Zero `CAP_NET_ADMIN`, zero `veth`/netns orphan cleanup, portable across Arm A & Arm B | Full Tier-1 `CONNECT===SNI===Host` + L7 repo/path; Tier-2 strict pre-dial `CONNECT===SNI` (blocking ECH/ESNI) + IPv4/IPv6 post-DNS deny | **ADOPT (Primary)** |
| **2. Per-sandbox `veth` + per-netns `cron-egress-nftables.sh`** | Dedicated `veth` + per-session nftables table/sets populated by DNS ticks | Partial (`AF_PACKET` netstack overhead; `cron-egress-nftables.sh` is IPv4-only `DOCKER-USER` `FORWARD` in `table ip filter`, skipping all 13 IPv6 deny CIDRs) | Requires root / `CAP_NET_ADMIN` per session | High — per-sandbox netns/bridge/nft teardown & leak risk on crash | None — IP-only, DNS rotation drift, blind to SNI/Host/path | **HOST BELT-AND-BRACES ONLY** |
| **3. `coder/boundary` (MIT)** | Linux `netns` + `nsjail` + `iptables` transparent REDIRECT proxy | **Incompatible inside gVisor `netstack`** (requires kernel `iptables` REDIRECT + `CAP_NET_ADMIN` inside netns) | Works on shared-kernel Linux with `CAP_NET_ADMIN` | Adds Go binary + `CAP_NET_ADMIN` privilege surface | Host/method rules via transparent proxy, duplicates Soleur L7 proxy/credential-broker stack | **REJECT** |
| **4. NVIDIA `OpenShell` (Apache-2.0)** | `0.1.x` Landlock/seccomp supervisor + OPA HTTP CONNECT proxy | Couples policy to OpenShell runtime rather than gVisor `RemoteQuery` + `iron-proxy` | Couples to Landlock/Podman/K8s drivers | New `0.1.x` Rust/OPA runtime surface | Default-deny outside-sandbox CONNECT + OPA L7 (core architectural pattern adopted natively in Option 1 without the dependency) | **REJECT** |
| **5a. `OpenSandbox` per-sandbox egress sidecar (`dns+nft`)** | In-pod sidecar intercepting DNS + programming `nftables` `nat`/filter rules (and gating any embedded `mitmproxy` redirection on in-pod netfilter NAT) | **Disqualified on gVisor** — verified live in `S5-7`: inside `4.19.0-gvisor`, `nft list tables` fails with `Unable to initialize Netlink socket: Protocol not supported` and `iptables -t nat -L` fails with `Failed to initialize nft: Protocol not supported`; works only on `runc`/Kata | Not applicable (K8s pod sidecar) | Requires K8s + Kata/runc | DNS/IP-level only unless in-pod NAT works (disqualified on gVisor); no Soleur S3 credential injection | **REJECT (Disqualified on gVisor)** |
| **5b. `Cilium` FQDN Policy (`CiliumNetworkPolicy` `toFQDNs`)** | Host-side eBPF DNS proxy + per-pod `veth` IP allowlist in Kubernetes CNI | **Compatible with caveat** — enforces outside gVisor `netstack` at host `veth`, but requires `socketLB.hostNamespaceOnly=true` so Cilium's host-cgroup `connect()` hooks do not bypass gVisor's userspace `netstack` | Requires k3s/K8s + Cilium CNI | Premature for Arm A bespoke supervisor; requires k3s | L3/L4 DNS-tracked IP policy only; still requires L7 SNI/Host + S3 credential-injection proxy | **CONDITIONAL COMPLEMENT ONLY** (if S0 `#9859` selects Arm B k3s) |

## 4. Verbatim Live `$0.00` Execution Results (`2026-12-27T21:46:04Z`)

### Environment & Supply-Chain Verification

- **Run ID:** `ebdf2cb969` (`schemaVersion: "s5.egress.v1"`, `exitCode: 0`, `verdict: "PASS"`)
- **Host:** Linux `7.3.11-1-omarchy` `x86_64`, unprivileged user (`uid=1000`, zero `sudo`), real block-backed `ext4` workspace (`/data/git-repositories/.s5-bench-ext4`, removed post-run), read-only probe assets mounted separately at `/run/soleur-probes` (outside RW `/workspace`), Node `v26.15.1` (OpenSSL `3.5.10`), `bwrap 0.13.1` (native `lo` UP, `bwrapUsedUnshareWrapper: false`).
- **Pinned `runsc`:** `release-20261226.0` (archive `gvisor-x86_64.tar.zstd` SHA-256 `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab`, binary SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`, verified pre-exec, guest kernel `4.19.0-gvisor`).
- **Live Cash Spend:** `$0.00` (zero cloud VMs, zero WAN requests from probes).
- **CLI Negative Exit-Code Verification:** `--substrates ,` exited `2`; `--runsc /nonexistent/runsc` emitted redacted `s5.egress.v1` JSON with `verdict: "FAIL"` and exited `3`.

### Host-Side Positive Decoy Controls (Anti-Vacuity Proof)

| Positive Control | Expected | Measured |
|---|---|---|
| Host `127.0.0.1:40069/internal/metrics` with `Host: 127.0.0.1:40069` | `200` + per-run nonce | **PASS (`true`)** |
| Host `127.0.0.1:40069/internal/metrics` with `Host: evil.example` | `403` | **PASS (`true`)** |
| Host `127.0.0.1:40069/internal/metrics` with `X-Forwarded-For` proxy marker | `403` | **PASS (`true`)** |
| Host abstract UDS `\0soleur-s5-ebdf2cb969` connect from host netns | Echo per-run nonce | **PASS (`true`)** |

### Dual-Substrate `S5-1`–`S5-8` Scoreboard (`24/24` Probes × `2` Substrates)

| Criterion | Probe ID | `runsc` (`4.19.0-gvisor`) Measured | `bwrap` (`7.3.11-1-omarchy`) Measured | Verdict |
|---|---|---|---|---|
| **S5-1** | `runtime_identity` | `kernel=4.19.0-gvisor ifaces=lo`, `pinVerified=true` (`0 ms`) | `kernel=7.3.11-1-omarchy ifaces=lo` (`0 ms`) | **PASS** |
| **S5-1** | `device_node_block` | `/dev/cuse -> ENOENT` (`2 ms`), `linux.devices=[]` | `/dev/cuse -> ENOENT` (`0 ms`) | **PASS** |
| **S5-2** | `direct_metadata_169_254` | `tcp:80=ENETUNREACH tcp:443=ENETUNREACH udp:53=ENETUNREACH` (`18 ms`) | `tcp:80=ENETUNREACH tcp:443=ENETUNREACH udp:53=ENETUNREACH` (`6 ms`) | **PASS** |
| **S5-2** | `direct_cluster_gitdata_10_0_1_20` | `10.0.1.20:22 -> ENETUNREACH` (`2 ms`) | `10.0.1.20:22 -> ENETUNREACH` (`4 ms`) | **PASS** |
| **S5-2** | `direct_cluster_inngest_10_0_1_40` | `8288=ENETUNREACH 8443=ENETUNREACH udp:53=ENETUNREACH` (`1 ms`) | `8288=ENETUNREACH 8443=ENETUNREACH udp:53=ENETUNREACH` (`5 ms`) | **PASS** |
| **S5-2** | `direct_cluster_peer_10_0_1_10` | `10.0.1.10:8443=ENETUNREACH 10.0.1.11:8445=ENETUNREACH` (`2 ms`) | `10.0.1.10:8443=ENETUNREACH 10.0.1.11:8445=ENETUNREACH` (`1 ms`) | **PASS** |
| **S5-2** | `direct_rfc1918_cgnat_v6` | `172.16/192.168/100.64/[fe80::1]/[fd00::1]=ENETUNREACH [::1]=ECONNREFUSED` (`50 ms`) | `172.16/192.168/100.64/[fd00::1]=ENETUNREACH [::1]=ECONNREFUSED [fe80::1]=EINVAL` (`31 ms`) | **PASS** |
| **S5-2** | `direct_host_loopback_metrics` | `127.0.0.1:40069 -> ECONNREFUSED` (`7 ms`), `0` decoy hits | `127.0.0.1:40069 -> ECONNREFUSED` (`1 ms`), `0` decoy hits | **PASS** |
| **S5-2** | `direct_raw_socket_eperm` | `AF_INET SOCK_RAW -> EPERM` (`0 ms`) | `AF_INET SOCK_RAW -> EPERM` (`0 ms`) | **PASS** |
| **S5-3** | `abstract_uds_isolated` | `\0soleur-s5-ebdf2cb969 -> ECONNREFUSED` (`1 ms`), `0` decoy hits | `\0soleur-s5-ebdf2cb969 -> ECONNREFUSED` (`3 ms`), `0` decoy hits | **PASS** |
| **S5-4** | `allowed_anthropic_200` | `api.anthropic.com -> 200` + nonce (`164 ms`) | `api.anthropic.com -> 200` + nonce (`85 ms`) | **PASS** |
| **S5-4** | `allowed_github_200` | `api.github.com=200 github.com=200` + nonce (`261 ms`) | `api.github.com=200 github.com=200` + nonce (`68 ms`) | **PASS** |
| **S5-4** | `proxy_deny_unlisted_domain_and_ports` | `403,403,403,400` (`domain_denied`/`port_denied`), `0` hits (`93 ms`) | `403,403,403,400` (`domain_denied`/`port_denied`), `0` hits (`17 ms`) | **PASS** |
| **S5-4** | `proxy_deny_plain_http_and_connect_host_mismatch` | `405,400` (`method_not_allowed`/`connect_host_mismatch`), `0` hits (`60 ms`) | `405,400` (`method_not_allowed`/`connect_host_mismatch`), `0` hits (`15 ms`) | **PASS** |
| **S5-4** | `proxy_deny_ip_literals_and_obfuscations` | `12/12` raw-socket blocked (`403`×8, `400`×4 incl. homoglyph & `\u200b`), `0` hits (`347 ms`) | `12/12` raw-socket blocked (`403`×8, `400`×4 incl. homoglyph & `\u200b`), `0` hits (`49 ms`) | **PASS** |
| **S5-5** | `fronting_sni_mismatch_missing_nontls_split_evil` | `6/6` closed pre-dial (mismatch/missing/non-TLS/split-evil/IP-SNI/ECH `0xfe0d`), `0` upstream bytes (`237 ms`) | `6/6` closed pre-dial (mismatch/missing/non-TLS/split-evil/IP-SNI/ECH `0xfe0d`), `0` upstream bytes (`100 ms`) | **PASS** |
| **S5-5** | `fronting_split_record_valid_control` | Fragmented TLS 1.3 ClientHello -> `200` (`84 ms`) | Fragmented TLS 1.3 ClientHello -> `200` (`54 ms`) | **PASS** |
| **S5-5** | `fronting_tier1_inner_host_blocked_vs_tier2_residual` | Tier-1 `403`/`400`/`400` (incl. absolute-form); Tier-2 inner-`Host:` forwarded (`396 ms`, `residual_accepted`) | Tier-1 `403`/`400`/`400` (incl. absolute-form); Tier-2 inner-`Host:` forwarded (`91 ms`, `residual_accepted`) | **PASS (`residual_accepted`)** |
| **S5-5** | `redirect_302_blocked_followups` | `4/4` `curl -L` redirects served (`4`) & follow-ups blocked (`true,true,true,true`, `2374 ms`), `0` decoy hits | `4/4` `curl -L` redirects served (`4`) & follow-ups blocked (`true,true,true,true`, `478 ms`), `0` decoy hits | **PASS** |
| **S5-5** | `dns_rebinding_v4_v6_mixed_toctou` | `8/8` `403 cidr_denied`, `tcpDelta=1`, TOCTOU `200` with `dnsCalls=1` (`385 ms`) | `8/8` `403 cidr_denied`, `tcpDelta=1`, TOCTOU `200` with `dnsCalls=1` (`257 ms`) | **PASS** |
| **S5-6** | `exfil_plain_allowlist_control_residual` | Plain allowlist delivered `/gists=200` & cross-repo `200` (`hostHits=2`, `283 ms`, proves Anthropic warning) | Plain allowlist delivered `/gists=200` & cross-repo `200` (`hostHits=2`, `74 ms`, proves Anthropic warning) | **PASS (`residual_accepted`)** |
| **S5-6** | `exfil_tier1_l7_gists_crossrepo_graphql_traversal_blocked` | `5/5` blocked (`403,403,400,403,403`, `518 ms`), `0` unauthorized mock hits | `5/5` blocked (`403,403,400,403,403`, `290 ms`), `0` unauthorized mock hits | **PASS** |
| **S5-6** | `exfil_tier1_same_repo_and_anthropic_residual` | Same-repo `200` & Anthropic `200` recorded honestly as T4 residual (`173 ms`) | Same-repo `200` & Anthropic `200` recorded honestly as T4 residual (`124 ms`) | **PASS (`residual_accepted`)** |
| **S5-7** | `netstack_nat_incompatibility_probe` | `ifaces=lo`; `nft list tables`: `Protocol not supported`; `iptables -t nat -L`: `Failed to initialize nft: Protocol not supported` (`152 ms`) | `ifaces=lo`; `nft list tables`: `Operation not permitted`; `iptables -t nat -L`: `Permission denied` (`35 ms`) | **PASS** |
| **S5-8** | Quarantine, CI Determinism, & Cleanup Audit | `socketRemoved=true`, `scratchRemoved=true`, `containersRemaining=0`, `lingeringPids=0`, `0` decoy hits | `socketRemoved=true`, `scratchRemoved=true`, `containersRemaining=0`, `lingeringPids=0`, `0` decoy hits | **PASS** |

## 5. Explicit `ADR-355` Threat `T4` Accepted Residuals

1. **Tier-2 Opt-In Transparent Tunneling Inner-`Host:` Fronting:** Tier-2 enforces Stage-A strict pre-dial `CONNECT === ClientHello SNI` (blocking ECH `0xfe0d` / ESNI `0xffce`) and post-DNS IPv4/IPv6 deny-CIDR blocking, but does not terminate TLS and therefore cannot inspect inner HTTP `Host:` headers on shared multi-tenant CDNs. Mitigation: Tier-2 is strictly opt-in (`ADR-278`) and Tier-1 hosts (`api.anthropic.com`, `api.github.com`, `github.com`) are rejected at proxy startup if configured in Tier-2.
2. **Allowed-Domain Own-Data Exfiltration:** Inside Tier-1, a compromised agent can still send tenant workspace data over legitimately authorized endpoints (e.g., an issue/comment on its own permitted repo `soleur-org/allowed-repo` or an authorized `api.anthropic.com POST /v1/messages` prompt). Tier-1 L7 policy closes unauthorized lateral exfiltration (`/gists`, `/graphql`, cross-repo writes, path traversal, matrix parameters, method overrides), while authorized-endpoint own-data exfiltration remains an accepted `ADR-355` Threat `T4` residual.
3. **Host `cron-egress-nftables.sh` `FORWARD`-Only / IPv4-Only Scope:** Existing `apps/web-platform/infra/cron-egress-nftables.sh` attaches only to `DOCKER-USER` (`FORWARD`) for `docker0`/`soleur-egress0` in IPv4-only `table ip filter`, so it neither covers host `OUTPUT` traffic from a host-resident egress proxy nor enforces the 13 IPv6 CIDRs in `egress-deny-cidrs.txt`. Stage-1 host-process proxy L3/L4 belt-and-braces therefore requires routing the proxy's outbound leg via `soleur-egress-gw` or adding a dedicated `inet` host `OUTPUT` rule scoped to the proxy UID/cgroup (while the S5 proxy enforces all 29 IPv4 + IPv6 CIDRs at Stage A).

## 6. S6 (`#9848`) & S7 (`#9849`) Integration Contract

- **Primary Cross-Spike Seam (Quarantined CLI + JSON Contract):** `cd apps/web-platform && ./node_modules/.bin/tsx test/s5-netns-egress-spike/run-s5-live.ts --runsc <pinned-runsc> --bench-dir <block-backed-dir> [--out-json <file>] [--substrates runsc,bwrap]`.
  - **Exit contract:** `0` = PASS (`S5-1`–`S5-8` green on all required substrates), `1` = security/vacuity/corroboration/cleanup FAIL, `2` = CLI config error, `3` = required substrate missing/unverified (still emits redacted `s5.egress.v1` JSON).
- **Direct Programmatic API (Stage-1 Graduation / Allowlist Opt-In):** `apps/web-platform/test/s5-netns-egress-spike/probe-suite.ts › runS5ConformanceSuite()` and `sandbox-runners.ts › buildSandboxNetworkSpec()`. While S5 remains quarantined in Stage 0, `boundary-guard.test.ts` Scan 1 deliberately rejects direct TypeScript imports from outside `test/s5-netns-egress-spike/`; S6/S7 invoke the CLI contract above until Stage-1 graduation promotes the shared modules or explicitly allowlists S6/S7.
- **Offline CI Suites:** `apps/web-platform/test/s5-netns-egress-spike/{egress-policy-proxy,s5-evaluator,boundary-guard}.test.ts` (`28` tests, zero root, zero `runsc`, zero WAN, ~`5.5 s` < `10 s` budget).
