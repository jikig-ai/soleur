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
TOM4_SCRIPT="$ROOT/scripts/check-tom4-rls-posture.sh"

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

# Full caller-shell safety check before & after sourcing the library (ADR-129)
TRAPS_BEFORE="$(trap -p)"
FLAGS_BEFORE="$-"
SHOPT_BEFORE="$(shopt -p)"
VARS_BEFORE="$(compgen -v | sort)"
# shellcheck source=tests/scripts/lib/web1-g2-restore-evidence-gate.sh
source "$GATE_LIB"
TRAPS_AFTER="$(trap -p)"
FLAGS_AFTER="$-"
SHOPT_AFTER="$(shopt -p)"
VARS_AFTER="$(compgen -v | sort)"

cases=$((cases + 1))
if [[ "$TRAPS_BEFORE" == "$TRAPS_AFTER" ]]; then
  pass "sourcing gate library installs zero caller-visible traps (ADR-129)"
else
  fail "sourcing gate library modified caller traps: before=[$TRAPS_BEFORE] after=[$TRAPS_AFTER]"
fi

cases=$((cases + 1))
if [[ "$FLAGS_BEFORE" == "$FLAGS_AFTER" && "$SHOPT_BEFORE" == "$SHOPT_AFTER" ]]; then
  pass "sourcing gate library preserves caller set flags and shopt options (ADR-129)"
else
  fail "sourcing gate library altered caller shell options (flags: $FLAGS_BEFORE -> $FLAGS_AFTER)"
fi

cases=$((cases + 1))
leaked_vars="$(comm -13 <(printf '%s\n' "$VARS_BEFORE") <(printf '%s\n' "$VARS_AFTER") | grep -vE '^(TRAPS_AFTER|FLAGS_AFTER|SHOPT_AFTER|VARS_BEFORE|VARS_AFTER|_)$' || true)"
if [[ -z "$leaked_vars" ]]; then
  pass "sourcing gate library leaks zero global variables (ADR-129)"
else
  fail "sourcing gate library leaked global vars: $leaked_vars"
fi

NOW_FIXED="2026-12-28T12:00:00Z"

# Synthesized canonical passing bundle (zero real PII, zero secrets, zero prod Hetzner IDs, non-degenerate hashes)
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
    "r2_manifest_sha256": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90",
    "g6_owner_classification_verified": true,
    "arms_length_customer_accounts": 0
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
    "manifest_sha256": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90",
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
    "pre_wipe_sentinel_sha256": "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0",
    "post_restore_sentinel_sha256": "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0",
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

must_jq() {
  local expr="$1" src="$2" dst="$3"
  assert_fixture_dir "$dst"
  if ! jq "$expr" "$src" > "$dst"; then
    printf '[FATAL] jq failed for expr: %s\n' "$expr" >&2
    exit 1
  fi
}

expect_grade() {
  local label="$1" want_rc="$2" want_needle="$3" file="$4"
  shift 4
  local out="" got_rc=0
  out="$(web1_g2_grade_restore_evidence "$file" --now "$NOW_FIXED" "$@" 2>&1)" || got_rc=$?
  cases=$((cases + 1))
  if [[ "$got_rc" -eq "$want_rc" && "$out" == *"$want_needle"* ]]; then
    if [[ "$want_rc" -eq 0 && "$out" != *"VERDICT=PASS"* ]]; then
      fail "$label (rc=0 missing VERDICT=PASS: out='$out')"
    elif [[ "$want_rc" -eq 1 && "$out" != *"VERDICT=HOLD"* ]]; then
      fail "$label (rc=1 missing VERDICT=HOLD: out='$out')"
    elif [[ "$want_rc" -eq 1 && "$out" != *"reason="* ]]; then
      fail "$label (rc=1 missing singular reason=: out='$out')"
    else
      pass "$label"
    fi
  else
    fail "$label (want rc=$want_rc needle='$want_needle', got rc=$got_rc out='$out')"
  fi
}

expect_mut_hold() {
  local label="$1" jq_expr="$2" want_needle="$3"
  local f="$T/mut-$cases.json"
  must_jq "$jq_expr" "$T/valid.json" "$f"
  expect_grade "$label" 1 "$want_needle" "$f"
}

# 1. Positive controls, strict-mode caller safety, & custom CLI options
expect_grade "canonical valid bundle passes with factual verdict tokens" 0 "VERDICT=PASS restore_drill_verified=true ref_issue=14081" "$T/valid.json"
expect_grade "canonical valid bundle passes with explicit --expected-migration-head" 0 "worm_triggers=26/26" "$T/valid.json" --expected-migration-head "213_opencode_offboarding_legal_hold_hardening"

must_jq '.postgres_restore.worm_negative_mutation_sqlstate = "42501" | .postgres_restore.target_region = "eu-central-1"' "$T/valid.json" "$T/valid-42501.json"
expect_grade "admits 42501 WORM SQLSTATE and EEA eu-central-1 target region" 0 "target_region=eu-central-1" "$T/valid-42501.json"

must_jq '.postgres_restore.target_region = "eu-west-3"' "$T/valid.json" "$T/valid-euwest3.json"
expect_grade "admits Supabase EEA eu-west-3 target region" 0 "target_region=eu-west-3" "$T/valid-euwest3.json"

must_jq '.bundle_id = "11111111-2222-3333-4444-555555555555"' "$T/valid.json" "$T/valid-uuid-bundle.json"
expect_grade "admits UUID-shaped non-PII bundle_id (exact-path allowlist)" 0 "VERDICT=PASS" "$T/valid-uuid-bundle.json"

must_jq '.postgres_restore.worm_trigger_function_count = 27 | .postgres_restore.worm_guarded_ledger_count = 27' "$T/valid.json" "$T/valid-worm27.json"
expect_grade "supports custom --expected-worm-count override" 0 "worm_triggers=27/27" "$T/valid-worm27.json" --expected-worm-count 27

# Sourcing and running under strict set -euo pipefail
rc_strict=0
out_strict="$(bash -c "set -euo pipefail; source '$GATE_LIB'; web1_g2_grade_restore_evidence '$T/valid.json' --now '$NOW_FIXED'" 2>&1)" || rc_strict=$?
cases=$((cases + 1))
if [[ "$rc_strict" -eq 0 && "$out_strict" == *"VERDICT=PASS"* ]]; then
  pass "sourcing and grading cleanly under caller set -euo pipefail (ADR-129)"
else
  fail "strict set -euo pipefail failed (rc=$rc_strict out=$out_strict)"
fi

# Caller-shell non-exit proof (in-process call returning 1 does not kill shell)
rc_inproc=0
web1_g2_grade_restore_evidence "$T/does-not-exist.json" --now "$NOW_FIXED" >/dev/null 2>&1 || rc_inproc=$?
cases=$((cases + 1))
if [[ "$rc_inproc" -eq 1 ]]; then
  pass "in-process HOLD returns 1 without terminating caller shell"
else
  fail "in-process HOLD expected rc=1, got rc=$rc_inproc"
fi

# 2. CLI usage-error contract (rc=64) & file/input guards (rc=1)
expect_usage_64() {
  local label="$1" want_needle="$2"
  shift 2
  local out="" got_rc=0
  out="$(web1_g2_grade_restore_evidence "$@" 2>&1)" || got_rc=$?
  cases=$((cases + 1))
  if [[ "$got_rc" -eq 64 && "$out" == *"VERDICT=HOLD stage=usage reason=$want_needle"* ]]; then
    pass "$label"
  else
    fail "$label (want rc=64 reason='$want_needle', got rc=$got_rc out='$out')"
  fi
}

expect_usage_64 "CLI usage rc=64 on missing evidence path" "missing_evidence_path"
expect_usage_64 "CLI usage rc=64 on missing --now value" "missing_now_value" "$T/valid.json" --now
expect_usage_64 "CLI usage rc=64 on missing --expected-migration-head value" "missing_migration_head_value" "$T/valid.json" --expected-migration-head
expect_usage_64 "CLI usage rc=64 on missing --expected-worm-count value" "missing_worm_count_value" "$T/valid.json" --expected-worm-count
expect_usage_64 "CLI usage rc=64 on unknown CLI flag" "unknown_argument" "$T/valid.json" --bogus-flag
expect_usage_64 "CLI usage rc=64 on invalid --expected-worm-count=0" "invalid_worm_count" "$T/valid.json" --expected-worm-count 0
expect_usage_64 "CLI usage rc=64 on non-numeric --expected-worm-count" "invalid_worm_count" "$T/valid.json" --expected-worm-count abc
expect_usage_64 "CLI usage rc=64 on invalid --now timestamp" "invalid_now_timestamp" "$T/valid.json" --now "not-a-timestamp"
expect_usage_64 "CLI usage rc=64 on invalid --expected-migration-head" "invalid_expected_migration_head" "$T/valid.json" --expected-migration-head "bad-head"

ln -s "$T/valid.json" "$T/symlink.json"
expect_grade "refuses symlink evidence_path (fail-closed input guard)" 1 "evidence_symlink_forbidden" "$T/symlink.json"
expect_grade "refuses /proc/* synthetic-fs path" 1 "evidence_synthetic_fs_forbidden" "/proc/self/environ"

python3 -I - "$T/oversize.json" <<'PY'
import sys
with open(sys.argv[1], "wb") as fh:
    fh.write(b"{" + b" " * 263000 + b"}")
PY
expect_grade "refuses oversize (>256 KiB) evidence file" 1 "evidence_file_too_large" "$T/oversize.json"

# 3. Xtrace & BASH_XTRACEFD refusal (rc 78 — source-time, post-source call, and direct exec)
rc_xt=0
out_xt="$(bash -xc "source '$GATE_LIB'" 2>&1)" || rc_xt=$?
cases=$((cases + 1))
if [[ "$rc_xt" -eq 78 && "$out_xt" == *"xtrace_refused"* ]]; then
  pass "sourcing under set -x refuses with rc 78"
else
  fail "set -x source refusal failed (rc=$rc_xt out=$out_xt)"
fi

rc_xfd=0
out_xfd="$(BASH_XTRACEFD=2 bash -c "source '$GATE_LIB'" 2>&1)" || rc_xfd=$?
cases=$((cases + 1))
if [[ "$rc_xfd" -eq 78 && "$out_xfd" == *"xtrace_fd_refused"* ]]; then
  pass "sourcing under BASH_XTRACEFD refuses with rc 78"
else
  fail "BASH_XTRACEFD source refusal failed (rc=$rc_xfd out=$out_xfd)"
fi

rc_post_xt=0
out_post_xt="$(bash -c "source '$GATE_LIB'; set -x; web1_g2_grade_restore_evidence '$T/valid.json' --now '$NOW_FIXED'" 2>&1)" || rc_post_xt=$?
cases=$((cases + 1))
if [[ "$rc_post_xt" -eq 78 && "$out_post_xt" == *"xtrace_refused"* ]]; then
  pass "post-source call under set -x refuses with rc 78"
else
  fail "post-source set -x refusal failed (rc=$rc_post_xt out=$out_post_xt)"
fi

rc_post_xfd=0
out_post_xfd="$(bash -c "source '$GATE_LIB'; BASH_XTRACEFD=2 web1_g2_grade_restore_evidence '$T/valid.json' --now '$NOW_FIXED'" 2>&1)" || rc_post_xfd=$?
cases=$((cases + 1))
if [[ "$rc_post_xfd" -eq 78 && "$out_post_xfd" == *"xtrace_fd_refused"* ]]; then
  pass "post-source call under BASH_XTRACEFD refuses with rc 78"
else
  fail "post-source BASH_XTRACEFD refusal failed (rc=$rc_post_xfd out=$out_post_xfd)"
fi

rc_direct_xt=0
out_direct_xt="$(bash -x "$GATE_LIB" 2>&1)" || rc_direct_xt=$?
cases=$((cases + 1))
if [[ "$rc_direct_xt" -eq 78 && "$out_direct_xt" == *"xtrace_refused"* ]]; then
  pass "direct execution under set -x exits 78 (not return-outside-function rc 2)"
else
  fail "direct execution under set -x failed (rc=$rc_direct_xt out=$out_direct_xt)"
fi

# 4. Strict JSON, recursion/type safety, & closed schema checks
printf '\xef\xbb\xbf' | cat - "$T/valid.json" > "$T/bom.json"
expect_grade "refuses UTF-8 BOM" 1 "utf8_bom_forbidden" "$T/bom.json"

printf '\xff\xfeinvalid\n' > "$T/badutf8.json"
expect_grade "refuses invalid UTF-8 bytes" 1 "invalid_utf8" "$T/badutf8.json"

printf '{"schema":"soleur.web1_g2_restore_evidence.v1","schema":"soleur.web1_g2_restore_evidence.v1"}\n' > "$T/dup.json"
expect_grade "refuses duplicate JSON keys" 1 "duplicate_json_key" "$T/dup.json"

sed 's/"rto_seconds": 2520/"rto_seconds": NaN/' "$T/valid.json" > "$T/nan.json"
expect_grade "refuses non-standard JSON NaN" 1 "malformed_or_nonstandard_json" "$T/nan.json"

sed 's/"rto_seconds": 2520/"rto_seconds": Infinity/' "$T/valid.json" > "$T/inf.json"
expect_grade "refuses non-standard JSON Infinity" 1 "malformed_or_nonstandard_json" "$T/inf.json"

sed 's/"g2-synth-bundle-20261228"/"g2-synth-\\ud800-bundle"/' "$T/valid.json" > "$T/surrogate.json"
expect_grade "refuses lone UTF-16 surrogate in value" 1 "lc02_lone_surrogate" "$T/surrogate.json"

printf '{"\\ud800": "x"}\n' > "$T/surrogate-key.json"
expect_grade "refuses lone UTF-16 surrogate in JSON key cleanly (no crash)" 1 "lc02_lone_surrogate_key" "$T/surrogate-key.json"

python3 -I - "$T/deep-nested.json" <<'PY'
import sys
# 5000 nested objects: triggers RecursionError on Python <=3.12 or MAX_JSON_DEPTH=32 on Python 3.13+
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    fh.write('{"a":' * 5000 + '1' + '}' * 5000)
PY
rc_deep=0
out_deep="$(web1_g2_grade_restore_evidence "$T/deep-nested.json" --now "$NOW_FIXED" 2>&1)" || rc_deep=$?
cases=$((cases + 1))
if [[ "$rc_deep" -eq 1 && "$out_deep" == *"VERDICT=HOLD"* && "$out_deep" != *"Traceback"* && ( "$out_deep" == *"malformed_or_nonstandard_json"* || "$out_deep" == *"lc02_max_nesting_depth_exceeded"* ) ]]; then
  pass "refuses deeply nested JSON cleanly without RecursionError traceback"
else
  fail "deeply nested JSON failed unexpectedly (rc=$rc_deep out='$out_deep')"
fi

python3 -I - "$T/deep-obj.json" <<'PY'
import sys
# 50 nested objects exceeds MAX_JSON_DEPTH=32 in scan_lc02 -> clean VERDICT=HOLD
s = '{"a":' * 50 + '1' + '}' * 50
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    fh.write(s)
PY
expect_grade "refuses >32-level nested object in LC-02 scan cleanly" 1 "lc02_max_nesting_depth_exceeded" "$T/deep-obj.json"

printf '[]\n' > "$T/array.json"
expect_grade "refuses non-object JSON root" 1 "root_not_object" "$T/array.json"

expect_mut_hold "refuses missing required key" 'del(.bundle_id)' "missing_key:root.bundle_id"
expect_mut_hold "refuses non-object nested section" '.postgres_restore = "bad"' "expected_object:postgres_restore"
expect_mut_hold "refuses unknown extra top-level key without echoing raw key" '.smuggled_extra_name = "x"' "unknown_key:root.<unknown_key>"
expect_mut_hold "refuses unknown extra nested key without echoing raw key" '.postgres_restore.extra_nested_name = 1' "unknown_key:postgres_restore.<unknown_key>"
expect_mut_hold "refuses unhashable array in target_region cleanly (no TypeError)" '.postgres_restore.target_region = ["eu-west-1"]' "target_region_outside_eea_allowlist"
expect_mut_hold "refuses unhashable object in worm_negative_mutation_sqlstate cleanly" '.postgres_restore.worm_negative_mutation_sqlstate = {}' "worm_negative_probe_invalid_sqlstate"
expect_mut_hold "refuses boolean false coerced as 0 surviving_restore_targets" '.postgres_restore.teardown.surviving_restore_targets = false' "teardown_surviving_restore_targets_nonzero"
expect_mut_hold "refuses boolean false coerced as 0 tables_missing_rls" '.postgres_restore.tables_missing_rls = false' "tables_missing_rls_nonzero"

# 5. Execution mode, Condition C3 anti-placeholder, & regex anchor security (\A...\Z + ASCII digits)
expect_mut_hold "refuses wrong schema" '.schema = "soleur.other.v1"' "invalid_schema_id"
expect_mut_hold "refuses wrong ref_issue" '.ref_issue = 99999' "invalid_ref_issue"
expect_mut_hold "refuses invalid bundle_id shape" '.bundle_id = "short"' "invalid_bundle_id"
expect_mut_hold "refuses placeholder token example in bundle_id (C3)" '.bundle_id = "g2-drill-example-20261228"' "bundle_id_placeholder_forbidden"
expect_mut_hold "refuses placeholder token template in bundle_id (C3)" '.bundle_id = "g2-drill-template-20261228"' "bundle_id_placeholder_forbidden"
expect_mut_hold "refuses execution_mode=template_placeholder (C3)" '.execution_mode = "template_placeholder"' "invalid_execution_mode"
expect_mut_hold "refuses execution_mode=dry_run" '.execution_mode = "dry_run"' "invalid_execution_mode"
expect_mut_hold "refuses execution_mode=synthesized" '.execution_mode = "synthesized"' "invalid_execution_mode"
expect_mut_hold "refuses ssh_used=true" '.ssh_used = true' "ssh_used_forbidden"

# Trailing newline regex bypass & Unicode digit attacks (Sec P1-1 / Test P1-1)
expect_mut_hold "refuses trailing newline on prod target_project_ref" '.postgres_restore.target_project_ref = "ifsccnjhymdmidffkzhl\n"' "invalid_target_project_ref_shape"
expect_mut_hold "refuses substring spoofing prod target_project_ref" '.postgres_restore.target_project_ref = "pre_ifsccnjhymdmidffkzhl"' "target_project_ref_targets_production"
expect_mut_hold "refuses trailing newline on migration_head" '.postgres_restore.migration_head = "213_opencode_offboarding_legal_hold_hardening\n" | .postgres_restore.expected_migration_head = "213_opencode_offboarding_legal_hold_hardening\n" | .same_day_recheck.prd_migration_head = "213_opencode_offboarding_legal_hold_hardening\n"' "invalid_migration_head"
expect_mut_hold "refuses trailing newline on r2.uuid_prefix" '.r2_header_proof.uuid_prefix = "a1b2c3d4\n"' "r2_invalid_uuid_prefix"
expect_mut_hold "refuses fullwidth Unicode digits in migration_head" '.postgres_restore.migration_head = "２１３_slug" | .postgres_restore.expected_migration_head = "２１３_slug" | .same_day_recheck.prd_migration_head = "２１３_slug"' "invalid_migration_head"

# Degenerate all-same-char SHA-256 digests (Condition C3)
expect_mut_hold "refuses degenerate all-1s manifest_sha256 (C3)" '.same_day_recheck.r2_manifest_sha256 = "1111111111111111111111111111111111111111111111111111111111111111" | .r2_header_proof.manifest_sha256 = "1111111111111111111111111111111111111111111111111111111111111111"' "r2_degenerate_manifest_sha256"
expect_mut_hold "refuses degenerate all-2s sentinel_sha256 (C3)" '.synthetic_luks_proof.pre_wipe_sentinel_sha256 = "2222222222222222222222222222222222222222222222222222222222222222" | .synthetic_luks_proof.post_restore_sentinel_sha256 = "2222222222222222222222222222222222222222222222222222222222222222"' "synth_degenerate_pre_wipe_sentinel_sha256"

# 6. Freshness, chronology, same-day re-check, & Condition C2 invariants
expect_grade "refuses drill older than 7 days (> 168h)" 1 "drill_stale_over_7d" "$T/valid.json" --now "2027-01-05T12:00:00Z"
expect_mut_hold "refuses expired valid_until" '.valid_until = "2026-12-28T11:59:59Z"' "bundle_expired_valid_until"
expect_mut_hold "refuses valid_until beyond 7d after restore_completed_at" '.valid_until = "2027-01-05T11:00:00Z"' "valid_until_exceeds_7d_ceiling"
expect_mut_hold "refuses future timestamp skew > 5m" '.generated_at = "2026-12-28T12:06:00Z"' "future_timestamp_skew:generated_at"
expect_mut_hold "refuses non-UTC offset timestamp" '.generated_at = "2026-12-28T11:30:00+01:00"' "invalid_utc_timestamp:generated_at"
expect_mut_hold "refuses same_day_recheck older than 24h" '.same_day_recheck.checked_at = "2026-12-27T11:59:59Z"' "same_day_recheck_stale_over_24h"
expect_mut_hold "refuses same_day checked_at before teardown_completed_at" '.same_day_recheck.checked_at = "2026-12-28T11:10:00Z"' "same_day_checked_before_teardown"
expect_mut_hold "refuses same_day checked_at after generated_at" '.same_day_recheck.checked_at = "2026-12-28T11:35:00Z"' "same_day_checked_after_generated"
expect_mut_hold "refuses same_day prd backup not COMPLETED" '.same_day_recheck.prd_latest_backup_status = "PENDING"' "same_day_prd_backup_not_completed"
expect_mut_hold "refuses same_day prd backup non-physical" '.same_day_recheck.prd_latest_backup_is_physical = false' "same_day_prd_backup_not_physical"
expect_mut_hold "refuses same_day prd backup age > 36h" '.same_day_recheck.prd_latest_backup_age_seconds = 129601' "same_day_prd_backup_age_out_of_bounds"
expect_mut_hold "refuses same_day migration_head drift" '.same_day_recheck.prd_migration_head = "214_new_migration"' "same_day_migration_head_drift"
expect_mut_hold "refuses same_day r2_manifest_sha256 drift" '.same_day_recheck.r2_manifest_sha256 = "b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90a1"' "same_day_r2_manifest_drift"
expect_mut_hold "refuses Condition C2 g6_owner_classification_verified=false" '.same_day_recheck.g6_owner_classification_verified = false' "same_day_g6_classification_unverified"
expect_mut_hold "refuses Condition C2 arms_length_customer_accounts=1" '.same_day_recheck.arms_length_customer_accounts = 1' "same_day_arms_length_customers_nonzero"
expect_mut_hold "refuses Condition C2 bool coercion arms_length_customer_accounts=false" '.same_day_recheck.arms_length_customer_accounts = false' "same_day_arms_length_customers_nonzero"
expect_mut_hold "refuses non-monotonic restore chronology" '.postgres_restore.restore_completed_at = "2026-12-28T10:00:00Z"' "non_monotonic_chronology"
expect_mut_hold "refuses teardown dwell exceeding 4h" '.postgres_restore.teardown_completed_at = "2026-12-28T14:00:01Z" | .same_day_recheck.checked_at = "2026-12-28T14:00:30Z" | .generated_at = "2026-12-28T14:01:00Z"' "teardown_dwell_exceeds_4h"
expect_mut_hold "refuses measured restore duration > 4h RTO" '.postgres_restore.restore_completed_at = "2026-12-28T14:00:01Z" | .postgres_restore.verify_completed_at = "2026-12-28T14:01:00Z" | .postgres_restore.teardown_completed_at = "2026-12-28T14:02:00Z" | .same_day_recheck.checked_at = "2026-12-28T14:02:30Z" | .generated_at = "2026-12-28T14:03:00Z"' "measured_restore_duration_exceeds_rto"
expect_mut_hold "refuses measured backup age > 36h RPO" '.postgres_restore.backup_created_at = "2026-12-26T21:59:59Z"' "measured_backup_age_exceeds_rpo"
expect_mut_hold "refuses falsified rto_seconds mismatched with measured timestamps" '.postgres_restore.rto_seconds = 60' "rto_seconds_timestamp_mismatch"
expect_mut_hold "refuses falsified rpo_seconds mismatched with measured timestamps" '.postgres_restore.rpo_seconds = 60' "rpo_seconds_timestamp_mismatch"

# 7. Target isolation & Chapter V EEA residency
expect_mut_hold "refuses wrong source_project_ref" '.postgres_restore.source_project_ref = "otherref123456789012"' "invalid_source_project_ref"
expect_mut_hold "refuses invalid target_project_ref shape" '.postgres_restore.target_project_ref = "BAD!"' "invalid_target_project_ref_shape"
expect_mut_hold "refuses target_project_ref targeting prod ifsccnjhymdmidffkzhl" '.postgres_restore.target_project_ref = "ifsccnjhymdmidffkzhl"' "target_project_ref_targets_production"
expect_mut_hold "refuses non-isolated target_environment" '.postgres_restore.target_environment = "production"' "target_environment_not_isolated_nonprod"
expect_mut_hold "refuses production_mutated=true" '.postgres_restore.production_mutated = true' "production_mutated_forbidden"
expect_mut_hold "refuses non-EEA target_region (us-east-1)" '.postgres_restore.target_region = "us-east-1"' "target_region_outside_eea_allowlist"
expect_mut_hold "refuses non-Supabase Hetzner DC hel1 in postgres target_region" '.postgres_restore.target_region = "hel1"' "target_region_outside_eea_allowlist"
expect_mut_hold "refuses wrong source_region" '.postgres_restore.source_region = "us-west-1"' "invalid_source_region"

# 8. Arm (a) Postgres integrity, RLS, WORM, RTO/RPO, teardown
expect_mut_hold "refuses wrong backup_type" '.postgres_restore.backup_type = "logical_dump"' "invalid_backup_type"
expect_mut_hold "refuses backup_status != COMPLETED" '.postgres_restore.backup_status = "FAILED"' "backup_status_not_completed"
expect_mut_hold "refuses pitr_enabled=true (contradicts OD-12)" '.postgres_restore.pitr_enabled = true' "pitr_enabled_mismatch_od12"
expect_mut_hold "refuses migration_head mismatch vs expected" '.postgres_restore.expected_migration_head = "212_opencode_offboarding_state"' "migration_head_mismatch_expected"
expect_grade "refuses migration_head mismatch vs CLI --expected-migration-head" 1 "migration_head_mismatch_cli" "$T/valid.json" --expected-migration-head "214_future_migration"
expect_mut_hold "refuses public_table_count < 1" '.postgres_restore.public_table_count = 0' "invalid_public_table_count"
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
expect_mut_hold "refuses zero public_users_count" '.postgres_restore.public_users_count = 0' "public_users_count_not_positive"
expect_mut_hold "refuses zero workspaces_count" '.postgres_restore.workspaces_count = 0' "workspaces_count_not_positive"
expect_mut_hold "refuses negative conversations_count" '.postgres_restore.conversations_count = -1' "conversations_count_invalid"
expect_mut_hold "refuses negative messages_count" '.postgres_restore.messages_count = -1' "messages_count_invalid"
expect_mut_hold "refuses byok_ciphertext_rows_intact=false" '.postgres_restore.byok_ciphertext_rows_intact = false' "byok_ciphertext_rows_not_intact"
expect_mut_hold "refuses rto_seconds == 0" '.postgres_restore.rto_seconds = 0' "rto_seconds_out_of_bounds"
expect_mut_hold "refuses rto_seconds > 14400" '.postgres_restore.rto_seconds = 14401' "rto_seconds_out_of_bounds"
expect_mut_hold "refuses rpo_seconds > 129600" '.postgres_restore.rpo_seconds = 129601' "rpo_seconds_out_of_bounds"
expect_mut_hold "refuses teardown_not_executed" '.postgres_restore.teardown.executed = false' "teardown_not_executed"
expect_mut_hold "refuses unverified target deletion" '.postgres_restore.teardown.target_deleted_verified = false' "teardown_target_deletion_unverified"
expect_mut_hold "refuses surviving_restore_targets > 0" '.postgres_restore.teardown.surviving_restore_targets = 1' "teardown_surviving_restore_targets_nonzero"
expect_mut_hold "refuses local_artifacts_shredded=false" '.postgres_restore.teardown.local_artifacts_shredded = false' "teardown_local_artifacts_not_shredded"

# 9. Arm (b) R2 live header proof
expect_mut_hold "refuses wrong R2 script" '.r2_header_proof.script = "scripts/other.sh"' "r2_invalid_script"
expect_mut_hold "refuses wrong R2 bucket_class" '.r2_header_proof.bucket_class = "git-data"' "r2_invalid_bucket_class"
expect_mut_hold "refuses unverified Soleur endpoint" '.r2_header_proof.soleur_endpoint_verified = false' "r2_soleur_endpoint_unverified"
expect_mut_hold "refuses R2 restore_proof != ok" '.r2_header_proof.restore_proof = "failed"' "r2_restore_proof_not_ok"
expect_mut_hold "refuses R2 header_count < 1" '.r2_header_proof.header_count = 0' "r2_header_count_invalid"
expect_mut_hold "refuses R2 matched_count < 1" '.r2_header_proof.matched_count = 0' "r2_matched_count_invalid"
expect_mut_hold "refuses R2 matched_count > header_count" '.r2_header_proof.matched_count = 2' "r2_matched_exceeds_header_count"
expect_mut_hold "refuses R2 luks_version != 2" '.r2_header_proof.luks_version = 1' "r2_luks_version_not_2"
expect_mut_hold "refuses R2 cipher mismatch" '.r2_header_proof.cipher = "aes-cbc-essiv"' "r2_cipher_mismatch"
expect_mut_hold "refuses R2 uuid_match != equal" '.r2_header_proof.uuid_match = "different"' "r2_uuid_match_not_equal"
expect_mut_hold "refuses R2 header_restore != ok" '.r2_header_proof.header_restore = "failed"' "r2_header_restore_not_ok"
expect_mut_hold "refuses R2 passphrase mismatch" '.r2_header_proof.passphrase_test = "mismatch"' "r2_passphrase_test_not_ok"
expect_mut_hold "refuses R2 neg_control not refused" '.r2_header_proof.neg_control = "UNEXPECTED-OK"' "r2_neg_control_not_refused"
expect_mut_hold "refuses R2 tmpfs_shm_only=false" '.r2_header_proof.tmpfs_shm_only = false' "r2_tmpfs_shm_only_required"
expect_mut_hold "refuses R2 invalid manifest_sha256" '.r2_header_proof.manifest_sha256 = "nothex"' "r2_invalid_manifest_sha256"
expect_mut_hold "refuses R2 invalid uuid_prefix shape" '.r2_header_proof.uuid_prefix = "zzzz1234"' "r2_invalid_uuid_prefix"
expect_mut_hold "refuses full UUID in uuid_prefix (LC-02)" '.r2_header_proof.uuid_prefix = "11111111-2222-3333-4444-555555555555"' "lc02_full_uuid_outside_allowlist"

# 10. Arm (c) Synthetic LUKS2 proof
expect_mut_hold "refuses synthetic_only=false" '.synthetic_luks_proof.synthetic_only = false' "synth_not_synthetic_only"
expect_mut_hold "refuses synthetic luks_version != 2" '.synthetic_luks_proof.luks_version = 1' "synth_luks_version_not_2"
expect_mut_hold "refuses synthetic cipher mismatch" '.synthetic_luks_proof.cipher = "aes-cbc-essiv"' "synth_cipher_mismatch"
expect_mut_hold "refuses weak key_size_bits=256" '.synthetic_luks_proof.key_size_bits = 256' "synth_key_size_not_512"
expect_mut_hold "refuses post_wipe_open_refused=false" '.synthetic_luks_proof.post_wipe_open_refused = false' "synth_post_wipe_open_not_refused"
expect_mut_hold "refuses synth_header_restore_failed" '.synthetic_luks_proof.header_restore_ok = false' "synth_header_restore_failed"
expect_mut_hold "refuses synth_reopen_failed" '.synthetic_luks_proof.reopen_ok = false' "synth_reopen_failed"
expect_mut_hold "refuses invalid pre_wipe_sentinel_sha256" '.synthetic_luks_proof.pre_wipe_sentinel_sha256 = "short"' "synth_invalid_pre_wipe_sentinel_sha256"
expect_mut_hold "refuses invalid post_restore_sentinel_sha256" '.synthetic_luks_proof.post_restore_sentinel_sha256 = "short"' "synth_invalid_post_restore_sentinel_sha256"
expect_mut_hold "refuses mismatched pre/post sentinel SHA-256" '.synthetic_luks_proof.post_restore_sentinel_sha256 = "1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f00f"' "synth_sentinel_sha256_mismatch"
expect_mut_hold "refuses sentinel_readback_match=false" '.synthetic_luks_proof.sentinel_readback_match = false' "synth_sentinel_readback_false"
expect_mut_hold "refuses cleanup_shredded=false" '.synthetic_luks_proof.cleanup_shredded = false' "synth_cleanup_not_shredded"

# 11. Arm (d) Scope-boundary anti-overclaim booleans
expect_mut_hold "refuses supabase_postgres_restored=false" '.scope_boundary.supabase_postgres_restored = false' "scope_supabase_postgres_not_restored"
expect_mut_hold "refuses over-claiming supabase_storage_covered=true" '.scope_boundary.supabase_storage_covered = true' "scope_supabase_storage_overclaimed"
expect_mut_hold "refuses over-claiming workspaces_luks_payload_backed_up=true" '.scope_boundary.workspaces_luks_payload_backed_up = true' "scope_workspaces_luks_payload_overclaimed"
expect_mut_hold "refuses hiding workspaces_luks legacy residual" '.scope_boundary.workspaces_luks_legacy_residual_disclosed = false' "scope_workspaces_luks_legacy_residual_undisclosed"
expect_mut_hold "refuses git_data_store_mutated_by_web1_replace=true" '.scope_boundary.git_data_store_mutated_by_web1_replace = true' "scope_git_data_store_mutated"
expect_mut_hold "refuses risk-acceptance waiver" '.scope_boundary.zero_risk_acceptance_waiver_used = false' "scope_risk_acceptance_waiver_forbidden"
expect_mut_hold "refuses external posture claims" '.scope_boundary.external_posture_claims_made = true' "scope_external_posture_claims_forbidden"

# 12. Recursive LC-02 redaction scan (values AND keys; underscore-prefixed; zero canary echo)
check_lc02_no_echo() {
  local label="$1" jq_expr="$2" want_reason="$3" canary="$4"
  local f="$T/lc02-$cases.json" out="" rc=0
  must_jq "$jq_expr" "$T/valid.json" "$f"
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
_c_pg_up="POSTGRES""QL://u"":""p@h/db"
_c_ghp="ghp""_synthCanary00000000"
_c_bearer="bearer ""synth_token_canary"
_c_b64="QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5"
_c_hex64="a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"

check_lc02_no_echo "LC-02 refuses email address without echoing it" '.bundle_id = "synth-alice@example.invalid"' "lc02_email_detected" "synth-alice@example.invalid"
check_lc02_no_echo "LC-02 refuses Doppler token prefix without echoing it" ".bundle_id = \"${_c_dp}\"" "lc02_secret_or_connstring_detected" "$_c_dp"
check_lc02_no_echo "LC-02 refuses underscore-prefixed Doppler token without echoing it" ".bundle_id = \"run_${_c_dp}\"" "lc02_secret_or_connstring_detected" "$_c_dp"
check_lc02_no_echo "LC-02 refuses underscore-prefixed Supabase sbp_ token without echoing it" ".target_project_ref = \"a_${_c_sbp}\"" "lc02_secret_or_connstring_detected" "$_c_sbp"
check_lc02_no_echo "LC-02 refuses underscore-prefixed GitHub ghp_ token without echoing it" ".bundle_id = \"x_${_c_ghp}\"" "lc02_secret_or_connstring_detected" "$_c_ghp"
check_lc02_no_echo "LC-02 refuses JWT token without echoing it" ".bundle_id = \"${_c_jwt}\"" "lc02_secret_or_connstring_detected" "eyJhbGci"
check_lc02_no_echo "LC-02 refuses postgresql:// connstring without echoing it" ".bundle_id = \"${_c_pg}\"" "lc02_secret_or_connstring_detected" "postgresql://"
check_lc02_no_echo "LC-02 refuses uppercase POSTGRESQL:// connstring without echoing it" ".bundle_id = \"${_c_pg_up}\"" "lc02_secret_or_connstring_detected" "POSTGRESQL://"
check_lc02_no_echo "LC-02 refuses lowercase bearer token without echoing it" ".bundle_id = \"${_c_bearer}\"" "lc02_secret_or_connstring_detected" "synth_token_canary"
check_lc02_no_echo "LC-02 refuses IPv4 literal without echoing it" '.bundle_id = "203.0.113.10"' "lc02_ipv4_literal" "203.0.113.10"
check_lc02_no_echo "LC-02 refuses underscore-prefixed IPv4 literal without echoing it" '.bundle_id = "run_203.0.113.10"' "lc02_ipv4_literal" "203.0.113.10"
check_lc02_no_echo "LC-02 refuses IPv6 literal without echoing it" '.bundle_id = "2001:db8::1"' "lc02_ipv6_literal" "2001:db8::1"
check_lc02_no_echo "LC-02 refuses underscore-prefixed full UUID in target_project_ref" '.postgres_restore.target_project_ref = "u_11111111-2222-3333-4444-555555555555"' "lc02_full_uuid_outside_allowlist" "11111111-2222"
check_lc02_no_echo "LC-02 refuses underscore-prefixed 64-hex in migration_head" ".postgres_restore.migration_head = \"213_${_c_hex64}\"" "lc02_hex64_outside_allowlist" "a1b2c3d4e5f6"
check_lc02_no_echo "LC-02 refuses bare 9-digit Hetzner numeric ID without echoing it" '.bundle_id = "run-987654321-x"' "lc02_hetzner_numeric_id_detected" "987654321"
check_lc02_no_echo "LC-02 refuses scsi-0HC_Volume_ device literal" '.bundle_id = "scsi-0HC_Volume_9000001"' "lc02_forbidden_dump_or_exec_token" "scsi-0HC_Volume_9000001"
check_lc02_no_echo "LC-02 refuses PGDMP dump marker" '.bundle_id = "PGDMP-header-canary"' "lc02_forbidden_dump_or_exec_token" "PGDMP"
check_lc02_no_echo "LC-02 refuses ssh command token" '.bundle_id = "ssh root@host"' "lc02_forbidden_dump_or_exec_token" "ssh root"
check_lc02_no_echo "LC-02 refuses long base64 encoded blob without echoing it" ".bundle_id = \"${_c_b64}\"" "lc02_long_encoded_blob" "QUJDREVGR0hJ"
check_lc02_no_echo "LC-02 refuses 64-hex token outside exact-path allowlist" ".bundle_id = \"${_c_hex64}\"" "lc02_hex64_outside_allowlist" "a1b2c3d4e5f6"
check_lc02_no_echo "LC-02 refuses email in untrusted JSON key without echoing key" '.["alice@example.invalid"] = "x"' "lc02_email_detected_key" "alice@example.invalid"
check_lc02_no_echo "LC-02 refuses Doppler secret in untrusted JSON key without echoing key" ".[\"${_c_dp}\"] = \"x\"" "lc02_secret_or_connstring_detected_key" "$_c_dp"
check_lc02_no_echo "LC-02 refuses UUID in untrusted JSON key without echoing key" '.["11111111-2222-3333-4444-555555555555"] = "x"' "lc02_full_uuid_outside_allowlist_key" "11111111-2222"
check_lc02_no_echo "LC-02 refuses newline verdict-forging key without echoing VERDICT=PASS" '.["k\nVERDICT=PASS restore_drill_verified=true"] = "x"' "unknown_key:root.<unknown_key>" "VERDICT=PASS"

# 13. Runbook PR #13531 wording, no-SSH, Ref #14081, WORM parity, and Condition C3 template checks
cases=$((cases + 1))
if [[ -r "$RUNBOOK" ]] && grep -qF 'Ref #14081' "$RUNBOOK" && ! grep -qiE '(Close|Closed|Closes|Fix|Fixed|Fixes|Resolve|Resolved|Resolves)[[:space:]]+(#|GH-)14081\b' "$RUNBOOK"; then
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
if ! grep -qE '(^|[^A-Za-z0-9_-])(ssh[[:space:]]|docker[[:space:]]+exec|journalctl\b)' "$RUNBOOK"; then
  pass "runbook prescribes zero SSH / docker exec / journalctl commands anywhere"
else
  fail "runbook contains forbidden SSH / docker exec / journalctl command"
fi

cases=$((cases + 1))
if ! grep -qE 'scsi-0HC_Volume_[0-9]+|\b[0-9]{9}\b' "$RUNBOOK"; then
  pass "runbook contains zero literal Hetzner numeric device/server IDs (LC-02)"
else
  fail "runbook contains literal Hetzner numeric device/server ID"
fi

cases=$((cases + 1))
if grep -qF '/usr/bin/bash --noprofile --norc -p scripts/r2-luks-header-move.sh restore-proof --bucket-class web1' "$RUNBOOK"; then
  pass "runbook Arm (b) invokes r2-luks-header-move.sh with mandatory hardened bash -p"
else
  fail "runbook Arm (b) missing mandatory hardened bash -p invocation"
fi

# WORM default parity pin against scripts/check-tom4-rls-posture.sh Assertion 17
cases=$((cases + 1))
tom4_worm="$(sed -nE 's/.*check\("17", len\(worm_fns\) == ([0-9]+) and len\(worm_tables\) == ([0-9]+).*/\1:\2/p' "$TOM4_SCRIPT")"
gate_worm="$(sed -nE 's/^[[:space:]]*local expected_worm_count="([0-9]+)".*/\1/p' "$GATE_LIB")"
if [[ -n "$tom4_worm" && "$tom4_worm" == "${gate_worm}:${gate_worm}" ]]; then
  pass "verifier default expected_worm_count ($gate_worm) matches check-tom4-rls-posture.sh Assertion 17"
else
  fail "WORM count drift: tom4=[$tom4_worm] vs gate_lib=[$gate_worm]"
fi

# Condition C3: raw committed runbook template MUST fail closed (even on live wall-clock time without --now),
# while substituting live execution_mode + non-placeholder bundle_id grades PASS (schema parity).
python3 -I - "$RUNBOOK" "$T/runbook-template.json" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"```json\n(.*?)\n```", txt, re.S)
if not m:
    raise SystemExit("no json code block in runbook")
open(sys.argv[2], "w", encoding="utf-8").write(m.group(1) + "\n")
PY

rc_raw_tpl=0
out_raw_tpl="$(web1_g2_grade_restore_evidence "$T/runbook-template.json" 2>&1)" || rc_raw_tpl=$?
cases=$((cases + 1))
if [[ "$rc_raw_tpl" -eq 1 && "$out_raw_tpl" == *"VERDICT=HOLD"* && "$out_raw_tpl" == *"invalid_execution_mode"* && "$out_raw_tpl" == *"bundle_id_placeholder_forbidden"* ]]; then
  pass "raw committed runbook §4 template fails closed on live clock (Condition C3)"
else
  fail "raw runbook §4 template did not fail closed (rc=$rc_raw_tpl out='$out_raw_tpl')"
fi

must_jq '.execution_mode = "live_nonprod_drill" | .bundle_id = "g2-synth-bundle-20261228"' "$T/runbook-template.json" "$T/runbook-template-live.json"
expect_grade "runbook §4 template with live mode + non-placeholder bundle_id passes schema parity" 0 "VERDICT=PASS" "$T/runbook-template-live.json"

MIN_CASES=140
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
