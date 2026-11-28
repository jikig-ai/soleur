#!/usr/bin/env bash
# Shell-level contract tests for the feature-orchestrator control-plane CLI.
set -euo pipefail

SUITE_TMP=$(mktemp -d)
[[ "$SUITE_TMP" == /* ]] || { echo "FATAL: SUITE_TMP is not absolute: $SUITE_TMP" >&2; exit 2; }
trap 'rm -rf "$SUITE_TMP"' EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/test-helpers.sh"
assert_fixture_dir "$SUITE_TMP"

CLI="$SCRIPT_DIR/../skills/feature-orchestrator/scripts/feature-orchestrator.mjs"
FIXTURES="$SCRIPT_DIR/fixtures/feature-orchestrator"
STATE="$SUITE_TMP/state"
mkdir -p "$STATE"

run_cli() {
  local out_file="$1" rc_file="$2"
  shift 2
  set +e
  FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" "$@" >"$out_file" 2>&1
  local rc=$?
  set -e
  printf '%s' "$rc" >"$rc_file"
}

echo "=== T1: valid fixture preview exits 0 and emits approval-binding bytes ==="
run_cli "$SUITE_TMP/t1.out" "$SUITE_TMP/t1.rc" preview --graph "$FIXTURES/valid.json"
assert_eq "0" "$(cat "$SUITE_TMP/t1.rc")" "valid preview exits 0"
assert_contains "$(cat "$SUITE_TMP/t1.out")" '"schema_version":1' "preview output is machine-readable schema v1"
assert_contains "$(cat "$SUITE_TMP/t1.out")" '"graph_hash"' "preview includes graph hash"
assert_contains "$(cat "$SUITE_TMP/t1.out")" '"public_write_hash"' "preview includes public write hash"

echo "=== T2: malformed schema exits 2 before side effects ==="
run_cli "$SUITE_TMP/t2.out" "$SUITE_TMP/t2.rc" preview --graph "$FIXTURES/invalid-schema.json"
assert_eq "2" "$(cat "$SUITE_TMP/t2.rc")" "invalid schema exits 2"
assert_contains "$(cat "$SUITE_TMP/t2.out")" "unsafe-node-id" "invalid fixture identifies unsafe node id"

echo "=== T3: policy violations exit 3 distinctly from schema validation ==="
run_cli "$SUITE_TMP/t3.out" "$SUITE_TMP/t3.rc" preview --graph "$FIXTURES/cap-violation.json" --max-features 5
assert_eq "3" "$(cat "$SUITE_TMP/t3.rc")" "policy violation exits 3"
assert_contains "$(cat "$SUITE_TMP/t3.out")" "policy-max-features" "policy violation is distinct from schema failure"

echo "=== T4: approve binds exact graph and public-write bytes; mutation refuses dispatch ==="
run_cli "$SUITE_TMP/t4a.out" "$SUITE_TMP/t4a.rc" approve --graph "$FIXTURES/valid.json" --run run-t4 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t4a.rc")" "approval succeeds for valid fixture"
assert_file_exists "$STATE/run-t4/approval.json" "approval artifact is written"
run_cli "$SUITE_TMP/t4b.out" "$SUITE_TMP/t4b.rc" run --graph "$FIXTURES/valid.json" --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t4b.rc")" "run emits dispatch envelope after exact approval"
assert_contains "$(cat "$SUITE_TMP/t4b.out")" '"dispatch_envelopes"' "run output carries dispatch envelopes"
assert_contains "$(cat "$SUITE_TMP/t4b.out")" 'soleur:one-shot' "dispatch envelope targets soleur:one-shot"
python3 - <<'PY2' "$FIXTURES/valid.json" "$SUITE_TMP/mutated.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['nodes'][0]['title']='Mutated after approval'
json.dump(g,open(out,'w'))
PY2
run_cli "$SUITE_TMP/t4c.out" "$SUITE_TMP/t4c.rc" run --graph "$SUITE_TMP/mutated.json" --run run-t4
assert_eq "5" "$(cat "$SUITE_TMP/t4c.rc")" "mutated graph refuses dispatch"
assert_contains "$(cat "$SUITE_TMP/t4c.out")" "approval-hash-mismatch" "mutation reports hash mismatch"

echo "=== T5: concurrent run invocations serialize and do not duplicate envelopes ==="
node "$CLI" preview --graph "$FIXTURES/valid.json" >/dev/null
p1="$SUITE_TMP/p1.out"; p2="$SUITE_TMP/p2.out"
FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --graph "$FIXTURES/valid.json" --run run-t4 >"$p1" 2>&1 & pid1=$!
FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --graph "$FIXTURES/valid.json" --run run-t4 >"$p2" 2>&1 & pid2=$!
wait "$pid1" || true
wait "$pid2" || true
combined="$(cat "$p1" "$p2")"
count=$(printf '%s' "$combined" | { grep -o '"node_id":"a"' || true; } | wc -l | tr -d ' ')
if [[ "$count" -le 1 ]]; then
  echo "  PASS: concurrent invocations emit node a at most once"
  PASS=$((PASS + 1))
else
  echo "  FAIL: concurrent invocations duplicated node a ($count)"
  FAIL=$((FAIL + 1))
fi

echo "=== T6: status and stop-scheduling disclose active children without claiming cancellation ==="
run_cli "$SUITE_TMP/t6.out" "$SUITE_TMP/t6.rc" status --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t6.rc")" "status exits 0"
assert_contains "$(cat "$SUITE_TMP/t6.out")" 'run=run-t4' "status tree names the run"
cat > "$SUITE_TMP/receipt-a.json" <<'JSON'
{"schema_version":1,"run_id":"run-t4","node_id":"a","branch":"feat-orc-run-t4-a","pr":12,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-a.json" <<'JSON'
{"schema_version":1,"pr":12,"branch":"feat-orc-run-t4-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[]}
JSON
run_cli "$SUITE_TMP/t6r.out" "$SUITE_TMP/t6r.rc" record-receipt --run run-t4 --node a --receipt "$SUITE_TMP/receipt-a.json" --postmerge-artifact "$SUITE_TMP/postmerge-a.json" --pr 12 --pr-merged true
assert_eq "0" "$(cat "$SUITE_TMP/t6r.rc")" "record-receipt accepts correlated passing evidence"
assert_contains "$(cat "$SUITE_TMP/t6r.out")" '"class":"success"' "record-receipt classifies exact evidence as success"
run_cli "$SUITE_TMP/t6n.out" "$SUITE_TMP/t6n.rc" run --graph "$FIXTURES/valid.json" --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t6n.rc")" "run after prerequisite completion succeeds"
assert_contains "$(cat "$SUITE_TMP/t6n.out")" '"node_id":"b"' "dependent node becomes dispatchable only after evidence success"

run_cli "$SUITE_TMP/t6s.out" "$SUITE_TMP/t6s.rc" stop-scheduling --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t6s.rc")" "stop-scheduling exits 0"
assert_contains "$(cat "$SUITE_TMP/t6s.out")" 'active_children=' "stop output discloses active children"
assert_contains "$(cat "$SUITE_TMP/t6s.out")" 'cancellation_claimed=false' "stop output does not claim cancellation"

echo "=== T7: secret-bearing public-write preview is blocked before approval ==="
run_cli "$SUITE_TMP/t7.out" "$SUITE_TMP/t7.rc" approve --graph "$FIXTURES/secret.json" --run run-secret --yes
assert_eq "4" "$(cat "$SUITE_TMP/t7.rc")" "secret-bearing public write exits 4"
assert_contains "$(cat "$SUITE_TMP/t7.out")" "secret-scan" "secret scan refusal is explicit"
if [[ -e "$STATE/run-secret/approval.json" ]]; then
  echo "  FAIL: secret-bearing approval wrote approval.json"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: secret-bearing approval wrote no approval artifact"
  PASS=$((PASS + 1))
fi

echo "Passed: $PASS, Failed: $FAIL"
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
