---
feature: feat-one-shot-13768-pqc-provider-probe
issue: 13768
plan: knowledge-base/project/plans/2026-12-09-feat-pqc-provider-probe-plan.md
lane: cross-domain
brand_survival_threshold: single-user incident
date: 2026-12-09
---

# Tasks: #13768 — Automated Weekly Provider & Soleur TLS/SSH PQC Probe, Ledger Ratchet & Vendor DPA Visibility

Derived from the finalized, plan-reviewed, and deepened plan: `knowledge-base/project/plans/2026-12-09-feat-pqc-provider-probe-plan.md`.

## Phase 1: Modularize `scripts/lint-encryption-posture.py` (ADR-343 Section 5 Prerequisite)

- [x] **1.1 Create `scripts/lib/encryption_posture/` package (focused stdlib-only modules, each <1,000 lines):**
  - [x] **1.1.1** Create `scripts/lib/encryption_posture/constants.py` (enums, regexes, `EXCEPTION_MAX_DAYS = 90`, `EXPIRY_WARN_DAYS = 14`, `PROVIDER_STALE_DAYS = 180`, `STALE_ATTESTATION_DAYS = 365`, `LEGAL_CANONICAL_PREFIX`, `LEGAL_MIRROR_PREFIX`, `iso_date()`).
  - [x] **1.1.2** Create `scripts/lib/encryption_posture/infra.py` (`.tf`/infra scanning, HCL/JS/line comment views, `_resolve_confined_path`, `check_resource_partition`, `check_redis_client_dependency`, `check_positive_work_floor`, `check_live_coverage_floor`).
  - [x] **1.1.3** Create `scripts/lib/encryption_posture/luks_cipher.py` and `scripts/lib/encryption_posture/luks.py` (Guard 4 LUKS weak cipher/key-size parser + `check_luks_cipher_flags`, R1 binding/key-chain checks, `check_bind_mounted_luks_row`, `check_luks_row`).
  - [x] **1.1.4** Create `scripts/lib/encryption_posture/guards_pqc.py` (`does_not_defend_check`, `check_retrieved_on_age`, `check_provider_managed`, `check_exception_block`, `resolve_disclosed_as`, `check_disclosed_as_resolves`, Guard 1 `check_pqc_overclaim`/`check_legal_corpus_unlinked_pqc`, Guard 3 `check_enforced_at_paths`/`check_app_layer_envelope`).
  - [x] **1.1.5** Create `scripts/lib/encryption_posture/guards_providers.py` (Guard 2 `_parse_md_section_table`, `_classify_dpa_status`, `_vendor_names_match`, `check_providers` taking `compliance_posture_rel` and `expenses_rel` from entrypoint).
  - [x] **1.1.6** Create `scripts/lib/encryption_posture/schema.py` (`REQUIRED_TOP`, `OPTIONAL_TOP`, `*_ALLOWED_KEYS`, `_validate_*`, `validate_ledger`).
  - [x] **1.1.7** Create `scripts/lib/encryption_posture/sweep.py` (`check_asymmetric_primitives`, `check_disclosed_as_not_encrypted`, `check_at_rest` followed by `check_connection` so `G1-7a`'s `.index("\ndef ", 1)` never hits EOF, `check_pqc_completeness`, `print_parity_table`, `run_sweep`, `check_templates`) and `scripts/lib/encryption_posture/__init__.py`.
- [x] **1.2 Slim `scripts/lint-encryption-posture.py` to thin CLI entrypoint (<250 lines):**
  - [x] Keep conditional `sys.path` bootstrap (`if importlib.util.find_spec("encryption_posture") is None:`), L12-13 `knowledge-base/project/plans` docstring, `COMPLIANCE_POSTURE_REL` / `EXPENSES_REL` constants (1-hop KB visibility), all 29 test-imported symbols re-exported, and **zero** `# MUTATION-TARGET:` blocks in `$SUT`.
- [x] **1.3 Upgrade `scripts/lint-encryption-posture.test.sh` and `scripts/lib/test-affected-paths.sh`:**
  - [x] Export `PYTHONPATH="$SCRIPT_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"` before `SUT_EXEC`; implement `_make_mutated_overlay` copying only `*.py` files (never `__pycache__`) with isolated `PYTHONPATH="$overlay"` (`PYTHONDONTWRITEBYTECODE=1`) and startup `encryption_posture.__file__` resolution assertion.
  - [x] Point `G1-7a` at `$SCRIPT_DIR/lib/encryption_posture/sweep.py`, widen H1 hermeticity grep across `"$SUT"` + `"$SCRIPT_DIR/lib/encryption_posture/"*.py` with module-count floor `>= 7`, and keep all new file ops provably absolute (`fixture-relative-assert.baseline.txt` exact `1`).
  - [x] Add `"scripts/lib/encryption_posture/"` (trailing slash) to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh`.
- [x] **1.4 Phase 1 differential verification checkpoint:**
  - [x] Verify `python3 scripts/lint-encryption-posture.py --repo-sweep` (`26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`), `bash scripts/lint-encryption-posture.test.sh`, `bash scripts/test-affected-kb-consumers.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, and `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` all pass.

## Phase 2: Additive Wave 1 Schema & Full Provider / Endpoint Ledger Population

- [x] **2.1 Extend `scripts/encryption-posture-ledger.schema.json` additively (`schema_version: 1`, `additionalProperties: false`):**
  - [x] Add optional Wave 1 fields on `definitions.provider`: `procurement_status`, `tls_endpoints[]` (`host`, `port`, `expected_kex_group`), `ssh_endpoints[]` (`host`, `port`, `expected_kex_group`), `expected_kex_group`, `at_rest_pqc_status`, `signing_pqc_status`, `roadmap_url`, `target_date`, `verify_by`, `contract_renewal_date`.
  - [x] Add optional top-level `soleur_endpoints[]` (`definitions.soleur_endpoint` with `host`, `port`, `protocol`, `expected_kex_group`, `probe_status` [`active` | `not-yet-deployed`], optional `tracking_issue`, `notes`).
- [x] **2.2 Extend `scripts/lib/encryption_posture/{constants,schema,guards_providers,sweep}.py` and re-export constants in `scripts/lint-encryption-posture.py`:**
  - [x] Validate all Wave 1 `providers[]` and `soleur_endpoints[]` fields cleanly while keeping minimal fixtures backwards-compatible.
  - [x] Add `MB-P8` (`expected_kex_group` vs `tls_endpoints[]` consistency), `MB-P9` (`verify_by` calendar date validation + advisory `::warning::` on expiry, exit 0 — never merge-freezing), `MB-P10` (`soleur_endpoints[]` validation), and all-or-nothing Wave 1 completeness in `check_pqc_completeness`.
- [x] **2.3 Populate `scripts/encryption-posture-ledger.json`:**
  - [x] Populate all 13 Tier-1 providers (including `OpenAI` `blocked`, `GitHub` with `api.github.com`/`ghcr.io`/`github.com:22`, `Resend` with `api.resend.com`/`api.svix.com` and `rsa-1024-upgrade-tracked`, `Better Stack` with `in.logs.betterstack.com`/`uptime.betterstack.com`, `Sentry` with `sentry.io`/`eu.sentry.io`/`o450.ingest.de.sentry.io` and honest `not-in-dpa-table`).
  - [x] Populate all 11 Tier-2 providers (`xAI`, `Cognition` `api.devin.ai`, `Plausible`, `Buttondown`, `Squarespace` `domains.squarespace.com` noting `#7995`, `FreeTSA`, `Sigstore`, `npm`, `Docker Hub`, `Canonical`, `Google (osv.dev)` `api.osv.dev` for 13/13 DPA table parity).
  - [x] Populate `soleur_endpoints[]` (`soleur.ai`, `app.soleur.ai`, `keyward.soleur.ai` `not-yet-deployed` `#13620`) and `asymmetric_primitives[]` `resend.dkim_rsa1024` (`apps/web-platform/infra/dns.tf`).
- [x] **2.4 Add Phase 2 unit + mutation tests to `scripts/lint-encryption-posture.test.sh`:**
  - [x] Update `PQC-PARITY` (`providers >= 24`, `asymmetric_primitives >= 8`, `soleur_endpoints >= 3`, all Wave 1 constants), add `MB-P8`/`MB-P9`/`MB-P10` tests (using synthetic variables — never literal production paths), and update `MIN_CASES` from live green run.

## Phase 3: Zero-Secret Dual-Backend TLS/SSH Probe & Hermetic Test Suite

- [x] **3.1 Create `scripts/lib/pqc_probe/tls_probe.go` and `scripts/lib/pqc_probe/tls_probe_test.go`:**
  - [x] Go >= 1.25 stdlib `tls.Dialer.DialContext` with `context.WithTimeout`, `MinVersion: tls.VersionTLS13`, `InsecureSkipVerify: false`, `CurvePreferences: []tls.CurveID{tls.X25519MLKEM768, tls.X25519, tls.CurveP256}`, strict host/port validation, fail-closed unknown `CurveID` → `"error"`.
  - [x] Loopback unit test exercising `X25519MLKEM768`, classical `X25519`, TLS 1.2 rejection, invalid cert rejection, and handshake timeout.
- [x] **3.2 Create `scripts/lib/pqc_probe/evaluate.py`:**
  - [x] OpenSSL `s_client` adapter (strict `returncode == 0` + `Verify return code: 0 (ok)` + `TLSv1.3` + recognized group line, else `probe-error`, via Python `subprocess.run(..., timeout=...)`) and Go `tls_probe` adapter sharing one JSON schema.
  - [x] Pure Python stdlib `SSH_MSG_KEXINIT` parser with monotonic overall deadline, bounded pre-banner scan (≤32 lines / 4 KiB), `recv_exact()`, strict packet bounds (`<= 65536`, `msg_code == 20`), and monotonic SSH KEX hierarchy (`mlkem768x25519-sha256` > `sntrup761x25519-sha512@openssh.com` > `classical`).
  - [x] Untrusted-remote sanitizer (`[\x00-\x1f\x7f\u2028\u2029]` → space, `::` → `: :`, ≤200 chars), `not-yet-deployed` DNS transition detector, `blocked` informational non-paging classification, bounded retries/concurrency (`6`), anti-vacuity `targets_probed == 0` fail-closed check, and strict composite verdict precedence (`regression > probe-error > upgrade > clean`) with independent `has_upgrade` flag.
- [x] **3.3 Create `scripts/probe-pqc-compliance.sh`:**
  - [x] `#!/usr/bin/env bash`, `set -euo pipefail`, `EXIT` cleanup trap, `$# -ge 2` CLI guards, `--ledger`, `--json-out`, `--backend auto|openssl|go|fixture`, `--fixture-file`, `--concurrency`, `--timeout`, `--check-backend`.
  - [x] Capture-then-grep OpenSSL capability check (zero `| grep -q*`), `GOWORK=off` Go >= 1.25 single build fallback (`PATH` + `/opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go`), fail-closed `probe-error` exit `2` if neither backend supports `X25519MLKEM768`.
- [x] **3.4 Create `plugins/soleur/test/pqc-provider-probe.test.sh` and register suite metadata:**
  - [x] Hermetic fixture tests for TLS/SSH regression, upgrade ratchet, mixed regression+upgrade, `blocked` informational non-paging, timeout/TLS1.2/cert-error/unparseable-OpenSSL fail-closed, hostile SSH packets + CR/LF/`::` scrubbing, `not-yet-deployed` NXDOMAIN vs newly-live, 0-target anti-vacuity, missing-backend fail-closed, mandatory `CI=true` Go >= 1.25 build + `tls_probe_test.go`, and `scheduled-terraform-drift.yml` static/mutation checks.
  - [x] Register in `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv` (keeping `fixture-relative-assert.test.sh` at `0` hits on new `.sh` files).

## Phase 4: Weekly Unprivileged Workflow Job, Digest Visibility, Ops Agents & Compliance Pointer

- [x] **4.1 Update `.github/workflows/scheduled-terraform-drift.yml`:**
  - [x] Add optional `workflow_dispatch.inputs.force_pqc_probe` (`type: boolean`, `default: false`, `required: false`).
  - [x] Insert unprivileged `pqc-provider-probe` job immediately after `deploy-channel-absent-check:` and before `rung2-rehearsal-orphan-sweep:` (`pqc_*` step IDs, `pqc_window` first, `pqc_checkout` gated on `should_run == 'true'`, `pqc_setup_go` `go-version: '1.25'` 40-char SHA, `timeout-minutes: 25 > sum(step_caps)=20`, zero `secrets.*`, zero `environment:`, zero `sentry-heartbeat`, zero `notify-ops-email`, zero `"api.hetzner.cloud"`/`"HCLOUD_TOKEN"` tokens, `persist-credentials: false`, fail-closed `pqc_file_regression` handling absent JSON, independent `pqc_file_upgrade`, explicit `clean`/`upgrade`-only `pqc_clear`, fail-closed `always()` `pqc_gate`, `# dedupe: fail-closed <reason>` / `# dedupe: benign <reason>`, `--milestone "Post-MVP / Later"` with retry fallback).
- [x] **4.2 Update `plugins/soleur/skills/operator-digest/SKILL.md`:**
  - [x] Update intro + L1 path scope to explicitly include `scripts/encryption-posture-ledger.json` (`providers[]` only, read-only via `Read`).
  - [x] Add §2 **Vendor security & renewal reviews** block surfacing ONLY expired `verify_by` and `<60d` future annual `contract_renewal_date` for non-compliant active Tier-1 vendors (excluding monthly/stale/Tier-2/`blocked`), plain chief-of-staff prose (no crypto jargon, no file paths, no `Notes` echo, cap 3 + `+N more`), and explicit ⚠️ read-failure warning. Keep frontmatter `description:` and single-line adjacency anchors untouched.
- [x] **4.3 Update `plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md` (body-only edits):**
  - [x] Add `scripts/encryption-posture-ledger.json` to `## Data Files`, add Tier-1 intake PQC TLS probe + ≤180d `verify_by` + Art. 28(3) DPA orthogonality + 60d annual renewal / 180d `verify_by` alternatives check (preserving stop rule and Playwright redaction block verbatim; canonical `soleur:*` IDs only).
- [x] **4.4 Update `knowledge-base/legal/compliance-posture.md`:**
  - [x] Append `### Post-Quantum Cryptography (PQC) Provider Posture` subsection immediately AFTER the `## Vendor DPA Status` table (before `## Vendored Code Provenance`) pointing to `scripts/encryption-posture-ledger.json` `providers[]` with DPA non-masking and non-processor disclaimers. Zero edits to `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `article-30-register.md`, or `art30-reverification-triggers.yml`.
- [x] **4.5 Full Verification Gate:**
  - [x] Run all affected test suites and workflow linters listed in Phase 4 of the plan + live calibration smoke check (`mktemp` `--json-out`).
  - [ ] Post-merge verification on `main`: `gh workflow run scheduled-terraform-drift.yml -f force_pqc_probe=true`.
