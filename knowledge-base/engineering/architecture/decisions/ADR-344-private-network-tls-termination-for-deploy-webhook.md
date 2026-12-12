---
title: Private-network TLS 1.3 termination for deploy.soleur.ai -> web-1 webhook via dedicated stunnel4 sidecar
status: adopting
date: 2026-12-12
issue: 13782
related: [13780, 13767, 13770, 13777, 13778, 10136, 8385, 6441]
amends: [ADR-140, ADR-343]
supersedes: none
related_adrs: [ADR-140-encryption-posture-as-a-design-time-default, ADR-164-doppler-branch-config-isolation, ADR-218-missing-host-scalar-silence-alerts, ADR-231-workflow-files-are-byte-budgeted-and-rationale-relocates-to-a-runbook, ADR-294-inngest-private-network-tls-termination, ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract]
brand_survival_threshold: single-user incident
---

# ADR-344: Private-network TLS 1.3 termination for deploy.soleur.ai -> web-1 webhook via dedicated stunnel4 sidecar

> **Ordinal note (provisional):** Derived from `origin/main` max (`ADR-343`); re-verified against freshly fetched `origin/main` + `origin/*` at `soleur:ship` before merge. Status is `adopting` in PR 1 (Stage 1: terminator + CA staged and live-verified inert) and flips to `accepted` in PR 2 (`Closes #13782`, Stage 2: `tunnel.tf` HTTPS cutover + bastion parity + ledger flip).

## Context

Wave 0 of Epic `#13780` (`ADR-343`, `#13767`) identified that `apps/web-platform/infra/tunnel.tf` routes `deploy.soleur.ai` from the active Cloudflare Tunnel connector (`web-2`, `10.0.1.11`) to `webhook.service` on `web-1` (`10.0.1.10:9000`) over plain HTTP across the shared Hetzner private segment (`10.0.1.0/24`). Although public port `9000` is firewalled deny-all (`hcloud_firewall.web`) and every webhook verifies HMAC-SHA256 (`X-Signature-256`), `/hooks/infra-config` transmits base64-encoded Doppler `prd` service tokens and rendered `hooks.json` HMAC secrets in the request body. HMAC guarantees integrity and authenticity only, not confidentiality against an on-net passive observer or compromised private-network sibling.

`scripts/encryption-posture-ledger.json` recorded this hop honestly with `cert_verification: "off"`, `pqc_kex: "n/a-plaintext-exception"`, and a 90-day exception (`expires_on: "2027-03-06"`) tracked by `#13782`.

## Decision

Following CTO Rulings T1–T5 (`2026-12-12`) and CPO Sign-Off (`APPROVED WITH CONDITIONS`), we terminate TLS 1.3 for the `deploy.soleur.ai` final hop with five coupled controls:

1. **Dedicated `stunnel4` TLS 1.3 sidecar (`soleur-webhook-tls.service`) on `<web-1 private_ip>:9443 -> 127.0.0.1:9000` (CTO Ruling T1):** Mirrors `ADR-294` (`soleur-inngest-tls.service`), leaves `webhook.service` and its `SERVICE_SHA256` pin untouched, places service-level `sslVersionMin = TLSv1.3`, TLS 1.3 `ciphersuites`, `options = NO_TICKET`, `renegotiation = no`, and `TIMEOUT*` inside `[webhook]` (verified for Ubuntu 24.04 `stunnel4` 5.72), drops privileges to `stunnel4`, stores runtime key material only in tmpfs `RuntimeDirectory=soleur-webhook-tls` (`0750`, `0640 root:stunnel4` key, tmpfs `DOPPLER_CONFIG_DIR` per `#13634`), and automatically inherits hybrid `X25519MLKEM768` upon Ubuntu 26.04 / OpenSSL 3.5+ (`#13777`/`#13778`).
2. **Bidirectional secret isolation via dedicated Doppler project (CTO Ruling T3):** `apps/web-platform/infra/webhook-tls.tf` provisions `doppler_project.webhook_tls` (`soleur-webhook-tls`/`prd`, `prevent_destroy = true`), `doppler_environment.webhook_tls_prd` (`prevent_destroy = true`), and read-only `doppler_service_token.webhook_tls_web` holding `WEBHOOK_TLS_KEY` and `WEBHOOK_TLS_CERT` (ECDSA P-256, leaf-as-trust-anchor `is_ca_certificate = false`, multi-web-host private IP SANs, 10y validity, no `early_renewal_hours`, `prevent_destroy = true`). Public base64 `WEBHOOK_TLS_CA` lives in `soleur/prd` so fresh web boots install `/etc/soleur/webhook-tls-ca.pem` without coupling `hcloud_server.web` `user_data` to `tls_*.webhook_tls`. Neither the Next.js container (`soleur/prd`, UID `1001`) nor `web-2` (`terraform_data.webhook_tls_ca_web2`) can access `WEBHOOK_TLS_KEY`.
3. **Zero-downtime 2-PR Expand-Contract cutover + `#8385` slice 3 (CTO Rulings T2 & T4):**
   - **PR 1 (`Ref #13782`, `status: adopting`):** Reclaims ~14 KB in `.github/workflows/apply-web-platform-infra.yml` via `#8385` slice 3 (extracting retired `workspaces_luks_recut` into `.github/workflows/workspaces-luks-recut.yml`), deploys `webhook-tls.tf` (Leg 1), installs `soleur-webhook-tls.service` + `soleur-webhook-tls-health.timer` on `web-1` (split secret/non-secret `remote-exec`) and `/etc/soleur/webhook-tls-ca.pem` on `web-2` (Leg 2) with full fresh-boot parity, proves live `web-2 -> web-1:9443` TLS 1.3 positive (`HTTP 403`), CA-withheld `curl` exit-60 negative control, and TLS 1.2 refusal, and leaves `tunnel.tf`, `bastion.tf`, and `scripts/encryption-posture-ledger.json` untouched.
   - **PR 2 (`Closes #13782`, flips `status: accepted`):** Flips `tunnel.tf` `deploy.` to `https://<web-1>:9443` with `origin_request { ca_pool = "/etc/soleur/webhook-tls-ca.pem", no_tls_verify = false }`, extends `verify-tunnel-ingress-origin.sh`, lands all bastion updates atomically (`bastion_webhook_tls_ca_b64` + `:9443` lock), adds ADR-218 `webhook_tls_probe_silent` (`higher_than 0`, `900s`), updates `model.c4`, and flips the ledger (`cert_verification: "on"`, `min_tls_version: "1.3"`, `pqc_kex: "classical-exception"` tracking `#13778`, `disclosed_as: "not-publicly-claimed"`, plus sibling `web-2 cloudflared connector` row update).
4. **No-SSH observability without noisy log inflation:** `soleur-webhook-tls-health.timer` emits 5-minute `SOLEUR_WEBHOOK_TLS_HEALTH` rows and `user.crit` `SOLEUR_WEBHOOK_TLS_REFUSED` rows (via multi-line `emit_refusal()`) under `SyslogIdentifier=webhook-tls-health` through Vector Source 4 (excluded from Sources 1 & 2 for strict disjointness), opting into existing `logtail_exploration_alert.monitor_send_failed` (PR 1) and pairing with `webhook_tls_probe_silent` (PR 2). `soleur-webhook-tls.service` stays out of Vector Source 1 `include_units` to avoid ~2,300 rows/day of routine `LOG5` lines while still shipping ERR/WARN/CRIT faults via Sources 1 & 2 PRIORITY arms.
5. **Peer `:9000` fan-out explicitly deferred (CTO Ruling T5):** `webhook.service` remains bound to `0.0.0.0:9000` for `ci-deploy.sh` (`deploy-peer`) and `cat-deploy-state.sh` (`deploy-status`), which carry no Doppler tokens. Residual exposure is disclosed in `does_not_defend` and tracked in a dedicated follow-up issue filed with PR 2.

## Principles Alignment

Honors architectural principles `AP-001` (fail-closed verification), `AP-002` (least privilege / isolated Doppler project), `AP-003` (zero-downtime expand-contract), `AP-008` (single source of truth across Terraform + fresh-boot parity), `AP-011` (honest encryption-posture claims; zero premature PQC overclaim), `AP-022` (preserved errexit capture in `workspaces-luks-recut.yml`), `AP-023` (self-contained `printf >&2` + `exit 1` anti-vacuity floors in `webhook-tls.test.sh`, `firewall-9000-deny.test.sh`, and `test-workspaces-luks-recut-gate.sh`), and `AP-025` (unconditional `#7797` xtrace self-refusal as first command after `set` in `soleur-webhook-tls.sh`).

## Rejected Alternatives

- **Second `adnanh/webhook` unit with `-secure` on `:9443`:** Rejected (CTO Ruling T1) — duplicates privileged `User=deploy` execution surface, splits `hooks.json` reload ownership, and ties future PQ KEX to upstream Go binaries rather than host OpenSSL (`#13777`/`#13778`).
- **In-place `-secure` flip on `webhook.service:9000`:** Rejected (CTO Ruling T1) — impossible without cutover downtime, deadlocks `/hooks/infra-config`, breaks peer `:9000` fan-out, and churns `SERVICE_SHA256`.
- **Single-PR feature-flag dispatch or Leg 2 reorder:** Rejected (CTO Ruling T2) — breaches the 488,000-byte `apply-web-platform-infra.yml` ceiling (`ADR-231`), breaks first-bootstrap SSH token ordering, and removes pre-flip live verification.
- **Storing `WEBHOOK_TLS_KEY` in `soleur/prd` or a Doppler branch config:** Rejected (CTO Ruling T3) — `soleur-doppler-fetch.sh` bulk-downloads `soleur/prd` into the app container, and branch configs inherit `prd` root (`ADR-164`).
- **Standalone `webhook_tls_refused` Better Stack alert & Vector Source 1 `include_units`:** Rejected — `monitor_send_failed` already pages on `PRIORITY='2'` `SOLEUR_*_REFUSED` rows, and adding `stunnel4` to Source 1 `include_units` would burn ~2,300 noisy `LOG5` rows/day.

## Consequences

- **Positive:** Closes cleartext Doppler token exposure on `deploy.soleur.ai -> web-1` with 0 ms expected cutover downtime, zero public security overclaim, strict bidirectional secret isolation, and ~13.7 KB reclaimed workflow headroom under `ADR-231`.
- **Trade-offs / Residuals:** Between PR 1 merge and PR 2 merge, traffic remains on `:9000` (honestly reflected in the ledger); `webhook.service` remains on `0.0.0.0:9000` for peer fan-out until its follow-up issue closes; `web-1` host root / root-equivalent `User=deploy` and R2 Terraform state remain within the existing host/state trust boundary (disclosed in `does_not_defend`).
