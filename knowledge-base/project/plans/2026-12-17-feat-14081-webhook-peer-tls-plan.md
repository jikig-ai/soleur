---
title: "infra(security): TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000"
date: 2026-12-17
slug: feat-14081-webhook-peer-tls
branch: feat-one-shot-14081-webhook-peer-tls
issue: 14081
closes: none
type: feat
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

> Spec lacks valid `lane:` (no `spec.md` in the branch spec dir), so it defaulted to `cross-domain` (TR2 fail-closed).
>
> **PR target for this branch (`feat-one-shot-14081-webhook-peer-tls`):** **PR 1 (`Ref #14081`, NOT `Closes #14081`)** per CTO Rulings R1 & R8. PR 2a (`Ref #14081`) and PR 2b (`Closes #14081`) execute sequentially after PR 1's Leg 2 apply and `soleur-web-2` Better Stack soak verify green.

# TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** Overview, Research Reconciliation, Proposed Solution & Delivery Sequencing, Technical Approach (Files to Edit & Implementation Phases), Infrastructure (IaC), Downtime & Cutover, Observability, Guard Contract, Acceptance Criteria, Test Scenarios, Risks & Mitigations
**Agents & passes used:** `repo-research-analyst`, `learnings-researcher`, CTO Technical Ruling Agent (`R1`–`R9`), CPO Plan Sign-Off (`CPO-1`–`CPO-6`), CLO + GDPR Gate Advisor, `terraform-architect`, `spec-flow-analyzer`, Deepen Verify-the-Negative Auditor (`§4.45`), Combined Plan-Review + Security-Sentinel + Simplicity Panel, and mechanical halt gates (`lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `probe-verb-gate.sh`, `§4.8` PAT check, `§4.12` scope/rule-ID gates)

### Key Improvements

1. **Zero-downtime 3-PR expand/contract sequencing (`CTO R1` & `R8`):** Split delivery into **PR 1 (`Ref #14081`, this branch)** -> **PR 2a (`Ref #14081`, client `:9443` cutover + N-host `webhook_tls_probe_silent`)** -> **PR 2b (`Closes #14081`, `-ip 127.0.0.1` narrowing + firewall guard + ledger/ADR/C4)** to eliminate both the cross-workflow concurrency race (`apply-web-platform-infra.yml` vs `apply-deploy-pipeline-fix.yml`) and the `#6313` nonce-1 restart race (`deploy_pipeline_fix_web2` vs async `deploy_pipeline_fix`).
2. **Live cross-host `web-1 -> web-2:9443` 3-leg proof in PR 1 (`CTO R9`, `CPO-4`):** Added read-only `terraform_data.webhook_tls_verify_web2_from_web1` (0 credentials, 0 host file writes, placed after `webhook_tls_ca_web2` to preserve `M3b`, omitting `hcloud_server.web["web-2"].id` so `_DIAL_HOST_RE` classifies it as `web-1`) so `10.0.1.0/24` + `web-1` `curl` + CA pin are proven live before PR 2a cuts over.
3. **Hardened `notBefore <= now + 300` & portable OpenSSL 3.0.x/4.x `future.pem` (`CTO R7`, `S1`, `F3`):** Closed both empty-string AND whitespace-only (`date -u -d "   " +%s`) GNU `date` bypasses (`grep -q '[A-Za-z0-9]'` + `LC_ALL=C date -u -d`), added explicit `|| return 1` on every step in `soleur-webhook-tls.sh` `_cert_time_ok()` (runs under `set -uo pipefail` without `set -e`) plus symlink checks on `die()` tmpfs fallback, pinned new `printf` gates in `g3gates.py`, and specified `-notext` + temp CA config for `openssl ca -selfsign -batch`.

### New Considerations Discovered

- **`wca_stage.py:1032` + `_WCAM` `mbse` `set -u`-only trap (CRITICAL):** `wca_stage.py` scrapes every standalone `set [-+]` line above `STAGE=webhook_tls_ca;` (including inside heredocs), and `mbse` deletes only the first `\nset -e\n`. `/usr/local/bin/soleur-webhook-tls-activate` sits above `STAGE=webhook_tls_ca;` and MUST therefore use `set -u` ONLY (never `set -e`, `set -eu`, `set +e`, or `set -o errexit`), with explicit `if ...; then ...` failure checks.
- **Missing parity-mutation pin (`F2`):** `web-host-provisioner-parity-mutation.test.sh:468-469` (`M1`) pins `"1: swept only 30 SSH-connected"` (`FLOOR_RESOURCES - 1`) and must bump to `"1: swept only 32 SSH-connected"` alongside `M4a` (`:507`).
- **`M3b` anchor order (`webhook-tls.test.sh:430`):** Both `webhook_tls_install_web2` and `webhook_tls_verify_web2_from_web1` MUST be placed **after** `webhook_tls_ca_web2` (`server.tf:3616-3661`) so `M3b`'s `replace(..., 1)` still mutates `webhook_tls_ca_web2`.
- **Fail-closed `ip` NIC probe & `SOLEUR_PRIVATE_IP` validation (`S2`):** `soleur-webhook-tls-activate` must resolve `ip` via `command -v ip` (`/usr/sbin/ip` fallback) and separate its exit code so a missing/failing `ip` binary never silently skips TLS 1.3 verification (cf. `#6415`); `soleur-host-bootstrap.sh:144` must reject empty/non-IPv4/loopback `SOLEUR_PRIVATE_IP` while preserving `> /etc/soleur/webhook-tls.conf`.
- **Honest `web-2` credential wording (`S3`) & `KEY_CEIL` hygiene (`F3`):** Update `web-host-provisioner-parity.test.sh:361` ok-message to `"carry no soleur/prd credential material"` and avoid introducing literal `"web-1"` strings into new `webhook-tls.test.sh` assertions (counted repo-wide by `web-hosts-generic.test.sh:330`).

## Overview

Close the remaining cleartext `:9000` private-network webhook residual tracked by `#14081` (Parent Epic `#13780`, Ref `#13782`, ADR-346) plus the folded `#14081` comment hardening item (`STAGE=webhook_tls_ca` future-`notBefore` refusal + `T3n-B` fixture) via a zero-downtime **3-PR expand/contract rollout** (`PR 1 -> PR 2a -> PR 2b`, CTO Rulings R1 & R8):

- **PR 1 (`Ref #14081`, executed on this branch `feat-one-shot-14081-webhook-peer-tls`):** Stage `soleur-webhook-tls.service` + `soleur-webhook-tls-health.timer` on `web-2` (`10.0.1.11:9443 -> 127.0.0.1:9000`) via `terraform_data.webhook_tls_install_web2`, prove live cross-host `web-1 -> web-2:9443` 3-leg TLS 1.3 via read-only `terraform_data.webhook_tls_verify_web2_from_web1` (CTO R9), migrate `/etc/default/webhook-tls-doppler` to key `WEBHOOK_TLS_TOKEN=` (preserving `DOPPLER_TOKEN=` fallback in `soleur-webhook-tls.sh` so `W2_CRED_RE` stays 100% pure, CTO R2), add fail-closed fresh-host terminator activation (`/usr/local/bin/soleur-webhook-tls-activate`, CTO R3), and add the POSIX `sh` `notBefore <= now + 300` gate to `STAGE=webhook_tls_ca` + `soleur-webhook-tls.sh` (`fetch` + `die()` fallback) with a portable OpenSSL 3.0.x-compatible `future.pem` T3n-B fixture (CTO R7). Leaves `ci-deploy.sh`, `cat-deploy-state.sh`, `webhook.service`, Better Stack alerts, and `scripts/encryption-posture-ledger.json` untouched until live `soleur-web-2` health rows soak green.
- **PR 2a (`Ref #14081`, post-PR-1 soak):** Switch `ci-deploy.sh` (`fan_out_to_peers`) and `cat-deploy-state.sh` (`_peer_fetch`) to `https://<peer>:9443` (`--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert`), add `ca_missing` / `tls_error` error classification + `web-platform-release.yml` fast-fail on `ca_missing`, and widen `webhook_tls_probe_silent` to an N-host missing-host scalar (`length(var.web_hosts)`, CTO R5). Keeps `webhook.service` on `0.0.0.0:9000` (zero `#6313` nonce-1 restart race, single-commit zero-downtime revert) while live deploys prove `10.0.1.10:<n>` in `soleur-web-2` `peer_sessions`.
- **PR 2b (`Closes #14081`, post-PR-2a live deploy proof):** Narrow `webhook.service` + `cloud-init.yml` mirror + lockstep `infra-config-install.sh` `SERVICE_SHA256` to `-ip 127.0.0.1` (keeping `soleur-wait-ready port 9000`), add `-ip 127.0.0.1` structural + mutation checks to `firewall-9000-deny.test.sh` (CTO R6), re-document `peer_sessions` / `webhook_tls_peer_absent` (CTO R4), remove the `:9000` residual from both `scripts/encryption-posture-ledger.json` rows while disclosing multi-host key custody honestly (`disclosed_as: "not-publicly-claimed"`, `pqc_kex: "classical-exception"` tracking `#13778`, CPO-1/CPO-2), finalize ADR-346, and update C4 `model.c4` + `model.likec4.json` and the runbook.

## Stack Skills

- `soleur:typescript-node` (applies to `plugins/soleur/test/cloud-init-user-data-size.test.ts` and `plugins/soleur/test/terraform-target-parity.test.ts`; `detect-nextjs-react.sh` reported `stack=nextjs; app_dirs=apps/web-platform` repo-wide, but zero Next.js app routes, components, or UI files are touched, and `detect-mastra.sh` reported `stack=none`).

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs (verified live via `gh issue view` / `gh pr view` on `2026-12-17`):**
  - `#14081`: `OPEN` (target issue, Milestone `Phase 4: Validate + Scale`, labels `domain/engineering`, `type/security`, `priority/p2-medium`, plus folded comment `IC_kwDORCklRc8AAAAByt0wXw` on `STAGE=webhook_tls_ca` future-`notBefore` refusal + T3n-B fixture).
  - `#13780`: `OPEN` (Parent Epic: PQC migration; standing constraints: `disclosed_as: "not-publicly-claimed"`, zero public PQC claims before `#13779`, no new `AGENTS.md` rule, no new model-visible skill).
  - `#13782`: `CLOSED` by merged PR `#14073` (webhook TLS tunnel cutover; PR 1 was `#14027`, PR 2a was `#14086`).
  - `#13777`, `#13778`, `#13779`: all `OPEN` (Ubuntu 26.04 / OpenSSL 3.5+, stunnel4 ML-KEM tracker, measured CLO-attested legal disclosure).
- **Collision pre-check (`collision-precheck.sh 14081`):** Returned exit 10 naming PR `#14307` (`WIP: feat-one-shot-14081-webhook-peer-tls`, head `feat-one-shot-14081-webhook-peer-tls` — this branch's own draft PR, not a foreign duplicate) plus two foreign `test-all.sh` processes on unrelated worktrees (`#14288`, `#14149`).
- **Cited files & symbols verified on `HEAD` (`5a57bf97da4da60f91078062342c937e3bffbf38`):**
  - `apps/web-platform/infra/webhook-tls.tf` (`tls_self_signed_cert.webhook_tls` already sets `ip_addresses = [for h in values(var.web_hosts) : h.private_ip]` covering both `10.0.1.10` and `10.0.1.11`, `is_ca_certificate = false`, `prevent_destroy = true`, `ignore_changes = [ip_addresses]`).
  - `apps/web-platform/infra/cloud-init.yml` already installs `stunnel4` in `STAGE=apt_install` (`apt-get install -y ... stunnel4`), and `soleur-host-bootstrap.sh` already installs `soleur-webhook-tls`, all 3 systemd units, `/etc/soleur/webhook-tls.conf` (rendered with `${SOLEUR_PRIVATE_IP:-127.0.0.1}`), and `/etc/soleur/webhook-tls-ca.pem` (`STAGE=webhook_tls_ca`).
  - `apps/web-platform/infra/vector.toml` already allowlists `"webhook-tls-health"` in Source 4 (and excludes it from Sources 1 & 2) and is already delivered to `web-2` via `terraform_data.journald_persistent_web2`.
  - `apps/web-platform/infra/ci-deploy.sh` (`fan_out_to_peers`) still POSTs `http://${peer}:9000/hooks/deploy-peer`; `apps/web-platform/infra/cat-deploy-state.sh` (`_peer_fetch`) still GETs `http://${p}:9000/hooks/deploy-status`; `apps/web-platform/infra/webhook.service` and `apps/web-platform/infra/cloud-init.yml` still run `ExecStart=... -port 9000 -ip 0.0.0.0`.
  - Exhaustive non-test grep across `apps/web-platform/infra/`, `scripts/`, and `.github/workflows/` confirms zero other live non-loopback `:9000` HTTP callers exist.
- **ADR corpus check:**
  - `ADR-346` (`status: accepted` for tunnel cutover, tracking `#14081` for peer fan-out residual) governs this architecture; no proposed mechanism sits in any ADR's rejected-alternatives list.
  - `ADR-114` (via `web-host-provisioner-parity.test.sh`) explicitly forbids `for_each`/`count` on SSH-connected `terraform_data` resources — reconciled via `_web2` twin (`CTO R2`).
  - `ADR-218` governs the inverted N-host missing-host scalar (`egress_gw_probe_silent_sql` precedent, `CTO R5`).
  - `ADR-231` caps `.github/workflows/apply-web-platform-infra.yml` at `488,000` B (re-arm `485,000` B); measured current size is `457,178` B (`27,822` B headroom below re-arm).

### Property List and Cut List (Phase 0.6b)

**Property List:**

- **P1 (every web host serves verified TLS 1.3 `:9443`):** both running hosts (`web-1`, `web-2`) and every freshly booted cattle web host run `soleur-webhook-tls.service` on `<private_ip>:9443 -> 127.0.0.1:9000` (TLS 1.3 only, TLS 1.2 refused, keypair in tmpfs, `soleur-webhook-tls-health.timer` emitting every 5 min), with `web-1 -> web-2:9443` cross-host TLS 1.3 proven live before client cutover.
- **P2 (trust-anchor validity window fail-closed):** `STAGE=webhook_tls_ca` (and `soleur-webhook-tls.sh` `fetch` + tmpfs fallback) refuses certificates whose `notBefore` is more than 300 s in the future as well as certificates expiring within 86400 s, with a portable OpenSSL 3.0.x/4.x T3n-B fixture proving the gate fails closed on its own.
- **P3 (confidentiality & authenticity on peer fan-out):** `ci-deploy.sh` (`deploy-peer`) and `cat-deploy-state.sh` (`deploy-status`) dial `https://<peer>:9443` with `--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert /etc/soleur/webhook-tls-ca.pem` (verification on, TLS 1.2 refused, no `:9000` fallback), distinguishing `ca_missing` (fast-fail) and `tls_error` (retryable transport) in `deploy-status`.
- **P4 (zero plaintext `:9000` private-network listener):** `webhook.service` (both repo file and `cloud-init.yml` mirror, plus `infra-config-install.sh` `SERVICE_SHA256`) binds `-ip 127.0.0.1` only, keeping `soleur-wait-ready port 9000` working on loopback and pinning `-ip 127.0.0.1` alongside `DENIED_PORTS = (9000, 9443)` in `firewall-9000-deny.test.sh`.
- **P5 (N-host observability without false pages):** `webhook_tls_probe_silent` counts missing hosts across `length(var.web_hosts)` (once `soleur-web-2` emits live rows), while `webhook_tls_peer_absent` stays active on `soleur-web-platform` watching `var.tunnel_connector_holders`.
- **P6 (honest records & zero public overclaim):** `scripts/encryption-posture-ledger.json` (in PR 2b only), ADR-346, C4 (`model.c4` + `model.likec4.json`), and `betterstack-log-query.md` reflect multi-host key custody honestly, remove the `:9000` residual, retain `pqc_kex: "classical-exception"` (`#13778`) and `disclosed_as: "not-publicly-claimed"`, and emit zero public security claims.
- **P7 (zero-downtime rollout & clean reversibility):** no push-triggered apply race (`apply-web-platform-infra.yml` vs `apply-deploy-pipeline-fix.yml` or `deploy_pipeline_fix` vs `deploy_pipeline_fix_web2` `#6313` nonce-1 race) can strand peer fan-out or fire a false silence page; every stage has an explicit, zero-orphan rollback path.

**Cut List:**

| Mechanism | Property | Covered by |
|---|---|---|
| Converting `terraform_data.webhook_tls_install` to `for_each = var.web_hosts` | P1 multi-host install | Forbidden by ADR-114 / `web-host-provisioner-parity.test.sh`; covered by `terraform_data.webhook_tls_install_web2` twin (CTO R2). |
| Per-host keypair / second Doppler project for `web-2` | P1 cert/key isolation | Existing `tls_self_signed_cert.webhook_tls` already includes all `var.web_hosts` private IPs as SANs (`webhook-tls.tf`); symmetric with `proxy-tls.tf` (CTO R2). |
| Carving an exemption into `W2_CRED_RE` in `web-host-provisioner-parity.test.sh` | P1 token delivery to `web-2` | Renaming env key to `WEBHOOK_TLS_TOKEN=` (with `DOPPLER_TOKEN=` fallback in `soleur-webhook-tls.sh`) keeps `W2_CRED_RE` 100% unmodified (CTO R2). |
| Retiring `terraform_data.webhook_tls_ca_web2` | P1 clean Terraform state | Keeping `webhook_tls_ca_web2` intact preserves live `web-2 -> web-1:9443` 3-leg verification on `web-2` rebirths and avoids `[ack-destroy]` churn (CTO R2). |
| Inlining terminator activation loop in `cloud-init.yml` | P1 fresh-host boot | Baking `/usr/local/bin/soleur-webhook-tls-activate` in `soleur-host-bootstrap.sh` costs 0 `user_data` bytes and preserves `WEB_GZIP_BUDGET` (CTO R3). |
| Second stunnel listener/port (`:9444`) to separate connector vs peer `peer_sessions` | P5 `peer_sessions` scoping | `web-2` never fans out to `web-1` (`deploy-peer` omits `SOLEUR_DEPLOY_PEERS`), and `webhook_tls_peer_absent` pins `host_name = 'soleur-web-platform'` (CTO R4). |
| Explicit `host_name IN (...)` list in `webhook_tls_probe_silent_sql` | P5 N-host silence | Canary-proven `egress_gw_probe_silent_sql` pattern (`length(var.web_hosts) - count(DISTINCT host_name)`) avoids `KEY_CEIL` breach and Leg 1 `hcloud_server.web` dependency (CTO R5). |
| Redundant shell `notBefore` check in `bastion-connector.sh` | P2 anchor validity | `bastion-connector.sh` already executes live `openssl s_client -verify_return_error` before starting `soleur-cloudflared.service`, which enforces `notBefore` natively (CTO R7). |

### Institutional Learnings Applied

- `infrastructure/2026-12-12-webhook-tls-stunnel-cutover-staging-and-guard-traps.md`: `TIMEOUTidle = 180`, `syslog = yes`, `NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1`, `Type=simple` bounded readiness poll (`is-active` + exact `${HOST_IP}:9443` bind + `fetch.rc == 0`), double-escaped `%%{http_code}` in HCL strings, `if cmd; then ...; exit 1; fi` (never `! grep -q` under `set -e`), insert Leg 2 `-target` BEFORE `egress_gateway_web2`, never write literal `Closes #14081` in staging PR 1 body, avoid adding `10.0.1.10` / `"web-1"` literals unnecessarily (`IP_CEIL`/`KEY_CEIL`).
- `2026-12-14-a-runbook-grep-over-a-ci-log-matches-the-step-script-github-echoes.md`: anchor runbook CI-log greps on expanded runtime tokens (`[0-9]`, etc.), never reuse heredoc delimiters at nested levels, pass `--timeout 60000` to `bun test` for `terraform-target-parity.test.ts` under host load.
- `security-issues/2026-09-24-a-second-apply-workflow-could-perform-the-rotation-without-its-gate.md`: `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` share `concurrency.group: terraform-apply-web-platform-host` with non-deterministic push ordering — the root reason for CTO R1's 2-PR (and CTO R8's PR 2a/2b) expand/contract split.
- `2026-07-28-i-asserted-six-properties-in-a-pr-about-asserting-properties.md` & `test-failures/2026-10-07-...md` & `2026-10-22-...md`: `FLOOR_RESOURCES`, `FLOOR_DESTS`, `W2_ALLOWED`, and `M4a` in `web-host-provisioner-parity{-mutation,}.test.sh` are margin-zero / exact-string pinned; keep absolute paths out of provisioner `echo` error messages so the destination sweep does not extract prose paths.
- `2026-10-19-the-fan-out-proved-acceptance-and-the-release-gate-read-only-web-1.md` & `2026-10-09-a-rollback-recipe-...md`: parallel `_peer_fetch` bounded by `--max-time 3`, `--disable --noproxy '*'` transport confinement (`lint-shell-trace-credential-refusal.py --changed --base origin/main`), bounded stub `timeout 2 cat`, `unsigned` terminal vs transport-class polling taxonomy.
- `2026-07-06-...` & `2026-07-19-...` & `2026-07-26-...`: `cloud-init.yml` is comment-frozen (`WEB_GZIP_BUDGET = 25_700`, baseline `25,468 B`, `~200 B` CI headroom); model new secrets with deterministic high-entropy fixtures (never `"x".repeat(n)`); `soleur-host-bootstrap.sh` `STAGE=assert_baked` must follow creation; `cloud-init.yml` switches to `set +e` and disarms `on_err` after extraction, so post-extraction calls MUST carry explicit `|| exit 1` and emit `soleur-boot-emit <stage> fatal`.

### Codebase Facts & Baselines (Measured 2026-12-17)

- `.github/workflows/apply-web-platform-infra.yml`: `457,178 B` vs `485,000 B` re-arm / `488,000 B` ceiling (`27,822 B` headroom below re-arm).
- `.github/workflows/apply-deploy-pipeline-fix.yml`: `192,677 B` vs `490,000 B` shared gate.
- `apps/web-platform/infra/web-host-provisioner-parity.test.sh`: `FLOOR_RESOURCES = 31`, `FLOOR_DESTS = 96`, `W2_ALLOWED` = 8 entries, `ONLY_JUSTIFIED` = 18 entries, `ALLOWLIST` = 14 entries, `W2_CRED_RE = r'doppler_token|DOPPLER_TOKEN|soleur-doppler-token|push-infra-config'` (byte-pinned).
- `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh`: `M4a` pins exact sorted `web-2 dialers=[...]` string.
- `apps/web-platform/infra/web-hosts-generic.test.sh`: `IP_CEIL = 292`, `KEY_CEIL = 433` (bumped to `435` in PR 1 for `webhook_tls_verify_web2_from_web1`, retired at `#6964`).
- `apps/web-platform/infra/webhook-tls.test.sh`: `FLOOR = 140`.
- `apps/web-platform/infra/firewall-9000-deny.test.sh`: `FLOOR = 18`, `DENIED_PORTS = (9000, 9443)`.
- `apps/web-platform/infra/infra-config-install.sh`: `SERVICE_SHA256["/etc/systemd/system/webhook.service"] = "c8a2faf21b345ede92c7b2b8ba4d0c5b450c5f7f22ad86ed5bb7f4e63b4846b3"` (pinned by `infra-config-install.test.sh`).
- `apps/web-platform/infra/betterstack-logs-alerts.tf`: 25 explorations / 25 alerts (`EXPECT_BLOCKS = 25`, `MIN_PASSES = 116` in `logs-alert-query-period-ceiling.test.sh`; `values = [local.vector_prd_source_id]` count `== 25` in `betterstack-send-failed-alert-mutation.test.sh`). Count unchanged (0 new alerts added).
- `plugins/soleur/test/terraform-target-parity.test.ts`: `BRIDGE_REACHED` (8 entries) already includes `doppler_secret.webhook_tls_cert`, `doppler_secret.webhook_tls_key`, `doppler_service_token.webhook_tls_web`, `hcloud_server.web`, and `tls_self_signed_cert.webhook_tls` — zero `BRIDGE_REACHED` edit required.
- `plugins/soleur/test/cloud-init-user-data-size.test.ts`: `WEB_GZIP_BUDGET = 25_700` (measured `25,468 B` local / `~25,500 B` CI; `HETZNER_CAP = 32_768`).
- Four shell tests hardcode literal `templatefile("cloud-init.yml", { ... })` maps and MUST gain `webhook_tls_token="wt"`: `cloud-init-inngest-bootstrap.test.sh`, `cloud-init-web-zot-seed.test.sh`, `kernel-currency.test.sh`, `web-ghcr-deny.test.sh`.
- `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` `PQ-2` extracts lines strictly between `^STAGE=cloudflared_pq` and `^STAGE=assert_baked$`, so `/usr/local/bin/soleur-webhook-tls-activate` MUST be authored **before** `STAGE=cloudflared_pq` (and asserted inside `STAGE=assert_baked` before `FAILED_FILE=cloudflared-10-post-quantum.conf`).
- `scripts/lint-encryption-posture.py --repo-sweep`: currently `28 stores, 32 connections, 0 unledgered, 0 failing checks -> PASS`.
- `plugins/soleur/test/c4-count-parity.test.sh`: currently `13 passed, 0 failed`.

### Stack & Community Discovery

- Built-in stack skills detected: `soleur:typescript-node` (used for the two TS test files). No uncovered languages (`flutter`/`rust`/`elixir`/`go`/`swift`/`kotlin`/`php`) touched; community `agent-finder` skipped per `plan-community-discovery.md`.
- Functional overlap: none beyond the already-committed `#13782` `stunnel4` / `webhook-tls` infrastructure and ADR-218 alert framework.

## Research Reconciliation — Spec vs. Codebase

| Issue / brief claim | Codebase reality | Plan response |
|---|---|---|
| `terraform_data.webhook_tls_install` `for_each` over `var.web_hosts` (Issue #14081 Scope item 1) | `web-host-provisioner-parity.test.sh` hard-bans `for_each`/`count` on SSH `terraform_data` (ADR-114; CI has 2 distinct SSH routes and bare `-target` lists). | **CTO R2:** Add symmetric `terraform_data.webhook_tls_install_web2` twin (`local.web_2_ssh_host_key`), keep `webhook_tls_ca_web2` intact, and add read-only `terraform_data.webhook_tls_verify_web2_from_web1` (CTO R9). |
| Deliver terminator credential to `web-2` & fresh hosts | `web-host-provisioner-parity.test.sh` byte-pins `W2_CRED_RE = r'doppler_token\|DOPPLER_TOKEN\|soleur-doppler-token\|push-infra-config'` on all `web-2` dialers; `webhook-tls.tf` Invariant 4 bans `tls_*` and `doppler_secret.webhook_tls_*` in `hcloud_server.web` `user_data` while `webhook-tls.test.sh:379` additionally bans `doppler_service_token.webhook_tls_`. | **CTO R2 & R3:** Write `WEBHOOK_TLS_TOKEN=` in `/etc/default/webhook-tls-doppler` (with `DOPPLER_TOKEN=` fallback in `soleur-webhook-tls.sh`) so `W2_CRED_RE` stays 100% unmodified; update `web-host-provisioner-parity.test.sh:361` wording to `"carry no soleur/prd credential material"`; narrowly relax `webhook-tls.test.sh:379` for `doppler_service_token.webhook_tls_web.key` only while keeping `tls_*` and `doppler_secret.webhook_tls_*` banned. |
| Fresh-host bootstrap stage installs the terminator (Scope item 2) | `cloud-init.yml` already installs `stunnel4` (`apt_install`) and `soleur-host-bootstrap.sh` already installs the binary, 3 units, `webhook-tls.conf`, and `STAGE=webhook_tls_ca`; `cloud-init.yml` runs `set +e` + disarms `on_err` after extraction, and `ip_nonlocal_bind=1` only loads after `webhook_bound`. | **CTO R3 + SpecFlow Gaps 1–6:** Bake `/usr/local/bin/soleur-webhook-tls-activate` in `soleur-host-bootstrap.sh` (before `STAGE=cloudflared_pq`, asserted in `STAGE=assert_baked`, 0 `user_data` bytes) and invoke `/usr/local/bin/soleur-webhook-tls-activate \|\| exit 1` in `cloud-init.yml` strictly after both `soleur-wait-ready port 9000` and `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf`. |
| Single PR vs staged rollout | `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` race on one concurrency group; inside `apply-deploy-pipeline-fix.yml`, `deploy_pipeline_fix_web2` runs ahead of async `deploy_pipeline_fix` while `SERVICE_SHA256` triggers the `#6313` nonce-1 restart race. | **CTO R1 & R8:** Ship as **PR 1 (`Ref #14081`, this branch)** -> **PR 2a (`Ref #14081`, client cutover + N-host alert)** -> **PR 2b (`Closes #14081`, loopback narrowing + firewall guard + ledger/ADR/C4)**. |
| Re-scope `peer_sessions` on `web-1` once peer fan-out uses `:9443` (Scope item 5) | `deploy-peer` never passes `SOLEUR_DEPLOY_PEERS`, so `web-2` never fans out back to `web-1`; `webhook_tls_peer_absent` already pins `host_name = 'soleur-web-platform'`. | **CTO R4:** Keep `soleur-webhook-tls.sh` (`peer_sessions`) and `webhook_tls_peer_absent` SQL unchanged and active on `soleur-web-platform`; update comments, runbook, and ledger in PR 2b. |
| Narrow `webhook.service` to `-ip 127.0.0.1` and update firewall deny tests (Scope item 6) | `webhook.service` is 3-way lockstepped with `cloud-init.yml` (§4b) AND `infra-config-install.sh` `SERVICE_SHA256`; `firewall-9000-deny.test.sh` already denies `DENIED_PORTS = (9000, 9443)`. | **CTO R6:** Update all 3 lockstep files in PR 2b, keep `(9000, 9443)` denied in `firewall-9000-deny.test.sh`, and add `-ip 127.0.0.1` structural + mutation checks covering both `webhook.service` and `cloud-init.yml`. |
| `STAGE=webhook_tls_ca` future-`notBefore` check + T3n-B fixture (folded comment) | Ubuntu 24.04 CI runs OpenSSL 3.0.13 (no `openssl req/x509 -not_before`), `date -d "" +%s` exits `0` returning midnight today, `g3.py` bans `\|\|`/`&&`/second `case`, and `wca_stage.py` bans `/` tokens. | **CTO R7 + SpecFlow Gaps 11–14:** Use non-piped `openssl x509 -noout -startdate` + `${raw#notBefore=}` + non-empty/stripped/digit guards + `date -u -d` (`<= now + 300`); synthesize `future.pem` via `openssl ca -selfsign -batch`; mirror check in `soleur-webhook-tls.sh` `_cert_time_ok` (`fetch` + `die()` fallback). |

## Open Code-Review Overlap

Checked `gh issue list --label code-review --state open --limit 200` against all planned files:

- **`#12784`** (`infra(alerts): anchor inngest_luks_wrong_volume needles on both sides` — mentions `betterstack-logs-alerts.tf`): **Acknowledge.** Touches the unrelated `inngest_luks_wrong_volume` alert block; out of scope for `#14081` (PR 1 does not touch `betterstack-logs-alerts.tf` at all, and PR 2a edits only `webhook_tls_probe_silent`).
- **`#3216`** (`review: PR fix-dpf-regex-canary-bundle-3068` — mentions `ci-deploy.sh` / `server.tf`): **Acknowledge.** Historical code-review issue on unrelated canary-bundle code; out of scope for `#14081`.
- **`#2197`** (`refactor(billing): SubscriptionStatus type...` — incidental match): **Acknowledge.** Billing refactor unrelated to webhook TLS.

## Problem Statement

After `#13782` (PR `#14027` + PR `#14073`, ADR-346), `deploy.soleur.ai -> web-1` traverses private-network TLS 1.3 (`stunnel4` on `10.0.1.10:9443 -> 127.0.0.1:9000`), but two security/reliability gaps remain:

1. **Cleartext peer deploy fan-out & open private-interface `:9000`:** `web-2` does not run `soleur-webhook-tls.service` (nor do freshly booted web hosts activate it at boot). Consequently, `ci-deploy.sh` (`fan_out_to_peers` -> `/hooks/deploy-peer`) and `cat-deploy-state.sh` (`_peer_fetch` -> `/hooks/deploy-status`) still dial `http://<peer>:9000` in cleartext over `10.0.1.0/24`, `webhook.service` still binds `0.0.0.0:9000` on every web host, and `webhook_tls_probe_silent` watches only `soleur-web-platform`.
2. **Future-`notBefore` CA acceptance (folded PR `#14073` review finding):** `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` (and `soleur-webhook-tls.sh` `fetch`) validates certificate time only with `openssl x509 -checkend 86400` (`notAfter`). A mis-dated certificate whose `notBefore` lies in the future passes installation and breaks TLS verification fail-closed at runtime.

## Proposed Solution & Delivery Sequencing (CTO R1 & R8: PR 1 -> PR 2a -> PR 2b)

We execute `#14081` as three strictly ordered, zero-downtime PRs from this plan so no workflow concurrency race (`apply-web-platform-infra.yml` vs `apply-deploy-pipeline-fix.yml`) or `#6313` nonce-1 restart race (`deploy_pipeline_fix_web2` vs async `deploy_pipeline_fix`) can occur:

### Stage 1 — PR 1 (`Ref #14081`, THIS branch `feat-one-shot-14081-webhook-peer-tls` — executable now)
1. **Install terminator on `web-2` + cross-host verification (`server.tf`, `apply-web-platform-infra.yml`):**
   - Add `terraform_data.webhook_tls_install_web2` twin (`hcloud_server.web["web-2"].ipv4_address`, `local.web_2_ssh_host_key`, `script_path = "/root/tf-webhook-tls-install-web2-%RAND%.sh"`, `reinstall_generation = "1"`, `depends_on = [terraform_data.journald_persistent_web2, terraform_data.nonlocal_bind_sysctl_web2, terraform_data.webhook_tls_ca_web2, doppler_secret.webhook_tls_key, doppler_secret.webhook_tls_cert]`), placed **after** `terraform_data.webhook_tls_ca_web2` (`server.tf:3616-3661`) so `M3b` (`webhook-tls.test.sh:430`) continues mutating `webhook_tls_ca_web2`. Writes `WEBHOOK_TLS_TOKEN=` into `/etc/default/webhook-tls-doppler` (`rm -f -- "$0"`, `umask 0177`, `0600 root:root`), installs `stunnel4` if absent (`NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1`), disables stock `stunnel4.service`, installs the 5 baked files + `/etc/soleur/webhook-tls-ca.pem`, enables & starts `soleur-webhook-tls.service` + `soleur-webhook-tls-health.timer`, polls bounded readiness (`is-active` + exact `${WEB2_IP}:9443` + `fetch.rc == 0`), verifies local TLS 1.3 handshake + `soleur-webhook-tls` health emit, and prints `WEBHOOK_TLS_INSTALL_WEB2_OK bind=${WEB2_IP}:9443 fetch_rc=0`.
   - Update `terraform_data.webhook_tls_install` (`web-1`) secret `remote-exec` to write `WEBHOOK_TLS_TOKEN=` (migrating `web-1` cleanly in lockstep). Keep `terraform_data.webhook_tls_ca_web2` intact (zero destroys).
   - Add read-only `terraform_data.webhook_tls_verify_web2_from_web1` (also placed **after** `webhook_tls_ca_web2`; SSH on `web-1`, `depends_on = [terraform_data.webhook_tls_install, terraform_data.webhook_tls_install_web2]`, zero credentials, zero host file writes, `triggers_replace` keys `server_id = hcloud_server.web["web-1"].id`, `web2_install_id = terraform_data.webhook_tls_install_web2.id`, `web2_ip = var.web_hosts["web-2"].private_ip`, `ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)`). Executes 3-leg live verification from `web-1` to `https://${WEB2_IP}:9443/hooks/deploy-status`: Leg A (`--tlsv1.3 --cacert /etc/soleur/webhook-tls-ca.pem` -> `HTTP 403`, else `WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGA_FAIL`), Leg B (CA withheld -> `curl` rc `60`, else `WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGB_FAIL`), Leg C (`--tls-max 1.2` -> `000` + rc `35|56`, else `WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGC_FAIL`) + `openssl s_client -tls1_2` non-zero (else `WEBHOOK_TLS_WEB1_VERIFY_WEB2_TLS12_OPEN`), emitting `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK target=${WEB2_IP}:9443 legA=403 legB_rc=60 legC_rc=... tls12_rc=...`.
   - Add `-target=terraform_data.webhook_tls_install_web2 \` and `-target=terraform_data.webhook_tls_verify_web2_from_web1 \` in `.github/workflows/apply-web-platform-infra.yml` Leg 2 immediately after `-target=terraform_data.webhook_tls_ca_web2 \` (and strictly BEFORE `egress_gateway_web2`).
2. **Dual-key read + `notBefore` guard in `soleur-webhook-tls.sh`:**
   - Parse `^WEBHOOK_TLS_TOKEN=` first with `^DOPPLER_TOKEN=` fallback (`sed`, never `source`), exporting `DOPPLER_TOKEN="$_tok"` only to the `doppler` child.
   - Add `_cert_time_ok()` (with explicit `|| return 1` on EVERY step, because `soleur-webhook-tls.sh` runs under `set -uo pipefail` WITHOUT `set -e`): checks BOTH `openssl x509 -in "$1" -noout -checkend 86400 >/dev/null 2>&1 || return 1` AND `notBefore <= now + 300` (non-piped `openssl x509 -noout -startdate || return 1`, `${raw#notBefore=}`, `[[ "$nb" =~ [A-Za-z0-9] ]] || return 1`, `[[ "$nb" != "$raw" ]] || return 1`, `LC_ALL=C date -u -d "$nb" +%s || return 1`, `[[ "$nb_epoch" =~ ^[0-9]+$ ]] || return 1`, `(( nb_epoch <= now_epoch + 300 )) || return 1`). Call `_cert_time_ok` at BOTH fresh-cert validation (`|| die 95`) AND `die()` tmpfs fallback (also adding `[ ! -L "$RUN_DIR/key.pem" ] && [ ! -L "$RUN_DIR/cert.pem" ]` symlink guard before `chown`/`chmod`)!
3. **Fail-closed fresh-host terminator activation (`server.tf`, `cloud-init.yml`, `soleur-host-bootstrap.sh`, `webhook-tls.tf`):**
   - Pass `webhook_tls_token = doppler_service_token.webhook_tls_web.key` into `hcloud_server.web` `user_data` `templatefile(...)` (updating `webhook-tls.tf` Invariant 4 header to allow ONLY `doppler_service_token.webhook_tls_web.key` while keeping `tls_*` and `doppler_secret.webhook_tls_*` strictly banned, and noting shared multi-host terminator key custody across web hosts while container UID 1001 and bastion remain isolated).
   - In `cloud-init.yml` (zero added comments for `WEB_GZIP_BUDGET`):
     - Right after `/etc/default/luks-monitor`: `install -m 600 -o root -g root /dev/null /etc/default/webhook-tls-doppler` + `printf 'WEBHOOK_TLS_TOKEN=%s\n' '${webhook_tls_token}' > /etc/default/webhook-tls-doppler`.
     - Strictly after BOTH `soleur-wait-ready port 9000 webhook_bound || exit 1` AND `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf`: `/usr/local/bin/soleur-webhook-tls-activate || exit 1`.
   - In `soleur-host-bootstrap.sh`:
     - Validate `SOLEUR_PRIVATE_IP` as strict non-loopback IPv4 when rendering `/etc/soleur/webhook-tls.conf` (preserving literal `> /etc/soleur/webhook-tls.conf` for `web-host-provisioner-parity.test.sh:746`), and re-validate `BIND_IP` and regular non-symlink `/etc/soleur/webhook-tls.conf` inside the activator.
     - Author `/usr/local/bin/soleur-webhook-tls-activate` (`0755 root:root`, POSIX `/bin/sh`) **BEFORE `STAGE=cloudflared_pq`** (so PQ-2's `awk '/^STAGE=cloudflared_pq/.../^STAGE=assert_baked$/'` slice stays untouched) and assert `test -x /usr/local/bin/soleur-webhook-tls-activate` inside `STAGE=assert_baked` BEFORE `FAILED_FILE=cloudflared-10-post-quantum.conf`.
     - **CRITICAL `wca_stage.py` + `mbse` constraint (`F1`):** Because `soleur-webhook-tls-activate` sits above `STAGE=webhook_tls_ca;`, it **MUST use `set -u` ONLY** (NEVER `set -e`, `set -eu`, `set +e`, or `set -o errexit` on any standalone line, matching `soleur-doppler-download` at `:460` and `soleur-github-app-key-check` at `:773`), with explicit `if ...; then ...` error paths and zero `set -x` / `*_TOKEN` bindings (`lint-shell-trace-credential-refusal.py:84-86`).
     - Behavior of `soleur-webhook-tls-activate`: check `/usr/bin/stunnel4` executable, `/etc/default/webhook-tls-doppler`, `/etc/soleur/webhook-tls.conf`, and `/etc/soleur/webhook-tls-ca.pem` regular non-symlink readable, `BIND_IP` strict non-loopback IPv4 (no `127.*`, `0.0.0.0`, or non-`[0-9.]`); `systemctl enable soleur-webhook-tls.service soleur-webhook-tls-health.timer` (skipping redundant `stunnel4.service` disable / `daemon-reload` / `sysctl -p` already run immediately upstream in `soleur-host-bootstrap.sh:268-269` and `cloud-init.yml:653`, Simp-2); bounded 3-attempt start/restart loop (5s backoff on transient Doppler fetch failure at cold boot, polling up to 20 x 0.5s per attempt for `systemctl is-active --quiet`, exact `${BIND_IP}:9443` in `ss -ltnH 'sport = :9443'`, and `/run/soleur-webhook-tls/fetch.rc == 0`); resolve `ip` via `command -v ip` with `/usr/sbin/ip` fallback and capture its exit code separately (`if IP_OUT=$("$IP_BIN" -4 -o addr show 2>/dev/null); then ...`) so a missing/failing `ip` binary fails closed (runs `openssl s_client` or aborts) rather than silently skipping TLS 1.3 verification (cf. `#6415`, `S2`); when `IP_OUT` confirms `BIND_IP` is assigned on the NIC, require live verified TLS 1.3 handshake (`timeout -k 3 10 openssl s_client -connect "${BIND_IP}:9443" -tls1_3 -CAfile /etc/soleur/webhook-tls-ca.pem -verify_return_error -verify_ip "${BIND_IP}" </dev/null >/dev/null`), else emit `soleur-boot-emit webhook_tls_nic_deferred warning` (SpecFlow Gap 2); on any hard failure, verify `[ ! -L "$DDIR" ] && [ ! -L "$DDIR/webhook_tls_ready" ]`, write `( umask 077; ... )` redacted diagnostics (never reading `/etc/default/webhook-tls-doppler`, scrubbing `dp\.(st|pt|sa|ct|scim|audit)\.[A-Za-z0-9._-]{10,}` and `PRIVATE KEY`, structured `reason=... unit=... fetch_rc=... bind=...` LAST so `tail -c 180` keeps it), call `soleur-boot-emit webhook_tls_ready fatal`, and `exit 1`; on success, `systemctl restart soleur-webhook-tls-health.timer`, run `soleur-webhook-tls || true`, call `soleur-boot-emit webhook_tls_ready info`, and `exit 0`.
4. **`STAGE=webhook_tls_ca` future-`notBefore` gate (`soleur-host-bootstrap.sh`, `webhook-tls.test.sh`):**
   - Right after `openssl x509 -in "$WTLS_CA_TMP" -noout -checkend 86400 >/dev/null`:
     ```sh
     WTLS_CA_NB_RAW=$(openssl x509 -in "$WTLS_CA_TMP" -noout -startdate)
     WTLS_CA_NB=${WTLS_CA_NB_RAW#notBefore=}
     printf '%s\n' "$WTLS_CA_NB" | grep -q '[A-Za-z0-9]'
     [ "$WTLS_CA_NB" != "$WTLS_CA_NB_RAW" ]
     WTLS_CA_NB_EPOCH=$(LC_ALL=C date -u -d "$WTLS_CA_NB" +%s)
     WTLS_NOW_EPOCH=$(date -u +%s)
     printf '%s\n' "$WTLS_CA_NB_EPOCH" | grep -qxE '[0-9]+'
     [ "$WTLS_CA_NB_EPOCH" -le $((WTLS_NOW_EPOCH + 300)) ]
     ```
     (8 lines, closing both empty and whitespace-only `date -u -d "   " +%s` bypasses, zero `||`, zero `&&`, zero second `case`, zero `/` tokens, safe under `dash -eu` and `g3.py`/`wca_stage.py`!)
   - Synthesize portable `$WCA/fx/future.pem` via `openssl ca -selfsign -batch -notext -rand_serial -config "$WCA/ca.cnf" -keyfile ... -in "$WCA/future.csr" -startdate "$(date -u -d '+1 day' +%Y%m%d%H%M%SZ)" -enddate "$(date -u -d '+31 days' +%Y%m%d%H%M%SZ)"` (temp config with `[ca]`/`[CA_default]`, `database`, `new_certs_dir`, `default_md`, `policy`, `x509_extensions` setting `basicConstraints=critical,CA:FALSE`; works on OpenSSL 3.0.13 CI and OpenSSL 4.1.1 local), add to T3n-B FATAL precheck + `for _fx in ...` + `g3gates.py` (including both `printf` gate lines + extending `for _gi` at `:906` + adding `printf ` to `g3.py:860`) + dedicated sibling `future.pem` behavioural mutant block (since existing `_WCAM` loop at `:1073-1089` tests `exp`).
5. **Test parity updates + docs (`ADR-346` staging amendment, `betterstack-log-query.md`):**
   - Update `webhook-tls.test.sh`, `web-host-provisioner-parity.test.sh`, `web-host-provisioner-parity-mutation.test.sh`, `web-hosts-generic.test.sh`, `cloud-init-user-data-size.test.ts`, and the 4 hardcoded `templatefile("cloud-init.yml", ...)` shell tests.
   - **PR 1 -> PR 2a Entry Gate (mandatory post-merge soak, no SSH):**
     1. PR 1's `apply-web-platform-infra.yml` Leg 2 logs `WEBHOOK_TLS_INSTALL_OK`, `WEBHOOK_TLS_INSTALL_WEB2_OK`, and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK ... legA=403 legB_rc=60 ...`.
     2. Better Stack Logs readback (`bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 10` or raw SQL isolated on `SYSLOG_IDENTIFIER = 'webhook-tls-health'`) shows `>= 2` consecutive healthy rows from `host_name = 'soleur-web-2'` (`tls13_ok=1 tls12_refused=1 fetch_rc=0 served_sha256=cert_sha256 self_sessions>=1`) AND healthy rows from `host_name = 'soleur-web-platform'`.

### Stage 2 — PR 2a (`Ref #14081`, post-PR-1 soak — client cutover + N-host silence alert)
- Switch `ci-deploy.sh` (`fan_out_to_peers`) and `cat-deploy-state.sh` (`_peer_fetch`) to `https://<peer>:9443` with `--disable --noproxy '*' --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file"` (`ca_file="${SOLEUR_WEBHOOK_TLS_CA:-/etc/soleur/webhook-tls-ca.pem}"`), add IPv4 token check in `ci-deploy.sh` matching `cat-deploy-state.sh`, add `ca_missing` / `tls_error` taxonomy + `web-platform-release.yml` fast-fail on `unsigned|ca_missing`.
- Widen `betterstack-logs-alerts.tf` `webhook_tls_probe_silent_sql` to `greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT JSONExtractString(raw, 'host_name'))), 0) AS value`, dropping single-host `host_name = 'soleur-web-platform'` (CTO R5).
- Update `ci-deploy-test-01`, `ci-deploy-test-04`, `ci-deploy-test-06`, `cat-deploy-state.test.sh`, `web-platform-release-peer-gate.test.sh`, and `webhook-tls.test.sh` Guard 2 (`g2.py` + `_G2M` for N=2).
- **PR 2a -> PR 2b Entry Gate:** Live release deploy + `deploy-status` succeeds with `web-2` peer fan-out over `:9443` (zero `ca_missing`/`tls_error`), `soleur-web-2` `SOLEUR_WEBHOOK_TLS_HEALTH` shows `peer_sessions` carrying `10.0.1.10:<n>`, and `webhook_tls_probe_silent` holds at `0`.

### Stage 3 — PR 2b (`Closes #14081`, post-PR-2a proof — loopback narrowing + records)
- Narrow `apps/web-platform/infra/webhook.service` and `apps/web-platform/infra/cloud-init.yml` mirror to `-ip 127.0.0.1` + update lockstep `SERVICE_SHA256["/etc/systemd/system/webhook.service"]` in `apps/web-platform/infra/infra-config-install.sh` (keeping `soleur-wait-ready port 9000 webhook_bound || exit 1`).
- Keep `DENIED_PORTS = (9000, 9443)` in `apps/web-platform/infra/firewall-9000-deny.test.sh` and add structural + mutation assertions verifying `-ip 127.0.0.1` (rejecting `-ip 0.0.0.0` and omitted `-ip`) on both `webhook.service` and `cloud-init.yml`.
- Update prose in `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`, `apps/web-platform/infra/betterstack-logs-alerts.tf` (`webhook_tls_peer_absent` comments/`incident_cause`, keeping SQL active and pinned to `soleur-web-platform`, CTO R4), `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`, and `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`.
- Update `scripts/encryption-posture-ledger.json` (both `deploy.soleur.ai -> web-1 webhook` and sibling `web-2 cloudflared connector` rows: remove `:9000` residual, add honest multi-host key-custody + cross-host impersonation + no-per-host-revocation + N-host telemetry-spoofing `does_not_defend` disclosures per CPO-1 & CLO, retain `pqc_kex: "classical-exception"` tracking `#13778` and `disclosed_as: "not-publicly-claimed"` per CPO-2).
- Update `ADR-346` (`Peer Fan-out Cutover`, `status: accepted`) and C4 `knowledge-base/engineering/architecture/diagrams/model.c4` + regenerate `model.likec4.json` (`scripts/regenerate-c4-model.sh`).

## Technical Approach

### Architecture

```mermaid
flowchart LR
  GHA["GitHub Actions (release / infra-config)"] -->|"HTTPS + CF Access + HMAC"| Edge["Cloudflare edge (deploy.soleur.ai)"]
  Edge -->|"PQ-strict TLS 1.3 tunnel"| W2CF["web-2 cloudflared"]
  W2CF -->|"TLS 1.3 :9443 (ca_pool, verify on)"| ST1["web-1 stunnel4 10.0.1.10:9443"]
  ST1 -->|"loopback 127.0.0.1:9000"| WH1["web-1 webhook.service (PR 2b: -ip 127.0.0.1)"]
  WH1 -->|"PR 2a: ci-deploy / cat-deploy-state TLS 1.3 :9443 (--cacert)"| ST2["web-2 stunnel4 10.0.1.11:9443 (PR 1)"]
  ST2 -->|"loopback 127.0.0.1:9000"| WH2["web-2 webhook.service (PR 2b: -ip 127.0.0.1)"]
  ST1 -->|"5m health -> Vector Source 4"| BS["Better Stack: webhook_tls_probe_silent (PR 2a: N-host) + webhook_tls_peer_absent (web-1) + monitor_send_failed"]
  ST2 -->|"5m health -> Vector Source 4"| BS
  Fresh["Fresh cattle web host"] -->|"PR 1: cloud-init WEBHOOK_TLS_TOKEN + soleur-webhook-tls-activate + STAGE=webhook_tls_ca notBefore"| ST2
```

### Files to Edit (PR 1 — Executed on `feat-one-shot-14081-webhook-peer-tls`)

1. `apps/web-platform/infra/server.tf`:
   - `hcloud_server.web` `user_data` `templatefile(...)` map: add `webhook_tls_token = doppler_service_token.webhook_tls_web.key` with rationale comment (referencing `workspaces_luks_fresh_boot_token` precedent and CI-1 `tftest` note).
   - `terraform_data.webhook_tls_install`: change `DOPPLER_TOKEN=%s` -> `WEBHOOK_TLS_TOKEN=%s` in secret `remote-exec`.
   - Add `terraform_data.webhook_tls_install_web2` twin placed **after** `terraform_data.webhook_tls_ca_web2` (`web-2`, `local.web_2_ssh_host_key`, `script_path = "/root/tf-webhook-tls-install-web2-%RAND%.sh"`, `reinstall_generation = "1"`, `depends_on = [terraform_data.journald_persistent_web2, terraform_data.nonlocal_bind_sysctl_web2, terraform_data.webhook_tls_ca_web2, doppler_secret.webhook_tls_key, doppler_secret.webhook_tls_cert]`, split secret/non-secret `remote-exec`, `rm -f -- "$0"`, `umask 0177`, `WEBHOOK_TLS_TOKEN=`, `NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1`, readiness poll + local TLS 1.3 check + `soleur-webhook-tls` emit + `WEBHOOK_TLS_INSTALL_WEB2_OK`). Never put `DOPPLER_TOKEN` or `doppler_token` anywhere in this resource (`W2_CRED_RE`), and keep absolute paths out of `echo` error messages (`web-host-provisioner-parity.test.sh` destination sweep).
   - Add read-only `terraform_data.webhook_tls_verify_web2_from_web1` placed **after** `terraform_data.webhook_tls_ca_web2` (`web-1`, `local.web_1_ssh_host_key`, `script_path = "/root/tf-webhook-tls-verify-web2-%RAND%.sh"`, `depends_on = [terraform_data.webhook_tls_install, terraform_data.webhook_tls_install_web2]`, `triggers_replace` with `server_id = hcloud_server.web["web-1"].id`, `web2_install_id = terraform_data.webhook_tls_install_web2.id`, `web2_ip = var.web_hosts["web-2"].private_ip`, `ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)` — NO `hcloud_server.web["web-2"].id` so `_DIAL_HOST_RE` classifies it as `web-1`), running 3-leg `curl` (`%%{http_code}` escaped!) + `openssl s_client -tls1_2` against `https://${WEB2_IP}:9443/hooks/deploy-status` and printing `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK`.
2. `apps/web-platform/infra/soleur-webhook-tls.sh`:
   - In `fetch`: read `^WEBHOOK_TLS_TOKEN=` first, fall back to `^DOPPLER_TOKEN=` (`sed`, never `source`), pass `DOPPLER_TOKEN="$_tok"` only to `doppler`.
   - Add `_cert_time_ok()` with explicit `|| return 1` on every check (`set -uo pipefail`, no `set -e`), checking `-checkend 86400` AND `notBefore <= now + 300` (non-piped `openssl x509 -noout -startdate`, `${raw#notBefore=}`, `[[ "$nb" =~ [A-Za-z0-9] ]]`, prefix-stripped, `LC_ALL=C date -u -d`, `^[0-9]+$`); invoke in BOTH fresh-cert validation (`|| die 95`) AND `die()` tmpfs fallback (with `[ ! -L "$RUN_DIR/key.pem" ] && [ ! -L "$RUN_DIR/cert.pem" ]`).
   - Update top-of-file comment (multi-host, not web-1-only).
3. `apps/web-platform/infra/cloud-init.yml`:
   - Add 2 lines right after `/etc/default/luks-monitor` (zero prose comments): `install -m 600 -o root -g root /dev/null /etc/default/webhook-tls-doppler` + `printf 'WEBHOOK_TLS_TOKEN=%s\n' '${webhook_tls_token}' > /etc/default/webhook-tls-doppler`.
   - Add 1 line strictly after `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf` (and after `soleur-wait-ready port 9000 webhook_bound || exit 1`): `/usr/local/bin/soleur-webhook-tls-activate || exit 1`.
4. `apps/web-platform/infra/soleur-host-bootstrap.sh`:
   - Validate `SOLEUR_PRIVATE_IP` as non-loopback IPv4 at `:144` (keeping literal `> /etc/soleur/webhook-tls.conf` redirect).
   - Author `/usr/local/bin/soleur-webhook-tls-activate` (`0755 root:root`, POSIX `/bin/sh`, **`set -u` ONLY** — never `set -e`/`set -eu`/`set +e`, zero `set -x`/`*_TOKEN` bindings) **BEFORE `STAGE=cloudflared_pq`** (outside PQ-2's `awk` slice) and assert `FAILED_FILE=soleur-webhook-tls-activate; test -x /usr/local/bin/soleur-webhook-tls-activate` inside `STAGE=assert_baked` BEFORE `FAILED_FILE=cloudflared-10-post-quantum.conf`.
   - In `STAGE=webhook_tls_ca`: add the 8-line POSIX `sh` `notBefore <= now + 300` gate right after `-checkend 86400` (`grep -q '[A-Za-z0-9]'`, `LC_ALL=C date -u -d`, zero `||`, zero `&&`, zero second `case`, zero `/` tokens) and update stage header comment.
5. `apps/web-platform/infra/webhook-tls.tf`:
   - Header comments only (zero resource edits): update Invariant 4 to document that `hcloud_server.web` `user_data` passes ONLY `doppler_service_token.webhook_tls_web.key` while `tls_*` and `doppler_secret.webhook_tls_*` remain strictly banned, and supersede the single-host `web-2` key-isolation sentence (recording shared multi-host terminator key custody while container UID 1001 and bastion stay isolated).
6. `.github/workflows/apply-web-platform-infra.yml`:
   - In Leg 2 (`terraform plan ... ssh-stage.tfplan`), insert `-target=terraform_data.webhook_tls_install_web2 \` and `-target=terraform_data.webhook_tls_verify_web2_from_web1 \` immediately after `-target=terraform_data.webhook_tls_ca_web2 \` (before `egress_gateway_web2`).
7. `apps/web-platform/infra/webhook-tls.test.sh`:
   - Update `check_struct.py` (`hcloud_server.web` allows `webhook_tls_token = doppler_service_token.webhook_tls_web.key` only while banning `tls_*` / `doppler_secret.webhook_tls_*`; add structural checks for `webhook_tls_install_web2` mirroring `:390-400` secret/needrestart guards and `webhook_tls_verify_web2_from_web1`; invert old "must not enable" ban into positive ordering + fail-closed check for `soleur-webhook-tls-activate` in `cloud-init.yml` and `soleur-host-bootstrap.sh`; add batch mutations; avoid literal `"web-1"` strings so `KEY_CEIL` is not inflated).
   - Update `T3` sandbox: test `WEBHOOK_TLS_TOKEN=` primary, legacy `DOPPLER_TOKEN=` fallback, and future-`notBefore` refusal (`die 95` on fresh fetch AND on tmpfs fallback).
   - Add `future.pem` (synthesized portably via `openssl ca -selfsign -batch -notext -rand_serial` with temp config) to `T3n-B` + FATAL precheck + `for _fx in ...` + `g3gates.py` (pinning both `printf` gate lines + extending `for _gi` at `:906` + adding `printf ` to `g3.py:860`) + dedicated sibling `future.pem` behavioural mutant block; add hermetic sandbox tests for `/usr/local/bin/soleur-webhook-tls-activate` (happy, late-NIC warning, `ip`-command fault fail-closed, fetch/bind failure -> fatal emit + exit 1); bump `FLOOR` to exact measured count.
8. `apps/web-platform/infra/web-host-provisioner-parity.test.sh`:
   - Bump `FLOOR_RESOURCES = 33` (31 + `webhook_tls_install_web2` + `webhook_tls_verify_web2_from_web1`).
   - Add `"webhook_tls_install_web2"` to `W2_ALLOWED` (8 -> 9). Keep `W2_CRED_RE` byte-identical; update line `:361` ok-message wording from `"carry no credential material"` to `"carry no soleur/prd credential material"`.
   - Remove `"webhook_tls_install@web-2"` from `ONLY_JUSTIFIED`; add `"webhook_tls_verify_web2_from_web1@web-2"` (`role-only: probes web-2:9443 from web-1 over private net, mirroring webhook_tls_ca_web2@web-1`).
   - Remove `"/etc/default/webhook-tls-doppler"` from `ALLOWLIST` (now fresh-boot covered by `cloud-init.yml`).
   - Verify `FLOOR_DESTS` stays `96` (zero new destinations introduced by `webhook_tls_install_web2` or read-only `webhook_tls_verify_web2_from_web1`).
9. `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh`:
   - Update `M1` (`:469`) from `"1: swept only 30 SSH-connected"` to `"1: swept only 32 SSH-connected"` (`FLOOR_RESOURCES - 1`).
   - Update `M4a` (`:507`) expected sorted `web-2 dialers=[...]` literal to include `'webhook_tls_install_web2'`.
10. `apps/web-platform/infra/web-hosts-generic.test.sh`:
    - Bump `KEY_CEIL` `433 -> 435` (for `webhook_tls_verify_web2_from_web1`'s 2 `"web-1"` refs in `server.tf`; verify exact measured count during work; keep `IP_CEIL = 292`).
11. `plugins/soleur/test/cloud-init-user-data-size.test.ts`:
    - Add deterministic high-entropy 60-char model for `webhook_tls_token` (`WEBHOOK_TLS_TOKEN_FIXTURE`, mirroring `GITHUB_APP_TOKEN_FIXTURE`), measure local + CI delta, and re-baseline `WEB_GZIP_BUDGET` modestly (~`25_700 -> 26_000`, keeping ~180–200 B headroom and >6.5 KB under `HETZNER_CAP = 32_768`).
12. Four hardcoded `templatefile("cloud-init.yml", ...)` shell tests (add `webhook_tls_token="wt"` to each literal map):
    - `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`
    - `apps/web-platform/infra/cloud-init-web-zot-seed.test.sh`
    - `apps/web-platform/infra/kernel-currency.test.sh`
    - `apps/web-platform/infra/web-ghcr-deny.test.sh`
13. `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md`:
    - Add `## Peer Fan-out Staging (#14081 PR 1, adopting)` section recording CTO R1–R9, multi-host terminator key custody superseding single-host `web-2` isolation, and PR 2a/2b entry gates.
14. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`:
    - Document `soleur-web-2` `SOLEUR_WEBHOOK_TLS_HEALTH` readback, `WEBHOOK_TLS_INSTALL_WEB2_OK` / `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK` log anchors (anchored on runtime tokens `[0-9]` so workflow-echo greps return 0 matches), and `reinstall_generation` on `webhook_tls_install_web2`.

*(Deferred to PR 2a & PR 2b — NOT edited on this branch, tracked by open `#14081`: `ci-deploy.sh`, `cat-deploy-state.sh`, `web-platform-release.yml`, `betterstack-logs-alerts.tf`, `webhook.service`, `infra-config-install.sh`, `firewall-9000-deny.test.sh`, `verify-tunnel-ingress-origin.sh`, `scripts/encryption-posture-ledger.json`, `model.c4`/`model.likec4.json`, `ci-deploy-test-*`, `cat-deploy-state.test.sh`, `web-platform-release-peer-gate.test.sh`, `deploy-status-debugging.md`.)*

### Implementation Phases (PR 1 — `feat-one-shot-14081-webhook-peer-tls`)

- **Phase 1 — RED Tests & Guard Extensions:**
  - Add failing tests first (`cq-write-failing-tests-before`): `future.pem` T3n-B fixture + `g3gates.py` + `_WCAM` mutant, `soleur-webhook-tls.sh` `WEBHOOK_TLS_TOKEN=` + `DOPPLER_TOKEN=` fallback + future-`notBefore` fetch/fallback refusal rows, `soleur-webhook-tls-activate` behavioral + ordering checks, and `webhook_tls_install_web2` / `webhook_tls_verify_web2_from_web1` structural assertions in `webhook-tls.test.sh`. Confirm RED before editing production scripts/HCL.
- **Phase 2 — Scripts & Fresh-Host Bootstrap:**
  - Update `soleur-webhook-tls.sh` (dual-key read + `_cert_time_ok` `notBefore <= now + 300`), `soleur-host-bootstrap.sh` (`soleur-webhook-tls-activate` before `STAGE=cloudflared_pq`, `assert_baked` entry, `STAGE=webhook_tls_ca` `notBefore` gate), and `cloud-init.yml` (`/etc/default/webhook-tls-doppler` + `soleur-webhook-tls-activate || exit 1`). Run `shellcheck` + `dash -n` + `webhook-tls.test.sh` + `soleur-host-bootstrap-observability.test.sh`.
- **Phase 3 — Terraform IaC, Workflow Targets & Parity Suites:**
  - Update `server.tf` (`webhook_tls_token`, `webhook_tls_install`, `webhook_tls_install_web2`, `webhook_tls_verify_web2_from_web1`), `webhook-tls.tf` comments, `.github/workflows/apply-web-platform-infra.yml` Leg 2 targets, `web-host-provisioner-parity.test.sh`, `web-host-provisioner-parity-mutation.test.sh`, `web-hosts-generic.test.sh`, `cloud-init-user-data-size.test.ts`, and the 4 `templatefile("cloud-init.yml", ...)` shell tests.
- **Phase 4 — Docs, ADR-346 Amendment & Full Verification:**
  - Update `ADR-346` (`Peer Fan-out Staging`) and `betterstack-log-query.md`.
  - Run `terraform validate`, `shellcheck`, `dash -n`, all affected bash/bun test suites (`webhook-tls.test.sh`, `web-host-provisioner-parity.test.sh`, `web-host-provisioner-parity-mutation.test.sh`, `web-hosts-generic.test.sh`, `soleur-host-bootstrap-observability.test.sh`, `firewall-9000-deny.test.sh`, `cloud-init-{inngest-bootstrap,web-zot-seed}.test.sh`, `kernel-currency.test.sh`, `web-ghcr-deny.test.sh`, `bun test --timeout 60000 plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/workflow-file-size.test.ts`), `python3 scripts/lint-encryption-posture.py --repo-sweep`, `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`, and `.github/scripts/validate-infra-templates.sh`.
  - Verify `gh pr view --json closingIssuesReferences` is `[]` (PR 1 uses `Ref #14081`, NEVER `Closes #14081`).

## Infrastructure (IaC)

### Terraform changes

- **Existing Terraform root:** `apps/web-platform/infra` (R2 remote backend, no new root, no new providers or version-pin changes).
- **Resources added in PR 1:**
  - `terraform_data.webhook_tls_install_web2` (`server.tf`) — SSH twin installing `soleur-webhook-tls.service` + `soleur-webhook-tls-health.timer` on `web-2` (`10.0.1.11:9443 -> 127.0.0.1:9000`).
  - `terraform_data.webhook_tls_verify_web2_from_web1` (`server.tf`) — read-only SSH 3-leg verifier from `web-1` to `web-2:9443`.
- **Resources updated in PR 1:**
  - `terraform_data.webhook_tls_install` (`server.tf`) — `/etc/default/webhook-tls-doppler` key renamed `DOPPLER_TOKEN=` -> `WEBHOOK_TLS_TOKEN=`.
  - `hcloud_server.web` `user_data` (`server.tf`) — adds `webhook_tls_token = doppler_service_token.webhook_tls_web.key` (`ignore_changes = [user_data]` -> 0 diff on live hosts).
- **Sensitive variables:** Zero new `TF_VAR_*` root variables; reuses existing `doppler_service_token.webhook_tls_web.key` (already in state and in `BRIDGE_REACHED`).
- **Workflow `-target` placement:** `.github/workflows/apply-web-platform-infra.yml` Leg 2 (`ssh-stage.tfplan`) gains `-target=terraform_data.webhook_tls_install_web2 \` and `-target=terraform_data.webhook_tls_verify_web2_from_web1 \` right after `-target=terraform_data.webhook_tls_ca_web2 \` (strictly before `egress_gateway_web2`). Leg 1 unchanged in PR 1.
- **`tftest` CI-1 guardrail:** Verified all 3 `apps/web-platform/infra/tests/*.tftest.hcl` files never run `command = apply` on `hcloud_server.web`; because `hcloud_server.web` `user_data` now references `doppler_service_token.webhook_tls_web.key` (which transitively references `prevent_destroy = true` `doppler_project.webhook_tls` / `doppler_environment.webhook_tls_prd`), no future `tftest.hcl` may run `command = apply` targeting `hcloud_server.web`.

### Apply path

- **Chosen path:** Cloud-init + baked bootstrap (`soleur-host-bootstrap.sh` + `/usr/local/bin/soleur-webhook-tls-activate`) for fresh cattle births, paired with Leg 2 SSH `terraform_data` provisioners for running `web-1` (LUKS-pinned, unreplaceable until `#6964`) and live `web-2` (avoiding a disruptive connector-host replace).
- **PR 1 merge apply:** Automated via `.github/workflows/apply-web-platform-infra.yml` on push to `main`. Leg 1 is a no-op. Leg 2 replaces `webhook_tls_install` (~1s stunnel restart on `web-1`, `webhook.service` untouched), creates `webhook_tls_install_web2` on `web-2` (`depends_on` includes `webhook_tls_ca_web2` to prevent concurrent `/etc/soleur/webhook-tls-ca.pem` races), then creates read-only `webhook_tls_verify_web2_from_web1` proving live `web-1 -> web-2:9443`. Zero app-container or user-facing downtime.
- **PR 2a / PR 2b merge applies:** Automated via `apply-deploy-pipeline-fix.yml` and `apply-web-platform-infra.yml` (serialized by shared `concurrency.group: terraform-apply-web-platform-host`). Order-independent because PR 1 already staged `:9443` + health timers on both hosts and PR 2a keeps `:9000` open until PR 2b.

### Host fan-out

| SSH `terraform_data` resource | Classification | Target host | Sibling & fresh-boot coverage |
|---|---|---|---|
| `terraform_data.webhook_tls_install` | `twin` (was `role-only`) | `web-1` | Running `web-2` covered by `terraform_data.webhook_tls_install_web2`; fresh cattle hosts covered by `cloud-init.yml` + `soleur-host-bootstrap.sh` (`soleur-webhook-tls-activate`). Remove `webhook_tls_install@web-2` from `ONLY_JUSTIFIED`. |
| `terraform_data.webhook_tls_install_web2` | `twin` (new, PR 1) | `web-2` | Symmetric `<base>_web2` twin of `webhook_tls_install`; pins `local.web_2_ssh_host_key`; carries zero `W2_CRED_RE` tokens (`WEBHOOK_TLS_TOKEN=`). Add to `W2_ALLOWED`. |
| `terraform_data.webhook_tls_ca_web2` | `role-only` (unchanged) | `web-2` | Keeps `webhook_tls_ca_web2@web-1` in `ONLY_JUSTIFIED` (zero-cred CA + `web-2 -> web-1:9443` 3-leg connector verifier). |
| `terraform_data.webhook_tls_verify_web2_from_web1` | `role-only` (new, PR 1) | `web-1` | Add `webhook_tls_verify_web2_from_web1@web-2` to `ONLY_JUSTIFIED` (`role-only`: read-only 3-leg verifier of `web-2:9443` from `web-1`, mirror of `webhook_tls_ca_web2@web-1`, zero host writes). |

### Distinctness / drift safeguards

- `hcloud_server.web` keeps `ignore_changes = [user_data, ssh_keys, image, placement_group_id]`.
- `doppler_project.webhook_tls`, `doppler_environment.webhook_tls_prd`, `tls_private_key.webhook_tls`, and `tls_self_signed_cert.webhook_tls` keep `prevent_destroy = true`; cert keeps `ignore_changes = [ip_addresses]` and no `early_renewal_hours`.
- Secret-only `remote-exec` in `webhook_tls_install_web2` begins with `set -e`, `rm -f -- "$0"`, `umask 0177`, `install -m 0600 -o root -g root /dev/null /etc/default/webhook-tls-doppler` before writing `WEBHOOK_TLS_TOKEN=`.
- Non-secret `remote-exec` suppresses `needrestart` (`NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1`) on `apt-get install -y --no-install-recommends stunnel4`.
- `dev != prd` distinctness: `soleur-webhook-tls/prd` is a dedicated production-only isolated Doppler project; no dev config or app-container secret is touched.
- State storage: R2 encrypted Terraform remote state (existing root); disclosed honestly in `does_not_defend`.

### Vendor-tier reality check

- **Better Stack (free tier, `var.betterstack_paid_tier = false`):** Zero new explorations or alerts created in PR 1, PR 2a, or PR 2b (PR 2a edits `webhook_tls_probe_silent` SQL in place). `web-2` adds ~288 `SOLEUR_WEBHOOK_TLS_HEALTH` rows/day (~1.1% of 25k/day cap).
- **Doppler:** Zero new projects, environments, tokens, or secrets (reuses `soleur-webhook-tls/prd` and `doppler_service_token.webhook_tls_web`).
- **Hetzner Cloud:** Zero new servers, volumes, or firewalls; `user_data` remains ~25.5–25.8 KB base64gzip'd (~7 KB below 32,768 B cap).

## Downtime & Cutover

- **Offline-inducing operations:**
  1. PR 1 Leg 2 replaces `terraform_data.webhook_tls_install` on `web-1` (migrating `soleur-webhook-tls.sh` + `WEBHOOK_TLS_TOKEN=`), causing one planned ~1s `systemctl restart soleur-webhook-tls.service` on `web-1:9443`. `app.soleur.ai` user traffic does NOT traverse `:9443` (zero end-user downtime). `apply-web-platform-infra.yml` runs on `push` (~2 min), ahead of `web-platform-release.yml` (`workflow_run` after CI, ~10–15 min later), and `scheduled-inngest-health.yml` retries 3x.
  2. PR 2b restarts `webhook.service` on `web-1` and `web-2` (~1s per host) to apply `-ip 127.0.0.1` — zero user-facing downtime, and peer fan-out is already live on `:9443` from PR 2a.
- **Zero-downtime path (defaulted to via CTO R1 & R8):**
  - 3-stage expand-contract (`PR 1 -> PR 2a -> PR 2b`):
    1. **PR 1 (Expand):** `web-2:9443` goes live and `web-1 -> web-2:9443` is verified while `:9000` carries all peer traffic undisturbed.
    2. **PR 2a (Switch clients):** `ci-deploy.sh` & `cat-deploy-state.sh` move to `https://<peer>:9443` while `:9000` remains open on both hosts.
    3. **PR 2b (Contract):** `webhook.service` narrows to `127.0.0.1:9000` only after a real release deploy proved peer fan-out over `:9443`.
- **Per-stage verification & rollback:**
  - **PR 1 verification:** Leg 2 logs `WEBHOOK_TLS_INSTALL_OK`, `WEBHOOK_TLS_INSTALL_WEB2_OK`, and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK ... legA=403 legB_rc=60 ...`; Better Stack shows `>= 2` consecutive healthy `SOLEUR_WEBHOOK_TLS_HEALTH` rows from `soleur-web-2` and `soleur-web-platform`.
  - **PR 1 rollback:** Because PR 1 leaves all live `:9000` peer callers untouched and `soleur-webhook-tls.sh` retains `DOPPLER_TOKEN=` fallback, an emergency rollback only needs reverting `cloud-init.yml`, `soleur-host-bootstrap.sh`, and their parity-test pins (zero impact on active deploys or `web-1:9443`). To also purge `webhook_tls_install_web2` and `webhook_tls_verify_web2_from_web1` from Terraform state cleanly without SSH/`[ack-destroy]` while preserving `terraform-target-parity.test.ts` closed-universe parity, follow the repo's `#8754` 2-commit `removed { from = ...; lifecycle { destroy = false } }` sequence on Leg 1 (remove resource blocks + Leg 2 `-target` lines + parity updates with temporary `BRIDGELESS_TERRAFORM_DATA_ALLOWLIST` and Leg 1 `-target` entries + `removed` blocks; then drop the `removed` blocks, temporary Leg 1 `-target` lines, and temporary allowlist entries in a follow-up commit).
  - **PR 2a rollback:** Single-commit `git revert` restores `http://<peer>:9000` and 1-host `webhook_tls_probe_silent` with zero downtime because `webhook.service` is still bound to `0.0.0.0:9000` and zero resources are destroyed.
  - **PR 2b rollback (2-step coupled order per CPO-5 & CTO R8):** Revert **PR 2b FIRST** (restoring `webhook.service` + `cloud-init.yml` + `SERVICE_SHA256` to `-ip 0.0.0.0` via `apply-deploy-pipeline-fix.yml` while clients remain live on `:9443`, keeping both Better Stack alerts un-orphaned), and ONLY THEN revert PR 2a if `:9443` itself must be abandoned.

## Hypotheses

Triggered by `hr-ssh-diagnosis-verify-firewall` (plan touches firewall tests and SSH `terraform_data` provisioners). L3 -> L7 verification state:

1. **L3 — Firewall allow-list (`hcloud_firewall.web`):** Verified statically via `apps/web-platform/infra/firewall-9000-deny.test.sh` (18/18 green on `HEAD`: public inbound TCP denies `9000`, `9443`, straddling ranges, and `any`); private network `10.0.1.0/24` has zero Hetzner firewall blocking inter-host TCP `:9443` (`network.tf` + live `#13782` PR 1 apply run `49059146124` `WEBHOOK_TLS_WEB2_VERIFY_OK` proved `10.0.1.11 -> 10.0.1.10:9443`). CI Leg 2 SSH reaches `web-1` and `web-2` via the Cloudflare Tunnel SSH bridge (`cf-tunnel-ssh-bridge`), not static runner egress IPs.
2. **L3 — DNS / routing (`10.0.1.0/24` private NIC):** Verified in reverse direction (`web-2 -> web-1:9443` in run `49059146124`). Forward direction (`web-1 -> web-2:9443`) is explicitly unverified on live hosts today and is verified deterministically by PR 1's `terraform_data.webhook_tls_verify_web2_from_web1` (`WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK`) before PR 2a cuts over.
3. **L7 — TLS / proxy layer (`stunnel4` `:9443`):** Verified live on `web-1` (`10.0.1.10:9443`, `tls13_ok=1 tls12_refused=1`); `web-2` (`10.0.1.11:9443`) does not yet run `soleur-webhook-tls.service` — staged and verified by PR 1 `webhook_tls_install_web2` + `webhook_tls_verify_web2_from_web1` + Better Stack `SOLEUR_WEBHOOK_TLS_HEALTH` readback.
4. **L7 — Application layer (`webhook.service` `:9000`):** Verified from repo (`cloud-init.yml`, `server.tf` `deploy_pipeline_fix_web2`, `hooks.json.tmpl`) that `web-2` runs `webhook.service` answering `403` to unsigned GET `/hooks/deploy-status`; proven live end-to-end by `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK legA=403` in PR 1 Leg 2.

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md` in place** (no new ADR ordinal needed; `#14081` is already listed in `ADR-346` frontmatter `related:` and Decision item 5):
  - **PR 1:** Append `## Peer Fan-out Staging (#14081 PR 1, adopting)` recording CTO Rulings R1–R9, superseding Decision item 2's single-host `web-2` key-isolation claim with honest multi-host terminator key custody (`web-1`, `web-2`, fresh web hosts hold `WEBHOOK_TLS_TOKEN=`, while Next.js container UID 1001 and bastion remain isolated), and recording the PR 2a/2b entry gates.
  - **PR 2b:** Append `## Peer Fan-out Cutover (#14081 PR 2a/2b, accepted)` recording client TLS 1.3 cutover, `-ip 127.0.0.1` narrowing, N-host `webhook_tls_probe_silent`, and removal of the `:9000` residual.

### C4 views

Read all three canonical LikeC4 files in full (`knowledge-base/engineering/architecture/diagrams/{spec.c4,model.c4,views.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS at HEAD):

- **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — none added or changed.
- **External systems / vendors checked:** `cloudflare`, `doppler`, `betterstack`, `sentry`, `github`, `hetzner` (via `platform.infra.hetzner`) — all already modeled; zero new vendors.
- **Containers / data stores checked:** `platform.infra.tunnel`, `platform.infra.hetzner`, `platform.infra.bastion` — all already modeled.
- **Access / transport relationships checked:**
  - `platform.infra.tunnel -> platform.infra.hetzner` (`model.c4` tunnel container description and edge prose): already accurately describes `deploy. -> https://<web-1>:9443 (stunnel4 TLS 1.3, pinned CA, verify on) -> webhook :9000 over loopback (#13782 / ADR-346)`.
  - **PR 1 C4 impact:** **No C4 edit in PR 1** — PR 1 stages `web-2:9443` without moving live peer fan-out off `:9000` or changing any counted cardinality (`c4-count-parity.test.sh` 13/13 PASS; no new workflow, cron monitor, or external system).
  - **PR 2b C4 deliverable:** Update `model.c4` prose on `platform.infra.hetzner` / `tunnel -> hetzner` to record that web-host peer deploy fan-out (`deploy-peer` / `deploy-status`) traverses private-network TLS 1.3 `:9443` and `webhook.service` binds loopback `127.0.0.1:9000`, regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, and run `c4-count-parity.test.sh` + vitest C4 tests (`c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-canonical-mirror.test.ts`).

## Non-Goals

- **No Ubuntu 26.04 / OpenSSL 3.5+ ML-KEM upgrade on `stunnel4`:** tracked by `#13777` and `#13778` (Wave 3, Epic `#13780`).
- **No public PQC or private-network TLS claims / legal-doc edits / `feature-tweet`:** blocked until live `production-image` measurement + CLO attestation (`#13779`, CPO-2).
- **No Zot `:5000` TLS migration:** tracked separately by `#10136`.
- **No `web-1` LUKS-pet retirement or `for_each` SSH provisioner cleanup:** tracked by `#6964`.
- **No new `AGENTS.md` rule and no new model-visible skill** (Epic `#13780` standing constraint).
- **PR 2a & PR 2b cutover/narrowing deliverables:** explicitly sequenced after PR 1's live soak gate and tracked by keeping `#14081` OPEN (`Ref #14081` on PR 1, `Closes #14081` on PR 2b).

## Alternative Approaches Considered

| Alternative | Why rejected |
|---|---|
| Single PR combining `web-2` terminator install + `ci-deploy.sh`/`cat-deploy-state.sh` cutover + `webhook.service -ip 127.0.0.1` + N-host alert | Unordered `concurrency.group` race between `apply-deploy-pipeline-fix.yml` and `apply-web-platform-infra.yml`, plus Leg 1 alert widening ahead of Leg 2 timer install, plus `#6313` nonce-1 race between `deploy_pipeline_fix_web2` and async `deploy_pipeline_fix` (CTO R1 & R8). |
| Convert `terraform_data.webhook_tls_install` to `for_each = var.web_hosts` | Hard-banned by ADR-114 / `web-host-provisioner-parity.test.sh`; breaks distinct `web-1`/`web-2` SSH routes and bare `-target` workflow wiring (CTO R2). |
| Keep `DOPPLER_TOKEN=` in `/etc/default/webhook-tls-doppler` and carve an exemption into `W2_CRED_RE` | Breaks the byte-exact `W2_CRED_RE` pin and weakens the mechanical `soleur/prd` credential boundary on `web-2` (CTO R2). |
| Per-host TLS keypair and separate Doppler project for `web-2` | Multiplies isolated Doppler projects and CA bundles on every host/bastion with no security gain on a symmetric web tier (`proxy-tls.tf` already shares one multi-SAN cert, CTO R2). |
| Rely on local `web-2 -> web-2:9443` curl alone in PR 1 (no `web-1 -> web-2:9443` check) | Local dial traverses loopback (`lo`), never testing `web-1`'s `curl` build, on-disk CA, or `10.0.1.0/24` cross-host path prior to PR 2a (CTO R9, CPO-4). |

## User-Brand Impact

- **If this lands broken, the user experiences:** stalled `app.soleur.ai` releases/hotfixes (if peer deploy fan-out or `deploy-status` breaks across `web-1`/`web-2`), or failed `web-2` cattle rebuilds that drop the active Cloudflare Tunnel connector (`deploy.`, `ssh.`, `registry.`) or HA standby capacity (if `soleur-webhook-tls-activate` or the `notBefore` guard false-aborts a healthy boot).
- **If this leaks, the user's infrastructure control plane / deploy workflow is exposed via:** cleartext `:9000` peer deploy traffic on `10.0.1.0/24` (if cutover fails open), or accidental leakage of `WEBHOOK_TLS_KEY` / `doppler_service_token.webhook_tls_web` into `soleur/prd` (UID 1001 Next.js container) or Terraform logs.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** `deploy.soleur.ai` and peer deploy fan-out are the sole production release and `/hooks/infra-config` control plane across both web hosts; a broken cutover or boot gate can block urgent fixes or drop the active tunnel connector for all Segment B design partners, warranting `single-user incident` (`requires_cpo_signoff: true` and review-time `soleur:engineering:review:user-impact-reviewer`, CPO-6).

<!-- CPO conditions (2026-12-17): CPO-1 honest multi-host key custody in PR 2b ledger (PR 1 untouched); CPO-2 disclosed_as=not-publicly-claimed, zero feature-tweet, zero legal-doc edits; CPO-3 strict Phase 4 soft-freeze scope; CPO-4 pre-PR-2a no-SSH soak gate (WEBHOOK_TLS_INSTALL_WEB2_OK + WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK + >=2 soleur-web-2 health rows); CPO-5 verified PR 1 / PR 2a / PR 2b rollback recipes; CPO-6 full plan gates + user-impact-reviewer at review time. -->

## Observability

```yaml
liveness_signal:
  what: "5-minute SOLEUR_WEBHOOK_TLS_HEALTH structured syslog row emitted by soleur-webhook-tls-health.timer on every web host (soleur-web-platform and soleur-web-2), carrying unit, nrestarts, fetch_rc, bind, listener, tls13_ok, tls12_refused, served_sha256, cert_sha256, notafter_days, peer_sessions, and self_sessions"
  cadence: "5m (OnUnitActiveSec=5min, AccuracySec=1s); evaluated every 300s over a 900s window by Better Stack logtail_exploration_alert.webhook_tls_probe_silent"
  alert_target: "Better Stack Logs alert email (soleur-webhook-tls-probe-silent-prd and soleur-webhook-tls-peer-absent-prd, escalation_target paid-tier policy or free-tier team)"
  configured_in: "apps/web-platform/infra/soleur-webhook-tls-health.timer, apps/web-platform/infra/soleur-webhook-tls.sh, apps/web-platform/infra/vector.toml (Source 4 webhook-tls-health), apps/web-platform/infra/betterstack-logs-alerts.tf (webhook_tls_probe_silent and webhook_tls_peer_absent)"

error_reporting:
  destination: "Better Stack Logs via Vector Source 4 (user.crit SOLEUR_WEBHOOK_TLS_REFUSED -> logtail_exploration_alert.monitor_send_failed) and Sources 1 & 2 (stunnel4 syslog = yes PRIORITY 2-4); Sentry web-platform via baked SOLEUR_SENTRY_DSN on fresh-host boot fatal (soleur-boot-emit webhook_tls_ready fatal and soleur-host-bootstrap emit_fail stage=webhook_tls_ca)"
  fail_loud: "SOLEUR_WEBHOOK_TLS_REFUSED reason=<comma-list> at user.crit; fresh-host boot emits Sentry fatal tagged stage=webhook_tls_ready or stage=webhook_tls_ca and exits 1 (preventing /run/soleur-hostscripts.ok or terminal container start); Leg 2 fails loudly with WEBHOOK_TLS_INSTALL_NOT_READY or WEBHOOK_TLS_WEB1_VERIFY_WEB2_{LEGA_FAIL,LEGB_FAIL,LEGC_FAIL,TLS12_OPEN}; PR 2a deploy-status reports explicit ca_missing (fast-fail in web-platform-release.yml) or tls_error"

failure_modes:
  - mode: "web-2 stunnel4 terminator fails to start, bind 10.0.1.11:9443, or fetch keypair from soleur-webhook-tls/prd"
    detection: "PR 1 Leg 2 readiness poll fails with WEBHOOK_TLS_INSTALL_NOT_READY (exit 1); runtime timer emits user.crit SOLEUR_WEBHOOK_TLS_REFUSED reason=listener_down|fetch_failed|tls13_fail via Vector Source 4"
    alert_route: "GitHub Actions apply-web-platform-infra.yml failure + Better Stack logtail_exploration_alert.monitor_send_failed (email)"
  - mode: "web-1 -> web-2:9443 cross-host TLS 1.3 handshake, CA pin, or TLS 1.2 refusal fails"
    detection: "PR 1 Leg 2 terraform_data.webhook_tls_verify_web2_from_web1 fails non-zero (WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGA_FAIL|LEGB_FAIL|LEGC_FAIL|TLS12_OPEN); in PR 2a+, cat-deploy-state.sh reports ca_missing or tls_error and ci-deploy.sh logs FANOUT TLS verification failure"
    alert_route: "GitHub Actions apply-web-platform-infra.yml / web-platform-release.yml failure alert"
  - mode: "soleur-webhook-tls-health.timer or Vector stops shipping health rows on web-1 or web-2"
    detection: "Better Stack logtail_exploration_alert.webhook_tls_probe_silent (PR 1: web-1; PR 2a+: N-host length(var.web_hosts) missing-host scalar > 0 over 900s)"
    alert_route: "Better Stack Logs alert email (soleur-webhook-tls-probe-silent-prd)"
  - mode: "Future-dated (notBefore > now + 300s) or malformed CA cert published to WEBHOOK_TLS_CA or WEBHOOK_TLS_CERT"
    detection: "Fresh-host STAGE=webhook_tls_ca aborts non-zero -> emit_fail Sentry fatal (stage=webhook_tls_ca); runtime soleur-webhook-tls.sh fetch exits die 95 (preserves valid tmpfs fallback and emits SOLEUR_WEBHOOK_TLS_REFUSED reason=fetch_failed)"
    alert_route: "Sentry fatal alert (fresh boot) + Better Stack monitor_send_failed (runtime)"
  - mode: "Fresh cattle web host fails to activate soleur-webhook-tls.service at boot"
    detection: "soleur-webhook-tls-activate writes redacted detail to /run/soleur-stage-detail.d/webhook_tls_ready, emits soleur-boot-emit webhook_tls_ready fatal to Sentry, and exits 1 -> cloud-init aborts before container start"
    alert_route: "Sentry fatal alert + fresh-host-boot-trail.sh / Better Stack uptime absence check"

logs:
  where: "Local persistent systemd journal (/var/log/journal, units soleur-webhook-tls.service and soleur-webhook-tls-health.service, SYSLOG_IDENTIFIER=webhook-tls-health) shipped via Vector Source 4 (health/refusal) and Sources 1 & 2 (stunnel4 PRIORITY 2-4) to Better Stack Logs source 2457081"
  retention: "Better Stack Logs retention per plan (3 days hot / archive per Better Stack Logs source 2457081) + local persistent journald bounded by /etc/systemd/journald.conf.d/00-soleur.conf"

discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}) — Better Stack Logs readback queries private-network host health rows (soleur-web-platform and soleur-web-2) that have no public unauthenticated HTTP endpoint"
```

## Encryption Posture

```yaml
at_rest:
  - store: "tmpfs /run/soleur-webhook-tls/{key,cert}.pem (web-1, web-2, and fresh web hosts)"
    mechanism: "app-layer-envelope:tmpfs-volatile-ram-only"
    evidence: "apps/web-platform/infra/soleur-webhook-tls.service (RuntimeDirectory=soleur-webhook-tls, RuntimeDirectoryMode=0750) and apps/web-platform/infra/soleur-webhook-tls.sh (0640 root:stunnel4 key, 0644 cert, DOPPLER_CONFIG_DIR inside tmpfs)"
    defends_against: "offline disk seizure or raw root-volume snapshot exposing WEBHOOK_TLS_KEY (key never touches persistent disk)"
    does_not_defend: "host root or root-equivalent User=deploy on any web host (web-1, web-2, or fresh cattle web host) reading /run/soleur-webhook-tls/key.pem or /etc/default/webhook-tls-doppler; or a reader of the R2 Terraform state"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:private-host-tmpfs-verified-via-SOLEUR_WEBHOOK_TLS_HEALTH-fetch_rc-and-cert_sha256-in-Better-Stack-Logs"

in_transit:
  - connection: "web hosts <-> web hosts deploy peer fan-out (:9443 -> :9000, PR 1 staged / PR 2a-2b cut over)"
    enforced_at: "apps/web-platform/infra/webhook-tls.conf.tmpl (stunnel4 sslVersionMin = TLSv1.3, accept <private_ip>:9443, connect 127.0.0.1:9000); apps/web-platform/infra/soleur-webhook-tls.service; apps/web-platform/infra/webhook-tls.tf (multi-IP-SAN leaf-as-trust-anchor cert, WEBHOOK_TLS_CA); PR 2a: apps/web-platform/infra/ci-deploy.sh (fan_out_to_peers --proto '=https' --tlsv1.3 --cacert) and apps/web-platform/infra/cat-deploy-state.sh (_peer_fetch --proto '=https' --tlsv1.3 --cacert); PR 2b: apps/web-platform/infra/webhook.service (-ip 127.0.0.1)"
    tls: "TLS 1.3 only (stunnel4 sslVersionMin = TLSv1.3; TLS 1.2 refused; classical X25519 KEX on Ubuntu 24.04 OpenSSL 3.0 until #13777/#13778)"
    cert_verification: "on"
    does_not_defend: "during PR 1 only (before PR 2a/2b merge), live peer fan-out remains cleartext on :9000 (ledger unchanged in PR 1); after PR 2b, host root or root-equivalent User=deploy on any web host (shared multi-IP-SAN keypair means a compromised web host can impersonate another web host's :9443 endpoint on 10.0.1.0/24 and single-host compromise requires full 3-PR ADR-346 rotation); R2 Terraform state reader + 10.0.1.0/24 position; any 10.0.1.0/24 sibling opening TCP to :9443 (no mTLS client cert or source-IP allowlist; HMAC-SHA256 gates hooks); classical X25519 HNDL until Ubuntu 26.04 / OpenSSL 3.5+ (#13777 / #13778); forged SOLEUR_WEBHOOK_TLS_HEALTH rows by any local user on any web host or any BETTERSTACK_LOGS_TOKEN holder"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — `STAGE=webhook_tls_ca` future-`notBefore` refusal (`webhook-tls.test.sh` T3n & T3n-B)

**Property.** `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` refuses to install any CA certificate whose `notBefore` is more than 300 seconds in the future (while continuing to enforce all existing PEM/size/key/`notAfter`/non-CA gates under `dash -eu`).

**Assembly.** Every fresh web host trust-anchor install flows through the single `STAGE=webhook_tls_ca` block in `apps/web-platform/infra/soleur-host-bootstrap.sh` (extracted verbatim behind the bootstrap's own top-level `set` lines by `wca_stage.py` and structurally audited by `g3.py` in `apps/web-platform/infra/webhook-tls.test.sh`). Runtime `soleur-webhook-tls.sh` `fetch` and `die()` fallback share `_cert_time_ok()` audited by T3 sandbox cases.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace the `notBefore` comparison `[ "$WTLS_CA_NB_EPOCH" -le $((WTLS_NOW_EPOCH + 300)) ]` with `|| true` or move it below `install -D` | RED (`g3.py` whole-line gate pin AND T3n-B `future.pem` behavioural mutant fail) |
| 2 | Delete `STAGE=webhook_tls_ca;` or empty the stage block so zero gates execute | RED (`wca_stage.py` exact-count precondition and `g3.py` `mh2` precondition fail; never vacuous 0-checked pass) |
| 3 | Feed a certificate passing every other gate (`CA:FALSE`, single canonical PEM, `<= 16384` B, no `PRIVATE KEY`, `notAfter = +31d` passing `-checkend 86400`) with `notBefore = +1d` (`future.pem`) after the valid `good.pem` row | RED if unguarded / PASS once guarded (proves `notBefore` is evaluated independently after a compliant first fixture) |
| 4 | Delete the top-level `set -e` in `soleur-host-bootstrap.sh` | RED (T3n-B `mbse` behavioural mutant passes `good.pem` and installs `exp.pem`/`future.pem`, driving the mutant check RED) |

### Guard 2 — Multi-host `webhook_tls_install_web2`, `webhook_tls_verify_web2_from_web1`, and fresh-host activation parity (`webhook-tls.test.sh` & `web-host-provisioner-parity.test.sh`)

**Property.** Both running web hosts (`web-1` via `webhook_tls_install`, `web-2` via `webhook_tls_install_web2`) and every fresh cattle host (`cloud-init.yml` + `soleur-host-bootstrap.sh` `soleur-webhook-tls-activate`) deliver and activate `soleur-webhook-tls.service` with zero `W2_CRED_RE` (`soleur/prd`) credential exposure on `web-2` and zero `tls_*` / `doppler_secret.webhook_tls_*` exposure in `hcloud_server.web` `user_data`.

**Assembly.** All SSH-provisioned `terraform_data` resources in `apps/web-platform/infra/server.tf` flow through `web-host-provisioner-parity.test.sh` (HCL brace-balanced block extractor + destination sweep + `W2_ALLOWED`/`W2_CRED_RE`/`ONLY_JUSTIFIED`/`ALLOWLIST`) AND `webhook-tls.test.sh` `check_struct.py` (comment-stripped HCL + `cloud-init.yml` + `soleur-host-bootstrap.sh` ordering checks).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject `DOPPLER_TOKEN` or the `soleur/prd` Doppler token variable into `terraform_data.webhook_tls_install_web2`, OR inject `tls_private_key.webhook_tls` / `doppler_secret.webhook_tls_key` into `hcloud_server.web` `user_data` | RED (`W2_CRED_RE` in `web-host-provisioner-parity.test.sh` / `check_struct.py` in `webhook-tls.test.sh`) |
| 2 | Empty `webhook-tls.tf` or delete `terraform_data.webhook_tls_install_web2` so fewer than `FLOOR_RESOURCES` (33) SSH provisioners are swept | RED (vacuity floor in `check_struct.py` and `FLOOR_RESOURCES` in `web-host-provisioner-parity.test.sh`) |
| 3 | Move `/usr/local/bin/soleur-webhook-tls-activate || exit 1` in `cloud-init.yml` ABOVE `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf` or drop `|| exit 1` | RED (ordering + fail-closed assertion in `webhook-tls.test.sh` `check_struct.py`) |
| 4 | Add a second unvetted `web-2` dialer after compliant `webhook_tls_install_web2` | RED (`set(W2_DIALERS) == W2_ALLOWED` exact-set assertion in `web-host-provisioner-parity.test.sh`) |

### Guard 3 — N-host `webhook_tls_probe_silent` alert (PR 2a, `webhook-tls.test.sh` Guard 2)

**Property.** `logtail_exploration.webhook_tls_probe_silent` counts missing hosts across `length(var.web_hosts)` (`0` only when all roster hosts emit anchored `SOLEUR_WEBHOOK_TLS_HEALTH` rows under `SYSLOG_IDENTIFIER = 'webhook-tls-health'`, `>= 1` when any roster host is silent) with `operator = "higher_than"`, `value = 0`, `on_missing_data = "treat_as_zero"`, and matching Leg-1 `-target` lines.

**Assembly.** Every `logtail_exploration` and `logtail_exploration_alert` named `webhook_tls_probe_silent*` in `apps/web-platform/infra/betterstack-logs-alerts.tf` is extracted by `g2.py` in `webhook-tls.test.sh`, bound dynamically at runtime to `soleur-webhook-tls.sh`'s emitted `LOG_TAG` and health marker, and checked against `.github/workflows/apply-web-platform-infra.yml` Leg 1 `-target` lines.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Pin single-host `toInt64(1)` or re-add `host_name = 'soleur-web-platform'` filter (so a dead `soleur-web-2` reads `0`) | RED (`g2.py` scalar assertion + single-host-only row evaluation returning `1` for N=2) |
| 2 | Rename both resources so zero `webhook_tls_probe_silent*` blocks match, or empty `webhook_tls_probe_silent_sql` | RED (`g2.py` floor and non-empty SQL precondition) |
| 3 | Add a compliant duplicate `webhook_tls_probe_silent_dup` after a mutated first alert (`operator = "lower_than"`) | RED (`g2.py` quantifies over every matching block, never stops at a compliant sibling) |

### Guard 4 — Loopback-only `webhook.service` bind & public-firewall deny (PR 2b, `firewall-9000-deny.test.sh`)

**Property.** `hcloud_firewall.web` (and every additive firewall attached to `hcloud_server.web`) denies public inbound TCP `9000`, `9443`, straddling ranges, and `any`, AND `webhook.service` (both committed repo unit and `cloud-init.yml` mirror) binds exclusively `-ip 127.0.0.1`.

**Assembly.** Every `hcloud_firewall`, `hcloud_firewall_attachment`, and `hcloud_server.web` in `apps/web-platform/infra/*.tf` flows through `check_fw.py`, and both `apps/web-platform/infra/webhook.service` and `apps/web-platform/infra/cloud-init.yml`'s `/etc/systemd/system/webhook.service` `write_files` block flow through the unit-bind checker in `apps/web-platform/infra/firewall-9000-deny.test.sh` (plus §4b directive parity in `web-host-provisioner-parity.test.sh` and `SERVICE_SHA256` in `infra-config-install.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `-ip 127.0.0.1` to `-ip 0.0.0.0` (or remove `-ip`) in either `webhook.service` or `cloud-init.yml` | RED (unit-bind checker fails on non-loopback `ExecStart=`) |
| 2 | Empty `hcloud_firewall.web` rules or delete `webhook.service` `ExecStart=` so 0 rules/directives are checked | RED (vacuity floor `>= 1` rule / `>= 3` inbound TCP rules / missing `ExecStart=`) |
| 3 | Attach a second additive `hcloud_firewall` to `hcloud_server.web` opening TCP `9443` or `9000` after compliant `hcloud_firewall.web` | RED (`check_fw.py` unions every attached firewall and rejects denied ports) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14081] 1. A terminator on **every** web host (`terraform_data.webhook_tls_install` `for_each` over `var.web_hosts`), not only the CA. Today only web-1 runs it." | PR 1 Phase 3 (`server.tf` `terraform_data.webhook_tls_install_web2` twin + `webhook_tls_verify_web2_from_web1` per ADR-114 / CTO R2 & R9; `apply-web-platform-infra.yml` Leg 2 targets) | mapped |
| 2 | "[issue #14081] 2. A fresh-host bootstrap stage that installs the terminator (not only `STAGE=webhook_tls_ca`)." | PR 1 Phase 2 (`soleur-host-bootstrap.sh` `/usr/local/bin/soleur-webhook-tls-activate`, `cloud-init.yml` `/etc/default/webhook-tls-doppler` + fail-closed invocation, `server.tf` `webhook_tls_token`, CTO R3) | mapped |
| 3 | "[issue #14081] 3. `ci-deploy.sh` `fan_out_to_peers` (`deploy-peer`) and `cat-deploy-state.sh` `_peer_fetch` (`deploy-status`) → `https://<peer>:9443`, verifying against `/etc/soleur/webhook-tls-ca.pem`." | PR 2a (sequenced after PR 1 live soak per CTO R1 & R8; `#14081` remains open until PR 2b) | mapped |
| 4 | "[issue #14081] 4. Widen the `webhook_tls_probe_silent` alert from the `soleur-web-platform` host pin to an N-host missing-host scalar (ADR-218)." | PR 2a (`betterstack-logs-alerts.tf` `webhook_tls_probe_silent_sql` + `webhook-tls.test.sh` Guard 2 per CTO R5 & R8) | mapped |
| 5 | "[issue #14081] 5. Re-scope `peer_sessions` in the web-1 health line once peer fan-out also arrives on `:9443` (peers would appear as sessions)." | PR 2b (CTO R4: keep `soleur-webhook-tls.sh` and `webhook_tls_peer_absent` pinned to `soleur-web-platform` since `deploy-peer` never fans back; update comments, runbook, and ledger) | mapped |
| 6 | "[issue #14081] 6. Then narrow `webhook.service` to `-ip 127.0.0.1` (keeping the `soleur-wait-ready port 9000` readiness gate) and update the firewall deny tests." | PR 2b (`webhook.service` + `cloud-init.yml` + `infra-config-install.sh` `SERVICE_SHA256` + `firewall-9000-deny.test.sh` per CTO R6 & R8) | mapped |
| 7 | "[issue #14081] Ledger rows updated; the `:9000` residual removed from both `does_not_defend` texts." | PR 2b (`scripts/encryption-posture-ledger.json` both rows + multi-host custody disclosure per CPO-1 & CLO; untouched in PR 1) | mapped |
| 8 | "[issue #14081] No public security claim (`disclosed_as: not-publicly-claimed`) without a CPO decision." | Standing invariant across PR 1, PR 2a, PR 2b (`disclosed_as: "not-publicly-claimed"`, zero `feature-tweet`, zero legal-doc edits, CPO-2) | mapped |
| 9 | "[issue #14081 comment] Fix shape: refuse when notBefore is later than now plus a small skew (parse `openssl x509 -noout -startdate` in dash, or use `openssl x509 -checkend 0` on a notBefore-derived bound). Add one T3n-B fixture (not yet valid, passes every other gate) to apps/web-platform/infra/webhook-tls.test.sh." | PR 1 Phase 1–2 (`soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` `notBefore <= now + 300`, `soleur-webhook-tls.sh` `_cert_time_ok`, `webhook-tls.test.sh` portable `future.pem` T3n-B fixture + mutants per CTO R7) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `server.tf` `terraform_data.webhook_tls_install_web2` + `apply-web-platform-infra.yml` Leg 2 target | asks 1 ("A terminator on **every** web host") | asked |
| `server.tf` `terraform_data.webhook_tls_verify_web2_from_web1` (read-only cross-host 3-leg verify) | — | inferred — justification: CTO R9 & CPO-4 condition 3 require proving `web-1 -> web-2:9443` over the private NIC and `web-1`'s `curl` + CA before PR 2a switches deploy clients off `:9000` |
| `soleur-webhook-tls.sh` `WEBHOOK_TLS_TOKEN=` key rename (with `DOPPLER_TOKEN=` fallback) + `_cert_time_ok` `notBefore` check | asks 1 & 9 ("A terminator on **every** web host"; "refuse when notBefore is later than now plus a small skew") | asked |
| `soleur-host-bootstrap.sh` `/usr/local/bin/soleur-webhook-tls-activate` + `cloud-init.yml` token write & invocation + `server.tf` `webhook_tls_token` | ask 2 ("A fresh-host bootstrap stage that installs the terminator (not only `STAGE=webhook_tls_ca`)") | asked |
| `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` `notBefore <= now + 300` + `webhook-tls.test.sh` `future.pem` T3n-B fixture | ask 9 ("refuse when notBefore is later than now plus a small skew... Add one T3n-B fixture... to apps/web-platform/infra/webhook-tls.test.sh") | asked |
| `webhook-tls.tf` Invariant 4 header comment + ADR-346 amendment + `betterstack-log-query.md` runbook update | — | inferred — justification: CLO/CPO-1 honesty and `ADR-346`'s architecture-decision deliverable requirement mandate superseding the single-host `web-2` key-isolation comment in lockstep with delivering the token to `web-2`/fresh hosts |
| Parity/size/templatefile test updates (`web-host-provisioner-parity{-mutation,}.test.sh`, `web-hosts-generic.test.sh`, `cloud-init-user-data-size.test.ts`, 4 `templatefile("cloud-init.yml", ...)` tests) | — | inferred — justification: mechanical CI drift pins that fail closed if `server.tf` / `cloud-init.yml` change without lockstep updates |
| PR 2a (`ci-deploy.sh`, `cat-deploy-state.sh`, `web-platform-release.yml`, `betterstack-logs-alerts.tf` N-host `webhook_tls_probe_silent`) | asks 3 & 4 ("`ci-deploy.sh` `fan_out_to_peers` ... `cat-deploy-state.sh` `_peer_fetch` ... `https://<peer>:9443`"; "Widen the `webhook_tls_probe_silent` alert") | asked |
| PR 2b (`webhook.service`, `cloud-init.yml`, `infra-config-install.sh`, `firewall-9000-deny.test.sh`, `encryption-posture-ledger.json`, ADR-346, C4) | asks 5, 6, 7 & 8 ("Re-scope `peer_sessions`"; "narrow `webhook.service` to `-ip 127.0.0.1` ... update the firewall deny tests"; "Ledger rows updated"; "No public security claim") | asked |

### Split Assessment

- Subsystems touched (PR 1): 4 — `apps/web-platform`, `.github`, `plugins/soleur`, `knowledge-base`
- Planned files (PR 1): 17 | Estimated changed lines (PR 1): ~480
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — already split per CTO R1 & R8 across the natural zero-downtime rollout seams: **PR 1** (staging `web-2` terminator + cross-host verify + fresh-host activation + `notBefore` guard, `Ref #14081`), **PR 2a** (client `:9443` cutover + N-host silence alert, `Ref #14081`), and **PR 2b** (`webhook.service` `-ip 127.0.0.1` narrowing + firewall guard + ledger/ADR/C4, `Closes #14081`). PR 1 touches 4 subsystem roots only because 1 workflow target line (`.github`), 1 TS budget test (`plugins/soleur`), and 2 KB doc updates (`knowledge-base`) are lockstepped with `apps/web-platform/infra/`; splitting PR 1 further would break CI parity gates.

## Acceptance Criteria

### Functional Requirements (PR 1 — Executed on `feat-one-shot-14081-webhook-peer-tls`)

- [ ] **AC1 (`web-2` terminator & cross-host verifier):** `apps/web-platform/infra/server.tf` defines `terraform_data.webhook_tls_install_web2` (twin on `web-2`, `local.web_2_ssh_host_key`, `WEBHOOK_TLS_TOKEN=`, `depends_on` including `journald_persistent_web2`, `nonlocal_bind_sysctl_web2`, `webhook_tls_ca_web2`, `doppler_secret.webhook_tls_key`, `doppler_secret.webhook_tls_cert`) and read-only `terraform_data.webhook_tls_verify_web2_from_web1` (SSH on `web-1`, `depends_on` `[webhook_tls_install, webhook_tls_install_web2]`, 3-leg `web-1 -> web-2:9443` TLS 1.3 positive `403`, CA-withheld curl `60`, TLS 1.2 refusal), and `.github/workflows/apply-web-platform-infra.yml` Leg 2 targets both immediately after `webhook_tls_ca_web2` and before `egress_gateway_web2`.
- [ ] **AC2 (`W2_CRED_RE` purity & dual-key fetch):** `terraform_data.webhook_tls_install`, `terraform_data.webhook_tls_install_web2`, and `cloud-init.yml` write `WEBHOOK_TLS_TOKEN=` to `/etc/default/webhook-tls-doppler`; `apps/web-platform/infra/soleur-webhook-tls.sh` reads `^WEBHOOK_TLS_TOKEN=` first with `^DOPPLER_TOKEN=` fallback (via `sed`, never `source`); `W2_CRED_RE` in `web-host-provisioner-parity.test.sh` remains byte-unchanged.
- [ ] **AC3 (Fresh-host terminator activation):** `server.tf` passes `webhook_tls_token = doppler_service_token.webhook_tls_web.key` into `hcloud_server.web` `user_data` (keeping `tls_*` and `doppler_secret.webhook_tls_*` banned); `cloud-init.yml` writes `/etc/default/webhook-tls-doppler` (`0600 root:root`) and calls `/usr/local/bin/soleur-webhook-tls-activate || exit 1` strictly after both `soleur-wait-ready port 9000 webhook_bound || exit 1` and `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf`; `soleur-host-bootstrap.sh` authors `/usr/local/bin/soleur-webhook-tls-activate` before `STAGE=cloudflared_pq` and asserts it in `STAGE=assert_baked`.
- [ ] **AC4 (Future-`notBefore` refusal):** `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` and `soleur-webhook-tls.sh` (`_cert_time_ok` with explicit `|| return 1` on every step in `fetch` AND `die()` tmpfs fallback + symlink check) refuse any certificate whose `notBefore > now + 300s` (with non-piped POSIX parameter expansion, `[A-Za-z0-9]` / prefix-stripped / digit guards, and `LC_ALL=C date -u -d` preventing empty and whitespace-only `date` bypasses); `webhook-tls.test.sh` T3n-B synthesizes a portable `future.pem` via `openssl ca -selfsign -batch -notext -rand_serial` passing all other gates and proves refusal + sibling mutant detection.
- [ ] **AC5 (PR 1 scope boundary & no premature closure):** PR 1 leaves `ci-deploy.sh`, `cat-deploy-state.sh`, `webhook.service`, `betterstack-logs-alerts.tf`, `scripts/encryption-posture-ledger.json`, and `model.c4` untouched; PR 1 body uses `Ref #14081` (never `Closes #14081`, verified via `gh pr view --json closingIssuesReferences` returning `[]`).
- [ ] **AC6 (Post-merge PR 1 soak gate before PR 2a):** PR 1 Leg 2 logs `WEBHOOK_TLS_INSTALL_OK`, `WEBHOOK_TLS_INSTALL_WEB2_OK`, and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK ... legA=403 legB_rc=60 ...`; Better Stack Logs shows `>= 2` consecutive healthy `SOLEUR_WEBHOOK_TLS_HEALTH` rows from `host_name = 'soleur-web-2'` (`tls13_ok=1 tls12_refused=1 fetch_rc=0 served_sha256=cert_sha256 self_sessions>=1`).

### Functional Requirements (PR 2a & PR 2b — Tracked under `#14081` after PR 1 soak)

- [ ] **AC7 (PR 2a — Peer fan-out TLS 1.3 & N-host alert):** `ci-deploy.sh` (`fan_out_to_peers`) and `cat-deploy-state.sh` (`_peer_fetch`) dial `https://<peer>:9443` with `--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file"`, `ca_missing` fast-fails in `web-platform-release.yml`, `tls_error` retries in transport class, and `webhook_tls_probe_silent` widens to `length(var.web_hosts)`.
- [ ] **AC8 (PR 2b — Loopback narrowing, firewall guard & honest records):** `webhook.service`, `cloud-init.yml`, and `infra-config-install.sh` (`SERVICE_SHA256`) lockstep to `-ip 127.0.0.1`; `firewall-9000-deny.test.sh` pins `-ip 127.0.0.1` alongside `DENIED_PORTS = (9000, 9443)`; `scripts/encryption-posture-ledger.json` removes `:9000` residual from both rows, discloses multi-host key custody honestly, retains `pqc_kex: "classical-exception"` (`#13778`) and `disclosed_as: "not-publicly-claimed"`; ADR-346, C4 `model.c4`/`model.likec4.json`, and runbook updated.

### Non-Functional Requirements

- [ ] **NFR — Security & NFR register alignment:** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` (`hetzner` compute and `tunnel -> hetzner` transport confidentiality/integrity improved; zero new external processors; zero container UID 1001 key access; `disclosed_as: "not-publicly-claimed"`).
- [ ] **NFR — `user_data` & workflow byte budgets:** `cloud-init-user-data-size.test.ts` stays green (well below `32,768 B` Hetzner cap) and `workflow-file-size.test.ts` stays green (`apply-web-platform-infra.yml` strictly `< 485,000 B` ADR-231 re-arm point).
- [ ] **NFR — Zero shell strict-mode / credential-trace violations:** `shellcheck`, `dash -n apps/web-platform/infra/soleur-host-bootstrap.sh`, and `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` pass with 0 findings.

### Quality Gates

- [ ] `terraform -chdir=apps/web-platform/infra validate` passes (and `.github/scripts/validate-infra-templates.sh` passes).
- [ ] All affected suites pass: `webhook-tls.test.sh`, `web-host-provisioner-parity.test.sh`, `web-host-provisioner-parity-mutation.test.sh`, `web-hosts-generic.test.sh`, `soleur-host-bootstrap-observability.test.sh`, `firewall-9000-deny.test.sh`, `cloud-init-inngest-bootstrap.test.sh`, `cloud-init-web-zot-seed.test.sh`, `kernel-currency.test.sh`, `web-ghcr-deny.test.sh`, `bun test --timeout 60000 plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/workflow-file-size.test.ts`, and `python3 scripts/lint-encryption-posture.py --repo-sweep`.
- [ ] `soleur:engineering:review:user-impact-reviewer` runs during PR review (CPO-6).

## Domain Review

**Domains relevant:** engineering, product (CPO sign-off only — UI tier NONE), legal (CLO + GDPR gate), operations (IaC)

### Engineering (CTO Rulings R1–R9)

**Status:** reviewed
**Assessment:** Binding technical rulings R1–R9 issued 2026-12-17 and persisted in `knowledge-base/project/specs/feat-one-shot-14081-webhook-peer-tls/decision-challenges.md`: 3-PR expand/contract (`PR 1 -> PR 2a -> PR 2b`), `_web2` twin + read-only `web-1 -> web-2:9443` verifier + `WEBHOOK_TLS_TOKEN=` preserving `W2_CRED_RE`, baked `/usr/local/bin/soleur-webhook-tls-activate`, unchanged `peer_sessions` / `webhook_tls_peer_absent`, N-host `egress_gw_probe_silent_sql` shape, explicit `ca_missing`/`tls_error` curl taxonomy + `-ip 127.0.0.1` firewall guard, and portable `openssl ca -selfsign -batch` `future.pem` + `notBefore <= now + 300` gate.

### Product (CPO Plan-Time Sign-Off)

**Status:** reviewed (`APPROVED WITH CONDITIONS`, `CPO-1`–`CPO-6`)
**Assessment:** Confirmed `single-user incident` threshold, Phase 4 soft-freeze compliance (mandated residual closure from `#13782`), zero UI surface (`wg-ui-feature-requires-pen-wireframe` does not fire; zero `.tsx`/page/layout files), and zero public claims (`disclosed_as: "not-publicly-claimed"`, zero `feature-tweet`, zero legal-doc edits). All 6 conditions (`CPO-1`–`CPO-6`) folded into the plan.

### Legal (CLO + GDPR Gate, Phase 2.7)

**Status:** reviewed (`PASS`, advisory)
**Assessment:** Zero Art. 9 / Art. 28 / Art. 30 / public-overclaim blockers. Mandated keeping `scripts/encryption-posture-ledger.json` untouched in PR 1, disclosing multi-host key custody / cross-host impersonation / no per-host revocation / N-host telemetry spoofing in PR 2b `does_not_defend`, superseding single-host `web-2` key-isolation wording in `webhook-tls.tf` and ADR-346, and keeping PR diffs clear of PA-8 log-driver/restart tokens.

### Operations / Infrastructure (`soleur:engineering:infra:terraform-architect`, Phase 2.8)

**Status:** reviewed (`PASS WITH PLAN FIXES REQUIRED` — all 8 traps resolved in plan)
**Assessment:** Confirmed R2 backend, `BRIDGE_REACHED` already covered, `stunnel4` already in `cloud-init.yml`, zero new vendor tiers. Surfaced and resolved: `webhook_tls_ca_web2` in `webhook_tls_install_web2` `depends_on` (preventing parallel `/etc/soleur/webhook-tls-ca.pem` race), explicit `|| exit 1` under `set +e`, `M4a` literal update, 4 hardcoded `templatefile("cloud-init.yml", ...)` shell harnesses, `tftest` CI-1 `prevent_destroy` note, and `WEB_GZIP_BUDGET` high-entropy token model.

## Test Scenarios

### Acceptance Tests (RED phase targets — PR 1)

- **TS1 (`unit` — `webhook-tls.test.sh` T3n-B `future.pem`):** Given a synthesized canonical P-256 `CA:FALSE` leaf certificate (`notBefore = now + 1d`, `notAfter = now + 31d`, passing `-checkend 86400`, `< 16384` B, no `PRIVATE KEY`), when `STAGE=webhook_tls_ca` runs under `dash -eu`, then the stage exits non-zero and writes no `/etc/soleur/webhook-tls-ca.pem`; mutating the `notBefore` check (`|| true` or moving below `install -D`) drives the guard RED.
- **TS2 (`unit` — `webhook-tls.test.sh` T3 fetch dual-key & `notBefore`):** Given `/etc/default/webhook-tls-doppler` with `WEBHOOK_TLS_TOKEN=dp.st.test...` (and a second fixture with legacy `DOPPLER_TOKEN=`), when `soleur-webhook-tls fetch` runs in the hermetic sandbox, then both succeed with `fetch.rc=0` and tmpfs perms `0640`/`0644`; given a future-`notBefore` `WEBHOOK_TLS_CERT` from Doppler (or on tmpfs fallback), `fetch` exits non-zero with `fetch.rc=95` and refuses to install or fall back to it.
- **TS3 (`unit` — `webhook-tls.test.sh` `soleur-webhook-tls-activate` sandbox):** Given the extracted `/usr/local/bin/soleur-webhook-tls-activate` script (`set -u` only) in a shimmed sandbox, (a) when `stunnel4` binds `${BIND_IP}:9443`, `fetch.rc=0`, and `openssl s_client` succeeds, it exits 0 and emits `webhook_tls_ready info`; (b) when `ip` succeeds and omits `BIND_IP` while `stunnel4` binds non-locally with `fetch.rc=0`, it emits `webhook_tls_nic_deferred warning` and exits 0; (c) when `ip` fails or is absent, it does NOT silently skip TLS 1.3 verification (fails closed); (d) when `fetch.rc != 0` or bind fails after 3 attempts, it writes redacted diagnostics to `/run/soleur-stage-detail.d/webhook_tls_ready` (summary last), emits `webhook_tls_ready fatal`, and exits 1.
- **TS4 (`unit` — `webhook-tls.test.sh` + `web-host-provisioner-parity.test.sh` structural & mutation):** Given `server.tf`, `cloud-init.yml`, `soleur-host-bootstrap.sh`, and `webhook-tls.tf`, all structural checks pass (`FLOOR_RESOURCES=33`, `W2_ALLOWED=9`, `W2_CRED_RE` untouched, `/etc/default/webhook-tls-doppler` removed from `ALLOWLIST`, `soleur-webhook-tls-activate || exit 1` ordered after `webhook_bound` and `99-soleur-nonlocal-bind.conf`), and every batch mutant (`tls_*` in `user_data`, `DOPPLER_TOKEN` in `webhook_tls_install_web2`, reordered activation, missing `rm -f -- "$0"`) drives its guard RED.
- **TS5 (`integration` — `cloud-init` render & budget suites):** Given the 4 `terraform console` `templatefile("cloud-init.yml", ...)` suites + `cloud-init-user-data-size.test.ts` + `terraform-target-parity.test.ts` + `workflow-file-size.test.ts`, when run against the PR 1 tree, all pass with `WEB_GZIP_BUDGET` under cap and `apply-web-platform-infra.yml` under `485,000 B`.

### Regression & Edge-Case Tests

- **TS6 (`unit` — `date -d ""` & whitespace bypass guard):** Given empty or whitespace-only (`"   "`) `openssl x509 -startdate` output, `STAGE=webhook_tls_ca` and `soleur-webhook-tls.sh` `_cert_time_ok` fail closed BEFORE invoking `LC_ALL=C date -u -d`, preventing GNU `date`'s midnight-today bypass.
- **TS7 (`unit` — `soleur-host-bootstrap-observability.test.sh` PQ-2/PQ-4 isolation):** Given `soleur-webhook-tls-activate` authored before `STAGE=cloudflared_pq` and asserted in `STAGE=assert_baked` before `FAILED_FILE=cloudflared-10-post-quantum.conf`, all `PQ-1`..`PQ-4j` sandbox checks stay green.
- **TS8 (`unit` — PR 2a/2b forward targets):** In PR 2a, `cat-deploy-state.test.sh` and `ci-deploy-test-01/04/06` assert `--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert`, `ca_missing` (missing/symlink CA), `tls_error` (curl rc `60`/`35`), and `webhook-tls.test.sh` Guard 2 grades N=2 (`{web-1, web-2}` -> `0`, single host -> `1`, dark -> `2`). In PR 2b, `firewall-9000-deny.test.sh` passes on `-ip 127.0.0.1` and reds on `-ip 0.0.0.0` or omitted `-ip` in either `webhook.service` or `cloud-init.yml`.

### Integration Verification (Post-Merge No-SSH Soak — for `soleur:qa` / postmerge)

- **CI Leg 2 verify:** `gh run view <apply-run-id> --json conclusion,jobs` -> `conclusion: "success"`, and run log contains `WEBHOOK_TLS_INSTALL_OK`, `WEBHOOK_TLS_INSTALL_WEB2_OK`, and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK` (`legA=403 legB_rc=60`).
- **Better Stack no-SSH verify:** `bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 10` -> `>= 2` consecutive rows from `soleur-web-2` and `soleur-web-platform` with `tls13_ok=1 tls12_refused=1 fetch_rc=0`.

## Risks & Mitigations

1. **Parallel SSH race on `web-2` (`webhook_tls_ca_web2` vs `webhook_tls_install_web2`):** Mitigated by adding `terraform_data.webhook_tls_ca_web2` to `webhook_tls_install_web2.depends_on` (Terraform Architect Trap #1).
2. **GNU `date -u -d ""` / `"   "` fail-open on empty/whitespace `notBefore` & missing `set -e` in `soleur-webhook-tls.sh`:** Mitigated by capturing `openssl x509 -noout -startdate` directly (no pipe), stripping via `${raw#notBefore=}`, asserting `[A-Za-z0-9]` + prefix-stripped + `^[0-9]+$` digits with `LC_ALL=C date -u -d`, and ending every check in `soleur-webhook-tls.sh` `_cert_time_ok()` with explicit `|| return 1` (SpecFlow Gap 11, Security S1).
3. **Late-attaching private NIC or `ip` probe fault during fresh cattle boot:** Mitigated by placing `soleur-webhook-tls-activate || exit 1` after `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf`, resolving `ip` via `command -v ip` (`/usr/sbin/ip` fallback) with separate exit-code capture so `ip` errors fail closed (cf. `#6415`), and gating only the live `openssl s_client` connect check on a verified `ip` output while always failing closed on `is-active` + exact `${BIND_IP}:9443` bind + `fetch.rc == 0` (SpecFlow Gap 2, Security S2).
4. **Transient Doppler outage at cold boot (`fetch` single-shot):** Mitigated by a bounded 3-attempt retry loop (5s backoff) inside `soleur-webhook-tls-activate` around `systemctl restart soleur-webhook-tls.service` (SpecFlow Gap 5).
5. **PQ-2 slice, `wca_stage.py`/`mbse` `set -u`-only constraint, and `M3b` anchor collision:** Mitigated by placing `/usr/local/bin/soleur-webhook-tls-activate` BEFORE `STAGE=cloudflared_pq` with **`set -u` ONLY** (never `set -e`/`set -eu`/`set +e`), asserting it in `STAGE=assert_baked` BEFORE `FAILED_FILE=cloudflared-10-post-quantum.conf`, and placing `webhook_tls_install_web2` + `webhook_tls_verify_web2_from_web1` AFTER `webhook_tls_ca_web2` in `server.tf` (F1, Verify-the-Negative audit).
6. **Precedent-Diff (Pattern-bound Behaviors — Deepen §4.4):**

| Pattern | Repo precedent | This plan's implementation | Delta / justification |
|---|---|---|---|
| Secret env-file creation (`0600`, zero world-readable window) | `cloud-init.yml:479-480` (`install -m 600 -o root -g root /dev/null /etc/default/luks-monitor` + `printf >`) and `server.tf:3581-3584` (`rm -f -- "$0"`, `umask 0177`, `install -m 0600`) | Identical `install -m 600 -o root -g root /dev/null /etc/default/webhook-tls-doppler` + `printf 'WEBHOOK_TLS_TOKEN=%s\n'` in both `cloud-init.yml` and `webhook_tls_install{_web2,}` | None (exact precedent match; key renamed to `WEBHOOK_TLS_TOKEN=` to preserve `W2_CRED_RE`). |
| POSIX `set -e` date/epoch validation | `soleur-webhook-tls.sh:154-159` (`openssl x509 -noout -enddate`, `date -d ... +%s`, `^[0-9]+$` guard) | Non-piped `openssl x509 -noout -startdate` + `${raw#notBefore=}` + `grep -q '[A-Za-z0-9]'` + `[ "$nb" != "$raw" ]` + `LC_ALL=C date -u -d` + `grep -qxE '[0-9]+'` | Stricter than precedent: eliminates pipe exit-code masking under `dash -e` (no `pipefail`) and prevents both empty and whitespace-only GNU `date` midnight-today bypasses. |
| Read-only cross-host Leg 2 SSH verifier | `server.tf:3616-3661` (`webhook_tls_ca_web2` 3-leg `curl` + `openssl s_client -tls1_2`) + `server.tf:769-786` (`web_1_host_key_probe`, zero host writes) | `webhook_tls_verify_web2_from_web1` runs identical 3-leg `curl` (`%%{http_code}`) + `openssl s_client -tls1_2` from `web-1` to `web-2:9443` with zero host file writes (placed after `webhook_tls_ca_web2` for `M3b`) | Reverses direction (`web-1 -> web-2`) and omits `file` provisioner so `FLOOR_DESTS` stays `96`. |

## References & Research

- Target issue: `#14081` (plus comment `IC_kwDORCklRc8AAAAByt0wXw`)
- Parent Epic: `#13780` (Wave 1); Prior cutover: `#13782` (PR `#14027`, PR `#14086`, PR `#14073`)
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md`, `ADR-114`, `ADR-140`, `ADR-218`, `ADR-231`, `ADR-343`
- Decisions & rulings: `knowledge-base/project/specs/feat-one-shot-14081-webhook-peer-tls/decision-challenges.md`
- Archived `#13782` PR 2 plan: `knowledge-base/project/plans/archive/20261214-160723-2026-12-13-feat-13782-webhook-tls-tunnel-cutover-plan.md`
- Runbook: `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`
