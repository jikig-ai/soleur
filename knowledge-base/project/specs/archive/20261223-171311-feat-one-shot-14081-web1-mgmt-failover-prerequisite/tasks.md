# Tasks — Web-1 Management Failover Prerequisite (`Ref #14081`)

Plan: `knowledge-base/project/plans/2026-12-23-feat-web1-mgmt-failover-prerequisite-plan.md`
Branch: `feat-one-shot-14081-web1-mgmt-failover-prerequisite`

**Strict Exclusions (verify zero diff at every checkpoint):**
- `apps/web-platform/infra/**`
- `.github/workflows/apply-web-platform-infra.yml`
- `tests/scripts/lib/destroy-guard-filter-web-platform.jq`
- `tests/scripts/lib/apply-refusals.sh`
- `docs/legal/**`
- `scripts/encryption-posture-ledger.json`

## Phase 1 — Fail-Closed Strict Connector Census (`scripts/tunnel-connector-census.sh`)

- [x] **1.1 (RED)** Append strict-helper tests to `scripts/tunnel-connector-census.test.sh` covering all 13 failure modes (`census_unavailable`, `version_unreadable`, `pq_unreadable`, `expected_invalid`, `version_floor_invalid`, `zero_connectors`, `under_expected`, `multi_connector`, `below_floor`, `pq_not_advertised`, `sole_live_connector` `< 2`, `client_id_unreadable`, `stale_or_missing_holder_id` + `holder_ids_invalid`), lock-unreadable refusal, 2-connector PASS, 3-connector non-canonical PASS, and backward-compatibility pin on existing functions.
- [x] **1.2 (GREEN)** Append `classify_connector_census_strict` and `connector_census_strict_from_lock` to `scripts/tunnel-connector-census.sh` without modifying any existing function; bump `MIN_CASES` in `scripts/tunnel-connector-census.test.sh`.
- [x] **1.3 (VERIFY)** Run `bash scripts/tunnel-connector-census.test.sh` and confirm 0 failures.

## Phase 2 — RFC 8785 (JCS) Command Manifest & Read-Only Identity Attestation

- [x] **2.1 (RED)** Create synthesized RFC 8785 cross-implementation vector file `tests/scripts/fixtures/command-manifest-vectors.json` (nested objects, UTF-16 `U+E000` vs `U+1F600` astral sort order, IEEE-754/ECMAScript number edges `-0`/`1e+21`/`1e-7`/`±(2^53-1)`, string escapes, array order, null-vs-absent, duplicate keys, BOM, invalid UTF-8, lone surrogates, nonfinite numbers).
- [x] **2.2 (RED)** Create `tests/scripts/test-command-manifest.sh` (ADR-193 instrument self-test + floor, Python vs Node/Bun JCS parity check, `soleur.command_manifest.v1` schema + required nullable vs absent, `soleur.identity_attestation.v1` read-only check, per-command semantic allowlist rejections including direct guest/vendor argv, valid-digest unauthorized commands, `10.0.1.20` wrong-host rejection, stale bundle, and plan-byte substitution `SHA256(graded) != SHA256(applied)`).
- [x] **2.3 (GREEN)** Implement `scripts/lib/command-manifest.py` (Python 3 stdlib only, `python3 -I` compatible).
- [x] **2.4 (VERIFY)** Run `bash tests/scripts/test-command-manifest.sh` and confirm 0 failures.

## Phase 3 — Management Failover Saved-Plan & Readback Gate Library

- [x] **3.1 (RED)** Create `tests/scripts/test-web1-mgmt-failover-gate.sh` (ADR-193 self-test + floor, `plan-gate-preamble.sh` malformed inputs, `MGMT_SSH` transition + `#14397` already-bastion convergence, `MGMT_DEPLOY` `https://10.0.1.11:9443` + `ca_pool` + boolean `no_tls_verify=false` + `10.0.1.20` wrong-host rejection + first-match ordering, `MGMT_FALLBACK` complete serve-gate/workspace-read/holder-health eligibility + proxied `cloudflare_record.app` pin, `web1_mgmt_failover_classify_routes` split/partial/readback-failed/unknown/all-green states, all 6 authenticated readback verifiers, and `cmp -s`-verified library-copy mutation controls).
- [x] **3.2 (GREEN)** Implement `tests/scripts/lib/web1-mgmt-failover-gate.sh` sourcing `plan-gate-preamble.sh`, `tunnel-config-read.sh`, and `tunnel-connector-census.sh`, with xtrace refusal and ADR-129 tempfile safety.
- [x] **3.3 (VERIFY)** Run `bash tests/scripts/test-web1-mgmt-failover-gate.sh` and `bash tests/scripts/test-plan-gate-preamble.sh`.

## Phase 4 — Sanctioned Manual-Only Workflow, Registration & Invariants

- [x] **4.1 (RED)** Create `tests/scripts/test-web1-mgmt-failover-workflow.sh` verifying `workflow_dispatch`-only trigger, AP-024 `preview` credential isolation, `actuate` Tier-B `environment: web-platform-infra-apply` + `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` + independent manifest recomputation + exact `ci_key_rotation_gate` / `connector-guard-plan` / `ci_key_rotation_bound` / `tf_redact_random_ids` / `--preserve-env` wiring + `#13854` single graded apply & closed workflow env + `cmp -s`-verified workflow mutants.
- [x] **4.2 (GREEN)** Create `.github/workflows/web1-mgmt-failover.yml`.
- [x] **4.3 (REGISTER)** Register the 3 new test suites (`tests/scripts/test-command-manifest.sh`, `tests/scripts/test-web1-mgmt-failover-gate.sh`, `tests/scripts/test-web1-mgmt-failover-workflow.sh`) in `scripts/test-all.sh` (`if want_scripts; then`) and add their `AFFECTED_*_PATHS` arrays in `scripts/lib/test-affected-paths.sh`; register `web1-mgmt-failover.yml` in `MAIN_ROOT_TF_WORKFLOWS` (`plugins/soleur/test/terraform-target-parity.test.ts`), `DTF_OPTIN_EXPECTED`/`G8I_ALLOWED_PRE_RUNS` (`tests/scripts/test-infra-privileged-tier-census.sh`), and `scripts/r2-p4-fence.sh` / `plugins/soleur/test/r2-p4-fence.test.sh` (CTO ruling Item 6).
- [x] **4.4 (BASELINE)** Bump `BASELINE_DECLARED_PROBES` `126 → 127` in `plugins/soleur/test/preflight-discoverability-test.test.ts` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment for `2026-12-23-feat-web1-mgmt-failover-prerequisite-plan.md`.
- [x] **4.5 (VERIFY ALL INVARIANTS)** Run all AC8 repo-wide suites and verify AC10 zero-touch diff exclusions:
  - `bash scripts/tunnel-connector-census.test.sh`
  - `bash tests/scripts/test-command-manifest.sh`
  - `bash tests/scripts/test-web1-mgmt-failover-gate.sh`
  - `bash tests/scripts/test-web1-mgmt-failover-workflow.sh`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts`
  - `python3 -I .github/scripts/check-workflow-duplicate-keys.py`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash tests/scripts/test-git-data-root-token-census.sh`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - `bash tests/scripts/test-jump-holder-gate.sh`
  - `bash tests/scripts/test-plan-gate-preamble.sh`
  - `bash scripts/lint-shell-trace-credential-refusal.test.sh`
  - `bash scripts/lint-trap-tempfile-ownership.test.sh`
  - `bash tests/scripts/test-no-tofu-ssh.sh`
  - `python3 -I scripts/lint-actions-event-policy.py`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
  - `git diff --name-only origin/main...HEAD` (confirm zero excluded paths touched)
