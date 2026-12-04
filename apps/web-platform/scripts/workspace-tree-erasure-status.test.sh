#!/usr/bin/env bash
# AC-21 (#13364) + E9 (PR #13387 review): workspace-tree-erasure-status.sh against a STUBBED
# betterstack-query.sh. Fresh healthy tick lines for every host -> RECONCILER_OK with open/failed/oldest
# age; a host missing -> RECONCILER_STALE (1); a failed query -> 6 and no verdict; a --build mismatch ->
# STALE. The LATEST line per host decides: paused=1 -> RECONCILER_PAUSED (3); root!=ok ->
# RECONCILER_ROOT_UNVERIFIED (4); any reasons= -> RECONCILER_DEGRADED (5). Precedence STALE > ROOT_UNVERIFIED
# > PAUSED > DEGRADED. Each row also runs a mutation sanity check so a stub that prints nothing cannot make
# the OK row pass. Fix round 2: a paused tick prints root=skipped and still reads PAUSED (with its reasons);
# an identity_unverified tick (root=skipped paused=0) reads DEGRADED; every other non-OK class prints one
# `also: <VERDICT> hosts=... reasons=...` line under the first (the exit code is the first verdict's). Fix round 3:
# escalation_20d/28d, stale_owner and heartbeat_failed read DEGRADED (PAUSED on a paused tick); a tick with no
# service client prints root=skipped paused=0 reasons=service_unavailable and reads DEGRADED. Fix round 4:
# heartbeat_absent, retained_late_member and a paused tick's roster_invalid follow the same generic rule.
# shellcheck disable=SC2015  # ok() and ko() always return 0, so `A && ok || ko` is an if-then-else here
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/workspace-tree-erasure-status.sh"
TMP="$(mktemp -d)"
[ -n "$TMP" ] && [ -d "$TMP" ] || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf -- "$TMP"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
ko() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }

# row <host> <build> [dt] [tail] -> one betterstack JSONEachRow line whose raw is double-encoded JSON.
# tail replaces "open=0 ... oldest_open_age_s=0" (the healthy default).
HEALTHY="open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=0"
row() {
  jq -cn --arg m "workspace_tree_erasure_reconciler host=$1 build=$2 ${4:-$HEALTHY}" \
    --arg h "soleur-$1" --arg dt "${3:-2026-12-02 10:00:00}" '{dt: $dt, raw: ({host_name: $h, SYSLOG_IDENTIFIER: "9a69b3f32229", CONTAINER_NAME: "soleur-web-platform", _SYSTEMD_UNIT: "docker.service", PRIORITY: "6", message: $m} | tojson)}'
}
fixture() { # fixture <name> <rows...>: write the rows (one per arg, each already a JSON line) and a stub
  printf '%s\n' "${@:2}" >"$TMP/$1.jsonl"
  stub "q-$1" "cat \"$TMP/$1.jsonl\""
}

stub() { # stub <name> <body>
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$TMP/$1"
  chmod +x "$TMP/$1"
}

{ row web-1 abc1234; row web-2 abc1234; } >"$TMP/both.jsonl"
row web-1 abc1234 >"$TMP/one.jsonl"
stub q-both "cat \"$TMP/both.jsonl\""
stub q-one "cat \"$TMP/one.jsonl\""
row web-3 abc1234 >"$TMP/three.jsonl"
stub q-three "cat \"$TMP/three.jsonl\""
stub q-empty "exit 0"
stub q-fail "echo boom >&2; exit 4"
stub q-args "printf '%s\n' \"\$@\" >\"$TMP/args.txt\"; cat \"$TMP/both.jsonl\""

run() { # run <stub> [args...] -> sets OUT RC
  local s="$1"; shift
  OUT="$(BETTERSTACK_QUERY_SH="$TMP/$s" bash "$SUT" "$@" 2>/dev/null)"
  RC=$?
}

run q-both
[ "$OUT" = "RECONCILER_OK open=0 failed=0 oldest_open_age_s=0" ] && [ "$RC" -eq 0 ] && ok "fresh lines for web-1 and web-2 -> RECONCILER_OK" || ko "both hosts OK (got rc=$RC '$OUT')"

run q-one
[ "$OUT" = "RECONCILER_STALE missing=web-2" ] && [ "$RC" -eq 1 ] && ok "web-2 missing -> RECONCILER_STALE missing=web-2" || ko "one host stale (got rc=$RC '$OUT')"

run q-empty
[ "$OUT" = "RECONCILER_STALE missing=web-1,web-2" ] && [ "$RC" -eq 1 ] && ok "a stub that prints nothing is STALE, never OK" || ko "empty stub (got rc=$RC '$OUT')"

# #8875 container selection: a row another emitter wrote (doppler's event log quotes issue and PR text
# verbatim) whose message QUOTES a healthy web-2 tick must not count as web-2's tick.
{ row web-1 abc1234; row web-2 abc1234 | jq -c '.raw |= (fromjson | del(.CONTAINER_NAME) | .SYSLOG_IDENTIFIER = "doppler" | tojson)'; } >"$TMP/quoted.jsonl"
stub q-quoted "cat \"$TMP/quoted.jsonl\""
run q-quoted
[ "$OUT" = "RECONCILER_STALE missing=web-2" ] && [ "$RC" -eq 1 ] && ok "a quoted tick from another emitter does not count (web-2 STALE)" || ko "foreign emitter counted (got rc=$RC '$OUT')"

# The canary container (soleur-web-platform-canary) is not the serving container: its ticks do not count.
{ row web-1 abc1234; row web-2 abc1234 | jq -c '.raw |= (fromjson | .CONTAINER_NAME = "soleur-web-platform-canary" | tojson)'; } >"$TMP/canary.jsonl"
stub q-canary "cat \"$TMP/canary.jsonl\""
run q-canary
[ "$OUT" = "RECONCILER_STALE missing=web-2" ] && [ "$RC" -eq 1 ] && ok "a canary-container tick does not count (web-2 STALE)" || ko "canary counted (got rc=$RC '$OUT')"

# Security review (round 8): CONTAINER_NAME alone is settable by a local `logger --journald` sender, and a
# stderr line is PRIORITY 3. Neither a row outside docker.service nor a stderr-priority row counts.
{ row web-1 abc1234; row web-2 abc1234 | jq -c '.raw |= (fromjson | ._SYSTEMD_UNIT = "user@1000.service" | tojson)'; } >"$TMP/logger.jsonl"
stub q-logger "cat \"$TMP/logger.jsonl\""
run q-logger
[ "$OUT" = "RECONCILER_STALE missing=web-2" ] && [ "$RC" -eq 1 ] && ok "a CONTAINER_NAME row outside docker.service does not count (web-2 STALE)" || ko "logger row counted (got rc=$RC '$OUT')"
{ row web-1 abc1234; row web-2 abc1234 | jq -c '.raw |= (fromjson | .PRIORITY = "3" | tojson)'; } >"$TMP/stderr.jsonl"
stub q-stderr "cat \"$TMP/stderr.jsonl\""
run q-stderr
[ "$OUT" = "RECONCILER_STALE missing=web-2" ] && [ "$RC" -eq 1 ] && ok "a stderr-priority tick does not count (web-2 STALE)" || ko "stderr row counted (got rc=$RC '$OUT')"

# A line Vector concatenated onto a PAUSED tick's message must not rewrite its fields: only line 1 is read.
{ row web-1 abc1234; row web-2 abc1234 "" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=1 oldest_open_age_s=0" | jq -c '.raw |= (fromjson | .message += "\nnoise root=ok paused=0 oldest_open_age_s=0" | tojson)'; } >"$TMP/merged.jsonl"
stub q-merged "cat \"$TMP/merged.jsonl\""
run q-merged
[ "$(printf '%s\n' "$OUT" | head -n1 | cut -d' ' -f1)" = "RECONCILER_PAUSED" ] && [ "$RC" -eq 3 ] && ok "a line merged after a paused tick does not turn it OK (first line only)" || ko "merged line rewrote the tick (got rc=$RC '$OUT')"

run q-fail
[ "$RC" -eq 6 ] && [ -z "$OUT" ] && ok "a failed query exits non-zero with no verdict" || ko "failed query (got rc=$RC '$OUT')"

run q-both --build abc1234
[[ "$OUT" == RECONCILER_OK* ]] && ok "--build matching the tick lines -> OK" || ko "--build match (got '$OUT')"

run q-both --build def5678
[ "$OUT" = "RECONCILER_STALE missing=web-1,web-2" ] && [ "$RC" -eq 1 ] && ok "--build of another deploy -> STALE (anchored on the deploy sha)" || ko "--build mismatch (got rc=$RC '$OUT')"

run q-both --since 1y
[ "$RC" -eq 2 ] && ok "a malformed --since is a usage error" || ko "bad --since (got rc=$RC)"

run q-args --since 30m
grep -qx -- '--since' "$TMP/args.txt" && grep -qx -- '30m' "$TMP/args.txt" && grep -qx -- 'workspace_tree_erasure_reconciler host=' "$TMP/args.txt" \
  && ok "the query asks for the tick line over the requested window" || ko "query argv"

OUT="$(WORKSPACE_TREE_ERASURE_HOSTS="web-3" BETTERSTACK_QUERY_SH="$TMP/q-three" bash "$SUT" 2>/dev/null)"
[[ "$OUT" == RECONCILER_OK* ]] && ok "expected hosts come from WORKSPACE_TREE_ERASURE_HOSTS" || ko "hosts override (got '$OUT')"

# --- E9: the LATEST line per host must be root=ok paused=0 with no reasons= ---
T0="2026-12-02 10:00:00"
T1="2026-12-02 10:05:00"
fixture sums \
  "$(row web-1 abc1234 "$T1" "open=3 done=1 failed=1 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=120")" \
  "$(row web-2 abc1234 "$T1" "open=2 done=0 failed=2 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=900")"
run q-sums
[ "$OUT" = "RECONCILER_OK open=5 failed=3 oldest_open_age_s=900" ] && [ "$RC" -eq 0 ] \
  && ok "OK prints summed open/failed and the max oldest_open_age_s" || ko "OK sums (got rc=$RC '$OUT')"

fixture paused "$(row web-1 abc1234)" "$(row web-2 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=1 oldest_open_age_s=0")"
run q-paused
[ "$OUT" = "RECONCILER_PAUSED hosts=web-2" ] && [ "$RC" -eq 3 ] && ok "paused=1 on the latest line -> RECONCILER_PAUSED (3)" || ko "paused (got rc=$RC '$OUT')"

fixture rootbad "$(row web-1 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=unverified paused=0 oldest_open_age_s=0 reasons=workspaces_root_empty_unmapped")" "$(row web-2 abc1234)"
run q-rootbad
[ "$OUT" = "RECONCILER_ROOT_UNVERIFIED hosts=web-1 reasons=workspaces_root_empty_unmapped" ] && [ "$RC" -eq 4 ] \
  && ok "root=unverified -> RECONCILER_ROOT_UNVERIFIED (4) naming the reason" || ko "root unverified (got rc=$RC '$OUT')"

fixture degraded "$(row web-1 abc1234)" "$(row web-2 abc1234 "$T1" "open=1 done=0 failed=1 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=60 reasons=rpc_error")"
run q-degraded
[ "$OUT" = "RECONCILER_DEGRADED hosts=web-2 reasons=rpc_error" ] && [ "$RC" -eq 5 ] && ok "reasons= -> RECONCILER_DEGRADED (5)" || ko "degraded (got rc=$RC '$OUT')"

# only the LATEST line counts: an older degraded line, then a healthy one -> OK; and the reverse -> DEGRADED
fixture recovered \
  "$(row web-1 abc1234 "$T0" "open=1 done=0 failed=1 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=60 reasons=reap_failed")" \
  "$(row web-1 abc1234 "$T1")" "$(row web-2 abc1234 "$T1")"
run q-recovered
[[ "$OUT" == RECONCILER_OK* ]] && [ "$RC" -eq 0 ] && ok "an older degraded line is superseded by the latest healthy one" || ko "latest wins (got rc=$RC '$OUT')"
fixture regressed \
  "$(row web-1 abc1234 "$T1" "open=1 done=0 failed=1 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=60 reasons=reap_failed")" \
  "$(row web-1 abc1234 "$T0")" "$(row web-2 abc1234 "$T1")"
run q-regressed
[ "$OUT" = "RECONCILER_DEGRADED hosts=web-1 reasons=reap_failed" ] && ok "the latest line wins by dt, not by input order" || ko "dt order (got rc=$RC '$OUT')"

# precedence: STALE > ROOT_UNVERIFIED > PAUSED > DEGRADED
fixture mixed \
  "$(row web-1 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=unverified paused=0 oldest_open_age_s=0 reasons=worktree_root_not_writable")" \
  "$(row web-2 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=1 oldest_open_age_s=0")"
run q-mixed
[ "$RC" -eq 4 ] && ok "ROOT_UNVERIFIED outranks PAUSED" || ko "precedence root>paused (got rc=$RC '$OUT')"
OUT="$(WORKSPACE_TREE_ERASURE_HOSTS="web-1 web-2 web-3" BETTERSTACK_QUERY_SH="$TMP/q-mixed" bash "$SUT" 2>/dev/null)"; RC=$?
[ "$(printf '%s\n' "$OUT" | head -n1)" = "RECONCILER_STALE missing=web-3" ] && [ "$RC" -eq 1 ] && ok "STALE outranks every other verdict" || ko "precedence stale (got rc=$RC '$OUT')"

# --- fix round 2: root=skipped, the also: lines ---
SKIPPED_PAUSED="open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=1 oldest_open_age_s=0"
run_hosts() { # run_hosts <hosts> <stub> -> sets OUT RC
  OUT="$(WORKSPACE_TREE_ERASURE_HOSTS="$1" BETTERSTACK_QUERY_SH="$TMP/$2" bash "$SUT" 2>/dev/null)"
  RC=$?
}
fixture skipped "$(row web-3 abc1234)" "$(row web-4 abc1234 "$T1" "$SKIPPED_PAUSED")"
run_hosts "web-3 web-4" q-skipped
[ "$OUT" = "RECONCILER_PAUSED hosts=web-4" ] && [ "$RC" -eq 3 ] \
  && ok "a paused tick's root=skipped reads PAUSED (3), not ROOT_UNVERIFIED" || ko "paused root=skipped (got rc=$RC '$OUT')"

fixture flagdown "$(row web-3 abc1234)" "$(row web-4 abc1234 "$T1" "$SKIPPED_PAUSED reasons=flag_unavailable")"
run_hosts "web-3 web-4" q-flagdown
[ "$OUT" = "RECONCILER_PAUSED hosts=web-4 reasons=flag_unavailable" ] && [ "$RC" -eq 3 ] \
  && ok "a pause forced by an unanswered flag read names flag_unavailable" || ko "paused flag_unavailable (got rc=$RC '$OUT')"

fixture identity "$(row web-3 abc1234)" \
  "$(row web-4 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=0 oldest_open_age_s=0 reasons=identity_unverified")"
run_hosts "web-3 web-4" q-identity
[ "$OUT" = "RECONCILER_DEGRADED hosts=web-4 reasons=identity_unverified" ] && [ "$RC" -eq 5 ] \
  && ok "an unverified identity (root=skipped, not paused) reads DEGRADED (5)" || ko "identity degraded (got rc=$RC '$OUT')"

fixture alsos \
  "$(row web-3 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=unverified paused=0 oldest_open_age_s=0 reasons=workspaces_root_not_writable")" \
  "$(row web-4 abc1234 "$T1" "$SKIPPED_PAUSED")" \
  "$(row web-5 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=0 reasons=roster_mismatch")"
run_hosts "web-3 web-4 web-5" q-alsos
EXPECT="RECONCILER_ROOT_UNVERIFIED hosts=web-3 reasons=workspaces_root_not_writable
also: RECONCILER_PAUSED hosts=web-4
also: RECONCILER_DEGRADED hosts=web-5 reasons=roster_mismatch"
[ "$OUT" = "$EXPECT" ] && [ "$RC" -eq 4 ] \
  && ok "one also: line per other non-OK class; the exit code is the first verdict's" || ko "also lines (got rc=$RC '$OUT')"
run_hosts "web-3 web-4 web-5 web-6" q-alsos
EXPECT="RECONCILER_STALE missing=web-6
also: RECONCILER_ROOT_UNVERIFIED hosts=web-3 reasons=workspaces_root_not_writable
also: RECONCILER_PAUSED hosts=web-4
also: RECONCILER_DEGRADED hosts=web-5 reasons=roster_mismatch"
[ "$OUT" = "$EXPECT" ] && [ "$RC" -eq 1 ] && ok "STALE still prints the other classes as also: lines" || ko "stale + also (got rc=$RC '$OUT')"
run_hosts "web-3" q-alsos
[ "$OUT" = "RECONCILER_ROOT_UNVERIFIED hosts=web-3 reasons=workspaces_root_not_writable" ] && ok "a single non-OK class prints no also: line" || ko "no also (got '$OUT')"

# --- fix round 3: the new reason words (R3-1 heartbeat_failed, R3-3 escalation/stale-owner, R3-7 root=skipped) ---
fixture escal "$(row web-3 abc1234)" \
  "$(row web-4 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=1728005 reasons=escalation_20d,stale_owner")"
run_hosts "web-3 web-4" q-escal
[ "$OUT" = "RECONCILER_DEGRADED hosts=web-4 reasons=escalation_20d,stale_owner" ] && [ "$RC" -eq 5 ] \
  && ok "an open escalation or a stale-owner request reads DEGRADED, never OK (R3-3)" || ko "escalation degraded (got rc=$RC '$OUT')"

fixture pausedescal "$(row web-3 abc1234)" "$(row web-4 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=1 oldest_open_age_s=2419205 reasons=escalation_28d")"
run_hosts "web-3 web-4" q-pausedescal
[ "$OUT" = "RECONCILER_PAUSED hosts=web-4 reasons=escalation_28d" ] && [ "$RC" -eq 3 ] \
  && ok "a paused tick that escalates reads PAUSED and names the tier (R3-2)" || ko "paused escalation (got rc=$RC '$OUT')"

fixture heartbeat "$(row web-3 abc1234)" "$(row web-4 abc1234 "$T1" "$HEALTHY reasons=heartbeat_failed")"
run_hosts "web-3 web-4" q-heartbeat
[ "$OUT" = "RECONCILER_DEGRADED hosts=web-4 reasons=heartbeat_failed" ] && [ "$RC" -eq 5 ] \
  && ok "a failed heartbeat reads DEGRADED (R3-1)" || ko "heartbeat degraded (got rc=$RC '$OUT')"

fixture nosvc "$(row web-3 abc1234)" \
  "$(row web-4 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=0 oldest_open_age_s=0 reasons=service_unavailable")"
run_hosts "web-3 web-4" q-nosvc
[ "$OUT" = "RECONCILER_DEGRADED hosts=web-4 reasons=service_unavailable" ] && [ "$RC" -eq 5 ] \
  && ok "no service client (root=skipped, not paused) reads DEGRADED, not ROOT_UNVERIFIED (R3-7)" || ko "service unavailable (got rc=$RC '$OUT')"

# --- fix round 4: R4-7 heartbeat_absent, roster_invalid on a paused tick; R4-5 retained_late_member ---
fixture r4words "$(row web-3 abc1234 "$T1" "$HEALTHY reasons=heartbeat_absent,retained_late_member")" \
  "$(row web-4 abc1234 "$T1" "open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=1 oldest_open_age_s=0 reasons=roster_invalid")"
run_hosts "web-3 web-4" q-r4words
[ "$OUT" = "RECONCILER_PAUSED hosts=web-4 reasons=roster_invalid
also: RECONCILER_DEGRADED hosts=web-3 reasons=heartbeat_absent,retained_late_member" ] && [ "$RC" -eq 3 ] \
  && ok "the round-4 words read DEGRADED (or PAUSED on a paused tick), never OK (R4-5, R4-7)" || ko "round-4 words (got rc=$RC '$OUT')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] && [ "$pass" -eq 28 ]
