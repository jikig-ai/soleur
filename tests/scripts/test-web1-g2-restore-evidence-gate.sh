#!/usr/bin/env bash
# tests/scripts/test-web1-g2-restore-evidence-gate.sh
#
# Offline synthesized unit & mutation test suite for Gate G2:
#   - tests/scripts/lib/web1-g2-restore-evidence-gate.sh (fail-closed evidence verifier)
#   - knowledge-base/engineering/operations/runbooks/web1-g2-personal-data-restore-drill.md
#
# Ref #14081. Zero cloud credentials, zero network calls, zero live mutations, synthesized
# fixtures only (cq-test-fixtures-synthesized-only).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
GATE_LIB="$ROOT/tests/scripts/lib/web1-g2-restore-evidence-gate.sh"
RUNBOOK="$ROOT/knowledge-base/engineering/operations/runbooks/web1-g2-personal-data-restore-drill.md"

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf 'FAIL: %s\n' "$1" >&2; }

# Positive control (ADR-193)
_p=$passes; _f=$fails
pass "self-check: pass() increments"
fail "self-check: fail() increments (expected)"
if [[ $((passes - _p)) -ne 1 || $((fails - _f)) -ne 1 ]]; then
  printf '[FATAL] verdict helpers failed to count\n' >&2
  exit 1
fi
passes=$_p; fails=$_f

T="$(mktemp -d "${TMPDIR}/web1-g2-restore-gate.XXXXXX")"
trap 'rm -rf "$T"' EXIT
assert_fixture_dir "$T"

# Trap isolation check before & after sourcing the library (ADR-129)
TRAPS_BEFORE="$(trap -p)"
# shellcheck source=tests/scripts/lib/web1-g2-restore-evidence-gate.sh
source "$GATE_LIB"
TRAPS_AFTER="$(trap -p)"
cases=$((cases + 1))
if [[ "$TRAPS_BEFORE" == "$TRAPS_AFTER" ]]; then
  pass "sourcing gate library installs zero caller-visible traps (ADR-129)"
else
  fail "sourcing gate library modified caller traps: before=[$TRAPS_BEFORE] after=[$TRAPS_AFTER]"
fi

NOW_FIXED="2026-12-28T12:00:00Z"

# Synthesized canonical passing bundle (zero real PII, zero secrets, zero prod Hetzner IDs)
cat > "$T/valid.json" <<'JSON'
{
  "schema": "soleur.web1_g2_restore_evidence.v1",
  "ref_issue": 14081,
  "bundle_id": "g2-synth-bundle-20261228",
  "execution_mode": "live_nonprod_drill",
  "ssh_used": false,
  "generated_at": "2026-12-28T11:30:00Z",
  "valid_until": "2027-01-04T10:42:00Z",
  "same_day_recheck": {
    "checked_at": "2026-12-28T11:25:00Z",
    "prd_latest_backup_status": "COMPLETED",
    "prd_latest_backup_is_physical": true,
    "prd_latest_backup_age_seconds": 28800,
    "prd_migration_head": "213_opencode_offboarding_legal_hold_hardening",
    "r2_manifest_sha256": "1111111111111111111111111111111111111111111111111111111111111111"
  },
  "postgres_restore": {
    "source_project_ref": "ifsccnjhymdmidffkzhl",
    "target_project_ref": "soleur-g2-isolated-nonprod",
    "target_environment": "isolated_nonprod",
    "production_mutated": false,
    "source_region": "eu-west-1",
    "target_region": "eu-west-1",
    "backup_type": "physical_daily",
    "backup_status": "COMPLETED",
    "pitr_enabled": false,
    "backup_created_at": "2026-12-28T03:30:00Z",
    "restore_started_at": "2026-12-28T10:00:00Z",
    "restore_completed_at": "2026-12-28T10:42:00Z",
    "verify_completed_at": "2026-12-28T11:05:00Z",
    "teardown_completed_at": "2026-12-28T11:20:00Z",
    "migration_head": "213_opencode_offboarding_legal_hold_hardening",
    "expected_migration_head": "213_opencode_offboarding_legal_hold_hardening",
    "public_table_count": 72,
    "tables_missing_rls": 0,
    "tables_with_force_rls": 0,
    "shape_iv_zero_policy_verified": true,
    "shape_iv_client_grants": 0,
    "is_workspace_member_definer_pinned": true,
    "worm_trigger_function_count": 26,
    "worm_guarded_ledger_count": 26,
    "worm_negative_mutation_probe_blocked": true,
    "worm_negative_mutation_sqlstate": "P0001",
    "auth_users_count": 23,
    "public_users_count": 23,
    "workspaces_count": 12,
    "conversations_count": 40,
    "messages_count": 200,
    "byok_ciphertext_rows_intact": true,
    "rto_seconds": 2520,
    "rpo_seconds": 23400,
    "teardown": {
      "executed": true,
      "target_deleted_verified": true,
      "surviving_restore_targets": 0,
      "local_artifacts_shredded": true
    }
  },
  "r2_header_proof": {
    "script": "scripts/r2-luks-header-move.sh",
    "bucket_class": "web1",
    "soleur_endpoint_verified": true,
    "restore_proof": "ok",
    "header_count": 1,
    "matched_count": 1,
    "luks_version": 2,
    "cipher": "aes-xts-plain64",
    "uuid_match": "equal",
    "header_restore": "ok",
    "passphrase_test": "ok",
    "neg_control": "refused",
    "tmpfs_shm_only": true,
    "manifest_sha256": "1111111111111111111111111111111111111111111111111111111111111111",
    "uuid_prefix": "a1b2c3d4"
  },
  "synthetic_luks_proof": {
    "synthetic_only": true,
    "luks_version": 2,
    "cipher": "aes-xts-plain64",
    "key_size_bits": 512,
    "post_wipe_open_refused": true,
    "header_restore_ok": true,
    "reopen_ok": true,
    "pre_wipe_sentinel_sha256": "2222222222222222222222222222222222222222222222222222222222222222",
    "post_restore_sentinel_sha256": "2222222222222222222222222222222222222222222222222222222222222222",
    "sentinel_readback_match": true,
    "cleanup_shredded": true
  },
  "scope_boundary": {
    "supabase_postgres_restored": true,
    "supabase_storage_covered": false,
    "workspaces_luks_payload_backed_up": false,
    "workspaces_luks_legacy_residual_disclosed": true,
    "git_data_store_mutated_by_web1_replace": false,
    "zero_risk_acceptance_waiver_used": true,
    "external_posture_claims_made": false
  }
}
JSON

expect_grade() {
  local label="$1" want_rc="$2" want_needle="$3" file="$4"
  shift 4
  local out="" got_rc=0
  out="$(web1_g2_grade_restore_evidence "$file" --now "$NOW_FIXED" "$@" 2>&1)" || got_rc=$?
  cases=$((cases + 1))
  if [[ "$got_rc" -eq "$want_rc" && "$out" == *"$want_needle"* ]]; then
    pass "$label"
  else
    fail "$label (want rc=$want_rc needle='$want_needle', got rc=$got_rc out='$out')"
  fi
}

expect_mut_hold() {
  local label="$1" jq_expr="$2" want_needle="$3"
  local f="$T/mut-$cases.json"
  jq "$jq_expr" "$T/valid.json" > "$f"
  expect_grade "$label" 1 "$want_needle" "$f"
}

# 1. Positive controls & caller-shell non-exit behavior
expect_grade "canonical valid bundle passes with factual verdict tokens" 0 "VERDICT=PASS restore_drill_verified=true ref_issue=14081" "$T/valid.json"
expect_grade "canonical valid bundle passes with explicit --expected-migration-head" 0 "worm_triggers=26/26" "$T/valid.json" --expected-migration-head "213_opencode_offboarding_legal_hold_hardening"

jq '.postgres_restore.worm_negative_mutation_sqlstate = "42501" | .postgres_restore.target_region = "eu-central-1"' "$T/valid.json" > "$T/valid-42501.json"
expect_grade "admits 42501 WORM SQLSTATE and EEA eu-central-1 target region" 0 "target_region=eu-central-1" "$T/valid-42501.json"

jq '.bundle_id = "11111111-2222-3333-4444-555555555555"' "$T/valid.json" > "$T/valid-uuid-bundle.json"
expect_grade "admits UUID-shaped non-PII bundle_id (allowlisted key)" 0 "VERDICT=PASS" "$T/valid-uuid-bundle.json"

# Caller-shell non-exit proof (in-process call returning 1 does not kill shell)
rc_inproc=0
web1_g2_grade_restore_evidence "$T/does-not-exist.json" --now "$NOW_FIXED" >/dev/null 2>&1 || rc_inproc=$?
cases=$((cases + 1))
if [[ "$rc_inproc" -eq 1 ]]; then
  pass "in-process HOLD returns 1 without terminating caller shell"
else
  fail "in-process HOLD expected rc=1, got rc=$rc_inproc"
fi

# 2. Xtrace & BASH_XTRACEFD refusal (rc 78)
rc_xt=0
out_xt="$(bash -xc "source '$GATE_LIB'" 2>&1)" || rc_xt=$?
cases=$((cases + 1))
if [[ "$rc_xt" -eq 78 && "$out_xt" == *"xtrace_refused"* ]]; then
  pass "sourcing under set -x refuses with rc 78"
else
  fail "set -x refusal failed (rc=$rc_xt out=$out_xt)"
fi

rc_xfd=0
out_xfd="$(BASH_XTRACEFD=2 bash -c "source '$GATE_LIB'" 2>&1)" || rc_xfd=$?
cases=$((cases + 1))
if [[ "$rc_xfd" -eq 78 && "$out_xfd" == *"xtrace_fd_refused"* ]]; then
  pass "sourcing under BASH_XTRACEFD refuses with rc 78"
else
  fail "BASH_XTRACEFD refusal failed (rc=$rc_xfd out=$out_xfd)"
fi

# 3. Strict JSON & closed schema checks
printf '\xef\xbb\xbf' | cat - "$T/valid.json" > "$T/bom.json"
expect_grade "refuses UTF-8 BOM" 1 "utf8_bom_forbidden" "$T/bom.json"

printf '{"schema":"soleur.web1_g2_restore_evidence.v1","schema":"soleur.web1_g2_restore_evidence.v1"}\n' > "$T/dup.json"
expect_grade "refuses duplicate JSON keys" 1 "duplicate_json_key" "$T/dup.json"

sed 's/"rto_seconds": 2520/"rto_seconds": NaN/' "$T/valid.json" > "$T/nan.json"
expect_grade "refuses non-standard JSON NaN" 1 "malformed_or_nonstandard_json" "$T/nan.json"

sed 's/"rto_seconds": 2520/"rto_seconds": Infinity/' "$T/valid.json" > "$T/inf.json"
expect_grade "refuses non-standard JSON Infinity" 1 "malformed_or_nonstandard_json" "$T/inf.json"

sed 's/"g2-synth-bundle-20261228"/"g2-synth-\\ud800-bundle"/' "$T/valid.json" > "$T/surrogate.json"
expect_grade "refuses lone UTF-16 surrogate" 1 "lc02_lone_surrogate" "$T/surrogate.json"

printf '[]\n' > "$T/array.json"
expect_grade "refuses non-object JSON root" 1 "root_not_object" "$T/array.json"

expect_mut_hold "refuses unknown extra top-level key" '.smuggled = "x"' "unknown_key:root.smuggled"
expect_mut_hold "refuses unknown extra nested key" '.postgres_restore.extra = 1' "unknown_key:postgres_restore.extra"
expect_mut_hold "refuses boolean false coerced as 0 surviving_restore_targets" '.postgres_restore.teardown.surviving_restore_targets = false' "teardown_surviving_restore_targets_nonzero"
expect_mut_hold "refuses boolean false coerced as 0 tables_missing_rls" '.postgres_restore.tables_missing_rls = false' "tables_missing_rls_nonzero"

# 4. Execution mode & top-level invariants
expect_mut_hold "refuses wrong schema" '.schema = "soleur.other.v1"' "invalid_schema_id"
expect_mut_hold "refuses wrong ref_issue" '.ref_issue = 99999' "invalid_ref_issue"
expect_mut_hold "refuses execution_mode=dry_run" '.execution_mode = "dry_run"' "invalid_execution_mode"
expect_mut_hold "refuses execution_mode=synthesized" '.execution_mode = "synthesized"' "invalid_execution_mode"
expect_mut_hold "refuses ssh_used=true" '.ssh_used = true' "ssh_used_forbidden"

# 5. Freshness, chronology & same-day re-check invariants
expect_grade "refuses drill older than 7 days (> 168h)" 1 "drill_stale_over_7d" "$T/valid.json" --now "2027-01-05T12:00:00Z"
expect_mut_hold "refuses expired valid_until" '.valid_until = "2026-12-28T11:59:59Z"' "bundle_expired_valid_until"
expect_mut_hold "refuses valid_until beyond 7d after restore_completed_at" '.valid_until = "2027-01-05T11:00:00Z"' "valid_until_exceeds_7d_ceiling"
expect_mut_hold "refuses future timestamp skew > 5m" '.generated_at = "2026-12-28T12:06:00Z"' "future_timestamp_skew:generated_at"
expect_mut_hold "refuses non-UTC offset timestamp" '.generated_at = "2026-12-28T11:30:00+01:00"' "invalid_utc_timestamp:generated_at"
expect_mut_hold "refuses same_day_recheck older than 24h" '.same_day_recheck.checked_at = "2026-12-27T11:59:59Z"' "same_day_recheck_stale_over_24h"
expect_mut_hold "refuses same_day prd backup not COMPLETED" '.same_day_recheck.prd_latest_backup_status = "PENDING"' "same_day_prd_backup_not_completed"
expect_mut_hold "refuses same_day prd backup non-physical" '.same_day_recheck.prd_latest_backup_is_physical = false' "same_day_prd_backup_not_physical"
expect_mut_hold "refuses same_day prd backup age > 36h" '.same_day_recheck.prd_latest_backup_age_seconds = 129601' "same_day_prd_backup_age_out_of_bounds"
expect_mut_hold "refuses same_day migration_head drift" '.same_day_recheck.prd_migration_head = "214_new_migration"' "same_day_migration_head_drift"
expect_mut_hold "refuses same_day r2_manifest_sha256 drift" '.same_day_recheck.r2_manifest_sha256 = "3333333333333333333333333333333333333333333333333333333333333333"' "same_day_r2_manifest_drift"
expect_mut_hold "refuses non-monotonic restore chronology" '.postgres_restore.restore_completed_at = "2026-12-28T10:00:00Z"' "non_monotonic_chronology"
expect_mut_hold "refuses teardown dwell exceeding 4h" '.postgres_restore.teardown_completed_at = "2026-12-28T14:00:01Z" | .generated_at = "2026-12-28T14:01:00Z"' "teardown_dwell_exceeds_4h"

# 6. Target isolation & Chapter V EEA residency
expect_mut_hold "refuses target_project_ref targeting prod ifsccnjhymdmidffkzhl" '.postgres_restore.target_project_ref = "ifsccnjhymdmidffkzhl"' "target_project_ref_targets_production"
expect_mut_hold "refuses non-isolated target_environment" '.postgres_restore.target_environment = "production"' "target_environment_not_isolated_nonprod"
expect_mut_hold "refuses production_mutated=true" '.postgres_restore.production_mutated = true' "production_mutated_forbidden"
expect_mut_hold "refuses non-EEA target_region (us-east-1)" '.postgres_restore.target_region = "us-east-1"' "target_region_outside_eea_allowlist"
expect_mut_hold "refuses wrong source_region" '.postgres_restore.source_region = "us-west-1"' "invalid_source_region"

# 7. Arm (a) Postgres integrity, RLS, WORM, RTO/RPO, teardown
expect_mut_hold "refuses pitr_enabled=true (contradicts OD-12)" '.postgres_restore.pitr_enabled = true' "pitr_enabled_mismatch_od12"
expect_mut_hold "refuses migration_head mismatch vs expected" '.postgres_restore.expected_migration_head = "212_opencode_offboarding_state"' "migration_head_mismatch_expected"
expect_grade "refuses migration_head mismatch vs CLI --expected-migration-head" 1 "migration_head_mismatch_cli" "$T/valid.json" --expected-migration-head "214_future_migration"
expect_mut_hold "refuses tables_missing_rls > 0" '.postgres_restore.tables_missing_rls = 1' "tables_missing_rls_nonzero"
expect_mut_hold "refuses tables_with_force_rls > 0" '.postgres_restore.tables_with_force_rls = 1' "tables_with_force_rls_nonzero"
expect_mut_hold "refuses shape_iv_zero_policy_verified=false" '.postgres_restore.shape_iv_zero_policy_verified = false' "shape_iv_zero_policy_unverified"
expect_mut_hold "refuses shape_iv_client_grants > 0" '.postgres_restore.shape_iv_client_grants = 1' "shape_iv_client_grants_nonzero"
expect_mut_hold "refuses unpinned is_workspace_member helper" '.postgres_restore.is_workspace_member_definer_pinned = false' "is_workspace_member_definer_unpinned"
expect_mut_hold "refuses worm_trigger_function_count != 26" '.postgres_restore.worm_trigger_function_count = 25' "worm_trigger_function_count_mismatch"
expect_mut_hold "refuses worm_guarded_ledger_count != 26" '.postgres_restore.worm_guarded_ledger_count = 25' "worm_guarded_ledger_count_mismatch"
expect_mut_hold "refuses unblocked WORM negative mutation probe" '.postgres_restore.worm_negative_mutation_probe_blocked = false' "worm_negative_probe_not_blocked"
expect_mut_hold "refuses non-WORM SQLSTATE on negative probe" '.postgres_restore.worm_negative_mutation_sqlstate = "23505"' "worm_negative_probe_invalid_sqlstate"
expect_mut_hold "refuses zero auth_users_count" '.postgres_restore.auth_users_count = 0' "auth_users_count_not_positive"
expect_mut_hold "refuses byok_ciphertext_rows_intact=false" '.postgres_restore.byok_ciphertext_rows_intact = false' "byok_ciphertext_rows_not_intact"
expect_mut_hold "refuses rto_seconds == 0" '.postgres_restore.rto_seconds = 0' "rto_seconds_out_of_bounds"
expect_mut_hold "refuses rto_seconds > 14400" '.postgres_restore.rto_seconds = 14401' "rto_seconds_out_of_bounds"
expect_mut_hold "refuses rpo_seconds > 129600" '.postgres_restore.rpo_seconds = 129601' "rpo_seconds_out_of_bounds"
expect_mut_hold "refuses unverified target deletion" '.postgres_restore.teardown.target_deleted_verified = false' "teardown_target_deletion_unverified"
expect_mut_hold "refuses surviving_restore_targets > 0" '.postgres_restore.teardown.surviving_restore_targets = 1' "teardown_surviving_restore_targets_nonzero"
expect_mut_hold "refuses local_artifacts_shredded=false" '.postgres_restore.teardown.local_artifacts_shredded = false' "teardown_local_artifacts_not_shredded"

# 8. Arm (b) R2 live header proof
expect_mut_hold "refuses wrong R2 script" '.r2_header_proof.script = "scripts/other.sh"' "r2_invalid_script"
expect_mut_hold "refuses wrong R2 bucket_class" '.r2_header_proof.bucket_class = "git-data"' "r2_invalid_bucket_class"
expect_mut_hold "refuses unverified Soleur endpoint" '.r2_header_proof.soleur_endpoint_verified = false' "r2_soleur_endpoint_unverified"
expect_mut_hold "refuses R2 passphrase mismatch" '.r2_header_proof.passphrase_test = "mismatch"' "r2_passphrase_test_not_ok"
expect_mut_hold "refuses R2 neg_control not refused" '.r2_header_proof.neg_control = "UNEXPECTED-OK"' "r2_neg_control_not_refused"
expect_mut_hold "refuses R2 tmpfs_shm_only=false" '.r2_header_proof.tmpfs_shm_only = false' "r2_tmpfs_shm_only_required"
expect_mut_hold "refuses R2 matched_count > header_count" '.r2_header_proof.matched_count = 2' "r2_matched_exceeds_header_count"
expect_mut_hold "refuses full UUID in uuid_prefix (LC-02)" '.r2_header_proof.uuid_prefix = "11111111-2222-3333-4444-555555555555"' "lc02_full_uuid_outside_allowlist"

# 9. Arm (c) Synthetic LUKS2 proof
expect_mut_hold "refuses synthetic_only=false" '.synthetic_luks_proof.synthetic_only = false' "synth_not_synthetic_only"
expect_mut_hold "refuses weak key_size_bits=256" '.synthetic_luks_proof.key_size_bits = 256' "synth_key_size_not_512"
expect_mut_hold "refuses post_wipe_open_refused=false" '.synthetic_luks_proof.post_wipe_open_refused = false' "synth_post_wipe_open_not_refused"
expect_mut_hold "refuses mismatched pre/post sentinel SHA-256" '.synthetic_luks_proof.post_restore_sentinel_sha256 = "3333333333333333333333333333333333333333333333333333333333333333"' "synth_sentinel_sha256_mismatch"
expect_mut_hold "refuses cleanup_shredded=false" '.synthetic_luks_proof.cleanup_shredded = false' "synth_cleanup_not_shredded"

# 10. Arm (d) Scope-boundary anti-overclaim booleans
expect_mut_hold "refuses over-claiming supabase_storage_covered=true" '.scope_boundary.supabase_storage_covered = true' "scope_supabase_storage_overclaimed"
expect_mut_hold "refuses over-claiming workspaces_luks_payload_backed_up=true" '.scope_boundary.workspaces_luks_payload_backed_up = true' "scope_workspaces_luks_payload_overclaimed"
expect_mut_hold "refuses hiding workspaces_luks legacy residual" '.scope_boundary.workspaces_luks_legacy_residual_disclosed = false' "scope_workspaces_luks_legacy_residual_undisclosed"
expect_mut_hold "refuses git_data_store_mutated_by_web1_replace=true" '.scope_boundary.git_data_store_mutated_by_web1_replace = true' "scope_git_data_store_mutated"
expect_mut_hold "refuses risk-acceptance waiver" '.scope_boundary.zero_risk_acceptance_waiver_used = false' "scope_risk_acceptance_waiver_forbidden"
expect_mut_hold "refuses external posture claims" '.scope_boundary.external_posture_claims_made = true' "scope_external_posture_claims_forbidden"

# 11. Recursive LC-02 redaction scan (synthetic canaries; also assert zero canary echo)
check_lc02_no_echo() {
  local label="$1" jq_expr="$2" want_reason="$3" canary="$4"
  local f="$T/lc02-$cases.json" out="" rc=0
  jq "$jq_expr" "$T/valid.json" > "$f"
  out="$(web1_g2_grade_restore_evidence "$f" --now "$NOW_FIXED" 2>&1)" || rc=$?
  cases=$((cases + 1))
  if [[ "$rc" -eq 1 && "$out" == *"$want_reason"* && "$out" != *"$canary"* ]]; then
    pass "$label"
  else
    fail "$label (rc=$rc reason='$want_reason' canary_leaked=$([[ "$out" == *"$canary"* ]] && echo yes || echo no) out='$out')"
  fi
}

_c_dp="dp.""st.""synth_canary_0000"
_c_sbp="sbp""_synth_canary_0000"
_c_jwt="eyJ""hbGciOiJIUzI1NiJ9.synth"
_c_pg="postgres""ql://u"":""p@h/db"
check_lc02_no_echo "LC-02 refuses email address without echoing it" '.bundle_id = "synth-alice@example.invalid"' "lc02_email_detected" "synth-alice@example.invalid"
check_lc02_no_echo "LC-02 refuses Doppler token prefix without echoing it" ".bundle_id = \"${_c_dp}\"" "lc02_secret_or_connstring_detected" "$_c_dp"
check_lc02_no_echo "LC-02 refuses Supabase sbp_ token without echoing it" ".bundle_id = \"${_c_sbp}\"" "lc02_secret_or_connstring_detected" "$_c_sbp"
check_lc02_no_echo "LC-02 refuses JWT token without echoing it" ".bundle_id = \"${_c_jwt}\"" "lc02_secret_or_connstring_detected" "eyJhbGci"
check_lc02_no_echo "LC-02 refuses postgresql:// connstring without echoing it" ".bundle_id = \"${_c_pg}\"" "lc02_secret_or_connstring_detected" "postgresql://"
check_lc02_no_echo "LC-02 refuses IPv4 literal without echoing it" '.bundle_id = "10.0.1.70"' "lc02_ipv4_literal" "10.0.1.70"
check_lc02_no_echo "LC-02 refuses scsi-0HC_Volume_ device literal" '.bundle_id = "scsi-0HC_Volume_9000001"' "lc02_forbidden_dump_or_exec_token" "scsi-0HC_Volume_9000001"
check_lc02_no_echo "LC-02 refuses PGDMP dump marker" '.bundle_id = "PGDMP-header-canary"' "lc02_forbidden_dump_or_exec_token" "PGDMP"
check_lc02_no_echo "LC-02 refuses ssh command token" '.bundle_id = "ssh root@host"' "lc02_forbidden_dump_or_exec_token" "ssh root"
check_lc02_no_echo "LC-02 refuses 64-hex token outside allowlisted SHA keys" '.bundle_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"' "lc02_hex64_outside_allowlist" "aaaaaaaaaaaaaaaa"

# 12. Runbook PR #13531 wording, no-SSH, and Ref #14081 hygiene checks
cases=$((cases + 1))
if [[ -r "$RUNBOOK" ]] && grep -qF 'Ref #14081' "$RUNBOOK" && ! grep -qiE '(Closes|Fixes|Resolves)[[:space:]]+#14081\b' "$RUNBOOK"; then
  pass "runbook references Ref #14081 and never auto-closes #14081"
else
  fail "runbook missing Ref #14081 or contains auto-close keyword for #14081"
fi

cases=$((cases + 1))
if ! grep -qiE 'satisfies GDPR Article 32|compliant with GDPR|TOM 9 is fulfilled|no personal data can be lost|all personal data is backed up|every database table has RLS' "$RUNBOOK"; then
  pass "runbook avoids PR #13531 legal-certification prose and unscoped universal quantifiers"
else
  fail "runbook contains forbidden PR #13531 legal-certification or unscoped universal quantifier phrase"
fi

cases=$((cases + 1))
if ! grep -qE '^[[:space:]]*(ssh[[:space:]]|docker[[:space:]]+exec|journalctl[[:space:]])' "$RUNBOOK"; then
  pass "runbook prescribes zero SSH / docker exec / journalctl commands"
else
  fail "runbook contains forbidden SSH / docker exec / journalctl command"
fi

cases=$((cases + 1))
if ! grep -qE 'scsi-0HC_Volume_[0-9]+|\b[0-9]{9}\b' "$RUNBOOK"; then
  pass "runbook contains zero literal Hetzner numeric device/server IDs (LC-02)"
else
  fail "runbook contains literal Hetzner numeric device/server ID"
fi

# Verify embedded template JSON inside the runbook itself grades cleanly as PASS
python3 - "$RUNBOOK" "$T/runbook-template.json" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"```json\n(.*?)\n```", txt, re.S)
if not m:
    raise SystemExit("no json code block in runbook")
open(sys.argv[2], "w", encoding="utf-8").write(m.group(1) + "\n")
PY
expect_grade "runbook embedded JSON template passes web1_g2_grade_restore_evidence" 0 "VERDICT=PASS" "$T/runbook-template.json"

MIN_CASES=80
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] case count %d below MIN_CASES %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'test-web1-g2-restore-evidence-gate: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'test-web1-g2-restore-evidence-gate: PASS (%d/%d)\n' "$passes" "$cases"
