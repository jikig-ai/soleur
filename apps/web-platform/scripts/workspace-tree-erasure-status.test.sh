#!/usr/bin/env bash
# AC-21 (#13364) + E9 (PR #13387 review): workspace-tree-erasure-status.sh against a STUBBED
# betterstack-query.sh. Fresh healthy tick lines for every host -> RECONCILER_OK with open/failed/oldest
# age; a host missing -> RECONCILER_STALE (1); a failed query -> 6 and no verdict; a --build mismatch ->
# STALE. The LATEST line per host decides: paused=1 -> RECONCILER_PAUSED (3); root!=ok ->
# RECONCILER_ROOT_UNVERIFIED (4); any reasons= -> RECONCILER_DEGRADED (5). Precedence STALE > ROOT_UNVERIFIED
# > PAUSED > DEGRADED. Each row also runs a mutation sanity check so a stub that prints nothing cannot make
# the OK row pass.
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
    --arg h "soleur-$1" --arg dt "${3:-2026-12-02 10:00:00}" '{dt: $dt, raw: ({host_name: $h, message: $m} | tojson)}'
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
[ "$OUT" = "RECONCILER_STALE missing=web-3" ] && [ "$RC" -eq 1 ] && ok "STALE outranks every other verdict" || ko "precedence stale (got rc=$RC '$OUT')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] && [ "$pass" -eq 17 ]
