---
title: "Decision Challenges & Technical Rulings: Stage-0 Spike S5 (#9847)"
branch: feat-one-shot-9847-s5-netns-egress-probes
issue: 9847
date: 2026-12-27
---

# Decision Challenges & Technical Rulings (`#9847` — Stage-0 Spike S5)

All technical forks for Stage-0 Spike S5 (`#9847`) were routed to `soleur:engineering:cto` (`2026-12-27`) per `hr-technical-fork-is-not-an-operator-question` and `technical-ruling-delegation.md`. Zero technical questions are left to the operator.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 Locked pre-run pass/fail criteria (`S5-1`–`S5-8`) for `ADR-355` | technical | Ruled by CTO agent, 2026-12-27: Option A — lock 8 explicit binary/numeric pre-run criteria (`S5-1`–`S5-8`) in `ADR-355` across both `runsc` and `bwrap` with mandatory host-side positive decoy controls - eliminates vacuous negative probes and matches S4/S1a/S1b/S0-OC pre-run governance. Dissent: keep `S5-8` offline CI suite 100% deterministic against local synthetic TLS/proxy fixtures rather than flaky WAN checks |
| T2 Primary per-sandbox egress architecture for `ADR-355` Stage 1 (`runsc`) and TR5 fallback (`bwrap`) | technical | Ruled by CTO agent, 2026-12-27: Option A — adopt zero-network sandbox (`runsc --network=none --host-uds=open`; `bwrap --unshare-net` + single UDS bind) + single bind-mounted per-session host UDS Egress Policy Proxy enforcing both IPv4 and IPv6 `egress-deny-cidrs.txt` post-DNS + host `cron-egress-nftables.sh` L3/L4 belt-and-braces; record `Cilium toFQDNs` strictly as conditional CNI complement if S0 selects Arm B; reject `coder/boundary`, NVIDIA `OpenShell`, and `OpenSandbox` `dns+nft` sidecar - fixes lateral movement structurally with zero `CAP_NET_ADMIN` or `veth` churn. Dissent: viability rests on live `S5-3` proving `--host-uds=open` does not leak host abstract sockets and `S5-4` proving rootless `runsc` UDS connect plus in-sandbox loopback-to-UDS bridge |
| T3 TLS inspection boundary for domain-fronting and allowed-domain exfiltration | technical | Ruled by CTO agent, 2026-12-27: Option A — enforce a two-tier egress proxy contract (Tier-1 TLS-terminating Name-Constrained MITM on credentialed/high-value allowlisted hosts enforcing `CONNECT === SNI === Host` + L7 repo/path policy; Tier-2 strict `CONNECT === ClientHello SNI` transparent tunneling failing closed on missing SNI, non-TLS first bytes, and malformed/split ClientHello + post-DNS v4/v6 deny-CIDR check) while recording Tier-2 shared-CDN inner-`Host:` fronting and allowed-domain own-data exfiltration as explicit `ADR-355` T4 residuals - closes `egress-forwarder.mjs`'s fail-open SNI/non-TLS gaps without universal MITM breakage. Dissent: Tier-2 residual is acceptable only because Tier-2 is opt-in and Tier-1 hosts are strictly banned from the Tier-2 leg |
| T4 `ADR-355` edit isolation vs. parallel S3 PR `#14795` | technical | Ruled by CTO agent, 2026-12-27: Option A — commit a strictly minimal, conflict-isolated `ADR-355` edit limited to the `Spike S5 (#9847)` pre-run criteria subsection and the single `S5` table row (`status: proposed` preserved, S3 rows/files untouched) while recording full policy, 5-option matrix, and measured results in `knowledge-base/project/s5-netns-egress-probe-results.md` - preserves `ADR-355`'s pre-run threshold lock invariant while keeping any rebase against `#14795` trivial. Dissent: adjacent `S3`/`S5` rows may still need a trivial mechanical rebase if `#14795` lands first |
