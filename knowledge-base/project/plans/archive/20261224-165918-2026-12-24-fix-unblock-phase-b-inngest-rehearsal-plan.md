---
title: "fix(infra): unblock live Phase-B inngest-provision-rehearsal (rehearsal.tf TLS secrets + Phase-A provision backfill)"
type: fix
date: 2026-12-24
slug: fix-unblock-phase-b-inngest-rehearsal
branch: feat-one-shot-14638-inngest-rehearsal-phase-b
issue: 14638
closes: [14638]
priority: p1-high
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(infra): unblock live Phase-B inngest-provision-rehearsal (rehearsal.tf TLS secrets + Phase-A provision backfill)

## Enhancement Summary

**Deepened on:** 2026-12-24
**Sections enhanced:** Overview, Research Insights, Proposed Solution (§1–§3), Files to Edit, Technical Considerations (Precedent-Diff Gate), User-Brand Impact, Observability, Encryption Posture, Guard Contract (Guards 1 & 2), Scope Check, Acceptance Criteria, Test Scenarios, plus `tasks.md` and `decision-challenges.md`.
**Agents used:** Phase 1 (`repo-research-analyst`, `learnings-researcher`), Phase 2.5/3 (`cto` Rule interface, `coo`, `spec-flow-analyzer`), Plan Review (`architecture-strategist`, `code-simplicity-reviewer`, `cto` DevEx advisory), Deepen-Plan (`cto` Item 2-r amendment ruling, `security-sentinel` + Phase 4.45 Verify-the-Negative, `test-design-reviewer`, `observability-coverage-reviewer` + `code-quality-analyst`).

### Key Improvements

1. **Closed 5 live-verified `jq`/`sed` fail-open & smuggling vectors (empirically verified 26/26 on `jq-1.8.2`):** Added main-shell `if ! rows="$(printf '%s\n' "$tagged" | LC_ALL=C sed -n 's/^K://p')" ... exit 2` check (Security Sentinel HIGH-1); fixed greedy trailing-`.` capture and `select(empty)` fail-open on non-object JSON via `// null` (CTO Item 2-r `amended`, Architecture F1/F2); tightened `.message` to `\A...\z` Oniguruma anchor blocking `[\x{00}-\x{1f}\x{7f}\x{2028}\x{2029}]`, requiring `has("JOB_RESULT") | not` or `"failed"`, and gating raw-line `Failed to start[[:space:]]` count `== 1` + `"UNIT"` count `<= 1` (Security Sentinel MEDIUM-1).
2. **Closed recurring parent-to-rehearsal secret drift class:** Added brace-depth-aware Python HCL parity guard in `inngest-provision-rehearsal.test.sh` asserting exact set equality between `rehearsal.tf` secrets and unconditional parent `doppler_project.inngest` secrets + `INNGEST_DIAGNOSTIC_BOOT` (with closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}`), pinning `doppler_service_token.rehearsal` project/config binding, key-to-cert wiring, and `inngest-tls.tf` attribute parity (CTO DevEx #2, Architecture F4, Security LOW-1, Test Design Rec #3).
3. **Hardened non-vacuous test fixtures & fault injection:** Fixed non-object JSON array `.raw` fixture shape to compact array-of-object (`[{"host":"<HOST>",...}]`) so `bs-stub.py` passes it through; required single-cause `bootstrap-done` + `$CTRL_ROW` in all new Phase-B FAIL arms; added dedicated arms for missing `SYSLOG_IDENTIFIER`, `JOB_RESULT="timeout"`/`null`, U+2028/U+2029, sibling-field/dup-`UNIT` smuggling, double-space dual message, and a non-vacuous `PATH`-shimmed `jq` fault-injection arm (Test Design Rec #1–#2).
4. **Aligned Encryption Posture, Phase 4.45 negative claims, Precedent-Diff tables, and `file:line` citations:** Matched `hcloud_volume.rehearsal_inngest_luks` `live_verification` to `scripts/encryption-posture-ledger.json` (`unavailable:...`), narrowed workflow `soleur/prd` (`ZOT_PULL_TOKEN`) & `data.hcloud_network.private` prose accurately, added Phase 4.4 Precedent-Diff tables, and verified every `file:line` citation against worktree HEAD.

### New Considerations Discovered

- `soleur-inngest-tls-health.timer` (`OnBootSec=2min`) fires **immediately** after `soleur-inngest-nic-wait` (150s) during Phase A, guaranteeing one transient self-resolving `soleur-monitor-send-failed-prd` email (`SOLEUR_INNGEST_TLS_REFUSED reason=listener_down`, `host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`, `recovery_period = 600`s) on every live rehearsal dispatch — documented in both runbooks rather than mutating prod `betterstack-logs-alerts.tf`.
- `inngest-provision-rehearsal.yml` and `inngest-provision-rehearsal.test.sh` strip only full-line `#` comments (`sed 's/^[[:space:]]*#.*$//'`), so any comment naming prod `inngest_tls_*` addresses in `rehearsal.tf` must be full-line only.

## Overview

Unblock live (`dry_run=false`) Phase-B and post-reboot verification of `.github/workflows/inngest-provision-rehearsal.yml` for the Ubuntu 26.04 LTS cattle host upgrade (Ref #13777, Epic #13780) by resolving the two verified latent Phase-B blockers deferred from PR #14633 (CTO ruling Item 3A):

1. **Provision throwaway TLS key/cert material in `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf`:** Add `tls_private_key.rehearsal_tls` (ECDSA P-256), `tls_self_signed_cert.rehearsal_tls` (SAN `IP:10.0.1.60`, `CA:FALSE`, 10-year validity, no `early_renewal_hours`, no `prevent_destroy`), `doppler_secret.rehearsal_tls_key` (`INNGEST_TLS_KEY`), and `doppler_secret.rehearsal_tls_cert` (`INNGEST_TLS_CERT`) in `doppler_environment.rehearsal` (`rehearsal_<runid>`), ordered before `hcloud_server.rehearsal` via `depends_on`. This satisfies `soleur-inngest-tls.service`'s `ExecStartPre=+/usr/local/bin/soleur-inngest-tls fetch` so the unit never logs `Failed to start soleur-inngest-tls.service` in `cap_b` or `cap_c`.
2. **Disambiguate intentional forced-race `soleur-inngest-provision.service` retries in `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` (`phase-b` only):** Using a single-pass, strict, fail-closed own-field `jq -Rr` partition (CTO Item 2 + Item 2-r `amended` + Security Sentinel MEDIUM-1/HIGH-1), exempt rows in `phase-b` only when parsed outer/inner JSON and raw-line checks prove a genuine `SYSLOG_IDENTIFIER == "systemd"` / `UNIT == "soleur-inngest-provision.service"` failure with no sibling/control-char/duplicate-key smuggling, while checking both `jq` and `LC_ALL=C sed` exit statuses in the main shell (`TRANSIENT` exit 2 on fault), reporting the exempted count as `info: exempted <N>`, and keeping every other tracked unit (`soleur-inngest-tls.service`, `soleur-inngest-tls-health.service`, `soleur-inngest-provision.timer`, `inngest-*`, `vector.service`), `phase-a` (`violation-only`), and `post-reboot` (strict) fully enforced.

*Spec lacks valid `lane:` (`spec.md` absent on direct one-shot path) — defaulted to `cross-domain` (TR2 fail-closed).*

## Stack Skills

- `soleur:typescript-node` (workspace root contains `tsconfig.json` / `package.json`; edited files are Terraform, bash, and runbooks only)
- `soleur:nextjs-react` (`stack=nextjs; dirs=apps/web-platform`; edited files are strictly under `apps/web-platform/infra/`, `scripts/`, `tests/`, and `knowledge-base/`, with no Next.js/React/TypeScript application source touched)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs (verified live via `gh`):** `#14638` is `OPEN` (0 closing PRs); `#13777` (Ubuntu 26.04 LTS cattle host upgrade) and Epic `#13780` are `OPEN`; predecessor PR `#14633` is `MERGED` (`2026-12-24T13:13:33Z`, commit `3975f2771c`, removing the Phase-A `systemd_path_check` deadlock and deferring `#14638` per CTO ruling Item 3A). Collision pre-check (`collision-precheck.sh 14638`) surfaced only PR `#14645`, which is this branch's own draft PR (`headRefName: feat-one-shot-14638-inngest-rehearsal-phase-b`, `isDraft: true`); no foreign duplicate PR exists.
- **Cited files & runtime mechanics (verified against worktree HEAD):**
  - `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` currently seeds 6 `doppler_secret` resources (`rehearsal_signing_key`, `rehearsal_event_key`, `rehearsal_redis_password`, `rehearsal_diagnostic_boot`, `rehearsal_luks_key`, `rehearsal_betterstack_logs_token`) and omits `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT`. Comments in `rehearsal.tf:133,153`, `variables.tf:15`, and `inngest-provision-rehearsal.md:74` still say "five secrets" (already stale at 6; becomes 8).
  - `apps/web-platform/infra/inngest-provision-rehearsal/main.tf:65-68` and `.terraform.lock.hcl:46-65` already declare and lock `hashicorp/tls` (`~> 4.0`, `4.4.1`), used by `tls_private_key.rehearsal`. Zero provider or lockfile changes are needed.
  - `apps/web-platform/infra/cloud-init-inngest.yml:425-508,2941-2949` runs `soleur-inngest-nic-wait` (150s) and then unconditionally enables `soleur-inngest-tls.service` (`Type=simple`, `ExecStartPre=+/usr/local/bin/soleur-inngest-tls fetch`, `Restart=on-failure`, `RestartSec=15`) and `soleur-inngest-tls-health.timer` (`OnBootSec=2min`, `OnUnitActiveSec=5min`). `soleur-inngest-tls fetch` checks `openssl pkey -pubout == openssl x509 -noout -pubkey` (`m $t || die 95`), so dummy/non-matching PEM fails closed; the health check verifies `[ $nd -ge 90 ] || r="$r cert_expiring"`, so cert validity must be `>= 90 days` (`87600` hours matches `inngest-tls.tf:77`). The boot isolation self-check (`cloud-init-inngest.yml:1244`) already admits `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT` (`TLS_(KEY|CERT)` in allowlist, floor `i<6`, bringing rehearsal from 6 to 8 matched secrets).
  - Under `Type=simple`, once `ExecStartPre` (`soleur-inngest-tls fetch`) succeeds in Phase A, `stunnel4` failing to bind absent `10.0.1.60:8443` logs `Main process exited` / `Failed with result 'exit-code'` (PRIORITY 4), not `Failed to start soleur-inngest-tls.service` (`JOB_RESULT=failed`). After Phase-B NIC attach, `stunnel4` binds `10.0.1.60:8443` within 15s, and on post-reboot it binds immediately.
  - `apps/web-platform/infra/vector.toml:110-164,900-916` has no `since_now = true` and leaves `.dt` unset so Better Stack stamps `dt` = ingest time (`#8759`). Phase-B Vector startup backfills Phase-A `Failed to start soleur-inngest-provision.service` rows (`PRIORITY=3`, `SYSLOG_IDENTIFIER=systemd`, `UNIT=soleur-inngest-provision.service`, `JOB_RESULT=failed`) with `dt > phase-b-since.txt`. Additionally, `.github/workflows/inngest-provision-rehearsal.yml:381` stamps `phase-b-since.txt` before `plan_b`/`apply_b` + DHCP convergence, so an in-flight or pre-convergence retry can also emit `Failed to start soleur-inngest-provision.service` with producer `__REALTIME_TIMESTAMP > phase-b-since.txt`.
  - `apps/web-platform/infra/cloud-init-inngest.yml:1635-1640,1648-1694,1739-1778` proves `: > "$LATCH"` and `sync` execute immediately before `bootstrap-done`, every post-done diagnostic step through `exit 0` is `|| true`-guarded, and `soleur-inngest-provision.service` carries `ConditionPathExists=!/var/lib/soleur-inngest-provision/done` with `OnBootSec=90s` timer only.
  - `scripts/inngest-provision-plan-shape.sh:76` regex `^[a-z0-9_]+\.rehearsal(_[a-z0-9_]+)?(\[[0-9]+\])?$` already admits all 4 new TLS resources in `additive` mode and `*.rehearsal_*` no-ops in `nic-attach` mode without modification.
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` exits `0`; `tls_private_key`, `tls_self_signed_cert`, and `doppler_secret` are already listed in `non_store_types` (`scripts/encryption-posture-ledger.json:27-95`).
  - Complete census of `apps/web-platform/infra/*.tf`: **7** unconditional `doppler_secret` resources target `doppler_project.inngest` (`BETTERSTACK_LOGS_TOKEN`, `INNGEST_SIGNING_KEY`, `INNGEST_EVENT_KEY`, `INNGEST_REDIS_PASSWORD`, `INNGEST_REDIS_LUKS_KEY`, `INNGEST_TLS_KEY`, `INNGEST_TLS_CERT`) plus **1** `count`-gated optional secret (`INNGEST_CONFIG_DIGEST`). Adding `INNGEST_DIAGNOSTIC_BOOT` yields the exact **8**-secret rehearsal set.
- **ADR corpus:** Checked `ADR-279` (rehearsal route), `ADR-286` (Vector OR admission + systemd path control), and `ADR-294` (Inngest TLS terminator). None reject our approach; `ADR-294` establishes the exact `tls_private_key` + `tls_self_signed_cert` -> Doppler `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT` pattern.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
- **P1:** On a rehearsal host booting unmodified production `cloud-init-inngest.yml`, `soleur-inngest-tls.service`'s `ExecStartPre=+/usr/local/bin/soleur-inngest-tls fetch` succeeds against `rehearsal_<runid>` with a valid matching ECDSA P-256 key/cert pair (SAN `IP:10.0.1.60`, `CA:FALSE`, validity `87600` hours) staged before `ServerCreate`, eliminating `Failed to start soleur-inngest-tls.service` in `cap_b` and `cap_c`, with zero production managed-resource or state references and clean teardown destroy.
- **P2:** During `cap_b` (`--mode phase-b`), intentional forced-race retries of `soleur-inngest-provision.service` (both Phase-A backfill with ingest-time `dt > phase-b-since.txt` and any in-flight/pre-convergence retry finishing after `phase-b-since.txt`) do not falsely trigger `VIOLATION` (`rc=1`) via `count_inngest_failed`, and their count is reported as `info: exempted <N>`.
- **P3:** Genuine failures remain fail-closed (`rc=1` VIOLATION, or `rc=2` TRANSIENT on `jq`/`sed` tool faults): any `Failed to start` for non-provision tracked units (`soleur-inngest-tls.service`, `soleur-inngest-tls-health.service`, `soleur-inngest-provision.timer`, `inngest-*`, `vector.service`) in all modes; any mixed-field, multi-line, Unicode-separator, sibling-field, duplicate-`UNIT`, non-`systemd`, bad-`JOB_RESULT`, non-object JSON, or non-JSON row claiming to be `soleur-inngest-provision.service`; any `Failed to start soleur-inngest-provision.service` in `post-reboot` (broken latch) or `phase-a` (violation-only); and any permanent Phase-B provision failure (withholds `bootstrap-done` until `cap_b` deadline).
- **P4:** Drift guards and test suites pin the new TLS resources, key-to-cert wiring, whole-set `doppler_secret`/`doppler_service_token` binding & `depends_on`, parent-to-rehearsal secret & TLS parity, absence of `prevent_destroy`/`early_renewal_hours`/`INNGEST_TLS_CA`, Phase-B plan-shape no-ops, and capture disambiguation (positive, mixed-batch, forgery, fail-closed, `jq` fault injection, post-reboot strictness) with exact anti-vacuity `MIN` floors.

**Cut List:**
- Editing `scripts/inngest-provision-plan-shape.sh` -> **CUT** (existing regex `^[a-z0-9_]+\.rehearsal(_[a-z0-9_]+)?(\[[0-9]+\])?$` already admits all 4 new resources in `additive` and `nic-attach`; only `tests/scripts/test-inngest-provision-plan-shape.sh` fixtures update).
- Editing `apps/web-platform/infra/vector.toml` (`since_now = true` or `.dt`) -> **CUT** (CTO Item 2D disqualified: mutates prod early-boot log backfill across all hosts, requires bootstrap image mint + pin bump + host replace, and still misses Phase-B pre-convergence retries).
- Editing `apps/web-platform/infra/cloud-init-inngest.yml` to skip `soleur-inngest-tls.service` on rehearsal -> **CUT** (CTO Item 1C disqualified: violates ADR-279 and touches near-cap prod `user_data`).
- Editing `apps/web-platform/infra/betterstack-logs-alerts.tf` to filter out `soleur-inngest-rehearsal-*` -> **CUT** (COO P1: avoid touching prod alert rules + probe rev bump; document guaranteed 1x transient self-resolving email in runbooks instead).
- Timestamp-based `__REALTIME_TIMESTAMP` filtering (`< --since` or `<= bootstrap_done_ts`) -> **CUT** (CTO Item 2B/2C rejected: `< --since` breaks on in-flight/pre-convergence retries and `--window`-only runs; `<= bootstrap_done_ts` introduces cross-clock skew between host µs and Better Stack receive-time `dt` for a post-latch tail already guarded `|| true` and re-checked in `post-reboot`).
- Cross-file `cloud-init-inngest.yml` boot-isolation allowlist scraper in `inngest-provision-rehearsal.test.sh` -> **CUT** (Simplicity #2: `inngest-host.test.sh` already pins `INNGEST_TLS_{KEY,CERT}` against the allowlist; superseded by exact parent-to-rehearsal secret parity).
- Extra negative `nic-attach` cases in `test-inngest-provision-plan-shape.sh` -> **CUT** (Simplicity #3: `m-update.json` and `m-hostreplace.json` already exercise the resource-agnostic `changes` loop in unmodified `plan-shape.sh`).

### Consolidated Local Research, Rulings & Institutional Learnings

- **CTO Technical Rulings (2026-12-24, persisted in `decision-challenges.md`):**
  - **Item 1 (Option 1A):** Ephemeral `tls_private_key.rehearsal_tls` + `tls_self_signed_cert.rehearsal_tls` + `doppler_secret.rehearsal_tls_{key,cert}` in `rehearsal.tf` (ECDSA P-256, `common_name = "soleur-inngest-link"`, `organization = "Soleur"`, `ip_addresses = [local.rehearsal_private_ip]`, `validity_period_hours = 87600`, `is_ca_certificate = false`, `allowed_uses = ["digital_signature", "key_encipherment", "server_auth"]`, no `prevent_destroy`, no `early_renewal_hours`, no `INNGEST_TLS_CA`, added to `hcloud_server.rehearsal` `depends_on`, unreferenced from `rehearsal_user_data_plain`).
  - **Item 2 + Item 2-r (`amended`):** Option 2A-amended (Phase-B-only strict own-field single-pass `jq -Rr --` partition with `// null` total inner parser, `SOLEUR_INNGEST_BOOT_STAGE` exclusion, `\A...\z` Oniguruma anchor + ASCII escape control/Unicode-separator guard `[\x{00}-\x{1f}\x{7f}\x{2028}\x{2029}]`, `has("JOB_RESULT") | not` or `"failed"`, raw-line `Failed to start[[:space:]]` count `== 1` and `\\"UNIT\\"` count `<= 1`, plus main-shell `jq` and `LC_ALL=C sed` rc checks). Empirically verified 26/26 on `jq-1.8.2`.
- **Applicable learnings (`knowledge-base/project/learnings/`):**
  - `test-failures/2026-12-24-inngest-phase-a-systemd-control-deadlock-and-json-dumps-separators.md` — pass `separators=(",", ":")` to `json.dumps` and assert `f'"host":"{host}"' in raw` in fixture round-trip guards.
  - `2026-09-24-my-test-stub-was-bypassed-by-env-and-my-harness-verified-the-first-definition.md` (`#8759`) & `2026-10-09-i-carried-a-measured-dt-claim-from-one-emitter-onto-another.md` — `dt` = ingest time is measured on the Vector source specifically.
  - `bug-fixes/2026-10-11-conditioning-a-unit-also-conditions-every-detector-wired-to-its-failures.md` (`#9962`) — narrowing a detector must preserve fail-loud detection for all sibling units and document bounded residuals.
  - `workflow-issues/2026-10-12-a-text-grep-over-a-grammar-is-never-closed.md` (`#9963`) & `2026-07-18-betterstack-followthrough-probe-must-field-isolate-syslog-identifier.md` — parse structured JSON fields via total `jq` decode and pair every exclusion with positive + negative discrimination witnesses.
  - `2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md`, `security-issues/2026-12-12-jq-floor-float-serialization-doppler-only-secrets-and-heredoc-scanners.md`, and `test-failures/2026-07-18-pipefail-grep-q-early-match-sigpipe-flakes-drift-guards.md` — keep literal `MIN=` directly above standalone `if`, avoid raw heredoc tags in comments/labels, never pipe producers into `grep -q` under `set -uo pipefail`, and run `scripts/guard-vacuity-floor.test.sh` + `.claude/hooks/grep-q-pipe-guard.test.sh` directly.

## Problem Statement / Motivation

PR #14633 resolved the Phase-A `systemd_path_check` deadlock observed in live Ubuntu 26.04 rehearsal run `51547599490`, unblocking `cap_a`. However, two verified latent blockers remain that will immediately fail the next live (`dry_run=false`) `inngest-provision-rehearsal.yml` run in `cap_b` (and `cap_c`), gating the `#13777` Ubuntu 26.04 LTS cattle host upgrade under Epic `#13780`:

1. `rehearsal.tf` omits `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT` from `rehearsal_<runid>`, causing `soleur-inngest-tls.service` (`ExecStartPre=+/usr/local/bin/soleur-inngest-tls fetch`, `RestartSec=15`) to fail continuously and emit `Failed to start soleur-inngest-tls.service` (`PRIORITY=3`, `SYSLOG_IDENTIFIER=systemd`), tripping `count_inngest_failed` in both `cap_b` and `cap_c`.
2. `soleur-inngest-provision.service` (`Type=oneshot`, `Restart=on-failure`) intentionally exits `1` during Phase A (and any pre-convergence retry finishing after `phase-b-since.txt`), logging `Failed to start soleur-inngest-provision.service`. When `vector.service` starts in Phase B, Vector backfills `/var/log/journal` with Better Stack ingest-time `dt > phase-b-since.txt`, colliding with `count_inngest_failed`'s `Failed to start (inngest|vector|soleur-inngest)` regex in `cap_b`.

## Proposed Solution

### 1. Rehearsal Terraform TLS Material (`apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` & `variables.tf`)

Per **CTO Item 1 (Option 1A)**:

- Add four `.rehearsal`-scoped resources to `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` (full-line `#` comments only — never trailing inline `#` comments mentioning prod addresses):
  ```hcl
  resource "tls_private_key" "rehearsal_tls" {
    algorithm   = "ECDSA"
    ecdsa_curve = "P256"
  }

  resource "tls_self_signed_cert" "rehearsal_tls" {
    private_key_pem = tls_private_key.rehearsal_tls.private_key_pem

    subject {
      common_name  = "soleur-inngest-link"
      organization = "Soleur"
    }

    ip_addresses          = [local.rehearsal_private_ip]
    validity_period_hours = 87600
    is_ca_certificate     = false

    allowed_uses = [
      "digital_signature",
      "key_encipherment",
      "server_auth",
    ]
  }

  resource "doppler_secret" "rehearsal_tls_key" {
    project    = doppler_environment.rehearsal.project
    config     = doppler_environment.rehearsal.slug
    name       = "INNGEST_TLS_KEY"
    value      = tls_private_key.rehearsal_tls.private_key_pem
    visibility = "masked"
  }

  resource "doppler_secret" "rehearsal_tls_cert" {
    project    = doppler_environment.rehearsal.project
    config     = doppler_environment.rehearsal.slug
    name       = "INNGEST_TLS_CERT"
    value      = tls_self_signed_cert.rehearsal_tls.cert_pem
    visibility = "masked"
  }
  ```
- **Omit** `prevent_destroy` (teardown must destroy cleanly), `early_renewal_hours` (prevents Phase-B `plan_b` replace drift), and any `INNGEST_TLS_CA` resource (never write `soleur/prd`). Do **not** reference any of the 4 TLS resources from `rehearsal_user_data_plain`.
- Add `doppler_secret.rehearsal_tls_key` and `doppler_secret.rehearsal_tls_cert` to `hcloud_server.rehearsal`'s `depends_on` list (`rehearsal.tf:292-299`).
- Update stale "five secrets" comments in `rehearsal.tf` (`:133`, `:153`) to **eight secrets**, and update `variables.tf:15` to reference "the throwaway scratch secrets declared in `rehearsal.tf`" (avoiding duplicated hardcoded counts across files).

### 2. Phase-B `soleur-inngest-provision.service` Retry Disambiguation (`scripts/followthroughs/inngest-provision-rehearsal-capture.sh`)

Per **CTO Item 2 + Item 2-r (`amended`) + Security Sentinel HIGH-1/MEDIUM-1**:

- Inside `inngest_failed_check`, when invoked with mode argument `phase-b-exempt-provision` (called **only** by the `phase-b)` case arm; `phase-a)` stays `violation-only` and `post-reboot)` stays completely strict with zero exclusion), run a **single-pass** `jq -Rr --` partition emitting `"E"` for exempted rows and `"K:" + .` for retained rows:
  ```jq
  def inner: (try (fromjson | objects | .raw | strings | fromjson | objects) catch null) // null;
  def is_prov_retry:
    (contains("SOLEUR_INNGEST_BOOT_STAGE") | not)
    and (([scan("Failed to start[[:space:]]")] | length) == 1)
    and (([scan("\\\\\"UNIT\\\\\"")] | length) <= 1)
    and (inner as $r | if $r == null then false else
      ($r.SYSLOG_IDENTIFIER == "systemd")
      and ($r.UNIT == "soleur-inngest-provision.service")
      and ((($r | has("JOB_RESULT")) | not) or $r.JOB_RESULT == "failed")
      and (($r.message | type) == "string")
      and (($r.message | test("[\\x{00}-\\x{1f}\\x{7f}\\x{2028}\\x{2029}]")) | not)
      and ($r.message | test("\\AFailed to start soleur-inngest-provision\\.service(\\.| - [^\\x{00}-\\x{1f}\\x{7f}\\x{2028}\\x{2029}]*)?\\z"))
    end);
  if is_prov_retry then "E" else "K:" + . end
  ```
- **Why each clause is load-bearing (verified empirically 26/26 on `jq-1.8.2`):**
  - `// null` makes `inner` strictly total (`objects`/`strings` emit `empty` on JSON arrays/strings/null, so without `// null` non-object JSON rows evaporate fail-open).
  - `contains("SOLEUR_INNGEST_BOOT_STAGE") | not` keeps `n_prov_exempt` aligned with `count_inngest_failed`.
  - `([scan("Failed to start[[:space:]]")] | length) == 1` and `([scan("\\\\\"UNIT\\\\\"")] | length) <= 1` on the raw line `.` close inner sibling-field (`MESSAGE`), outer sibling-field (`extra`), dual-message (single- or double-space), and duplicate-`"UNIT"`-key smuggling.
  - `((($r | has("JOB_RESULT")) | not) or $r.JOB_RESULT == "failed")` rejects explicit JSON `null`, `"timeout"`, `"done"`, and `""` while accepting absent `JOB_RESULT` or `"failed"`.
  - `\x{00}-\x{1f}\x{7f}\x{2028}\x{2029}` (ASCII escape notation per `cq-regex-unicode-separators-escape-only`) + `\A...\z` Oniguruma anchoring accept `"Failed to start soleur-inngest-provision.service - Provision inngest host (#8562)."`, `"Failed to start soleur-inngest-provision.service."`, and `"Failed to start soleur-inngest-provision.service"` while rejecting LF, CR, U+2028/U+2029, prefix garbage, `soleur-inngest-provision.timer`, `soleur-inngest-provision.service/vector.service`, and `soleur-inngest-provision.service..`.
- **Fail-closed execution under `set -uo pipefail` (no `-e`):**
  - Execute BOTH `jq` and `LC_ALL=C sed` in the main shell (strictly ABOVE the single `>> "$OUT"` write so `inngest-provision-rehearsal.test.sh`'s write-on-PASS position guard passes; never hidden inside a `$(...)` subshell where `exit 2` cannot terminate the parent):
    ```bash
    if ! tagged="$(printf '%s\n' "$1" | jq -Rr -- "$PROV_EXEMPT_JQ")"; then
      echo "TRANSIENT: phase-b provision-retry partition failed (jq error)." >&2
      exit 2
    fi
    if ! rows="$(printf '%s\n' "$tagged" | LC_ALL=C sed -n 's/^K://p')"; then
      echo "TRANSIENT: phase-b provision-retry strip failed (sed error)." >&2
      exit 2
    fi
    n_prov_exempt="$(printf '%s\n' "$tagged" | grep -cxF 'E' || true)"
    ```
  - Any non-JSON line, malformed JSON, non-object JSON array/string, missing `.UNIT`, non-`systemd` identifier, or non-matching `.message` emits `"K:" + .` and passes through to `count_inngest_failed "$rows"` (fail-closed toward `VIOLATION`).
- **Preserve stdout contract:**
  - When `n_prov_exempt > 0`, emit `note "info: exempted ${n_prov_exempt} Phase-B 'Failed to start soleur-inngest-provision.service' retry row(s) (expected forced-race Phase-A backfill / pre-convergence retries; other tracked units and post-reboot stay strict, #14638)"`.
  - When `n_inngest_failed == 0`, keep the exact line `ok "zero 'Failed to start' journal rows for tracked units"` unchanged so `assert_wait_before_zero_failed_pass` (`capture.test.sh:117-124`) continues to pass verbatim.
  - Update the stale `#14638` residual comments in `phase-a)` and `phase-b)` to document the implemented behavior with symbol anchors.

### 3. Drift Guards, Plan-Shape Tests, Capture Tests, & Runbooks

- **`apps/web-platform/infra/inngest-provision-rehearsal.test.sh`:**
  - Use a brace-depth-aware Python HCL extractor stripping `#`, `//`, and `/* ... */` comments (so nested `subject {}` and `lifecycle {}` blocks in `inngest-tls.tf` and `rehearsal.tf` parse cleanly) to pin:
    - non-empty extraction of `rehearsal_user_data_plain` (between `rehearsal_user_data_plain =` and `rehearsal_user_data_b64gz =`), `hcloud_server.rehearsal` `depends_on`, `parent_unconditional` (`>= 7`), and `rehearsal_secrets` (`== 8`) before running assertions,
    - `tls_private_key.rehearsal_tls` (`algorithm`, `ecdsa_curve`) and `tls_self_signed_cert.rehearsal_tls` (`is_ca_certificate`, `validity_period_hours`) match `apps/web-platform/infra/inngest-tls.tf` (parent-to-rehearsal parity),
    - key-to-cert wiring: `tls_self_signed_cert.rehearsal_tls` binds `private_key_pem = tls_private_key.rehearsal_tls.private_key_pem`, `ip_addresses = [local.rehearsal_private_ip]`, and `"server_auth"`; `doppler_secret.rehearsal_tls_key` (`INNGEST_TLS_KEY`, masked) binds `value = tls_private_key.rehearsal_tls.private_key_pem`; `doppler_secret.rehearsal_tls_cert` (`INNGEST_TLS_CERT`, masked) binds `value = tls_self_signed_cert.rehearsal_tls.cert_pem`,
    - **every** `resource "doppler_secret"` AND `resource "doppler_service_token"` block in `rehearsal.tf` binds `project = doppler_environment.rehearsal.project` and `config = doppler_environment.rehearsal.slug`, and every `doppler_secret.<label>` exact token appears in `hcloud_server.rehearsal` `depends_on`,
    - **parent-to-rehearsal secret parity** across `apps/web-platform/infra/*.tf` (matching all 3 spellings `doppler_project.inngest.name`, `doppler_environment.inngest_prd.project`, `"soleur-inngest"`): every `count`/`for_each`-gated secret targeting `soleur-inngest` belongs to the closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}`, and exact set equality holds: `rehearsal_secret_names == parent_unconditional | {"INNGEST_DIAGNOSTIC_BOOT"}`,
    - `INNGEST_TLS_CA`, `prevent_destroy`, and `early_renewal_hours` are all absent from comment-stripped rehearsal HCL,
    - `rehearsal_user_data_plain` does not reference `rehearsal_tls`.
  - Bump `MIN=` (directly above `if (( cases < MIN )); then`, zero intervening comments) to the exact new assertion count.
- **`tests/scripts/test-inngest-provision-plan-shape.sh`:**
  - Update `ADDITIVE_OK` (`:70-81`) to include `random_password.rehearsal_luks:create`, `doppler_secret.rehearsal_luks_key:create`, `tls_private_key.rehearsal_tls:create`, `tls_self_signed_cert.rehearsal_tls:create`, `doppler_secret.rehearsal_tls_key:create`, and `doppler_secret.rehearsal_tls_cert:create`, and add the 4 TLS `:no-op` addresses to both `phaseB.json` and `phaseB-reads.json` (retaining existing `m-update.json`/`m-hostreplace.json` and `MIN_CASES=20`).
- **`scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`:**
  - Add a reusable compact-JSON fixture helper writing via Python `open(path, "w")` inside a heredoc (zero shell `>`/`>>` redirects on positional `$1`, preserving `fixture-relative-assert.baseline.txt` exact `SITES=2`, centralizing `json.dumps(..., separators=(",", ":"))` and asserting `f'"host":"{host}"' in raw` on every row).
  - Include `bootstrap-done` + `$CTRL_ROW` in every new Phase-B FAIL fixture (and `stage=bs-token-restaged` + `$CTRL_ROW` in the `post-reboot` FAIL fixture) so any broken guard flips `rc=1 -> rc=0` (single-cause control).
  - Add Phase-B & post-reboot disambiguation arms (each forgery in its own invocation):
    1. `phase-b PASS` with 2 valid `Failed to start soleur-inngest-provision.service` rows (one with `JOB_RESULT:"failed"` + ` - Provision inngest host (#8562).`, one without `JOB_RESULT` + trailing `.`) + 1 `doppler` webhook quote row + `bootstrap-done` + `$CTRL_ROW`; assert `info: exempted 2` (not 3!) and `PASS: zero 'Failed to start'`.
    2. `phase-b PASS` standalone `SYSLOG_IDENTIFIER="doppler"` quote row + `bootstrap-done` + `$CTRL_ROW`; assert `rc=0` and zero `info: exempted` line.
    3. `phase-b FAIL` mixed-batch (`soleur-inngest-provision.service` + `soleur-inngest-tls.service`) and prefix look-alike (`soleur-inngest-provision.timer`).
    4. `phase-b FAIL` clause-killing & forgery arms (each separate): missing/non-`"systemd"` `SYSLOG_IDENTIFIER` with `UNIT=provision`, `JOB_RESULT="timeout"`, `JOB_RESULT: null`, mixed-field A (`UNIT=provision`, `message=tls`), mixed-field B (`UNIT=tls`, `message=provision`), prefix garbage (`ALERT ...; Failed to start soleur-inngest-provision.service.`), U+2028/U+2029 control chars, inner sibling `MESSAGE` & outer sibling `extra` & duplicate `UNIT` key smuggling, multi-line LF & CR dual-message, single-line & double-space dual-message, slash-smuggle (`soleur-inngest-provision.service/vector.service`), non-JSON plain-text `systemd[1]: Failed to start soleur-inngest-provision.service`, and non-object compact JSON array-of-object `.raw` (`[{"host":"<HOST>","SYSLOG_IDENTIFIER":"systemd","message":"Failed to start soleur-inngest-tls.service"}]`).
    5. `phase-b TRANSIENT (rc=2)` `PATH`-shimmed `jq` fault-injection arm (resolving `REAL_JQ="$(command -v jq)"`, creating `$TMP/jq-fault-bin/jq` failing `exit 3` + touching `$TMP/jq-fault.hit` only when `"$*" == *"soleur-inngest-provision.service"*`, driven with `bootstrap-done` + `$CTRL_ROW` + `Failed to start soleur-inngest-tls.service`, asserting `rc=2`, `[[ -f "$TMP/jq-fault.hit" ]]`, `anchor: source is answering`, `systemd-path control row observed`, `TRANSIENT: phase-b provision-retry partition failed`, and empty `$TMP/ev.env`).
    6. `post-reboot FAIL` on the exact same `Failed to start soleur-inngest-provision.service` JSON row shape that passed Arm 1 (with `stage=bs-token-restaged` + `$CTRL_ROW`).
    7. Keep existing `phase-a FAIL` arm (`:387-394`) intact and green.
  - Keep zero `| grep -q`, zero raw heredoc tags in comments/labels, and bump `MIN=` directly above `if (( passes + fails < MIN )); then` to the exact new total.
- **Runbooks (`knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md` & `monitor-send-failed-alert.md`):**
  - Update `inngest-provision-rehearsal.md`: replace stale "five secrets" wording with reference to the throwaway scratch secrets declared in `rehearsal.tf` (noting `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT`), document `phase-b` exemption for intentional `soleur-inngest-provision.service` retries (while `post-reboot` and other units remain strict), and add both a scope note and a Failure-table row explaining the guaranteed 1x transient self-resolving `soleur-monitor-send-failed-prd` email (`SOLEUR_INNGEST_TLS_REFUSED reason=listener_down`, `host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`, auto-resolves after `recovery_period = 600`s).
  - Update `monitor-send-failed-alert.md` under the `SOLEUR_INNGEST_TLS_REFUSED` decode row with a 1-sentence note pointing out that `host=soleur-inngest-rehearsal-<run_id>` during an active rehearsal run is expected Phase-A backfill noise (`listener_down` while private NIC is absent) that self-resolves after Phase-B NIC attach.

## Files to Edit

- `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` — add `tls_private_key.rehearsal_tls`, `tls_self_signed_cert.rehearsal_tls`, `doppler_secret.rehearsal_tls_key`, `doppler_secret.rehearsal_tls_cert`; add both secrets to `hcloud_server.rehearsal` `depends_on`; update stale "five secrets" comments to eight.
- `apps/web-platform/infra/inngest-provision-rehearsal/variables.tf` — update stale "five throwaway secrets" description to reference the scratch secrets declared in `rehearsal.tf`.
- `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` — add brace-depth-aware Python HCL drift guards for rehearsal TLS resources, key-to-cert wiring, whole-set `doppler_secret` + `doppler_service_token` environment binding & `depends_on`, parent-to-rehearsal secret & TLS attribute parity with `inngest-tls.tf` / `apps/web-platform/infra/*.tf` (closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}`), absence of `prevent_destroy`/`early_renewal_hours`/`INNGEST_TLS_CA`, and non-empty extraction before `user_data` non-coupling; bump `MIN`.
- `tests/scripts/test-inngest-provision-plan-shape.sh` — update `ADDITIVE_OK`, `phaseB.json`, and `phaseB-reads.json` fixtures with LUKS + TLS resources.
- `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` — add single-pass fail-closed field-true `jq -Rr --` Phase-B exemption for `soleur-inngest-provision.service` retries (total `// null` parser, `SOLEUR_INNGEST_BOOT_STAGE` exclusion, `\A...\z` + `[\x{00}-\x{1f}\x{7f}\x{2028}\x{2029}]` guard, raw-line single `Failed to start` + `<=1` `UNIT` check, `has("JOB_RESULT")`, main-shell `jq` and `LC_ALL=C sed` rc checks) with `info: exempted <N>` reporting; preserve `PASS: zero 'Failed to start'`, `phase-a` violation-only, and `post-reboot` strictness; update `#14638` comments.
- `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` — add Python-based compact-JSON fixture helper (`separators=(",", ":")` + `f'"host":"{host}"' in raw`, zero shell redirects on `$1`), positive + doppler-quote arms, mixed-batch (`provision+tls`), prefix look-alike, all clause-killing/forgery/smuggling/U+2028/non-JSON/array-of-object `.raw` arms, non-vacuous `PATH`-shimmed `jq` fault-injection arm, and `post-reboot` strictness arm; bump `MIN`.
- `knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md` — replace stale "five secrets" wording, document Phase-B retry disambiguation semantics, and add scope note + Failure-table row for guaranteed transient `SOLEUR_INNGEST_TLS_REFUSED` alert.
- `knowledge-base/engineering/operations/runbooks/monitor-send-failed-alert.md` — add 1-sentence rehearsal-host triage note under `SOLEUR_INNGEST_TLS_REFUSED`.

## Files to Create

None (excluding planning/spec artifacts under `knowledge-base/project/`).

## Open Code-Review Overlap

None — `gh issue list --label code-review --state open --limit 200` returned zero open issues referencing `rehearsal.tf`, `inngest-provision-rehearsal.test.sh`, `inngest-provision-plan-shape.sh`, `test-inngest-provision-plan-shape.sh`, `inngest-provision-rehearsal-capture.sh`, `inngest-provision-rehearsal-capture.test.sh`, or `inngest-provision-rehearsal.md` (verified 2026-12-24).

## Infrastructure (IaC)

### Terraform changes

- **Existing Terraform root:** `apps/web-platform/infra/inngest-provision-rehearsal/` (R2 remote backend `soleur-terraform-state`, key `web-platform/inngest-provision-rehearsal/terraform.tfstate`).
- **New resources in `rehearsal.tf`:** `tls_private_key.rehearsal_tls`, `tls_self_signed_cert.rehearsal_tls`, `doppler_secret.rehearsal_tls_key` (`INNGEST_TLS_KEY`), `doppler_secret.rehearsal_tls_cert` (`INNGEST_TLS_CERT`), plus `depends_on` edges on `hcloud_server.rehearsal`.
- **Required providers + version pins:** Uses existing `hashicorp/tls` (`~> 4.0`, locked `4.4.1` in `.terraform.lock.hcl:46-65`) and `DopplerHQ/doppler` (`~> 1.21`, locked `1.22.0`). Zero new providers, zero lockfile changes.
- **Sensitive variables:** Zero new Terraform variables; reuses existing `doppler_token_tf` (delivered by `.github/actions/infra-credentials` with `doppler-token-tf: true`). Key material is provider-minted (`tls_private_key`) per `hr-tf-variable-no-operator-mint-default`.

### Apply path

- **Chosen path:** Cloud-init-only ephemeral rehearsal via `.github/workflows/inngest-provision-rehearsal.yml` (`dry_run=true` plan validation first, then `dry_run=false` Phase A -> Phase B -> reboot -> `always()` teardown destroy). Zero impact on running production hosts (`hcloud_server.inngest` is in a separate Terraform state file and `apply-web-platform-infra.yml` excludes `!apps/web-platform/infra/inngest-provision-rehearsal/**`). Expected production downtime: **0s**.

### Host fan-out

- Not applicable — this change introduces zero `terraform_data` SSH provisioners and touches no production host root (`apps/web-platform/infra/server.tf`, `inngest-host.tf`, `web-*.tf` are untouched).

### Distinctness / drift safeguards

- Non-inheriting `doppler_environment.rehearsal` (`rehearsal_<runid>`) guarantees zero read/write overlap with `soleur-inngest/prd` and zero writes to `soleur/prd` (the workflow passes only `ZOT_PULL_TOKEN` from `soleur/prd` and write-only `BETTERSTACK_LOGS_TOKEN` from `soleur/prd_terraform` as inputs for real registry pull and telemetry).
- No `lifecycle.ignore_changes`, no `prevent_destroy`, and no `early_renewal_hours` anywhere in the rehearsal root — Phase B plans zero drift on all 4 TLS resources, and `always()` teardown destroys every resource cleanly (verified by Hetzner + Doppler API orphan assertions).
- State storage: ephemeral private key lands in encrypted R2 bucket `soleur-terraform-state` (`web-platform/inngest-provision-rehearsal/terraform.tfstate`) for the ~60-90 min lifetime of the run until `terraform destroy` clears it.

### Vendor-tier reality check

- Doppler Free Developer plan supports ephemeral environments (`rehearsal_<runid>`) and 8 masked secrets with no tier gate; Hetzner Cloud `cpx22` in `hel1` (~€0.05 per live run) has no new tier dependency; `hashicorp/tls` runs purely locally inside Terraform.

## Technical Considerations

### Precedent-Diff Gate (Deepen-Plan §4.4)

#### Precedent 1 — Rehearsal TLS Resources vs `apps/web-platform/infra/inngest-tls.tf`

| Dimension | `inngest-tls.tf` (Production) | Proposed `rehearsal.tf` | Divergence Rationale |
|---|---|---|---|
| Addresses | `*.inngest_link`, `doppler_secret.inngest_tls_{key,cert,ca,link_tls}` | `*.rehearsal_tls`, `doppler_secret.rehearsal_tls_{key,cert}` | Required by `.rehearsal(_[a-z0-9_]+)?` addressing contract |
| Key / Cert crypto & TTL | ECDSA P-256, `soleur-inngest-link` / `Soleur`, `87600`h, `CA:FALSE`, `server_auth`, no `early_renewal_hours` | Identical | Exact runtime parity for `soleur-inngest-tls fetch` + 90-day health check |
| SAN `ip_addresses` | `[local.inngest_private_ip]` (`10.0.1.40`) | `[local.rehearsal_private_ip]` (`10.0.1.60`) | Rehearsal host private IP (avoids prod `.40` collision) |
| `prevent_destroy` | Set on key and cert | Omitted | Throwaway root must destroy cleanly in `always()` teardown |
| Doppler target | `soleur-inngest/prd` + `soleur/prd` (`INNGEST_TLS_CA`, `INNGEST_LINK_TLS`) | `doppler_environment.rehearsal` (`rehearsal_<runid>`) only | Never write `soleur/prd`; no web client dials `10.0.1.60:8443` |
| `hcloud_server` edge | No `user_data` ref, no `depends_on` | No `user_data` ref; added to `hcloud_server.rehearsal` `depends_on` | Phase A births secrets + host in one apply; keeps `user_data` drift-free |

#### Precedent 2 — Phase-B `jq -Rr` Exclusion Partition vs `count_systemd_path_control` (`capture.sh:394-408`)

| Dimension | `count_systemd_path_control` (Positive control) | Proposed `inngest_failed_check` `phase-b-exempt-provision` (Exclusion) | Divergence Rationale |
|---|---|---|---|
| Inner decode totality | `try (fromjson \| .raw \| fromjson \| select(...) \| "1") // empty` | `((try (fromjson \| objects \| .raw \| strings \| fromjson \| objects) catch null) // null)` | `empty` is fail-closed in a positive control (`n=0` -> `WAIT`), but **fail-open** in an exclusion filter; `// null` guarantees non-objects emit `"K:" + .` |
| Tool error handling | `2>/dev/null` + `\|\| true` (`n=0` -> `WAIT`) | Main-shell `if ! tagged="$(... jq -Rr -- ...)"` AND `if ! rows="$(... LC_ALL=C sed -n 's/^K://p')"` -> `exit 2` (`TRANSIENT`) | Swallowing `jq` or `sed` failures in an exclusion filter empties `$rows` -> false-PASS |
| Predicates | `SYSLOG_IDENTIFIER == "systemd"` + marker | `SYSLOG_IDENTIFIER == "systemd"` + `UNIT == "soleur-inngest-provision.service"` + `has("JOB_RESULT") \| not` or `"failed"` + `\A...\z` ASCII-escaped message + raw-line single `Failed to start` & `<=1` `UNIT` + `BOOT_STAGE` exclusion | Closes mixed-field, U+2028/U+2029, sibling-field, duplicate-`UNIT`, prefix, and multi-line forgeries |

### Operational & Bounded Residuals

- **Guaranteed transient Phase-A `SOLEUR_INNGEST_TLS_REFUSED` alert (SpecFlow + COO finding):** `cloud-init-inngest.yml:2941-2949` runs `soleur-inngest-nic-wait` for 150s before `systemctl enable --now soleur-inngest-tls-health.timer` (`OnBootSec=2min` at `:501-508`, already elapsed -> immediate fire), logging `PRIORITY=2` `SOLEUR_INNGEST_TLS_REFUSED reason=listener_down` while `10.0.1.60` is absent. Vector backfills those rows in Phase B with `host_name=soleur-inngest-prd` and `host=soleur-inngest-rehearsal-<run_id>`, firing one transient `soleur-monitor-send-failed-prd` email (`betterstack-logs-alerts.tf:81-91,137`) that auto-resolves after `recovery_period = 600`s. Documented in both runbooks so triage immediately recognizes rehearsal backfill without modifying prod alert SQL.
- **Bounded `LIMIT 2000` observation:** `soleur-inngest-tls.service` restarts every 15s during Phase A (~300 rows over a 10m Phase A, well below `HOST_SQL`'s `ORDER BY dt DESC LIMIT 2000`, which keeps the newest recovery/control rows).
- **Post-`bootstrap-done` tail residual (CTO Item 2 / 2-r Dissent):** An abnormal kill inside the ~34s `|| true`-guarded tail after `bootstrap-done` (`cloud-init-inngest.yml:1648-1694`) would be counted in `info:` during `cap_b`; accepted because `$LATCH` and `bootstrap-done` have already committed (`:1635-1640`), `settle` drains 90s, and `post-reboot` enforces strict zero-failure and zero-provision checks.
- **NFR register assessment:** No production latency, availability, data-retention, or customer security boundary NFR changes; the fix unblocks Ubuntu 26.04 rehearsal verification supporting NFR-026 / PQC migration (`#13777`, `#13780`).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing directly — this change touches only the throwaway rehearsal Terraform root (`soleur-inngest-rehearsal-*`), rehearsal CI evidence capture script, unit tests, and internal operations runbooks; production `soleur-inngest` and user traffic are untouched. The worst broken outcome is `inngest-provision-rehearsal.yml` failing Phase B/teardown (blocking `#13777` Ubuntu 26.04 verification) or silently passing a broken rehearsal unit.
- **If this leaks, the user's [data / workflow / money] is exposed via:** no user data or production scheduler secret is exposed — the rehearsal Terraform root and non-inheriting `rehearsal_<runid>` Doppler environment never read `soleur-inngest/prd` and never write `soleur/prd` (the workflow passes only `ZOT_PULL_TOKEN` from `soleur/prd` and write-only `BETTERSTACK_LOGS_TOKEN` from `soleur/prd_terraform` for real pull/telemetry), the ephemeral self-signed cert for `10.0.1.60` is never trusted by `soleur/prd`, and the capture script enforces `^soleur-inngest-rehearsal-[A-Za-z0-9._-]+$` plus xtrace refusal.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** purely internal throwaway rehearsal infrastructure and CI capture harness; never serves user traffic, keeps zero production managed-resource or state references (confined to read-only `data.hcloud_network.private`), never reads `soleur-inngest/prd` or writes `soleur/prd`, and is destroyed on every run.
- *Scope-out override:* `threshold: none, reason: apps/web-platform/infra/inngest-provision-rehearsal/ is an isolated throwaway rehearsal Terraform root with its own R2 state key and non-inheriting Doppler environment that cannot manage production hosts or access user data.`

## Observability

```yaml
liveness_signal:
  what: Rehearsal workflow run conclusion (inngest-provision-rehearsal.yml) and per-phase capture verdict sentinel (INNGEST_PROVISION_CAPTURE_VERDICT=0 across cap_a, cap_b, cap_c) with SOLEUR_SYSTEMD_JOURNALD_CONTROL own-field verification and Phase-B exempted-retry info line
  cadence: per workflow_dispatch rehearsal run (dry_run=true plan check or dry_run=false live Phase A -> B -> reboot -> teardown)
  alert_target: GitHub Actions workflow run log (::error:: annotations on cap_a/cap_b/cap_c/teardown) and uploaded capture-logs/ artifact; teardown orphan assertions fail the workflow run
  configured_in: scripts/followthroughs/inngest-provision-rehearsal-capture.sh and .github/workflows/inngest-provision-rehearsal.yml (authless live run-status probe at scripts/inngest-provision-rehearsal-probe.sh)

error_reporting:
  destination: GitHub Actions workflow run log + uploaded capture-logs/capture-{a,b,c}.log artifact (Sentry intentionally suppressed on rehearsal hosts via sentry_dsn="" per ADR-279)
  fail_loud: EXIT trap prints INNGEST_PROVISION_CAPTURE_VERDICT=<0|1|2|64|78>; VIOLATION lines name exact count_inngest_failed hits; jq and sed partition errors exit 2 (TRANSIENT) loudly to stderr; info line prints exact exempted Phase-B provision retry count

failure_modes:
  - mode: rehearsal.tf omits INNGEST_TLS_KEY/INNGEST_TLS_CERT, sets prevent_destroy/early_renewal_hours, or targets soleur/prd
    detection: CI workflow run log (Layer 6) — apps/web-platform/infra/inngest-provision-rehearsal.test.sh drift guards and terraform validate in infra-validation.yml fail pre-merge; plan-shape guard rejects Phase-B drift in workflow run log
    alert_route: CI workflow run log (infra-validation required check) and inngest-provision-rehearsal.yml ::error:: step exit
  - mode: Phase-B capture exemption hides a non-provision unit failure (soleur-inngest-tls.service, vector.service, inngest-*) or a mixed-field/multi-line/Unicode/non-JSON/non-object forgery
    detection: CI workflow run log (Layer 6) — scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh mixed-batch, prefix look-alike, forgery, and fail-closed unit arms fail; live cap_b prints VIOLATION and exits 1
    alert_route: CI workflow run log (test required check) and inngest-provision-rehearsal.yml cap_b ::error:: + capture-logs/ artifact
  - mode: Phase-B jq or sed partition fails during live capture
    detection: main-shell exit checks emit TRANSIENT to stderr and exit 2 (Layer 6 workflow run log + capture-logs/capture-b.log) instead of emptying $rows into a false PASS
    alert_route: inngest-provision-rehearsal.yml cap_b ::error:: poll deadline + uploaded capture-logs/capture-b.log artifact
  - mode: soleur-inngest-provision.service fails permanently during Phase B (e.g., zot pull or isolation failure)
    detection: Better Stack source 2457081 via inngest-boot-phone-home.sh + vector journald shipper (Layer 3) receives zero bootstrap-done rows, holding cap_b at TRANSIENT (rc=2) with info exempted-retry count until 15-minute poll deadline
    alert_route: inngest-provision-rehearsal.yml cap_b ::error:: timeout + uploaded capture-logs/capture-b.log artifact
  - mode: soleur-inngest-provision.service fails after reboot (broken latch)
    detection: vector journald shipper (Layer 3) delivers Failed to start soleur-inngest-provision.service into POST_ROWS; post-reboot mode runs inngest_failed_check strictly (zero exemption) and exits 1 (VIOLATION)
    alert_route: inngest-provision-rehearsal.yml cap_c ::error:: + uploaded capture-logs/capture-c.log artifact

logs:
  where: Better Stack Logs source 2457081 (rehearsal host rows via direct-HTTP phone-home and Phase-B Vector journald shipper) and GitHub Actions artifact inngest-provision-rehearsal-evidence-<run_id>-<attempt> (capture-logs/)
  retention: Better Stack source retention + 90-day GitHub Actions artifact retention

discoverability_test:
  # Local sandbox-safe config check (<10ms, zero network); live workflow conclusion is probed post-merge via scripts/inngest-provision-rehearsal-probe.sh (requires GitHub API network egress and only flips to success after post-merge live dispatch).
  command: grep -c '^resource "doppler_secret" "rehearsal_tls_' apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf
  expected_output: "2"
```

## Encryption Posture

```yaml
at_rest:
  - store: hcloud_volume.rehearsal_inngest_luks
    mechanism: luks
    evidence: apps/web-platform/infra/cloud-init-inngest.yml (`cryptsetup luksFormat` / `cryptsetup luksOpen` opened from `doppler_secret.rehearsal_luks_key` in `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf`; already ledgered in scripts/encryption-posture-ledger.json)
    defends_against: offline readout of a seized, detached, or snapshot-imaged rehearsal scratch volume
    does_not_defend: live-host compromise during the ~60-90 minute rehearsal boot or compromise of the rehearsal R2 state / Doppler environment before teardown
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:the rehearsal has not yet run — first real dispatch is post-merge (#9175); mirrors scripts/encryption-posture-ledger.json
  - store: web-platform/inngest-provision-rehearsal/terraform.tfstate (R2 state holding ephemeral tls_private_key.rehearsal_tls until teardown destroy)
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II (server-side AES-256-GCM at rest, https://developers.cloudflare.com/r2/reference/data-security/, retrieved_on 2026-07-24)
    evidence: apps/web-platform/infra/inngest-provision-rehearsal/main.tf (`backend "s3"`, bucket `soleur-terraform-state`, key `web-platform/inngest-provision-rehearsal/terraform.tfstate`)
    defends_against: raw storage media exposure at Cloudflare data centers
    does_not_defend: unauthorized access using leaked R2 credentials (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`) or an interrupted rehearsal whose teardown has not yet cleared state
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:R2 bucket-level encryption is provider-managed with no per-object verification API beyond TLS transport and destroy-time state cleanup

in_transit:
  - connection: rehearsal-host stunnel4 TLS terminator (10.0.1.60:8443 -> 127.0.0.1:8288, throwaway rehearsal only)
    enforced_at: apps/web-platform/infra/cloud-init-inngest.yml (`/etc/soleur/inngest-tls.conf` + `/usr/local/bin/soleur-inngest-tls`) backed by `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` (`tls_private_key.rehearsal_tls`, `tls_self_signed_cert.rehearsal_tls`)
    tls: TLS 1.2+ (`sslVersionMin = TLSv1.2`, `ciphers = ECDHE+AESGCM:ECDHE+CHACHA20`, ECDSA P-256 self-signed leaf SAN `IP:10.0.1.60`, `CA:FALSE`)
    cert_verification: on
    does_not_defend: compromised host root reading tmpfs `/run/soleur-inngest-tls/key.pem` or plaintext traffic on loopback `127.0.0.1:8288`; host-side `soleur-inngest-tls fetch` verifies key/cert pubkey match and >= 24h remaining validity (no web client dials rehearsal `10.0.1.60:8443`, and `tls-health` `openssl s_client` compares served SHA-256 against tmpfs `cert.pem`)
    disclosed_as: not-publicly-claimed
```

## Guard Contract

### Guard 1 — Rehearsal TLS secret, non-prod isolation, and teardown-safety drift guard

**Property.** `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` declares matching throwaway ECDSA P-256 TLS key/cert secrets (`INNGEST_TLS_KEY`, `INNGEST_TLS_CERT`) exclusively inside `doppler_environment.rehearsal`, in parity with parent `doppler_project.inngest` secrets and `inngest-tls.tf`, ordered before `hcloud_server.rehearsal`, uncoupled from `user_data`, and cleanly destroyable without Phase-B plan drift.

**Assembly.** The brace-depth-aware, comment-stripping (`#`, `//`, `/* */`) Python HCL extractor and comment-stripped scan (`$REH_CODE`) in `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` quantifying over every `resource "doppler_secret"`, `resource "doppler_service_token"`, `resource "tls_*"`, `hcloud_server.rehearsal` `depends_on`, and `rehearsal_user_data_plain` in `apps/web-platform/infra/inngest-provision-rehearsal/*.tf`, cross-checked against all `doppler_project.inngest` secrets (closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}`) and `inngest-tls.tf` in `apps/web-platform/infra/*.tf`, paired with `tests/scripts/test-inngest-provision-plan-shape.sh`'s `additive` / `nic-attach` plan JSON fixtures.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `lifecycle { prevent_destroy = true }` to `tls_private_key.rehearsal_tls` or `tls_self_signed_cert.rehearsal_tls` (copy-paste from `inngest-tls.tf`) | RED — `! grep -q 'prevent_destroy'` over comment-stripped rehearsal HCL fails |
| 2 | Add a second `doppler_secret` (e.g. `doppler_secret.rehearsal_tls_ca` targeting `project = "soleur"`, `config = "prd"`) or repoint `doppler_service_token.rehearsal` `config = "prd"` after compliant secrets | RED — whole-set `doppler_secret`/`doppler_service_token` environment-binding check, exact 8-secret parity check, and `INNGEST_TLS_CA` absence check fail |
| 3 | Remove `doppler_secret.rehearsal_tls_cert` from `hcloud_server.rehearsal`'s `depends_on` (precondition holds: secret exists in file, ordering fails) OR wire `doppler_secret.rehearsal_tls_key` to `tls_private_key.rehearsal.private_key_pem` | RED — exact-token whole-set `depends_on` quantification or key-to-cert wiring check fails |
| 4 | Add `early_renewal_hours = 720` to `tls_self_signed_cert.rehearsal_tls` OR add a new unconditional `doppler_secret` to `doppler_project.inngest` in `apps/web-platform/infra/*.tf` without adding it to `rehearsal.tf` | RED — `! grep -q 'early_renewal_hours'` or parent-to-rehearsal secret parity guard fails in `inngest-provision-rehearsal.test.sh` |
| 5 | Harness dispatch-kill: comment out the new TLS guard block in `inngest-provision-rehearsal.test.sh` without lowering `MIN` | RED — anti-vacuity floor `cases < MIN` exits `1` (verified by `scripts/guard-vacuity-floor.test.sh`) |
| 6 | Must-PASS non-canonical input: `phaseB-reads.json` carrying all 4 TLS resources as `:no-op` alongside `data.hcloud_network.private:read` and `hcloud_server_network.rehearsal[0]:create` | PASS — `inngest-provision-plan-shape.sh nic-attach` exits `0` |

**Anchor.** `scripts/guard-vacuity-floor.test.sh` independently mutates `inngest-provision-rehearsal.test.sh`'s `MIN` floor; `.github/workflows/infra-validation.yml` runs `terraform validate` on `apps/web-platform/infra/inngest-provision-rehearsal` and runs both `inngest-provision-rehearsal.test.sh` and `test-inngest-provision-plan-shape.sh` as required CI checks.

### Guard 2 — Phase-B field-true `soleur-inngest-provision.service` retry disambiguation

**Property.** `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` exempts `Failed to start soleur-inngest-provision.service` rows only in `phase-b`, only when own-field parsed JSON and raw-line invariants prove a single genuine `SYSLOG_IDENTIFIER == "systemd"` / `UNIT == "soleur-inngest-provision.service"` failure with no sibling/Unicode/duplicate-key smuggling, while failing closed (`VIOLATION` or `TRANSIENT`) on every other tracked unit, forgery, malformed/non-JSON/non-object row, `jq`/`sed` tool error, or `post-reboot` occurrence.

**Assembly.** The mode dispatch (`phase-a`, `phase-b`, `post-reboot`) and single `inngest_failed_check` / `count_inngest_failed` + Phase-B single-pass `jq -Rr --` / `LC_ALL=C sed` partition in `scripts/followthroughs/inngest-provision-rehearsal-capture.sh`, exercised across every mode, forgery class, and `jq` fault injection through the SQL-faithful `bs-stub.py` seam in `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` with a literal adjacent `MIN` anti-vacuity floor.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace the Phase-B own-field `jq` exemption with text `grep -v 'soleur-inngest-provision'` OR drop any single clause (`SYSLOG_IDENTIFIER`, `JOB_RESULT`, U+2028/U+2029, raw-line `Failed to start` / `UNIT` count) | RED — prefix look-alike (`soleur-inngest-provision.timer`), missing `SYSLOG_IDENTIFIER`, `JOB_RESULT="timeout"`/`null`, U+2028/U+2029, sibling/dup-`UNIT` smuggling, mixed-field, multi-line/double-space, and non-JSON arms false-PASS (`rc=0` instead of `1`) |
| 2 | Apply the Phase-B exemption to `post-reboot` as well (or drop the mode gate) | RED — `post-reboot` `Failed to start soleur-inngest-provision.service` arm (with `stage=bs-token-restaged` + `$CTRL_ROW`) exits `0` instead of `1` |
| 3 | Short-circuit `inngest_failed_check` to `0` whenever `n_prov_exempt > 0` (second-member bypass) OR omit `// null` from the `jq` inner parser | RED — mixed-batch arm (`soleur-inngest-provision.service` + `soleur-inngest-tls.service`) and compact array-of-object `.raw` arm exit `0` instead of `1` |
| 4 | Reword `ok "zero 'Failed to start' journal rows for tracked units"` OR omit the main-shell `jq` rc check | RED — `assert_wait_before_zero_failed_pass` fails on rewording; `PATH`-shimmed `jq` fault-injection arm (seeded with `Failed to start soleur-inngest-tls.service`) exits `0` instead of `2` (`TRANSIENT`) |
| 5 | Harness dispatch-kill: delete any Phase-B forgery or `post-reboot` strictness arm in `inngest-provision-rehearsal-capture.test.sh` without lowering `MIN` | RED — anti-vacuity floor `passes + fails < MIN` exits `1` (verified by `scripts/guard-vacuity-floor.test.sh`) |
| 6 | Must-PASS non-canonical input: `phase-b` fixture with 2 valid `soleur-inngest-provision.service` retry rows (one without `JOB_RESULT` + trailing `.`, one with `JOB_RESULT:"failed"` + description), 1 `doppler` webhook row quoting `Failed to start soleur-inngest-provision.service`, `bootstrap-done`, and `$CTRL_ROW` | PASS — exits `0`, prints `info: exempted 2` (not 3) and `PASS: zero 'Failed to start'` |

**Anchor.** `scripts/guard-vacuity-floor.test.sh` mutates `inngest-provision-rehearsal-capture.test.sh`'s `MIN` floor; `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` independently asserts write-on-PASS positioning (`>> "$OUT"` past the last `exit [12]`), terminal sentinel, and 3-arg `parseDateTime64BestEffort`; `plugins/soleur/test/fixture-relative-assert.test.sh` pins exact `SITES=2`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14638] `soleur-inngest-tls.service` missing TLS secrets in `rehearsal.tf` ... `rehearsal.tf` currently seeds only 6 Doppler secrets and omits `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT`" | Proposed Solution §1 (`rehearsal.tf` 4 TLS resources + `depends_on`) / AC1 | mapped |
| 2 | "[issue #14638] Intentional Phase-A `soleur-inngest-provision.service` retries colliding with `count_inngest_failed` on Phase-B journal backfill ... (and on any retry finishing after `phase-b-since.txt`)" | Proposed Solution §2 (`inngest-provision-rehearsal-capture.sh` Phase-B field-true `jq` disambiguation) / AC2 | mapped |
| 3 | "[brief] Scope covers `rehearsal.tf`, `scripts/inngest-provision-plan-shape.sh` (if affected), `scripts/followthroughs/inngest-provision-rehearsal-capture.sh`, and their unit tests (plus any related infra test pinning Doppler secret counts or plan shape)." | Proposed Solution §1–§3 (`rehearsal.tf`, `variables.tf`, `inngest-provision-rehearsal.test.sh`, `test-inngest-provision-plan-shape.sh`, `inngest-provision-rehearsal-capture.{sh,test.sh}`); `scripts/inngest-provision-plan-shape.sh` verified unaffected (Cut List) / AC1–AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` (4 TLS resources + `depends_on` + 8-secret comment update) | "rehearsal.tf currently seeds only 6 Doppler secrets and omits INNGEST_TLS_KEY and INNGEST_TLS_CERT" (ask 1) | asked |
| `apps/web-platform/infra/inngest-provision-rehearsal/variables.tf` (replace stale "five throwaway secrets" with reference to `rehearsal.tf`) | "plus any related infra test pinning Doppler secret counts or plan shape" (ask 3) | inferred — justification: stale "five throwaway secrets" description inside the edited rehearsal root contradicts the 8-secret reality |
| `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` (TLS drift guards, key-to-cert wiring, `doppler_secret`/`doppler_service_token` binding, `prevent_destroy`/`early_renewal_hours`/`INNGEST_TLS_CA` bans, `depends_on`, parent-to-rehearsal secret & TLS parity, `MIN` bump) | "and their unit tests (plus any related infra test pinning Doppler secret counts or plan shape)" (ask 3) | asked |
| `tests/scripts/test-inngest-provision-plan-shape.sh` (`ADDITIVE_OK`, `phaseB.json`, and `phaseB-reads.json` LUKS + TLS fixtures) | "scripts/inngest-provision-plan-shape.sh (if affected) ... and their unit tests (plus any related infra test pinning Doppler secret counts or plan shape)" (ask 3) | asked |
| `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` (Phase-B single-pass strict own-field `jq` + `LC_ALL=C sed` exemption for `soleur-inngest-provision.service` retries + `info: exempted <N>` reporting) | "Intentional Phase-A `soleur-inngest-provision.service` retries colliding with `count_inngest_failed` on Phase-B journal backfill ... scripts/followthroughs/inngest-provision-rehearsal-capture.sh" (asks 2–3) | asked |
| `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` (reusable compact-JSON helper, positive, mixed-batch, clause-killing/forgery/fail-closed/`jq`-fault, doppler-quote, and `post-reboot` strictness tests, `MIN` bump) | "scripts/followthroughs/inngest-provision-rehearsal-capture.sh, and their unit tests" (ask 3) | asked |
| `knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md` & `monitor-send-failed-alert.md` (reference scratch secrets in `rehearsal.tf` + Phase-B retry semantics + guaranteed transient `SOLEUR_INNGEST_TLS_REFUSED` triage note) | — | inferred — justification: COO Phase 2.5 P1 + SpecFlow §3.11; `inngest-provision-rehearsal.md:74` currently prints stale "five secrets" and every live dispatch guarantees one transient `soleur-monitor-send-failed-prd` email (`host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`) that causes false-alarm triage without runbook coverage |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `scripts`, `tests`, `knowledge-base`
- Planned files: 8 | Estimated changed lines: ~240
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 1 (`apps/web-platform` + `tests`: `rehearsal.tf` TLS secrets + drift/plan-shape tests) vs PR 2 (`scripts` + `knowledge-base`: Phase-B capture disambiguation + runbook notes); **retained as a single PR (advisory override)** because `#14638` explicitly tracks both Phase-B blockers together as one pre-dispatch unblock for `#13777`, neither half unblocks a live run alone, and the 4-root count is solely due to repo-standard sibling test (`tests/scripts/`) and runbook (`knowledge-base/`) directories (~240 lines total).

## Domain Review

**Domains relevant:** Engineering (CTO), Operations (COO)

### Engineering (CTO)

**Status:** reviewed (binding technical rulings Item 1, Item 2, and Item 2-r recorded in `knowledge-base/project/specs/feat-one-shot-14638-inngest-rehearsal-phase-b/decision-challenges.md`)
**Assessment:** Ruled Option 1A (`tls_private_key.rehearsal_tls` + `tls_self_signed_cert.rehearsal_tls` + `doppler_secret.rehearsal_tls_{key,cert}` in `rehearsal.tf`, mirroring `inngest-tls.tf` without `prevent_destroy` or `INNGEST_TLS_CA`, added to `hcloud_server.rehearsal` `depends_on`) and Option 2A-amended (Phase-B-only single-pass strict own-field `jq -Rr --` exclusion for `soleur-inngest-provision.service` with `// null` totality, `BOOT_STAGE` exclusion, `\A...\z` + control/Unicode-separator guard, keeping `phase-a` and `post-reboot` strict).

### Operations (COO)

**Status:** reviewed
**Assessment:** PROCEED (no operational blockers). $0/mo net-new recurring spend; unchanged ~€0.05/dispatch variable spend (`cpx22` in `hel1`); zero new vendors, tokens, or lockfile changes; clean teardown and orphan assertions (`always()` Hetzner + Doppler checks). P1 operational recommendation folded into this plan: document the guaranteed 1x transient self-resolving `soleur-monitor-send-failed-prd` email (`SOLEUR_INNGEST_TLS_REFUSED reason=listener_down`, `host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`) in both `inngest-provision-rehearsal.md` and `monitor-send-failed-alert.md` rather than widening scope to `betterstack-logs-alerts.tf`.

### Product/UX Gate

Not triggered — mechanical UI-surface scan confirmed zero files match UI-surface globs (`components/**`, `app/**/page|layout.tsx`, or `ui-surface-terms.md`) -> Product = NONE.

## Acceptance Criteria

- [ ] **AC1 (Rehearsal TLS material provisioned cleanly in `rehearsal.tf`):** `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` declares `tls_private_key.rehearsal_tls` (`algorithm = "ECDSA"`, `ecdsa_curve = "P256"`), `tls_self_signed_cert.rehearsal_tls` (`common_name = "soleur-inngest-link"`, `organization = "Soleur"`, `ip_addresses = [local.rehearsal_private_ip]`, `validity_period_hours = 87600`, `is_ca_certificate = false`, `allowed_uses = ["digital_signature", "key_encipherment", "server_auth"]`), `doppler_secret.rehearsal_tls_key` (`INNGEST_TLS_KEY`, masked), and `doppler_secret.rehearsal_tls_cert` (`INNGEST_TLS_CERT`, masked), all bound to `doppler_environment.rehearsal`, with both secrets listed in `hcloud_server.rehearsal` `depends_on`, zero `prevent_destroy`/`early_renewal_hours`/`INNGEST_TLS_CA` in comment-stripped code, zero references from `rehearsal_user_data_plain`, full-line `#` comments only when naming prod addresses, stale "five secrets" comments updated to eight in `rehearsal.tf`, and `variables.tf:15` updated to reference the scratch secrets declared in `rehearsal.tf`. `terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal init -backend=false -lockfile=readonly && terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal validate` exits `0` with no `.terraform.lock.hcl` diff.
- [ ] **AC2 (Phase-B fail-closed field-true `soleur-inngest-provision.service` disambiguation):** `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` exempts `Failed to start soleur-inngest-provision.service` rows ONLY in `phase-b)` via a single-pass `jq -Rr --` partition (`"E"` / `"K:" + .`) and ONLY when the raw line omits `SOLEUR_INNGEST_BOOT_STAGE`, has exactly 1 `Failed to start[[:space:]]` match and `<= 1` `\"UNIT\"` key, the total inner parser `((try (fromjson | objects | .raw | strings | fromjson | objects) catch null) // null)` returns a JSON object, `.SYSLOG_IDENTIFIER == "systemd"`, `.UNIT == "soleur-inngest-provision.service"`, `(($r | has("JOB_RESULT")) | not) or $r.JOB_RESULT == "failed"`, and `.message` is a string matching `\AFailed to start soleur-inngest-provision\.service(\.| - [^\x{00}-\x{1f}\x{7f}\x{2028}\x{2029}]*)?\z` with no `[\x{00}-\x{1f}\x{7f}\x{2028}\x{2029}]`. Both `jq` and `LC_ALL=C sed -n 's/^K://p'` failures are caught in the main shell and exit `2` (`TRANSIENT`) strictly above `>> "$OUT"`; `info: exempted <N>` reports the exact exempted count when `N > 0`; `PASS: zero 'Failed to start' journal rows for tracked units` is preserved verbatim when `n_inngest_failed == 0`; `phase-a)` (`violation-only`) and `post-reboot)` (strict) carry zero exemption.
- [ ] **AC3 (Drift guards & plan-shape fixtures updated with exact anti-vacuity floors):** `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` uses a brace-depth-aware, comment-stripping (`#`, `//`, `/* */`) Python HCL extractor pinning all AC1 invariants (including non-empty extraction floors, `rehearsal_tls` key-to-cert wiring, whole-set `doppler_secret` + `doppler_service_token` environment binding, exact-token `depends_on` quantification, and parent-to-rehearsal secret & TLS attribute parity with `inngest-tls.tf` / `apps/web-platform/infra/*.tf` using closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}`) with exact literal `MIN=` directly above `if (( cases < MIN ))`; `tests/scripts/test-inngest-provision-plan-shape.sh` updates `ADDITIVE_OK`, `phaseB.json`, and `phaseB-reads.json` with LUKS + TLS resources. Both suites exit `0`.
- [ ] **AC4 (Capture unit tests cover every positive, mixed-batch, clause-killing, forgery, fail-closed, `jq`-fault, and post-reboot strictness case):** `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` adds the Python compact-JSON helper (`open(path, "w")`, zero shell redirects on `$1`, `separators=(",", ":")`, `f'"host":"{host}"' in raw`) and all new arms (single-cause `bootstrap-done`+`$CTRL_ROW` / `stage=bs-token-restaged`+`$CTRL_ROW` in FAIL fixtures, compact array-of-object `.raw`, non-vacuous `PATH`-shimmed `jq` fault-injection arm with hit-file + anchor/control/TRANSIENT/empty-ev assertions), keeps existing `phase-a` `r-provisionfail.json` green, bumps literal `MIN=` directly above `if (( passes + fails < MIN ))`, and exits `0`.
- [ ] **AC5 (Runbooks accurate):** `knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md` references the throwaway scratch secrets declared in `rehearsal.tf` (noting `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT`), documents Phase-B `soleur-inngest-provision.service` retry disambiguation, and includes both a scope note and Failure-table row for the guaranteed 1x transient self-resolving `SOLEUR_INNGEST_TLS_REFUSED reason=listener_down` alert (`host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`); `knowledge-base/engineering/operations/runbooks/monitor-send-failed-alert.md` notes rehearsal-host `SOLEUR_INNGEST_TLS_REFUSED` triage under its decode row.
- [ ] **AC6 (Repo-global ratchets and meta-guards green):** `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh` (`SITES=2` preserved on both capture/rehearsal test files), `.claude/hooks/grep-q-pipe-guard.test.sh`, `python3 scripts/lint-encryption-posture.py --repo-sweep`, `python3 scripts/lint-infra-no-human-steps.py --changed`, `apps/web-platform/infra/inngest-host.test.sh`, `apps/web-platform/infra/inngest-carrier-vocabulary.test.sh`, and `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` all exit `0`.

## Test Scenarios

- **Scenario 1 (`unit` — rehearsal TLS drift guards & parent parity):** Given updated `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf`, when `bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh` runs, then all assertions pass (0 failed, exact `MIN` met), proving ECDSA P-256 key + 10y `CA:FALSE` SAN `10.0.1.60` cert matching `inngest-tls.tf` + key-to-cert wiring + `doppler_secret`/`doppler_service_token` binding to `doppler_environment.rehearsal` + exact-token whole-set `depends_on` + parent-to-rehearsal secret parity (`rehearsal_names == parent_unconditional | {"INNGEST_DIAGNOSTIC_BOOT"}` with closed optional allowlist `{"INNGEST_CONFIG_DIGEST"}`) + zero `prevent_destroy`/`early_renewal_hours`/`INNGEST_TLS_CA` + zero `user_data` coupling.
- **Scenario 2 (`unit` — Terraform schema validation):** Given `apps/web-platform/infra/inngest-provision-rehearsal/`, when `terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal init -backend=false -lockfile=readonly && terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal validate` runs, then it exits `0` with zero `.terraform.lock.hcl` diff.
- **Scenario 3 (`unit` — plan-shape Phase-A additive & Phase-B TLS stability):** Given `ADDITIVE_OK` carrying LUKS + 4 TLS creates and `phaseB.json` + `phaseB-reads.json` carrying 4 TLS `:no-op`s, when `bash tests/scripts/test-inngest-provision-plan-shape.sh` runs, then Phase A and Phase B pass (`rc=0`), existing update/replace refusal cases stay green, and all 4 script mutants pass.
- **Scenario 4 (`unit` — Phase-B `soleur-inngest-provision.service` retry exemption + doppler quote):** Given a `phase-b` fixture with `bootstrap-done`, `$CTRL_ROW`, 2 valid `Failed to start soleur-inngest-provision.service` JSON rows (with `JOB_RESULT:"failed"` + description, and without `JOB_RESULT` + trailing `.`), and 1 `doppler` webhook quote row, when `inngest-provision-rehearsal-capture.sh --mode phase-b` runs, then it exits `0`, prints `info: exempted 2` (not 3), prints `PASS: zero 'Failed to start'`, and writes `REHEARSAL_PHASE_B_RECOVERY=PASS`; and a standalone `doppler`-quote fixture exits `0` with zero `info: exempted` line.
- **Scenario 5 (`unit` — Phase-B mixed-batch & prefix look-alike regression tests):** Given `phase-b` fixtures (with `bootstrap-done` + `$CTRL_ROW`) containing `Failed to start soleur-inngest-tls.service` mixed alongside valid `soleur-inngest-provision.service` retries, or `Failed to start soleur-inngest-provision.timer`, when `--mode phase-b` runs, then every case exits `1` (`VIOLATION`).
- **Scenario 6 (`unit` — Phase-B clause-killing, forgery, fail-closed, & `jq`-fault regression tests):** Given `phase-b` fixtures (built via Python compact-JSON helper with `separators=(",", ":")` + `f'"host":"{host}"' in raw`, each carrying `bootstrap-done` + `$CTRL_ROW`) testing: missing/non-`"systemd"` `SYSLOG_IDENTIFIER` with `UNIT=provision`, `JOB_RESULT="timeout"`, `JOB_RESULT: null`, mixed-field `UNIT`/`message` mismatches, prefix garbage, U+2028/U+2029, inner sibling `MESSAGE` / outer sibling `extra` / duplicate `UNIT` key smuggling, LF/CR/single-space/double-space dual-message concatenations, slash-smuggle (`soleur-inngest-provision.service/vector.service`), non-JSON plain-text `systemd[1]: Failed to start soleur-inngest-provision.service`, and compact array-of-object `.raw` (`[{"host":"<HOST>","SYSLOG_IDENTIFIER":"systemd","message":"Failed to start soleur-inngest-tls.service"}]`), when `--mode phase-b` runs, then every case exits `1` (`VIOLATION`); and when a `PATH`-shimmed `jq` fails `exit 3` on the Phase-B provision partition against a `Failed to start soleur-inngest-tls.service` fixture, `--mode phase-b` exits `2` (`TRANSIENT`), creates `$TMP/jq-fault.hit`, reports live anchor + observed control row + `TRANSIENT: phase-b provision-retry partition failed`, and leaves `$TMP/ev.env` empty.
- **Scenario 7 (`unit` — `post-reboot` and `phase-a` strictness):** Given the exact same `Failed to start soleur-inngest-provision.service` JSON row that passed Scenario 4 (paired with `stage=bs-token-restaged` + `$CTRL_ROW` for `post-reboot`), when `--mode post-reboot --reboot-since <T>` or `--mode phase-a` runs, then both exit `1` (`VIOLATION`).
- **Scenario 8 (`integration` — repo-global meta-guards & affected suites):** Run:
  - `bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh`
  - `bash tests/scripts/test-inngest-provision-plan-shape.sh`
  - `bash scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `bash apps/web-platform/infra/inngest-host.test.sh`
  - `bash apps/web-platform/infra/inngest-carrier-vocabulary.test.sh`
  - `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - Plus CI's required `test` and `infra-validation` checks on the pushed head.
- **Post-merge live verification (outside this PR, gates `#13777`):** Dispatch `inngest-provision-rehearsal.yml --ref main -f confirm=REHEARSE-INNGEST-PROVISION -f dry_run=true`, then `dry_run=false`, verifying `last_run_conclusion=success` via `bash scripts/inngest-provision-rehearsal-probe.sh`.

## References

- Issue: #14638 (Ref #13777, Epic #13780, Ref #9175, Ref #9962, Ref #9963, Ref #10136, Ref PR #14633)
- ADRs: `ADR-279`, `ADR-286`, `ADR-294`
- Rulings: `knowledge-base/project/specs/feat-one-shot-14638-inngest-rehearsal-phase-b/decision-challenges.md`
