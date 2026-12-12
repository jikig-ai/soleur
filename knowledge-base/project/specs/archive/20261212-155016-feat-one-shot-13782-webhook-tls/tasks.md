# Tasks — `#13782` Webhook TLS (PR 1: Stage & Prove Inert)

Plan: [2026-12-12-feat-13782-webhook-tls-plan.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13782-webhook-tls/knowledge-base/project/plans/2026-12-12-feat-13782-webhook-tls-plan.md)
Decision Challenges: [decision-challenges.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13782-webhook-tls/knowledge-base/project/specs/feat-one-shot-13782-webhook-tls/decision-challenges.md)
Branch: `feat-one-shot-13782-webhook-tls` (`Ref #13782`; PR 2 follow-up carries `Closes #13782`)

> **Constraint:** PR 1 MUST leave `apps/web-platform/infra/tunnel.tf`, `apps/web-platform/infra/bastion.tf`, and `scripts/encryption-posture-ledger.json` untouched (zero-downtime expand-contract per CTO Rulings T2 & T4). Do NOT include `[skip-web-platform-apply]` in PR 1's commit body.

---

## Phase 0: `#8385` Split Slice 3 — Reclaim Workflow Byte Budget (~14 KB)

- [x] **0.1** Create `.github/workflows/workspaces-luks-recut.yml` extracted from `.github/workflows/apply-web-platform-infra.yml` `workspaces_luks_recut`:
  - Trigger strictly `on: workflow_call` (never `workflow_dispatch`), with inputs `confirm`, `expected_luks_volume_id`, `reason` and explicit named `secrets:` (`DOPPLER_TOKEN_INFRA_PRIVILEGED` `required: true`, `DOPPLER_TOKEN` `required: false`).
  - Declare `permissions: { contents: read }`, redeclare `env:` (`TERRAFORM_VERSION: "1.10.5"`, `TF_VAR_terraform_version: "1.10.5"`, `INFRA_DIR: apps/web-platform/infra`), keep `environment: workspaces-luks-cutover`, SHA-pinned actions (`actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5`, `hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85`), all `inputs.*` routed through `env:`, and retired `exit 1` (`#6604`) first step. Omit `concurrency:` in the callee and mention zero `*.test.sh` filenames.
- [x] **0.2** Replace the inline `workspaces_luks_recut` body in `.github/workflows/apply-web-platform-infra.yml` with the thin caller job `workspaces_luks_recut:` calling `uses: ./.github/workflows/workspaces-luks-recut.yml`, retaining `if: github.event_name == 'workflow_dispatch' && inputs.apply_target == 'workspaces-luks-recut'`, `concurrency: { group: web-1-swap, cancel-in-progress: false }`, and explicit named `secrets:` (never `secrets: inherit`).
- [x] **0.3** Update Guard 3 & workflow census tests/docs:
  - Extend `tests/scripts/test-workspaces-luks-recut-gate.sh` (`:226, :246-289`) to validate `.github/workflows/workspaces-luks-recut.yml` + caller wiring + mutation rows (removing step 0, changing `on:`, using `secrets: inherit`, dropping caller `concurrency: web-1-swap`, dropping `environment:`).
  - Update `tests/scripts/test-infra-privileged-tier-census.sh` (`DTF_OPTIN_EXPECTED` `:2977`, `DTF_MUST_NEED` `:3024`).
  - Update `plugins/soleur/test/web-host-escrow-preflight-census.test.ts` (`:403-410`) to read `realDocs["workspaces-luks-recut.yml"]`.
  - Add `"workspaces-luks-recut.yml"` to `MAIN_ROOT_TF_WORKFLOWS` in `plugins/soleur/test/terraform-target-parity.test.ts:3541-3551`.
  - Register `.github/workflows/workspaces-luks-recut.yml` in `scripts/lib/test-affected-paths.sh`.
  - Update `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (`:99, :1187`) and append `#8385` slice 3 addendum (with measured `wc -c`) to `knowledge-base/engineering/architecture/decisions/ADR-231-workflow-files-are-byte-budgeted-and-rationale-relocates-to-a-runbook.md`.
- [x] **0.4** Verify Phase 0 gates:
  - `bun test plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/web-host-escrow-preflight-census.test.ts`
  - `bash tests/scripts/test-workspaces-luks-recut-gate.sh`
  - `bash apps/web-platform/infra/web-1-swap-concurrency-parity.test.sh`
  - `bash apps/web-platform/infra/key-rotate-workflow.test.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`

---

## Phase 1: Isolated PKI, Doppler Project, Vector Source 4 & Refusal Opt-In

- [x] **1.1** Create `apps/web-platform/infra/webhook-tls.tf` (zero `/* */` comments; `description <= 255` chars):
  - `doppler_project.webhook_tls` (`name = "soleur-webhook-tls"`, `lifecycle { prevent_destroy = true }`).
  - `doppler_environment.webhook_tls_prd` (`project = doppler_project.webhook_tls.name`, `slug = "prd"`, `name = "Production"`, `lifecycle { prevent_destroy = true }`).
  - `doppler_service_token.webhook_tls_web` (`project = doppler_project.webhook_tls.name`, `config = doppler_environment.webhook_tls_prd.slug`, `name = "webhook-tls-web-read"`, `access = "read"`, `lifecycle { create_before_destroy = true }`).
  - `tls_private_key.webhook_tls` (`algorithm = "ECDSA"`, `ecdsa_curve = "P256"`, `lifecycle { prevent_destroy = true }`).
  - `tls_self_signed_cert.webhook_tls` (`private_key_pem = tls_private_key.webhook_tls.private_key_pem`, `subject { common_name = "soleur-webhook-tls", organization = "Soleur" }`, `ip_addresses = [for h in values(var.web_hosts) : h.private_ip]`, `validity_period_hours = 87600`, `is_ca_certificate = false`, `allowed_uses = ["digital_signature", "key_encipherment", "server_auth"]`, NO `early_renewal_hours`, `lifecycle { prevent_destroy = true }`).
  - `doppler_secret.webhook_tls_key` (`WEBHOOK_TLS_KEY` in `soleur-webhook-tls/prd`, `visibility = "masked"`).
  - `doppler_secret.webhook_tls_cert` (`WEBHOOK_TLS_CERT` in `soleur-webhook-tls/prd`, `visibility = "masked"`).
  - `doppler_secret.webhook_tls_ca` (`WEBHOOK_TLS_CA` in `"soleur"`/`"prd"`, `value = base64encode(tls_self_signed_cert.webhook_tls.cert_pem)`, `visibility = "masked"`).
- [x] **1.2** Update `apps/web-platform/infra/vector.toml`:
  - Add `"webhook-tls-health"` to ALL THREE `SYSLOG_IDENTIFIER` arrays: Source 4 (`[sources.host_scripts_journald]` `include_matches`), Source 1 (`[sources.inngest_journald]` `exclude_matches`), AND Source 2 (`[sources.system_journald]` `exclude_matches`).
  - Leave Source 1 `include_units`, Source 2 `exclude_units`, and `[transforms.inngest_terminator_filter]` unchanged.
- [x] **1.3** Opt `SOLEUR_WEBHOOK_TLS_REFUSED` into `monitor_send_failed`:
  - Update `logtail_exploration_alert.monitor_send_failed`'s `incident_cause` in `apps/web-platform/infra/betterstack-logs-alerts.tf:157`.
  - Add `SOLEUR_WEBHOOK_TLS_REFUSED` decode row in `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`.
- [x] **1.4** Wire the 8 Leg 1 `-target=` entries for `webhook-tls.tf` resources in `.github/workflows/apply-web-platform-infra.yml`.

---

## Phase 2: Host TLS 1.3 Terminator, Health Probe & Web Fresh-Boot Parity

- [x] **2.1** Create the 5 host artifacts under `apps/web-platform/infra/`:
  - `webhook-tls.conf.tmpl`: global options (`foreground = yes`, `pid =`, `syslog = no`, `setuid = stunnel4`, `setgid = stunnel4`, NO `debug =`) above `[webhook]`; service-level options (`accept = ${bind_ip}:9443`, `connect = 127.0.0.1:9000`, `cert = /run/soleur-webhook-tls/cert.pem`, `key = /run/soleur-webhook-tls/key.pem`, `sslVersionMin = TLSv1.3`, `ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256`, `options = NO_TICKET`, `renegotiation = no`, `TIMEOUTidle = 60`, `TIMEOUTconnect = 5`, `TIMEOUTbusy = 300`) INSIDE `[webhook]`.
  - `soleur-webhook-tls.sh`: unconditional `#7797` xtrace refusal FIRST after `set`; 2 modes (`fetch` + default `health`):
    - `fetch`: `umask 0077`, `[ ! -L "$d" ]`, parses `DOPPLER_TOKEN` via `sed -n 's/^DOPPLER_TOKEN=//p' /etc/default/webhook-tls-doppler 2>/dev/null | tail -n 1` (never sources), sets `: "${HOME:=/root}"; export HOME` and `DOPPLER_CONFIG_DIR="$t/.doppler"` inside tmpfs `mktemp -d -p /run/soleur-webhook-tls`, runs `doppler secrets get --project soleur-webhook-tls --config prd --plain --raw 2>/dev/null`, checks pubkey match (`openssl pkey ... 2>/dev/null`), writes `0640 root:stunnel4` key + `0644` cert + `/run/soleur-webhook-tls/fetch.rc`, and on `die()` falls back if existing tmpfs pair is valid (`checkend 86400` + pubkey match, re-asserting `0750`/`0640`).
    - `health`: parses `BIND_IP` from `/etc/soleur/webhook-tls.conf` (never reads `/etc/default/webhook-tls-doppler`), guards every probe command against `set -e` crash-before-refusal, checks `systemctl is-active`, `:9443` listener, `[ -r "$d/cert.pem" ]` (`notafter_days=-1` when absent), `openssl s_client -connect "$BIND_IP:9443" -tls1_3 -CAfile /etc/soleur/webhook-tls-ca.pem -verify_return_error -verify_ip "$BIND_IP"` SHA-256 parity, and `-tls1_2` refusal (gated on `listener=1 && tls13_ok=1`), emits `SOLEUR_WEBHOOK_TLS_HEALTH ...` via `logger -t webhook-tls-health`, and on fault calls multi-line `emit_refusal() { logger -p user.crit -t webhook-tls-health "$1"; }` with `SOLEUR_WEBHOOK_TLS_REFUSED reason=...`.
  - `soleur-webhook-tls.service`: `After=network-online.target`, `Wants=network-online.target`, `RuntimeDirectory=soleur-webhook-tls`, `RuntimeDirectoryMode=0750`, `RuntimeDirectoryPreserve=restart`, `ExecStartPre=+/usr/local/bin/soleur-webhook-tls fetch`, `ExecStart=/usr/bin/stunnel4 /etc/soleur/webhook-tls.conf`, NO `EnvironmentFile=`, NO `User=`, NO `ConditionPathExists=`, `NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, `PrivateDevices=yes`, `CapabilityBoundingSet=CAP_SETUID CAP_SETGID`, `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX`, `SystemCallFilter=@system-service`, `MemoryDenyWriteExecute=yes`, `StartLimitIntervalSec=0`, `Restart=on-failure`, `RestartSec=15`.
  - `soleur-webhook-tls-health.service`: oneshot unit with `SyslogIdentifier=webhook-tls-health`, `ExecStart=/usr/local/bin/soleur-webhook-tls`.
  - `soleur-webhook-tls-health.timer`: `OnBootSec=2min`, `OnUnitActiveSec=5min`.
- [x] **2.2** Add Leg 2 SSH delivery resources to `apps/web-platform/infra/server.tf` (and append both to Leg 2 `-target=` in `.github/workflows/apply-web-platform-infra.yml` using strict printable ASCII):
  - Add the 5 new files to `local.host_script_files`.
  - `terraform_data.webhook_tls_install` (`web-1`, `depends_on = [terraform_data.journald_persistent, terraform_data.nonlocal_bind_sysctl]`, `host_key = local.web_1_ssh_host_key`, `script_path = "/root/tf-webhook-tls-install-%RAND%.sh"`, `triggers_replace` with `server_id`, `nonsensitive(sha256(doppler_service_token.webhook_tls_web.key))`, `ca_sha256`, and file hashes):
    - `provisioner "file"` blocks for literal destinations (never interpolated).
    - **Secret-only `remote-exec`:** `"set -e"`, `rm -f -- "$0"` FIRST, `umask 0177`, `install -m 0600 -o root -g root /dev/null /etc/default/webhook-tls-doppler`, writes ONLY `DOPPLER_TOKEN=...`.
    - **Non-secret `remote-exec`:** `"set -e"`, bare command names (`apt-get`, `systemctl`, `openssl`, `ss`, `stunnel4`), `DEBIAN_FRONTEND=noninteractive` + `Acquire::Retries=3` + `DPkg::Lock::Timeout=180`, `systemctl disable --now stunnel4.service 2>/dev/null || true`, installs `/etc/soleur` `0755`, units, scripts, conf, CA, enables & starts `soleur-webhook-tls.service` + `soleur-webhook-tls-health.timer`, runs local TLS 1.3 + `soleur-webhook-tls` health check.
  - `terraform_data.webhook_tls_ca_web2` (`web-2`, `depends_on = [terraform_data.webhook_tls_install]`, `connection { timeout = "10m", host_key = local.web_2_ssh_host_key }`, `script_path = "/root/tf-webhook-tls-ca-web-2-%RAND%.sh"`, `triggers_replace` with `server_id` and `ca_sha256`): installs ONLY `/etc/soleur/webhook-tls-ca.pem` (`0644 root:root`, zero credential refs) and runs the 3-leg `curl --max-time 15` + `openssl s_client -tls1_2` verification against `https://${var.web_hosts["web-1"].private_ip}:9443/hooks/deploy-status` (Leg A `rc=0 && http=403`, Leg B `rc=60`, Leg C `rc=35|56 && http=000` + `openssl -tls1_2` fail).
- [x] **2.3** Wire web fresh-boot parity (zero `hcloud_server.web` `user_data` references to `tls_*.webhook_tls`):
  - `apps/web-platform/Dockerfile`: add the 5 files to `/opt/soleur/host-scripts/` `COPY`.
  - `apps/web-platform/.dockerignore`: add the 5 `!infra/...` re-includes.
  - `apps/web-platform/infra/cloud-init.yml`: add `stunnel4` to `STAGE=apt_install` (`:431`) and `SOLEUR_PRIVATE_IP='${private_ip}'` to `:576` (verify ≥ 40 B headroom under `WEB_GZIP_BUDGET`). Keep `soleur-webhook-tls` units disabled on fresh hosts.
  - `apps/web-platform/infra/soleur-host-bootstrap.sh`: seed-install `/usr/local/bin/soleur-webhook-tls` + the 3 systemd unit/timer files; render `/etc/soleur/webhook-tls.conf` via literal `>` redirection from `$SEED/webhook-tls.conf.tmpl`; inline `WEBHOOK_TLS_CA` fetch/validate beside `10-post-quantum.conf` (`:813`, `sed`-parsed `DOPPLER_TOKEN` from `/etc/default/webhook-deploy`, `: "${HOME:=/root}"; export HOME`, 3 bounded retries, strict validation rejecting `PRIVATE KEY`/`CA:TRUE`/expired/count!=1, fail-open Sentry warning ONLY on confirmed secret-absent in PR 1) followed by literal `install -D -m 0644 -o root -g root "$CA_TMP" /etc/soleur/webhook-tls-ca.pem` BEFORE `cloudflared service install`.

---

## Phase 3: Guards, Parity Suites, Registries & Provisional ADR-344

- [x] **3.1** Write Guard 1 (`apps/web-platform/infra/webhook-tls.test.sh`) covering T1–T3 and all 6 mutation rows (using `10.0.1.12` in all synthesized fixtures per `cq-test-fixtures-synthesized-only` and `IP_CEIL=292`, plus `AP-023` `printf >&2` + `exit 1` anti-vacuity floors).
- [x] **3.2** Extend Guard 2 (`apps/web-platform/infra/firewall-9000-deny.test.sh`) to reject `{9000, 9443}`, straddling ranges, AND `port = "any"` with full mutation rows.
- [x] **3.3** Update existing parity, admission, and mutation test suites:
  - `apps/web-platform/infra/web-host-provisioner-parity.test.sh` + `web-host-provisioner-parity-mutation.test.sh`: add `"webhook_tls_ca_web2"` to `W2_ALLOWED`, add BOTH `"webhook_tls_install@web-2"` and `"webhook_tls_ca_web2@web-1"` to `ONLY_JUSTIFIED`, add `"/etc/default/webhook-tls-doppler"` to `ALLOWLIST`, bump `FLOOR_RESOURCES` (`29 -> 31`), `FLOOR_DESTS` (`89 -> exact measured`), `FLOOR_SEEDED` (`40 -> exact measured`), and `-mutation.test.sh:1043` (`FLOOR_DESTS - 1`).
  - `plugins/soleur/test/terraform-target-parity.test.ts`: add `"doppler_service_token.webhook_tls_web": "main-plan-targets"` and `"tls_self_signed_cert.webhook_tls": "main-plan-targets"` to `BRIDGE_REACHED` (`:12828-12837`) and update `TEST_FLOOR` if tests added.
  - `apps/web-platform/infra/web-hosts-generic.test.sh`: bump `KEY_CEIL` (`430`) ONLY by exact measured non-fixture `"web-1"` delta with per-site comment; keep `IP_CEIL=292` unchanged.
  - `apps/web-platform/test/infra/vector-admission.test.sh`: add `webhook-tls-health` corpus rows & ratchet floor (`:583`).
  - `apps/web-platform/test/infra/vector-pii-scrub.test.sh`: add `[stunnel4]` to `SYSLOG_TAG_EXCLUSIONS` (`:734`).
  - `apps/web-platform/test/infra/betterstack-send-failed-alert-mutation.test.sh`: bump `BASELINE_PASSES` (`81 -> 83`) and `BASELINE_CASES` (`10 -> 11`) (`:173-174`).
  - Promote `apps/web-platform/infra/webhook-tls.test.sh` (auto-discovered by `apps/web-platform/infra/run-registered-suites.sh` glob per ADR-252) and `firewall-9000-deny.test.sh` in `scripts/guard-vacuity-floor.test.sh`, and register affected paths in `scripts/lib/test-affected-paths.sh`.
- [x] **3.4** Author provisional `knowledge-base/engineering/architecture/decisions/ADR-344-private-network-tls-termination-for-deploy-webhook.md` (`status: adopting`, citing `AP-001/002/003/008/011/022/023/025`; note live `origin/*` collision on `ADR-344` and re-derive ordinal before merge).
- [x] **3.5** Run targeted local verification (leave full mutation batteries to CI if host is contended):
  - `(cd apps/web-platform/infra && terraform init -backend=false && terraform validate)`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - `python3 scripts/lint-infra-no-human-steps.py`
  - `python3 scripts/lint-doppler-description-length.py`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/web-host-escrow-preflight-census.test.ts`
  - `bash apps/web-platform/infra/webhook-tls.test.sh`
  - `bash apps/web-platform/infra/firewall-9000-deny.test.sh`
  - `bash apps/web-platform/infra/web-host-provisioner-parity.test.sh`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - `bash apps/web-platform/test/infra/vector-admission.test.sh`
  - `bash apps/web-platform/test/infra/vector-pii-scrub.test.sh`
  - `bash apps/web-platform/test/infra/betterstack-send-failed-alert.test.sh`
  - `bash apps/web-platform/test/infra/betterstack-send-failed-alert-mutation.test.sh`
  - `bash tests/scripts/test-workspaces-luks-recut-gate.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - Confirm `git diff --name-only origin/main...HEAD` touches ZERO of `tunnel.tf`, `bastion.tf`, `scripts/encryption-posture-ledger.json`.

---

## Phase 4: Follow-Up PR 2 Contract (Executed in a Separate Branch After PR 1 Leg 2 Green — `Closes #13782`)

- [ ] **4.1** Verify PR 1 `apply-web-platform-infra.yml` Leg 2 run is green (`gh:run` ID recorded) and `SOLEUR_WEBHOOK_TLS_HEALTH` is arriving in Better Stack Logs; verify `cloudflare` `4.52.7` `origin_request` attributes via backend-less scratch `terraform providers schema -json`.
- [ ] **4.2** Flip `apps/web-platform/infra/tunnel.tf` `local.tunnel_origin_deploy` to `"https://${var.web_hosts["web-1"].private_ip}:9443"` + `origin_request { ca_pool = "/etc/soleur/webhook-tls-ca.pem", no_tls_verify = false, connect_timeout = "5s", tls_timeout = "10s", no_happy_eyeballs = true }` + `trimprefix(..., "https://")` precondition; extend `verify-tunnel-ingress-origin.sh` (tolerating CF API `omitempty` `null` for `noTLSVerify`) + update `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh` `$BODIES/cf_tunnel_cfg.json`; flip `soleur-host-bootstrap.sh` CA fetch to strictly fail-closed (`test -s /etc/soleur/webhook-tls-ca.pem` in `STAGE=assert`).
- [ ] **4.3** Land all bastion updates atomically: `bastion.tf` (`bastion_webhook_tls_ca_b64` + `:9443` in `local.bastion_connector_origins`), `bastion-cloud-init.yml` (`encoding: b64` inside `%{ if bastion_tunnel_connector ~}`), `bastion-connector-origins.lock`, `BASTION_TPL_KEYS`, `bastion.test.sh`, `bastion-runcmd-rehearsal.test.sh:1412`, `bastion-origins-holder-swap.test.sh:143`, and `tests/scripts/lib/bastion-resources.txt` comment.
- [ ] **4.4** Add ADR-218 `logtail_exploration{,_alert}.webhook_tls_probe_silent` (`higher_than 0`, `query_period = 900`, `on_missing_data = "treat_as_zero"`) + `apps/web-platform/test/infra/webhook-tls-alert.test.sh` wired in `.github/workflows/infra-validation.yml`, and update `betterstack-alert-structure.test.sh`, `logs-alert-query-period-ceiling.test.sh` (`23 -> 24`), `betterstack-send-failed-alert-mutation.test.sh` (`23 -> 24`), and `betterstack-log-query.md`.
- [ ] **4.5** Update C4 `model.c4` (`:863, :896, :900`) + `model.likec4.json`, flip `ADR-344` to `status: accepted`, update `scripts/encryption-posture-ledger.json` (both `deploy.soleur.ai -> web-1 webhook` AND sibling `"web-2 cloudflared connector -> Cloudflare edge"` `does_not_defend` per CPO-1, recording PR 1's Leg 2 `gh:run` ID, `cert_verification: "on"`, `min_tls_version: "1.3"`, removing `exception`, setting `pqc_kex: "classical-exception"` + `pqc_exception` tracking `#13778`, `disclosed_as: "not-publicly-claimed"`), and file a tracked GitHub follow-up issue for `:9000` peer fan-out TLS migration (`ci-deploy.sh` / `cat-deploy-state.sh` -> `:9443` + narrowing `webhook.service` to `127.0.0.1:9000`). Do NOT emit a `feature-tweet` or public security claim (CPO-2).
