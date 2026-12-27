#!/usr/bin/env bash
# web1-quiesce-gate.sh — fail-closed Q1-Q4 quiescence, B1-B5 non-reusable boundaries,
# exact pre/post & release-delta inventory + persistent write-sink census, retained root-disk
# & DSAR continuity, Phase 2.2 observability signal coverage (uncovered=HOLD), and live
# GitHub API freeze-window containment gate library (Ref #14081, Vehicle #2).
#
# Sourced library ONLY: never installs caller-visible EXIT or RETURN traps (ADR-129),
# allocates zero temporary scratch files on disk (grades Q4 bundles in-memory in one
# stdlib-only python3 -I invocation), refuses xtrace (rc 78), makes zero network/SSH calls,
# and grades JSON evidence only (not Terraform plans).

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

# Single-source stdlib-only Python validator dispatcher for all 9 gate stages.
_wqg_run_py() {
  python3 -I - "$@" <<'PY'
import datetime
import json
import re
import sys
from typing import Any

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
NUM_STR_RE = re.compile(r"\A[1-9][0-9]*\Z")
BUNDLE_ID_RE = re.compile(r"\A[A-Za-z0-9._-]{1,128}\Z")
SAFE_SIG_RE = re.compile(r"\A[A-Za-z0-9_.-]{1,64}\Z")

MAX_TTL = datetime.timedelta(hours=24)
MAX_FUTURE_SKEW = datetime.timedelta(minutes=5)
NOW_DT = datetime.datetime.now(datetime.timezone.utc)

Q1_REQUIRED = {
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

Q2_REQUIRED = {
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
    "reflog_only_commits",
    "outside_worktrees",
    "ignored_trees",
    "unknown_data_entries",
    "replication_backlog",
    "verified_at",
}
# unflushed_work and dirty_worktrees both carry the total of the unflushed count (#12870, ADR-357), so "dirty" means "not proven saved in
# git-data", not only "has uncommitted files". git_index_locks and tmp_packs count only under a root that a running container mounts. All
# come from `gh workflow run web-worktree-flush.yml` (VERDICT line and totals); its `unknown` is not an integer, so it can never pass.
# So do the numbers that the total leaves out (FLUSH_COUNT_SIDE_NUMBERS in scripts/lib/flush-count-render.sh): a host with only those left
# still holds work. #12870 PR 4 relaxes reflog_only_commits and ignored_trees once their owners were told.
Q2_ZERO_INT_KEYS = (
    "agent_sessions_live",
    "write_leases_live",
    "dirty_worktrees",
    "git_index_locks",
    "tmp_packs",
    "gc_pids",
    "redis_temp_writes",
    "backup_pending",
    "overlay_pending",
    "reflog_only_commits",
    "outside_worktrees",
    "ignored_trees",
    "unknown_data_entries",
    "replication_backlog",
)

SOLE_TARGET = {
    "B1": "Q3",
    "B2": "Q4",
    "B3": "LB_REPOINT",
    "B4": "RESTORE",
    "B5": "UNPAUSE",
}
BOUNDARY_COMMON_KEYS = {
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
    "B1": BOUNDARY_COMMON_KEYS | CONN_ZERO_KEYS | {
        "old_web1_all_connections",
        "web2_write_capable",
        "web2_readonly_connections",
        "web2_eligibility_proven",
    },
    "B2": BOUNDARY_COMMON_KEYS | {
        "q3_weight_readback_ok",
        "old_web1_weight",
        "web2_weight",
        "holder_census_authoritative",
        "live_pq_connectors",
        "old_web1_all_connections",
        "unflushed_work",
        "active_writers",
        "write_leases",
        "old_web1_holder_active",
    },
    "B3": BOUNDARY_COMMON_KEYS | {
        "stale_old_owned_rows",
        "post_r_roster_boot_join_verified",
        "host_identity_verified",
    },
    "B4": BOUNDARY_COMMON_KEYS | CONN_ZERO_KEYS | {
        "stale_old_owned_rows",
        "post_r_roster_boot_join_verified",
        "new_web1_write_capable",
        "new_web1_readonly_eligible",
    },
    "B5": BOUNDARY_COMMON_KEYS | CONN_ZERO_KEYS | {
        "web2_open_customer_http_ws",
        "new_web1_write_capable",
        "release_created_unflushed",
        "post_release_readbacks_ok",
    },
}

Q4_REQUIRED = {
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
Q4_OPTIONAL = {"stage", "phase", "volume_id", "old_server_id", "b2_bundle_id", "valid_until"}
Q4_STAGES = {"q4_offhost_verify", "pre_quiesce_verify", "q4_exit"}

ENTRY_KEYS = {"rel_path", "type", "size", "sha256", "link_target"}
ENTRY_TYPES = {"file", "dir", "symlink", "other"}
MAPPER_REQUIRED_SINKS = frozenset({
    "worktrees",
    "git_index",
    "conversation_transcripts",
    "dsar_staging_temp",
    "semantic_indexes",
    "container_writable_layers",
    "checkpoints_logs",
})
EPHEMERAL_NON_MAPPER_SINKS = frozenset({
    "tmp",
    "host_swap",
})
REQUIRED_SINKS = MAPPER_REQUIRED_SINKS | EPHEMERAL_NON_MAPPER_SINKS
SINK_KEYS = {"backing", "mapper_path", "explicit_approved_posture", "root_disk_fallback_detected"}
EPHEMERAL_APPROVED_BACKINGS = frozenset({"approved_non_mapper", "ephemeral_tmpfs", "disabled"})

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
RD_ALLOWED_STATES = frozenset({"retained", "detached_retained"})
RD_ALLOWED_ATTACHMENTS = frozenset({"detached", "unattached", "none"})
RD_ALLOWED_DISPOSITIONS = frozenset({"retained_pending_legal_cleanup", "pending_legal_review"})

DSAR_KEYS = {
    "export_staging_mapper_backed",
    "root_disk_export_residue",
    "duplicate_exports_on_interrupt",
    "erasure_reconciler_handoff_ok",
    "pending_retry_idempotent",
    "stale_confirmation_refused",
    "fallback_deadline_tracker_active",
}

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
SIGNAL_ITEM_KEYS = {
    "id",
    "existing_reader",
    "uses_ssh",
    "generic_collector",
    "new_persistent_store",
    "alert_sql_changed",
    "synthetic_control_detection_fired",
    "synthetic_control_readback_verified",
}

BUNDLE_REQUIRED = {
    "q1", "q2", "b1", "q3", "b2", "q4",
    "inventory_baseline", "inventory_post",
    "retained_root_disk", "dsar", "observability",
}


def hold(stage: str, reason: str, extra: str = "") -> None:
    print(f"VERDICT=HOLD stage={stage}{extra} reason={reason}", file=sys.stderr)
    sys.exit(1)


def obs_hold(signal_id: Any, reason: str) -> None:
    safe_sid = signal_id if (type(signal_id) is str and SAFE_SIG_RE.fullmatch(signal_id)) else "invalid"
    print(f"VERDICT=HOLD stage=observability uncovered=HOLD signal={safe_sid} reason={reason}", file=sys.stderr)
    sys.exit(1)


def _no_dup_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    d: dict[str, Any] = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d


def _reject_const(_c: str) -> Any:
    raise ValueError("nonfinite_number")


def strict_load(path: str, stage: str, extra: str = "", is_obs: bool = False) -> Any:
    try:
        with open(path, "rb") as fh:
            raw = fh.read()
        if raw.startswith(b"\xef\xbb\xbf"):
            raise ValueError("bom")
        return json.loads(
            raw.decode("utf-8", errors="strict"),
            object_pairs_hook=_no_dup_pairs,
            parse_constant=_reject_const,
        )
    except Exception:
        if is_obs:
            obs_hold("all", "malformed_json")
        hold(stage, "malformed_json", extra=extra)


def parse_ts(val: Any, stage: str, extra: str = "") -> datetime.datetime:
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        hold(stage, "invalid_timestamp", extra=extra)
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        hold(stage, "invalid_timestamp", extra=extra)


def canonical_type_strict_eq(a: Any, b: Any) -> bool:
    if type(a) is not type(b):
        return False
    if type(a) is dict:
        if set(a.keys()) != set(b.keys()):
            return False
        return all(canonical_type_strict_eq(a[k], b[k]) for k in a)
    if type(a) is list:
        if len(a) != len(b):
            return False
        return all(canonical_type_strict_eq(x, y) for x, y in zip(a, b))
    return a == b


def validate_rel_path(rp: Any, label: str) -> str:
    if type(rp) is not str or not rp:
        hold("inventory_sinks", f"{label}_entry_path_invalid")
    if (
        rp.startswith("/")
        or rp.endswith("/")
        or "\\" in rp
        or "//" in rp
        or any(ch in rp for ch in ("\x00", "\n", "\r", "\t"))
    ):
        hold("inventory_sinks", f"{label}_entry_path_invalid")
    parts = rp.split("/")
    if any(seg in {"", ".", ".."} for seg in parts):
        hold("inventory_sinks", f"{label}_entry_path_invalid")
    return rp


def parse_entries(items: Any, label: str) -> dict[str, tuple[str, int, str | None, str | None]]:
    if type(items) is not list:
        hold("inventory_sinks", f"{label}_entries_invalid")
    out: dict[str, tuple[str, int, str | None, str | None]] = {}
    for it in items:
        if type(it) is not dict or set(it.keys()) != ENTRY_KEYS:
            hold("inventory_sinks", f"{label}_entry_schema_mismatch")
        rp = validate_rel_path(it["rel_path"], label)
        if rp in out:
            hold("inventory_sinks", f"{label}_entry_path_invalid")
        tp = it["type"]
        sz = it["size"]
        sh = it["sha256"]
        lt = it["link_target"]
        if tp not in ENTRY_TYPES:
            hold("inventory_sinks", f"{label}_entry_type_invalid")
        if type(sz) is not int or sz < 0:
            hold("inventory_sinks", f"{label}_entry_size_invalid")
        if tp == "file":
            if type(sh) is not str or not HEX64_RE.fullmatch(sh) or lt is not None:
                hold("inventory_sinks", f"{label}_file_entry_invalid")
        elif tp == "symlink":
            if sh is not None or type(lt) is not str or not lt:
                hold("inventory_sinks", f"{label}_symlink_entry_invalid")
        else:
            if sh is not None or lt is not None:
                hold("inventory_sinks", f"{label}_other_entry_invalid")
        out[rp] = (tp, sz, sh, lt)
    return out


def check_q1_freeze(data: Any) -> tuple[str, int, datetime.datetime]:
    if type(data) is not dict or set(data.keys()) != Q1_REQUIRED:
        hold("q1_freeze", "schema_mismatch")
    t_ver = parse_ts(data["verified_at"], "q1_freeze")
    if t_ver > NOW_DT + MAX_FUTURE_SKEW:
        hold("q1_freeze", "timestamp_in_future")
    if NOW_DT - t_ver > MAX_TTL:
        hold("q1_freeze", "timestamp_expired")
    if data["flag_status"] != "authoritative":
        hold("q1_freeze", "flag_not_authoritative")
    if data["new_sessions_paused"] is not True:
        hold("q1_freeze", "new_sessions_not_paused")
    if data["exempt_configured"] is not False:
        hold("q1_freeze", "exempt_configured")
    if data["fallback_used"] is not False:
        hold("q1_freeze", "fallback_used")
    if data["stale"] is not False:
        hold("q1_freeze", "stale")
    if data["invalid_count_mapped_zero"] is not False:
        hold("q1_freeze", "invalid_count_mapped_zero")
    if type(data["untracked_starts"]) is not int or data["untracked_starts"] != 0:
        hold("q1_freeze", "untracked_starts")
    if data["entry_routes_registered"] is not True or data["entry_routes_finally_release"] is not True:
        hold("q1_freeze", "entry_routes_incomplete")
    if type(data["reporter_level"]) is not int or data["reporter_level"] < 40:
        hold("q1_freeze", "reporter_level_below_warn")
    if type(data["agent_sessions_live"]) is not int or data["agent_sessions_live"] < 0:
        hold("q1_freeze", "invalid_agent_sessions_live")
    return data["verified_at"], data["agent_sessions_live"], t_ver


def check_q2_drain(data: Any) -> tuple[str, datetime.datetime]:
    if type(data) is not dict or set(data.keys()) != Q2_REQUIRED:
        hold("q2_drain", "schema_mismatch")
    t_ver = parse_ts(data["verified_at"], "q2_drain")
    if t_ver > NOW_DT + MAX_FUTURE_SKEW:
        hold("q2_drain", "timestamp_in_future")
    if NOW_DT - t_ver > MAX_TTL:
        hold("q2_drain", "timestamp_expired")
    if (
        data["weights_unchanged"] is not True
        or type(data["old_web1_weight"]) is not int
        or data["old_web1_weight"] != 1
        or type(data["web2_weight"]) is not int
        or data["web2_weight"] != 0
    ):
        hold("q2_drain", "weights_changed_before_b1")
    if (
        data["lease_census_includes_web_host_keys"] is not True
        or data["lease_census_includes_fallback_host_ids"] is not True
        or data["lease_census_joined_host_identity"] is not True
    ):
        hold("q2_drain", "lease_census_incomplete")
    for k in Q2_ZERO_INT_KEYS:
        if type(data[k]) is not int or data[k] != 0:
            hold("q2_drain", "drain_incomplete")
    return data["verified_at"], t_ver


def check_boundary(bname: str, data: Any, prior: Any = None) -> tuple[str, datetime.datetime, datetime.datetime, datetime.datetime]:
    extra = f" boundary={bname}"
    if bname not in SOLE_TARGET:
        hold("boundary", "unknown_boundary", extra=extra)
    if type(data) is not dict or set(data.keys()) != BOUNDARY_KEYS[bname]:
        hold("boundary", "schema_mismatch", extra=extra)
    if data["boundary"] != bname:
        hold("boundary", "boundary_name_mismatch", extra=extra)
    if data["sole_authorized_mutation"] != SOLE_TARGET[bname]:
        hold("boundary", "unauthorized_mutation_for_boundary", extra=extra)

    bid = data["bundle_id"]
    bsha = data["bundle_sha256"]
    if type(bid) is not str or not BUNDLE_ID_RE.fullmatch(bid):
        hold("boundary", "invalid_bundle_id", extra=extra)
    if type(bsha) is not str or not HEX64_RE.fullmatch(bsha):
        hold("boundary", "invalid_bundle_sha256", extra=extra)

    t_col = parse_ts(data["collected_at"], "boundary", extra=extra)
    t_ver = parse_ts(data["verified_at"], "boundary", extra=extra)
    t_val = parse_ts(data["valid_until"], "boundary", extra=extra)
    if t_val <= t_col or (t_val - t_col) > MAX_TTL:
        hold("boundary", "invalid_validity_bound", extra=extra)
    if not (t_col <= t_ver < t_val):
        hold("boundary", "invalid_validity_bound", extra=extra)
    if t_col > NOW_DT + MAX_FUTURE_SKEW or t_ver > NOW_DT + MAX_FUTURE_SKEW:
        hold("boundary", "timestamp_in_future", extra=extra)
    if NOW_DT >= t_val:
        hold("boundary", "boundary_expired", extra=extra)

    if prior is not None:
        seen_ids: set[str] = set()
        seen_shas: set[str] = set()
        if type(prior) is list:
            for item in prior:
                if type(item) is not str:
                    hold("boundary", "malformed_prior_bundles", extra=extra)
                seen_ids.add(item)
                seen_shas.add(item)
        elif type(prior) is dict and set(prior.keys()) <= {"bundle_ids", "bundle_sha256s"}:
            bids_list = prior.get("bundle_ids", [])
            bshas_list = prior.get("bundle_sha256s", [])
            if type(bids_list) is not list or type(bshas_list) is not list:
                hold("boundary", "malformed_prior_bundles", extra=extra)
            for item in bids_list:
                if type(item) is not str:
                    hold("boundary", "malformed_prior_bundles", extra=extra)
                seen_ids.add(item)
            for item in bshas_list:
                if type(item) is not str:
                    hold("boundary", "malformed_prior_bundles", extra=extra)
                seen_shas.add(item)
        else:
            hold("boundary", "malformed_prior_bundles", extra=extra)
        if bid in seen_ids or bsha in seen_shas:
            hold("boundary", "bundle_reused", extra=extra)

    if bname in {"B1", "B4", "B5"}:
        for k in CONN_ZERO_KEYS:
            if type(data[k]) is not int or data[k] != 0:
                hold("boundary", "nonzero_connection_class", extra=extra)

    if bname == "B1":
        if type(data["old_web1_all_connections"]) is not int or data["old_web1_all_connections"] != 0:
            hold("boundary", "nonzero_connection_class", extra=extra)
        if type(data["web2_write_capable"]) is not int or data["web2_write_capable"] != 0:
            hold("boundary", "nonzero_connection_class", extra=extra)
        if type(data["web2_readonly_connections"]) is not int or data["web2_readonly_connections"] < 0:
            hold("boundary", "invalid_readonly_count", extra=extra)
        if data["web2_eligibility_proven"] is not True:
            hold("boundary", "web2_eligibility_unproven", extra=extra)
    elif bname == "B2":
        if (
            data["q3_weight_readback_ok"] is not True
            or type(data["old_web1_weight"]) is not int
            or data["old_web1_weight"] != 0
            or type(data["web2_weight"]) is not int
            or data["web2_weight"] != 1
        ):
            hold("boundary", "q3_weight_readback_failed", extra=extra)
        if data["holder_census_authoritative"] is not True:
            hold("boundary", "holder_census_unauthoritative", extra=extra)
        if type(data["live_pq_connectors"]) is not int or data["live_pq_connectors"] < 2:
            hold("boundary", "insufficient_pq_connectors", extra=extra)
        for k in ("old_web1_all_connections", "unflushed_work", "active_writers", "write_leases"):
            if type(data[k]) is not int or data[k] != 0:
                hold("boundary", "nonzero_connection_class", extra=extra)
        if data["old_web1_holder_active"] is not False:
            hold("boundary", "old_web1_holder_active", extra=extra)
    elif bname == "B3":
        if type(data["stale_old_owned_rows"]) is not int or data["stale_old_owned_rows"] != 0:
            hold("boundary", "stale_old_owned_rows", extra=extra)
        if data["post_r_roster_boot_join_verified"] is not True:
            hold("boundary", "roster_boot_join_unverified", extra=extra)
        if data["host_identity_verified"] is not True:
            hold("boundary", "host_identity_unverified", extra=extra)
    elif bname == "B4":
        if type(data["stale_old_owned_rows"]) is not int or data["stale_old_owned_rows"] != 0:
            hold("boundary", "stale_old_owned_rows", extra=extra)
        if data["post_r_roster_boot_join_verified"] is not True:
            hold("boundary", "roster_boot_join_unverified", extra=extra)
        if type(data["new_web1_write_capable"]) is not int or data["new_web1_write_capable"] != 0:
            hold("boundary", "nonzero_connection_class", extra=extra)
        if data["new_web1_readonly_eligible"] is not True:
            hold("boundary", "new_web1_ineligible", extra=extra)
    elif bname == "B5":
        if type(data["web2_open_customer_http_ws"]) is not int or data["web2_open_customer_http_ws"] != 0:
            hold("boundary", "nonzero_connection_class", extra=extra)
        if type(data["new_web1_write_capable"]) is not int or data["new_web1_write_capable"] != 0:
            hold("boundary", "nonzero_connection_class", extra=extra)
        if type(data["release_created_unflushed"]) is not int or data["release_created_unflushed"] != 0:
            hold("boundary", "nonzero_connection_class", extra=extra)
        if data["post_release_readbacks_ok"] is not True:
            hold("boundary", "post_release_readbacks_failed", extra=extra)

    return bid, t_col, t_ver, t_val


def check_q4_offhost(
    q4: Any,
    b2: Any,
    want_host: str,
    want_mapper: str,
    verify_b2: bool = True,
) -> tuple[str, str, datetime.datetime, datetime.datetime]:
    if verify_b2:
        check_boundary("B2", b2, None)
    if type(q4) is not dict:
        hold("q4_offhost", "schema_mismatch")
    keys = set(q4.keys())
    if not Q4_REQUIRED.issubset(keys) or not keys.issubset(Q4_REQUIRED | Q4_OPTIONAL):
        hold("q4_offhost", "schema_mismatch")
    if "stage" in q4 and (type(q4["stage"]) is not str or q4["stage"] not in Q4_STAGES):
        hold("q4_offhost", "invalid_stage")
    if "phase" in q4 and q4["phase"] != "Q4":
        hold("q4_offhost", "invalid_phase")
    if "volume_id" in q4 and not (
        (type(q4["volume_id"]) is int and q4["volume_id"] > 0)
        or (type(q4["volume_id"]) is str and NUM_STR_RE.fullmatch(q4["volume_id"]))
    ):
        hold("q4_offhost", "invalid_volume_id")
    if "old_server_id" in q4 and not (
        (type(q4["old_server_id"]) is int and q4["old_server_id"] > 0)
        or (type(q4["old_server_id"]) is str and NUM_STR_RE.fullmatch(q4["old_server_id"]))
    ):
        hold("q4_offhost", "invalid_server_id")

    if q4["expected_host"] != want_host:
        hold("q4_offhost", "wrong_host")
    if type(q4["bundle_id"]) is not str or not BUNDLE_ID_RE.fullmatch(q4["bundle_id"]):
        hold("q4_offhost", "invalid_bundle_id")
    if "b2_bundle_id" in q4:
        if type(q4["b2_bundle_id"]) is not str or not BUNDLE_ID_RE.fullmatch(q4["b2_bundle_id"]):
            hold("q4_offhost", "invalid_b2_bundle_id")
        if q4["b2_bundle_id"] != b2["bundle_id"]:
            hold("q4_offhost", "b2_bundle_id_mismatch")
        if q4["b2_bundle_id"] == q4["bundle_id"]:
            hold("q4_offhost", "b2_bundle_reused")
    if type(q4["bundle_sha256"]) is not str or not HEX64_RE.fullmatch(q4["bundle_sha256"]):
        hold("q4_offhost", "invalid_bundle_sha256")
    if type(q4["b2_bundle_sha256"]) is not str or q4["b2_bundle_sha256"] != b2["bundle_sha256"]:
        hold("q4_offhost", "b2_bundle_sha256_mismatch")
    if q4["bundle_id"] == b2["bundle_id"] or q4["bundle_sha256"] == b2["bundle_sha256"]:
        hold("q4_offhost", "b2_bundle_reused")

    t_b2_ver = parse_ts(b2["verified_at"], "q4_offhost")
    t_b2_val = parse_ts(b2["valid_until"], "q4_offhost")
    t_start = parse_ts(q4["started_at"], "q4_offhost")
    t_off = parse_ts(q4["actual_off_at"], "q4_offhost")
    if not (t_b2_ver <= t_start <= t_off):
        hold("q4_offhost", "chronology_order_violation")
    if t_start >= t_b2_val:
        hold("q4_offhost", "b2_expired_before_q4")
    if t_start > NOW_DT + MAX_FUTURE_SKEW or t_off > NOW_DT + MAX_FUTURE_SKEW:
        hold("q4_offhost", "timestamp_in_future")
    if "valid_until" in q4:
        t_q4_val = parse_ts(q4["valid_until"], "q4_offhost")
        if not (t_off < t_q4_val):
            hold("q4_offhost", "valid_until_before_actual_off")
        if (t_q4_val - t_off) > MAX_TTL:
            hold("q4_offhost", "ttl_exceeds_24h")
        if NOW_DT >= t_q4_val:
            hold("q4_offhost", "q4_evidence_expired")

    if q4["offhost_positive_controls_passed"] is not True:
        hold("q4_offhost", "offhost_controls_failed")
    if type(q4["active_writers"]) is not int or q4["active_writers"] != 0:
        hold("q4_offhost", "writers_active")
    if (
        q4["containers_stopped"] is not True
        or q4["sync_completed"] is not True
        or q4["unmount_completed"] is not True
        or q4["cryptclose_completed"] is not True
    ):
        hold("q4_offhost", "quiesce_sequence_incomplete")
    if q4["mapper_path"] != want_mapper:
        hold("q4_offhost", "wrong_mapper_path")
    if q4["mountpoint_active"] is not False or q4["mapper_active"] is not False:
        hold("q4_offhost", "mapper_or_mount_active")
    if q4["acpi_only"] is not False:
        hold("q4_offhost", "acpi_only_forbidden")
    if q4["bounded_poll_only"] is not False:
        hold("q4_offhost", "bounded_poll_only_forbidden")
    if q4["provider_status"] != "off":
        hold("q4_offhost", "provider_not_actual_off")
    if q4["volume_delete_protection"] is not True:
        hold("q4_offhost", "volume_unprotected")
    if q4["direct_argv_used"] is not False:
        hold("q4_offhost", "direct_argv_forbidden")

    return q4["bundle_id"], q4["actual_off_at"], t_start, t_off


def check_inventory_and_sinks(base: Any, post: Any, delta: Any, want_mapper: str) -> tuple[int, int]:
    if type(base) is not dict or set(base.keys()) != {"collected_at", "entries"}:
        hold("inventory_sinks", "baseline_schema_mismatch")
    t_base = parse_ts(base["collected_at"], "inventory_sinks")
    if t_base > NOW_DT + MAX_FUTURE_SKEW:
        hold("inventory_sinks", "timestamp_in_future")
    base_map = parse_entries(base["entries"], "baseline")
    if len(base_map) < 1:
        hold("inventory_sinks", "baseline_inventory_empty")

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

    if delta is not None:
        if type(post) is not dict or set(post.keys()) != b5_keys:
            hold("inventory_sinks", "post_b5_schema_mismatch")
    else:
        if type(post) is not dict or set(post.keys()) != pre_writer_keys:
            hold("inventory_sinks", "post_schema_mismatch")

    t_post = parse_ts(post["collected_at"], "inventory_sinks")
    if t_post > NOW_DT + MAX_FUTURE_SKEW:
        hold("inventory_sinks", "timestamp_in_future")
    if t_post < t_base:
        hold("inventory_sinks", "inventory_timestamp_inverted")

    if post["sentinel_verified_before_writers"] is not True:
        hold("inventory_sinks", "sentinel_unverified")
    if post["fallback_refusal_control_passed"] is not True:
        hold("inventory_sinks", "fallback_refusal_control_failed")
    if type(post["writers_started"]) is not bool or type(post["containers_started"]) is not bool:
        hold("inventory_sinks", "writer_flags_invalid")

    if delta is None:
        if post["writers_started"] is not False or post["containers_started"] is not False:
            hold("inventory_sinks", "writers_started_prematurely")
    else:
        if post["writers_started"] is not True:
            hold("inventory_sinks", "b5_writers_not_started")

    sinks = post["write_sinks"]
    if type(sinks) is not dict or set(sinks.keys()) != REQUIRED_SINKS:
        hold("inventory_sinks", "write_sinks_schema_mismatch")
    for sname, sobj in sinks.items():
        if type(sobj) is not dict or set(sobj.keys()) != SINK_KEYS:
            hold("inventory_sinks", "write_sink_entry_invalid")
        if sobj["root_disk_fallback_detected"] is not False:
            hold("inventory_sinks", "root_disk_fallback_detected")
        backing = sobj["backing"]
        mpath = sobj["mapper_path"]
        approved = sobj["explicit_approved_posture"]
        if type(approved) is not bool:
            hold("inventory_sinks", "write_sink_entry_invalid")
        is_mapper = (backing == "mapper" and mpath == want_mapper)
        if sname in MAPPER_REQUIRED_SINKS:
            if not is_mapper:
                hold("inventory_sinks", "persistent_sink_requires_mapper")
        else:
            is_approved_ephemeral = (
                approved is True
                and backing in EPHEMERAL_APPROVED_BACKINGS
                and mpath is None
            )
            if not (is_mapper or is_approved_ephemeral):
                hold("inventory_sinks", "unbacked_write_sink")

    post_map = parse_entries(post["entries"], "post")
    if len(post_map) < 1:
        hold("inventory_sinks", "post_inventory_empty")

    if delta is None:
        if post_map != base_map:
            hold("inventory_sinks", "inventory_exact_mismatch")
    else:
        if type(delta) is not dict or set(delta.keys()) != {"pre_approved", "permitted_writers", "add", "update", "remove"}:
            hold("inventory_sinks", "release_delta_schema_mismatch")
        if delta["pre_approved"] is not True:
            hold("inventory_sinks", "release_delta_not_approved")
        pw = delta["permitted_writers"]
        if type(pw) is not list or not pw or not all(type(x) is str and x.strip() for x in pw):
            hold("inventory_sinks", "permitted_writers_invalid")
        if post["sentinel_reverified_at_b5"] is not True:
            hold("inventory_sinks", "b5_sentinel_unverified")
        post_pw = post["permitted_writers"]
        if type(post_pw) is not list or not post_pw or not all(type(x) is str and x.strip() for x in post_pw):
            hold("inventory_sinks", "permitted_writers_invalid")
        if post_pw != pw:
            hold("inventory_sinks", "permitted_writers_mismatch")

        adds = parse_entries(delta["add"], "delta_add")
        updates = parse_entries(delta["update"], "delta_update")
        removes_raw = delta["remove"]
        if type(removes_raw) is not list:
            hold("inventory_sinks", "delta_remove_invalid")
        removes: list[str] = []
        remove_set: set[str] = set()
        for rp in removes_raw:
            norm_rp = validate_rel_path(rp, "delta_remove")
            if norm_rp in remove_set:
                hold("inventory_sinks", "delta_remove_duplicate")
            remove_set.add(norm_rp)
            removes.append(norm_rp)

        add_keys = set(adds.keys())
        update_keys = set(updates.keys())
        if (add_keys & remove_set) or (add_keys & update_keys) or (update_keys & remove_set):
            hold("inventory_sinks", "delta_overlapping_paths")

        expected = dict(base_map)
        for rp in removes:
            if rp not in expected:
                hold("inventory_sinks", "delta_remove_missing_path")
            del expected[rp]
        for rp, rec in updates.items():
            if rp not in expected:
                hold("inventory_sinks", "delta_update_missing_path")
            if rec[0] != expected[rp][0]:
                hold("inventory_sinks", "delta_update_type_change")
            expected[rp] = rec
        for rp, rec in adds.items():
            if rp in expected:
                hold("inventory_sinks", "delta_add_duplicate_path")
            expected[rp] = rec
        if post_map != expected:
            hold("inventory_sinks", "release_delta_mismatch")

    return len(post_map), len(sinks)


def check_retained_root_disk_and_dsar(rd: Any, dsar: Any) -> str:
    if type(rd) is not dict or set(rd.keys()) != RD_KEYS:
        hold("root_disk_dsar", "root_disk_schema_mismatch")
    if type(dsar) is not dict or set(dsar.keys()) != DSAR_KEYS:
        hold("root_disk_dsar", "dsar_schema_mismatch")

    if rd["keep_disk"] is not True:
        hold("root_disk_dsar", "keep_disk_required")
    for k in ("id", "state", "image", "attachment", "purpose", "disposition"):
        if type(rd[k]) is not str or not rd[k].strip():
            hold("root_disk_dsar", "root_disk_field_blank")
    if not BUNDLE_ID_RE.fullmatch(rd["id"]):
        hold("root_disk_dsar", "root_disk_id_invalid")
    if rd["state"] not in RD_ALLOWED_STATES:
        hold("root_disk_dsar", "root_disk_state_invalid")
    if rd["attachment"] not in RD_ALLOWED_ATTACHMENTS:
        hold("root_disk_dsar", "root_disk_attachment_invalid")
    if rd["disposition"] not in RD_ALLOWED_DISPOSITIONS:
        hold("root_disk_dsar", "root_disk_disposition_invalid")
    if type(rd["size_gb"]) is not int or rd["size_gb"] < 1:
        hold("root_disk_dsar", "root_disk_size_invalid")
    if rd["residue_assessed"] is not True:
        hold("root_disk_dsar", "residue_not_assessed")
    if rd["art5_2_decommission_recorded"] is not True:
        hold("root_disk_dsar", "art5_2_record_missing")
    if rd["d38_clears_residue_claimed"] is not False:
        hold("root_disk_dsar", "d38_claim_forbidden")
    if rd["secure_erasure_claimed"] is not False:
        hold("root_disk_dsar", "secure_erasure_claim_forbidden")

    if (
        type(dsar["root_disk_export_residue"]) is not int
        or dsar["root_disk_export_residue"] != 0
        or type(dsar["duplicate_exports_on_interrupt"]) is not int
        or dsar["duplicate_exports_on_interrupt"] != 0
    ):
        hold("root_disk_dsar", "dsar_residue_or_duplicate")
    for k in (
        "export_staging_mapper_backed",
        "erasure_reconciler_handoff_ok",
        "pending_retry_idempotent",
        "stale_confirmation_refused",
        "fallback_deadline_tracker_active",
    ):
        if dsar[k] is not True:
            hold("root_disk_dsar", "dsar_continuity_failed")

    return rd["id"]


def check_observability_coverage(data: Any) -> int:
    if type(data) is not dict or set(data.keys()) != {"signals"} or type(data["signals"]) is not list:
        obs_hold("all", "schema_mismatch")

    seen: set[str] = set()
    for sig in data["signals"]:
        if type(sig) is not dict or set(sig.keys()) != SIGNAL_ITEM_KEYS:
            obs_hold("unknown", "signal_schema_mismatch")
        sid = sig["id"]
        if type(sid) is not str or sid not in REQUIRED_SIGNALS:
            obs_hold(sid, "unknown_signal")
        if sid in seen:
            obs_hold(sid, "duplicate_signal")
        seen.add(sid)
        if type(sig["existing_reader"]) is not str or not sig["existing_reader"].strip():
            obs_hold(sid, "missing_existing_reader")
        if sig["uses_ssh"] is not False:
            obs_hold(sid, "ssh_path_forbidden")
        if sig["generic_collector"] is not False:
            obs_hold(sid, "generic_collector_forbidden")
        if sig["new_persistent_store"] is not False:
            obs_hold(sid, "new_persistent_store_forbidden")
        if sig["alert_sql_changed"] is not False:
            obs_hold(sid, "alert_sql_change_forbidden")
        if sig["synthetic_control_detection_fired"] is not True:
            obs_hold(sid, "synthetic_detection_unverified")
        if sig["synthetic_control_readback_verified"] is not True:
            obs_hold(sid, "synthetic_readback_unverified")

    missing = sorted(REQUIRED_SIGNALS - seen)
    if missing:
        obs_hold(missing[0], "signal_missing")
    return len(seen)


def _check_run_list(run_list: list[Any], freeze_dt: datetime.datetime) -> int:
    for r in run_list:
        if type(r) is not dict:
            hold("live_freeze_containment", "live_runs_malformed")
        if r.get("status") != "completed":
            hold("live_freeze_containment", "live_uncontained_active_run")
        r_created = parse_ts(r.get("created_at"), "live_freeze_containment")
        r_latest = r_created
        upd = r.get("updated_at")
        if upd is not None:
            r_upd = parse_ts(upd, "live_freeze_containment")
            if r_upd > r_latest:
                r_latest = r_upd
        if r_latest >= freeze_dt and r.get("conclusion") != "skipped":
            hold("live_freeze_containment", "live_uncontained_freeze_window_run")
    return len(run_list)


def _check_api_source(src: Any, freeze_dt: datetime.datetime, require_total: bool = False) -> int:
    if type(src) is not dict:
        hold("live_freeze_containment", "live_runs_malformed")
    runs = src.get("workflow_runs")
    if type(runs) is not list:
        hold("live_freeze_containment", "live_runs_malformed")
    total_count = src.get("total_count")
    if total_count is None:
        if require_total:
            hold("live_freeze_containment", "live_runs_malformed")
    else:
        if type(total_count) is not int or total_count < len(runs):
            hold("live_freeze_containment", "live_runs_malformed")

    active_only = src.get("active_only")
    if active_only is not None and type(active_only) is not bool:
        hold("live_freeze_containment", "live_runs_malformed")

    checked = _check_run_list(runs, freeze_dt)

    if total_count is not None and total_count > len(runs):
        if len(runs) == 0 or active_only is True or len(runs) < 100:
            hold("live_freeze_containment", "freeze_containment_truncated")
        oldest_created = min(parse_ts(r.get("created_at"), "live_freeze_containment") for r in runs)
        if oldest_created >= freeze_dt:
            hold("live_freeze_containment", "freeze_containment_truncated")
    return checked


def check_live_freeze_containment(data: Any, freeze_s: str) -> int:
    freeze_dt = parse_ts(freeze_s, "live_freeze_containment")
    if freeze_dt > NOW_DT + MAX_FUTURE_SKEW:
        hold("live_freeze_containment", "freeze_start_in_future")

    if type(data) is list:
        return _check_run_list(data, freeze_dt)
    if type(data) is dict:
        if "sources" in data:
            sources = data["sources"]
            if type(sources) is not list or not sources:
                hold("live_freeze_containment", "live_runs_malformed")
            total = 0
            for src in sources:
                if type(src) is not dict or "total_count" not in src or "workflow_runs" not in src:
                    hold("live_freeze_containment", "live_runs_malformed")
                total += _check_api_source(src, freeze_dt, require_total=True)
            return total
        if "workflow_runs" in data:
            return _check_api_source(data, freeze_dt)
    hold("live_freeze_containment", "live_runs_malformed")
    return 0


def check_q4_bundle(
    ev: Any,
    b2_ext: Any,
    runs_data: Any,
    want_host: str,
    want_mapper: str,
) -> tuple[str, str]:
    if type(ev) is not dict or set(ev.keys()) != BUNDLE_REQUIRED:
        hold("q4_bundle", "bundle_schema_mismatch")
    for k in BUNDLE_REQUIRED:
        if type(ev[k]) is not dict:
            hold("q4_bundle", "bundle_section_not_object")
    if type(b2_ext) is not dict:
        hold("q4_bundle", "b2_schema_mismatch")
    if not canonical_type_strict_eq(ev["b2"], b2_ext):
        hold("q4_bundle", "b2_evidence_mismatch")

    q3 = ev["q3"]
    if (
        set(q3.keys()) != {"transition", "b1_bundle_sha256", "old_web1_weight", "web2_weight", "verified_at"}
        or q3["transition"] != "Q3"
        or q3["b1_bundle_sha256"] != ev["b1"].get("bundle_sha256")
        or type(q3["old_web1_weight"]) is not int
        or q3["old_web1_weight"] != 0
        or type(q3["web2_weight"]) is not int
        or q3["web2_weight"] != 1
    ):
        hold("q4_bundle", "q3_stage_invalid")
    t_q3 = parse_ts(q3["verified_at"], "q4_bundle")
    if t_q3 > NOW_DT + MAX_FUTURE_SKEW:
        hold("q4_bundle", "timestamp_in_future")

    q1_ts, _q1_live, t_q1 = check_q1_freeze(ev["q1"])
    _q2_ts, t_q2 = check_q2_drain(ev["q2"])
    b1_bid, t_b1_col, t_b1_ver, t_b1_val = check_boundary("B1", ev["b1"], None)
    prior_b1 = {
        "bundle_ids": [b1_bid],
        "bundle_sha256s": [ev["b1"]["bundle_sha256"]],
    }
    _b2_bid, t_b2_col, t_b2_ver, t_b2_val = check_boundary("B2", b2_ext, prior_b1)
    q4_bid, q4_off, t_q4s, t_q4e = check_q4_offhost(
        ev["q4"], b2_ext, want_host, want_mapper, verify_b2=False
    )

    if not (
        t_q1 <= t_q2 <= t_b1_col <= t_b1_ver <= t_q3 <= t_b2_col <= t_b2_ver <= t_q4s <= t_q4e
    ):
        hold("q4_bundle", "chronology_order_violation")
    if t_q3 >= t_b1_val or t_q4s >= t_b2_val or NOW_DT >= t_b1_val or NOW_DT >= t_b2_val:
        hold("q4_bundle", "boundary_expired")

    check_inventory_and_sinks(ev["inventory_baseline"], ev["inventory_post"], None, want_mapper)
    check_retained_root_disk_and_dsar(ev["retained_root_disk"], ev["dsar"])

    dsar_sink = ev["inventory_post"]["write_sinks"]["dsar_staging_temp"]
    if not (
        dsar_sink["backing"] == "mapper"
        and dsar_sink["mapper_path"] == want_mapper
        and ev["dsar"]["export_staging_mapper_backed"] is True
    ):
        hold("q4_bundle", "dsar_staging_sink_mismatch")

    check_observability_coverage(ev["observability"])

    if runs_data is not None:
        check_live_freeze_containment(runs_data, q1_ts)

    return q4_bid, q4_off


def main(argv: list[str]) -> int:
    if not argv:
        hold("dispatch", "missing_subcommand")
    cmd = argv[0]
    if cmd == "q1":
        ts, live, _ = check_q1_freeze(strict_load(argv[1], "q1_freeze"))
        print(f"VERDICT=PASS stage=q1_freeze verified_at={ts} agent_sessions_live={live}")
        return 0
    if cmd == "q2":
        ts, _ = check_q2_drain(strict_load(argv[1], "q2_drain"))
        print(f"VERDICT=PASS stage=q2_drain verified_at={ts}")
        return 0
    if cmd == "boundary":
        bname, bpath, prior_path = argv[1], argv[2], argv[3]
        extra = f" boundary={bname}"
        data = strict_load(bpath, "boundary", extra=extra)
        prior = strict_load(prior_path, "boundary", extra=extra) if prior_path else None
        bid, _, _, _ = check_boundary(bname, data, prior)
        print(f"VERDICT=PASS stage=boundary boundary={bname} sole_target={SOLE_TARGET[bname]} bundle_id={bid}")
        return 0
    if cmd == "q4":
        q4_path, b2_path, want_host, want_mapper = argv[1:5]
        b2 = strict_load(b2_path, "boundary", extra=" boundary=B2")
        q4 = strict_load(q4_path, "q4_offhost")
        bid, off_at, _, _ = check_q4_offhost(q4, b2, want_host, want_mapper, verify_b2=True)
        print(f"VERDICT=PASS stage=q4_offhost bundle_id={bid} actual_off_at={off_at}")
        return 0
    if cmd == "inventory":
        base_path, post_path, delta_path, want_mapper = argv[1:5]
        base = strict_load(base_path, "inventory_sinks")
        post = strict_load(post_path, "inventory_sinks")
        delta = strict_load(delta_path, "inventory_sinks") if delta_path else None
        entries_n, sinks_n = check_inventory_and_sinks(base, post, delta, want_mapper)
        print(f"VERDICT=PASS stage=inventory_sinks entries={entries_n} sinks={sinks_n}")
        return 0
    if cmd == "root_disk_dsar":
        rd = strict_load(argv[1], "root_disk_dsar")
        dsar = strict_load(argv[2], "root_disk_dsar")
        disk_id = check_retained_root_disk_and_dsar(rd, dsar)
        print(f"VERDICT=PASS stage=root_disk_dsar disk_id={disk_id}")
        return 0
    if cmd == "observability":
        data = strict_load(argv[1], "observability", is_obs=True)
        cov = check_observability_coverage(data)
        print(f"VERDICT=PASS stage=observability covered={cov}/{len(REQUIRED_SIGNALS)}")
        return 0
    if cmd == "live_freeze":
        data = strict_load(argv[1], "live_freeze_containment")
        checked = check_live_freeze_containment(data, argv[2])
        print(f"VERDICT=PASS stage=live_freeze_containment checked={checked}")
        return 0
    if cmd == "grade_bundle":
        ev_path, b2_path, runs_path, want_host, want_mapper = argv[1:6]
        ev = strict_load(ev_path, "q4_bundle")
        b2 = strict_load(b2_path, "q4_bundle")
        runs = strict_load(runs_path, "live_freeze_containment") if runs_path else None
        q4_bid, q4_off = check_q4_bundle(ev, b2, runs, want_host, want_mapper)
        print(f"VERDICT=ELIGIBLE_FOR_F_GATE stage=q4_bundle bundle_id={q4_bid} actual_off_at={q4_off}")
        return 0
    hold("dispatch", "unknown_subcommand")
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
PY
}

# 1. Q1 continuous fail-closed freeze verifier (explicitly permits agent_sessions_live >= 0)
web1_quiesce_verify_q1_freeze() {
  _wqg_no_xtrace || return $?
  local q1_json="${1:-}"
  if [[ -z "$q1_json" || ! -r "$q1_json" ]]; then
    echo "VERDICT=HOLD stage=q1_freeze reason=missing_file" >&2
    return 1
  fi
  _wqg_run_py q1 "$q1_json"
}

# 2. Q2 write-capable drain with weights unchanged
web1_quiesce_verify_q2_drain() {
  _wqg_no_xtrace || return $?
  local q2_json="${1:-}"
  if [[ -z "$q2_json" || ! -r "$q2_json" ]]; then
    echo "VERDICT=HOLD stage=q2_drain reason=missing_file" >&2
    return 1
  fi
  _wqg_run_py q2 "$q2_json"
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
  _wqg_run_py boundary "$bname" "$bjson" "$prior_json"
}

# 4. Q4 off-host quiescence / sync / unmount / cryptclose / mapper-inactive / actual provider status=off
web1_quiesce_verify_q4_offhost() {
  _wqg_no_xtrace || return $?
  local q4_json="${1:-}" b2_json="${2:-}"
  if [[ -z "$q4_json" || ! -r "$q4_json" || -z "$b2_json" || ! -r "$b2_json" ]]; then
    echo "VERDICT=HOLD stage=q4_offhost reason=missing_input" >&2
    return 1
  fi
  _wqg_run_py q4 "$q4_json" "$b2_json" "$WQG_CANONICAL_HOST" "$WQG_MAPPER_PATH"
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
  _wqg_run_py inventory "$base_json" "$post_json" "$delta_json" "$WQG_MAPPER_PATH"
}

# 6. Retained root-disk (keep_disk=true, Art. 5(2)) & DSAR continuity controls
web1_quiesce_verify_retained_root_disk_and_dsar() {
  _wqg_no_xtrace || return $?
  local rd_json="${1:-}" dsar_json="${2:-}"
  if [[ -z "$rd_json" || ! -r "$rd_json" || -z "$dsar_json" || ! -r "$dsar_json" ]]; then
    echo "VERDICT=HOLD stage=root_disk_dsar reason=missing_input" >&2
    return 1
  fi
  _wqg_run_py root_disk_dsar "$rd_json" "$dsar_json"
}

# 7. Phase 2.2 observability 13-signal coverage gate (uncovered=HOLD)
web1_quiesce_verify_observability_coverage() {
  _wqg_no_xtrace || return $?
  local sig_json="${1:-}"
  if [[ -z "$sig_json" || ! -r "$sig_json" ]]; then
    echo "VERDICT=HOLD stage=observability uncovered=HOLD signal=all reason=missing_file" >&2
    return 1
  fi
  _wqg_run_py observability "$sig_json"
}

# 8. Live GitHub API freeze-window release/apply containment
web1_quiesce_verify_live_freeze_containment() {
  _wqg_no_xtrace || return $?
  local runs_json="${1:-}" freeze_start="${2:-}"
  if [[ -z "$runs_json" || ! -r "$runs_json" || -z "$freeze_start" ]]; then
    echo "VERDICT=HOLD stage=live_freeze_containment reason=missing_input" >&2
    return 1
  fi
  _wqg_run_py live_freeze "$runs_json" "$freeze_start"
}

# 9. Full Q4 bundle grader — single-pass in-memory validation (zero scratch files, zero caller traps)
web1_quiesce_grade_q4_bundle() {
  _wqg_no_xtrace || return $?
  local ev_json="${1:-}" b2_json="${2:-}" runs_json="${3:-}"
  if [[ -z "$ev_json" || ! -r "$ev_json" || -z "$b2_json" || ! -r "$b2_json" ]]; then
    echo "VERDICT=HOLD stage=q4_bundle reason=missing_input" >&2
    return 1
  fi
  if [[ -n "$runs_json" && ! -r "$runs_json" ]]; then
    echo "VERDICT=HOLD stage=q4_bundle reason=runs_file_unreadable" >&2
    return 1
  fi
  _wqg_run_py grade_bundle "$ev_json" "$b2_json" "$runs_json" "$WQG_CANONICAL_HOST" "$WQG_MAPPER_PATH"
}
