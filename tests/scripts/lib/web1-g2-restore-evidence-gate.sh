#!/usr/bin/env bash
# web1-g2-restore-evidence-gate.sh — fail-closed offline evidence verifier for Gate G2
# (Pre-Replacement Personal-Data Restore Drill, Ref #14081).
#
# Authority:
#   - CTO Ruling 2026-12-28 Item 3 (Ref #14081)
#   - CLO Binding Legal-Sufficiency Ruling 2026-12-28 (Ref #14081)
#
# Contract:
#   - Sourced library ONLY: never exits caller shell, never installs caller-visible traps
#     (ADR-129), writes zero disk scratch files, and refuses xtrace / BASH_XTRACEFD (rc 78).
#   - Emits strictly factual operational verdict tokens (`VERDICT=PASS` or `VERDICT=HOLD` +
#     reason tokens) without legal-compliance certification prose (PR #13531) and without
#     echoing any rejected secret, email, UUID, or payload literal (LC-02).
#   - Runs `python3 -I` (isolated stdlib-only mode) with zero network or cloud API calls.

_wg2_refuse_xtrace() {
  case "$-" in
    *x*)
      printf 'VERDICT=HOLD stage=xtrace reason=xtrace_refused\n' >&2
      return 78
      ;;
  esac
  if [[ -n "${BASH_XTRACEFD:-}" ]]; then
    printf 'VERDICT=HOLD stage=xtrace reason=xtrace_fd_refused\n' >&2
    return 78
  fi
  return 0
}

_wg2_refuse_xtrace || return $?

# Grade a Gate G2 restore-drill evidence bundle (schema: soleur.web1_g2_restore_evidence.v1).
#
# Usage:
#   web1_g2_grade_restore_evidence <evidence.json> \
#     [--now <YYYY-MM-DDTHH:MM:SSZ>] \
#     [--expected-migration-head <NNN_slug>] \
#     [--expected-worm-count <int>]
#
# Returns:
#   0  VERDICT=PASS (all Gate G2 structural, freshness, isolation, integrity, and LC-02 checks pass)
#   1  VERDICT=HOLD (one or more fail-closed checks failed)
#  64  usage error
#  78  xtrace / BASH_XTRACEFD refused
web1_g2_grade_restore_evidence() {
  _wg2_refuse_xtrace || return $?

  if [[ $# -lt 1 ]]; then
    printf 'VERDICT=HOLD stage=usage reason=missing_evidence_path\n' >&2
    return 64
  fi

  local evidence_path="$1"
  shift

  local now_override=""
  local expected_mig_head=""
  local expected_worm_count="26"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --now)
        [[ $# -ge 2 ]] || { printf 'VERDICT=HOLD stage=usage reason=missing_now_value\n' >&2; return 64; }
        now_override="$2"
        shift 2
        ;;
      --expected-migration-head)
        [[ $# -ge 2 ]] || { printf 'VERDICT=HOLD stage=usage reason=missing_migration_head_value\n' >&2; return 64; }
        expected_mig_head="$2"
        shift 2
        ;;
      --expected-worm-count)
        [[ $# -ge 2 ]] || { printf 'VERDICT=HOLD stage=usage reason=missing_worm_count_value\n' >&2; return 64; }
        expected_worm_count="$2"
        shift 2
        ;;
      *)
        printf 'VERDICT=HOLD stage=usage reason=unknown_argument\n' >&2
        return 64
        ;;
    esac
  done

  if [[ -z "$evidence_path" || ! -f "$evidence_path" || ! -r "$evidence_path" ]]; then
    printf 'VERDICT=HOLD stage=input reason=evidence_file_unreadable\n' >&2
    return 1
  fi

  if [[ ! "$expected_worm_count" =~ ^[1-9][0-9]*$ ]]; then
    printf 'VERDICT=HOLD stage=usage reason=invalid_worm_count\n' >&2
    return 64
  fi

  python3 -I - "$evidence_path" "$now_override" "$expected_mig_head" "$expected_worm_count" <<'PY'
import datetime
import json
import re
import sys

evidence_path, now_arg, cli_mig_head, worm_count_arg = sys.argv[1:5]
EXPECTED_WORM_COUNT = int(worm_count_arg)

PROD_SUPABASE_REF = "ifsccnjhymdmidffkzhl"
PROD_SOURCE_REGION = "eu-west-1"
ALLOWED_EEA_REGIONS = frozenset({
    "eu-west-1",
    "eu-central-1",
    "eu-north-1",
    "hel1",
    "fsn1",
    "nbg1",
})
ALLOWED_WORM_SQLSTATES = frozenset({"P0001", "42501"})
DRILL_MAX_AGE_SECONDS = 7 * 24 * 3600       # 7d (168h) matching rolling physical backup window
SAME_DAY_MAX_AGE_SECONDS = 24 * 3600        # 24h pre-dispatch re-check ceiling
MAX_FUTURE_SKEW_SECONDS = 5 * 60            # 5m clock skew ceiling
RTO_MAX_SECONDS = 14400                     # 4h hard ceiling
RPO_MAX_SECONDS = 129600                    # 36h hard ceiling (24h daily backup + completion margin)
MAX_TEARDOWN_DWELL_SECONDS = 14400          # 4h max non-prod personal-data lifetime

ISO_UTC_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$")
MIG_HEAD_RE = re.compile(r"^\d{3}_[a-z0-9_]+$")
HEX64_RE = re.compile(r"^[0-9a-f]{64}$")
HEX8_RE = re.compile(r"^[0-9a-f]{8}$")
TARGET_REF_RE = re.compile(r"^[a-z][a-z0-9_-]{3,40}$")
BUNDLE_ID_RE = re.compile(r"^[A-Za-z0-9._-]{8,64}$")

# Closed schemas per object (rejects any unknown/extra key to block unredacted field smuggling).
TOP_KEYS = frozenset({
    "schema",
    "ref_issue",
    "bundle_id",
    "execution_mode",
    "ssh_used",
    "generated_at",
    "valid_until",
    "same_day_recheck",
    "postgres_restore",
    "r2_header_proof",
    "synthetic_luks_proof",
    "scope_boundary",
})
SAME_DAY_KEYS = frozenset({
    "checked_at",
    "prd_latest_backup_status",
    "prd_latest_backup_is_physical",
    "prd_latest_backup_age_seconds",
    "prd_migration_head",
    "r2_manifest_sha256",
})
PG_KEYS = frozenset({
    "source_project_ref",
    "target_project_ref",
    "target_environment",
    "production_mutated",
    "source_region",
    "target_region",
    "backup_type",
    "backup_status",
    "pitr_enabled",
    "backup_created_at",
    "restore_started_at",
    "restore_completed_at",
    "verify_completed_at",
    "teardown_completed_at",
    "migration_head",
    "expected_migration_head",
    "public_table_count",
    "tables_missing_rls",
    "tables_with_force_rls",
    "shape_iv_zero_policy_verified",
    "shape_iv_client_grants",
    "is_workspace_member_definer_pinned",
    "worm_trigger_function_count",
    "worm_guarded_ledger_count",
    "worm_negative_mutation_probe_blocked",
    "worm_negative_mutation_sqlstate",
    "auth_users_count",
    "public_users_count",
    "workspaces_count",
    "conversations_count",
    "messages_count",
    "byok_ciphertext_rows_intact",
    "rto_seconds",
    "rpo_seconds",
    "teardown",
})
TEARDOWN_KEYS = frozenset({
    "executed",
    "target_deleted_verified",
    "surviving_restore_targets",
    "local_artifacts_shredded",
})
R2_KEYS = frozenset({
    "script",
    "bucket_class",
    "soleur_endpoint_verified",
    "restore_proof",
    "header_count",
    "matched_count",
    "luks_version",
    "cipher",
    "uuid_match",
    "header_restore",
    "passphrase_test",
    "neg_control",
    "tmpfs_shm_only",
    "manifest_sha256",
    "uuid_prefix",
})
SYNTH_KEYS = frozenset({
    "synthetic_only",
    "luks_version",
    "cipher",
    "key_size_bits",
    "post_wipe_open_refused",
    "header_restore_ok",
    "reopen_ok",
    "pre_wipe_sentinel_sha256",
    "post_restore_sentinel_sha256",
    "sentinel_readback_match",
    "cleanup_shredded",
})
SCOPE_KEYS = frozenset({
    "supabase_postgres_restored",
    "supabase_storage_covered",
    "workspaces_luks_payload_backed_up",
    "workspaces_luks_legacy_residual_disclosed",
    "git_data_store_mutated_by_web1_replace",
    "zero_risk_acceptance_waiver_used",
    "external_posture_claims_made",
})

# LC-02 redaction patterns (never echo offending values in diagnostics).
LC02_EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
LC02_UUID_RE = re.compile(
    r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"
)
LC02_IPV4_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
LC02_IPV6_RE = re.compile(r"(?:[0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}")
LC02_HEX64_RE = re.compile(r"\b[0-9a-fA-F]{64}\b")
LC02_B64_LONG_RE = re.compile(r"[A-Za-z0-9+/=_-]{129,}")
LC02_SECRET_RE = re.compile(
    r"(?:\bdp\.[A-Za-z0-9_.-]+|\bsbp_[A-Za-z0-9_]+|\bsb_secret_[A-Za-z0-9_]+"
    r"|\beyJ[A-Za-z0-9_-]{10,}\.|\bsk-ant-[A-Za-z0-9_-]+|\bgh[ps]_[A-Za-z0-9]+"
    r"|BEGIN [A-Z0-9 ]*PRIVATE KEY|\bBearer\s+\S+|postgres(?:ql)?://|WORKSPACES_LUKS_KEY)"
)
LC02_FORBIDDEN_DUMP_RE = re.compile(
    r"(?:scsi-0HC_Volume_|resource_changes|planned_values|PGDMP|MK digest|Keyslots:"
    r"|\bssh\s+|\bdocker\s+exec\b|\bjournalctl\b)"
)
LC02_UUID_ALLOW_KEYS = frozenset({"bundle_id", "run_id"})
LC02_HEX64_ALLOW_KEYS = frozenset({
    "r2_manifest_sha256",
    "manifest_sha256",
    "pre_wipe_sentinel_sha256",
    "post_restore_sentinel_sha256",
    "commit_sha",
})


def fail_hold(stage: str, reasons: list[str]) -> None:
    deduped = []
    seen = set()
    for r in reasons:
        if r not in seen:
            seen.add(r)
            deduped.append(r)
    sys.stderr.write(f"VERDICT=HOLD stage={stage} reasons={','.join(deduped)}\n")
    sys.exit(1)


def is_strict_int(v) -> bool:
    return type(v) is int


def is_strict_bool(v) -> bool:
    return type(v) is bool


def parse_utc(val, field: str, errs: list[str]):
    if not isinstance(val, str) or not ISO_UTC_RE.match(val):
        errs.append(f"invalid_utc_timestamp:{field}")
        return None
    try:
        dt = datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        errs.append(f"invalid_utc_timestamp:{field}")
        return None
    if dt.tzinfo is None:
        errs.append(f"invalid_utc_timestamp:{field}")
        return None
    return dt.astimezone(datetime.timezone.utc)


def check_closed_keys(obj, expected_keys: frozenset, path: str, errs: list[str]) -> bool:
    if not isinstance(obj, dict):
        errs.append(f"expected_object:{path}")
        return False
    actual = frozenset(obj.keys())
    missing = sorted(expected_keys - actual)
    extra = sorted(actual - expected_keys)
    if missing:
        for k in missing:
            errs.append(f"missing_key:{path}.{k}")
    if extra:
        for k in extra:
            errs.append(f"unknown_key:{path}.{k}")
    return not missing and not extra


def scan_lc02(node, path: str, leaf_key: str, errs: list[str]) -> None:
    if isinstance(node, dict):
        for k, v in node.items():
            kpath = f"{path}.{k}" if path else k
            if not isinstance(k, str):
                errs.append(f"lc02_non_string_key:{kpath}")
                continue
            if LC02_FORBIDDEN_DUMP_RE.search(k):
                errs.append(f"lc02_forbidden_dump_key:{kpath}")
            if LC02_EMAIL_RE.search(k) or LC02_SECRET_RE.search(k):
                errs.append(f"lc02_sensitive_key:{kpath}")
            scan_lc02(v, kpath, k, errs)
    elif isinstance(node, list):
        for idx, item in enumerate(node):
            scan_lc02(item, f"{path}[{idx}]", leaf_key, errs)
    elif isinstance(node, str):
        if any(0xD800 <= ord(ch) <= 0xDFFF for ch in node):
            errs.append(f"lc02_lone_surrogate:{path}")
        if LC02_EMAIL_RE.search(node):
            errs.append(f"lc02_email_detected:{path}")
        if LC02_SECRET_RE.search(node):
            errs.append(f"lc02_secret_or_connstring_detected:{path}")
        if LC02_FORBIDDEN_DUMP_RE.search(node):
            errs.append(f"lc02_forbidden_dump_or_exec_token:{path}")
        if LC02_B64_LONG_RE.search(node):
            errs.append(f"lc02_long_encoded_blob:{path}")
        if LC02_IPV4_RE.search(node):
            errs.append(f"lc02_ipv4_literal:{path}")
        # Check IPv6 while excluding strict ISO-8601 timestamps (which contain HH:MM:SS).
        if not ISO_UTC_RE.match(node) and "::" in node and LC02_IPV6_RE.search(node):
            errs.append(f"lc02_ipv6_literal:{path}")
        if not ISO_UTC_RE.match(node) and re.search(r"(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}", node):
            errs.append(f"lc02_ipv6_literal:{path}")
        if leaf_key not in LC02_UUID_ALLOW_KEYS and LC02_UUID_RE.search(node):
            errs.append(f"lc02_full_uuid_outside_allowlist:{path}")
        if leaf_key not in LC02_HEX64_ALLOW_KEYS and LC02_HEX64_RE.search(node):
            errs.append(f"lc02_hex64_outside_allowlist:{path}")


# 0. Determine evaluation timestamp (--now or UTC now)
if now_arg:
    now_errs: list[str] = []
    now_dt = parse_utc(now_arg, "--now", now_errs)
    if now_errs or now_dt is None:
        sys.stderr.write("VERDICT=HOLD stage=usage reason=invalid_now_timestamp\n")
        sys.exit(64)
else:
    now_dt = datetime.datetime.now(datetime.timezone.utc)

if cli_mig_head and not MIG_HEAD_RE.match(cli_mig_head):
    sys.stderr.write("VERDICT=HOLD stage=usage reason=invalid_expected_migration_head\n")
    sys.exit(64)

# 1. Strict raw-byte read + JSON decode (no BOM, strict UTF-8, no dup keys, no NaN/Inf, no surrogates)
try:
    with open(evidence_path, "rb") as fh:
        raw_bytes = fh.read()
except OSError:
    fail_hold("input", ["evidence_file_unreadable"])

if raw_bytes.startswith(b"\xef\xbb\xbf"):
    fail_hold("parse", ["utf8_bom_forbidden"])

try:
    raw_text = raw_bytes.decode("utf-8", errors="strict")
except UnicodeDecodeError:
    fail_hold("parse", ["invalid_utf8"])

if any(0xD800 <= ord(ch) <= 0xDFFF for ch in raw_text):
    fail_hold("parse", ["lone_surrogate_forbidden"])

dup_keys: list[str] = []


def no_dup_pairs(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            dup_keys.append(k)
        out[k] = v
    return out


def reject_constant(token):
    raise ValueError(f"forbidden_json_constant:{token}")


try:
    data = json.loads(raw_text, object_pairs_hook=no_dup_pairs, parse_constant=reject_constant)
except ValueError:
    fail_hold("parse", ["malformed_or_nonstandard_json"])

if dup_keys:
    fail_hold("parse", ["duplicate_json_key"])

if not isinstance(data, dict):
    fail_hold("schema", ["root_not_object"])

# Run recursive LC-02 redaction scan FIRST so sensitive payloads fail closed with LC-02 reasons
# even if schema fields also fail.
lc02_errs: list[str] = []
scan_lc02(data, "", "", lc02_errs)
if lc02_errs:
    fail_hold("lc02_redaction", lc02_errs)

# 2. Closed schema verification
schema_errs: list[str] = []
check_closed_keys(data, TOP_KEYS, "root", schema_errs)
if isinstance(data.get("same_day_recheck"), dict):
    check_closed_keys(data["same_day_recheck"], SAME_DAY_KEYS, "same_day_recheck", schema_errs)
else:
    schema_errs.append("expected_object:same_day_recheck")

pg = data.get("postgres_restore")
if isinstance(pg, dict):
    check_closed_keys(pg, PG_KEYS, "postgres_restore", schema_errs)
    if isinstance(pg.get("teardown"), dict):
        check_closed_keys(pg["teardown"], TEARDOWN_KEYS, "postgres_restore.teardown", schema_errs)
    else:
        schema_errs.append("expected_object:postgres_restore.teardown")
else:
    schema_errs.append("expected_object:postgres_restore")

r2 = data.get("r2_header_proof")
if isinstance(r2, dict):
    check_closed_keys(r2, R2_KEYS, "r2_header_proof", schema_errs)
else:
    schema_errs.append("expected_object:r2_header_proof")

synth = data.get("synthetic_luks_proof")
if isinstance(synth, dict):
    check_closed_keys(synth, SYNTH_KEYS, "synthetic_luks_proof", schema_errs)
else:
    schema_errs.append("expected_object:synthetic_luks_proof")

scope = data.get("scope_boundary")
if isinstance(scope, dict):
    check_closed_keys(scope, SCOPE_KEYS, "scope_boundary", schema_errs)
else:
    schema_errs.append("expected_object:scope_boundary")

if schema_errs:
    fail_hold("schema", schema_errs)

errs: list[str] = []

# 3. Top-level invariants
if data["schema"] != "soleur.web1_g2_restore_evidence.v1":
    errs.append("invalid_schema_id")
if not is_strict_int(data["ref_issue"]) or data["ref_issue"] != 14081:
    errs.append("invalid_ref_issue")
if not isinstance(data["bundle_id"], str) or not BUNDLE_ID_RE.match(data["bundle_id"]):
    errs.append("invalid_bundle_id")
if data["execution_mode"] != "live_nonprod_drill":
    errs.append("invalid_execution_mode")
if not is_strict_bool(data["ssh_used"]) or data["ssh_used"] is not False:
    errs.append("ssh_used_forbidden")

# 4. Timestamps, freshness, and chronology invariants
sd = data["same_day_recheck"]
td = pg["teardown"]

ts_generated = parse_utc(data["generated_at"], "generated_at", errs)
ts_valid_until = parse_utc(data["valid_until"], "valid_until", errs)
ts_checked = parse_utc(sd["checked_at"], "same_day_recheck.checked_at", errs)
ts_backup = parse_utc(pg["backup_created_at"], "postgres_restore.backup_created_at", errs)
ts_start = parse_utc(pg["restore_started_at"], "postgres_restore.restore_started_at", errs)
ts_done = parse_utc(pg["restore_completed_at"], "postgres_restore.restore_completed_at", errs)
ts_verify = parse_utc(pg["verify_completed_at"], "postgres_restore.verify_completed_at", errs)
ts_teardown = parse_utc(pg["teardown_completed_at"], "postgres_restore.teardown_completed_at", errs)

max_future = now_dt + datetime.timedelta(seconds=MAX_FUTURE_SKEW_SECONDS)
for fname, dt in (
    ("generated_at", ts_generated),
    ("same_day_recheck.checked_at", ts_checked),
    ("postgres_restore.backup_created_at", ts_backup),
    ("postgres_restore.restore_started_at", ts_start),
    ("postgres_restore.restore_completed_at", ts_done),
    ("postgres_restore.verify_completed_at", ts_verify),
    ("postgres_restore.teardown_completed_at", ts_teardown),
):
    if dt is not None and dt > max_future:
        errs.append(f"future_timestamp_skew:{fname}")

if ts_done is not None:
    drill_age = (now_dt - ts_done).total_seconds()
    if drill_age > DRILL_MAX_AGE_SECONDS:
        errs.append("drill_stale_over_7d")
if ts_valid_until is not None:
    if now_dt >= ts_valid_until:
        errs.append("bundle_expired_valid_until")
    if ts_done is not None and (ts_valid_until - ts_done).total_seconds() > DRILL_MAX_AGE_SECONDS:
        errs.append("valid_until_exceeds_7d_ceiling")
if ts_checked is not None:
    recheck_age = (now_dt - ts_checked).total_seconds()
    if recheck_age > SAME_DAY_MAX_AGE_SECONDS:
        errs.append("same_day_recheck_stale_over_24h")

if None not in (ts_backup, ts_start, ts_done, ts_verify, ts_teardown, ts_generated):
    if not (ts_backup <= ts_start < ts_done <= ts_verify <= ts_teardown <= ts_generated):
        errs.append("non_monotonic_chronology")
    if (ts_teardown - ts_start).total_seconds() > MAX_TEARDOWN_DWELL_SECONDS:
        errs.append("teardown_dwell_exceeds_4h")
    if (ts_done - ts_start).total_seconds() > RTO_MAX_SECONDS:
        errs.append("measured_restore_duration_exceeds_rto")
    if (ts_start - ts_backup).total_seconds() > RPO_MAX_SECONDS:
        errs.append("measured_backup_age_exceeds_rpo")

# 5. Same-day pre-dispatch re-check invariants
if sd["prd_latest_backup_status"] != "COMPLETED":
    errs.append("same_day_prd_backup_not_completed")
if not is_strict_bool(sd["prd_latest_backup_is_physical"]) or sd["prd_latest_backup_is_physical"] is not True:
    errs.append("same_day_prd_backup_not_physical")
if not is_strict_int(sd["prd_latest_backup_age_seconds"]) or not (0 <= sd["prd_latest_backup_age_seconds"] <= RPO_MAX_SECONDS):
    errs.append("same_day_prd_backup_age_out_of_bounds")
if not isinstance(sd["prd_migration_head"], str) or not MIG_HEAD_RE.match(sd["prd_migration_head"]):
    errs.append("same_day_invalid_prd_migration_head")
elif sd["prd_migration_head"] != pg["migration_head"]:
    errs.append("same_day_migration_head_drift")
if not isinstance(sd["r2_manifest_sha256"], str) or not HEX64_RE.match(sd["r2_manifest_sha256"]):
    errs.append("same_day_invalid_r2_manifest_sha256")
elif sd["r2_manifest_sha256"] != r2["manifest_sha256"]:
    errs.append("same_day_r2_manifest_drift")

# 6. Target isolation & Chapter V EU data residency
if pg["source_project_ref"] != PROD_SUPABASE_REF:
    errs.append("invalid_source_project_ref")
tref = pg["target_project_ref"]
if not isinstance(tref, str) or not TARGET_REF_RE.match(tref):
    errs.append("invalid_target_project_ref_shape")
elif tref == PROD_SUPABASE_REF or tref == pg["source_project_ref"]:
    errs.append("target_project_ref_targets_production")
if pg["target_environment"] != "isolated_nonprod":
    errs.append("target_environment_not_isolated_nonprod")
if not is_strict_bool(pg["production_mutated"]) or pg["production_mutated"] is not False:
    errs.append("production_mutated_forbidden")
if pg["source_region"] != PROD_SOURCE_REGION:
    errs.append("invalid_source_region")
if pg["target_region"] not in ALLOWED_EEA_REGIONS:
    errs.append("target_region_outside_eea_allowlist")

# 7. Arm (a): Isolated non-production Supabase Postgres restore checks
if pg["backup_type"] != "physical_daily":
    errs.append("invalid_backup_type")
if pg["backup_status"] != "COMPLETED":
    errs.append("backup_status_not_completed")
if not is_strict_bool(pg["pitr_enabled"]) or pg["pitr_enabled"] is not False:
    errs.append("pitr_enabled_mismatch_od12")
if not isinstance(pg["migration_head"], str) or not MIG_HEAD_RE.match(pg["migration_head"]):
    errs.append("invalid_migration_head")
if not isinstance(pg["expected_migration_head"], str) or not MIG_HEAD_RE.match(pg["expected_migration_head"]):
    errs.append("invalid_expected_migration_head")
if pg["migration_head"] != pg["expected_migration_head"]:
    errs.append("migration_head_mismatch_expected")
if cli_mig_head and pg["migration_head"] != cli_mig_head:
    errs.append("migration_head_mismatch_cli")

if not is_strict_int(pg["public_table_count"]) or pg["public_table_count"] < 1:
    errs.append("invalid_public_table_count")
if not is_strict_int(pg["tables_missing_rls"]) or pg["tables_missing_rls"] != 0:
    errs.append("tables_missing_rls_nonzero")
if not is_strict_int(pg["tables_with_force_rls"]) or pg["tables_with_force_rls"] != 0:
    errs.append("tables_with_force_rls_nonzero")
if not is_strict_bool(pg["shape_iv_zero_policy_verified"]) or pg["shape_iv_zero_policy_verified"] is not True:
    errs.append("shape_iv_zero_policy_unverified")
if not is_strict_int(pg["shape_iv_client_grants"]) or pg["shape_iv_client_grants"] != 0:
    errs.append("shape_iv_client_grants_nonzero")
if not is_strict_bool(pg["is_workspace_member_definer_pinned"]) or pg["is_workspace_member_definer_pinned"] is not True:
    errs.append("is_workspace_member_definer_unpinned")
if not is_strict_int(pg["worm_trigger_function_count"]) or pg["worm_trigger_function_count"] != EXPECTED_WORM_COUNT:
    errs.append("worm_trigger_function_count_mismatch")
if not is_strict_int(pg["worm_guarded_ledger_count"]) or pg["worm_guarded_ledger_count"] != EXPECTED_WORM_COUNT:
    errs.append("worm_guarded_ledger_count_mismatch")
if not is_strict_bool(pg["worm_negative_mutation_probe_blocked"]) or pg["worm_negative_mutation_probe_blocked"] is not True:
    errs.append("worm_negative_probe_not_blocked")
if pg["worm_negative_mutation_sqlstate"] not in ALLOWED_WORM_SQLSTATES:
    errs.append("worm_negative_probe_invalid_sqlstate")

if not is_strict_int(pg["auth_users_count"]) or pg["auth_users_count"] <= 0:
    errs.append("auth_users_count_not_positive")
if not is_strict_int(pg["public_users_count"]) or pg["public_users_count"] <= 0:
    errs.append("public_users_count_not_positive")
if not is_strict_int(pg["workspaces_count"]) or pg["workspaces_count"] <= 0:
    errs.append("workspaces_count_not_positive")
if not is_strict_int(pg["conversations_count"]) or pg["conversations_count"] < 0:
    errs.append("conversations_count_invalid")
if not is_strict_int(pg["messages_count"]) or pg["messages_count"] < 0:
    errs.append("messages_count_invalid")
if not is_strict_bool(pg["byok_ciphertext_rows_intact"]) or pg["byok_ciphertext_rows_intact"] is not True:
    errs.append("byok_ciphertext_rows_not_intact")

if not is_strict_int(pg["rto_seconds"]) or not (0 < pg["rto_seconds"] <= RTO_MAX_SECONDS):
    errs.append("rto_seconds_out_of_bounds")
if not is_strict_int(pg["rpo_seconds"]) or not (0 <= pg["rpo_seconds"] <= RPO_MAX_SECONDS):
    errs.append("rpo_seconds_out_of_bounds")

if not is_strict_bool(td["executed"]) or td["executed"] is not True:
    errs.append("teardown_not_executed")
if not is_strict_bool(td["target_deleted_verified"]) or td["target_deleted_verified"] is not True:
    errs.append("teardown_target_deletion_unverified")
if not is_strict_int(td["surviving_restore_targets"]) or td["surviving_restore_targets"] != 0:
    errs.append("teardown_surviving_restore_targets_nonzero")
if not is_strict_bool(td["local_artifacts_shredded"]) or td["local_artifacts_shredded"] is not True:
    errs.append("teardown_local_artifacts_not_shredded")

# 8. Arm (b): Live R2 off-host LUKS2 header + passphrase restore proof
if r2["script"] != "scripts/r2-luks-header-move.sh":
    errs.append("r2_invalid_script")
if r2["bucket_class"] != "web1":
    errs.append("r2_invalid_bucket_class")
if not is_strict_bool(r2["soleur_endpoint_verified"]) or r2["soleur_endpoint_verified"] is not True:
    errs.append("r2_soleur_endpoint_unverified")
if r2["restore_proof"] != "ok":
    errs.append("r2_restore_proof_not_ok")
if not is_strict_int(r2["header_count"]) or r2["header_count"] < 1:
    errs.append("r2_header_count_invalid")
if not is_strict_int(r2["matched_count"]) or r2["matched_count"] < 1:
    errs.append("r2_matched_count_invalid")
elif is_strict_int(r2["header_count"]) and r2["matched_count"] > r2["header_count"]:
    errs.append("r2_matched_exceeds_header_count")
if not is_strict_int(r2["luks_version"]) or r2["luks_version"] != 2:
    errs.append("r2_luks_version_not_2")
if r2["cipher"] != "aes-xts-plain64":
    errs.append("r2_cipher_mismatch")
if r2["uuid_match"] != "equal":
    errs.append("r2_uuid_match_not_equal")
if r2["header_restore"] != "ok":
    errs.append("r2_header_restore_not_ok")
if r2["passphrase_test"] != "ok":
    errs.append("r2_passphrase_test_not_ok")
if r2["neg_control"] != "refused":
    errs.append("r2_neg_control_not_refused")
if not is_strict_bool(r2["tmpfs_shm_only"]) or r2["tmpfs_shm_only"] is not True:
    errs.append("r2_tmpfs_shm_only_required")
if not isinstance(r2["manifest_sha256"], str) or not HEX64_RE.match(r2["manifest_sha256"]):
    errs.append("r2_invalid_manifest_sha256")
if not isinstance(r2["uuid_prefix"], str) or not HEX8_RE.match(r2["uuid_prefix"]):
    errs.append("r2_invalid_uuid_prefix")

# 9. Arm (c): Synthetic LUKS2 header-wipe / restore / sentinel readback proof
if not is_strict_bool(synth["synthetic_only"]) or synth["synthetic_only"] is not True:
    errs.append("synth_not_synthetic_only")
if not is_strict_int(synth["luks_version"]) or synth["luks_version"] != 2:
    errs.append("synth_luks_version_not_2")
if synth["cipher"] != "aes-xts-plain64":
    errs.append("synth_cipher_mismatch")
if not is_strict_int(synth["key_size_bits"]) or synth["key_size_bits"] != 512:
    errs.append("synth_key_size_not_512")
if not is_strict_bool(synth["post_wipe_open_refused"]) or synth["post_wipe_open_refused"] is not True:
    errs.append("synth_post_wipe_open_not_refused")
if not is_strict_bool(synth["header_restore_ok"]) or synth["header_restore_ok"] is not True:
    errs.append("synth_header_restore_failed")
if not is_strict_bool(synth["reopen_ok"]) or synth["reopen_ok"] is not True:
    errs.append("synth_reopen_failed")
pre_sha = synth["pre_wipe_sentinel_sha256"]
post_sha = synth["post_restore_sentinel_sha256"]
if not isinstance(pre_sha, str) or not HEX64_RE.match(pre_sha):
    errs.append("synth_invalid_pre_wipe_sentinel_sha256")
if not isinstance(post_sha, str) or not HEX64_RE.match(post_sha):
    errs.append("synth_invalid_post_restore_sentinel_sha256")
if isinstance(pre_sha, str) and isinstance(post_sha, str) and pre_sha != post_sha:
    errs.append("synth_sentinel_sha256_mismatch")
if not is_strict_bool(synth["sentinel_readback_match"]) or synth["sentinel_readback_match"] is not True:
    errs.append("synth_sentinel_readback_false")
if not is_strict_bool(synth["cleanup_shredded"]) or synth["cleanup_shredded"] is not True:
    errs.append("synth_cleanup_not_shredded")

# 10. Arm (d): Scope-boundary anti-overclaim booleans
if not is_strict_bool(scope["supabase_postgres_restored"]) or scope["supabase_postgres_restored"] is not True:
    errs.append("scope_supabase_postgres_not_restored")
if not is_strict_bool(scope["supabase_storage_covered"]) or scope["supabase_storage_covered"] is not False:
    errs.append("scope_supabase_storage_overclaimed")
if not is_strict_bool(scope["workspaces_luks_payload_backed_up"]) or scope["workspaces_luks_payload_backed_up"] is not False:
    errs.append("scope_workspaces_luks_payload_overclaimed")
if not is_strict_bool(scope["workspaces_luks_legacy_residual_disclosed"]) or scope["workspaces_luks_legacy_residual_disclosed"] is not True:
    errs.append("scope_workspaces_luks_legacy_residual_undisclosed")
if not is_strict_bool(scope["git_data_store_mutated_by_web1_replace"]) or scope["git_data_store_mutated_by_web1_replace"] is not False:
    errs.append("scope_git_data_store_mutated")
if not is_strict_bool(scope["zero_risk_acceptance_waiver_used"]) or scope["zero_risk_acceptance_waiver_used"] is not True:
    errs.append("scope_risk_acceptance_waiver_forbidden")
if not is_strict_bool(scope["external_posture_claims_made"]) or scope["external_posture_claims_made"] is not False:
    errs.append("scope_external_posture_claims_forbidden")

if errs:
    fail_hold("verify", errs)

print(
    f"VERDICT=PASS restore_drill_verified=true ref_issue=14081 "
    f"migration_head={pg['migration_head']} "
    f"worm_triggers={pg['worm_trigger_function_count']}/{EXPECTED_WORM_COUNT} "
    f"rto_seconds={pg['rto_seconds']} rpo_seconds={pg['rpo_seconds']} "
    f"target_region={pg['target_region']} r2_uuid_prefix={r2['uuid_prefix']}"
)
PY
}
