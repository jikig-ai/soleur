#!/usr/bin/env bash
# Hermetic TDD suite for tests/scripts/lib/web1-quiesce-gate.sh (Ref #14081, Vehicle #2).
# Covers:
#   1. Q1 continuous fail-closed freeze (permits agent_sessions_live >= 0)
#   2. Q2 write-capable drain with weights unchanged
#   3. B1-B5 non-reusable boundaries & exact connection-class zero-count tables
#   4. Q4 off-host quiescence / sync / unmount / cryptclose / actual provider status=off
#   5. Exact pre/post & B5 release-delta inventory + persistent write-sink census
#   6. Retained root-disk (keep_disk=true, Art. 5(2)) & DSAR continuity controls
#   7. Phase 2.2 observability 13-signal coverage (uncovered=HOLD)
#   8. Live GitHub API freeze-window release/apply containment
#   9. Full Q4 bundle grader, ADR-129 caller-trap preservation, xtrace refusal, cmp-verified mutations
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GATE_LIB="$REPO_ROOT/tests/scripts/lib/web1-quiesce-gate.sh"

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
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

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193)
_st_p=$PASS; _st_f=$FAIL
pass "self-test pass" >/dev/null
fail "self-test fail" >/dev/null
if [[ $((PASS - _st_p)) -ne 1 || $((FAIL - _st_f)) -ne 1 ]]; then
  printf 'test-web1-quiesce-gate: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_wqg_floor() {
  local rc="${_wqg_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=85
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-quiesce-gate: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-quiesce-gate: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_wqg_rc=$?; _wqg_floor' EXIT

if [[ ! -r "$GATE_LIB" ]]; then
  printf 'test-web1-quiesce-gate: FAIL (gate library missing at %s)\n' "$GATE_LIB" >&2
  exit 1
fi
# shellcheck disable=SC1090,SC1091
source "$GATE_LIB"

write_fixture() {
  local dest="$1" body="$2"
  assert_fixture_dir "$dest"
  printf '%s\n' "$body" > "$dest"
}

assert_hold() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
  local rc=0 out=""
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$want"* && "$out" != *"Traceback"* ]]; then
    pass "$label"
  else
    fail "$label (want rc!=0 + '$want' + no Traceback, got rc=$rc out='$out')"
  fi
}

assert_pass() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
  local rc=0 out=""
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc=0 + '$want', got rc=$rc out='$out')"
  fi
}

echo "=== 1. Q1 continuous fail-closed freeze ==="

W1_KEY='web-1'
B1_SHA="1111111111111111111111111111111111111111111111111111111111111111"
B2_SHA="2222222222222222222222222222222222222222222222222222222222222222"
B3_SHA="3333333333333333333333333333333333333333333333333333333333333333"
B4_SHA="4444444444444444444444444444444444444444444444444444444444444444"
B5_SHA="5555555555555555555555555555555555555555555555555555555555555555"
Q4_SHA="6666666666666666666666666666666666666666666666666666666666666666"
F1_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
F2_SHA="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
F3_SHA="cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

write_fixture "$TMPD/q1_ok.json" '{
  "flag_status": "authoritative",
  "new_sessions_paused": true,
  "exempt_configured": false,
  "fallback_used": false,
  "stale": false,
  "invalid_count_mapped_zero": false,
  "untracked_starts": 0,
  "entry_routes_registered": true,
  "entry_routes_finally_release": true,
  "reporter_level": 40,
  "agent_sessions_live": 0,
  "verified_at": "2026-12-26T10:00:00Z"
}'
assert_pass "QG-1a: valid Q1 freeze with agent_sessions_live=0 passes" "PASS stage=q1_freeze" \
  web1_quiesce_verify_q1_freeze "$TMPD/q1_ok.json"

jq '.agent_sessions_live = 3' "$TMPD/q1_ok.json" > "$TMPD/q1_live_agents.json"
assert_pass "QG-1b (must-PASS non-canonical): Q1 freeze passes with agent_sessions_live=3" "PASS stage=q1_freeze" \
  web1_quiesce_verify_q1_freeze "$TMPD/q1_live_agents.json"

jq '.exempt_configured = true' "$TMPD/q1_ok.json" > "$TMPD/q1_exempt.json"
assert_hold "QG-1c: Q1 exempt_configured=true rejected" "exempt_configured" web1_quiesce_verify_q1_freeze "$TMPD/q1_exempt.json"

jq '.fallback_used = true' "$TMPD/q1_ok.json" > "$TMPD/q1_fb.json"
assert_hold "QG-1d: Q1 fallback_used=true rejected" "fallback_used" web1_quiesce_verify_q1_freeze "$TMPD/q1_fb.json"

jq '.stale = true' "$TMPD/q1_ok.json" > "$TMPD/q1_stale.json"
assert_hold "QG-1e: Q1 stale=true rejected" "stale" web1_quiesce_verify_q1_freeze "$TMPD/q1_stale.json"

jq '.invalid_count_mapped_zero = true' "$TMPD/q1_ok.json" > "$TMPD/q1_inv0.json"
assert_hold "QG-1f: Q1 invalid_count_mapped_zero=true rejected" "invalid_count_mapped_zero" web1_quiesce_verify_q1_freeze "$TMPD/q1_inv0.json"

jq '.untracked_starts = 1' "$TMPD/q1_ok.json" > "$TMPD/q1_untr.json"
assert_hold "QG-1g: Q1 untracked_starts=1 rejected" "untracked_starts" web1_quiesce_verify_q1_freeze "$TMPD/q1_untr.json"

jq '.reporter_level = 30' "$TMPD/q1_ok.json" > "$TMPD/q1_lvl.json"
assert_hold "QG-1h: Q1 reporter_level=30 (<40 WARN) rejected" "reporter_level_below_warn" web1_quiesce_verify_q1_freeze "$TMPD/q1_lvl.json"

jq '.flag_status = "degraded"' "$TMPD/q1_ok.json" > "$TMPD/q1_deg.json"
assert_hold "QG-1i: Q1 flag_status=degraded rejected" "flag_not_authoritative" web1_quiesce_verify_q1_freeze "$TMPD/q1_deg.json"

write_fixture "$TMPD/q1_dup.json" '{"flag_status":"degraded","flag_status":"authoritative","new_sessions_paused":true,"exempt_configured":false,"fallback_used":false,"stale":false,"invalid_count_mapped_zero":false,"untracked_starts":0,"entry_routes_registered":true,"entry_routes_finally_release":true,"reporter_level":40,"agent_sessions_live":0,"verified_at":"2026-12-26T10:00:00Z"}'
assert_hold "QG-1j: Q1 duplicate JSON keys rejected" "malformed_json" web1_quiesce_verify_q1_freeze "$TMPD/q1_dup.json"

jq '.verified_at = "2026-02-30T10:00:00Z"' "$TMPD/q1_ok.json" > "$TMPD/q1_badcal.json"
assert_hold "QG-1k: Q1 invalid calendar date rejected cleanly" "invalid_timestamp" web1_quiesce_verify_q1_freeze "$TMPD/q1_badcal.json"

jq '.agent_sessions_live = true' "$TMPD/q1_ok.json" > "$TMPD/q1_bool_ag.json"
assert_hold "QG-1l: Q1 boolean agent_sessions_live=true rejected" "invalid_agent_sessions_live" web1_quiesce_verify_q1_freeze "$TMPD/q1_bool_ag.json"

echo "=== 2. Q2 write-capable drain with weights unchanged ==="

write_fixture "$TMPD/q2_ok.json" '{
  "weights_unchanged": true,
  "old_web1_weight": 1,
  "web2_weight": 0,
  "agent_sessions_live": 0,
  "write_leases_live": 0,
  "lease_census_includes_web_host_keys": true,
  "lease_census_includes_fallback_host_ids": true,
  "lease_census_joined_host_identity": true,
  "dirty_worktrees": 0,
  "git_index_locks": 0,
  "tmp_packs": 0,
  "gc_pids": 0,
  "redis_temp_writes": 0,
  "backup_pending": 0,
  "overlay_pending": 0,
  "replication_backlog": 0,
  "verified_at": "2026-12-26T10:05:00Z"
}'
assert_pass "QG-2a: valid Q2 drain with weights unchanged passes" "PASS stage=q2_drain" \
  web1_quiesce_verify_q2_drain "$TMPD/q2_ok.json"

jq '.weights_unchanged = false' "$TMPD/q2_ok.json" > "$TMPD/q2_wchg.json"
assert_hold "QG-2b: Q2 weights_unchanged=false rejected" "weights_changed_before_b1" web1_quiesce_verify_q2_drain "$TMPD/q2_wchg.json"

jq '.old_web1_weight = 0' "$TMPD/q2_ok.json" > "$TMPD/q2_w0.json"
assert_hold "QG-2c: Q2 weight-0-only drain (old_web1_weight=0) rejected" "weights_changed_before_b1" web1_quiesce_verify_q2_drain "$TMPD/q2_w0.json"

jq '.agent_sessions_live = 1' "$TMPD/q2_ok.json" > "$TMPD/q2_ag.json"
assert_hold "QG-2d: Q2 agent_sessions_live=1 rejected" "drain_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_ag.json"

jq '.write_leases_live = 1' "$TMPD/q2_ok.json" > "$TMPD/q2_wl.json"
assert_hold "QG-2e: Q2 write_leases_live=1 rejected" "drain_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_wl.json"

jq '.lease_census_joined_host_identity = false' "$TMPD/q2_ok.json" > "$TMPD/q2_join.json"
assert_hold "QG-2f: Q2 missing host_identity join rejected" "lease_census_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_join.json"

jq '.dirty_worktrees = 1' "$TMPD/q2_ok.json" > "$TMPD/q2_wt.json"
assert_hold "QG-2g: Q2 dirty_worktrees=1 rejected" "drain_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_wt.json"

jq '.git_index_locks = 1' "$TMPD/q2_ok.json" > "$TMPD/q2_lock.json"
assert_hold "QG-2h: Q2 git_index_locks=1 rejected" "drain_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_lock.json"

jq '.redis_temp_writes = 1' "$TMPD/q2_ok.json" > "$TMPD/q2_redis.json"
assert_hold "QG-2i: Q2 redis_temp_writes=1 rejected" "drain_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_redis.json"

jq '.replication_backlog = 1' "$TMPD/q2_ok.json" > "$TMPD/q2_rep.json"
assert_hold "QG-2j: Q2 replication_backlog=1 rejected" "drain_incomplete" web1_quiesce_verify_q2_drain "$TMPD/q2_rep.json"

echo "=== 3. B1-B5 non-reusable boundaries & connection-class zero counts ==="

write_fixture "$TMPD/b1_ok.json" "{
  \"boundary\": \"B1\",
  \"sole_authorized_mutation\": \"Q3\",
  \"bundle_id\": \"b1-20261226-01\",
  \"bundle_sha256\": \"$B1_SHA\",
  \"collected_at\": \"2026-12-26T10:06:00Z\",
  \"verified_at\": \"2026-12-26T10:07:00Z\",
  \"valid_until\": \"2026-12-26T14:06:00Z\",
  \"unclassified_or_unreadable\": 0,
  \"agent_sessions\": 0,
  \"write_leases\": 0,
  \"active_writers\": 0,
  \"unflushed_work\": 0,
  \"raw_relay_exec_deploy_peer_post\": 0,
  \"old_web1_all_connections\": 0,
  \"web2_write_capable\": 0,
  \"web2_readonly_connections\": 5,
  \"web2_eligibility_proven\": true
}"
assert_pass "QG-3a (must-PASS non-canonical): B1 passes with web2_readonly_connections=5" "PASS stage=boundary boundary=B1 sole_target=Q3" \
  web1_quiesce_verify_boundary B1 "$TMPD/b1_ok.json"

jq '.unclassified_or_unreadable = 1' "$TMPD/b1_ok.json" > "$TMPD/b1_uncl.json"
assert_hold "QG-3b: B1 unclassified_or_unreadable=1 rejected" "nonzero_connection_class" web1_quiesce_verify_boundary B1 "$TMPD/b1_uncl.json"

jq '.old_web1_all_connections = 1' "$TMPD/b1_ok.json" > "$TMPD/b1_oldconn.json"
assert_hold "QG-3c: B1 old_web1_all_connections=1 rejected" "nonzero_connection_class" web1_quiesce_verify_boundary B1 "$TMPD/b1_oldconn.json"

jq '.web2_write_capable = 1' "$TMPD/b1_ok.json" > "$TMPD/b1_w2wc.json"
assert_hold "QG-3d: B1 web2_write_capable=1 rejected" "nonzero_connection_class" web1_quiesce_verify_boundary B1 "$TMPD/b1_w2wc.json"

write_fixture "$TMPD/b2_ok.json" "{
  \"boundary\": \"B2\",
  \"sole_authorized_mutation\": \"Q4\",
  \"bundle_id\": \"b2-20261226-01\",
  \"bundle_sha256\": \"$B2_SHA\",
  \"collected_at\": \"2026-12-26T10:11:00Z\",
  \"verified_at\": \"2026-12-26T10:12:00Z\",
  \"valid_until\": \"2026-12-26T14:11:00Z\",
  \"q3_weight_readback_ok\": true,
  \"old_web1_weight\": 0,
  \"web2_weight\": 1,
  \"holder_census_authoritative\": true,
  \"live_pq_connectors\": 2
}"
assert_pass "QG-3e: valid B2 boundary passes" "PASS stage=boundary boundary=B2 sole_target=Q4" \
  web1_quiesce_verify_boundary B2 "$TMPD/b2_ok.json"

jq '.sole_authorized_mutation = "F"' "$TMPD/b2_ok.json" > "$TMPD/b2_for_f.json"
assert_hold "QG-3f: B2 presented for F rejected" "unauthorized_mutation_for_boundary" web1_quiesce_verify_boundary B2 "$TMPD/b2_for_f.json"

jq '.live_pq_connectors = 1' "$TMPD/b2_ok.json" > "$TMPD/b2_pq1.json"
assert_hold "QG-3g: B2 live_pq_connectors=1 rejected" "insufficient_pq_connectors" web1_quiesce_verify_boundary B2 "$TMPD/b2_pq1.json"

write_fixture "$TMPD/b3_ok.json" "{
  \"boundary\": \"B3\",
  \"sole_authorized_mutation\": \"LB_REPOINT\",
  \"bundle_id\": \"b3-20261226-01\",
  \"bundle_sha256\": \"$B3_SHA\",
  \"collected_at\": \"2026-12-26T10:30:00Z\",
  \"verified_at\": \"2026-12-26T10:31:00Z\",
  \"valid_until\": \"2026-12-26T14:30:00Z\",
  \"stale_old_owned_rows\": 0,
  \"post_r_roster_boot_join_verified\": true,
  \"host_identity_verified\": true
}"
assert_pass "QG-3h: valid B3 boundary passes" "PASS stage=boundary boundary=B3 sole_target=LB_REPOINT" \
  web1_quiesce_verify_boundary B3 "$TMPD/b3_ok.json"

jq '.sole_authorized_mutation = "APEX_UPDATE"' "$TMPD/b3_ok.json" > "$TMPD/b3_apex.json"
assert_hold "QG-3i: B3 presented for APEX_UPDATE rejected" "unauthorized_mutation_for_boundary" web1_quiesce_verify_boundary B3 "$TMPD/b3_apex.json"

jq '.stale_old_owned_rows = 1' "$TMPD/b3_ok.json" > "$TMPD/b3_stale.json"
assert_hold "QG-3j: B3 stale_old_owned_rows=1 rejected" "stale_old_owned_rows" web1_quiesce_verify_boundary B3 "$TMPD/b3_stale.json"

write_fixture "$TMPD/b4_ok.json" "{
  \"boundary\": \"B4\",
  \"sole_authorized_mutation\": \"RESTORE\",
  \"bundle_id\": \"b4-20261226-01\",
  \"bundle_sha256\": \"$B4_SHA\",
  \"collected_at\": \"2026-12-26T10:40:00Z\",
  \"verified_at\": \"2026-12-26T10:41:00Z\",
  \"valid_until\": \"2026-12-26T14:40:00Z\",
  \"unclassified_or_unreadable\": 0,
  \"agent_sessions\": 0,
  \"write_leases\": 0,
  \"active_writers\": 0,
  \"unflushed_work\": 0,
  \"raw_relay_exec_deploy_peer_post\": 0,
  \"stale_old_owned_rows\": 0,
  \"post_r_roster_boot_join_verified\": true,
  \"new_web1_write_capable\": 0,
  \"new_web1_readonly_eligible\": true
}"
assert_pass "QG-3k: valid B4 boundary passes" "PASS stage=boundary boundary=B4 sole_target=RESTORE" \
  web1_quiesce_verify_boundary B4 "$TMPD/b4_ok.json"

jq '.post_r_roster_boot_join_verified = false' "$TMPD/b4_ok.json" > "$TMPD/b4_nojoin.json"
assert_hold "QG-3l: B4 missing post-R roster/boot join rejected" "roster_boot_join_unverified" web1_quiesce_verify_boundary B4 "$TMPD/b4_nojoin.json"

write_fixture "$TMPD/b5_ok.json" "{
  \"boundary\": \"B5\",
  \"sole_authorized_mutation\": \"UNPAUSE\",
  \"bundle_id\": \"b5-20261226-01\",
  \"bundle_sha256\": \"$B5_SHA\",
  \"collected_at\": \"2026-12-26T10:50:00Z\",
  \"verified_at\": \"2026-12-26T10:51:00Z\",
  \"valid_until\": \"2026-12-26T14:50:00Z\",
  \"unclassified_or_unreadable\": 0,
  \"agent_sessions\": 0,
  \"write_leases\": 0,
  \"active_writers\": 0,
  \"unflushed_work\": 0,
  \"raw_relay_exec_deploy_peer_post\": 0,
  \"web2_open_customer_http_ws\": 0,
  \"new_web1_write_capable\": 0,
  \"release_created_unflushed\": 0,
  \"post_release_readbacks_ok\": true
}"
assert_pass "QG-3m: valid B5 boundary passes" "PASS stage=boundary boundary=B5 sole_target=UNPAUSE" \
  web1_quiesce_verify_boundary B5 "$TMPD/b5_ok.json"

jq '.web2_open_customer_http_ws = 1' "$TMPD/b5_ok.json" > "$TMPD/b5_w2ws.json"
assert_hold "QG-3n: B5 open web-2 customer WS rejected (post-restoration drain)" "nonzero_connection_class" web1_quiesce_verify_boundary B5 "$TMPD/b5_w2ws.json"

jq '.release_created_unflushed = 1' "$TMPD/b5_ok.json" > "$TMPD/b5_unfl.json"
assert_hold "QG-3o: B5 release_created_unflushed=1 rejected" "nonzero_connection_class" web1_quiesce_verify_boundary B5 "$TMPD/b5_unfl.json"

write_fixture "$TMPD/prior_ids.json" '{"bundle_ids":["b2-20261226-01"],"bundle_sha256s":[]}'
assert_hold "QG-3p: reused bundle_id rejected across boundaries" "bundle_reused" \
  web1_quiesce_verify_boundary B2 "$TMPD/b2_ok.json" "$TMPD/prior_ids.json"

write_fixture "$TMPD/prior_shas.json" "{\"bundle_ids\":[],\"bundle_sha256s\":[\"$B2_SHA\"]}"
assert_hold "QG-3q: reused bundle_sha256 rejected across boundaries" "bundle_reused" \
  web1_quiesce_verify_boundary B2 "$TMPD/b2_ok.json" "$TMPD/prior_shas.json"

jq '.valid_until = "2026-12-27T14:11:01Z"' "$TMPD/b2_ok.json" > "$TMPD/b2_ttl.json"
assert_hold "QG-3r: boundary TTL > 24h rejected" "invalid_validity_bound" web1_quiesce_verify_boundary B2 "$TMPD/b2_ttl.json"

echo "=== 4. Q4 off-host controls & actual provider status=off ==="

jq -n --arg w1 "$W1_KEY" --arg b2 "$B2_SHA" --arg q4s "$Q4_SHA" '{
  expected_host: $w1,
  bundle_id: "q4-exit-20261226-01",
  bundle_sha256: $q4s,
  b2_bundle_sha256: $b2,
  started_at: "2026-12-26T10:15:00Z",
  actual_off_at: "2026-12-26T10:17:00Z",
  offhost_positive_controls_passed: true,
  active_writers: 0,
  containers_stopped: true,
  sync_completed: true,
  unmount_completed: true,
  cryptclose_completed: true,
  mapper_path: "/dev/mapper/workspaces",
  mountpoint_active: false,
  mapper_active: false,
  provider_status: "off",
  acpi_only: false,
  bounded_poll_only: false,
  volume_delete_protection: true,
  direct_argv_used: false
}' > "$TMPD/q4_ok.json"
assert_pass "QG-4a: valid Q4 off-host quiescence + actual status=off passes" "PASS stage=q4_offhost" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_ok.json" "$TMPD/b2_ok.json"

jq '.bundle_id = "b2-20261226-01"' "$TMPD/q4_ok.json" > "$TMPD/q4_reuse_id.json"
assert_hold "QG-4b: Q4 reusing B2 bundle_id rejected" "b2_bundle_reused" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_reuse_id.json" "$TMPD/b2_ok.json"

jq --arg b2 "$B2_SHA" '.bundle_sha256 = $b2' "$TMPD/q4_ok.json" > "$TMPD/q4_reuse_sha.json"
assert_hold "QG-4c: Q4 reusing B2 bundle_sha256 rejected" "b2_bundle_reused" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_reuse_sha.json" "$TMPD/b2_ok.json"

jq '.started_at = "2026-12-26T10:11:30Z"' "$TMPD/q4_ok.json" > "$TMPD/q4_early.json"
assert_hold "QG-4d: Q4 started_at < B2 verified_at rejected" "chronology_order_violation" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_early.json" "$TMPD/b2_ok.json"

jq '.acpi_only = true' "$TMPD/q4_ok.json" > "$TMPD/q4_acpi.json"
assert_hold "QG-4e: Q4 acpi_only=true rejected" "acpi_only_forbidden" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_acpi.json" "$TMPD/b2_ok.json"

jq '.provider_status = "stopping"' "$TMPD/q4_ok.json" > "$TMPD/q4_stopping.json"
assert_hold "QG-4f: Q4 provider_status=stopping rejected" "provider_not_actual_off" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_stopping.json" "$TMPD/b2_ok.json"

jq '.mapper_active = true' "$TMPD/q4_ok.json" > "$TMPD/q4_mapact.json"
assert_hold "QG-4g: Q4 mapper_active=true rejected" "mapper_or_mount_active" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_mapact.json" "$TMPD/b2_ok.json"

jq '.mountpoint_active = true' "$TMPD/q4_ok.json" > "$TMPD/q4_mntact.json"
assert_hold "QG-4h: Q4 mountpoint_active=true rejected" "mapper_or_mount_active" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_mntact.json" "$TMPD/b2_ok.json"

jq '.volume_delete_protection = false' "$TMPD/q4_ok.json" > "$TMPD/q4_unprot.json"
assert_hold "QG-4i: Q4 volume_delete_protection=false rejected" "volume_unprotected" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_unprot.json" "$TMPD/b2_ok.json"

jq '.direct_argv_used = true' "$TMPD/q4_ok.json" > "$TMPD/q4_argv.json"
assert_hold "QG-4j: Q4 direct_argv_used=true rejected" "direct_argv_forbidden" \
  web1_quiesce_verify_q4_offhost "$TMPD/q4_argv.json" "$TMPD/b2_ok.json"

echo "=== 5. Exact pre/post & B5 release-delta inventory + persistent write-sink census ==="

write_fixture "$TMPD/inv_base.json" "{
  \"collected_at\": \"2026-12-26T10:15:00Z\",
  \"entries\": [
    {\"rel_path\": \"sentinel.marker\", \"type\": \"file\", \"size\": 64, \"sha256\": \"$F1_SHA\", \"link_target\": null},
    {\"rel_path\": \"worktrees\", \"type\": \"dir\", \"size\": 4096, \"sha256\": null, \"link_target\": null},
    {\"rel_path\": \"current\", \"type\": \"symlink\", \"size\": 12, \"sha256\": null, \"link_target\": \"releases/v1\"}
  ]
}"

write_fixture "$TMPD/inv_post_ok.json" "{
  \"collected_at\": \"2026-12-26T10:25:00Z\",
  \"sentinel_verified_before_writers\": true,
  \"writers_started\": false,
  \"containers_started\": false,
  \"fallback_refusal_control_passed\": true,
  \"entries\": [
    {\"rel_path\": \"sentinel.marker\", \"type\": \"file\", \"size\": 64, \"sha256\": \"$F1_SHA\", \"link_target\": null},
    {\"rel_path\": \"worktrees\", \"type\": \"dir\", \"size\": 4096, \"sha256\": null, \"link_target\": null},
    {\"rel_path\": \"current\", \"type\": \"symlink\", \"size\": 12, \"sha256\": null, \"link_target\": \"releases/v1\"}
  ],
  \"write_sinks\": {
    \"worktrees\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"git_index\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"conversation_transcripts\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"dsar_staging_temp\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"semantic_indexes\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"container_writable_layers\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"checkpoints_logs\": {\"backing\": \"mapper\", \"mapper_path\": \"/dev/mapper/workspaces\", \"explicit_approved_posture\": false, \"root_disk_fallback_detected\": false},
    \"tmp\": {\"backing\": \"ephemeral_tmpfs\", \"mapper_path\": null, \"explicit_approved_posture\": true, \"root_disk_fallback_detected\": false},
    \"host_swap\": {\"backing\": \"disabled\", \"mapper_path\": null, \"explicit_approved_posture\": true, \"root_disk_fallback_detected\": false}
  }
}"
assert_pass "QG-5a: exact pre/post inventory + 9 write-sink census passes" "PASS stage=inventory_sinks" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_ok.json"

jq --arg f2 "$F2_SHA" '.entries[0].sha256 = $f2' "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_sha.json"
assert_hold "QG-5b: altered file SHA-256 rejected (exact match required)" "inventory_exact_mismatch" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_sha.json"

jq --arg f2 "$F2_SHA" '.entries += [{rel_path: "unexpected.txt", type: "file", size: 8, sha256: $f2, link_target: null}]' "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_extra.json"
assert_hold "QG-5c: extra file rejected (refuses not-below-baseline weakening)" "inventory_exact_mismatch" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_extra.json"

jq '.entries[2].link_target = "releases/v2"' "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_sym.json"
assert_hold "QG-5d: altered symlink target rejected" "inventory_exact_mismatch" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_sym.json"

jq '.writers_started = true' "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_wr.json"
assert_hold "QG-5e: writers_started=true before pre-writer verification rejected" "writers_started_prematurely" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_wr.json"

jq '.write_sinks.dsar_staging_temp.root_disk_fallback_detected = true' "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_fb.json"
assert_hold "QG-5f: root_disk_fallback_detected=true rejected" "root_disk_fallback_detected" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_fb.json"

jq '.write_sinks.worktrees = {backing: "root_disk", mapper_path: null, explicit_approved_posture: false, root_disk_fallback_detected: false}' "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_unb.json"
assert_hold "QG-5g: unbacked persistent write sink rejected" "unbacked_write_sink" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_unb.json"

write_fixture "$TMPD/rel_delta_ok.json" "{
  \"pre_approved\": true,
  \"permitted_writers\": [\"release-deployer\"],
  \"add\": [{\"rel_path\": \"releases/v2.manifest\", \"type\": \"file\", \"size\": 128, \"sha256\": \"$F2_SHA\", \"link_target\": null}],
  \"update\": [],
  \"remove\": []
}"
jq --arg f2 "$F2_SHA" '.sentinel_reverified_at_b5 = true | .permitted_writers = ["release-deployer"] | .writers_started = true | .entries += [{rel_path: "releases/v2.manifest", type: "file", size: 128, sha256: $f2, link_target: null}]' \
  "$TMPD/inv_post_ok.json" > "$TMPD/inv_post_b5_ok.json"
assert_pass "QG-5h (must-PASS non-canonical): B5 pre-approved release delta adding 1 expected file passes" "PASS stage=inventory_sinks" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_b5_ok.json" "$TMPD/rel_delta_ok.json"

jq '.pre_approved = false' "$TMPD/rel_delta_ok.json" > "$TMPD/rel_delta_unapp.json"
assert_hold "QG-5i: unapproved B5 release delta rejected" "release_delta_not_approved" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_b5_ok.json" "$TMPD/rel_delta_unapp.json"

jq --arg f3 "$F3_SHA" '.entries += [{rel_path: "rogue.tmp", type: "file", size: 4, sha256: $f3, link_target: null}]' \
  "$TMPD/inv_post_b5_ok.json" > "$TMPD/inv_post_b5_drift.json"
assert_hold "QG-5j: unexpected file beyond B5 release delta rejected" "release_delta_mismatch" \
  web1_quiesce_verify_inventory_and_sinks "$TMPD/inv_base.json" "$TMPD/inv_post_b5_drift.json" "$TMPD/rel_delta_ok.json"

echo "=== 6. Retained root-disk & DSAR continuity ==="

write_fixture "$TMPD/root_disk_ok.json" '{
  "keep_disk": true,
  "id": "500000001",
  "state": "retained",
  "size_gb": 80,
  "image": "ubuntu-24.04",
  "attachment": "detached",
  "purpose": "art5-2-residue-audit",
  "disposition": "pending-separate-vehicle",
  "residue_assessed": true,
  "art5_2_decommission_recorded": true,
  "d38_clears_residue_claimed": false,
  "secure_erasure_claimed": false
}'
write_fixture "$TMPD/dsar_ok.json" '{
  "export_staging_mapper_backed": true,
  "root_disk_export_residue": 0,
  "duplicate_exports_on_interrupt": 0,
  "erasure_reconciler_handoff_ok": true,
  "pending_retry_idempotent": true,
  "stale_confirmation_refused": true,
  "fallback_deadline_tracker_active": true
}'
assert_pass "QG-6a: valid retained root-disk + DSAR continuity passes" "PASS stage=root_disk_dsar" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/root_disk_ok.json" "$TMPD/dsar_ok.json"

jq '.keep_disk = false' "$TMPD/root_disk_ok.json" > "$TMPD/rd_nokeep.json"
assert_hold "QG-6b: keep_disk=false rejected" "keep_disk_required" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/rd_nokeep.json" "$TMPD/dsar_ok.json"

jq '.d38_clears_residue_claimed = true' "$TMPD/root_disk_ok.json" > "$TMPD/rd_d38.json"
assert_hold "QG-6c: D38 clears residue claim rejected" "d38_claim_forbidden" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/rd_d38.json" "$TMPD/dsar_ok.json"

jq '.secure_erasure_claimed = true' "$TMPD/root_disk_ok.json" > "$TMPD/rd_sec.json"
assert_hold "QG-6d: secure_erasure_claimed=true rejected" "secure_erasure_claim_forbidden" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/rd_sec.json" "$TMPD/dsar_ok.json"

jq '.art5_2_decommission_recorded = false' "$TMPD/root_disk_ok.json" > "$TMPD/rd_art5.json"
assert_hold "QG-6e: missing Art. 5(2) decommission record rejected" "art5_2_record_missing" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/rd_art5.json" "$TMPD/dsar_ok.json"

jq '.root_disk_export_residue = 1' "$TMPD/dsar_ok.json" > "$TMPD/dsar_res.json"
assert_hold "QG-6f: DSAR root_disk_export_residue=1 rejected" "dsar_residue_or_duplicate" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/root_disk_ok.json" "$TMPD/dsar_res.json"

jq '.duplicate_exports_on_interrupt = 1' "$TMPD/dsar_ok.json" > "$TMPD/dsar_dup.json"
assert_hold "QG-6g: DSAR duplicate_exports_on_interrupt=1 rejected" "dsar_residue_or_duplicate" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/root_disk_ok.json" "$TMPD/dsar_dup.json"

jq '.erasure_reconciler_handoff_ok = false' "$TMPD/dsar_ok.json" > "$TMPD/dsar_ho.json"
assert_hold "QG-6h: DSAR erasure reconciler handoff failure rejected" "dsar_continuity_failed" \
  web1_quiesce_verify_retained_root_disk_and_dsar "$TMPD/root_disk_ok.json" "$TMPD/dsar_ho.json"

echo "=== 7. Phase 2.2 observability 13-signal coverage (uncovered=HOLD) ==="

python3 -I - "$TMPD/obs_ok.json" <<'PY'
import json, sys
ids = [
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
]
doc = {
    "signals": [
        {
            "id": sid,
            "existing_reader": "scripts/betterstack-query.sh",
            "uses_ssh": False,
            "generic_collector": False,
            "new_persistent_store": False,
            "alert_sql_changed": False,
            "synthetic_control_detection_fired": True,
            "synthetic_control_readback_verified": True,
        }
        for sid in ids
    ]
}
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    json.dump(doc, fh, indent=2)
PY
assert_pass "QG-7a: all 13 Phase 2.2 observability signals covered passes" "PASS stage=observability covered=13/13" \
  web1_quiesce_verify_observability_coverage "$TMPD/obs_ok.json"

jq '.signals |= map(select(.id != "q4_quiescence_actual_off"))' "$TMPD/obs_ok.json" > "$TMPD/obs_miss.json"
assert_hold "QG-7b: missing 1 of 13 observability signals emits uncovered=HOLD" "uncovered=HOLD" \
  web1_quiesce_verify_observability_coverage "$TMPD/obs_miss.json"

jq '.signals[2].synthetic_control_readback_verified = false' "$TMPD/obs_ok.json" > "$TMPD/obs_noread.json"
assert_hold "QG-7c: missing synthetic positive-control readback emits uncovered=HOLD" "uncovered=HOLD" \
  web1_quiesce_verify_observability_coverage "$TMPD/obs_noread.json"

jq '.signals[0].uses_ssh = true' "$TMPD/obs_ok.json" > "$TMPD/obs_ssh.json"
assert_hold "QG-7d: signal with uses_ssh=true emits uncovered=HOLD" "uncovered=HOLD" \
  web1_quiesce_verify_observability_coverage "$TMPD/obs_ssh.json"

jq '.signals[1].generic_collector = true' "$TMPD/obs_ok.json" > "$TMPD/obs_gc.json"
assert_hold "QG-7e: signal with generic_collector=true emits uncovered=HOLD" "uncovered=HOLD" \
  web1_quiesce_verify_observability_coverage "$TMPD/obs_gc.json"

jq '.signals[3].alert_sql_changed = true' "$TMPD/obs_ok.json" > "$TMPD/obs_sql.json"
assert_hold "QG-7f: signal with alert_sql_changed=true emits uncovered=HOLD" "uncovered=HOLD" \
  web1_quiesce_verify_observability_coverage "$TMPD/obs_sql.json"

echo "=== 8. Live GitHub API freeze-window containment ==="

write_fixture "$TMPD/runs_ok.json" '[
  {"id": 1001, "status": "completed", "conclusion": "success", "created_at": "2026-12-26T09:00:00Z", "updated_at": "2026-12-26T09:10:00Z"},
  {"id": 1002, "status": "completed", "conclusion": "skipped", "created_at": "2026-12-26T10:05:00Z", "updated_at": "2026-12-26T10:05:05Z"}
]'
assert_pass "QG-8a: pre-freeze completed + in-freeze skipped runs pass" "PASS stage=live_freeze_containment" \
  web1_quiesce_verify_live_freeze_containment "$TMPD/runs_ok.json" "2026-12-26T10:00:00Z"

write_fixture "$TMPD/runs_wait.json" '[{"id": 1003, "status": "waiting", "conclusion": null, "created_at": "2026-12-26T10:05:00Z"}]'
assert_hold "QG-8b: waiting run during freeze rejected" "live_uncontained_active_run" \
  web1_quiesce_verify_live_freeze_containment "$TMPD/runs_wait.json" "2026-12-26T10:00:00Z"

write_fixture "$TMPD/runs_leak.json" '[{"id": 1004, "status": "completed", "conclusion": "success", "created_at": "2026-12-26T10:02:00Z", "updated_at": "2026-12-26T10:03:00Z"}]'
assert_hold "QG-8c: completed non-skipped run created in freeze window rejected" "live_uncontained_freeze_window_run" \
  web1_quiesce_verify_live_freeze_containment "$TMPD/runs_leak.json" "2026-12-26T10:00:00Z"

write_fixture "$TMPD/runs_span.json" '[{"id": 1005, "status": "completed", "conclusion": "success", "created_at": "2026-12-26T09:58:00Z", "updated_at": "2026-12-26T10:01:00Z"}]'
assert_hold "QG-8d: completed run spanning freeze_start_utc rejected" "live_uncontained_freeze_window_run" \
  web1_quiesce_verify_live_freeze_containment "$TMPD/runs_span.json" "2026-12-26T10:00:00Z"

echo "=== 9. Full Q4 bundle grader, ADR-129 caller-trap preservation, xtrace & mutations ==="

jq -n \
  --slurpfile q1 "$TMPD/q1_live_agents.json" \
  --slurpfile q2 "$TMPD/q2_ok.json" \
  --slurpfile b1 "$TMPD/b1_ok.json" \
  --arg b1sha "$B1_SHA" \
  --slurpfile b2 "$TMPD/b2_ok.json" \
  --slurpfile q4 "$TMPD/q4_ok.json" \
  --slurpfile invb "$TMPD/inv_base.json" \
  --slurpfile invp "$TMPD/inv_post_ok.json" \
  --slurpfile rd "$TMPD/root_disk_ok.json" \
  --slurpfile dsar "$TMPD/dsar_ok.json" \
  --slurpfile obs "$TMPD/obs_ok.json" \
  '{
    q1: $q1[0],
    q2: $q2[0],
    b1: $b1[0],
    q3: {transition: "Q3", b1_bundle_sha256: $b1sha, old_web1_weight: 0, web2_weight: 1, verified_at: "2026-12-26T10:09:00Z"},
    b2: $b2[0],
    q4: $q4[0],
    inventory_baseline: $invb[0],
    inventory_post: $invp[0],
    retained_root_disk: $rd[0],
    dsar: $dsar[0],
    observability: $obs[0]
  }' > "$TMPD/q4_bundle_ok.json"

assert_pass "QG-9a: full Q4 bundle + live freeze runs emits ELIGIBLE_FOR_F_GATE" "VERDICT=ELIGIBLE_FOR_F_GATE" \
  web1_quiesce_grade_q4_bundle "$TMPD/q4_bundle_ok.json" "$TMPD/b2_ok.json" "$TMPD/runs_ok.json"

jq '.q4.started_at = "2026-12-26T10:11:30Z"' "$TMPD/q4_bundle_ok.json" > "$TMPD/q4_bundle_inv.json"
assert_hold "QG-9b: full Q4 bundle rejects inverted chronology (q4.started_at < b2.verified_at)" "chronology_order_violation" \
  web1_quiesce_grade_q4_bundle "$TMPD/q4_bundle_inv.json" "$TMPD/b2_ok.json" "$TMPD/runs_ok.json"

jq '.b1.bundle_id = "b2-20261226-01"' "$TMPD/q4_bundle_ok.json" > "$TMPD/q4_bundle_reuse.json"
assert_hold "QG-9c: full Q4 bundle rejects B1/B2 bundle_id reuse" "bundle_reused" \
  web1_quiesce_grade_q4_bundle "$TMPD/q4_bundle_reuse.json" "$TMPD/b2_ok.json" "$TMPD/runs_ok.json"

# Direct non-subshell invocation under set -euo pipefail + set -T (ADR-129 caller-trap preservation)
CASES=$((CASES + 1))
trap_rc=0
trap_out=$(bash -c '
  case "$-" in *x*) exit 78 ;; esac
  set -euo pipefail
  set -T
  trap '\''echo CALLER_EXIT_OK'\'' EXIT
  source "$1"
  wrapper() {
    web1_quiesce_verify_q1_freeze "$2" >/dev/null
    web1_quiesce_grade_q4_bundle "$3" "$4" "$5" >/dev/null
  }
  wrapper "$@"
  source /dev/null
  echo "DIRECT_CALL_OK"
' _ "$GATE_LIB" "$TMPD/q1_ok.json" "$TMPD/q4_bundle_ok.json" "$TMPD/b2_ok.json" "$TMPD/runs_ok.json" 2>&1) || trap_rc=$?
if [[ "$trap_rc" -eq 0 && "$trap_out" == *"DIRECT_CALL_OK"* && "$trap_out" == *"CALLER_EXIT_OK"* ]]; then
  pass "QG-9d: direct non-subshell calls under set -euo pipefail + set -T leak zero traps and preserve caller EXIT trap"
else
  fail "QG-9d: direct non-subshell trap isolation failed (rc=$trap_rc out='$trap_out')"
fi

# Verify xtrace refusal (rc 78)
CASES=$((CASES + 1))
xt_rc=0
bash -c 'set -x; source "$1"; web1_quiesce_verify_q1_freeze "$2"' _ "$GATE_LIB" "$TMPD/q1_ok.json" >/dev/null 2>&1 || xt_rc=$?
if [[ "$xt_rc" -eq 78 ]]; then
  pass "QG-9e: xtrace refusal exits 78 inside web1-quiesce-gate.sh"
else
  fail "QG-9e: expected xtrace exit 78, got rc=$xt_rc"
fi

# Library-copy mutation controls (cmp -s verified)
sed 's/if q4\["provider_status"\] != "off":/if False:/' "$GATE_LIB" > "$TMPD/mut_off.sh"
CASES=$((CASES + 1))
if cmp -s "$GATE_LIB" "$TMPD/mut_off.sh"; then
  fail "QG-MUT1: provider_status mutant did not alter gate library"
else
  mut_rc=0
  mut_out=$(bash -c 'case "$-" in *x*) exit 78 ;; esac; set -euo pipefail; source "$1"; web1_quiesce_verify_q4_offhost "$2" "$3"' _ \
    "$TMPD/mut_off.sh" "$TMPD/q4_stopping.json" "$TMPD/b2_ok.json" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 0 && "$mut_out" == *"PASS stage=q4_offhost"* ]]; then
    pass "QG-MUT1: cmp-verified mutant neutering provider_status=off check flips stopping fixture to PASS"
  else
    fail "QG-MUT1: provider_status mutant did not flip verdict to PASS (rc=$mut_rc out='$mut_out')"
  fi
fi

sed 's/if sig\["synthetic_control_readback_verified"\] is not True:/if False:/' "$GATE_LIB" > "$TMPD/mut_obs.sh"
CASES=$((CASES + 1))
if cmp -s "$GATE_LIB" "$TMPD/mut_obs.sh"; then
  fail "QG-MUT2: observability readback mutant did not alter gate library"
else
  mut_rc=0
  mut_out=$(bash -c 'case "$-" in *x*) exit 78 ;; esac; set -euo pipefail; source "$1"; web1_quiesce_verify_observability_coverage "$2"' _ \
    "$TMPD/mut_obs.sh" "$TMPD/obs_noread.json" 2>&1) || mut_rc=$?
  if [[ "$mut_rc" -eq 0 && "$mut_out" == *"PASS stage=observability"* ]]; then
    pass "QG-MUT2: cmp-verified mutant neutering observability readback check flips uncovered fixture to PASS"
  else
    fail "QG-MUT2: observability readback mutant did not flip verdict to PASS (rc=$mut_rc out='$mut_out')"
  fi
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
