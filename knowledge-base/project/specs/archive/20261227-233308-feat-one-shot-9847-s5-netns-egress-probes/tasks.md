---
title: "Tasks: Stage-0 Spike S5 — Per-Sandbox Network Policy & Adversarial Egress Probes (#9847)"
branch: feat-one-shot-9847-s5-netns-egress-probes
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-27-chore-s5-netns-egress-probes-plan.md
issue: 9847
date: 2026-12-27
---

# Tasks: Stage-0 Spike S5 (`#9847`)

## Phase 1: Lock Pre-Run Criteria & Build Core Egress Policy / TLS / CA Primitives

- [x] **T1.1 — Lock `S5-1`–`S5-8` pre-run criteria in `ADR-355`:** Add `#### Spike S5 (#9847) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-27, Items T1–T4)` to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed` preserved, zero edits to S3 rows/sections).
- [x] **T1.2 — Implement `cidr-policy.ts`:** Strict `apps/web-platform/infra/egress-deny-cidrs.txt` loader (reject-whole-file on malformed lines or leading-zero octals, `16` IPv4 + `13` IPv6 = `29` CIDRs), IPv4/IPv6 + `::ffff:0:0/96` IPv4-mapped unwrap + `64:ff9b::/96` NAT64 matcher, IP-literal / decimal / hex / octal / shorthand detector, canonical LDH host normalizer (escape-only Unicode separators per `cq-regex-unicode-separators-escape-only`), and origin-form request-target validator.
- [x] **T1.3 — Implement `tls-sni.ts`:** Fail-closed TLS ClientHello parser & multi-record / multi-chunk reassembler (enforcing `0x16` + `0x01`, rejecting non-TLS, missing SNI, duplicate/malformed/IP-literal SNI, `> 16 KiB` or incomplete flights).
- [x] **T1.4 — Implement `x509-ca.ts`:** Self-contained zero-dep `node:crypto` ECDSA P-256 DER X.509 minter producing (a) ephemeral per-session RFC 5280 Name-Constrained MITM CA (`permittedSubtrees` = allowlist, `excludedSubtrees` = `0.0.0.0/0` & `::/0`), (b) separate Upstream Mock Root CA, and (c) SAN-bound leaf certs.
- [x] **T1.5 — Implement `egress-policy-proxy.ts`:** Host UDS Egress Policy Proxy (`startEgressPolicyProxy`) with strict Stage-A-before-Stage-B pipeline (strict `CONNECT <host>:443`, single DNS + post-DNS v4/v6 `egress-deny-cidrs.txt` check rejecting if ANY IP is denied, pre-dial ClientHello SNI verification, Tier-1 TLS-terminating MITM `CONNECT === SNI === Host` + L7 repo/path/GraphQL/Gists/method-override policy, Tier-2 transparent strict-SNI tunnel, plain-allowlist control mode, structured `ProxyDecisionEvent` log, fail-closed Stage-B mock dialer seam).
- [x] **T1.6 — Write & verify `egress-policy-proxy.test.ts` (TDD RED -> GREEN):** Cover all CIDR/IP-obfuscation/SNI (incl. split-record positive & negative controls)/Stage-A-before-Stage-B DNS rebinding + mixed-IP + TOCTOU/Tier-1 vs. Tier-2 fronting/301-302 redirect/plain-allowlist vs. Tier-1 exfil/TLS 1.3 verification cases and Guard 2's 5-row mutation matrix.

## Phase 2: Dual-Substrate Runners (`runsc` + `bwrap`) & Pin Verification

- [x] **T2.1 — Implement `runsc-pin.ts`:** Self-contained `runsc` `release-20261226.0` pre-exec SHA-256 verifier (fd-opened `fstatSync`, anchored `runsc version release-20261226.0` check, zero imports from `gvisor-canary-spike`).
- [x] **T2.2 — Implement `sandbox-runners.ts`:**
  - `buildSandboxNetworkSpec` for both `runsc` (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`) and `bwrap` (`--unshare-net --unshare-pid --unshare-ipc --die-with-parent --cap-drop ALL` with preflight `lo`-state check and `unshare -Urn ip link set lo up` fallback when `lo` starts `DOWN`).
  - Hardened rootless OCI bundle builder (`validateOciConfigNoDevices`, block-storage `statfs` check, single bind-mounted `/run/soleur-egress/proxy.sock` on ro tmpfs, minimal `/etc/hosts` + empty `/etc/resolv.conf`).
  - Short `< 100`-byte host UDS socket path assertion (`SUN_LEN = 108`), in-sandbox `127.0.0.1:0` -> `/run/soleur-egress/proxy.sock` bridge (stdio `/dev/null`, atomic ready-file, `bridgePort !== hostMetricsPort`, `HTTP_PROXY`/`HTTPS_PROXY` exported, `NO_PROXY=""`).
  - Idempotent `teardownOnce()` cleanup (process-group `SIGKILL`, `runsc kill/delete --force`, server `closeAllConnections()`, socket & scratch removal).

## Phase 3: Adversarial Probe Suite, Evaluator, & Quarantine Guard

- [x] **T3.1 — Implement `probe-suite.ts`:** Host-side positive decoy harness (`127.0.0.1:<port>/internal/metrics` Host+proxy-marker listener, host abstract UDS `\0soleur-s5-<runId>` listener, local `$0.00` TLS mock Anthropic + GitHub + 301/302 redirect upstreams), in-sandbox adversarial probe payloads (direct L3/L4 fast `errno`, abstract UDS, raw-socket CONNECT/IP-obfuscation/SNI/fronting, `curl -L` redirects, DNS rebinding, allowed-domain exfil dual-arm, inside-`runsc` netstack probe), `evaluateS5Results` (with `S5_EXPECTED_PROBE_FLOOR` & positive-control/corroboration checks), and `runS5ConformanceSuite` emitting redacted `schemaVersion: "s5.egress.v1"` JSON.
- [x] **T3.2 — Write `s5-evaluator.test.ts`:** Unit-test `S5-1`–`S5-8` evaluator, `runsc-pin.ts`, OCI device-free validator, `buildSandboxNetworkSpec`, Guard 3's 5-row anti-vacuity mutation matrix, and `s5.egress.v1` redaction.
- [x] **T3.3 — Write `boundary-guard.test.ts` (Guard 1):** Dynamic AST quarantine & spike-hygiene guard using `test/approval/source-scan.ts` with Scan 1 prod floor (`>= 50`), Scan 2 spike floor (`>= 8`), zero imports from `server/`/`lib/`/`gvisor-canary-spike/`/`s3-credential-broker-spike/`, and Guard 1's 5-row mutation matrix.
- [x] **T3.4 — Verify offline CI green:** Run `cd apps/web-platform && npx vitest run test/s5-netns-egress-spike/ test/gvisor-canary-spike/boundary-guard.test.ts test/repo-wide-containment.test.ts && npx tsc --noEmit` and confirm zero 3-hop `..` literals in `apps/web-platform/test/s5-netns-egress-spike/`.

## Phase 4: Live `$0.00` Execution & Results Publication

- [x] **T4.1 — Implement `run-s5-live.ts`:** Standalone `$0.00` CLI runner supporting `--runsc`, `--bench-dir`, `--out-json`, `--substrates`, `--require-substrate`, with `0`/`1`/`2`/`3` conformance exit contract.
- [x] **T4.2 — Execute live `$0.00` dual-substrate probes (`runsc` + `bwrap`):** Download/verify SHA-256-pinned `runsc` `release-20261226.0` locally (`$0.00`), verify `runsc --help` includes `--host-uds`, run `run-s5-live.ts` uncontended on block-backed `/data`, confirm `exitCode === 0`, `0` decoy hits, and `0` lingering sockets/containers/PIDs.
- [x] **T4.3 — Publish `knowledge-base/project/s5-netns-egress-probe-results.md`:** Record canonical per-sandbox egress policy definition (for `ADR-355` and S7), 5-option comparative architecture evaluation (with live `runsc` netstack probe output), verbatim dual-substrate `S5-1`–`S5-8` scoreboard, host positive controls, explicit `ADR-355` T4 residual disclosures, and S6/S7 integration contract.
- [x] **T4.4 — Update `ADR-355` `| **S5** |` status row:** Record measured S5 verdict in the single `S5` row of `ADR-355` (`status: proposed` preserved; zero edits to S3 rows/files, legal files, WBS, or feature flags).
