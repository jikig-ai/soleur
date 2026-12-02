#!/usr/bin/env bash
# AC-21 (#13364): workspace-tree-erasure-status.sh against a STUBBED betterstack-query.sh.
# Fresh tick lines for every host -> RECONCILER_OK; a host missing -> RECONCILER_STALE; a failed
# query -> non-zero and no verdict; a --build mismatch -> STALE. Each row also runs a mutation sanity
# check so a stub that prints nothing cannot make the OK row pass.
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

# row <host> <build> -> one betterstack JSONEachRow line whose raw is double-encoded JSON
row() {
  jq -cn --arg m "workspace_tree_erasure_reconciler host=$1 build=$2 open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=0" \
    --arg h "soleur-$1" '{dt: "2026-12-02 10:00:00", raw: ({host_name: $h, message: $m} | tojson)}'
}

stub() { # stub <name> <body>
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$TMP/$1"
  chmod +x "$TMP/$1"
}

{ row web-1 abc1234; row web-2 abc1234; } >"$TMP/both.jsonl"
row web-1 abc1234 >"$TMP/one.jsonl"
stub q-both "cat \"$TMP/both.jsonl\""
stub q-one "cat \"$TMP/one.jsonl\""
stub q-empty "exit 0"
stub q-fail "echo boom >&2; exit 4"
stub q-args "printf '%s\n' \"\$@\" >\"$TMP/args.txt\"; cat \"$TMP/both.jsonl\""

run() { # run <stub> [args...] -> sets OUT RC
  local s="$1"; shift
  OUT="$(BETTERSTACK_QUERY_SH="$TMP/$s" bash "$SUT" "$@" 2>/dev/null)"
  RC=$?
}

run q-both
[ "$OUT" = "RECONCILER_OK" ] && [ "$RC" -eq 0 ] && ok "fresh lines for web-1 and web-2 -> RECONCILER_OK" || ko "both hosts OK (got rc=$RC '$OUT')"

run q-one
[ "$OUT" = "RECONCILER_STALE missing=web-2" ] && [ "$RC" -eq 1 ] && ok "web-2 missing -> RECONCILER_STALE missing=web-2" || ko "one host stale (got rc=$RC '$OUT')"

run q-empty
[ "$OUT" = "RECONCILER_STALE missing=web-1,web-2" ] && [ "$RC" -eq 1 ] && ok "a stub that prints nothing is STALE, never OK" || ko "empty stub (got rc=$RC '$OUT')"

run q-fail
[ "$RC" -eq 6 ] && [ -z "$OUT" ] && ok "a failed query exits non-zero with no verdict" || ko "failed query (got rc=$RC '$OUT')"

run q-both --build abc1234
[ "$OUT" = "RECONCILER_OK" ] && ok "--build matching the tick lines -> OK" || ko "--build match (got '$OUT')"

run q-both --build def5678
[ "$OUT" = "RECONCILER_STALE missing=web-1,web-2" ] && [ "$RC" -eq 1 ] && ok "--build of another deploy -> STALE (anchored on the deploy sha)" || ko "--build mismatch (got rc=$RC '$OUT')"

run q-both --since 1y
[ "$RC" -eq 2 ] && ok "a malformed --since is a usage error" || ko "bad --since (got rc=$RC)"

run q-args --since 30m
grep -qx -- '--since' "$TMP/args.txt" && grep -qx -- '30m' "$TMP/args.txt" && grep -qx -- 'workspace_tree_erasure_reconciler host=' "$TMP/args.txt" \
  && ok "the query asks for the tick line over the requested window" || ko "query argv"

OUT="$(WORKSPACE_TREE_ERASURE_HOSTS="web-1" BETTERSTACK_QUERY_SH="$TMP/q-one" bash "$SUT" 2>/dev/null)"
[ "$OUT" = "RECONCILER_OK" ] && ok "expected hosts come from WORKSPACE_TREE_ERASURE_HOSTS" || ko "hosts override (got '$OUT')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] && [ "$pass" -eq 9 ]
