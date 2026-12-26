#!/usr/bin/env bash
# web1-quiesce-gate.sh — fail-closed Q1-Q4 quiescence, B1-B5 non-reusable boundaries,
# exact pre/post & release-delta inventory + persistent write-sink census, retained root-disk
# & DSAR continuity, Phase 2.2 observability signal coverage (uncovered=HOLD), and live
# GitHub API freeze-window containment gate library (Ref #14081, Vehicle #2).
#
# Sourced library ONLY: never installs caller-visible EXIT or RETURN traps (ADR-129;
# web1_quiesce_grade_q4_bundle runs in an isolated subshell), refuses xtrace (rc 78),
# makes zero network/SSH calls, and grades JSON evidence only (not Terraform plans).

WQG_CANONICAL_HOST='web-1'
WQG_MAPPER_PATH='/dev/mapper/workspaces'

_wqg_no_xtrace() {
  case "$-" in
    *x*)
      echo "VERDICT=HOLD stage=xtrace reason=xtrace_refused" >&2
      return 78
      ;;
  esac
}

# 1. Q1 continuous fail-closed freeze verifier (explicitly permits agent_sessions_live >= 0)
web1_quiesce_verify_q1_freeze() {
  _wqg_no_xtrace || return $?
  local q1_json="${1:-}"
  if [[ -z "$q1_json" || ! -r "$q1_json" ]]; then
    echo "VERDICT=HOLD stage=q1_freeze reason=missing_file" >&2
    return 1
  fi
  python3 -I - "$q1_json" <<'PY'
import datetime
import json
import re
import sys

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "flag_status",
    "new_sessions_paused",
    "exempt_configured",
    "fallback_used",
    "stale",
    "invalid_count_mapped_zero",
    "untracked_starts",
    "entry_routes_registered",
    "entry_routes_finally_release",
    "reporter_level",
    "agent_sessions_live",
    "verified_at",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=q1_freeze reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
except Exception:
    hold("malformed_json")

if type(data) is not dict or set(data.keys()) != REQUIRED:
    hold("schema_mismatch")

ts = data["verified_at"]
if type(ts) is not str or not ISO_UTC_RE.fullmatch(ts):
    hold("invalid_timestamp")
try:
    datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
except ValueError:
    hold("invalid_timestamp")

if data["flag_status"] != "authoritative":
    hold("flag_not_authoritative")
if data["new_sessions_paused"] is not True:
    hold("new_sessions_not_paused")
if data["exempt_configured"] is not False:
    hold("exempt_configured")
if data["fallback_used"] is not False:
    hold("fallback_used")
if data["stale"] is not False:
    hold("stale")
if data["invalid_count_mapped_zero"] is not False:
    hold("invalid_count_mapped_zero")
if type(data["untracked_starts"]) is not int or data["untracked_starts"] != 0:
    hold("untracked_starts")
if data["entry_routes_registered"] is not True or data["entry_routes_finally_release"] is not True:
    hold("entry_routes_incomplete")
if type(data["reporter_level"]) is not int or data["reporter_level"] < 40:
    hold("reporter_level_below_warn")
if type(data["agent_sessions_live"]) is not int or data["agent_sessions_live"] < 0:
    hold("invalid_agent_sessions_live")

print(f"PASS stage=q1_freeze verified_at={ts} agent_sessions_live={data['agent_sessions_live']}")
PY
}

# 2. Q2 write-capable drain with weights unchanged
web1_quiesce_verify_q2_drain() {
  _wqg_no_xtrace || return $?
  local q2_json="${1:-}"
  if [[ -z "$q2_json" || ! -r "$q2_json" ]]; then
    echo "VERDICT=HOLD stage=q2_drain reason=missing_file" >&2
    return 1
  fi
  python3 -I - "$q2_json" <<'PY'
import datetime
import json
import re
import sys

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "weights_unchanged",
    "old_web1_weight",
    "web2_weight",
    "agent_sessions_live",
    "write_leases_live",
    "lease_census_includes_web_host_keys",
    "lease_census_includes_fallback_host_ids",
    "lease_census_joined_host_identity",
    "dirty_worktrees",
    "git_index_locks",
    "tmp_packs",
    "gc_pids",
    "redis_temp_writes",
    "backup_pending",
    "overlay_pending",
    "replication_backlog",
    "verified_at",
}
ZERO_INT_KEYS = (
    "agent_sessions_live",
    "write_leases_live",
    "dirty_worktrees",
    "git_index_locks",
    "tmp_packs",
    "gc_pids",
    "redis_temp_writes",
    "backup_pending",
    "overlay_pending",
    "replication_backlog",
)

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=q2_drain reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
except Exception:
    hold("malformed_json")

if type(data) is not dict or set(data.keys()) != REQUIRED:
    hold("schema_mismatch")

ts = data["verified_at"]
if type(ts) is not str or not ISO_UTC_RE.fullmatch(ts):
    hold("invalid_timestamp")
try:
    datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
except ValueError:
    hold("invalid_timestamp")

if (
    data["weights_unchanged"] is not True
    or type(data["old_web1_weight"]) is not int
    or data["old_web1_weight"] != 1
    or type(data["web2_weight"]) is not int
    or data["web2_weight"] != 0
):
    hold("weights_changed_before_b1")

if (
    data["lease_census_includes_web_host_keys"] is not True
    or data["lease_census_includes_fallback_host_ids"] is not True
    or data["lease_census_joined_host_identity"] is not True
):
    hold("lease_census_incomplete")

for k in ZERO_INT_KEYS:
    if type(data[k]) is not int or data[k] != 0:
        hold("drain_incomplete")

print(f"PASS stage=q2_drain verified_at={ts}")
PY
}

# 3. B1-B5 non-reusable boundaries & exact connection-class zero-count tables
web1_quiesce_verify_boundary() {
  _wqg_no_xtrace || return $?
  local bname="${1:-}" bjson="${2:-}" prior_json="${3:-}"
  if [[ -z "$bname" || -z "$bjson" || ! -r "$bjson" ]]; then
    echo "VERDICT=HOLD stage=boundary boundary=${bname:-unknown} reason=missing_input" >&2
    return 1
  fi
  if [[ -n "$prior_json" && ! -r "$prior_json" ]]; then
    echo "VERDICT=HOLD stage=boundary boundary=${bname} reason=prior_bundle_file_unreadable" >&2
    return 1
  fi
  python3 -I - "$bname" "$bjson" "$prior_json" <<'PY'
import datetime
import json
import re
import sys

bname, bpath, prior_path = sys.argv[1:4]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
BUNDLE_ID_RE = re.compile(r"\A[A-Za-z0-9._-]{1,128}\Z")
MAX_TTL = datetime.timedelta(hours=24)

SOLE_TARGET = {
    "B1": "Q3",
    "B2": "Q4",
    "B3": "LB_REPOINT",
    "B4": "RESTORE",
    "B5": "UNPAUSE",
}

COMMON_KEYS = {
    "boundary",
    "sole_authorized_mutation",
    "bundle_id",
    "bundle_sha256",
    "collected_at",
    "verified_at",
    "valid_until",
}
CONN_ZERO_KEYS = {
    "unclassified_or_unreadable",
    "agent_sessions",
    "write_leases",
    "active_writers",
    "unflushed_work",
    "raw_relay_exec_deploy_peer_post",
}
BOUNDARY_KEYS = {
    "B1": COMMON_KEYS | CONN_ZERO_KEYS | {
        "old_web1_all_connections",
        "web2_write_capable",
        "web2_readonly_connections",
        "web2_eligibility_proven",
    },
    "B2": COMMON_KEYS | {
        "q3_weight_readback_ok",
        "old_web1_weight",
        "web2_weight",
        "holder_census_authoritative",
        "live_pq_connectors",
    },
    "B3": COMMON_KEYS | {
        "stale_old_owned_rows",
        "post_r_roster_boot_join_verified",
        "host_identity_verified",
    },
    "B4": COMMON_KEYS | CONN_ZERO_KEYS | {
        "stale_old_owned_rows",
        "post_r_roster_boot_join_verified",
        "new_web1_write_capable",
        "new_web1_readonly_eligible",
    },
    "B5": COMMON_KEYS | CONN_ZERO_KEYS | {
        "web2_open_customer_http_ws",
        "new_web1_write_capable",
        "release_created_unflushed",
        "post_release_readbacks_ok",
    },
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=boundary boundary={bname} reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

if bname not in SOLE_TARGET:
    hold("unknown_boundary")

data = strict_load(bpath)
if type(data) is not dict or set(data.keys()) != BOUNDARY_KEYS[bname]:
    hold("schema_mismatch")

if data["boundary"] != bname:
    hold("boundary_name_mismatch")
if data["sole_authorized_mutation"] != SOLE_TARGET[bname]:
    hold("unauthorized_mutation_for_boundary")

bid = data["bundle_id"]
bsha = data["bundle_sha256"]
if type(bid) is not str or not BUNDLE_ID_RE.fullmatch(bid):
    hold("invalid_bundle_id")
if type(bsha) is not str or not HEX64_RE.fullmatch(bsha):
    hold("invalid_bundle_sha256")

t_col = parse_ts(data["collected_at"])
t_ver = parse_ts(data["verified_at"])
t_val = parse_ts(data["valid_until"])
if t_val <= t_col or (t_val - t_col) > MAX_TTL:
    hold("invalid_validity_bound")
if not (t_col <= t_ver < t_val):
    hold("invalid_validity_bound")

if prior_path:
    prior = strict_load(prior_path)
    seen_ids: set[str] = set()
    seen_shas: set[str] = set()
    if type(prior) is list:
        for item in prior:
            if type(item) is not str:
                hold("malformed_prior_bundles")
            seen_ids.add(item)
            seen_shas.add(item)
    elif type(prior) is dict and set(prior.keys()) <= {"bundle_ids", "bundle_sha256s"}:
        for item in prior.get("bundle_ids", []):
            if type(item) is not str:
                hold("malformed_prior_bundles")
            seen_ids.add(item)
        for item in prior.get("bundle_sha256s", []):
            if type(item) is not str:
                hold("malformed_prior_bundles")
            seen_shas.add(item)
    else:
        hold("malformed_prior_bundles")
    if bid in seen_ids or bsha in seen_shas:
        hold("bundle_reused")

if bname in {"B1", "B4", "B5"}:
    for k in CONN_ZERO_KEYS:
        if type(data[k]) is not int or data[k] != 0:
            hold("nonzero_connection_class")

if bname == "B1":
    if type(data["old_web1_all_connections"]) is not int or data["old_web1_all_connections"] != 0:
        hold("nonzero_connection_class")
    if type(data["web2_write_capable"]) is not int or data["web2_write_capable"] != 0:
        hold("nonzero_connection_class")
    if type(data["web2_readonly_connections"]) is not int or data["web2_readonly_connections"] < 0:
        hold("invalid_readonly_count")
    if data["web2_eligibility_proven"] is not True:
        hold("web2_eligibility_unproven")
elif bname == "B2":
    if (
        data["q3_weight_readback_ok"] is not True
        or type(data["old_web1_weight"]) is not int
        or data["old_web1_weight"] != 0
        or type(data["web2_weight"]) is not int
        or data["web2_weight"] != 1
    ):
        hold("q3_weight_readback_failed")
    if data["holder_census_authoritative"] is not True:
        hold("holder_census_unauthoritative")
    if type(data["live_pq_connectors"]) is not int or data["live_pq_connectors"] < 2:
        hold("insufficient_pq_connectors")
elif bname == "B3":
    if type(data["stale_old_owned_rows"]) is not int or data["stale_old_owned_rows"] != 0:
        hold("stale_old_owned_rows")
    if data["post_r_roster_boot_join_verified"] is not True:
        hold("roster_boot_join_unverified")
    if data["host_identity_verified"] is not True:
        hold("host_identity_unverified")
elif bname == "B4":
    if type(data["stale_old_owned_rows"]) is not int or data["stale_old_owned_rows"] != 0:
        hold("stale_old_owned_rows")
    if data["post_r_roster_boot_join_verified"] is not True:
        hold("roster_boot_join_unverified")
    if type(data["new_web1_write_capable"]) is not int or data["new_web1_write_capable"] != 0:
        hold("nonzero_connection_class")
    if data["new_web1_readonly_eligible"] is not True:
        hold("new_web1_ineligible")
elif bname == "B5":
    if type(data["web2_open_customer_http_ws"]) is not int or data["web2_open_customer_http_ws"] != 0:
        hold("nonzero_connection_class")
    if type(data["new_web1_write_capable"]) is not int or data["new_web1_write_capable"] != 0:
        hold("nonzero_connection_class")
    if type(data["release_created_unflushed"]) is not int or data["release_created_unflushed"] != 0:
        hold("nonzero_connection_class")
    if data["post_release_readbacks_ok"] is not True:
        hold("post_release_readbacks_failed")

print(f"PASS stage=boundary boundary={bname} sole_target={SOLE_TARGET[bname]} bundle_id={bid}")
PY
}

# 4. Q4 off-host quiescence / sync / unmount / cryptclose / mapper-inactive / actual provider status=off
web1_quiesce_verify_q4_offhost() {
  _wqg_no_xtrace || return $?
  local q4_json="${1:-}" b2_json="${2:-}"
  if [[ -z "$q4_json" || ! -r "$q4_json" || -z "$b2_json" || ! -r "$b2_json" ]]; then
    echo "VERDICT=HOLD stage=q4_offhost reason=missing_input" >&2
    return 1
  fi
  if ! web1_quiesce_verify_boundary B2 "$b2_json" >/dev/null; then
    return 1
  fi
  python3 -I - "$q4_json" "$b2_json" "$WQG_CANONICAL_HOST" "$WQG_MAPPER_PATH" <<'PY'
import datetime
import json
import re
import sys

q4_path, b2_path, want_host, want_mapper = sys.argv[1:5]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
BUNDLE_ID_RE = re.compile(r"\A[A-Za-z0-9._-]{1,128}\Z")
REQUIRED = {
    "expected_host",
    "bundle_id",
    "bundle_sha256",
    "b2_bundle_sha256",
    "started_at",
    "actual_off_at",
    "offhost_positive_controls_passed",
    "active_writers",
    "containers_stopped",
    "sync_completed",
    "unmount_completed",
    "cryptclose_completed",
    "mapper_path",
    "mountpoint_active",
    "mapper_active",
    "provider_status",
    "acpi_only",
    "bounded_poll_only",
    "volume_delete_protection",
    "direct_argv_used",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=q4_offhost reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

q4 = strict_load(q4_path)
b2 = strict_load(b2_path)
if type(q4) is not dict or set(q4.keys()) != REQUIRED:
    hold("schema_mismatch")

if q4["expected_host"] != want_host:
    hold("wrong_host")
if type(q4["bundle_id"]) is not str or not BUNDLE_ID_RE.fullmatch(q4["bundle_id"]):
    hold("invalid_bundle_id")
if type(q4["bundle_sha256"]) is not str or not HEX64_RE.fullmatch(q4["bundle_sha256"]):
    hold("invalid_bundle_sha256")
if type(q4["b2_bundle_sha256"]) is not str or q4["b2_bundle_sha256"] != b2["bundle_sha256"]:
    hold("b2_bundle_sha256_mismatch")
if q4["bundle_id"] == b2["bundle_id"] or q4["bundle_sha256"] == b2["bundle_sha256"]:
    hold("b2_bundle_reused")

t_b2 = parse_ts(b2["verified_at"])
t_start = parse_ts(q4["started_at"])
t_off = parse_ts(q4["actual_off_at"])
if not (t_b2 <= t_start <= t_off):
    hold("chronology_order_violation")

if q4["offhost_positive_controls_passed"] is not True:
    hold("offhost_controls_failed")
if type(q4["active_writers"]) is not int or q4["active_writers"] != 0:
    hold("writers_active")
if (
    q4["containers_stopped"] is not True
    or q4["sync_completed"] is not True
    or q4["unmount_completed"] is not True
    or q4["cryptclose_completed"] is not True
):
    hold("quiesce_sequence_incomplete")
if q4["mapper_path"] != want_mapper:
    hold("wrong_mapper_path")
if q4["mountpoint_active"] is not False or q4["mapper_active"] is not False:
    hold("mapper_or_mount_active")
if q4["acpi_only"] is not False:
    hold("acpi_only_forbidden")
if q4["bounded_poll_only"] is not False:
    hold("bounded_poll_only_forbidden")
if q4["provider_status"] != "off":
    hold("provider_not_actual_off")
if q4["volume_delete_protection"] is not True:
    hold("volume_unprotected")
if q4["direct_argv_used"] is not False:
    hold("direct_argv_forbidden")

print(f"PASS stage=q4_offhost bundle_id={q4['bundle_id']} actual_off_at={q4['actual_off_at']}")
PY
}

# 5. Exact pre/post & B5 release-delta inventory + persistent write-sink census
web1_quiesce_verify_inventory_and_sinks() {
  _wqg_no_xtrace || return $?
  local base_json="${1:-}" post_json="${2:-}" delta_json="${3:-}"
  if [[ -z "$base_json" || ! -r "$base_json" || -z "$post_json" || ! -r "$post_json" ]]; then
    echo "VERDICT=HOLD stage=inventory_sinks reason=missing_input" >&2
    return 1
  fi
  if [[ -n "$delta_json" && ! -r "$delta_json" ]]; then
    echo "VERDICT=HOLD stage=inventory_sinks reason=release_delta_unreadable" >&2
    return 1
  fi
  python3 -I - "$base_json" "$post_json" "$delta_json" "$WQG_MAPPER_PATH" <<'PY'
import datetime
import json
import re
import sys

base_path, post_path, delta_path, want_mapper = sys.argv[1:5]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
ENTRY_KEYS = {"rel_path", "type", "size", "sha256", "link_target"}
ENTRY_TYPES = {"file", "dir", "symlink", "other"}
REQUIRED_SINKS = {
    "worktrees",
    "git_index",
    "conversation_transcripts",
    "dsar_staging_temp",
    "semantic_indexes",
    "container_writable_layers",
    "checkpoints_logs",
    "tmp",
    "host_swap",
}
SINK_KEYS = {"backing", "mapper_path", "explicit_approved_posture", "root_disk_fallback_detected"}
APPROVED_NON_MAPPER = {"ephemeral_tmpfs", "disabled", "approved_non_persistent"}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=inventory_sinks reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

def parse_entries(items, label: str) -> dict[str, tuple[str, int, str | None, str | None]]:
    if type(items) is not list:
        hold(f"{label}_entries_invalid")
    out: dict[str, tuple[str, int, str | None, str | None]] = {}
    for it in items:
        if type(it) is not dict or set(it.keys()) != ENTRY_KEYS:
            hold(f"{label}_entry_schema_mismatch")
        rp = it["rel_path"]
        tp = it["type"]
        sz = it["size"]
        sh = it["sha256"]
        lt = it["link_target"]
        if type(rp) is not str or not rp or rp in out:
            hold(f"{label}_entry_path_invalid")
        if tp not in ENTRY_TYPES:
            hold(f"{label}_entry_type_invalid")
        if type(sz) is not int or sz < 0:
            hold(f"{label}_entry_size_invalid")
        if tp == "file":
            if type(sh) is not str or not HEX64_RE.fullmatch(sh) or lt is not None:
                hold(f"{label}_file_entry_invalid")
        elif tp == "symlink":
            if sh is not None or type(lt) is not str or not lt:
                hold(f"{label}_symlink_entry_invalid")
        else:
            if sh is not None or lt is not None:
                hold(f"{label}_other_entry_invalid")
        out[rp] = (tp, sz, sh, lt)
    return out

base = strict_load(base_path)
post = strict_load(post_path)

if type(base) is not dict or set(base.keys()) != {"collected_at", "entries"}:
    hold("baseline_schema_mismatch")
t_base = parse_ts(base["collected_at"])
base_map = parse_entries(base["entries"], "baseline")

pre_writer_keys = {
    "collected_at",
    "sentinel_verified_before_writers",
    "writers_started",
    "containers_started",
    "fallback_refusal_control_passed",
    "entries",
    "write_sinks",
}
b5_keys = pre_writer_keys | {"sentinel_reverified_at_b5", "permitted_writers"}

if delta_path:
    if type(post) is not dict or set(post.keys()) != b5_keys:
        hold("post_b5_schema_mismatch")
else:
    if type(post) is not dict or set(post.keys()) != pre_writer_keys:
        hold("post_schema_mismatch")

t_post = parse_ts(post["collected_at"])
if t_post < t_base:
    hold("inventory_timestamp_inverted")

if post["sentinel_verified_before_writers"] is not True:
    hold("sentinel_unverified")
if post["fallback_refusal_control_passed"] is not True:
    hold("fallback_refusal_control_failed")

if not delta_path:
    if post["writers_started"] is not False or post["containers_started"] is not False:
        hold("writers_started_prematurely")

sinks = post["write_sinks"]
if type(sinks) is not dict or set(sinks.keys()) != REQUIRED_SINKS:
    hold("write_sinks_schema_mismatch")
for sname, sobj in sinks.items():
    if type(sobj) is not dict or set(sobj.keys()) != SINK_KEYS:
        hold("write_sink_entry_invalid")
    if sobj["root_disk_fallback_detected"] is not False:
        hold("root_disk_fallback_detected")
    backing = sobj["backing"]
    mpath = sobj["mapper_path"]
    approved = sobj["explicit_approved_posture"]
    if type(approved) is not bool:
        hold("write_sink_entry_invalid")
    is_mapper = (backing == "mapper" and mpath == want_mapper)
    is_approved_non_mapper = (approved is True and backing in APPROVED_NON_MAPPER and mpath is None)
    if not (is_mapper or is_approved_non_mapper):
        hold("unbacked_write_sink")

post_map = parse_entries(post["entries"], "post")

if not delta_path:
    if post_map != base_map:
        hold("inventory_exact_mismatch")
else:
    delta = strict_load(delta_path)
    if type(delta) is not dict or set(delta.keys()) != {"pre_approved", "permitted_writers", "add", "update", "remove"}:
        hold("release_delta_schema_mismatch")
    if delta["pre_approved"] is not True:
        hold("release_delta_not_approved")
    pw = delta["permitted_writers"]
    if type(pw) is not list or not pw or not all(type(x) is str and x.strip() for x in pw):
        hold("permitted_writers_invalid")
    if post["sentinel_reverified_at_b5"] is not True:
        hold("b5_sentinel_unverified")
    if post["permitted_writers"] != pw:
        hold("permitted_writers_mismatch")
    expected = dict(base_map)
    adds = parse_entries(delta["add"], "delta_add")
    updates = parse_entries(delta["update"], "delta_update")
    removes = delta["remove"]
    if type(removes) is not list or not all(type(x) is str and x for x in removes):
        hold("delta_remove_invalid")
    for rp in removes:
        if rp not in expected:
            hold("delta_remove_missing_path")
        del expected[rp]
    for rp, rec in updates.items():
        if rp not in expected:
            hold("delta_update_missing_path")
        expected[rp] = rec
    for rp, rec in adds.items():
        if rp in expected:
            hold("delta_add_duplicate_path")
        expected[rp] = rec
    if post_map != expected:
        hold("release_delta_mismatch")

print(f"PASS stage=inventory_sinks entries={len(post_map)} sinks={len(sinks)}")
PY
}

# 6. Retained root-disk (keep_disk=true, Art. 5(2)) & DSAR continuity controls
web1_quiesce_verify_retained_root_disk_and_dsar() {
  _wqg_no_xtrace || return $?
  local rd_json="${1:-}" dsar_json="${2:-}"
  if [[ -z "$rd_json" || ! -r "$rd_json" || -z "$dsar_json" || ! -r "$dsar_json" ]]; then
    echo "VERDICT=HOLD stage=root_disk_dsar reason=missing_input" >&2
    return 1
  fi
  python3 -I - "$rd_json" "$dsar_json" <<'PY'
import json
import sys

rd_path, dsar_path = sys.argv[1:3]
RD_KEYS = {
    "keep_disk",
    "id",
    "state",
    "size_gb",
    "image",
    "attachment",
    "purpose",
    "disposition",
    "residue_assessed",
    "art5_2_decommission_recorded",
    "d38_clears_residue_claimed",
    "secure_erasure_claimed",
}
DSAR_KEYS = {
    "export_staging_mapper_backed",
    "root_disk_export_residue",
    "duplicate_exports_on_interrupt",
    "erasure_reconciler_handoff_ok",
    "pending_retry_idempotent",
    "stale_confirmation_refused",
    "fallback_deadline_tracker_active",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=root_disk_dsar reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

rd = strict_load(rd_path)
dsar = strict_load(dsar_path)

if type(rd) is not dict or set(rd.keys()) != RD_KEYS:
    hold("root_disk_schema_mismatch")
if type(dsar) is not dict or set(dsar.keys()) != DSAR_KEYS:
    hold("dsar_schema_mismatch")

if rd["keep_disk"] is not True:
    hold("keep_disk_required")
for k in ("id", "state", "image", "attachment", "purpose", "disposition"):
    if type(rd[k]) is not str or not rd[k].strip():
        hold("root_disk_field_blank")
if type(rd["size_gb"]) is not int or rd["size_gb"] < 1:
    hold("root_disk_size_invalid")
if rd["residue_assessed"] is not True:
    hold("residue_not_assessed")
if rd["art5_2_decommission_recorded"] is not True:
    hold("art5_2_record_missing")
if rd["d38_clears_residue_claimed"] is not False:
    hold("d38_claim_forbidden")
if rd["secure_erasure_claimed"] is not False:
    hold("secure_erasure_claim_forbidden")

if (
    type(dsar["root_disk_export_residue"]) is not int
    or dsar["root_disk_export_residue"] != 0
    or type(dsar["duplicate_exports_on_interrupt"]) is not int
    or dsar["duplicate_exports_on_interrupt"] != 0
):
    hold("dsar_residue_or_duplicate")
for k in (
    "export_staging_mapper_backed",
    "erasure_reconciler_handoff_ok",
    "pending_retry_idempotent",
    "stale_confirmation_refused",
    "fallback_deadline_tracker_active",
):
    if dsar[k] is not True:
        hold("dsar_continuity_failed")

print(f"PASS stage=root_disk_dsar disk_id={rd['id']}")
PY
}

# 7. Phase 2.2 observability 13-signal coverage gate (uncovered=HOLD)
web1_quiesce_verify_observability_coverage() {
  _wqg_no_xtrace || return $?
  local sig_json="${1:-}"
  if [[ -z "$sig_json" || ! -r "$sig_json" ]]; then
    echo "VERDICT=HOLD stage=observability status=uncovered=HOLD signal=all reason=missing_file" >&2
    return 1
  fi
  python3 -I - "$sig_json" <<'PY'
import json
import sys

REQUIRED_SIGNALS = {
    "freeze_admission",
    "sessions_connections_leases_unflushed",
    "strict_boot_identity_attestation",
    "mapper_cipher_escrow_header",
    "exact_inventory_write_sinks_release_delta",
    "provisioner_hostkey_parity",
    "q4_quiescence_actual_off",
    "mgmt_failover_partial_routes",
    "qfr_recovery_command_terminators",
    "final_release_b5_partial_unpause",
    "retained_root_disk_residue",
    "lb_dns_precedence_fallback",
    "dsar_erasure_continuity",
}
ITEM_KEYS = {
    "id",
    "existing_reader",
    "uses_ssh",
    "generic_collector",
    "new_persistent_store",
    "alert_sql_changed",
    "synthetic_control_detection_fired",
    "synthetic_control_readback_verified",
}

def hold(signal_id: str, reason: str) -> None:
    print(f"VERDICT=HOLD stage=observability status=uncovered=HOLD signal={signal_id} reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("all", "malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
except Exception:
    hold("all", "malformed_json")

if type(data) is not dict or set(data.keys()) != {"signals"} or type(data["signals"]) is not list:
    hold("all", "schema_mismatch")

seen: set[str] = set()
for sig in data["signals"]:
    if type(sig) is not dict or set(sig.keys()) != ITEM_KEYS:
        hold("unknown", "signal_schema_mismatch")
    sid = sig["id"]
    if type(sid) is not str or sid not in REQUIRED_SIGNALS:
        hold(str(sid), "unknown_signal")
    if sid in seen:
        hold(sid, "duplicate_signal")
    seen.add(sid)
    if type(sig["existing_reader"]) is not str or not sig["existing_reader"].strip():
        hold(sid, "missing_existing_reader")
    if sig["uses_ssh"] is not False:
        hold(sid, "ssh_path_forbidden")
    if sig["generic_collector"] is not False:
        hold(sid, "generic_collector_forbidden")
    if sig["new_persistent_store"] is not False:
        hold(sid, "new_persistent_store_forbidden")
    if sig["alert_sql_changed"] is not False:
        hold(sid, "alert_sql_change_forbidden")
    if sig["synthetic_control_detection_fired"] is not True:
        hold(sid, "synthetic_detection_unverified")
    if sig["synthetic_control_readback_verified"] is not True:
        hold(sid, "synthetic_readback_unverified")

missing = sorted(REQUIRED_SIGNALS - seen)
if missing:
    hold(missing[0], "signal_missing")

print(f"PASS stage=observability covered={len(seen)}/{len(REQUIRED_SIGNALS)}")
PY
}

# 8. Live GitHub API freeze-window release/apply containment
web1_quiesce_verify_live_freeze_containment() {
  _wqg_no_xtrace || return $?
  local runs_json="${1:-}" freeze_start="${2:-}"
  if [[ -z "$runs_json" || ! -r "$runs_json" || -z "$freeze_start" ]]; then
    echo "VERDICT=HOLD stage=live_freeze_containment reason=missing_input" >&2
    return 1
  fi
  python3 -I - "$runs_json" "$freeze_start" <<'PY'
import datetime
import json
import re
import sys

runs_path, freeze_s = sys.argv[1:3]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=live_freeze_containment reason={reason}", file=sys.stderr)
    sys.exit(1)

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

try:
    raw = open(runs_path, "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold("malformed_json")
    data = json.loads(raw.decode("utf-8", errors="strict"))
except Exception:
    hold("malformed_json")

freeze_dt = parse_ts(freeze_s)
run_list = data.get("workflow_runs") if type(data) is dict else data
if type(run_list) is not list:
    hold("live_runs_malformed")

for r in run_list:
    if type(r) is not dict:
        hold("live_runs_malformed")
    if r.get("status") != "completed":
        hold("live_uncontained_active_run")
    r_created = parse_ts(r.get("created_at"))
    r_latest = r_created
    upd = r.get("updated_at")
    if upd is not None:
        r_upd = parse_ts(upd)
        if r_upd > r_latest:
            r_latest = r_upd
    if r_latest >= freeze_dt and r.get("conclusion") != "skipped":
        hold("live_uncontained_freeze_window_run")

print(f"PASS stage=live_freeze_containment checked={len(run_list)}")
PY
}

# 9. Full Q4 bundle grader — isolated subshell `( ... )` keeps EXIT trap invisible to caller (ADR-129)
web1_quiesce_grade_q4_bundle() (
  _wqg_no_xtrace || exit $?
  local ev_json="${1:-}" b2_json="${2:-}" runs_json="${3:-}"
  if [[ -z "$ev_json" || ! -r "$ev_json" || -z "$b2_json" || ! -r "$b2_json" ]]; then
    echo "VERDICT=HOLD stage=q4_bundle reason=missing_input" >&2
    exit 1
  fi
  if [[ -n "$runs_json" && ! -r "$runs_json" ]]; then
    echo "VERDICT=HOLD stage=q4_bundle reason=runs_file_unreadable" >&2
    exit 1
  fi

  local scratch rc=0
  scratch="$(mktemp -d)" || { echo "VERDICT=HOLD stage=q4_bundle reason=scratch_dir_failed" >&2; exit 1; }
  if [[ -z "$scratch" || ! -d "$scratch" ]]; then
    echo "VERDICT=HOLD stage=q4_bundle reason=scratch_dir_failed" >&2
    exit 1
  fi
  trap 'rm -rf -- "$scratch"' EXIT

  local meta
  meta=$(python3 -I - "$ev_json" "$b2_json" "$scratch" <<'PY'
import datetime
import json
import os
import re
import sys

ev_path, b2_path, out_dir = sys.argv[1:4]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
REQUIRED = {
    "q1", "q2", "b1", "q3", "b2", "q4",
    "inventory_baseline", "inventory_post",
    "retained_root_disk", "dsar", "observability",
}

def hold(reason: str) -> None:
    print(f"VERDICT=HOLD stage=q4_bundle reason={reason}", file=sys.stderr)
    sys.exit(1)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def strict_load(path: str):
    try:
        raw = open(path, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            hold("malformed_json")
        return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    except Exception:
        hold("malformed_json")

def parse_ts(val) -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold("invalid_timestamp")
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold("invalid_timestamp")

ev = strict_load(ev_path)
b2_ext = strict_load(b2_path)
if type(ev) is not dict or set(ev.keys()) != REQUIRED:
    hold("bundle_schema_mismatch")
if type(b2_ext) is not dict or type(ev["b2"]) is not dict:
    hold("b2_schema_mismatch")
if ev["b2"] != b2_ext:
    hold("b2_evidence_mismatch")

q3 = ev["q3"]
if (
    type(q3) is not dict
    or set(q3.keys()) != {"transition", "b1_bundle_sha256", "old_web1_weight", "web2_weight", "verified_at"}
    or q3["transition"] != "Q3"
    or q3["b1_bundle_sha256"] != ev["b1"].get("bundle_sha256")
    or type(q3["old_web1_weight"]) is not int or q3["old_web1_weight"] != 0
    or type(q3["web2_weight"]) is not int or q3["web2_weight"] != 1
):
    hold("q3_stage_invalid")

try:
    t_q1 = parse_ts(ev["q1"]["verified_at"])
    t_q2 = parse_ts(ev["q2"]["verified_at"])
    t_b1 = parse_ts(ev["b1"]["verified_at"])
    t_q3 = parse_ts(q3["verified_at"])
    t_b2 = parse_ts(ev["b2"]["verified_at"])
    t_q4s = parse_ts(ev["q4"]["started_at"])
    t_q4e = parse_ts(ev["q4"]["actual_off_at"])
except (KeyError, TypeError):
    hold("missing_stage_timestamp")

if not (t_q1 <= t_q2 <= t_b1 <= t_q3 <= t_b2 <= t_q4s <= t_q4e):
    hold("chronology_order_violation")

for k in REQUIRED:
    with open(os.path.join(out_dir, f"{k}.json"), "w", encoding="utf-8") as fh:
        json.dump(ev[k], fh)

with open(os.path.join(out_dir, "prior_b1.json"), "w", encoding="utf-8") as fh:
    json.dump({"bundle_ids": [ev["b1"]["bundle_id"]], "bundle_sha256s": [ev["b1"]["bundle_sha256"]]}, fh)

print(f"{ev['q1']['verified_at']}\t{ev['q4']['bundle_id']}\t{ev['q4']['actual_off_at']}")
PY
  ) || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    exit "$rc"
  fi

  local q1_ts q4_bid q4_off
  IFS=$'\t' read -r q1_ts q4_bid q4_off <<< "$meta"

  web1_quiesce_verify_q1_freeze "$scratch/q1.json" >/dev/null || exit 1
  web1_quiesce_verify_q2_drain "$scratch/q2.json" >/dev/null || exit 1
  web1_quiesce_verify_boundary B1 "$scratch/b1.json" >/dev/null || exit 1
  web1_quiesce_verify_boundary B2 "$b2_json" "$scratch/prior_b1.json" >/dev/null || exit 1
  web1_quiesce_verify_q4_offhost "$scratch/q4.json" "$b2_json" >/dev/null || exit 1
  web1_quiesce_verify_inventory_and_sinks "$scratch/inventory_baseline.json" "$scratch/inventory_post.json" >/dev/null || exit 1
  web1_quiesce_verify_retained_root_disk_and_dsar "$scratch/retained_root_disk.json" "$scratch/dsar.json" >/dev/null || exit 1
  web1_quiesce_verify_observability_coverage "$scratch/observability.json" >/dev/null || exit 1

  if [[ -n "$runs_json" ]]; then
    web1_quiesce_verify_live_freeze_containment "$runs_json" "$q1_ts" >/dev/null || exit 1
  fi

  echo "VERDICT=ELIGIBLE_FOR_F_GATE stage=q4_bundle bundle_id=${q4_bid} actual_off_at=${q4_off}"
  exit 0
)
