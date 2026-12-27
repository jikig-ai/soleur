# Implementation Tasks — `#14081` PR 1 (`feat-one-shot-14081-webhook-peer-tls`)

- **Plan:** `knowledge-base/project/plans/2026-12-17-feat-14081-webhook-peer-tls-plan.md`
- **Decisions & Rulings:** `knowledge-base/project/specs/feat-one-shot-14081-webhook-peer-tls/decision-challenges.md` (CTO Rulings R1–R9, CPO-1–CPO-6, CLO)
- **PR Target (THIS branch):** **PR 1 (`Ref #14081`, NEVER `Closes #14081`)** — stages `web-2` terminator, cross-host `web-1 -> web-2:9443` 3-leg verifier, fresh-host activation, and `STAGE=webhook_tls_ca` + `soleur-webhook-tls.sh` future-`notBefore` refusal.
- **Strictly Untouched in PR 1 (deferred to PR 2a & PR 2b after live `soleur-web-2` soak):** `ci-deploy.sh`, `cat-deploy-state.sh`, `web-platform-release.yml`, `betterstack-logs-alerts.tf`, `webhook.service`, `infra-config-install.sh`, `firewall-9000-deny.test.sh`, `verify-tunnel-ingress-origin.sh`, `scripts/encryption-posture-ledger.json`, `knowledge-base/engineering/architecture/diagrams/model.c4`, `model.likec4.json`, `ci-deploy-test-*`, `cat-deploy-state.test.sh`, `web-platform-release-peer-gate.test.sh`, `deploy-status-debugging.md`.
- **Standing Epic `#13780` Constraints:** Zero public PQC/TLS claims (`disclosed_as: "not-publicly-claimed"`, zero `feature-tweet`, zero legal-doc edits); no new `AGENTS.md` rule; no new model-visible skill.

---

## Phase 1 — RED Tests & Guard Extensions (`cq-write-failing-tests-before`)

- [x] **1.1** Extend `apps/web-platform/infra/webhook-tls.test.sh` T3n-B (`future.pem` fixture + guards):
  - Synthesize portable `$WCA/fx/future.pem` (`notBefore = now + 1d`, `notAfter = now + 31d`, `CA:FALSE`, passing `-checkend 86400`, `< 16384` B, no `PRIVATE KEY`) via `openssl ca -selfsign -batch -notext -rand_serial` using a temp CA config (`[ca]`/`[CA_default]`, `database`, `new_certs_dir`, `default_md`, `policy`, `x509_extensions` with `basicConstraints=critical,CA:FALSE`) + CSR + `-keyfile`.
  - Add `future.pem` to T3n-B FATAL precheck and `for _fx in ...` refusal loop.
  - Add the new `notBefore` lines (including both `printf` gate lines) to `g3gates.py` `GATES`, extend `for _gi` (`:906`) to cover all new entries, and add `printf ` to `g3.py:860`.
  - Add a dedicated sibling `future.pem` behavioural mutant block (do NOT append blindly to `_WCAM`'s `exp`-only loop at `:1073-1089`).
- [x] **1.2** Extend `apps/web-platform/infra/webhook-tls.test.sh` T3 (`soleur-webhook-tls.sh` fetch) & activator sandbox:
  - Test `WEBHOOK_TLS_TOKEN=` primary key read AND legacy `DOPPLER_TOKEN=` fallback in `/etc/default/webhook-tls-doppler`.
  - Test future-`notBefore` refusal (`die 95`) on BOTH fresh Doppler fetch AND `die()` tmpfs fallback (plus symlink refusal on `$RUN_DIR/{key,cert}.pem`).
  - Add hermetic sandbox cases for extracted `/usr/local/bin/soleur-webhook-tls-activate`: (a) happy path (`is-active` + `${BIND_IP}:9443` + `fetch.rc=0` + `openssl s_client` -> `webhook_tls_ready info`, exit 0); (b) `ip` succeeds omitting `BIND_IP` -> `webhook_tls_nic_deferred warning`, exit 0; (c) `ip` fails/absent -> does NOT silently skip TLS 1.3 verification (fails closed); (d) `fetch.rc != 0` or bind failure after 3 attempts -> writes redacted detail to `/run/soleur-stage-detail.d/webhook_tls_ready` (summary last), emits `webhook_tls_ready fatal`, exit 1.
- [x] **1.3** Update `apps/web-platform/infra/webhook-tls.test.sh` `check_struct.py` & batch mutations:
  - Allow ONLY `webhook_tls_token = doppler_service_token.webhook_tls_web.key` in `hcloud_server.web` `user_data` while keeping `tls_*` and `doppler_secret.webhook_tls_*` banned (with batch mutations).
  - Add structural + security checks for `terraform_data.webhook_tls_install_web2` (mirroring `:390-400`: `rm -f -- "$0"`, `umask 0177`, `install -m 0600 -o root -g root /dev/null /etc/default/webhook-tls-doppler`, `WEBHOOK_TLS_TOKEN=`, `NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1`, `depends_on` including `webhook_tls_ca_web2`) and `terraform_data.webhook_tls_verify_web2_from_web1` (3-leg curl + `openssl s_client -tls1_2`, zero creds, zero host writes).
  - Invert the old `cloud-init.yml` "must not enable" ban into a positive fail-closed ordering assertion: `/etc/default/webhook-tls-doppler` written `0600 root:root` and `/usr/local/bin/soleur-webhook-tls-activate || exit 1` invoked strictly AFTER both `soleur-wait-ready port 9000 webhook_bound || exit 1` and `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf`.
  - Avoid introducing literal `"web-1"` strings into new `webhook-tls.test.sh` assertions/fixtures (`web-hosts-generic.test.sh:330` counts `"web-1"` repo-wide).
- [x] **1.4** Run `bash apps/web-platform/infra/webhook-tls.test.sh` and confirm expected RED failures before editing production scripts/HCL.

---

## Phase 2 — Scripts & Fresh-Host Bootstrap

- [x] **2.1** Update `apps/web-platform/infra/soleur-webhook-tls.sh`:
  - Update top-of-file comment for multi-host web tier (not `web-1`-only).
  - In `fetch`: parse `^WEBHOOK_TLS_TOKEN=` first with `^DOPPLER_TOKEN=` fallback via `sed` (never `source`), exporting `DOPPLER_TOKEN="$_tok"` only to the `doppler` subprocess.
  - Add `_cert_time_ok()` with explicit `|| return 1` on **every** step (`soleur-webhook-tls.sh` runs under `set -uo pipefail` WITHOUT `set -e`): check `-checkend 86400`, non-piped `openssl x509 -noout -startdate`, `${raw#notBefore=}`, `[[ "$nb" =~ [A-Za-z0-9] ]] || return 1`, `[[ "$nb" != "$raw" ]] || return 1`, `LC_ALL=C date -u -d "$nb" +%s || return 1`, `[[ "$nb_epoch" =~ ^[0-9]+$ ]] || return 1`, `(( nb_epoch <= now_epoch + 300 )) || return 1`.
  - Call `_cert_time_ok` at BOTH fresh-cert validation (`|| die 95`) AND `die()` tmpfs fallback (also verify `[ ! -L "$RUN_DIR/key.pem" ] && [ ! -L "$RUN_DIR/cert.pem" ]` before `chown`/`chmod`).
- [x] **2.2** Update `apps/web-platform/infra/soleur-host-bootstrap.sh`:
  - At `:144` (rendering `/etc/soleur/webhook-tls.conf`), reject empty, non-IPv4, or loopback (`127.*`/`0.0.0.0`) `SOLEUR_PRIVATE_IP` while preserving the literal `> /etc/soleur/webhook-tls.conf` redirect (`web-host-provisioner-parity.test.sh:746`).
  - Author `/usr/local/bin/soleur-webhook-tls-activate` (`0755 root:root`, POSIX `/bin/sh`) **BEFORE `STAGE=cloudflared_pq`** (outside PQ-2's `awk` slice):
    - **CRITICAL (`wca_stage.py:1032` + `mbse`):** Use **`set -u` ONLY** — NEVER `set -e`, `set -eu`, `set +e`, or `set -o errexit` on any standalone line; use explicit `if ...; then ...` checks and zero `set -x` / `$*_TOKEN` / `*_TOKEN=` bindings (`lint-shell-trace-credential-refusal.py:84-86`).
    - Validate `/usr/bin/stunnel4` executable; `/etc/default/webhook-tls-doppler`, `/etc/soleur/webhook-tls.conf`, and `/etc/soleur/webhook-tls-ca.pem` regular non-symlink readable; `BIND_IP` strict non-loopback IPv4.
    - Enable `soleur-webhook-tls.service` and `soleur-webhook-tls-health.timer`; run bounded 3-attempt start/restart loop (5s backoff, polling up to 20 x 0.5s per attempt for `systemctl is-active --quiet`, exact `${BIND_IP}:9443` in `ss -ltnH 'sport = :9443'`, and `/run/soleur-webhook-tls/fetch.rc == 0`).
    - Resolve `ip` via `command -v ip` (`/usr/sbin/ip` fallback) and capture exit code separately (`if IP_OUT=$("$IP_BIN" -4 -o addr show 2>/dev/null); then ...`) so `ip` errors fail closed (cf. `#6415`); if `BIND_IP` is present on NIC, require live `timeout -k 3 10 openssl s_client -connect "${BIND_IP}:9443" -tls1_3 -CAfile /etc/soleur/webhook-tls-ca.pem -verify_return_error -verify_ip "${BIND_IP}" </dev/null >/dev/null`; else emit `soleur-boot-emit webhook_tls_nic_deferred warning`.
    - On any hard failure, verify `[ ! -L "$DDIR" ] && [ ! -L "$DDIR/webhook_tls_ready" ]`, write `( umask 077; ... )` redacted diagnostics (never reading `/etc/default/webhook-tls-doppler`, scrubbing Doppler tokens and `PRIVATE KEY`, putting `reason=... unit=... fetch_rc=... bind=...` LAST for `tail -c 180`), call `soleur-boot-emit webhook_tls_ready fatal`, and `exit 1`.
    - On success, `systemctl restart soleur-webhook-tls-health.timer`, run `soleur-webhook-tls || true`, call `soleur-boot-emit webhook_tls_ready info`, and `exit 0`.
  - In `STAGE=assert_baked` (strictly BEFORE `FAILED_FILE=cloudflared-10-post-quantum.conf`): add `FAILED_FILE=soleur-webhook-tls-activate; test -x /usr/local/bin/soleur-webhook-tls-activate`.
  - In `STAGE=webhook_tls_ca` right after `-checkend 86400 >/dev/null`: add the 8-line POSIX `sh` `notBefore <= now + 300` gate (`WTLS_CA_NB_RAW`, `${WTLS_CA_NB_RAW#notBefore=}`, `grep -q '[A-Za-z0-9]'`, `[ "$WTLS_CA_NB" != "$WTLS_CA_NB_RAW" ]`, `LC_ALL=C date -u -d`, `WTLS_NOW_EPOCH`, `grep -qxE '[0-9]+'`, `-le $((WTLS_NOW_EPOCH + 300))`; zero `||`/`&&`/second `case`/`/` tokens) and update stage header comment.
- [x] **2.3** Update `apps/web-platform/infra/cloud-init.yml` (zero added prose comments for `WEB_GZIP_BUDGET`):
  - Right after `/etc/default/luks-monitor`: `install -m 600 -o root -g root /dev/null /etc/default/webhook-tls-doppler` + `printf 'WEBHOOK_TLS_TOKEN=%s\n' '${webhook_tls_token}' > /etc/default/webhook-tls-doppler`.
  - Strictly after BOTH `soleur-wait-ready port 9000 webhook_bound || exit 1` AND `sysctl -p /etc/sysctl.d/99-soleur-nonlocal-bind.conf`: `/usr/local/bin/soleur-webhook-tls-activate || exit 1`.
- [x] **2.4** Verify Phase 2: `shellcheck apps/web-platform/infra/soleur-webhook-tls.sh`, `dash -n apps/web-platform/infra/soleur-host-bootstrap.sh`, `bash apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh`.

---

## Phase 3 — Terraform IaC, Workflow Targets & Parity Suites

- [x] **3.1** Update `apps/web-platform/infra/server.tf`:
  - In `hcloud_server.web` `user_data` `templatefile(...)`: add `webhook_tls_token = doppler_service_token.webhook_tls_web.key` with rationale comment (noting `workspaces_luks_fresh_boot_token` precedent and CI-1 `tftest` `prevent_destroy` rule).
  - In `terraform_data.webhook_tls_install` (`web-1`): rename `DOPPLER_TOKEN=%s` -> `WEBHOOK_TLS_TOKEN=%s` in secret `remote-exec`.
  - **Placed AFTER `terraform_data.webhook_tls_ca_web2` (`server.tf:3616-3661`) so `M3b` still mutates `webhook_tls_ca_web2`:**
    - Add `terraform_data.webhook_tls_install_web2` (`web-2`, `local.web_2_ssh_host_key`, `script_path = "/root/tf-webhook-tls-install-web2-%RAND%.sh"`, `reinstall_generation = "1"`, `depends_on = [terraform_data.journald_persistent_web2, terraform_data.nonlocal_bind_sysctl_web2, terraform_data.webhook_tls_ca_web2, doppler_secret.webhook_tls_key, doppler_secret.webhook_tls_cert]`, split secret/non-secret `remote-exec`, `rm -f -- "$0"`, `umask 0177`, `WEBHOOK_TLS_TOKEN=`, zero `W2_CRED_RE` tokens, zero absolute paths in `echo` messages, `NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1`, bounded readiness poll + local TLS 1.3 handshake + `soleur-webhook-tls` emit + `WEBHOOK_TLS_INSTALL_WEB2_OK`).
    - Add read-only `terraform_data.webhook_tls_verify_web2_from_web1` (`web-1`, `local.web_1_ssh_host_key`, `script_path = "/root/tf-webhook-tls-verify-web2-%RAND%.sh"`, `depends_on = [terraform_data.webhook_tls_install, terraform_data.webhook_tls_install_web2]`, zero credentials, zero host writes, `triggers_replace` containing `server_id = hcloud_server.web["web-1"].id`, `web2_install_id = terraform_data.webhook_tls_install_web2.id`, `web2_ip = var.web_hosts["web-2"].private_ip`, `ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)` — NO `hcloud_server.web["web-2"].id` so `_DIAL_HOST_RE` classifies it as `web-1`), running 3-leg `curl` (`%%{http_code}`) + `openssl s_client -tls1_2` against `https://${WEB2_IP}:9443/hooks/deploy-status` and printing `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK` (or `WEBHOOK_TLS_WEB1_VERIFY_WEB2_{LEGA_FAIL,LEGB_FAIL,LEGC_FAIL,TLS12_OPEN}`).
- [x] **3.2** Update `apps/web-platform/infra/webhook-tls.tf` header comments ONLY (zero resource edits): update Invariant 4 for `doppler_service_token.webhook_tls_web.key` only (`tls_*` and `doppler_secret.webhook_tls_*` stay banned) and supersede the single-host `web-2` key-isolation sentence with honest multi-host web-tier terminator key custody (container UID 1001 and bastion stay isolated).
- [x] **3.3** Update `.github/workflows/apply-web-platform-infra.yml` Leg 2 (`ssh-stage.tfplan`): insert `-target=terraform_data.webhook_tls_install_web2 \` and `-target=terraform_data.webhook_tls_verify_web2_from_web1 \` immediately after `-target=terraform_data.webhook_tls_ca_web2 \` (strictly before `egress_gateway_web2`).
- [x] **3.4** Update parity, ceiling, budget, and `templatefile` test suites:
  - `apps/web-platform/infra/web-host-provisioner-parity.test.sh`: `FLOOR_RESOURCES = 33`, add `"webhook_tls_install_web2"` to `W2_ALLOWED`, keep `W2_CRED_RE` byte-identical, update `:361` ok-message to `"carry no soleur/prd credential material"`, remove `"webhook_tls_install@web-2"` from `ONLY_JUSTIFIED`, add `"webhook_tls_verify_web2_from_web1@web-2"` to `ONLY_JUSTIFIED`, remove `"/etc/default/webhook-tls-doppler"` from `ALLOWLIST`, verify `FLOOR_DESTS` stays `96`.
  - `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh`: update `M1` (`:469`) `"1: swept only 30 SSH-connected"` -> `"1: swept only 32 SSH-connected"`, and update `M4a` (`:507`) sorted `web-2 dialers=[...]` literal to include `'webhook_tls_install_web2'`.
  - `apps/web-platform/infra/web-hosts-generic.test.sh`: bump `KEY_CEIL` to exact measured count (expected `433 -> 435`; keep `IP_CEIL = 292`).
  - `apps/web-platform/infra/webhook-tls.test.sh`: bump `FLOOR` to exact measured passing assertion count.
  - `plugins/soleur/test/cloud-init-user-data-size.test.ts`: add deterministic high-entropy 60-char `WEBHOOK_TLS_TOKEN_FIXTURE` (mirroring `GITHUB_APP_TOKEN_FIXTURE`), measure gzipped size, re-baseline `WEB_GZIP_BUDGET` modestly (~`25_700 -> 26_000`, keeping ~180–200 B headroom and >6.5 KB under `HETZNER_CAP = 32_768`).
  - Add `webhook_tls_token="wt"` to the 4 hardcoded `templatefile("cloud-init.yml", ...)` shell tests:
    - `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`
    - `apps/web-platform/infra/cloud-init-web-zot-seed.test.sh`
    - `apps/web-platform/infra/kernel-currency.test.sh`
    - `apps/web-platform/infra/web-ghcr-deny.test.sh`

---

## Phase 4 — Docs, ADR-346 Staging Amendment & Full Verification

- [x] **4.1** Amend `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md` with `## Peer Fan-out Staging (#14081 PR 1, adopting)` (recording CTO R1–R9, superseding single-host `web-2` key-isolation wording with honest multi-host terminator key custody, and recording PR 2a/2b entry gates).
- [x] **4.2** Update `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` with `soleur-web-2` `SOLEUR_WEBHOOK_TLS_HEALTH` readback, runtime-anchored (`[0-9]`) CI log greps for `WEBHOOK_TLS_INSTALL_WEB2_OK` / `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK`, and `reinstall_generation` on `webhook_tls_install_web2`.
- [x] **4.3** Run the full affected verification matrix (never bare `test-all.sh`):
  - `terraform -chdir=apps/web-platform/infra validate`
  - `bash .github/scripts/validate-infra-templates.sh`
  - `shellcheck apps/web-platform/infra/soleur-webhook-tls.sh`
  - `dash -n apps/web-platform/infra/soleur-host-bootstrap.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `bash apps/web-platform/infra/webhook-tls.test.sh`
  - `bash apps/web-platform/infra/web-host-provisioner-parity.test.sh`
  - `bash apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - `bash apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh`
  - `bash apps/web-platform/infra/firewall-9000-deny.test.sh`
  - `bash apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`
  - `bash apps/web-platform/infra/cloud-init-web-zot-seed.test.sh`
  - `bash apps/web-platform/infra/kernel-currency.test.sh`
  - `bash apps/web-platform/infra/web-ghcr-deny.test.sh`
  - `bun test --timeout 60000 plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/workflow-file-size.test.ts`
- [x] **4.4** Verify PR 1 metadata & scope boundary:
  - Confirm PR 1 body contains `Ref #14081` and NEVER `Closes #14081` (`gh pr view --json closingIssuesReferences` returns `[]`).
  - Confirm `git diff --name-only origin/main...HEAD` does NOT touch any PR 2a/2b files (`ci-deploy.sh`, `cat-deploy-state.sh`, `webhook.service`, `betterstack-logs-alerts.tf`, `scripts/encryption-posture-ledger.json`, `model.c4`).
  - Confirm `soleur:engineering:review:user-impact-reviewer` is invoked during review (CPO-6).

---

## Sequenced Follow-Up PRs (Tracked by Open `#14081` — NOT Executed on This Branch)

- **PR 1 -> PR 2a Soak Gate (no SSH):** PR 1 Leg 2 logs `WEBHOOK_TLS_INSTALL_OK`, `WEBHOOK_TLS_INSTALL_WEB2_OK`, and `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK ... legA=403 legB_rc=60 ...`, AND the pinned multi-host SQL readback in `betterstack-log-query.md` (`### Peer-host staging readback`) shows `>= 2` consecutive healthy rows (`tls13_ok=1`, `tls12_refused=1`, `fetch_rc=0`, `self_sessions>=1`) from `soleur-web-2` and `soleur-web-platform`.
- **PR 2a (`Ref #14081`):** Switch `ci-deploy.sh` & `cat-deploy-state.sh` to `https://<peer>:9443` (`--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert`), add `ca_missing` fast-fail in `web-platform-release.yml` + `tls_error` retry classification, widen `betterstack-logs-alerts.tf` `webhook_tls_probe_silent` to `length(var.web_hosts)`, and update client + Guard 2 tests.
- **PR 2b (`Closes #14081`, after live PR 2a deploy proves `10.0.1.10:<n>` in `soleur-web-2` `peer_sessions`):** Narrow `webhook.service` + `cloud-init.yml` + `infra-config-install.sh` `SERVICE_SHA256` to `-ip 127.0.0.1`, add `-ip 127.0.0.1` structural + mutation checks to `firewall-9000-deny.test.sh`, update both `scripts/encryption-posture-ledger.json` rows (removing `:9000` residual, disclosing multi-host key custody honestly, retaining `classical-exception` `#13778` and `disclosed_as: "not-publicly-claimed"`), finalize ADR-346, and update C4 `model.c4` + `model.likec4.json` and runbook.
