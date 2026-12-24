# Tasks: Fix #14638 — Unblock Live Phase-B `inngest-provision-rehearsal`

**Branch:** `feat-one-shot-14638-inngest-rehearsal-phase-b`
**Plan:** `knowledge-base/project/plans/2026-12-24-fix-unblock-phase-b-inngest-rehearsal-plan.md`
**Decisions:** `knowledge-base/project/specs/feat-one-shot-14638-inngest-rehearsal-phase-b/decision-challenges.md`

## Phase 1: Rehearsal Terraform TLS Material & Drift Guards (RED -> GREEN)

- [x] 1.1 Update `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` (RED first):
  - [x] 1.1.1 Add a brace-depth-aware, comment-stripping (`#`, `//`, `/* */`) Python HCL extractor with non-empty extraction floors for `rehearsal_user_data_plain` (between `rehearsal_user_data_plain =` and `rehearsal_user_data_b64gz =`), `hcloud_server.rehearsal` `depends_on`, `parent_unconditional` (`>= 7`), and `rehearsal_secrets` (`== 8`).
  - [x] 1.1.2 Pin `tls_private_key.rehearsal_tls` (`algorithm`, `ecdsa_curve`) and `tls_self_signed_cert.rehearsal_tls` (`is_ca_certificate`, `validity_period_hours`) equal to `apps/web-platform/infra/inngest-tls.tf`; pin key-to-cert wiring (`tls_self_signed_cert.rehearsal_tls` `private_key_pem = tls_private_key.rehearsal_tls.private_key_pem`, `ip_addresses = [local.rehearsal_private_ip]`, `"server_auth"`; `doppler_secret.rehearsal_tls_key` `INNGEST_TLS_KEY` masked `tls_private_key.rehearsal_tls.private_key_pem`; `doppler_secret.rehearsal_tls_cert` `INNGEST_TLS_CERT` masked `tls_self_signed_cert.rehearsal_tls.cert_pem`).
  - [x] 1.1.3 Add whole-set guards: every `doppler_secret` AND `doppler_service_token` in `rehearsal.tf` binds `project = doppler_environment.rehearsal.project` and `config = doppler_environment.rehearsal.slug`; every `doppler_secret.<label>` exact token appears in `hcloud_server.rehearsal` `depends_on`; across `apps/web-platform/infra/*.tf` (matching `doppler_project.inngest.name`, `doppler_environment.inngest_prd.project`, `"soleur-inngest"`), every `count`/`for_each`-gated secret belongs to closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}` and exact set equality `rehearsal_names == parent_unconditional | {"INNGEST_DIAGNOSTIC_BOOT"}` holds; `INNGEST_TLS_CA`, `prevent_destroy`, and `early_renewal_hours` are absent from comment-stripped rehearsal HCL; `rehearsal_user_data_plain` never references `rehearsal_tls`.
  - [x] 1.1.4 Bump literal `MIN=` directly above `if (( cases < MIN )); then` to the exact new assertion count (zero slack, zero intervening comments).
- [x] 1.2 Update `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` and `variables.tf` (GREEN):
  - [x] 1.2.1 Add `tls_private_key.rehearsal_tls`, `tls_self_signed_cert.rehearsal_tls`, `doppler_secret.rehearsal_tls_key`, and `doppler_secret.rehearsal_tls_cert` per CTO Item 1 (Option 1A; full-line `#` comments only when mentioning prod addresses; no `prevent_destroy`, no `early_renewal_hours`, no `INNGEST_TLS_CA`, unreferenced from `rehearsal_user_data_plain`).
  - [x] 1.2.2 Add `doppler_secret.rehearsal_tls_key` and `doppler_secret.rehearsal_tls_cert` to `hcloud_server.rehearsal` `depends_on`.
  - [x] 1.2.3 Update stale "five secrets" comments in `rehearsal.tf` (`:133`, `:153`) to eight secrets, and update `variables.tf:15` to reference "the throwaway scratch secrets declared in `rehearsal.tf`".
  - [x] 1.2.4 Run `terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal init -backend=false -lockfile=readonly && terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal validate` and confirm zero `.terraform.lock.hcl` diff.
- [x] 1.3 Update `tests/scripts/test-inngest-provision-plan-shape.sh`:
  - [x] 1.3.1 Add `random_password.rehearsal_luks:create`, `doppler_secret.rehearsal_luks_key:create`, `tls_private_key.rehearsal_tls:create`, `tls_self_signed_cert.rehearsal_tls:create`, `doppler_secret.rehearsal_tls_key:create`, and `doppler_secret.rehearsal_tls_cert:create` to `ADDITIVE_OK`, and add the 4 TLS `:no-op` addresses to both `phaseB.json` and `phaseB-reads.json`.
  - [x] 1.3.2 Verify `bash tests/scripts/test-inngest-provision-plan-shape.sh` exits `0` (including all 4 script mutants).

## Phase 2: Phase-B Capture Disambiguation & Tests (RED -> GREEN)

- [x] 2.1 Update `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` (RED first):
  - [x] 2.1.1 Add reusable Python-based compact-JSON fixture helper writing via `open(path, "w")` inside a heredoc (zero shell `>`/`>>` redirects on `$1`, preserving `fixture-relative-assert.baseline.txt` exact `SITES=2`, centralizing `json.dumps(..., separators=(",", ":"))` and asserting `f'"host":"{host}"' in raw`).
  - [x] 2.1.2 Add Phase-B positive arm (2 valid `Failed to start soleur-inngest-provision.service` rows: one with `JOB_RESULT:"failed"` + ` - Provision inngest host (#8562).`, one without `JOB_RESULT` + trailing `.`, plus 1 `doppler` webhook quote row + `bootstrap-done` + `$CTRL_ROW` -> `rc=0`, `info: exempted 2`, `PASS: zero 'Failed to start'`), plus standalone `doppler`-quote PASS arm (zero `info: exempted` line).
  - [x] 2.1.3 Add Phase-B mixed-batch FAIL arm (`soleur-inngest-provision.service` + `soleur-inngest-tls.service` + `bootstrap-done` + `$CTRL_ROW` -> `rc=1`) and prefix look-alike FAIL arm (`soleur-inngest-provision.timer` + `bootstrap-done` + `$CTRL_ROW` -> `rc=1`).
  - [x] 2.1.4 Add Phase-B clause-killing, forgery, & fail-closed FAIL arms (each in its own invocation, each carrying `bootstrap-done` + `$CTRL_ROW`): missing/non-`"systemd"` `SYSLOG_IDENTIFIER` with `UNIT=provision`, `JOB_RESULT="timeout"`, `JOB_RESULT: null`, mixed-field A (`UNIT=provision`, `message=tls`), mixed-field B (`UNIT=tls`, `message=provision`), prefix garbage, U+2028/U+2029, inner sibling `MESSAGE` / outer sibling `extra` / duplicate `UNIT` key smuggling, multi-line LF & CR dual-message, single-line & double-space dual-message, slash-smuggle (`soleur-inngest-provision.service/vector.service`), non-JSON plain-text console row, and compact array-of-object `.raw` (`[{"host":"<HOST>","SYSLOG_IDENTIFIER":"systemd","message":"Failed to start soleur-inngest-tls.service"}]`).
  - [x] 2.1.5 Add non-vacuous `PATH`-shimmed `jq` fault-injection arm (resolving `REAL_JQ="$(command -v jq)"`, creating `$TMP/jq-fault-bin/jq` failing `exit 3` + touching `$TMP/jq-fault.hit` only when `"$*" == *"soleur-inngest-provision.service"*`, driven with `bootstrap-done` + `$CTRL_ROW` + `Failed to start soleur-inngest-tls.service`, asserting `rc=2`, `[[ -f "$TMP/jq-fault.hit" ]]`, `anchor: source is answering`, `systemd-path control row observed`, `TRANSIENT: phase-b provision-retry partition failed`, and empty `$TMP/ev.env`).
  - [x] 2.1.6 Add `post-reboot` strictness FAIL arm on the exact same `Failed to start soleur-inngest-provision.service` row that passed Arm 2.1.2 (paired with `stage=bs-token-restaged` + `$CTRL_ROW`), keep existing `phase-a` `r-provisionfail.json` FAIL arm intact, and bump literal `MIN=` directly above `if (( passes + fails < MIN )); then` to the exact new total (zero slack, zero raw heredoc tags in comments/labels, zero `| grep -q`).
- [x] 2.2 Update `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` (GREEN):
  - [x] 2.2.1 Implement CTO Item 2 + Item 2-r (`amended`) + Security Sentinel MEDIUM-1 single-pass `jq -Rr --` partition inside `inngest_failed_check` when invoked with `phase-b-exempt-provision` from `phase-b)` only: total inner parser `((try (fromjson | objects | .raw | strings | fromjson | objects) catch null) // null)`, `(contains("SOLEUR_INNGEST_BOOT_STAGE") | not)`, `([scan("Failed to start[[:space:]]")] | length) == 1`, `([scan("\\\\\"UNIT\\\\\"")] | length) <= 1`, `$r.SYSLOG_IDENTIFIER == "systemd"`, `$r.UNIT == "soleur-inngest-provision.service"`, `((($r | has("JOB_RESULT")) | not) or $r.JOB_RESULT == "failed")`, `($r.message | type) == "string"`, `($r.message | test("[\\x{00}-\\x{1f}\\x{7f}\\x{2028}\\x{2029}]") | not)`, and `$r.message | test("\\AFailed to start soleur-inngest-provision\\.service(\\.| - [^\\x{00}-\\x{1f}\\x{7f}\\x{2028}\\x{2029}]*)?\\z")`.
  - [x] 2.2.2 Check BOTH `jq -Rr --` AND `LC_ALL=C sed -n 's/^K://p'` exit codes directly in the main shell (strictly above `>> "$OUT"`), exiting `2` (`TRANSIENT`) on either fault; count `"E"` lines via `grep -cxF 'E' || true`; pass stripped `$rows` to `count_inngest_failed`; emit `info: exempted ${n_prov_exempt} ...` when `n_prov_exempt > 0`; preserve exact `PASS: zero 'Failed to start' journal rows for tracked units` line; keep `phase-a)` (`violation-only`) and `post-reboot)` (strict) untouched.
  - [x] 2.2.3 Update `#14638` comments in `phase-a)` and `phase-b)` with symbol anchors.

## Phase 3: Runbooks & Verification

- [x] 3.1 Update `knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md`:
  - [x] 3.1.1 Replace stale "five secrets" wording with reference to the throwaway scratch secrets declared in `rehearsal.tf` (noting `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT`).
  - [x] 3.1.2 Document Phase-B `soleur-inngest-provision.service` retry exemption (while other units and `post-reboot` stay strict).
  - [x] 3.1.3 Add scope note and Failure-table row explaining the guaranteed 1x transient self-resolving `soleur-monitor-send-failed-prd` email (`SOLEUR_INNGEST_TLS_REFUSED reason=listener_down`, `host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`, auto-resolves after `recovery_period = 600`s).
- [x] 3.2 Update `knowledge-base/engineering/operations/runbooks/monitor-send-failed-alert.md`:
  - [x] 3.2.1 Add 1-sentence rehearsal-host triage note under the `SOLEUR_INNGEST_TLS_REFUSED` decode row.
- [x] 3.3 Run all affected suites and meta-guards (plus CI's required `test` and `infra-validation` checks on the pushed head):
  - [x] 3.3.1 `bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh`
  - [x] 3.3.2 `bash tests/scripts/test-inngest-provision-plan-shape.sh`
  - [x] 3.3.3 `bash scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`
  - [x] 3.3.4 `bash scripts/guard-vacuity-floor.test.sh`
  - [x] 3.3.5 `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - [x] 3.3.6 `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - [x] 3.3.7 `bash apps/web-platform/infra/inngest-host.test.sh && bash apps/web-platform/infra/inngest-carrier-vocabulary.test.sh && bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`
  - [x] 3.3.8 `python3 scripts/lint-encryption-posture.py --repo-sweep && python3 scripts/lint-infra-no-human-steps.py --changed`
  - [x] 3.3.9 Confirm `terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal validate` passes with clean `git diff -- apps/web-platform/infra/inngest-provision-rehearsal/.terraform.lock.hcl` (empty).
