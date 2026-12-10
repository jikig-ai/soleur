---
title: "feat(pqc): pin Cloudflare TLS 1.3 in Terraform and enable hybrid post-quantum cloudflared tunnel"
type: feat
date: 2026-12-10
slug: 2026-12-10-feat-cloudflare-pqc-tls-and-tunnel
branch: feat-one-shot-13770-cloudflare-pqc-tunnel
issue: 13770
closes: 13770
priority: p1-high
domain: engineering
brand_survival_threshold: "single-user incident"
requires_cpo_signoff: true
lane: cross-domain
---

# feat(pqc): pin Cloudflare TLS 1.3 in Terraform and enable hybrid post-quantum cloudflared tunnel

## Enhancement Summary

**Deepened on:** 2026-12-10  
**Review & Verification Passes:** CTO (T1–T5 rulings), Terraform IaC Architect (Phase 2.8), CPO (Phase 2.5 `single-user incident` sign-off), CLO + GDPR Gate (Phase 2.5 / 2.7b), SpecFlow Edge-Case Analyst (Phase 3), Security Sentinel, Architecture Strategist, Test-Design Reviewer, and Observability & Simplicity Reviewer (`soleur:deepen-plan`).

**Key Improvements Folded Into This Deepened Plan:**
1. **Closed 0-RTT replay drift (`apps/web-platform/infra/cloudflare-settings.tf`):** Added `zero_rtt = "off"` alongside `min_tls_version = "1.2"` and `tls_1_3 = "on"` (verified in Cloudflare provider `4.52.7` baseline fixture that `zero_rtt` is an independent attribute; matches live `"off"` so plan is a 0-change no-op when undrifted).
2. **Eliminated CI double-registration & `infra-validation.yml` trigger gap (Guard 1):** Placed Guard 1 at `plugins/soleur/test/cloudflare-pqc-guard.test.sh` (single registration in `scripts/test-all.sh`, auto-covered by `COVERED_DIRS` with zero `PROMOTED_FILES` edits, fires on `.github/actions/*/action.yml` and `.github/workflows/*.yml` edits), bumped `MIN_FIRING_SUITES` by `+3` (`76 -> 79`), and added `"scripts/tunnel-connector-census.sh"` to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` (`PQC-PARITY`).
3. **Hardened `soleur-host-bootstrap.sh` & boot-failure diagnosis (Guard 2):** Positioned `STAGE=cloudflared_pq` after `soleur-github-app-key-check` and before `STAGE=assert_baked` (preserving `AC21_NEXT` `STAGE=journald -> STAGE=boot_emit`), appended `assert_baked` checks at the end (preserving `doppler-download-error-channel.mutation.py`'s top-of-block anchor), used symlink-safe atomic `mktemp` + `0644` + `mv -f`, verified `[Service]` + `644` + `Environment=TUNNEL_POST_QUANTUM=true`, and added JWT-scrubbed `soleur-wait-ready` service-timeout detail capture so a `PostQuantumStrict` boot failure produces SSH-free Sentry diagnostics.
4. **Hardened CI bridge env scrubbing & YAML colon scanning:** Expanded bridge scrub to `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` and widened Guard 1's `.github/` scan to `(tlsmlkem|tlskyber)=0` (catching YAML colon `GODEBUG: tlsmlkem=0` syntax).
5. **Hardened census & follow-through against real GHA log/API traps (Guards 3–4):** Dropped unused `describe_conn_pqc` (YAGNI); added HTTP `200` + `.success == true` check to `classify_conn_pqc "$CODE" "$BODY"`; added UUID validation on `TUNNEL_ID` and closed-enum validation on `PQC_VERDICT` across all 3 `verdict=` lines and `$GITHUB_OUTPUT` arms; switched follow-through census log fetch to `gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${job_id}/steps/${step_no}/logs"` (defeating `gh >= 2.101.0` ANSI exits, commit-message injection, and `UNKNOWN STEP` expiry); compared `census_job.started_at > replace_ready_ts`; added `never-0/never-1` trap, proxy/TLS/`GH_HOST` scrub, pre-cutover `.features` verification, and `>=2` consecutive `pq_unreadable` escalation (`PQC_FEATURES_ABSENT_IN_CF_API`).
6. **Honest pre-replace `min_tls_version: "1.2"` & Check 10 canonical `## Observability`:** Set the new `web-2` tunnel connector ledger row to `min_tls_version: "1.2"` pre-replace (flipping both `min_tls_version: "1.3"` and `pqc_kex: "hybrid-mlkem"` after live verification), and formatted `## Observability` in canonical 5-field YAML verified against `parse-form-a.awk` and `probe-verb-gate.sh`.

---

## Overview

Harden Soleur's Cloudflare edge TLS configuration and Cloudflare Tunnel management-plane transport for hybrid post-quantum key exchange (Epic `#13780`, Wave 1.3; governed by `ADR-343`), without breaking classical TLS 1.2 clients, without touching `seo-config-rules.tf` (`#7799`) or `soleur.ai` DNSSEC (`#12982`), and without introducing any premature public PQC claims:

1. **Terraform edge TLS pinning (`apps/web-platform/infra/cloudflare-settings.tf`):** Explicitly pin `min_tls_version = "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` (preserving `always_use_https = "off"` and `security_header`) on `cloudflare_zone_settings_override.soleur_ai`, applied automatically per merge via `.github/workflows/apply-web-platform-infra.yml` (`-target=cloudflare_zone_settings_override.soleur_ai`) and drift-checked every 12h by `.github/workflows/scheduled-terraform-drift.yml`. `infra/rundevoo-run/` (parked DNS-only zone with zero A/AAAA records) is explicitly deferred to `#12972` per CTO ruling T1(b).
2. **Strict hybrid post-quantum `cloudflared` tunnel connector (`apps/web-platform/infra/soleur-host-bootstrap.sh`):** Author `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`[Service]` / `Environment=TUNNEL_POST_QUANTUM=true`, `0644 root:root`) atomically and symlink-safely inside `soleur-host-bootstrap.sh` (0 bytes of `cloud-init.yml` `user_data` cost, runs before `cloudflared service install`, preserves `INS_IDX - NIC_IDX == 1` adjacency, fail-closed in `STAGE=assert_baked`), add JWT-scrubbed `soleur-wait-ready` service-timeout detail capture, and roll out to live `web-2` exclusively via post-merge immutable cattle redeploy (`apply-web-platform-infra.yml` `apply_target=web-host-replace`, `web_host_key=web-2`) after the merged commit's `Web Platform Release` image publishes to GHCR + Zot.
3. **CI `cloudflared access tcp` bridge hardening & guards (`.github/actions/cf-tunnel-{ssh,registry}-bridge/action.yml`):** Keep `cloudflared access tcp` invocation flags unchanged (source-verified on `cloudflared 2026.10.4` that `access tcp` does **not** accept `--post-quantum` and already negotiates `X25519MLKEM768` via Go 1.27.3 `crypto/tls` defaults), add `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` immediately before `cloudflared access tcp`, document Go >= 1.24 as a co-invariant in `apps/web-platform/infra/cloudflared.provenance.md`, enroll `ssh.soleur.ai`, `deploy.soleur.ai`, and `registry.soleur.ai` in `soleur_endpoints[]`, and enforce via `plugins/soleur/test/cloudflare-pqc-guard.test.sh`.
4. **SSH-free control-plane telemetry & ADR-343 C1 notify-only follow-through (`scripts/tunnel-connector-census.sh`, `.github/workflows/scheduled-inngest-health.yml`, `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh`):** Add non-paging `classify_conn_pqc "$CODE" "$BODY"` (`pq_strict` / `pq_not_advertised` / `pq_unreadable`, with explicit `active == 0 -> pq_unreadable` anti-vacuity guard) over Cloudflare's `/cfd_tunnel/<id>/connections` `.result[].features` array (`FeaturePostQuantum = "postquantum"`), emit `pqc_verdict=` on every `SOLEUR_ORIGIN_HOST_CHURN verdict=` line and `$GITHUB_OUTPUT` arm, and ship a notify-only follow-through probe (`secrets=GH_TOKEN`, exit `5` on `VERIFIED_READY_FOR_LEDGER_FLIP`, `PQC_REGRESSION`, or repeated `PQC_FEATURES_ABSENT_IN_CF_API`) that gates the post-replace ledger flip of the new `web-2` tunnel connector row.
5. **Honest encryption-posture ledger updates (`scripts/encryption-posture-ledger.json`):** Update `enforced_at`, `pqc_evidence`, and `pqc_exception` on the two existing `#13770`-tracked rows (preserving `min_tls_version: "1.2"` + `pqc_kex: "classical-exception"`, preserving `disclosed_as: "docs/legal/privacy-policy.md:Encryption in transit"` on the `app.soleur.ai` origin row, and preserving `.connection` prefix + `does_not_defend` on the Inngest `sdk_url` poll row), update `providers[Cloudflare]` notes, add `"web-2 cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel)"` (`min_tls_version: "1.2"`, `pqc_kex: "classical-exception"` pre-replace, `disclosed_as: "not-publicly-claimed"`), and enroll `ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai` in `soleur_endpoints[]`.

---

## Research Reconciliation — Spec vs. Codebase

Empirical inspection of the live worktree, upstream `cloudflare/cloudflared@2026.10.4` source, Cloudflare Terraform provider `4.52.7` schema, and live TLS probes surfaced seven concrete divergences from the issue `#13770` draft description:

| Issue #13770 Assumption | Empirical Finding (Verified 2026-12-10) | Resolution in This Plan |
|---|---|---|
| "Add `--post-quantum` to `cloudflared` tunnel registration AND audit/update CI `cloudflared access tcp` bridges" | Upstream `cloudflare/cloudflared@2026.10.4` (`cmd/cloudflared/access/cmd.go`, `cmd/cloudflared/linux_service.go`, and live binary `--help`) confirms **neither** `cloudflared access tcp` **nor** `cloudflared service install` accepts `--post-quantum`. Passing `--post-quantum` to `access tcp` crashes both CI bridges immediately. `cloudflared tunnel run` reads `TUNNEL_POST_QUANTUM=true` (`cmd/cloudflared/tunnel/subcommands.go:152-157`), and `cloudflared 2026.10.4` is compiled with **Go 1.27.3**, whose `crypto/tls` enables `X25519MLKEM768` (`tlsmlkem=1`) by default on `access tcp`'s HTTPS/WebSocket leg (`carrier/websocket.go:68-71`). | Use systemd drop-in `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`Environment=TUNNEL_POST_QUANTUM=true`) for `web-2`. Keep `access tcp` flags unchanged; scrub Go/TLS env vars (`unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM`) + offline Guard 1 + `soleur_endpoints[]` enrollment (CTO T2, T3). |
| "Verify `cloudflared --post-quantum` requires QUIC over UDP/7844" | Upstream `cloudflare/cloudflared@2026.10.4` (`crypto/curves.go`, `features/features.go`, `AGENTS.md:224-226`) confirms `TUNNEL_POST_QUANTUM=true` (`PostQuantumStrict`) restricts curves to `[X25519MLKEM768, P256Kyber768Draft00]` (fail-closed PQ-only, no classical fallback) on **both** QUIC (UDP/7844) and HTTP/2 (TCP/7844) — it does **not** force QUIC-only, and appends `FeaturePostQuantum = "postquantum"` to `ConnectionOptions.FeaturesList`. Independently, Hetzner `hcloud_firewall.web` (`firewall.tf`) has only `direction = "in"` rules (all outbound UDP/7844 & TCP/7844 open) and `cron-egress-nftables.sh` filters only container `DOCKER-USER` `FORWARD`, never host `OUTPUT`. | Document both verified facts (dual-protocol PQ-strict + unrestricted host outbound UDP/TCP 7844) and verify live via `FeaturePostQuantum = "postquantum"` in Cloudflare `/connections` `.result[].features`. |
| "Pinning `tls_1_3 = \"on\"` alone prevents 0-RTT replay" | `tests/scripts/fixtures/tfplan-web-platform-real-baseline.json` (lines 6586, 6624, 6632) proves Cloudflare provider `4.52.7` models `zero_rtt` as an independent attribute (`"zero_rtt": "off"`). Without `zero_rtt = "off"` in HCL, a dashboard toggle re-exposes `/api/stripe/webhook`, `/api/inngest`, and `/api/auth/*` to 0-RTT replay with zero Terraform drift. | Pin `min_tls_version = "1.2"`, `tls_1_3 = "on"`, AND `zero_rtt = "off"` together in `cloudflare-settings.tf` (0-change plan when undrifted). |
| "Edit `cloud-init.yml` to add the drop-in before `cloudflared service install`" | Two traps verified in the repo: (1) `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` asserts `INS_IDX - NIC_IDX == 1` (`soleur-wait-nic` immediately precedes `cloudflared service install` with zero intervening lines); (2) `plugins/soleur/test/cloud-init-user-data-size.test.ts` (`WEB_GZIP_BUDGET = 25_400`) has only ~176 B CI headroom, and an inline `write_files:` entry measured `+128 B` base64gzip (leaving ~48 B). | Author `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` inside `apps/web-platform/infra/soleur-host-bootstrap.sh` (**0 B `user_data`**, runs before `cloudflared service install`, preserves `INS_IDX - NIC_IDX == 1`, zero `Dockerfile`/`local.host_script_files` edits) and sequence `web_host_replace` after `Web Platform Release` publishes to GHCR + Zot (CTO T2(b)). |
| "Check `infra/rundevoo-run/` for Cloudflare TLS 1.3 parity" | Live DNS probe confirms `rundevoo.run` has **no A/AAAA record** (parked DNS-only zone). Adding `cloudflare_zone_settings_override` there requires a 4-file lockstep across `.github/workflows/apply-rundevoo-infra.yml` (two hardcoded type-allowlist regexes), `tests/scripts/lib/destroy-guard-filter-rundevoo.jq`, and `tests/scripts/test-destroy-guard-counter-rundevoo.sh` (`EXPECTED_TESTS=19`) while protecting zero live HTTP traffic. | Defer `rundevoo.run` TLS settings to `#12972` (parking/activation tracker) per CTO ruling T1(b). |
| "Probe `keyward.soleur.ai` for `X25519MLKEM768`" | Live DNS/TLS probe confirms `keyward.soleur.ai` is currently **NXDOMAIN** (live Keyward Worker serves on `keyward.soleur-keyward.workers.dev`, verified `TLSv1.3` + `X25519MLKEM768`, `verdict: clean`; `soleur_endpoints[]` already marks `keyward.soleur.ai` as `probe_status: "not-yet-deployed"`, tracking `#13620`). | Leave `keyward.soleur.ai` at `probe_status: "not-yet-deployed"` (`#13620`) and record live `keyward.soleur-keyward.workers.dev` verification. |
| "Mark `app.soleur.ai` edge/origin ledger rows `hybrid-mlkem` once pinned" | `scripts/lib/encryption_posture/sweep.py` (`check_connection`, MB-P2) **hard-fails** Layer A CI if `pqc_kex == "hybrid-mlkem"` with `min_tls_version == "1.2"`. Raising `min_tls_version` to `"1.3"` zone-wide violates ADR-343 §1 & §4 classical-fallback policy. Additionally, ADR-343 C1 forbids flipping the new `web-2` tunnel row to `hybrid-mlkem` (or `min_tls_version: "1.3"`) before post-deploy live measurement. | Keep `app.soleur.ai` edge-to-origin and Inngest `sdk_url` poll rows at `min_tls_version: "1.2"` + `pqc_kex: "classical-exception"` (updating `enforced_at`, `pqc_evidence`, and retargeting `tracking_issue` to `#13779`, preserving existing classical-TLS `disclosed_as` on the origin row); add new `web-2` tunnel connector row at `min_tls_version: "1.2"`, `pqc_kex: "classical-exception"` pre-replace, flipping both to `"1.3"` + `"hybrid-mlkem"` only after `cloudflared-pq-tunnel-13770.sh` emits `VERIFIED_READY_FOR_LEDGER_FLIP` (CTO T4, CLO, Security #7). |

---

## Research Insights

### Premise Validation (Live Verified 2026-12-10)
- **Prerequisite issues:** `#13767` (CLOSED by PR `#13766`), `#13769` (CLOSED by PR `#13836`, merged `2026-12-10T13:53:02Z` at `be93956fc6`, live on `app.soleur.ai` v0.433.0 with Node 24 / OpenSSL 3.5+ `origin_tls_kex_cap=X25519MLKEM768`; follow-through `#13840` OPEN). Epic `#13780` OPEN.
- **Boundary issues (verified OPEN, untouched):** `#7799` (`seo-config-rules.tf` `ssl = "full"`), `#12982` (`soleur.ai` DNSSEC disabled), `#12743` (port 80 / Authenticated Origin Pulls), `#12972` (`rundevoo.run` parking/activation).
- **Live TLS probes (`openssl 4.1.1`, `curl /cdn-cgi/trace`, `bash scripts/probe-pqc-compliance.sh --host <h>`):**
  - `soleur.ai`, `app.soleur.ai`, `keyward.soleur-keyward.workers.dev`, `ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai`: all negotiated `Protocol: TLSv1.3`, `Cipher: TLS_AES_256_GCM_SHA384`, `Negotiated TLS1.3 group: X25519MLKEM768`, `kex=X25519MLKEM768`, `verdict: clean`.
  - `soleur.ai` and `app.soleur.ai` with `-tls1_2`: both accepted TLS 1.2 (`ECDHE-ECDSA-CHACHA20-POLY1305`), confirming live `min_tls_version = "1.2"`.
- **Cloudflare Terraform provider `4.52.7` schema (`terraform providers schema -json`):** `cloudflare_zone_settings_override.settings` exposes `min_tls_version`, `tls_1_3`, and `zero_rtt` (all string, optional+computed). `tests/scripts/fixtures/tfplan-web-platform-real-baseline.json` already records live `"min_tls_version": "1.2"`, `"tls_1_3": "on"`, `"zero_rtt": "off"`.
- **Baseline test runs (all GREEN on clean worktree):**
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`: PASS (`26 stores, 25 connections, 0 unledgered, 0 failing checks`).
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`: 88 pass, 0 fail.
  - `bash apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh`: 169 passed, 0 failed.
  - `bash plugins/soleur/test/c4-count-parity.test.sh`: 13 passed, 0 failed.

### Property List & Cut List
- **Properties enforced by this PR:**
  1. `soleur.ai` zone settings pin `min_tls_version = "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` in Terraform with `always_use_https = "off"` preserved.
  2. Freshly booted web hosts atomically and symlink-safely write `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`[Service]` / `Environment=TUNNEL_POST_QUANTUM=true`, `0644 root:root`) inside `soleur-host-bootstrap.sh` before `cloudflared service install`, verified fail-closed in `STAGE=assert_baked`, with JWT-scrubbed `soleur-wait-ready` timeout detail capture.
  3. Both CI `cloudflared access tcp` bridges (`cf-tunnel-ssh-bridge`, `cf-tunnel-registry-bridge`) never pass `--post-quantum` / `TUNNEL_POST_QUANTUM` to `access tcp`, clear ambient `GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` before invoking `access tcp`, and keep `.github/` free of `(tlsmlkem|tlskyber)=0` downgrades.
  4. Tunnel connector census (`scripts/tunnel-connector-census.sh` + `.github/workflows/scheduled-inngest-health.yml`) validates HTTP `200`, `.success == true`, UUID `TUNNEL_ID`, and active connectors' `.features` for exact `"postquantum"` non-vacuously (`0` active connectors -> `pq_unreadable`, never `pq_strict`), emitting `pqc_verdict=` on all 3 `SOLEUR_ORIGIN_HOST_CHURN verdict=` lines and `$GITHUB_OUTPUT` arms without paging on `pq_unreadable`.
  5. Notify-only follow-through (`scripts/followthroughs/cloudflared-pq-tunnel-13770.sh`) gates the post-replace `hybrid-mlkem` ledger flip on a post-`web_host_replace` `main`-branch census (`census_job.started_at > replace_ready_ts`) proving `verdict=ok count=1 version_verdict=versions_ok pqc_verdict=pq_strict`, and escalates `>=2` consecutive post-replace `pq_unreadable` readings (`PQC_FEATURES_ABSENT_IN_CF_API`).
- **Explicit Cut List (out of scope for `#13770`):**
  - `apps/web-platform/infra/seo-config-rules.tf` (`#7799`) — untouched.
  - `soleur.ai` DNSSEC (`#12982`) — untouched.
  - Port 80 / Authenticated Origin Pulls (`#12743`) — untouched.
  - `infra/rundevoo-run/` zone TLS override — deferred to `#12972` (CTO T1(b)).
  - Public/legal disclosures (`docs/legal/`, `plugins/soleur/docs/pages/legal/`, `README.md`, `llms.txt`, `article-30-register.md`, `compliance-posture.md`) — untouched (ADR-343 C1–C6; deferred to Wave 4 `#13779`).
  - OpenSSH hybrid KEX (`#13771`), `deploy.soleur.ai -> webhook:9000` private-net TLS (`#13782`), and in-place SSH patching of `web-2` (forbidden by `hr-prod-host-config-change-immutable-redeploy`).

---

## Hypotheses

Network-outage and transport-path verification ordered strictly L3 -> L7 before enabling fail-closed `TUNNEL_POST_QUANTUM=true` (per `hr-ssh-diagnosis-verify-firewall`; `SOLEUR_RULE_APPLIED rule=hr-ssh-diagnosis-verify-firewall surface=web-2-cloudflared-tunnel`):

1. **L3/L4 Firewall & Packet Filter (Hetzner + host nftables):**
   - *Hypothesis:* Outbound UDP/7844 (QUIC) and TCP/7844 (HTTP/2) from `web-2`'s host systemd `cloudflared.service` to Cloudflare Tunnel edge (`region1.v2.argotunnel.com` / `region2.v2.argotunnel.com`) are unrestricted.
   - *Verification (confirmed):* `apps/web-platform/infra/firewall.tf` (`hcloud_firewall.web`) defines only `direction = "in"` rules; Hetzner Cloud Firewall default-allows all outbound traffic. `apps/web-platform/infra/cron-egress-nftables.sh` filters only container `FORWARD` traffic (`DOCKER-USER` for `docker0`/`soleur-egress0`), explicitly leaving host `OUTPUT` untouched. Live `web-2` connector already maintains 4 active edge connections (`scripts/tunnel-connector-census.sh`).
2. **L3/L4 DNS & Routing:**
   - *Hypothesis:* `soleur.ai`, `app.soleur.ai`, `ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai` resolve via Cloudflare proxy to active edge PoPs supporting TLS 1.3 + `X25519MLKEM768`; `keyward.soleur.ai` is NXDOMAIN (`#13620`) and `rundevoo.run` has no A/AAAA (`#12972`).
   - *Verification (confirmed):* Live DNS + `openssl s_client` + `/cdn-cgi/trace` confirmed all 5 active `soleur.ai` hostnames plus `keyward.soleur-keyward.workers.dev` resolve and negotiate `X25519MLKEM768`.
3. **L7 Edge TLS & Origin Negotiation:**
   - *Hypothesis:* Pinning `min_tls_version = "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` on `cloudflare_zone_settings_override.soleur_ai` matches live Cloudflare zone state (0-change plan when undrifted), keeps TLS 1.2 webhooks working, blocks 0-RTT replay drift, enables edge `X25519MLKEM768`, and keeps Cloudflare Automatic Origin PQC active on `app.soleur.ai` (`ssl = "strict"`, Node 24 / OpenSSL 3.5+).
   - *Verification (confirmed):* `tests/scripts/fixtures/tfplan-web-platform-real-baseline.json` already shows `"min_tls_version": "1.2"`, `"tls_1_3": "on"`, `"zero_rtt": "off"`. Live `-tls1_2` and `-tls1_3` probes match.
4. **L7 `cloudflared` Service & CI Bridge Execution:**
   - *Hypothesis:* `cloudflared.service` on `web-2` loads `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`Environment=TUNNEL_POST_QUANTUM=true`) when `cloudflared service install` runs after `soleur-host-bootstrap.sh`, establishes `PostQuantumStrict` connections (QUIC UDP/7844 with HTTP/2 TCP/7844 fallback on PMTU/UDP drops for the ~1.2–1.5 KB `X25519MLKEM768` ClientHello) advertising `FeaturePostQuantum = "postquantum"`, and surfaces any startup failure via `soleur-wait-ready`'s JWT-scrubbed Sentry detail + `scheduled-inngest-health.yml`'s 15-min `zero_connectors` P1 alert (`soleur-wait-ready` checks `systemctl is-active`, so `scheduled-inngest-health.yml` + `cloudflared-pq-tunnel-13770.sh` are the authoritative edge-registration and PQ proofs). Meanwhile `cloudflared access tcp` in CI bridges negotiates `X25519MLKEM768` via Go 1.27.3 without `--post-quantum` when ambient Go/TLS env vars are unset.
   - *Verification:* Pre-merge unit/sandbox tests + immediate post-merge pre-cutover check proving live `.features` presence + post-replace live verification via `scheduled-inngest-health.yml` (`pqc_verdict=pq_strict`) and `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh`.

---

## Proposed Solution

### Binding Technical Rulings (CTO Agent, 2026-12-10)

All five technical forks were delegated to `soleur:engineering:cto` (binding technical-ruling delegation) and are persisted in [decision-challenges.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13770-cloudflare-pqc-tunnel/knowledge-base/project/specs/feat-one-shot-13770-cloudflare-pqc-tunnel/decision-challenges.md):

- **T1(a) — `soleur.ai` TLS settings:** `Ruled by CTO agent, 2026-12-10: Pin min_tls_version = "1.2" and tls_1_3 = "on" (explicitly not "zrt") in apps/web-platform/infra/cloudflare-settings.tf; do not raise min_tls_version to "1.3" zone-wide - Preserves classical TLS 1.2 fallback for external webhooks/browsers/clients per ADR-343 §1 & §4, avoids 0-RTT replay hazards on POST/webhook routes, and brings both zone TLS controls under Terraform drift protection via the existing per-merge -target=cloudflare_zone_settings_override.soleur_ai apply.` *(Deepen security hardening: also pin `zero_rtt = "off"` alongside `tls_1_3 = "on"` since provider `4.52.7` models `zero_rtt` as an independent attribute.)*
- **T1(b) — `infra/rundevoo-run/` deferral:** `Ruled by CTO agent, 2026-12-10: Explicitly defer rundevoo.run zone TLS settings to #12972 instead of adding cloudflare_zone_settings_override to infra/rundevoo-run/ now - rundevoo.run is a parked DNS-only zone with zero A/AAAA or proxied HTTP records, so adding a v4-only cloudflare_zone_settings_override resource today protects and probes zero live traffic while expanding #13770 across a second Terraform root, destroy-guard JQ filter (tests/scripts/lib/destroy-guard-filter-rundevoo.jq), and apply workflow. Record min_tls_version = "1.2", tls_1_3 = "on", zero_rtt = "off", and soleur_endpoints[] enrollment as prerequisites on #12972.`
- **T2(a) — `PostQuantumStrict` mode:** `Ruled by CTO agent, 2026-12-10: Enable PostQuantumStrict (TUNNEL_POST_QUANTUM=true) via systemd drop-in /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf rather than keeping default PostQuantumPrefer - The web-2 connector to Cloudflare edge leg is a Soleur-controlled management-plane closed loop (zero user-plane impact on app.soleur.ai/soleur.ai), preserves both QUIC (UDP/7844) and HTTP/2 (TCP/7844) transport fallback, prevents silent classical downgrade, and advertises "postquantum" in /connections .result[].features so SSH-free live verification is authoritative.`
- **T2(b) — Delivery via `soleur-host-bootstrap.sh`:** `Ruled by CTO agent, 2026-12-10: Deliver /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf via a heredoc + 0644 root:root + STAGE=assert_baked verification inside apps/web-platform/infra/soleur-host-bootstrap.sh, and sequence web-2 web_host_replace after the next web-platform container image release - Strictly follows the #5921 bake-over-inline rule (0 B user_data, no WEB_GZIP_BUDGET bump, no cloud-init.yml or INS_IDX - NIC_IDX == 1 churn, no Dockerfile/host_script_files list edits), runs before cloudflared service install so systemd loads the drop-in automatically, covers promoted hosts ungated, and relies on the existing fail-closed host_scripts_content_hash coherence preflight to prevent booting a stale image.`
- **T2(c) — Immutable cattle rollout:** `Ruled by CTO agent, 2026-12-10: Roll out the cloudflared drop-in to web-2 exclusively via post-merge apply-web-platform-infra.yml apply_target=web-host-replace (web_host_key=web-2) after the updated web-platform image publishes - Enforces immutable cattle redeploy per hr-prod-host-config-change-immutable-redeploy with bounded management-plane cutover and zero user downtime; never mutate systemd units on web-2 via SSH.`
- **T3 — CI `cloudflared access tcp` bridges:** `Ruled by CTO agent, 2026-12-10: Keep .github/actions/cf-tunnel-{ssh,registry}-bridge/action.yml cloudflared access tcp flags unchanged (no --post-quantum, no in-bridge runtime TLS probe); enforce via an offline static regression test and enroll ssh.soleur.ai, deploy.soleur.ai, and registry.soleur.ai in soleur_endpoints[] (protocol tls, port 443, expected_kex_group X25519MLKEM768, probe_status active) in scripts/encryption-posture-ledger.json - cloudflared 2026.10.4 access tcp rejects --post-quantum and already negotiates X25519MLKEM768 by default under Go 1.27.3; keeping live TLS probing out-of-band in scripts/probe-pqc-compliance.sh prevents deploy/bridge critical-path flakiness while the static guard blocks flag regressions, GODEBUG=tlsmlkem=0 downgrades, and below-floor (< 2026.10.2) pins.` *(Deepen security hardening: place `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` immediately before `cloudflared access tcp` in both `action.yml` files — zero argv change, preserves `bridge-run-bodies.test.sh`.)*
- **T4 — Encryption-posture ledger & ADR-343 C1:** `Ruled by CTO agent, 2026-12-10: (a) Keep "Cloudflare edge -> web hosts origin for app.soleur.ai" and "dedicated inngest host -> web-platform app sdk_url poll" at min_tls_version: "1.2" and pqc_kex: "classical-exception" (consistent with ADR-341 F7 ledger grading when classical TLS 1.2 fallback remains active), updating enforced_at to include apps/web-platform/infra/cloudflare-settings.tf, pqc_evidence with the 2026-12-10 live edge X25519MLKEM768 + #13769 origin capability measurements, and retargeting their pqc_exception tracking_issue/reevaluate_when from #13770 to the future TLS 1.3-floor compatibility gate (#13779, expires_on 2027-03-06); (b) add "web-2 cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel)" at pqc_kex: "classical-exception" pre-replace (min_tls_version: "1.2" pre-replace per deepen Security #7 honesty, flipping both min_tls_version -> "1.3" and pqc_kex -> "hybrid-mlkem" in the follow-up PR after the follow-through probe emits VERIFIED_READY_FOR_LEDGER_FLIP); (c) keep disclosed_as: "not-publicly-claimed" on the new tunnel row and the Inngest sdk_url poll row while preserving the pre-existing classical-TLS disclosed_as ("docs/legal/privacy-policy.md:Encryption in transit") on "Cloudflare edge -> web hosts origin" with zero PQC wording added to legal docs.`
- **T5 — Tunnel census & follow-through:** `Ruled by CTO agent, 2026-12-10: Add non-paging classify_conn_pqc (pq_strict / pq_not_advertised / pq_unreadable over active connectors' .features containing "postquantum", with explicit active == 0 -> pq_unreadable guard against vacuous truth) to scripts/tunnel-connector-census.sh, emit pqc_verdict= on every SOLEUR_ORIGIN_HOST_CHURN verdict= line (including unavailable early-exit branches) in .github/workflows/scheduled-inngest-health.yml, and verify live cutover in notify-only scripts/followthroughs/cloudflared-pq-tunnel-13770.sh (secrets=GH_TOKEN, exit 5 on VERIFIED_READY_FOR_LEDGER_FLIP) by reading the census step's plain-text log via gh api --allow-escape-sequences from main-branch runs strictly after web-2 web_host_replace completion requiring verdict=ok count=1 version_verdict=versions_ok pqc_verdict=pq_strict.`

---

## Technical Approach & Implementation Phases

> **Repo Meta-Guard Constraints (Mandatory Across All Phases):**
> 1. **Literal Ratchets (`apps/web-platform/infra/web-hosts-generic.test.sh`):** Enforces `IP_CEIL=289` (`10.0.1.10`) and `KEY_CEIL=419` (`"web-1"`) across all tracked non-markdown files. Never add literal `10.0.1.10` or `"web-1"` in any new/edited `.tf`, `.sh`, `.yml`, or `.json` file (use `web-3` / `10.0.1.12` in test fixtures).
> 2. **`pipefail` SIGPIPE Ban (`.claude/hooks/grep-q-pipe-guard.test.sh`):** Never write `producer | grep -q` in any new or edited `.sh` / `.test.sh` file; use `grep -q ... <<<"$var"`, a file operand, or `_qgrep() { grep "$@" >/dev/null; }`.
> 3. **Phantom-Heredoc Trap (`scripts/guard-vacuity-floor.test.sh`):** Never put an unclosed literal `<<TAG` inside a grep/awk string or comment in any `*.test.sh` file (it blanks the file's floor from `FLOOR_ALL`).
> 4. **Follow-Through Hygiene (`scripts/lint-followthrough-varq-ban.sh` + `followthrough-exec-bit`):** Zero `${VAR:?}` / `${VAR?}` on executable lines, zero `SENTRY_AUTH_TOKEN` mentions anywhere, and `chmod 0755` on `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh`.
> 5. **Fixture Cleanup (`fixture-dir-operand-assert.test.sh`):** Source `apps/web-platform/infra/lib/apt-bounded.sh` for canonical `assert_fixture_dir` (never hand-copy a modified version) and always allocate `WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/<suite>.XXXXXXXX")"` with `trap 'rm -rf -- "$WORK"' EXIT`.

### Phase 1 — Terraform Edge TLS Pinning (`soleur.ai`)
- **File:** `apps/web-platform/infra/cloudflare-settings.tf`
  - Inside `cloudflare_zone_settings_override.soleur_ai.settings {}`, add:
    ```hcl
    # Explicit TLS floor + TLS 1.3 + 0-RTT pinning (#13770, Epic #13780 Wave 1.3, ADR-343).
    # min_tls_version stays "1.2" to preserve classical fallback for legacy webhooks/clients
    # (ADR-343 §1 & §4, CTO ruling T1a). tls_1_3 = "on" guarantees Cloudflare's automatic
    # X25519MLKEM768 hybrid KEX cannot drift off out-of-band, and zero_rtt = "off" prevents
    # 0-RTT replay on POST/webhook routes (independent attribute in provider 4.52.7).
    # always_use_https stays "off" for ACME HTTP-01 renewal.
    min_tls_version = "1.2"
    tls_1_3         = "on"
    zero_rtt        = "off"
    ```
  - Do **not** touch `always_use_https = "off"`, `security_header`, `apps/web-platform/infra/seo-config-rules.tf` (`#7799`), or DNSSEC (`#12982`).
- **File:** `apps/web-platform/infra/variables.tf`
  - Update the description comment on `variable "cf_api_token_zone_settings"` (scope ledger) to list `min_tls_version`, `tls_1_3`, and `zero_rtt` alongside `security_header` and `always_use_https`.
- **Deferral comment on `#12972` (post-merge / ship step):** Record CTO T1(b) prerequisite (`min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"`, and `soleur_endpoints[]` enrollment) when `rundevoo.run` moves off parked DNS-only status.

### Phase 2 — `cloudflared` Post-Quantum Systemd Drop-In & Boot Diagnostics (`soleur-host-bootstrap.sh`)
- **File:** `apps/web-platform/infra/soleur-host-bootstrap.sh`
  1. **Placement (critical ordering invariants):** Insert `STAGE=cloudflared_pq` **after** `chmod 0755 /usr/local/bin/soleur-github-app-key-check` (`:767`) and **immediately before** `STAGE=assert_baked` (`:779`) — this preserves `AC21_NEXT` (`STAGE=journald -> STAGE=boot_emit`) in `soleur-host-bootstrap-observability.test.sh`.
  2. **Symlink-safe atomic authoring:**
     ```sh
     # (#13770, ADR-343 Wave 1.3) Strict hybrid post-quantum KEX on the cloudflared tunnel
     # connector (web-2). Written before `cloudflared service install` runs in cloud-init.yml
     # so systemd loads TUNNEL_POST_QUANTUM=true on first start with 0 user_data bytes.
     # Safe ungated on non-connector hosts (systemd ignores drop-ins for absent units; matches
     # the ungated cloudflared .deb install so promoted hosts inherit PQ automatically).
     STAGE=cloudflared_pq; FAILED_FILE=10-post-quantum.conf
     CFPQ_DIR=/etc/systemd/system/cloudflared.service.d
     CFPQ_FILE="$CFPQ_DIR/10-post-quantum.conf"
     [ ! -L "$CFPQ_DIR" ]
     install -d -o root -g root -m 0755 "$CFPQ_DIR"
     [ ! -L "$CFPQ_FILE" ]
     CFPQ_TMP=$(mktemp "$CFPQ_DIR/.10-post-quantum.conf.XXXXXX")
     cat > "$CFPQ_TMP" <<'CFPQEOF'
     [Service]
     Environment=TUNNEL_POST_QUANTUM=true
     CFPQEOF
     chown root:root "$CFPQ_TMP"
     chmod 0644 "$CFPQ_TMP"
     mv -f "$CFPQ_TMP" "$CFPQ_FILE"
     ```
  3. **Fail-closed `STAGE=assert_baked` verification (appended at END of `STAGE=assert_baked`):** Append **after** `test -x /usr/local/bin/soleur-github-app-key-check` (`:787`) so `apps/web-platform/infra/doppler-download-error-channel.mutation.py`'s exact 3-line top-of-`STAGE=assert_baked` anchor (`STAGE=assert_baked\nFAILED_FILE=soleur-boot-emit\ntest -x /usr/local/bin/soleur-boot-emit`) remains intact:
     ```sh
     FAILED_FILE=cloudflared-10-post-quantum.conf
     [ ! -L /etc/systemd/system/cloudflared.service.d ]
     [ ! -L /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf ]
     test -f /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf
     [ "$(stat -c %a /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf)" = 644 ]
     grep -qxF '[Service]' /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf
     grep -qxF 'Environment=TUNNEL_POST_QUANTUM=true' /etc/systemd/system/cloudflared.service.d/10-post-quantum.conf
     ```
  4. **JWT-scrubbed `soleur-wait-ready` service-timeout detail capture (0 B `user_data`):** In `soleur-wait-ready`'s `service` timeout branch (just before `soleur-boot-emit "$STAGE" fatal`), capture bounded unit state + last 5 journal lines into `${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail.d}/$STAGE` using `systemctl show -p ActiveState,SubState,Result,ExecMainStatus "$NAME"` (**never** `ExecStart` or `systemctl status`, which carry `--token <jwt>`) + `journalctl -u "$NAME" -n 5 --no-pager -o cat`, piped through `sed -E 's/--token[[:space:]]+[^[:space:]]+/--token REDACTED/g; s/eyJ[A-Za-z0-9._-]{20,}/REDACTED_JWT/g'`. `soleur-boot-emit` then applies its standard sanitizer + 180 B tail cap so `fresh-host-boot-trail.sh` surfaces SSH-free PQ handshake diagnostics instead of `<no detail>`.
  5. **Invariants preserved:** 0 bytes added to `cloud-init.yml`, `INS_IDX - NIC_IDX == 1` untouched, `kernel-currency.test.sh` `pre_forbidden` untouched, `Dockerfile` and `server.tf` `local.host_script_files` untouched, `: > /run/soleur-hostscripts.ok` remains the final line of `soleur-host-bootstrap.sh` (AC8).
- **File:** `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh`
  - Add Guard 2 assertions (ordering + unprivileged `/bin/sh` sandbox with argv-logging `install`/`chown` stubs verifying drop-in creation, mode `644`, `[Service]` + `Environment=TUNNEL_POST_QUANTUM=true`, symlink/mode/content mutants in `STAGE=assert_baked`, and `soleur-wait-ready` timeout detail + JWT redaction; zero unclosed `<<` literals in grep strings; cleanup via `trap`), and bump `MIN_ASSERTIONS` directly above the floor `if` to the exact new measured count.

### Phase 3 — CI `cloudflared access tcp` Bridge Hardening & Provenance
- **Files:** `.github/actions/cf-tunnel-ssh-bridge/action.yml` and `.github/actions/cf-tunnel-registry-bridge/action.yml`
  - Add an inline rationale comment above each `cloudflared access tcp` invocation documenting that `cloudflared 2026.10.4` `access tcp` does **not** accept `--post-quantum` and negotiates `X25519MLKEM768` by default under Go 1.27.3 `crypto/tls` (`tlsmlkem=1`).
  - Place `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` immediately before `cloudflared access tcp` in both actions so ambient Go/TLS vars cannot downgrade the bridge's WebSocket TLS handshake or leak keys. (Step-local bash builtin; zero change to `$GITHUB_ENV` or `cloudflared` argv; preserves `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`.)
- **File:** `apps/web-platform/infra/cloudflared.provenance.md`
  - Document `Go >= 1.24` (`X25519MLKEM768` default for `access tcp` + `TUNNEL_POST_QUANTUM=true` strict mode for `tunnel run`) as a co-invariant alongside the `2026.10.2` eMudhra advisory floor.
- **New Guard File:** `plugins/soleur/test/cloudflare-pqc-guard.test.sh` (Guard 1 — placed under `plugins/soleur/test/` for single registration in `scripts/test-all.sh`, automatic `COVERED_DIRS` inclusion in `guard-vacuity-floor.test.sh`, and CI trigger coverage across `.github/actions/*/action.yml` and `.github/workflows/*.yml`).

### Phase 4 — Tunnel Connector Census PQ Classification & Notify-Only Follow-Through
- **File:** `scripts/tunnel-connector-census.sh`
  - Add pure classifier `classify_conn_pqc <http_code> <body> -> "<verdict> <pq_connectors> <non_pq_connectors> <unreadable_connectors>"` (no unused `describe_conn_pqc` helper — YAGNI):
    - Rejects any non-`200` HTTP status, `.success != true`, or non-array `.result` -> `pq_unreadable -1 -1 -1`.
    - Selects active connectors: `[ .result[] | select((.conns | type) == "array" and (.conns | length) > 0) ]`.
    - **Anti-vacuity guard:** `0` active connectors -> `pq_unreadable 0 0 0` (never `pq_strict` during `zero_connectors`!).
    - For each active connector: `(.features | type) == "array"` and `([.features[] | select(type == "string" and . == "postquantum")] | length) > 0` -> `pq`; else if `(.features | type) == "array"` -> `miss`; else -> `unread`.
    - Precedence: `miss > 0` -> `pq_not_advertised $pq $miss $unread`; else `unread > 0` -> `pq_unreadable $pq $miss $unread`; else (`pq > 0`) -> `pq_strict $pq 0 0`.
- **File:** `.github/workflows/scheduled-inngest-health.yml` (job `connector_census`, step `id: census`, `name: Census tunnel connectors (ADR-114 I1)`)
  - Validate `TUNNEL_ID` against UUID regex `^[0-9a-fA-F-]{36}$` before URL/log interpolation (invalid/empty takes the existing `tunnel_id_unresolved` soft-exit arm).
  - Invoke `read -r PQC_VERDICT PQC_OK PQC_MISS PQC_UNREAD <<<"$(classify_conn_pqc "$CODE" "$BODY")"` with closed-enum fallback (`pq_strict|pq_not_advertised|pq_unreadable`, else `pq_unreadable -1 -1 -1`).
  - Write `echo "pqc_verdict=$PQC_VERDICT" >> "$GITHUB_OUTPUT"` on the main path AND `echo "pqc_verdict=pq_unreadable" >> "$GITHUB_OUTPUT"` on **both** early-exit arms (`doppler_read_failed` and `tunnel_id_unresolved`).
  - Append `pqc_verdict=$PQC_VERDICT pq_connectors=$PQC_OK non_pq_connectors=$PQC_MISS unreadable_pq_connectors=$PQC_UNREAD` to the main `SOLEUR_ORIGIN_HOST_CHURN verdict=` line AND `pqc_verdict=pq_unreadable` to **both** early-exit `SOLEUR_ORIGIN_HOST_CHURN verdict=` lines (all 3 `verdict=` lines uniform; the 4th `SOLEUR_ORIGIN_HOST_CHURN connector $line` detail line is unchanged).
  - **Do NOT add `pqc_verdict` to either P1 paging step's `if:` condition** (`File action-required on a broken connector invariant` and `File action-required on a below-floor connector version (eMudhra)`).
- **File:** `scripts/tunnel-connector-census.test.sh`
  - Add Guard 3 test battery for `classify_conn_pqc` (including `0`-connector anti-vacuity, mixed multi-connector, stale 0-conn non-PQ entry alongside active PQ entry, multi-element `.features`, substring decoy `"postquantum_v2"`, HTTP 500 / `success:false`, absent/null `.features`, plus step-scoped `scheduled-inngest-health.yml` check over all 3 `verdict=` lines and both paging `if:` blocks) AND add a canonical ADR-193 self-test + `MIN_CASES` floor (promoting it into `COVERED` firing suites).
- **New Follow-Through Script (`chmod 0755`) & Test:**
  - `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh` (notify-only per ADR-343 C1; **never exits `0` or `1`**):
    - Required env: `GH_TOKEN` (already wired in `scheduled-followthrough-sweeper.yml` with `actions: read`), `SOLEUR_FT_EARLIEST` (exact `YYYY-MM-DDTHH:MM:SSZ`, AP-027 fail-closed exit `3`).
    - Immediately after `set -uo pipefail`: `#7797` xtrace refusal (`exit 78`), structural `never-0 / never-1` `EXIT` trap (`exit 3`) + `TMPD` cleanup, `export LC_ALL=C`, and `unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE CURL_HOME GH_HOST GH_ENTERPRISE_TOKEN GITHUB_TOKEN HOSTALIASES LOCALDOMAIN RES_OPTIONS`.
    - **Step 1 (Cutover anchor):** Query completed `apply-web-platform-infra.yml` runs filtered client-side on `.head_branch == "main"`, `.head_repository.full_name == $repo`, `.status == "completed"`, `.event == "workflow_dispatch"`, created `>= $SOLEUR_FT_EARLIEST` (with `-L` truncation guard `exit 3` and jobs `.total_count > (.jobs|length)` guard `exit 3`). Inspect `web_host_replace` job's `Surface fresh-host Sentry breadcrumb trail` step (ignoring `plan_only=true` runs where the trail step has `conclusion == "skipped"`, using `web-first-deploy-10585.sh`'s `gh run view --job --log` + `UNKNOWN STEP` `##[group]Run` recovery) for emitted `web-host-replace web-2` + `fresh_boot_ready`, extracting the newest `replace_ready_ts`. If none found -> exit **`2` (`NOT YET: awaiting web_host_replace on web-2`)**.
    - **Step 2 (Post-replace census reads):** Query completed `scheduled-inngest-health.yml` runs filtered client-side on `.head_branch == "main"`, `.head_repository.full_name == $repo`, `.status == "completed"`, `.event` in `["schedule", "workflow_dispatch"]` (critical: `watchdog-dispatch-clock.ts` triggers it via `workflow_dispatch` every 15 min!), with pagination-truncation guard `exit 3`. For each run, select the unique `connector_census` job (asserting count `== 1`) with **`census_job.started_at > replace_ready_ts`** (strictly greater — never `completed_at`!). If zero post-replace runs exist -> exit **`2` (`NOT YET: awaiting post-replace scheduled-inngest-health census`)**.
    - **Step 3 (Per-step log parse & state machine):** Resolve step `Census tunnel connectors (ADR-114 I1)` (asserting count `== 1`) to `step_no`, fetch **only** that step's log via `gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${job_id}/steps/${step_no}/logs"`, strip `\r` and UTF-8 BOM `\357\273\277`, drop ANSI-prefixed (`ESC`) echoed source and `##[` lines, and match full-line anchored `CHURN_MAIN_RE` / `CHURN_EARLY_RE` requiring cardinality `== 1` (`0` or `>=2` -> `exit 3`). Evaluate all post-replace runs in chronological order:
      - Any post-replace run with `pqc_verdict=pq_not_advertised` -> exit **`5` (`ACTION REQUIRED: PQC_REGRESSION`)**.
      - `>=2` consecutive post-replace runs with `verdict=ok count=1 pqc_verdict=pq_unreadable` and `unreadable_pq_connectors>=1` -> exit **`5` (`ACTION REQUIRED: PQC_FEATURES_ABSENT_IN_CF_API`)** (loud escalation if Cloudflare's live `/connections` schema omits `.features`).
      - Newest post-replace run has `verdict=ok`, `count=1`, `version_verdict=versions_ok`, `pqc_verdict=pq_strict`, `pq_connectors>=1`, `non_pq_connectors=0`, `unreadable_pq_connectors=0` -> exit **`5` (`ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP`)**.
      - Otherwise (single transient `pq_unreadable` / `census_unavailable` / `zero_connectors` / `multi_connector` / `below_floor` / API error) -> exit **`3` (`CANNOT ESTABLISH`)**.
    - **Public-comment output containment:** Emit ONLY validated integer run/job IDs, UTC ISO timestamps, constructed `https://github.com/${REPO}/actions/runs/${run_id}` URLs, and closed-enum reason slugs — never echo raw log lines or raw `gh` stderr.
  - `scripts/followthroughs/cloudflared-pq-tunnel-13770.test.sh` (Guard 4 — see `## Guard Contract`).
  - **Post-merge tracker issue:** File a `follow-through` issue carrying `<!-- soleur:followthrough script=scripts/followthroughs/cloudflared-pq-tunnel-13770.sh earliest=<YYYY-MM-DDTHH:MM:SSZ> secrets=GH_TOKEN -->` (matching `#13840` for `#13769`).

### Phase 5 — Encryption-Posture Ledger & CI Test Registry Lockstep
- **File:** `scripts/encryption-posture-ledger.json`
  1. **Update `"Cloudflare edge -> web hosts origin for app.soleur.ai ..."`:**
     - Add `apps/web-platform/infra/cloudflare-settings.tf (cloudflare_zone_settings_override.soleur_ai min_tls_version = "1.2", tls_1_3 = "on", zero_rtt = "off")` to `enforced_at`.
     - Preserve `"disclosed_as": "docs/legal/privacy-policy.md:Encryption in transit"`, `"min_tls_version": "1.2"`, `"pqc_kex": "classical-exception"`, `"cert_verification": "on"`.
     - Update `pqc_evidence` with the 2026-12-10 live edge `X25519MLKEM768` measurement (`soleur.ai`, `app.soleur.ai` via `scripts/probe-pqc-compliance.sh`), `cloudflare-settings.tf` TLS 1.3 + `zero_rtt = "off"` pin, and `#13769` Node 24 / OpenSSL 3.5+ origin capability (`origin_tls_kex_cap=X25519MLKEM768`), noting `min_tls_version = "1.2"` preserves classical fallback.
     - Retarget `pqc_exception.tracking_issue` from `"#13770"` to `"#13779"` (`expires_on`: `"2027-03-06"`).
  2. **Update `"dedicated inngest host -> web-platform app sdk_url poll ..."`:**
     - **Preserve `.connection` prefix and `.in_transit.does_not_defend` verbatim** (required by `apps/web-platform/test/seo-config-rules.test.ts` and `apps/web-platform/infra/inngest-replace-preflight.test.sh` which check `"verified for Inngest v1.53.0 linux amd64 only"`).
     - Add `apps/web-platform/infra/cloudflare-settings.tf (min_tls_version = "1.2", tls_1_3 = "on", zero_rtt = "off")` to `enforced_at`.
     - Preserve `"disclosed_as": "not-publicly-claimed"`, `"min_tls_version": "1.2"`, `"pqc_kex": "classical-exception"`, `"cert_verification": "on"`, no `exception` key.
     - Update `pqc_evidence` and retarget `pqc_exception.tracking_issue` to `"#13779"` (`expires_on`: `"2027-03-06"`).
  3. **Add new connection row `"web-2 cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel)"`:**
     - `enforced_at`: `apps/web-platform/infra/soleur-host-bootstrap.sh (/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf Environment=TUNNEL_POST_QUANTUM=true); apps/web-platform/infra/cloud-init.yml (pinned cloudflared 2026.10.4 .deb + web_tunnel_connector gate); apps/web-platform/infra/tunnel.tf; scripts/tunnel-connector-census.sh (classify_conn_pqc)`
     - `in_transit`:
       - `tls`: `"TLS 1.2+ pre-replace (QUIC UDP/7844 TLS 1.3 or HTTP/2 TCP/7844 fallback); transitions to TLS 1.3 PostQuantumStrict (TUNNEL_POST_QUANTUM=true: X25519MLKEM768 / P256Kyber768Draft00 only, no classical fallback) once web-2 completes web_host_replace"`
       - `cert_verification`: `"on"`
       - `does_not_defend`: `"Cloudflare terminating the tunnel at the edge (disclosed processor); final private-network hops beyond web-2 (webhook :9000 tracked #13782, zot :5000 accepted under #10136); a compromised web-2 host or leaked tunnel token; pre-replace classical fallback until web-2 web_host_replace completes and live census proves postquantum"`
       - `disclosed_as`: `"not-publicly-claimed"`
       - `min_tls_version`: `"1.2"` *(pre-replace honesty per Security #7; flipped to `"1.3"` alongside `pqc_kex: "hybrid-mlkem"` in the post-verification ledger-flip PR)*
       - `pqc_kex`: `"classical-exception"`
       - `pqc_evidence`: `"TUNNEL_POST_QUANTUM=true systemd drop-in committed in soleur-host-bootstrap.sh (#13770); awaiting post-merge web-platform release + web-2 web_host_replace and live /connections .features postquantum verification via scripts/followthroughs/cloudflared-pq-tunnel-13770.sh"`
       - `pqc_exception`: `{ "justification": "PostQuantumStrict drop-in activates on web-2 only after immutable cattle replace (web_host_replace); held at min_tls_version 1.2 + classical-exception until live control-plane census verifies FeaturePostQuantum=postquantum per ADR-343 C1.", "tracking_issue": "#13770", "reevaluate_when": "scripts/followthroughs/cloudflared-pq-tunnel-13770.sh emits VERIFIED_READY_FOR_LEDGER_FLIP after web-2 web_host_replace (verdict=ok count=1 version_verdict=versions_ok pqc_verdict=pq_strict) or expires_on is reached", "expires_on": "2027-03-06" }`
  4. **Update `providers[Cloudflare]` (`scripts/encryption-posture-ledger.json`):** Update `notes` to reflect Wave 1.3 `cloudflare-settings.tf` pinned + `web-2` tunnel PQ drop-in committed awaiting post-replace live verification, retaining `"tracking_issue": "#13770"` until the post-replace ledger-flip PR retires `#13770`.
  5. **Update `soleur_endpoints[]`:** Append `ssh.soleur.ai`, `deploy.soleur.ai`, and `registry.soleur.ai` (`port: 443`, `protocol: "tls"`, `expected_kex_group: "X25519MLKEM768"`, `probe_status: "active"`, citing 2026-12-10 live measurement + CI bridge edge leg).
- **Test Registry Lockstep (exact, verified against `lint-orphan-test-suites.sh`, `lint-encryption-posture.test.sh`, and `guard-vacuity-floor.test.sh`):**
  - `scripts/test-all.sh`: register `plugins/soleur/test/cloudflare-pqc-guard.test.sh` AND `scripts/followthroughs/cloudflared-pq-tunnel-13770` (single registration surface; zero double-registration).
  - `scripts/lib/test-affected-paths.sh`:
    - Add `AFFECTED_PLUGINS_SOLEUR_TEST_CLOUDFLARE_PQC_GUARD_TEST_SH_PATHS` covering `plugins/soleur/test/cloudflare-pqc-guard.test.sh`, `apps/web-platform/infra/cloudflare-settings.tf`, `apps/web-platform/infra/cloudflared.provenance.md`, `glob:.github/actions/*/action.yml`, `glob:.github/workflows/*.yml`, and `scripts/lib/test-affected-paths.sh`. *(Note: because this declaration uses globs, local `test-all.sh --affected` may degrade to the full battery — substitute targeted consumer suites + ratchets locally and rely on CI's full battery per `plan-sharp-edges.md`.)*
    - Add `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_CLOUDFLARED_PQ_TUNNEL_13770_PATHS` (mirroring `web-platform-node24-pqc-13769`).
    - Add `"scripts/tunnel-connector-census.sh"` to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` (mandatory for `lint-encryption-posture.test.sh` `PQC-PARITY`!).
    - Add `".github/workflows/scheduled-inngest-health.yml"` to `AFFECTED_SCRIPTS_TUNNEL_CONNECTOR_CENSUS_PATHS`.
  - `scripts/guard-vacuity-floor.test.sh`: **zero edits to `PROMOTED_FILES`** (both new suites live under `COVERED_DIRS`: `plugins/soleur/test/` and `scripts/`); increment `MIN_FIRING_SUITES` by **`+3`** (`76 -> 79`: `cloudflare-pqc-guard.test.sh`, `cloudflared-pq-tunnel-13770.test.sh`, and newly floor-bearing `tunnel-connector-census.test.sh`).
  - `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`: add duration entries for both new suites and run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.

---

## Infrastructure (IaC)

*(Reviewed by `soleur:engineering:infra:terraform-architect`, Plan Phase 2.8)*

1. **Terraform Changes:**
   - `apps/web-platform/infra/cloudflare-settings.tf`: add `min_tls_version = "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` inside `cloudflare_zone_settings_override.soleur_ai.settings`. Zero changes to `destroy-guard-filter-web-platform.jq` (Clause 3 counts only `.settings[]?.security_header[]?`), zero changes to `tests/scripts/fixtures/tfplan-web-platform-real-baseline.json` (already contains all three values), zero changes to `terraform-target-parity.test.ts`.
   - `apps/web-platform/infra/soleur-host-bootstrap.sh`: atomic symlink-safe drop-in authoring `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` + JWT-scrubbed `soleur-wait-ready` service-timeout detail (`0 B` `user_data` cost; updates `local.host_scripts_content_hash` automatically; zero edits to `server.tf`, `Dockerfile`, or `cloud-init.yml`).
   - `infra/rundevoo-run/`: untouched (deferred to `#12972` per CTO T1(b); avoids 4-file destroy-guard lockstep churn on a parked zone).
2. **Apply Path (Zero SSH Mutations):**
   - **Per-merge auto-apply:** `.github/workflows/apply-web-platform-infra.yml` (`apply` job) automatically applies `-target=cloudflare_zone_settings_override.soleur_ai` on push to `main` (`destroy_count = 0`).
   - **Image publish & `web-2` immutable cattle cutover:** Because `hcloud_server.web` has `lifecycle.ignore_changes = [user_data, ssh_keys, image, placement_group_id]`, `soleur-host-bootstrap.sh` reaches `web-2` only via cattle replace:
     1. Merge PR -> `.github/workflows/web-platform-release.yml` builds, pushes to GHCR, mirrors to Zot, and deploys `vNEW` to `web-1` (matching the new `local.host_scripts_content_hash`).
     2. Within 15 min of merge (pre-cutover `.features` check), confirm live `scheduled-inngest-health.yml` emits `verdict=ok count=1 ... pqc_verdict=pq_not_advertised non_pq_connectors=1 unreadable_pq_connectors=0` (proves Cloudflare's live `/connections` API populates `.features` before starting the cutover).
     3. Record pre-cutover `vPRIOR` (already in Zot + GHCR) and confirm no overlapping `web-platform-release.yml` / `reusable-release.yml` / `build-inngest-*` / `git-data-cutover.yml` / `registry-zot-inventory.yml` / `jump-dial-probe.yml` runs are in progress.
     4. Dispatch `.github/workflows/apply-web-platform-infra.yml` (`apply_target=web-host-replace`, `web_host_key=web-2`, `confirm=REPLACE-web-2`, `plan_only=false`; gated by `web-platform-infra-apply` environment approval, `ci_key_rotation_gate`, `web_host_replace_gate`, `host-image-coherence-preflight.sh`, and `stock_preflight_gate`).
     5. **Mandatory immediate SSH host-key re-capture:** Because Terraform-mode `.github/actions/cf-tunnel-ssh-bridge/action.yml` verifies every web target's committed host key (`web-1` and `web-2`) before running Terraform, replacing `web-2` blocks all Terraform-mode `cf-tunnel-ssh-bridge` workflows (including `web-1` remediation workflows `apply-deploy-pipeline-fix.yml`, `vector_redeliver`, and `apply-web-platform-infra.yml` SSH stage) with `target_hostkey_mismatch target=web-2` until `scripts/capture-web-2-host-key.sh <web-2-public-ipv4>` is run from an `ADMIN_IPS`-allowlisted host and its pin-update PR merges. Confirm operator `ADMIN_IPS` readiness before starting step 4 and run `scripts/capture-web-2-host-key.sh` immediately after **both** a healthy rollout and any rollback replace.
3. **Host Fan-Out & Rollback:**
   - Single connector invariant (ADR-114 I1): `var.web_hosts` grants `tunnel_connector = true` exclusively to `web-2`. `web-1` (`app.soleur.ai` origin, LUKS-pinned, refused by name in `web_host_replace`) is 100% untouched.
   - `10-post-quantum.conf` sets `TimeoutStartSec=60` alongside `Environment=TUNNEL_POST_QUANTUM=true` so `cloudflared 2026.10.4`'s `cloudflared service install` (upstream default `TimeoutStartSec=15` + `defer removeTokenFile`) does not delete `/etc/cloudflared/token` during >15s QUIC->HTTP/2 PQ fallback.
   - **Rollback:** `web_host_replace` calls Hetzner API, R2 state, Doppler, and GHCR directly — it never traverses the Cloudflare Tunnel. If `web-2` boots dark at `cloudflared_ready`: revert the `#13770` `soleur-host-bootstrap.sh` commit on `main` (restoring `local.host_scripts_content_hash` to match `vPRIOR` already in Zot), dispatch `apply-web-platform-infra.yml` with `apply_target=web-host-replace`, `web_host_key=web-2`, `confirm=REPLACE-web-2`, `image_tag=<vPRIOR>` — zero Zot push required even during a total tunnel outage — and immediately run `scripts/capture-web-2-host-key.sh` + merge the updated `web-2-ssh-host-key.pub` pin to restore Terraform-mode `cf-tunnel-ssh-bridge` `web-1` remediation workflows. Freeze unrelated edits to `local.host_script_files` between merge and `web-2` PQ verification so this rollback hash stays exact.
4. **Distinctness & Drift Safeguards:**
   - `cloudflare_zone_settings_override.soleur_ai` uses the dedicated narrow-scope provider alias `cloudflare.zone_settings` (`CF_API_TOKEN_ZONE_SETTINGS`, `Zone Settings:Edit` on `soleur.ai` only) with no `ignore_changes` -> 12h drift detection via `scheduled-terraform-drift.yml`.
   - `hcloud_server.web` `ignore_changes = [user_data]` makes Terraform structurally blind to live `10-post-quantum.conf` presence; live control-plane verification via `scheduled-inngest-health.yml` (`classify_conn_pqc`) + `cloudflared-pq-tunnel-13770.sh` closes that blind spot.
5. **Vendor-Tier Reality Check:**
   - `min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"`, Automatic Origin PQC (`ssl = "strict"`), edge `X25519MLKEM768`, and `cloudflared` `TUNNEL_POST_QUANTUM=true` are all included on Cloudflare's Free/Pro tier (no Enterprise or Advanced Certificate Manager dependency). Custom cipher lists and "reject classical TLS 1.3" edge toggles are not attempted.

---

## Downtime & Cutover

*(Deepen-plan Phase 4.55 / SpecFlow verified)*

- **End-user traffic (`app.soleur.ai`, `soleur.ai`):** **ZERO downtime.** `cloudflare_zone_settings_override.soleur_ai` applies in-place (matching live `"1.2"` / `"on"` / `"off"`), and `app.soleur.ai` is a proxied A record pointing directly to `web-1` (`dns.tf`), never traversing the `cloudflared` tunnel.
- **Management-plane tunnel (`deploy.soleur.ai`, `ssh.soleur.ai`, `registry.soleur.ai`) & Terraform SSH bridge:** **Bounded ~6–10 minute tunnel dark window** during post-merge `web_host_replace` of `web-2` (destroy-before-create per `web-hosts-generic.test.sh` + ADR-326 `kernel_settle` single reboot; worst-case boot budget `SOLEUR_FRESH_BOOT_WINDOW_SECONDS=1140s`), followed by a **Terraform-mode `cf-tunnel-ssh-bridge` blackout** (`target_hostkey_mismatch target=web-2` affecting `web-1` remediation workflows `apply-deploy-pipeline-fix.yml`, `vector_redeliver`, and `apply-web-platform-infra.yml` SSH stage) until `scripts/capture-web-2-host-key.sh` is run from an `ADMIN_IPS` host and merged.
  - **Pre-cutover checks:** (1) `web-platform-release.yml` for the merged commit completed 100% green (GHCR + Zot mirror + `web-1` `/health` at `vNEW`); (2) live `scheduled-inngest-health.yml` post-merge tick emits `pqc_verdict=pq_not_advertised non_pq_connectors=1 unreadable_pq_connectors=0` (proving `.features` is populated in Cloudflare's live API); (3) pre-cutover `vPRIOR` recorded; (4) zero conflicting in-progress runs (`web-platform-release.yml`, `reusable-release.yml`, `build-inngest-*`, `git-data-cutover.yml`, `registry-zot-inventory.yml`, `jump-dial-probe.yml`); (5) `ADMIN_IPS` host-key pin-refresh path (`scripts/capture-web-2-host-key.sh` -> PR merge) ready for immediate post-replace (and post-rollback if triggered) execution.
  - **Expected transient alert:** `scheduled-inngest-health.yml` runs every 15 minutes (~40–65% chance of ticking mid-cutover). If it ticks while `web-2` is rebuilding, it files `[ci/tunnel-connector-drift] Tunnel has ZERO live connectors` and its existing `Auto-resolve` step closes the issue automatically on the next 15-min tick once new `web-2` connects.
  - **Fail-closed cutover gate & diagnostics:** `soleur-wait-ready service cloudflared cloudflared_ready || exit 1` + JWT-scrubbed timeout detail + `fresh-host-boot-trail.sh` surfaces startup failures within ~90s of service install, and `scheduled-inngest-health.yml` provides the authoritative 15-min edge-registration & PQ verdict.
  - **Production-mutating authorization:** Dispatching `apply-web-platform-infra.yml` `apply_target=web-host-replace` on `web-2` is gated by the `web-platform-infra-apply` GitHub Environment approval (recorded in `decision-challenges.md` as `operator (production-mutating)`).

---

## User-Brand Impact

*(Per `hr-weigh-every-decision-against-target-user-impact`; CPO Phase 2.5 sign-off: **APPROVED WITH CONDITIONS** — all 5 conditions satisfied below)*

- **Worst the target user experiences if this fails (loudly or silently):**
  - *If `min_tls_version` were raised to `"1.3"` (rejected):* Legacy browsers, corporate proxies, or external TLS 1.2 webhooks (Stripe, GitHub, Inngest) silently fail TLS handshakes, breaking user logins or billing/automation callbacks. **Mitigated:** `min_tls_version = "1.2"` + `tls_1_3 = "on"` + `zero_rtt = "off"` preserves full TLS 1.2 fallback while blocking 0-RTT replay (CPO Condition 1).
  - *If `web-2` `PostQuantumStrict` fails to connect during `web_host_replace`, or immediately after any `web_host_replace` (healthy or rollback):* Users on `app.soleur.ai` and `soleur.ai` experience **zero immediate outage** (`web-1` serves 100%), but Soleur loses CI deploy and incident-remediation channels (`deploy.`, `ssh.`, `registry.`) during the ~6–10 min rebuild AND Terraform-mode `cf-tunnel-ssh-bridge` workflows for `web-1` fail closed at `target_hostkey_mismatch target=web-2` until `scripts/capture-web-2-host-key.sh` is run from an `ADMIN_IPS` host and merged. **Mitigated:** `TimeoutStartSec=60` in `10-post-quantum.conf` prevents `cloudflared service install`'s 15s `removeTokenFile` bricking during QUIC->HTTP/2 PQ fallback; fail-closed `cloudflared_ready` boot gate + redacted Sentry diagnostics + 15-min `zero_connectors` P1 alert + tunnel-independent `web_host_replace` rollback to `vPRIOR` + pre-cutover `ADMIN_IPS` check + mandatory immediate `capture-web-2-host-key.sh` pin PR after both rollout and rollback (CPO Conditions 2 & 3).
  - *If `soleur-wait-ready` journal/state timeout diagnostics or public Actions census logs leaked tunnel tokens or credentials:* A leaked `soleur-web-platform` tunnel token allows rogue connector registration reaching management-plane ingress. **Mitigated:** central redaction in `soleur-boot-emit` (plus belt-and-suspenders `LC_ALL=C` redaction in `soleur-wait-ready` before writing `0700` `$DDIR/$STAGE`) strips `--token`, `--token=`, `TUNNEL_TOKEN=`, decoded JSON `"s":"..."`, and Base64/JWT tokens (`eyJ...`) before Sentry or public `fresh-host-boot-trail.sh` output; `systemctl show` excludes `ExecStart`/`Environment` and is emitted last so `tail -c 180` preserves unit state; `SOLEUR_ORIGIN_HOST_CHURN` and `cloudflared-pq-tunnel-13770.sh` emit only closed-enum verdicts, integers, and constructed run URLs.
  - *If premature public PQC claims shipped before Wave 4 verification:* Trust erosion with early solo-founder cohort (brand-guide #1 objection) and legal misrepresentation risk. **Mitigated:** zero edits to `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `README.md`, `llms.txt`, marketing, or UI; honest ledger grading under ADR-343 C1–C6 (CPO Conditions 4 & 5).
- **Brand-survival threshold:** `single-user incident` (inherited from ADR-343 / Epic `#13780`; `requires_cpo_signoff: true`; `user-impact-reviewer` required at review time).

---

## Observability

```yaml
liveness_signal:
  - "Weekly zero-secret pqc-provider-probe in .github/workflows/scheduled-terraform-drift.yml (workflow run log + ::error::) probing soleur_endpoints[] including soleur.ai, app.soleur.ai, ssh.soleur.ai, deploy.soleur.ai, and registry.soleur.ai for TLS 1.3 X25519MLKEM768."
  - "15-minute Cloudflare Tunnel connector census in .github/workflows/scheduled-inngest-health.yml (connector_census job, workflow run log) emitting SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok pqc_verdict=pq_strict."
  - "12-hour Terraform drift check in .github/workflows/scheduled-terraform-drift.yml (workflow run log + ::error::) monitoring cloudflare_zone_settings_override.soleur_ai (min_tls_version, tls_1_3, zero_rtt)."

error_reporting:
  - "Fresh-host boot failures emit Sentry events via soleur-boot-emit (sentry-correlation / Sentry) with JWT-scrubbed detail from /run/soleur-stage-detail.d/cloudflared_ready surfaced in workflow run log by apps/web-platform/infra/scripts/fresh-host-boot-trail.sh."
  - "Tunnel connector outages (zero_connectors / multi_connector) and below-floor cloudflared versions open P1 action-required GitHub issues from .github/workflows/scheduled-inngest-health.yml (workflow run log + ::error::)."
  - "Post-replace PQ verification, regressions, and persistent .features absence report via notify-only exit 5 comments from scripts/followthroughs/cloudflared-pq-tunnel-13770.sh in .github/workflows/scheduled-followthrough-sweeper.yml (workflow run log)."

failure_modes:
  - mode: "Cloudflare soleur.ai edge TLS 1.3 disabled or zero_rtt enabled out-of-band"
    detection: "scheduled-terraform-drift.yml 12h plan drift + weekly pqc-provider-probe (workflow run log + ::error::)"
    alert_route: "GitHub drift/regression issue (ci/infra-drift / pqc-provider-probe)"
  - mode: "web-2 cloudflared PostQuantumStrict fails to start or connect during web_host_replace"
    detection: "soleur-wait-ready service cloudflared timeout -> soleur-boot-emit cloudflared_ready fatal with JWT-scrubbed systemctl/journalctl detail (Sentry + fresh-host-boot-trail.sh workflow run log) + 15-min connector_census zero_connectors (workflow run log)"
    alert_route: "web_host_replace workflow red (::error::) + P1 [ci/tunnel-connector-drift] action-required issue within 15 min; post-boot journald also ships via vector"
  - mode: "Post-replace connector drops FeaturePostQuantum (pq_not_advertised)"
    detection: "scheduled-inngest-health.yml SOLEUR_ORIGIN_HOST_CHURN pqc_verdict=pq_not_advertised (workflow run log) graded by scripts/followthroughs/cloudflared-pq-tunnel-13770.sh"
    alert_route: "Notify-only exit 5 ACTION REQUIRED: PQC_REGRESSION comment on follow-through tracker"
  - mode: "Cloudflare /connections API omits .features field in production"
    detection: "Pre-cutover check on first post-merge scheduled-inngest-health.yml tick (workflow run log) + >=2 consecutive post-replace verdict=ok count=1 pqc_verdict=pq_unreadable ticks in cloudflared-pq-tunnel-13770.sh"
    alert_route: "Notify-only exit 5 ACTION REQUIRED: PQC_FEATURES_ABSENT_IN_CF_API comment on follow-through tracker (single transient unreadable remains soft exit 3)"
  - mode: "CI bridge regresses (--post-quantum passed to access tcp or GODEBUG tlsmlkem=0 set)"
    detection: "plugins/soleur/test/cloudflare-pqc-guard.test.sh + .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh in CI (workflow run log + ::error::)"
    alert_route: "Required PR check red before merge"

logs:
  - "workflow run log: SOLEUR_ORIGIN_HOST_CHURN verdict=... pqc_verdict=pq_strict|pq_not_advertised|pq_unreadable pq_connectors=... non_pq_connectors=... unreadable_pq_connectors=... (closed-enum, 8-char tunnel prefix only, zero PII/tokens)."
  - "Sentry + workflow run log (fresh-host-boot-trail.sh): soleur-boot-emit stages cloudflared_pq, cloudflared_ready (with JWT-scrubbed ActiveState/SubState/Result/ExecMainStatus + last 5 journal lines on timeout), fresh_boot_ready."
  - "vector (host journald -> Better Stack Logs): steady-state soleur-web-2 cloudflared service logs post-boot."
  - "cli-stdout-artifact: scripts/probe-pqc-compliance.sh --host <hostname> single-line verdict output."

discoverability_test:
  command: bash scripts/probe-pqc-compliance.sh --host app.soleur.ai
  expected_output: "verdict: clean"
```

---

## Encryption Posture

- **At rest:** Unchanged (zero new persistent data stores, volumes, or secrets introduced).
- **In transit:**
  - **`Cloudflare edge -> web hosts origin for app.soleur.ai` (updated):** `min_tls_version: "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` pinned in `apps/web-platform/infra/cloudflare-settings.tf`, `cert_verification: "on"` (`ssl = "strict"` in `seo-config-rules.tf`), `pqc_kex: "classical-exception"` (`pqc_exception` retargeted to `#13779`, `expires_on: "2027-03-06"`), `disclosed_as` preserved at `"docs/legal/privacy-policy.md:Encryption in transit"` (classical TLS only, zero PQC wording added). `does_not_defend` explicitly retains Cloudflare edge termination, port 80 / absence of Authenticated Origin Pulls (`#12743`), and classical TLS 1.2 client fallback.
  - **`dedicated inngest host -> web-platform app sdk_url poll` (updated):** `min_tls_version: "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` pinned in `cloudflare-settings.tf`, `cert_verification: "on"`, `pqc_kex: "classical-exception"` (`pqc_exception` retargeted to `#13779`, `expires_on: "2027-03-06"`), `disclosed_as: "not-publicly-claimed"`, `.connection` prefix and `does_not_defend` (`"verified for Inngest v1.53.0 linux amd64 only"`) preserved verbatim.
  - **`web-2 cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel)` (new row):** `min_tls_version: "1.2"` (pre-replace honesty), `cert_verification: "on"`, `pqc_kex: "classical-exception"` (`pqc_exception` tracking `#13770`, `expires_on: "2027-03-06"`, reevaluate when `cloudflared-pq-tunnel-13770.sh` emits `VERIFIED_READY_FOR_LEDGER_FLIP`, flipping both `min_tls_version` -> `"1.3"` and `pqc_kex` -> `"hybrid-mlkem"`), `disclosed_as: "not-publicly-claimed"`. `does_not_defend`: Cloudflare edge termination, final private-net plaintext hops beyond `web-2` (`#13782`, `#10136`), compromised `web-2` host / leaked tunnel token, and pre-replace classical fallback until `web_host_replace` completes.
  - **CI `cloudflared access tcp` bridges (`ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai`):** Enrolled in `soleur_endpoints[]` (`expected_kex_group: "X25519MLKEM768"`, `probe_status: "active"`), guarded against `--post-quantum` flag crash and `(tlsmlkem|tlskyber)=0` downgrade.
- **ADR-343 C1–C6 Compliance:** Zero public PQC claims; zero edits to `docs/legal/` or `plugins/soleur/docs/pages/legal/`; Layer A `python3 scripts/lint-encryption-posture.py --repo-sweep` green.

---

## Architecture Decision (ADR/C4)

- **Governing ADR:** `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`) already governs Epic `#13780` Wave 1.3 and all claimability/ledger rules. No new ADR is required.
- **C4 Diagram Completeness Check (`knowledge-base/engineering/architecture/diagrams/`):**
  - Inspected `model.c4`, `views.c4`, and `spec.c4` and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13 passed, 0 failed).
  - `#13770` introduces **zero** new C4 containers, components, external systems, or edges — it hardens TLS/KEX settings on the already-modeled Cloudflare Edge, `web-2` `cloudflared` connector, and CI bridge edges. Therefore **no C4 edit is required** (and `c4-count-parity.test.sh` remains 13/13 green).

---

## Guard Contract

### Guard 1 — Cloudflare TLS 1.3, Zero-RTT, & CI Bridge PQC Invariant (`plugins/soleur/test/cloudflare-pqc-guard.test.sh`)

**Property.** `cloudflare_zone_settings_override.soleur_ai` in `apps/web-platform/infra/cloudflare-settings.tf` pins `min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"`, and `always_use_https = "off"` on active HCL lines; every `.github/actions/cf-tunnel-*-bridge/action.yml` bridge scrubs `GODEBUG` (plus `SSLKEYLOGFILE`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `TUNNEL_POST_QUANTUM`) strictly before `cloudflared access tcp` inside the same step and never passes `--post-quantum` or `TUNNEL_POST_QUANTUM` to `access tcp`; no workflow or action under `.github/` sets `(tlsmlkem|tlskyber)=0` (in either YAML colon or `=` syntax); and `apps/web-platform/infra/cloudflared.provenance.md` documents the `Go >= 1.24` co-invariant.

**Assembly.** Runs over the `#`/`//`/`/* */` comment-stripped, brace-balanced `settings {}` block of `cloudflare_zone_settings_override.soleur_ai` in `apps/web-platform/infra/cloudflare-settings.tf`; every `.github/actions/cf-tunnel-*-bridge/action.yml` discovered via glob (cardinality floor `>= 2`) parsed with `yaml.safe_load` and step-scoped (including an executed sub-test with `GODEBUG=tlsmlkem=0` exported and stubbed `cloudflared` verifying `${GODEBUG-UNSET}`); all `.github/workflows/*.yml` and `.github/actions/**/*.{yml,sh}` (excluding `*.test.sh`, with file-count floor) scanned for `(tlsmlkem|tlskyber)=0`; and `apps/web-platform/infra/cloudflared.provenance.md`. Uses canonical ADR-193 self-test + call-site `CASES` accounting + literal `MIN_CASES` immediately above `if` reported via `printf '[FATAL] assertion floor...' + exit 1` (auto-covered by `COVERED_DIRS` in `guard-vacuity-floor.test.sh`).

**Mutation matrix:**

| # | Mutant | Expected Verdict | Why It Must Fail |
|---|---|---|---|
| 1 | Change `tls_1_3 = "on"` to `"zrt"` or `# tls_1_3 = "on"` (comment decoy), OR change `zero_rtt = "off"` to `"on"` in `cloudflare-settings.tf` | RED | Prevents 0-RTT replay exposure and comment-only decoy pinning. |
| 2 | Change `min_tls_version = "1.2"` to `"1.3"` or `"1.1"` in `cloudflare-settings.tf` | RED | Enforces CTO T1(a) / ADR-343 §1 classical-fallback floor without permitting TLS 1.1 downgrade. |
| 3 | Add `--post-quantum` to `cloudflared access tcp` in the **second** bridge (`.github/actions/cf-tunnel-registry-bridge/action.yml`) | RED | Proves glob assembly covers every `cf-tunnel-*-bridge` member, not only `cf-tunnel-ssh-bridge`. |
| 4 | Remove `unset GODEBUG` from `cf-tunnel-ssh-bridge/action.yml` (or move it to another step) OR add `GODEBUG: tlsmlkem=0` (YAML colon syntax) to any `.github/workflows/*.yml` | RED | Blocks silent Go `crypto/tls` ML-KEM downgrade on CI bridges across both YAML and shell spellings. |
| 5 | Neuter the suite's dispatch / delete assertion calls so fewer than `MIN_CASES` run (or neuter `fail()`) | RED (`exit 1` / `exit 2`) | Dispatch-vacuity + ADR-193 instrument self-test proves the suite cannot exit 0 having checked nothing. |

### Guard 2 — `soleur-host-bootstrap.sh` `10-post-quantum.conf` Drop-In, Fail-Closed Assert, & Timeout Diagnostics (`apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh`)

**Property.** `apps/web-platform/infra/soleur-host-bootstrap.sh` atomically and symlink-safely writes `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`[Service]` + `Environment=TUNNEL_POST_QUANTUM=true`, `0644 root:root`) under `STAGE=cloudflared_pq` after `soleur-github-app-key-check` and immediately before `STAGE=assert_baked` (preserving `AC21_NEXT` and `doppler-download-error-channel.mutation.py`'s top-of-`assert_baked` anchor), fails closed in `STAGE=assert_baked` on missing/symlink/bad-mode/missing-`[Service]`/bad-value drop-ins, and captures JWT-scrubbed unit state + journal tail into `${SOLEUR_STAGE_DETAIL_DIR}/$STAGE` on `soleur-wait-ready` service timeout.

**Assembly.** Extends `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` (without introducing any unclosed `<<` phantom-heredoc literals) with (a) non-comment line-order assertions (`soleur-github-app-key-check` < `STAGE=cloudflared_pq` < `STAGE=assert_baked` < `/run/soleur-hostscripts.ok`), and (b) unprivileged `/bin/sh` sandboxed `TMPDIR` execution (cleaned via `trap`, with argv-logging `install`/`chown` stubs) exercising `STAGE=cloudflared_pq`, `STAGE=assert_baked` (5 mutants), and `soleur-wait-ready` timeout detail capture + JWT scrubbing, with `MIN_ASSERTIONS` bumped directly above the floor `if`.

**Mutation matrix:**

| # | Mutant | Expected Verdict | Why It Must Fail |
|---|---|---|---|
| 1 | Move `STAGE=cloudflared_pq` between `STAGE=journald` and `STAGE=boot_emit` OR below `STAGE=assert_baked` | RED | Catches both `AC21_NEXT` regression and the `#6969` ordering bug where `assert_baked` runs before authoring. |
| 2 | Replace drop-in with symlink, change mode to `0666`, omit `[Service]`, change value to `TUNNEL_POST_QUANTUM=false`, or comment out `# Environment=TUNNEL_POST_QUANTUM=true` | RED | Proves `STAGE=assert_baked` fails closed on privilege-escalation, symlink, silent-systemd-ignore, and comment-decoy mutants. |
| 3 | Feed a fake `--token eyJhbGciOi...` JWT in stubbed `journalctl` output on `soleur-wait-ready` timeout | Must redact token & JWT before writing `$STAGE` detail (mutant leaking raw JWT -> RED) | Proves timeout diagnostics cannot leak Cloudflare tunnel tokens to Sentry. |
| 4 | Delete or skip the new test block so `pass + fail < MIN_ASSERTIONS` | RED (`exit 1`) | Dispatch-vacuity floor catches silent block deletion. |

### Guard 3 — Tunnel Connector Census PQ Classifier & Non-Paging Workflow Wiring (`scripts/tunnel-connector-census.test.sh`)

**Property.** `classify_conn_pqc "$CODE" "$BODY"` in `scripts/tunnel-connector-census.sh` rejects non-200 / `success != true` / non-array `.result`, never returns `pq_strict` on 0 active connectors, requires every active connector's `.features` array to contain exact string `"postquantum"` for `pq_strict`, and `.github/workflows/scheduled-inngest-health.yml` validates `TUNNEL_ID` as UUID, emits `pqc_verdict=` on all 3 `SOLEUR_ORIGIN_HOST_CHURN verdict=` lines and all 3 `$GITHUB_OUTPUT` arms, and excludes `pqc_verdict` from both P1 paging steps' `if:` expressions.

**Assembly.** Sources `scripts/tunnel-connector-census.sh` directly in `scripts/tunnel-connector-census.test.sh`, drives `classify_conn_pqc` across synthetic Cloudflare `/connections` JSON envelopes, parses the `connector_census:` job in `.github/workflows/scheduled-inngest-health.yml` (step-scoped, comment-stripped), and adds a canonical ADR-193 self-test + call-site `CASES` accounting + literal `MIN_CASES` floor reported via `printf '[FATAL] assertion floor...' + exit 1`.

**Mutation matrix:**

| # | Mutant | Expected Verdict | Why It Must Fail |
|---|---|---|---|
| 1 | Feed `zero_connectors` (`result: []` or only 0-conn entries) or HTTP 500 / `{"success":false,"result":[{"conns":[{"colo_name":"hel0"}],"features":["postquantum"]}]}` to `classify_conn_pqc` | Must return `pq_unreadable` (mutant returning `pq_strict` -> RED) | Eliminates vacuous-true false positives during outages and API errors. |
| 2 | Feed a 2-connector response where connector 1 has `["allow_remote_config","postquantum"]` and the **second** connector has `["postquantum_v2"]` (substring decoy) | Must return `pq_not_advertised 1 1 0` (mutant checking only `.result[0]` or substring -> RED) | Proves exact-element quantifier covers the second active connector. |
| 3 | Feed an active connector with absent/null `.features` | Must return `pq_unreadable 0 0 1` (mutant returning `pq_strict` or `pq_not_advertised` -> RED) | Keeps schema drift fail-soft and distinct from verified regression. |
| 4 | Omit `pqc_verdict=` from an early-exit `SOLEUR_ORIGIN_HOST_CHURN verdict=` line or `$GITHUB_OUTPUT` arm in `scheduled-inngest-health.yml` OR add `pqc_verdict` to either P1 paging step's `if:` | RED | Keeps log/output schema uniform and prevents pre-replace false P1 pages. |
| 5 | Skip classifier assertions so `CASES < MIN_CASES` or neuter `fail()` | RED (`exit 1` / `exit 2`) | Dispatch-vacuity floor + ADR-193 self-test catches gutted suite. |

### Guard 4 — Post-Replace Notify-Only Follow-Through Gate (`scripts/followthroughs/cloudflared-pq-tunnel-13770.test.sh`)

**Property.** `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh` never exits `0` or `1` (structural `EXIT` trap + static check), enforces AP-027 (`SOLEUR_FT_EARLIEST`) and `#7797` xtrace refusal (`exit 78`), filters client-side on `main` + `$REPO` + allowed events (`schedule|workflow_dispatch` for census), requires a completed non-`plan_only` `web-2` `web_host_replace` reaching `fresh_boot_ready` followed by a `connector_census` job with `started_at > replace_ready_ts` whose isolated step log carries cardinality-1 `verdict=ok count=1 version_verdict=versions_ok pqc_verdict=pq_strict` before emitting exit `5` (`ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP`), escalates regressions (`PQC_REGRESSION`) and `>=2` consecutive `pq_unreadable` runs (`PQC_FEATURES_ABSENT_IN_CF_API`) to exit `5`, and emits closed-vocabulary output only.

**Assembly.** Executes `bash scripts/followthroughs/cloudflared-pq-tunnel-13770.sh` in a portless `TMPDIR` harness (cleaned via `trap`, canonical `assert_fixture_dir` via `apt-bounded.sh`) with a stubbed `gh` binary serving fixture run lists, jobs, and step logs (including ANSI echoed-source decoys, UTF-8 BOM, `plan_only` skipped trail, pagination truncation, non-`main` spoof runs, and a cross-file round-trip building the census line from real `classify_conn_pqc` output), guarded by ADR-193 self-test + call-site `CASES` accounting + literal `MIN_CASES` floor (`printf + exit 1`).

**Mutation matrix:**

| # | Mutant | Expected Verdict | Why It Must Fail |
|---|---|---|---|
| 1 | Return a `pq_strict` census run from a non-`main` branch, OR a census job with `started_at <= replace_ready_ts` (even if `completed_at > replace_ready_ts`), OR an echoed ANSI decoy line | Must NOT emit `VERIFIED_READY_FOR_LEDGER_FLIP` (exit `2` or `3`) | Prevents branch spoofing, pre-cutover overlap certification, and echoed-source forgery. |
| 2 | Return post-replace run 1 `pqc_verdict=pq_strict` followed by a **second** (newer) run with `pqc_verdict=pq_not_advertised` | Must exit `5` with `PQC_REGRESSION` (mutant stopping at first clean run -> RED) | Proves second-run regression overrides earlier clean tick. |
| 3 | Return `>=2` consecutive post-replace `verdict=ok count=1 pqc_verdict=pq_unreadable unreadable_pq_connectors=1` runs vs 1 transient `pq_unreadable` run | `>=2` -> exit `5` (`PQC_FEATURES_ABSENT_IN_CF_API`); `1` -> exit `3` (`CANNOT ESTABLISH`) | Distinguishes persistent Cloudflare API schema absence from transient blips. |
| 4 | Omit `SOLEUR_FT_EARLIEST` (exit `3`), hit `-L` / `total_count` pagination cap (exit `3`), or run with `bash -x` while `GH_TOKEN` is set (exit `78`) | Exact exit codes `3` / `78` with zero `gh` calls on `78` | Enforces AP-027, fail-closed pagination, and `#7797` xtrace refusal. |
| 5 | Delete test scenarios so `CASES < MIN_CASES` or neuter `fail()` | RED (`exit 1` / `exit 2`) | Dispatch-vacuity floor + ADR-193 self-test. |

---

## Open Code-Review Overlap

`None` — verified live via `gh issue list --label code-review --state open` on 2026-12-10; 0 open code-review issues overlap any planned file (`cloudflare-settings.tf`, `soleur-host-bootstrap.sh`, `cf-tunnel-{ssh,registry}-bridge/action.yml`, `tunnel-connector-census.sh`, `scheduled-inngest-health.yml`, `encryption-posture-ledger.json`).

---

## Scope Check

### Ask Mapping

| Source Requirement (Verbatim Quote) | Plan Section & Deliverable |
|---|---|
| `"Pin min_tls_version = \"1.2\" (or \"1.3\" if confirmed compatible — classical fallback stays open per Epic §2) and tls_1_3 = \"on\" in apps/web-platform/infra/cloudflare-settings.tf"` (`#13770`) | Phase 1: `apps/web-platform/infra/cloudflare-settings.tf` (`min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"` per CTO T1(a) + Security #3) + Guard 1. |
| `"Check infra/rundevoo-run/ for Cloudflare TLS 1.3 parity"` (`#13770`) | Research Reconciliation + CTO T1(b): verified parked DNS-only zone with 0 A/AAAA records; explicitly deferred to `#12972` with prerequisite checklist. |
| `"Verify Hetzner firewall (firewall.tf / nftables) allows outbound UDP/7844 QUIC for cloudflared --post-quantum"` (`#13770`) | Hypotheses (L3/L4) + Infrastructure §5: verified `hcloud_firewall.web` is inbound-only (all outbound UDP/TCP 7844 open) and `cron-egress-nftables.sh` filters only container `DOCKER-USER`, never host `OUTPUT`. |
| `"Enable hybrid post-quantum on web-2's cloudflared tunnel connector ... and update soleur-host-bootstrap-observability.test.sh"` (`#13770`) | Phase 2: atomic symlink-safe `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`Environment=TUNNEL_POST_QUANTUM=true`) + JWT-scrubbed `soleur-wait-ready` timeout diagnostics in `soleur-host-bootstrap.sh` (0 B `user_data`, CTO T2) + Guard 2 in `soleur-host-bootstrap-observability.test.sh` + immutable `web_host_replace` rollout. |
| `"Audit and update CI cloudflared access tcp bridges (.github/actions/cf-tunnel-ssh-bridge/action.yml and .github/actions/cf-tunnel-registry-bridge/action.yml)"` (`#13770`) | Phase 3: source-verified `access tcp` rejects `--post-quantum` and uses Go 1.27.3 default `X25519MLKEM768`; keep flags unchanged, scrub ambient Go/TLS env vars (`unset GODEBUG ...`), document `Go >= 1.24` in `cloudflared.provenance.md`, enroll `ssh/deploy/registry.soleur.ai` in `soleur_endpoints[]`, enforce via Guard 1 (CTO T3). |
| `"Live-verify with openssl s_client -tls1_3 against soleur.ai, app.soleur.ai, keyward.soleur.ai ... and confirm Cloudflare Automatic Origin Post-Quantum Key Exchange"` (`#13770`) | Research Insights (live verified `soleur.ai`, `app.soleur.ai`, `ssh/deploy/registry.soleur.ai`, `keyward.soleur-keyward.workers.dev` all `X25519MLKEM768`; `keyward.soleur.ai` NXDOMAIN `#13620`) + Infrastructure §5 (Automatic Origin PQC active on `ssl = "strict"` + Node 24 `#13769`). |
| `"Update scripts/encryption-posture-ledger.json"` (`#13770`) | Phase 5: update `enforced_at`, `pqc_evidence`, `pqc_exception` on the 2 existing `#13770` rows + `providers[Cloudflare]`, add new `web-2` tunnel connector row (ADR-343 C1 pre-replace `min_tls_version: "1.2"` + `classical-exception`), enroll `ssh/deploy/registry.soleur.ai` in `soleur_endpoints[]` (CTO T4). |
| `"Do NOT touch seo-config-rules.tf (#7799) or soleur.ai DNSSEC (#12982); zero public PQC claims"` (`#13770`, Epic `#13780`) | Cut List + CLO Legal Guardrails + Acceptance Criteria (`git diff` assertions). |

### Plan-Item Provenance

| Plan Deliverable | Provenance |
|---|---|
| `apps/web-platform/infra/cloudflare-settings.tf` (`min_tls_version`, `tls_1_3`, `zero_rtt`) + `variables.tf` | Direct ask (`#13770`, CTO T1(a), Security #3). |
| `apps/web-platform/infra/soleur-host-bootstrap.sh` (`10-post-quantum.conf` + `soleur-wait-ready` timeout detail) | Direct ask (`#13770`, CTO T2(a)-(c), `#5921` byte-budget rule, Observability P1). |
| `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` (Guard 2) | Direct ask (`#13770`) + `cq-write-failing-tests-before`. |
| `.github/actions/cf-tunnel-{ssh,registry}-bridge/action.yml` (`unset GODEBUG ...` + comment) & `cloudflared.provenance.md` | Direct ask (`#13770` CI bridge audit, CTO T3, Security #6). |
| `plugins/soleur/test/cloudflare-pqc-guard.test.sh` (Guard 1) | Direct ask (`#13770`) + `hr-observability-as-plan-quality-gate` + Architecture Fix #3. |
| `scripts/tunnel-connector-census.sh` + `.github/workflows/scheduled-inngest-health.yml` + `scripts/tunnel-connector-census.test.sh` (Guard 3) | Prerequisite for SSH-free post-replace live verification (`hr-no-ssh-fallback-in-runbooks`, `hr-observability-as-plan-quality-gate`, CTO T5). |
| `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh` + `.test.sh` (Guard 4) | Prerequisite for ADR-343 C1 post-deploy ledger flip (`#13769`/`#13840` precedent, CTO T4/T5). |
| `scripts/encryption-posture-ledger.json` | Direct ask (`#13770`, CTO T4, CLO conditions). |
| `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/guard-vacuity-floor.test.sh` (`MIN_FIRING_SUITES +3`), `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | Mandatory CI test-registration & vacuity-floor lockstep (`ADR-193`, `ADR-343 §5`). |

### Split Assessment

- **status: SINGLE-PR**
- All five code/IaC/guard/ledger phases belong in one cohesive Wave 1.3 PR (`feat-one-shot-13770-cloudflare-pqc-tunnel`). Post-merge `web-platform-release.yml` + `web_host_replace` on `web-2` is an immutable cattle deploy step (never in-PR), and flipping the new `web-2` tunnel row from `min_tls_version: "1.2"` + `classical-exception` to `min_tls_version: "1.3"` + `hybrid-mlkem` is deliberately deferred to the post-verification follow-up PR gated by `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh` per ADR-343 C1.

---

## Domain Review

- **CTO (`soleur:engineering:cto`):** Issued binding rulings T1(a), T1(b), T2(a)-(c), T3, T4, T5 (all folded verbatim into Proposed Solution & `decision-challenges.md`).
- **Terraform IaC Architect (`soleur:engineering:infra:terraform-architect`):** Verified Cloudflare provider `4.52.7` schema, `destroy-guard-filter-web-platform.jq` 0-delete safety, `soleur-host-bootstrap.sh` 0-byte `user_data` advantage, `infra/rundevoo-run/` 4-file lockstep trap, `web-hosts-generic.test.sh` literal ceilings, `kernel-currency.test.sh` ordering, and post-replace `web-2-ssh-host-key.pub` re-capture.
- **CPO (`soleur:product:cpo`):** **APPROVED WITH CONDITIONS** for `brand_survival_threshold: single-user incident` — all 5 conditions satisfied.
- **CLO (`soleur:legal:clo`) + Phase 2.7(b) GDPR Gate:** **CONDITIONS (satisfied in plan)** — 0 regulated-data paths touched, 0 GDPR/CCPA/HIPAA findings, zero edits to `docs/legal/` or `plugins/soleur/docs/pages/legal/`, existing classical-TLS `disclosed_as` preserved on the `app.soleur.ai` origin row, `"not-publicly-claimed"` on all new rows, no past-tense deployed claims pre-replace, public GHA log hygiene enforced.
- **SpecFlow (`soleur:product:spec-flow-analyzer`):** Surfaced GHCR-vs-Zot split-brain & rollback-deadlock trap, realistic ~6–10 min ADR-326 cutover window, `0`-connector anti-vacuity trap, and `web_host_replace`-anchored follow-through state machine.
- **Deepen Panel (`security-sentinel`, `architecture-strategist`, `test-design-reviewer`, `observability-coverage-reviewer`, `code-simplicity-reviewer`):** Surfaced `zero_rtt = "off"` drift pin, Guard 1 placement at `plugins/soleur/test/cloudflare-pqc-guard.test.sh` + `MIN_FIRING_SUITES +3` + `PQC-PARITY` `tunnel-connector-census.sh` wiring, `AC21_NEXT` + `doppler-download-error-channel.mutation.py` anchors in `soleur-host-bootstrap.sh`, symlink-safe atomic drop-in + JWT-scrubbed `soleur-wait-ready` timeout detail, `gh api --allow-escape-sequences .../steps/{n}/logs` + `started_at > replace_ready_ts`, canonical Check 10 YAML `## Observability`, `describe_conn_pqc` YAGNI removal, and pre-replace `min_tls_version: "1.2"` honesty.

---

## Acceptance Criteria

1. `apps/web-platform/infra/cloudflare-settings.tf` pins `min_tls_version = "1.2"`, `tls_1_3 = "on"`, and `zero_rtt = "off"` inside `cloudflare_zone_settings_override.soleur_ai.settings`, while keeping `always_use_https = "off"`; `git diff origin/main -- apps/web-platform/infra/seo-config-rules.tf infra/rundevoo-run/` is empty.
2. `apps/web-platform/infra/soleur-host-bootstrap.sh` atomically and symlink-safely writes `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` (`[Service]` / `Environment=TUNNEL_POST_QUANTUM=true`, `0644 root:root`) under `STAGE=cloudflared_pq` after `soleur-github-app-key-check` and before `STAGE=assert_baked`, appends fail-closed `[ ! -L ]` / `test -f` / `stat 644` / `[Service]` / `Environment=TUNNEL_POST_QUANTUM=true` checks at the end of `STAGE=assert_baked`, adds JWT-scrubbed `soleur-wait-ready` service-timeout detail capture, and leaves `apps/web-platform/infra/cloud-init.yml` unchanged (`0 B` `user_data` delta).
3. Both `.github/actions/cf-tunnel-ssh-bridge/action.yml` and `.github/actions/cf-tunnel-registry-bridge/action.yml` execute `unset GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR TUNNEL_POST_QUANTUM` strictly before `cloudflared access tcp` in the same step, pass neither `--post-quantum` nor `TUNNEL_POST_QUANTUM` to `access tcp`, and `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` passes.
4. `scripts/tunnel-connector-census.sh` exports `classify_conn_pqc` (validating HTTP `200`, `.success == true`, non-empty active connectors, exact `"postquantum"` membership), `.github/workflows/scheduled-inngest-health.yml` validates `TUNNEL_ID` as UUID and emits `pqc_verdict=` on all 3 `SOLEUR_ORIGIN_HOST_CHURN verdict=` lines and `$GITHUB_OUTPUT` arms while excluding `pqc_verdict` from both P1 paging steps' `if:` expressions, and `bash scripts/tunnel-connector-census.test.sh` passes.
5. `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh` (`chmod 0755`, notify-only, structural `never-0/never-1` trap, per-step `gh api --allow-escape-sequences`, `started_at > replace_ready_ts`, `PQC_FEATURES_ABSENT_IN_CF_API` escalation) and `scripts/followthroughs/cloudflared-pq-tunnel-13770.test.sh` pass all unit/integration/meta-guard checks (`lint-followthrough-varq-ban.sh`).
6. `scripts/encryption-posture-ledger.json` passes `python3 scripts/lint-encryption-posture.py --repo-sweep`, `bash scripts/lint-encryption-posture.test.sh`, `bun test apps/web-platform/test/seo-config-rules.test.ts`, and `bash apps/web-platform/infra/inngest-replace-preflight.test.sh`; preserves `disclosed_as: "docs/legal/privacy-policy.md:Encryption in transit"` on the `app.soleur.ai` origin row; uses `disclosed_as: "not-publicly-claimed"`, `min_tls_version: "1.2"`, and `pqc_kex: "classical-exception"` on the new `web-2` tunnel connector row; updates `providers[Cloudflare]` notes; and enrolls `ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai` in `soleur_endpoints[]`.
7. Zero public/legal disclosure edits: `git diff origin/main -- docs/legal/ plugins/soleur/docs/pages/legal/ README.md knowledge-base/legal/article-30-register.md knowledge-base/legal/compliance-posture.md apps/web-platform/lib/legal/legal-doc-shas.ts` is empty.
8. All test suites and repo meta-guards pass: `cloudflare-pqc-guard.test.sh`, `soleur-host-bootstrap-observability.test.sh`, `tunnel-connector-census.test.sh`, `cloudflared-pq-tunnel-13770.test.sh`, `scripts/guard-vacuity-floor.test.sh` (`MIN_FIRING_SUITES` `+3`), `scripts/lint-orphan-test-suites.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `scripts/lint-followthrough-varq-ban.sh`, `apps/web-platform/infra/web-hosts-generic.test.sh`, `apps/web-platform/infra/kernel-currency.test.sh`, `apps/web-platform/infra/ssl-full-mitigation.test.sh`, `plugins/soleur/test/terraform-target-parity.test.ts`, `plugins/soleur/test/cloud-init-user-data-size.test.ts`, `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`, and `python3 scripts/regenerate-shard-manifest.py --check`.
9. `bash scripts/probe-pqc-compliance.sh --host app.soleur.ai` prints `verdict: clean` (and similarly for `soleur.ai`, `ssh.soleur.ai`, `deploy.soleur.ai`, `registry.soleur.ai`).

---

## Test Scenarios

| Layer | Suite / Command | What It Verifies |
|---|---|---|
| `unit` | `bash plugins/soleur/test/cloudflare-pqc-guard.test.sh` | Guard 1: `cloudflare-settings.tf` TLS 1.2 + TLS 1.3 `"on"` + `zero_rtt = "off"` pin, step-scoped CI bridge scrub + executed `GODEBUG` check + no `--post-quantum` on `access tcp`, zero `(tlsmlkem\|tlskyber)=0` across `.github/`, `cloudflared.provenance.md` `Go >= 1.24` note, plus mutation battery. |
| `unit` | `bash apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` | Guard 2: `STAGE=cloudflared_pq` ordering (`AC21_NEXT` + top-of-`assert_baked` preserved) + unprivileged `/bin/sh` sandbox writing `10-post-quantum.conf` (`0644`) + fail-closed `STAGE=assert_baked` (5 mutants) + JWT-scrubbed `soleur-wait-ready` timeout detail. |
| `unit` | `bash scripts/tunnel-connector-census.test.sh` | Guard 3: `classify_conn_pqc "$CODE" "$BODY"` across `pq_strict`, `pq_not_advertised`, `pq_unreadable`, `0`-connector anti-vacuity, mixed multi-connector, stale 0-conn entry, `"postquantum_v2"` decoy, HTTP 500 / `success:false`, and `scheduled-inngest-health.yml` 3-line schema + non-paging both-steps `if:`. |
| `integration` | `bash scripts/followthroughs/cloudflared-pq-tunnel-13770.test.sh` | Guard 4: stubbed `gh` end-to-end state machine (AP-027 exit 3, `#7797` xtrace exit 78, `plan_only` skip, pre-replace exit 2, `started_at <= replace_ready_ts` rejection, post-replace clean exit 5 `VERIFIED_READY_FOR_LEDGER_FLIP`, second-run `PQC_REGRESSION` exit 5, `>=2` consecutive `PQC_FEATURES_ABSENT_IN_CF_API` exit 5 vs single transient exit 3, non-`main` spoof refusal, pagination truncation exit 3, cross-file emitter->parser round-trip). |
| `integration` | `bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` | Executes real `cf-tunnel-ssh-bridge/action.yml` `run:` bodies confirming `unset GODEBUG ...` causes zero regression. |
| `integration` | `python3 scripts/lint-encryption-posture.py --repo-sweep && bash scripts/lint-encryption-posture.test.sh && bun test apps/web-platform/test/seo-config-rules.test.ts && bash apps/web-platform/infra/inngest-replace-preflight.test.sh` | Layer A ledger schema, MB-P2 polarity, `PQC-PARITY` (`tunnel-connector-census.sh`), `disclosed_as` uniqueness, and `sdk_url poll` row preservation. |
| `integration` | `bash scripts/guard-vacuity-floor.test.sh && bash scripts/lint-orphan-test-suites.sh && bash .claude/hooks/grep-q-pipe-guard.test.sh && bash scripts/lint-followthrough-varq-ban.sh` | Verifies `+3` firing suites (`MIN_FIRING_SUITES=79`), zero double-registration, zero SIGPIPE `grep -q` pipes, and follow-through hygiene. |
| `integration` | `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts && bash apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh && bash apps/web-platform/infra/web-hosts-generic.test.sh && bash apps/web-platform/infra/kernel-currency.test.sh && bash apps/web-platform/infra/ssl-full-mitigation.test.sh && bun test plugins/soleur/test/terraform-target-parity.test.ts` | Confirms 0 B `user_data` delta, `INS_IDX - NIC_IDX == 1` adjacency, zero new `"web-1"` / `10.0.1.10` literals, `kernel_settle` ordering, and Terraform target parity. |
| `integration` | `bash scripts/probe-pqc-compliance.sh --host app.soleur.ai` | Live edge TLS 1.3 + `X25519MLKEM768` discoverability probe (`verdict: clean`). |
