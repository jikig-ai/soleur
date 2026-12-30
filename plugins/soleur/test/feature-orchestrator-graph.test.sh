#!/usr/bin/env bash
# Shell-level contract tests for the feature-orchestrator control-plane CLI.
set -euo pipefail

SUITE_TMP=$(mktemp -d)
[[ "$SUITE_TMP" == /* ]] || { echo "FATAL: SUITE_TMP is not absolute: $SUITE_TMP" >&2; exit 2; }
trap 'rm -rf "$SUITE_TMP"' EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/test-helpers.sh"
assert_fixture_dir "$SUITE_TMP"
git_fixture_env "$SUITE_TMP" || { echo "FATAL: git_fixture_env refused $SUITE_TMP" >&2; exit 2; }

CLI="$SCRIPT_DIR/../skills/feature-orchestrator/scripts/feature-orchestrator.mjs"
FIXTURES="$SCRIPT_DIR/fixtures/feature-orchestrator"
STATE="$SUITE_TMP/state"
mkdir -p "$STATE"

cat > "$SUITE_TMP/mock-gh-default" <<'SH'
#!/usr/bin/env bash
if [[ -n "${MOCK_GH_LOG:-}" ]]; then printf '%s
' "$*" >> "$MOCK_GH_LOG"; fi
if [[ "$1" == "pr" && "$2" == "view" ]]; then
  num="$3"
  branch=""; path=""; state="MERGED"; merged="2026-11-28T00:00:00Z"; merge="0123456789abcdef0123456789abcdef01234567"
  case "$num" in
    12) branch="feat-orc-run-t4-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;
    14) branch="feat-orc-run-t14-a"; path="plugins/soleur/skills/alpha/SKILL.md plugins/soleur/skills/unrelated/SKILL.md" ;;
    16) branch="feat-orc-run-t16-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;
    23) branch="feat-orc-run-t23-a"; path="plugins/soleur/skills/unrelated/SKILL.md" ;;
    26) branch="feat-orc-run-t26-x"; path="x/mock.txt"; state="OPEN"; merged="" ; merge="" ;;
    29) branch="feat-orc-run-t29-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;
    30) branch="feat-orc-run-t30-a"; path="plugins/soleur/skills/alpha/SKILL.md"; state="OPEN"; merged="" ; merge="" ;;
    31) branch="feat-orc-run-t32-a"; path="" ;;
    70) branch="feat-orc-run-t70-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;
    34) branch="feat-orc-run-t34-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;
    37) branch="feat-orc-run-t37-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;
    101) branch="feat-orc-run-t8-x"; path="x/mock.txt" ;;
    102) branch="feat-orc-run-t8-y"; path="y/mock.txt" ;;
  esac
  files='[]'
  if [[ -n "$path" ]]; then
    files='['
    first=1
    for item in $path; do
      if [[ "$first" == 0 ]]; then files+=','; fi
      files+="{\"path\":\"$item\"}"
      first=0
    done
    files+=']'
  fi
  if [[ -n "$merge" ]]; then merge_json="{\"oid\":\"$merge\"}"; else merge_json='null'; fi
  if [[ -n "$merged" ]]; then merged_json="\"$merged\""; else merged_json='null'; fi
  count=0
  for item in $path; do count=$((count + 1)); done
  rest="${branch#feat-orc-}"
  run_id="${rest%-*}"
  node_id="${rest##*-}"
  graph_hash="5d4844269bdd98e0af0dd03c8ff22dc5871c32462f1a72fd5de859c07f9285cc"
  if [[ -n "${FEATURE_ORCHESTRATOR_STATE_ROOT:-}" && -f "${FEATURE_ORCHESTRATOR_STATE_ROOT}/${run_id}/approved-graph.json" ]]; then
    graph_hash=$(sha256sum "${FEATURE_ORCHESTRATOR_STATE_ROOT}/${run_id}/approved-graph.json" | awk '{print $1}')
  fi
  body="feature-orchestrator run: ${run_id}\\nnode: ${node_id}\\ngraph sha256: ${graph_hash}"
  printf '{"number":%s,"url":"https://github.com/example/repo/pull/%s","state":"%s","mergedAt":%s,"mergeCommit":%s,"headRefName":"%s","baseRefName":"main","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","body":"%s","changedFiles":%s,"isCrossRepository":false,"files":%s}
' "$num" "$num" "$state" "$merged_json" "$merge_json" "$branch" "$body" "$count" "$files"
  exit 0
fi
if [[ "$1" == "api" ]]; then
  if [[ "$*" == "api repos/:owner/:repo" ]]; then
    printf '%s
' '{"default_branch":"main"}'
  elif [[ "$*" == *"/compare/"* ]]; then
    printf '%s
' '{"status":"ahead"}'
  elif [[ "$*" == *"rules/branches/main"* ]]; then
    printf '%s
' '[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci","integration_id":123}]}}]]'
  elif [[ "$*" == *"actions/runs?"* ]]; then
    printf '%s
' '[{"total_count":1,"workflow_runs":[{"id":501,"head_sha":"0123456789abcdef0123456789abcdef01234567","event":"push","head_branch":"main","status":"completed","conclusion":"success","created_at":"2026-11-28T00:01:00Z","updated_at":"2026-11-28T00:05:00Z","check_suite_id":101}]}]'
  elif [[ "$*" == *"commits/0123456789abcdef0123456789abcdef01234567/check-runs"* ]]; then
    printf '%s
' '[{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","head_sha":"0123456789abcdef0123456789abcdef01234567","started_at":"2026-11-28T00:02:00Z","completed_at":"2026-11-28T00:04:00Z","id":101,"app":{"id":123},"check_suite":{"id":101}}]}]'
  else
    printf '%s
' '[{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-27T23:55:00Z","completed_at":"2026-11-27T23:59:00Z","id":1,"app":{"id":123},"check_suite":{"id":1}}]}]'
  fi
  exit 0
fi
if [[ "$1" == "issue" && "$2" == "list" ]]; then printf '[]
'; exit 0; fi
if [[ "$1" == "pr" && "$2" == "list" ]]; then printf '[]
'; exit 0; fi
if [[ "$1" == "issue" && "$2" == "create" ]]; then printf 'https://github.com/example/repo/issues/899
'; exit 0; fi
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh-default"

run_cli() {
  local out_file="$1" rc_file="$2"
  shift 2
  set +e
  local gh_bin="${FEATURE_ORCHESTRATOR_GH_BIN:-$SUITE_TMP/mock-gh-default}"
  FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$gh_bin" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" "$@" >"$out_file" 2>&1
  local rc=$?
  set -e
  printf '%s' "$rc" >"$rc_file"
}

run_cli_state() {
  local state_root="$1" out_file="$2" rc_file="$3"
  shift 3
  set +e
  local gh_bin="${FEATURE_ORCHESTRATOR_GH_BIN:-$SUITE_TMP/mock-gh-default}"
  FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$gh_bin" FEATURE_ORCHESTRATOR_STATE_ROOT="$state_root" node "$CLI" "$@" >"$out_file" 2>&1
  local rc=$?
  set -e
  printf '%s' "$rc" >"$rc_file"
}

ack_offered() {
  local run_id="$1" output_file="$2" tag="$3"
  python3 - <<'PYACK' "$output_file" >"$SUITE_TMP/ack-$tag.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
for envelope in payload.get('dispatch_envelopes',[]):
    print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PYACK
  while IFS=$'	' read -r node_id dispatch_id envelope_sha256; do
    [[ -n "$node_id" ]] || continue
    run_cli "$SUITE_TMP/begin-$tag-$node_id.out" "$SUITE_TMP/begin-$tag-$node_id.rc" begin-dispatch-execution --run "$run_id" --node "$node_id" --dispatch-id "$dispatch_id" --envelope-sha256 "$envelope_sha256" --session "test-session-$tag-$node_id" --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
    assert_eq "0" "$(cat "$SUITE_TMP/begin-$tag-$node_id.rc")" "dispatch execution lease for $run_id/$node_id is acquired"
    run_cli "$SUITE_TMP/ack-$tag-$node_id.out" "$SUITE_TMP/ack-$tag-$node_id.rc" record-dispatch-ack --run "$run_id" --node "$node_id" --dispatch-id "$dispatch_id" --envelope-sha256 "$envelope_sha256" --session "test-session-$tag-$node_id" --child-pid 4242 --child-pgid 4242 --child-pid-start 12345
    assert_eq "0" "$(cat "$SUITE_TMP/ack-$tag-$node_id.rc")" "dispatch acknowledgment for $run_id/$node_id succeeds"
    run_cli "$SUITE_TMP/exit-$tag-$node_id.out" "$SUITE_TMP/exit-$tag-$node_id.rc" record-dispatch-child-exit --run "$run_id" --node "$node_id" --dispatch-id "$dispatch_id" --session "test-session-$tag-$node_id" --process-group-empty true --exit-code 0
    assert_eq "0" "$(cat "$SUITE_TMP/exit-$tag-$node_id.rc")" "child exit for $run_id/$node_id is journaled"
  done < "$SUITE_TMP/ack-$tag.tsv"
}

inject_dispatch_id() {
  local run_id="$1" node_id="$2" receipt_file="$3"
  python3 - "$STATE/$run_id/journal.json" "$node_id" "$receipt_file" <<'PYINJECT'
import json,sys
journal=json.load(open(sys.argv[1]))
node=sys.argv[2]
file=sys.argv[3]
receipt=json.load(open(file))
receipt["dispatch_id"]=journal["nodes"][node]["dispatch_id"]
with open(file,"w") as out:
    json.dump(receipt,out,separators=(",",":"))
    out.write("\n")
PYINJECT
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
run_cli "$SUITE_TMP/t4b.out" "$SUITE_TMP/t4b.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t4b.rc")" "run emits dispatch envelope after exact approval"
assert_contains "$(cat "$SUITE_TMP/t4b.out")" '"dispatch_envelopes"' "run output carries dispatch envelopes"
assert_contains "$(cat "$SUITE_TMP/t4b.out")" 'soleur:one-shot' "dispatch envelope targets soleur:one-shot"
ack_offered run-t4 "$SUITE_TMP/t4b.out" t4
python3 - <<'PY2' "$FIXTURES/valid.json" "$SUITE_TMP/mutated.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['nodes'][0]['title']='Mutated after approval'
json.dump(g,open(out,'w'))
PY2
run_cli "$SUITE_TMP/t4c.out" "$SUITE_TMP/t4c.rc" run --offline-mock --graph "$SUITE_TMP/mutated.json" --run run-t4
assert_eq "5" "$(cat "$SUITE_TMP/t4c.rc")" "mutated graph refuses dispatch"
assert_contains "$(cat "$SUITE_TMP/t4c.out")" "approval-hash-mismatch" "mutation reports hash mismatch"

echo "=== T5: concurrent first-dispatch invocations serialize and do not duplicate envelopes ==="
run_cli "$SUITE_TMP/t5a.out" "$SUITE_TMP/t5a.rc" approve --graph "$FIXTURES/valid.json" --run run-t5 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t5a.rc")" "run-t5 approval succeeds"
p1="$SUITE_TMP/p1.out"; p2="$SUITE_TMP/p2.out"
( set +e; FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t5 >"$p1" 2>&1; printf '%s' "$?" >"$SUITE_TMP/t5p1.rc" ) & pid1=$!
( set +e; FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t5 >"$p2" 2>&1; printf '%s' "$?" >"$SUITE_TMP/t5p2.rc" ) & pid2=$!
wait "$pid1" || true
wait "$pid2" || true
count=$(python3 - <<'PYCOUNT' "$p1" "$p2"
import json,sys
count=0
for file in sys.argv[1:]:
    try:
        payload=json.loads(open(file).read().splitlines()[0])
    except Exception:
        continue
    count += sum(1 for envelope in payload.get('dispatch_envelopes',[]) if envelope.get('node_id')=='a')
print(count)
PYCOUNT
)
if [[ "$count" -eq 1 ]]; then
  echo "  PASS: concurrent first-dispatch invocations emit node a exactly once"
  PASS=$((PASS + 1))
else
  echo "  FAIL: concurrent first-dispatch invocations emitted node a $count times (must be exactly one)"
  FAIL=$((FAIL + 1))
fi
rc_sum=$(( $(cat "$SUITE_TMP/t5p1.rc") + $(cat "$SUITE_TMP/t5p2.rc") ))
if [[ "$rc_sum" -eq 0 || "$rc_sum" -eq 6 ]]; then
  echo "  PASS: concurrent first-dispatch loser exits cleanly or lock-busy without partial dispatch"
  PASS=$((PASS + 1))
else
  echo "  FAIL: concurrent first-dispatch exit codes were $(cat "$SUITE_TMP/t5p1.rc")/$(cat "$SUITE_TMP/t5p2.rc")"
  FAIL=$((FAIL + 1))
fi
rm -f "$SUITE_TMP/t5-lock-ready"
# shellcheck disable=SC2016 # expansion must occur inside flock's child shell, not before lock acquisition
T5_LOCK_READY="$SUITE_TMP/t5-lock-ready" flock "$STATE/run-t5/lock" -c 'touch "$T5_LOCK_READY"; sleep 5' & lock_holder=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [[ -e "$SUITE_TMP/t5-lock-ready" ]] && break
  sleep 0.05
done
[[ -e "$SUITE_TMP/t5-lock-ready" ]] || { echo "FATAL: lock holder did not acquire" >&2; exit 2; }
FEATURE_ORCHESTRATOR_LOCK_WAIT_SECONDS=1 run_cli "$SUITE_TMP/t5lock.out" "$SUITE_TMP/t5lock.rc" status --run run-t5 --json
assert_eq "6" "$(cat "$SUITE_TMP/t5lock.rc")" "live flock owner refuses a contender with exit 6"
assert_contains "$(cat "$SUITE_TMP/t5lock.out")" 'lock-busy' "live flock contention is classified"
wait "$lock_holder"

echo "=== T6: status and stop-scheduling disclose active children without claiming cancellation ==="
run_cli "$SUITE_TMP/t6.out" "$SUITE_TMP/t6.rc" status --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t6.rc")" "status exits 0"
assert_contains "$(cat "$SUITE_TMP/t6.out")" 'run=run-t4' "status tree names the run"
cat > "$SUITE_TMP/receipt-a.json" <<'JSON'
{"schema_version":1,"run_id":"run-t4","node_id":"a","branch":"feat-orc-run-t4-a","pr":12,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-a.json" <<'JSON'
{"schema_version":1,"pr":12,"branch":"feat-orc-run-t4-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
inject_dispatch_id run-t4 a "$SUITE_TMP/receipt-a.json"
run_cli "$SUITE_TMP/t6r.out" "$SUITE_TMP/t6r.rc" record-receipt --run run-t4 --node a --receipt "$SUITE_TMP/receipt-a.json" --postmerge-artifact "$SUITE_TMP/postmerge-a.json" --pr 12
assert_eq "0" "$(cat "$SUITE_TMP/t6r.rc")" "record-receipt accepts correlated passing evidence"
assert_contains "$(cat "$SUITE_TMP/t6r.out")" '"class":"success"' "record-receipt classifies exact evidence as success"
run_cli "$SUITE_TMP/t6n.out" "$SUITE_TMP/t6n.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t6n.rc")" "run after prerequisite completion succeeds"
assert_contains "$(cat "$SUITE_TMP/t6n.out")" '"node_id":"b"' "dependent node becomes dispatchable only after evidence success"

run_cli "$SUITE_TMP/t6s.out" "$SUITE_TMP/t6s.rc" stop-scheduling --run run-t4
assert_eq "0" "$(cat "$SUITE_TMP/t6s.rc")" "stop-scheduling exits 0"
assert_contains "$(cat "$SUITE_TMP/t6s.out")" '"active_children"' "stop output discloses active children"
assert_contains "$(cat "$SUITE_TMP/t6s.out")" '"cancellation_claimed":false' "stop output does not claim cancellation"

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

for secret_index in 1 2 3 4 5 6 7; do
  secret_graph="$SUITE_TMP/secret-$secret_index.json"
  python3 - <<'PYSECRET' "$FIXTURES/secret.json" "$secret_graph" "$secret_index"
import json,sys
source,target,index=sys.argv[1:4]
alpha='abcdefghijklmnopqrstuvwxyz'
shapes=[
  'sk-proj-'+alpha,
  'gho_'+alpha,
  'github_pat_'+alpha,
  'glpat-'+alpha,
  'dp.ct.'+alpha,
  'xoxb-'+'1234567890-'+'abcdefghij',
  '-----BEGIN RSA '+'PRIVATE KEY-----',
]
token=shapes[int(index)-1]
graph=json.load(open(source))
graph['nodes'][0]['title']=f"Token exposure {token}"
json.dump(graph,open(target,'w'))
PYSECRET
  secret_run="run-secret-shape-$secret_index"
  run_cli "$SUITE_TMP/t7shape$secret_index.out" "$SUITE_TMP/t7shape$secret_index.rc" approve --graph "$secret_graph" --run "$secret_run" --yes
  assert_eq "4" "$(cat "$SUITE_TMP/t7shape$secret_index.rc")" "secret scanner rejects token shape $secret_index"
  assert_contains "$(cat "$SUITE_TMP/t7shape$secret_index.out")" "secret-scan" "token shape $secret_index refusal names secret scan"
done


echo "=== T8: mock harness prototype executes envelopes noninteractively and propagates child caps/tally telemetry ==="
cat > "$SUITE_TMP/independent.json" <<'JSON'
{"schema_version":1,"origin":{"design_path":"plugins/soleur/test/fixtures/feature-orchestrator/design.md","design_sha256":"175d5be0fedfc5eda4816b64eafc4607265eef1daae98755e5f4364f55a8ce2f","parent_issue":12528},"nodes":[
{"id":"x","title":"Ship x","scope":"Implement x","exclusions":[],"depends_on":[],"file_hints":["x/"],"acceptance":["x passes"],"shared_resources":[]},
{"id":"y","title":"Ship y","scope":"Implement y","exclusions":[],"depends_on":[],"file_hints":["y/"],"acceptance":["y passes"],"shared_resources":[]}
]}
JSON
run_cli "$SUITE_TMP/t8a.out" "$SUITE_TMP/t8a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t8 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t8a.rc")" "independent fixture approval succeeds"
run_cli "$SUITE_TMP/t8run.out" "$SUITE_TMP/t8run.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t8
assert_eq "0" "$(cat "$SUITE_TMP/t8run.rc")" "independent fixture emits dispatch envelopes"
assert_contains "$(cat "$SUITE_TMP/t8run.out")" '"max_seats":12' "dispatch envelope propagates allocated child seat cap"
assert_contains "$(cat "$SUITE_TMP/t8run.out")" '--max-agent-rounds' "dispatch harness args carry child agent-round cap"
assert_contains "$(cat "$SUITE_TMP/t8run.out")" '"approved_sibling_set":["x","y"]' "dispatch envelope carries narrow approved sibling correlation"
python3 - <<'PYSCOPE' "$SUITE_TMP/t8run.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
for envelope in payload['dispatch_envelopes']:
    args=envelope['harness_invoke']['args']
    hints=json.loads(args[args.index('--orchestrator-file-hints')+1])
    exclusions=json.loads(args[args.index('--orchestrator-exclusions')+1])
    siblings=json.loads(args[args.index('--orchestrator-approved-sibling-set')+1])
    assert siblings == envelope['approved_sibling_set']
    assert args[args.index('--orchestrator-dispatch-id')+1] == envelope['dispatch_id']
    assert hints == envelope['file_hints']
    assert exclusions == envelope['exclusions']
print('scope-metadata-ok')
PYSCOPE
assert_contains "$(cat "$SUITE_TMP/t8run.out")" '"file_hints":["x/"]' "dispatch envelope carries structured file hints"
assert_contains "$(cat "$SUITE_TMP/t8run.out")" '--orchestrator-file-hints' "harness args carry structured file hints"
ack_offered run-t8 "$SUITE_TMP/t8run.out" t8
cat > "$SUITE_TMP/mock-tally.sh" <<'SH'
#!/usr/bin/env bash
printf 'tally: seats=3 ci_cycles=2 fix_rounds=1 agent_rounds=4 ci_wall_s=unmeasured\n'
SH
chmod +x "$SUITE_TMP/mock-tally.sh"
cat > "$SUITE_TMP/mock-child.mjs" <<'JS'
import fs from "node:fs";
import path from "node:path";
const args = process.argv.slice(2);
function value(flag) { const i = args.indexOf(flag); return i >= 0 ? args[i + 1] : null; }
for (const flag of ["--orchestrator-run-id", "--orchestrator-node-id", "--orchestrator-dispatch-id", "--orchestrator-graph-hash", "--orchestrator-branch", "--orchestrator-receipt-path", "--orchestrator-postmerge-path", "--orchestrator-issue", "--orchestrator-file-hints", "--orchestrator-exclusions", "--max-seats", "--max-ci-cycles", "--max-fix-rounds", "--max-agent-rounds"]) {
  if (!value(flag)) throw new Error(`missing ${flag}`);
}
const started = new Date().toISOString();
if (process.env.MOCK_BARRIER_DIR) {
  fs.mkdirSync(process.env.MOCK_BARRIER_DIR, { recursive: true });
  fs.writeFileSync(path.join(process.env.MOCK_BARRIER_DIR, `${value("--orchestrator-node-id")}.started`), started);
  const deadline = Date.now() + 2000;
  while (fs.readdirSync(process.env.MOCK_BARRIER_DIR).filter((file) => file.endsWith(".started")).length < 2 && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 5));
  }
} else {
  await new Promise((resolve) => setTimeout(resolve, Number(process.env.MOCK_SLEEP_MS ?? 20)));
}
const finished = new Date().toISOString();
const receiptPath = value("--orchestrator-receipt-path");
const postmergePath = value("--orchestrator-postmerge-path");
fs.mkdirSync(path.dirname(receiptPath), { recursive: true });
const receipt = { schema_version: 1, run_id: value("--orchestrator-run-id"), node_id: value("--orchestrator-node-id"), dispatch_id: value("--orchestrator-dispatch-id"), branch: value("--orchestrator-branch"), pr: Number(process.env.MOCK_PR ?? (value("--orchestrator-node-id") === "y" ? 102 : 101)), merge_sha: "0123456789abcdef0123456789abcdef01234567", terminal_state: "complete", started_at: started, finished_at: finished };
const postmerge = { schema_version: 1, pr: receipt.pr, branch: receipt.branch, merge_commit: receipt.merge_sha, status: "pass", ci_on_main: "pass", production_health: "skipped", live_verification: "skipped", verified_at: finished, blocking_failures: [], changed_paths: [`${value("--orchestrator-node-id")}/mock.txt`] };
for (const [file, value] of [[receiptPath, receipt], [postmergePath, postmerge]]) {
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, `${JSON.stringify(value)}\n`);
  fs.renameSync(tmp, file);
}
JS
node "$SCRIPT_DIR/../skills/feature-orchestrator/scripts/mock-harness-prototype.mjs" --controller-output "$SUITE_TMP/t8run.out" --mode parallel --barrier-dir "$SUITE_TMP/t8-barrier" --child "$SUITE_TMP/mock-child.mjs" --summary "$SUITE_TMP/t8-summary.json" >"$SUITE_TMP/t8proto.out" 2>&1
assert_eq "0" "$?" "mock harness prototype exits zero"
assert_contains "$(cat "$SUITE_TMP/t8-summary.json")" '"parallel_observed":true' "prototype proves two concurrent mock children"
assert_contains "$(cat "$SUITE_TMP/t8-summary.json")" '"mock_child_execution":true' "prototype executes trivial mock children from envelope-shaped inputs"
assert_file_exists "$STATE/run-t8/x-receipt.json" "mock child x wrote terminal receipt"
assert_file_exists "$STATE/run-t8/y-postmerge.json" "mock child y wrote postmerge evidence"
node "$SCRIPT_DIR/../skills/feature-orchestrator/scripts/mock-harness-prototype.mjs" --controller-output "$SUITE_TMP/t8run.out" --mode sequential --child "$SUITE_TMP/mock-child.mjs" --summary "$SUITE_TMP/t8-sequential-summary.json" >"$SUITE_TMP/t8seq.out" 2>&1
assert_eq "0" "$?" "sequential mock harness negative control exits zero"
assert_contains "$(cat "$SUITE_TMP/t8-sequential-summary.json")" '"overlap_observed":false' "sequential negative control proves strict non-overlap"
FEATURE_ORCHESTRATOR_TALLY_SCRIPT="$SUITE_TMP/mock-tally.sh" MOCK_PR=101 run_cli "$SUITE_TMP/t8rx.out" "$SUITE_TMP/t8rx.rc" record-receipt --run run-t8 --node x --receipt "$STATE/run-t8/x-receipt.json" --postmerge-artifact "$STATE/run-t8/x-postmerge.json" --pr 101
assert_eq "0" "$(cat "$SUITE_TMP/t8rx.rc")" "record x receipt succeeds"
FEATURE_ORCHESTRATOR_TALLY_SCRIPT="$SUITE_TMP/mock-tally.sh" MOCK_PR=102 run_cli "$SUITE_TMP/t8ry.out" "$SUITE_TMP/t8ry.rc" record-receipt --run run-t8 --node y --receipt "$STATE/run-t8/y-receipt.json" --postmerge-artifact "$STATE/run-t8/y-postmerge.json" --pr 102
assert_eq "0" "$(cat "$SUITE_TMP/t8ry.rc")" "record y receipt succeeds"
assert_contains "$(cat "$SUITE_TMP/t8ry.out")" '"class":"success"' "mock child evidence classifies as success"
assert_contains "$(cat "$STATE/run-t8/journal.json")" '"tally_snapshot"' "parent journal records child tally telemetry as a snapshot"
assert_contains "$(cat "$STATE/run-t8/journal.json")" '"active_slots_reserved":0' "occupancy ledger releases active slots after receipts"
run_cli "$SUITE_TMP/t8resume.out" "$SUITE_TMP/t8resume.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t8
assert_eq "0" "$(cat "$SUITE_TMP/t8resume.rc")" "resume after completed mock children succeeds"
if grep -q '"node_id":"x"' "$SUITE_TMP/t8resume.out"; then
  echo "  FAIL: resume duplicated completed child x"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: resume does not duplicate completed child x"
  PASS=$((PASS + 1))
fi

echo "=== T9: status renders blockers, next actions, links, and exact resume command ==="
run_cli "$SUITE_TMP/t9a.out" "$SUITE_TMP/t9a.rc" approve --graph "$FIXTURES/valid.json" --run run-t9 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t9a.rc")" "run-t9 approval succeeds"
run_cli "$SUITE_TMP/t9r.out" "$SUITE_TMP/t9r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t9
assert_eq "0" "$(cat "$SUITE_TMP/t9r.rc")" "run-t9 dispatch succeeds"
run_cli "$SUITE_TMP/t9s.out" "$SUITE_TMP/t9s.rc" status --run run-t9
assert_eq "0" "$(cat "$SUITE_TMP/t9s.rc")" "run-t9 status succeeds"
assert_contains "$(cat "$SUITE_TMP/t9s.out")" 'blocker=waiting-on:a' "status names dependency blocker"
assert_contains "$(cat "$SUITE_TMP/t9s.out")" 'next_action=await-prerequisite:a' "status names next action"
assert_contains "$(cat "$SUITE_TMP/t9s.out")" 'resume_command=' "status carries exact resume command"
assert_contains "$(cat "$SUITE_TMP/t9s.out")" 'run --graph' "resume command names run and graph"
run_cli "$SUITE_TMP/t9j.out" "$SUITE_TMP/t9j.rc" status --run run-t9 --json
assert_contains "$(cat "$SUITE_TMP/t9j.out")" '"next_action"' "machine status carries next_action"
assert_contains "$(cat "$SUITE_TMP/t9j.out")" '"next_action_kind"' "machine status carries machine-actionable next-action kind"
assert_contains "$(cat "$SUITE_TMP/t9j.out")" '"next_action_spec"' "machine status carries a closed executable action object"
assert_contains "$(cat "$SUITE_TMP/t9j.out")" '"links"' "machine status carries issue/PR links"

echo "=== T10: stall heartbeat/deadline policy produces unaccounted state and a partial final report ==="
run_cli "$SUITE_TMP/t10a.out" "$SUITE_TMP/t10a.rc" approve --graph "$FIXTURES/valid.json" --run run-t10 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t10a.rc")" "run-t10 approval succeeds"
run_cli "$SUITE_TMP/t10r.out" "$SUITE_TMP/t10r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t10
assert_eq "0" "$(cat "$SUITE_TMP/t10r.rc")" "run-t10 dispatch succeeds"
ack_offered run-t10 "$SUITE_TMP/t10r.out" t10
STALLED_AT=$(python3 - <<'PY2' "$STATE/run-t10/journal.json"
import json,sys,datetime
j=json.load(open(sys.argv[1]))
start=datetime.datetime.fromisoformat(j['nodes']['a']['started_at'].replace('Z','+00:00'))
print((start+datetime.timedelta(minutes=31)).isoformat().replace('+00:00','Z'))
PY2
)
run_cli "$SUITE_TMP/t10st.out" "$SUITE_TMP/t10st.rc" status --run run-t10 --now "$STALLED_AT" --json
assert_contains "$(cat "$SUITE_TMP/t10st.out")" '"state":"stalled"' "stale heartbeat marks active child stalled"
t10_dispatch_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_id"])' "$STATE/run-t10/journal.json")
t10_session=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_ack"]["session"])' "$STATE/run-t10/journal.json")
run_cli "$SUITE_TMP/t10h.out" "$SUITE_TMP/t10h.rc" record-heartbeat --run run-t10 --node a --dispatch-id "$t10_dispatch_id" --session "$t10_session" --stream-offset 1 --at "$STALLED_AT"
assert_eq "0" "$(cat "$SUITE_TMP/t10h.rc")" "heartbeat recording succeeds"
DEADLINE_AT=$(python3 - <<'PY2' "$STATE/run-t10/journal.json"
import json,sys,datetime
j=json.load(open(sys.argv[1]))
start=datetime.datetime.fromisoformat(j['nodes']['a']['started_at'].replace('Z','+00:00'))
print((start+datetime.timedelta(hours=6,minutes=1)).isoformat().replace('+00:00','Z'))
PY2
)
run_cli "$SUITE_TMP/t10d.out" "$SUITE_TMP/t10d.rc" status --run run-t10 --now "$DEADLINE_AT" --json
assert_contains "$(cat "$SUITE_TMP/t10d.out")" '"state":"unaccounted"' "deadline expiry converts stalled child to unaccounted"
assert_contains "$(cat "$SUITE_TMP/t10d.out")" '"evidence_class":"timeout"' "deadline expiry records timeout evidence"
run_cli "$SUITE_TMP/t10f.out" "$SUITE_TMP/t10f.rc" final-report --run run-t10 --now "$DEADLINE_AT"
assert_eq "0" "$(cat "$SUITE_TMP/t10f.rc")" "final report succeeds for partial run"
assert_contains "$(cat "$SUITE_TMP/t10f.out")" '"partial":true' "stalled/deadline run emits partial final report"
assert_file_exists "$STATE/run-t10/final-report.json" "final report persists durable artifact"

echo "=== T11: terminal child issue cleanup is deterministic, labelled, commented, and closed only where terminal ==="
run_cli "$SUITE_TMP/t11a.out" "$SUITE_TMP/t11a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t11 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t11a.rc")" "run-t11 approval succeeds"
run_cli "$SUITE_TMP/t11r.out" "$SUITE_TMP/t11r.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t11
assert_eq "0" "$(cat "$SUITE_TMP/t11r.rc")" "run-t11 dispatch succeeds"
python3 - <<'PY2' "$STATE/run-t11/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['nodes']['x']['issue']='https://github.com/example/repo/issues/501'
j['nodes']['x']['state']='skipped-blocked'
j['nodes']['y']['issue']='https://github.com/example/repo/issues/502'
j['nodes']['y']['state']='unaccounted'
json.dump(j,open(p,'w'),indent=2)
PY2
run_cli "$SUITE_TMP/t11dry.out" "$SUITE_TMP/t11dry.rc" cleanup-issues --run run-t11 --dry-run
assert_eq "0" "$(cat "$SUITE_TMP/t11dry.rc")" "cleanup dry-run succeeds"
assert_contains "$(cat "$SUITE_TMP/t11dry.out")" 'gh issue close' "terminal skipped node is closed"
assert_contains "$(cat "$SUITE_TMP/t11dry.out")" 'orchestrator-blocked' "unaccounted node receives blocked label transition"
cat > "$SUITE_TMP/mock-gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_LOG"
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh"
: > "$SUITE_TMP/gh.log"
MOCK_GH_LOG="$SUITE_TMP/gh.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh" run_cli "$SUITE_TMP/t11x.out" "$SUITE_TMP/t11x.rc" cleanup-issues --run run-t11
assert_eq "0" "$(cat "$SUITE_TMP/t11x.rc")" "cleanup with mock gh succeeds"
assert_contains "$(cat "$SUITE_TMP/gh.log")" 'issue close https://github.com/example/repo/issues/501' "cleanup closes terminal skipped issue"
assert_contains "$(cat "$SUITE_TMP/gh.log")" 'issue comment https://github.com/example/repo/issues/502' "cleanup comments unaccounted issue"
assert_eq "1" "$(grep -c '^issue close ' "$SUITE_TMP/gh.log")" "cleanup performs exactly one close write"
assert_eq "2" "$(grep -c '^issue comment ' "$SUITE_TMP/gh.log")" "cleanup performs exactly one comment write per planned issue"

echo "=== T12: resume reconciliation adopts exact-key artifacts and stops foreign collisions without duplication ==="
run_cli "$SUITE_TMP/t12a.out" "$SUITE_TMP/t12a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t12 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t12a.rc")" "run-t12 approval succeeds"
node "$CLI" preview --graph "$SUITE_TMP/independent.json" --run run-t12 >"$SUITE_TMP/t12-preview.json"
python3 - <<'PY12' "$SUITE_TMP/t12-preview.json" "$SUITE_TMP/reconcile.json"
import json,sys
preview=json.load(open(sys.argv[1]))
write=next(item for item in preview['public_writes'] if item['node_id']=='x')
body=write['body']
payload={"schema_version":1,"issues":[{"url":"https://github.com/example/repo/issues/601","title":write["title"],"body":body,"state":"OPEN"}],"pull_requests":[{"number":701,"branch":"feat-orc-run-t12-y","run_id":"foreign-run","node_id":"y","graph_hash":"foreign","state":"OPEN","url":"https://github.com/example/repo/pull/701"}],"worktrees":[]}
json.dump(payload,open(sys.argv[2],'w'))
PY12
run_cli "$SUITE_TMP/t12r.out" "$SUITE_TMP/t12r.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t12 --reconcile-fixture "$SUITE_TMP/reconcile.json"
assert_eq "0" "$(cat "$SUITE_TMP/t12r.rc")" "reconciled resume succeeds"
assert_contains "$(cat "$STATE/run-t12/journal.json")" 'https://github.com/example/repo/issues/601' "exact-key crashed issue is adopted"
assert_contains "$(cat "$STATE/run-t12/journal.json")" '"foreign_collision":true' "foreign branch/PR collision is journaled"
assert_contains "$(cat "$STATE/run-t12/journal.json")" '"state":"unaccounted"' "foreign collision stops affected node as unaccounted"
run_cli "$SUITE_TMP/t12q.out" "$SUITE_TMP/t12q.rc" quarantine-node --run run-t12 --node y --yes
assert_eq "0" "$(cat "$SUITE_TMP/t12q.rc")" "explicit foreign-collision quarantine succeeds after triage"
assert_contains "$(cat "$STATE/run-t12/journal.json")" '"state":"skipped-blocked"' "foreign-collision quarantine has a terminal outcome"
Y_DISPATCHED=$(python3 - <<'PY2' "$SUITE_TMP/t12r.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
print('yes' if any(e.get('node_id')=='y' for e in payload.get('dispatch_envelopes',[])) else 'no')
PY2
)
if [[ "$Y_DISPATCHED" == "yes" ]]; then
  echo "  FAIL: foreign-collided node y was dispatched"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: foreign-collided node y is not dispatched"
  PASS=$((PASS + 1))
fi
run_cli "$SUITE_TMP/t12second.out" "$SUITE_TMP/t12second.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t12 --reconcile-fixture "$SUITE_TMP/reconcile.json"
assert_eq "0" "$(cat "$SUITE_TMP/t12second.rc")" "second reconciled resume succeeds"
if grep -q '"node_id":"x"' "$SUITE_TMP/t12second.out"; then
  echo "  FAIL: resume duplicated adopted/active child x"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: resume does not duplicate adopted/active child x"
  PASS=$((PASS + 1))
fi

echo "=== T13: design intake emits a decomposition brief and canonicalize writes canonical graph bytes ==="
run_cli "$SUITE_TMP/t13i.out" "$SUITE_TMP/t13i.rc" intake --design plugins/soleur/test/fixtures/feature-orchestrator/design.md --parent-issue 12528
assert_eq "0" "$(cat "$SUITE_TMP/t13i.rc")" "design intake succeeds"
assert_contains "$(cat "$SUITE_TMP/t13i.out")" '"kind":"decomposition-intake"' "intake emits machine-readable decomposition brief"
assert_contains "$(cat "$SUITE_TMP/t13i.out")" '"parent_issue":12528' "intake carries parent issue correlation"
assert_contains "$(cat "$SUITE_TMP/t13i.out")" '"origin"' "intake emits copyable graph origin lineage"
run_cli "$SUITE_TMP/t13c.out" "$SUITE_TMP/t13c.rc" canonicalize --graph "$FIXTURES/valid.json" --out "$SUITE_TMP/canonical.json"
assert_eq "0" "$(cat "$SUITE_TMP/t13c.rc")" "canonicalize succeeds"
assert_file_exists "$SUITE_TMP/canonical.json" "canonical graph bytes are written"
assert_contains "$(cat "$SUITE_TMP/t13c.out")" '"canonical_bytes_sha256"' "canonicalize reports byte hash"


echo "=== T14: merged-diff scope breach is fail-closed and propagates permanent failure to dependents ==="
run_cli "$SUITE_TMP/t14a.out" "$SUITE_TMP/t14a.rc" approve --graph "$FIXTURES/valid.json" --run run-t14 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t14a.rc")" "run-t14 approval succeeds"
run_cli "$SUITE_TMP/t14r.out" "$SUITE_TMP/t14r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t14
assert_eq "0" "$(cat "$SUITE_TMP/t14r.rc")" "run-t14 dispatch succeeds"
ack_offered run-t14 "$SUITE_TMP/t14r.out" t14
cat > "$SUITE_TMP/receipt-t14.json" <<'JSON'
{"schema_version":1,"run_id":"run-t14","node_id":"a","branch":"feat-orc-run-t14-a","pr":14,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t14.json" <<'JSON'
{"schema_version":1,"pr":14,"branch":"feat-orc-run-t14-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md","plugins/soleur/skills/unrelated/SKILL.md"]}
JSON
inject_dispatch_id run-t14 a "$SUITE_TMP/receipt-t14.json"
run_cli "$SUITE_TMP/t14rec.out" "$SUITE_TMP/t14rec.rc" record-receipt --run run-t14 --node a --receipt "$SUITE_TMP/receipt-t14.json" --postmerge-artifact "$SUITE_TMP/postmerge-t14.json" --pr 14
assert_eq "0" "$(cat "$SUITE_TMP/t14rec.rc")" "scope-breach receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t14rec.out")" '"state":"failed-permanent"' "scope breach blocks completion"
assert_contains "$(cat "$SUITE_TMP/t14rec.out")" 'plugins/soleur/skills/unrelated/SKILL.md' "scope breach names violating path"
assert_contains "$(cat "$STATE/run-t14/journal.json")" '"state":"skipped-blocked"' "scope breach propagates permanent failure to dependent"


echo "=== T15: write-issues creates immutable correlated blocked/holding child issues once ==="
cat > "$SUITE_TMP/reconcile-empty.json" <<'JSON'
{"schema_version":1,"issues":[],"pull_requests":[],"branches":[],"worktrees":[]}
JSON
cat > "$SUITE_TMP/mock-gh-create" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_LOG"
if [[ "$1" == "issue" && "$2" == "create" ]]; then
  case "$*" in
    *"Ship x"*) printf 'https://github.com/example/repo/issues/801\n' ;;
    *"Ship y"*) printf 'https://github.com/example/repo/issues/802\n' ;;
    *) printf 'https://github.com/example/repo/issues/899\n' ;;
  esac
fi
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh-create"
run_cli "$SUITE_TMP/t15a.out" "$SUITE_TMP/t15a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t15 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t15a.rc")" "run-t15 approval succeeds"
: > "$SUITE_TMP/gh-create.log"
MOCK_GH_LOG="$SUITE_TMP/gh-create.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" run_cli "$SUITE_TMP/t15r.out" "$SUITE_TMP/t15r.rc" run --graph "$SUITE_TMP/independent.json" --run run-t15 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json"
assert_eq "0" "$(cat "$SUITE_TMP/t15r.rc")" "write-issues run succeeds"
assert_contains "$(cat "$SUITE_TMP/gh-create.log")" 'issue create' "write-issues invokes gh issue create"
assert_contains "$(cat "$SUITE_TMP/gh-create.log")" 'orchestration_state: blocked-holding' "child issue carries blocked/holding state"
assert_contains "$(cat "$SUITE_TMP/gh-create.log")" 'graph sha256:' "child issue carries graph correlation"
assert_contains "$(cat "$SUITE_TMP/gh-create.log")" 'parent design:' "child issue links back to the parent design"
assert_contains "$(cat "$SUITE_TMP/gh-create.log")" 'parent issue: issue-12528' "child issue links back to the parent issue without collision-token syntax"
assert_contains "$(cat "$STATE/run-t15/journal.json")" '"design_sha256"' "journal records the approved design hash"
assert_contains "$(cat "$STATE/run-t15/journal.json")" 'https://github.com/example/repo/issues/801' "journal records immutable child issue x"
CREATE_COUNT=$(grep -c 'issue create' "$SUITE_TMP/gh-create.log" || true)
assert_eq "2" "$CREATE_COUNT" "exactly one issue per independent feature"
MOCK_GH_LOG="$SUITE_TMP/gh-create.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" run_cli "$SUITE_TMP/t15r2.out" "$SUITE_TMP/t15r2.rc" run --graph "$SUITE_TMP/independent.json" --run run-t15 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json"
assert_eq "0" "$(cat "$SUITE_TMP/t15r2.rc")" "write-issues resume succeeds"
CREATE_COUNT_AFTER=$(grep -c 'issue create' "$SUITE_TMP/gh-create.log" || true)
assert_eq "2" "$CREATE_COUNT_AFTER" "resume does not duplicate immutable child issues"


echo "=== T18: partial issue-write failure preserves the first immutable child issue in the journal ==="
cat > "$SUITE_TMP/mock-gh-partial" <<'SH'
#!/usr/bin/env bash
printf '%s
' "$*" >> "$MOCK_GH_LOG"
if [[ "$1" == "issue" && "$2" == "create" ]]; then
  case "$*" in
    *"Ship x"*) printf 'https://github.com/example/repo/issues/901
'; exit 0 ;;
    *) echo 'simulated second issue-write failure' >&2; exit 1 ;;
  esac
fi
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh-partial"
python3 - <<'PY18' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t18.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='0'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY18
run_cli "$SUITE_TMP/t18a.out" "$SUITE_TMP/t18a.rc" approve --graph "$SUITE_TMP/independent-t18.json" --run run-t18 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t18a.rc")" "run-t18 approval succeeds"
: > "$SUITE_TMP/gh-partial.log"
set +e
MOCK_GH_LOG="$SUITE_TMP/gh-partial.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-partial" run_cli "$SUITE_TMP/t18r.out" "$SUITE_TMP/t18r.rc" run --graph "$SUITE_TMP/independent-t18.json" --run run-t18 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json"
set -e
if [[ "$(cat "$SUITE_TMP/t18r.rc")" != "0" ]]; then
  echo "  PASS: partial issue-write failure exits nonzero"
  PASS=$((PASS + 1))
else
  echo "  FAIL: partial issue-write failure exits nonzero"
  FAIL=$((FAIL + 1))
fi
assert_contains "$(cat "$STATE/run-t18/journal.json")" 'https://github.com/example/repo/issues/901' "first successful child issue is journaled before the later write failure"
assert_contains "$(cat "$STATE/run-t18/journal.json")" 'issue_creation_uncertain' "ambiguous issue-write uncertainty is journaled"
: > "$SUITE_TMP/gh-partial.log"
set +e
MOCK_GH_LOG="$SUITE_TMP/gh-partial.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-partial" run_cli "$SUITE_TMP/t18blocked.out" "$SUITE_TMP/t18blocked.rc" run --graph "$SUITE_TMP/independent-t18.json" --run run-t18 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json"
set -e
if [[ "$(cat "$SUITE_TMP/t18blocked.rc")" != "0" ]]; then
  echo "  PASS: unresolved ambiguous issue-write recovery fails closed"
  PASS=$((PASS + 1))
else
  echo "  FAIL: unresolved ambiguous issue-write recovery fails closed"
  FAIL=$((FAIL + 1))
fi
assert_contains "$(cat "$SUITE_TMP/t18blocked.out")" 'ambiguous-issue-creation' "unresolved ambiguous issue-write recovery is classified"
if grep -q 'issue create' "$SUITE_TMP/gh-partial.log"; then
  echo "  FAIL: unresolved ambiguous issue-write recovery recreated a child issue"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: unresolved ambiguous issue-write recovery does not recreate a child issue"
  PASS=$((PASS + 1))
fi
node "$CLI" preview --graph "$SUITE_TMP/independent-t18.json" --run run-t18 >"$SUITE_TMP/t18-preview.json"
python3 - <<'PY18ADOPT' "$SUITE_TMP/t18-preview.json" "$SUITE_TMP/reconcile-adopt-t18.json"
import json,sys
preview=json.load(open(sys.argv[1]))
write=next(item for item in preview['public_writes'] if item['node_id']=='y')
issue={'number':902,'title':write['title'],'body':write['body'],'url':'https://github.com/example/repo/issues/902','state':'OPEN'}
json.dump({'schema_version':1,'issues':[issue],'pull_requests':[],'branches':[],'worktrees':[]},open(sys.argv[2],'w'))
PY18ADOPT
MOCK_GH_LOG="$SUITE_TMP/gh-partial.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-partial" run_cli "$SUITE_TMP/t18adopt.out" "$SUITE_TMP/t18adopt.rc" run --graph "$SUITE_TMP/independent-t18.json" --run run-t18 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-adopt-t18.json"
assert_eq "0" "$(cat "$SUITE_TMP/t18adopt.rc")" "exact-key adoption resolves ambiguous issue-write recovery"
assert_contains "$(cat "$STATE/run-t18/journal.json")" 'https://github.com/example/repo/issues/902' "exact ambiguous issue write is adopted"
python3 - <<'PY18RESOLVED' "$STATE/run-t18/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['y']
assert 'issue_creation_uncertain' not in node, node.get('issue_creation_uncertain')
events=[event['event'] for event in journal['reconciliation_events'] if event.get('node_id')=='y']
assert 'ambiguous-issue-write-resolved' in events, events
PY18RESOLVED


echo "=== T16: secret-bearing child evidence is fail-closed even when status says pass ==="
run_cli "$SUITE_TMP/t16a.out" "$SUITE_TMP/t16a.rc" approve --graph "$FIXTURES/valid.json" --run run-t16 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t16a.rc")" "run-t16 approval succeeds"
run_cli "$SUITE_TMP/t16r.out" "$SUITE_TMP/t16r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t16
assert_eq "0" "$(cat "$SUITE_TMP/t16r.rc")" "run-t16 dispatch succeeds"
ack_offered run-t16 "$SUITE_TMP/t16r.out" t16
cat > "$SUITE_TMP/receipt-t16.json" <<'JSON'
{"schema_version":1,"run_id":"run-t16","node_id":"a","branch":"feat-orc-run-t16-a","pr":16,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
secret_note="ghp_"abcdefghijklmnopqrstuvwxyz123456
cat > "$SUITE_TMP/postmerge-t16.json" <<JSON
{"schema_version":1,"pr":16,"branch":"feat-orc-run-t16-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"],"note":"${secret_note}"}
JSON
inject_dispatch_id run-t16 a "$SUITE_TMP/receipt-t16.json"
run_cli "$SUITE_TMP/t16rec.out" "$SUITE_TMP/t16rec.rc" record-receipt --run run-t16 --node a --receipt "$SUITE_TMP/receipt-t16.json" --postmerge-artifact "$SUITE_TMP/postmerge-t16.json" --pr 16
assert_eq "0" "$(cat "$SUITE_TMP/t16rec.rc")" "secret-bearing receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t16rec.out")" '"state":"unaccounted"' "secret-bearing evidence blocks completion"
assert_contains "$(cat "$SUITE_TMP/t16rec.out")" 'secret-bearing-evidence' "secret-bearing evidence is named"


echo "=== T17: stale lock bytes do not weaken the no-delete flock primitive ==="
run_cli "$SUITE_TMP/t17a.out" "$SUITE_TMP/t17a.rc" approve --graph "$FIXTURES/valid.json" --run run-t17 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t17a.rc")" "run-t17 approval succeeds"
mkdir -p "$STATE/run-t17"
printf '99999999\n' > "$STATE/run-t17/lock"
run_cli "$SUITE_TMP/t17s.out" "$SUITE_TMP/t17s.rc" status --run run-t17 --json
assert_eq "0" "$(cat "$SUITE_TMP/t17s.rc")" "stale lock bytes do not block flock acquisition"
assert_contains "$(cat "$SUITE_TMP/t17s.out")" '"kind":"status"' "status succeeds without deleting the lock file"


echo "=== T19: orchestrated one-shot contract wires pre-merge scope containment and parent recheck data ==="
ONESHOT_SKILL="$REPO_ROOT/plugins/soleur/skills/one-shot/SKILL.md"
assert_contains "$(cat "$ONESHOT_SKILL")" 'Any out-of-scope path is a hard pre-merge stop' "one-shot requires pre-merge scope containment"
assert_contains "$(cat "$ONESHOT_SKILL")" 'scope-containment-violation' "one-shot names the scope-violation failure class"
assert_contains "$(cat "$ONESHOT_SKILL")" 'changed_paths' "one-shot requires postmerge changed-path evidence for parent recheck"
assert_contains "$(cat "$ONESHOT_SKILL")" 'orchestrator_postmerge_path' "one-shot names the exact orchestrated-child postmerge metadata key"
assert_contains "$(cat "$ONESHOT_SKILL")" 'verify-orchestrated-scope.mjs' "one-shot invokes the deterministic pre-merge scope verifier"
cat > "$SUITE_TMP/orchestrated-child.json" <<'JSON'
{"schema_version":1,"orchestrator_run_id":"run-test","orchestrator_node_id":"x","orchestrator_dispatch_id":"fixture-dispatch","orchestrator_envelope_sha256":"abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789","orchestrator_graph_hash":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","orchestrator_branch":"feat-test-x","orchestrator_file_hints":["x/"],"orchestrator_exclusions":[]}
JSON
printf 'x/mock.txt
' > "$SUITE_TMP/scope-pass-paths"
FEATURE_ORCHESTRATOR_SCOPE_FIXTURE=1 node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/verify-orchestrated-scope.mjs" --metadata-file "$SUITE_TMP/orchestrated-child.json" --fixture-paths-file "$SUITE_TMP/scope-pass-paths" >"$SUITE_TMP/scope-pass.out" 2>&1
assert_eq "0" "$?" "deterministic scope verifier accepts an in-scope child diff"
printf 'unrelated/mock.txt
' > "$SUITE_TMP/scope-fail-paths"
set +e
FEATURE_ORCHESTRATOR_SCOPE_FIXTURE=1 node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/verify-orchestrated-scope.mjs" --metadata-file "$SUITE_TMP/orchestrated-child.json" --fixture-paths-file "$SUITE_TMP/scope-fail-paths" >"$SUITE_TMP/scope-fail.out" 2>&1
scope_fail_rc=$?
set -e
assert_eq "1" "$scope_fail_rc" "deterministic scope verifier rejects an out-of-scope child diff"
assert_contains "$(cat "$SUITE_TMP/scope-fail.out")" 'unrelated/mock.txt' "deterministic scope verifier names the violating path"
assert_contains "$(cat "$REPO_ROOT/plugins/soleur/skills/postmerge/SKILL.md")" '"changed_paths"' "postmerge verification schema carries final merged diff paths"
: > "$SUITE_TMP/scope-empty-paths"
set +e
FEATURE_ORCHESTRATOR_SCOPE_FIXTURE=1 node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/verify-orchestrated-scope.mjs" --metadata-file "$SUITE_TMP/orchestrated-child.json" --fixture-paths-file "$SUITE_TMP/scope-empty-paths" >"$SUITE_TMP/scope-empty.out" 2>&1
scope_empty_rc=$?
set -e
assert_eq "2" "$scope_empty_rc" "empty changed-path evidence fails closed"
node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/classify-orchestrated-artifact.mjs" --expected-run run-x --expected-node a --expected-graph 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef --approved-sibling-set-json '["a","b"]' --artifact-run run-x --artifact-node b --artifact-graph 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef >"$SUITE_TMP/classify-sibling.out" 2>&1
assert_eq "0" "$?" "orchestrated sibling classifier accepts exact sibling correlation"
set +e
node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/classify-orchestrated-artifact.mjs" --expected-run run-x --expected-node a --expected-graph 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef --approved-sibling-set-json '["a","b"]' --artifact-run run-other --artifact-node b --artifact-graph 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef >"$SUITE_TMP/classify-foreign.out" 2>&1
classify_foreign_rc=$?
set -e
assert_eq "1" "$classify_foreign_rc" "orchestrated sibling classifier rejects foreign run correlation"
envelope_files=("$STATE"/run-t8/dispatches/x-*.json)
envelope_file=${envelope_files[0]}
envelope_hash=$(sha256sum "$envelope_file" | awk '{print $1}')
node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$envelope_file" --expected-sha256 "$envelope_hash" --controller "$CLI" --harness print-command >"$SUITE_TMP/adapter-plan.out" 2>&1
assert_eq "0" "$?" "dispatch adapter validates exact envelope bytes in print-command mode"
assert_contains "$(cat "$SUITE_TMP/adapter-plan.out")" '"kind":"dispatch-adapter-plan"' "dispatch adapter emits machine-readable invocation plan"
assert_contains "$(cat "$SUITE_TMP/adapter-plan.out")" '--orchestrator-adapter-env-contract soleur-orchestrator-env-v1' "dispatch adapter uses the whitespace-safe environment contract"
assert_contains "$(cat "$SUITE_TMP/adapter-plan.out")" '"control_file"' "dispatch adapter plan names the byte-exact control file"
assert_contains "$(cat "$SUITE_TMP/adapter-plan.out")" '--verbose' "dispatch adapter uses the stream-json verbose contract"
assert_contains "$(cat "$SUITE_TMP/adapter-plan.out")" '"envelope_sha256"' "dispatch adapter plan carries the expected envelope hash for the child environment"
assert_contains "$(cat "$SUITE_TMP/adapter-plan.out")" '"ingestion_file"' "dispatch adapter requires positive one-shot ingestion proof"


echo "=== T19b: PATH-stubbed Claude adapter observes session evidence and acks before completion ==="
run_cli "$SUITE_TMP/t19ba.out" "$SUITE_TMP/t19ba.rc" approve --graph "$FIXTURES/valid.json" --run run-t19b --yes
assert_eq "0" "$(cat "$SUITE_TMP/t19ba.rc")" "run-t19b approval succeeds"
run_cli "$SUITE_TMP/t19br.out" "$SUITE_TMP/t19br.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t19b
assert_eq "0" "$(cat "$SUITE_TMP/t19br.rc")" "run-t19b offer succeeds"
t19b_dispatch_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_id"])' "$STATE/run-t19b/journal.json")
t19b_envelope_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t19b/journal.json")
t19b_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t19b/journal.json")
mkdir -p "$SUITE_TMP/t19b-bin"
cat > "$SUITE_TMP/t19b-bin/claude" <<'SH'
#!/usr/bin/env bash
session=""
verbose=0
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--session-id" ]]; then session="$2"; shift 2;
  elif [[ "$1" == "--verbose" ]]; then verbose=1; shift;
  else shift; fi
done
[[ "$verbose" == 1 ]] || exit 42
printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$session"
if [[ -n "${SOLEUR_ORCHESTRATOR_INGESTION_PATH:-}" ]]; then
  python3 - <<'PYEOF' "$SOLEUR_ORCHESTRATOR_ENVELOPE_FILE" "$SOLEUR_ORCHESTRATOR_INGESTION_PATH" "$SOLEUR_ORCHESTRATOR_ADAPTER_SESSION"
import json,hashlib,os,sys
envelope_file,ingestion_file,session=sys.argv[1:4]
raw=open(envelope_file,'rb').read()
envelope=json.loads(raw)
digest=hashlib.sha256(raw).hexdigest()
assert os.environ.get('SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256') == digest, 'missing or mismatched envelope sha256 environment contract'
proof={"schema_version":1,"kind":"orchestrated-child-ingestion","run_id":envelope["run_id"],"node_id":envelope["node_id"],"dispatch_id":envelope["dispatch_id"],"envelope_sha256":digest,"adapter_session":session,"started_at":"2026-11-28T00:00:00Z"}
open(ingestion_file,'w').write(json.dumps(proof)+'\n')
PYEOF
fi
sleep 2
SH
chmod +x "$SUITE_TMP/t19b-bin/claude"
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 PATH="$SUITE_TMP/t19b-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t19b_envelope" --expected-sha256 "$t19b_envelope_hash" --controller "$CLI" --harness claude-code >"$SUITE_TMP/t19b-adapter.out" 2>&1
assert_eq "0" "$?" "PATH-stubbed Claude adapter exits successfully"
assert_contains "$(cat "$SUITE_TMP/t19b-adapter.out")" '"kind":"dispatch-adapter-acceptance"' "adapter emits machine-readable acceptance"
assert_contains "$(cat "$STATE/run-t19b/journal.json")" '"state":"active"' "adapter acknowledgement transitions the node active"
assert_contains "$(cat "$STATE/run-t19b/journal.json")" "$t19b_dispatch_id" "adapter acknowledgement preserves the exact dispatch id"
assert_contains "$(cat "$t19b_envelope.claude-stream.jsonl")" '"session_id"' "adapter records Claude stream evidence for audit"

echo "=== T20: default state root is shared across invoking working directories ==="
T20_RUN="run-t20-$$"
T20_REPO="$SUITE_TMP/t20repo"
git init -q "$T20_REPO"
mkdir -p "$T20_REPO/nested"
(
  cd "$T20_REPO/nested"
  node "$CLI" approve --graph "$FIXTURES/valid.json" --run "$T20_RUN" --yes >"$SUITE_TMP/t20a.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t20a.rc"
)
assert_eq "0" "$(cat "$SUITE_TMP/t20a.rc")" "approval from a nested working directory succeeds"
set +e
(
  cd "$T20_REPO"
  node "$CLI" status --run "$T20_RUN" --json >"$SUITE_TMP/t20s.out" 2>&1
)
printf '%s' "$?" >"$SUITE_TMP/t20s.rc"
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t20s.rc")" "status from repository root reads the same run"
assert_contains "$(cat "$SUITE_TMP/t20s.out")" '"kind":"status"' "shared default state root preserves the journal across cwd"


echo "=== T21: explicit resume clears stop-scheduling exactly once operator intent is supplied ==="
run_cli "$SUITE_TMP/t21a.out" "$SUITE_TMP/t21a.rc" approve --graph "$FIXTURES/valid.json" --run run-t21 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t21a.rc")" "run-t21 approval succeeds"
run_cli "$SUITE_TMP/t21stop.out" "$SUITE_TMP/t21stop.rc" stop-scheduling --run run-t21
assert_eq "0" "$(cat "$SUITE_TMP/t21stop.rc")" "run-t21 stop succeeds"
run_cli "$SUITE_TMP/t21hold.out" "$SUITE_TMP/t21hold.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t21
assert_eq "0" "$(cat "$SUITE_TMP/t21hold.rc")" "stopped run remains held without explicit resume"
assert_contains "$(cat "$SUITE_TMP/t21hold.out")" '"stop_requested":true' "plain run does not clear stop-scheduling"
run_cli "$SUITE_TMP/t21resume.out" "$SUITE_TMP/t21resume.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t21 --resume
assert_eq "0" "$(cat "$SUITE_TMP/t21resume.rc")" "explicit resume succeeds"
assert_contains "$(cat "$SUITE_TMP/t21resume.out")" '"node_id":"a"' "explicit resume emits the held ready child"
assert_contains "$(cat "$STATE/run-t21/journal.json")" '"stop_requested":false' "explicit resume clears the stop latch"


echo "=== T22: approved graph bytes are durable and post-approval source mutation cannot rewrite run semantics ==="
cp "$FIXTURES/valid.json" "$SUITE_TMP/graph-t22.json"
run_cli "$SUITE_TMP/t22a.out" "$SUITE_TMP/t22a.rc" approve --graph "$SUITE_TMP/graph-t22.json" --run run-t22 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t22a.rc")" "run-t22 approval succeeds"
assert_file_exists "$STATE/run-t22/approved-graph.json" "approval stores canonical graph bytes durably"
python3 - <<'PY22' "$SUITE_TMP/graph-t22.json"
import json,sys
path=sys.argv[1]
g=json.load(open(path))
g['nodes'][1]['depends_on']=[]
json.dump(g,open(path,'w'))
PY22
run_cli "$SUITE_TMP/t22s.out" "$SUITE_TMP/t22s.rc" status --run run-t22 --json
assert_eq "0" "$(cat "$SUITE_TMP/t22s.rc")" "status uses the approved graph artifact after source mutation"
assert_contains "$(cat "$SUITE_TMP/t22s.out")" 'waiting-on:a' "post-approval source mutation cannot remove the approved dependency edge"
rm "$SUITE_TMP/graph-t22.json"
run_cli "$SUITE_TMP/t22d.out" "$SUITE_TMP/t22d.rc" status --run run-t22 --json
assert_eq "0" "$(cat "$SUITE_TMP/t22d.rc")" "status remains available after the source graph file disappears"


echo "=== T23: scope escalation from unaccounted to failed-permanent releases the active scheduler slot ==="
run_cli "$SUITE_TMP/t23a.out" "$SUITE_TMP/t23a.rc" approve --graph "$FIXTURES/valid.json" --run run-t23 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t23a.rc")" "run-t23 approval succeeds"
run_cli "$SUITE_TMP/t23r.out" "$SUITE_TMP/t23r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t23
assert_eq "0" "$(cat "$SUITE_TMP/t23r.rc")" "run-t23 dispatch succeeds"
ack_offered run-t23 "$SUITE_TMP/t23r.out" t23
cat > "$SUITE_TMP/receipt-t23.json" <<'JSON'
{"schema_version":1,"run_id":"run-t23","node_id":"a","branch":"feat-orc-run-t23-a","pr":23,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"unaccounted","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t23.json" <<'JSON'
{"schema_version":1,"pr":23,"branch":"feat-orc-run-t23-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/unrelated/SKILL.md"]}
JSON
inject_dispatch_id run-t23 a "$SUITE_TMP/receipt-t23.json"
run_cli "$SUITE_TMP/t23rec.out" "$SUITE_TMP/t23rec.rc" record-receipt --run run-t23 --node a --receipt "$SUITE_TMP/receipt-t23.json" --postmerge-artifact "$SUITE_TMP/postmerge-t23.json" --pr 23
assert_eq "0" "$(cat "$SUITE_TMP/t23rec.rc")" "run-t23 receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t23rec.out")" '"state":"failed-permanent"' "scope breach escalates the negative receipt to permanent failure"
assert_contains "$(cat "$STATE/run-t23/journal.json")" '"active_slots_reserved":0' "scope-escalated permanent failure releases the scheduler slot"


echo "=== T24: reusing a run id cannot overwrite durable approval or dispatch state ==="
run_cli "$SUITE_TMP/t24a.out" "$SUITE_TMP/t24a.rc" approve --graph "$FIXTURES/valid.json" --run run-t24 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t24a.rc")" "run-t24 approval succeeds"
run_cli "$SUITE_TMP/t24r.out" "$SUITE_TMP/t24r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t24
assert_eq "0" "$(cat "$SUITE_TMP/t24r.rc")" "run-t24 dispatch succeeds"
run_cli "$SUITE_TMP/t24re.out" "$SUITE_TMP/t24re.rc" approve --graph "$FIXTURES/valid.json" --run run-t24 --yes
if [[ "$(cat "$SUITE_TMP/t24re.rc")" != "0" ]]; then
  echo "  PASS: reapproval with a reused run id refuses to overwrite state"
  PASS=$((PASS + 1))
else
  echo "  FAIL: reapproval with a reused run id refuses to overwrite state"
  FAIL=$((FAIL + 1))
fi
assert_contains "$(cat "$SUITE_TMP/t24re.out")" 'run-id-collision' "run-id reuse is classified explicitly"
assert_contains "$(cat "$STATE/run-t24/journal.json")" '"attempts":1' "existing dispatch journal survives refused reapproval"


echo "=== T25: same-branch PR ambiguity is a foreign collision while exact PR correlation is adoptable ==="
run_cli "$SUITE_TMP/t25a.out" "$SUITE_TMP/t25a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t25 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t25a.rc")" "run-t25 approval succeeds"
T25_HASH=$(python3 - <<'PY25' "$STATE/run-t25/approval.json"
import json,sys
print(json.load(open(sys.argv[1]))['graph_hash'])
PY25
)
cat > "$SUITE_TMP/reconcile-t25.json" <<JSON
{"schema_version":1,"issues":[],"pull_requests":[
{"number":751,"branch":"feat-orc-run-t25-x","run_id":"run-t25","node_id":"x","graph_hash":"${T25_HASH}","state":"OPEN","url":"https://github.com/example/repo/pull/751"},
{"number":752,"branch":"feat-orc-run-t25-x","state":"OPEN","url":"https://github.com/example/repo/pull/752"}
],"worktrees":[]}
JSON
run_cli "$SUITE_TMP/t25r.out" "$SUITE_TMP/t25r.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t25 --reconcile-fixture "$SUITE_TMP/reconcile-t25.json"
assert_eq "0" "$(cat "$SUITE_TMP/t25r.rc")" "run-t25 reconciliation succeeds"
assert_contains "$(cat "$STATE/run-t25/journal.json")" '"foreign_collision":true' "uncorrelated same-branch PR makes ownership ambiguous"
python3 - <<'PY25' "$SUITE_TMP/reconcile-t25.json"
import json,sys
p=sys.argv[1]
f=json.load(open(p))
f['pull_requests']=f['pull_requests'][:1]
json.dump(f,open(p,'w'))
PY25
run_cli "$SUITE_TMP/t25exact.out" "$SUITE_TMP/t25exact.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t25exact --yes
assert_eq "0" "$(cat "$SUITE_TMP/t25exact.rc")" "run-t25exact approval succeeds"
python3 - <<'PY25' "$SUITE_TMP/reconcile-t25.json" "$STATE/run-t25exact/approval.json"
import json,sys
p,ap=sys.argv[1:]
f=json.load(open(p))
h=json.load(open(ap))['graph_hash']
for pr in f['pull_requests']:
    pr['branch']='feat-orc-run-t25exact-x'
    pr['run_id']='run-t25exact'
    pr['graph_hash']=h
json.dump(f,open(p,'w'))
PY25
run_cli "$SUITE_TMP/t25er.out" "$SUITE_TMP/t25er.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t25exact --reconcile-fixture "$SUITE_TMP/reconcile-t25.json"
assert_eq "0" "$(cat "$SUITE_TMP/t25er.rc")" "exactly correlated PR reconciliation succeeds"
assert_contains "$(cat "$STATE/run-t25exact/journal.json")" 'https://github.com/example/repo/pull/751' "exactly correlated PR is adopted"
assert_contains "$(cat "$STATE/run-t25exact/journal.json")" 'existing-pr-without-terminal-evidence' "adopted PR without terminal evidence is unaccounted rather than redispatched"
if python3 - <<'PY25' "$SUITE_TMP/t25er.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
raise SystemExit(0 if any(e.get('node_id')=='x' for e in payload.get('dispatch_envelopes',[])) else 1)
PY25
then
  echo "  FAIL: adopted PR child x was redispatched"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: adopted PR child x is not redispatched"
  PASS=$((PASS + 1))
fi
if python3 - <<'PY25' "$STATE/run-t25exact/journal.json"
import json,sys
j=json.load(open(sys.argv[1]))
raise SystemExit(0 if j['nodes']['x']['foreign_collision'] is False else 1)
PY25
then
  echo "  PASS: exactly correlated PR is not misclassified as foreign"
  PASS=$((PASS + 1))
else
  echo "  FAIL: exactly correlated PR is not misclassified as foreign"
  FAIL=$((FAIL + 1))
fi


echo "=== T26: approved concurrency is immutable and a budget-capped child pauses scheduling until explicit resume ==="
run_cli "$SUITE_TMP/t26a.out" "$SUITE_TMP/t26a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t26 --yes --max-concurrency 1
assert_eq "0" "$(cat "$SUITE_TMP/t26a.rc")" "run-t26 approval succeeds"
run_cli "$SUITE_TMP/t26r.out" "$SUITE_TMP/t26r.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t26 --max-concurrency 3
assert_eq "0" "$(cat "$SUITE_TMP/t26r.rc")" "run-t26 first dispatch succeeds"
ack_offered run-t26 "$SUITE_TMP/t26r.out" t26
if grep -q '"node_id":"y"' "$SUITE_TMP/t26r.out"; then
  echo "  FAIL: runtime max-concurrency overrode approved concurrency 1"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: runtime max-concurrency cannot widen the approved concurrency envelope"
  PASS=$((PASS + 1))
fi
cat > "$SUITE_TMP/receipt-t26.json" <<'JSON'
{"schema_version":1,"run_id":"run-t26","node_id":"x","branch":"feat-orc-run-t26-x","pr":26,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"paused-budget-capped","finished_at":"2026-11-28T00:00:00Z"}
JSON
inject_dispatch_id run-t26 x "$SUITE_TMP/receipt-t26.json"
run_cli "$SUITE_TMP/t26rec.out" "$SUITE_TMP/t26rec.rc" record-receipt --run run-t26 --node x --receipt "$SUITE_TMP/receipt-t26.json" --pr 26
assert_eq "0" "$(cat "$SUITE_TMP/t26rec.rc")" "budget-capped receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t26rec.out")" '"state":"paused-budget-capped"' "correlated budget-capped receipt preserves its classified state"
run_cli "$SUITE_TMP/t26hold.out" "$SUITE_TMP/t26hold.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t26
assert_eq "0" "$(cat "$SUITE_TMP/t26hold.rc")" "budget-capped parent run remains controlled"
assert_contains "$(cat "$SUITE_TMP/t26hold.out")" '"budget_capped":true' "budget-capped child pauses parent scheduling"
assert_contains "$(cat "$SUITE_TMP/t26hold.out")" '"resume_command"' "budget-capped pause emits a resume artifact"
if grep -q '"node_id":"y"' "$SUITE_TMP/t26hold.out"; then
  echo "  FAIL: parent dispatched independent work while budget-capped without explicit resume"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: parent does not dispatch independent work while budget-capped without explicit resume"
  PASS=$((PASS + 1))
fi
run_cli "$SUITE_TMP/t26resume.out" "$SUITE_TMP/t26resume.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t26 --resume
assert_eq "0" "$(cat "$SUITE_TMP/t26resume.rc")" "explicit budget resume succeeds"
if grep -q '"node_id":"y"' "$SUITE_TMP/t26resume.out"; then
  echo "  FAIL: parent dispatched independent work while the paused child still reserves its approved slot"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: explicit resume keeps the paused child slot reserved and does not exceed approved concurrency"
  PASS=$((PASS + 1))
fi


echo "=== T27: production run reconciles live state by default and fails closed when that transport is absent ==="
run_cli "$SUITE_TMP/t27a.out" "$SUITE_TMP/t27a.rc" approve --graph "$FIXTURES/valid.json" --run run-t27 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t27a.rc")" "run-t27 approval succeeds"
mkdir -p "$SUITE_TMP/live-repo"
git -C "$SUITE_TMP/live-repo" init -q
cat > "$SUITE_TMP/mock-gh-live" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_LOG"
if [[ "${1:-}" == "api" && "${2:-}" == "repos/:owner/:repo" ]]; then
  echo '{"full_name":"example/repo","default_branch":"main"}'
elif [[ "${1:-}" == "api" && "${2:-}" == search/issues* ]]; then
  echo '[{"total_count":0,"incomplete_results":false,"items":[]}]'
elif [[ "${1:-}" == pr && "${2:-}" == list ]]; then
  echo '[]'
else
  echo 'unexpected gh invocation' >&2
  exit 1
fi
SH
chmod +x "$SUITE_TMP/mock-gh-live"
: > "$SUITE_TMP/gh-live.log"
set +e
(
  cd "$SUITE_TMP/live-repo" || exit 99
  MOCK_GH_LOG="$SUITE_TMP/gh-live.log" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-live" node "$CLI" run --graph "$FIXTURES/valid.json" --run run-t27 >"$SUITE_TMP/t27r.out" 2>&1
)
t27rc=$?
set -e
if [[ "$t27rc" != "0" ]]; then
  echo "  PASS: production run fails closed when live reconciliation transport is absent"
  PASS=$((PASS + 1))
else
  echo "  FAIL: production run dispatched without live reconciliation"
  FAIL=$((FAIL + 1))
fi
assert_contains "$(cat "$SUITE_TMP/t27r.out")" 'reconciliation-transport-failure' "live reconciliation failure is classified"
assert_contains "$(cat "$SUITE_TMP/gh-live.log")" 'api search/issues' "default production run attempts live issue reconciliation"
if grep -q '"dispatch_envelopes":\[{' "$SUITE_TMP/t27r.out"; then
  echo "  FAIL: transport failure still emitted a dispatch envelope"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: transport failure emits no dispatch envelope"
  PASS=$((PASS + 1))
fi

mkdir -p "$SUITE_TMP/live-remote.git" "$SUITE_TMP/live-repo-with-origin"
git init -q --bare "$SUITE_TMP/live-remote.git"
git -C "$SUITE_TMP/live-repo-with-origin" init -q
git -C "$SUITE_TMP/live-repo-with-origin" remote add origin "$SUITE_TMP/live-remote.git"
: > "$SUITE_TMP/gh-live.log"
set +e
(
  cd "$SUITE_TMP/live-repo-with-origin" || exit 99
  MOCK_GH_LOG="$SUITE_TMP/gh-live.log" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-live" node "$CLI" run --graph "$FIXTURES/valid.json" --run run-t27 >"$SUITE_TMP/t27missing.out" 2>&1
)
t27missingrc=$?
set -e
assert_eq "1" "$t27missingrc" "successful live reconciliation refuses production dispatch without immutable child issues"
assert_contains "$(cat "$SUITE_TMP/t27missing.out")" 'missing-child-issue' "missing immutable child issue is classified before dispatch"
assert_contains "$(cat "$SUITE_TMP/gh-live.log")" 'api search/issues' "successful production path performs live issue reconciliation"
if grep -q '"dispatch_envelopes":\[{' "$SUITE_TMP/t27missing.out"; then
  echo "  FAIL: missing child issue still emitted a dispatch envelope"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: missing child issue emits no dispatch envelope"
  PASS=$((PASS + 1))
fi


echo "=== T28: production same-design invocation is rejected instead of duplicating fan-out ==="
run_cli_state "$SUITE_TMP/state-t28" "$SUITE_TMP/t28seed-a.out" "$SUITE_TMP/t28seed-a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t28-seed --yes
assert_eq "0" "$(cat "$SUITE_TMP/t28seed-a.rc")" "same-design seed approval succeeds"
: > "$SUITE_TMP/gh-t28.log"
MOCK_GH_LOG="$SUITE_TMP/gh-t28.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" run_cli_state "$SUITE_TMP/state-t28" "$SUITE_TMP/t28seed-r.out" "$SUITE_TMP/t28seed-r.rc" run --graph "$SUITE_TMP/independent.json" --run run-t28-seed --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json"
assert_eq "0" "$(cat "$SUITE_TMP/t28seed-r.rc")" "same-design seed dispatch establishes an active claim"
run_cli_state "$SUITE_TMP/state-t28" "$SUITE_TMP/t28a.out" "$SUITE_TMP/t28a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t28 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t28a.rc")" "run-t28 approval succeeds"
: > "$SUITE_TMP/gh-t28.log"
MOCK_GH_LOG="$SUITE_TMP/gh-t28.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" run_cli_state "$SUITE_TMP/state-t28" "$SUITE_TMP/t28r.out" "$SUITE_TMP/t28r.rc" run --graph "$SUITE_TMP/independent.json" --run run-t28 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json"
assert_eq "1" "$(cat "$SUITE_TMP/t28r.rc")" "same-design production run is rejected"
assert_contains "$(cat "$SUITE_TMP/t28r.out")" 'active-design-run-collision' "same-design collision is classified"
if [[ -s "$SUITE_TMP/gh-t28.log" ]]; then
  echo "  FAIL: same-design collision still performed GitHub writes or probes"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: same-design collision performs no GitHub writes or probes"
  PASS=$((PASS + 1))
fi


echo "=== T29: dispatch acknowledgment mismatch fails closed and operator reset permits one retry ==="
run_cli "$SUITE_TMP/t29a.out" "$SUITE_TMP/t29a.rc" approve --graph "$FIXTURES/valid.json" --run run-t29 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t29a.rc")" "run-t29 approval succeeds"
run_cli "$SUITE_TMP/t29r.out" "$SUITE_TMP/t29r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t29
assert_eq "0" "$(cat "$SUITE_TMP/t29r.rc")" "run-t29 first offer succeeds"
assert_contains "$(cat "$STATE/run-t29/journal.json")" '"state":"offered"' "controller journals offered state before harness acceptance"
run_cli "$SUITE_TMP/t29badack.out" "$SUITE_TMP/t29badack.rc" record-dispatch-ack --run run-t29 --node a --dispatch-id bogus --envelope-sha256 bogus --session test-session-bogus --child-pid 4242 --child-pgid 4242 --child-pid-start 12345
assert_eq "1" "$(cat "$SUITE_TMP/t29badack.rc")" "mismatched dispatch acknowledgment fails closed"
run_cli "$SUITE_TMP/t29reset.out" "$SUITE_TMP/t29reset.rc" reset-dispatch --run run-t29 --node a --yes
assert_eq "0" "$(cat "$SUITE_TMP/t29reset.rc")" "operator-gated dispatch reset succeeds"
assert_contains "$(cat "$SUITE_TMP/t29reset.out")" '"state":"pending"' "reset returns the unstarted node to pending"
assert_contains "$(cat "$STATE/run-t29/journal.json")" '"active_slots_reserved":0' "reset releases the unaccepted offered slot"
run_cli "$SUITE_TMP/t29retry.out" "$SUITE_TMP/t29retry.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t29
assert_eq "0" "$(cat "$SUITE_TMP/t29retry.rc")" "post-reset retry run succeeds"
assert_contains "$(cat "$SUITE_TMP/t29retry.out")" '"node_id":"a"' "post-reset retry emits a fresh acknowledged-able envelope"
retry_dispatch_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_id"])' "$STATE/run-t29/journal.json")
retry_envelope_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t29/journal.json")
run_cli "$SUITE_TMP/t29badhash.out" "$SUITE_TMP/t29badhash.rc" record-dispatch-ack --run run-t29 --node a --dispatch-id "$retry_dispatch_id" --envelope-sha256 bogus --session test-session-badhash --child-pid 4242 --child-pgid 4242 --child-pid-start 12345
assert_eq "1" "$(cat "$SUITE_TMP/t29badhash.rc")" "correct dispatch id with wrong envelope hash fails closed"
assert_contains "$(cat "$SUITE_TMP/t29badhash.out")" 'dispatch-envelope-hash-mismatch' "wrong envelope hash takes the hash-mismatch path"
run_cli "$SUITE_TMP/t29begin.out" "$SUITE_TMP/t29begin.rc" begin-dispatch-execution --run run-t29 --node a --dispatch-id "$retry_dispatch_id" --envelope-sha256 "$retry_envelope_hash" --session test-session-t29-retry --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t29begin.rc")" "valid retry execution lease is acquired"
run_cli "$SUITE_TMP/t29ack.out" "$SUITE_TMP/t29ack.rc" record-dispatch-ack --run run-t29 --node a --dispatch-id "$retry_dispatch_id" --envelope-sha256 "$retry_envelope_hash" --session test-session-t29-retry --child-pid 4242 --child-pgid 4242 --child-pid-start 12345
assert_eq "0" "$(cat "$SUITE_TMP/t29ack.rc")" "valid retry dispatch acknowledgment succeeds"
run_cli "$SUITE_TMP/t29exit.out" "$SUITE_TMP/t29exit.rc" record-dispatch-child-exit --run run-t29 --node a --dispatch-id "$retry_dispatch_id" --session test-session-t29-retry --process-group-empty true --exit-code 0
assert_eq "0" "$(cat "$SUITE_TMP/t29exit.rc")" "valid retry child exit is journaled"
assert_contains "$(cat "$STATE/run-t29/journal.json")" '"active_slots_reserved":1' "accepted in-flight dispatch occupies a scheduler slot"
assert_contains "$(cat "$STATE/run-t29/journal.json")" '"approved_dispatch_count":1' "dispatch budget is consumed only by harness acceptance"
cat > "$SUITE_TMP/receipt-t29.json" <<'JSON'
{"schema_version":1,"run_id":"run-t29","node_id":"a","branch":"feat-orc-run-t29-a","pr":29,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t29.json" <<'JSON'
{"schema_version":1,"pr":29,"branch":"feat-orc-run-t29-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
inject_dispatch_id run-t29 a "$SUITE_TMP/receipt-t29.json"
run_cli "$SUITE_TMP/t29rec.out" "$SUITE_TMP/t29rec.rc" record-receipt --run run-t29 --node a --receipt "$SUITE_TMP/receipt-t29.json" --postmerge-artifact "$SUITE_TMP/postmerge-t29.json" --pr 29
assert_eq "0" "$(cat "$SUITE_TMP/t29rec.rc")" "post-reset receipt is recorded"
run_cli "$SUITE_TMP/t29immutable.out" "$SUITE_TMP/t29immutable.rc" record-receipt --run run-t29 --node a --receipt "$SUITE_TMP/receipt-t29.json" --postmerge-artifact "$SUITE_TMP/postmerge-t29.json" --pr 29
assert_eq "0" "$(cat "$SUITE_TMP/t29immutable.rc")" "byte-identical terminal receipt replay is idempotent"
assert_contains "$(cat "$SUITE_TMP/t29immutable.out")" '"idempotent_replay":true' "terminal receipt replay is classified as idempotent"
python3 - <<'PY29' "$SUITE_TMP/receipt-t29.json" "$SUITE_TMP/receipt-t29-contradictory.json"
import json,sys
receipt=json.load(open(sys.argv[1]))
receipt['finished_at']='2026-11-28T00:00:01Z'
json.dump(receipt,open(sys.argv[2],'w'))
PY29
run_cli "$SUITE_TMP/t29contradict.out" "$SUITE_TMP/t29contradict.rc" record-receipt --run run-t29 --node a --receipt "$SUITE_TMP/receipt-t29-contradictory.json" --postmerge-artifact "$SUITE_TMP/postmerge-t29.json" --pr 29
assert_eq "1" "$(cat "$SUITE_TMP/t29contradict.rc")" "contradictory second terminal receipt is refused"
assert_contains "$(cat "$SUITE_TMP/t29contradict.out")" 'terminal-state-immutable' "terminal immutability is classified"
run_cli "$SUITE_TMP/t29b.out" "$SUITE_TMP/t29b.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t29
assert_eq "0" "$(cat "$SUITE_TMP/t29b.rc")" "post-completion scheduling run succeeds"
assert_contains "$(cat "$SUITE_TMP/t29b.out")" '"node_id":"b"' "retry accounting does not starve dependent node dispatch"


echo "=== T30: malformed negative receipts remain unaccounted while exact negative evidence can terminalize ==="
run_cli "$SUITE_TMP/t30a.out" "$SUITE_TMP/t30a.rc" approve --graph "$FIXTURES/valid.json" --run run-t30 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t30a.rc")" "run-t30 approval succeeds"
run_cli "$SUITE_TMP/t30r.out" "$SUITE_TMP/t30r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t30
assert_eq "0" "$(cat "$SUITE_TMP/t30r.rc")" "run-t30 dispatch succeeds"
ack_offered run-t30 "$SUITE_TMP/t30r.out" t30
cat > "$SUITE_TMP/receipt-t30-malformed.json" <<'JSON'
{"schema_version":1,"run_id":"run-t30","node_id":"a","branch":"feat-orc-run-t30-WRONG","terminal_state":"failed-permanent","finished_at":"2026-11-28T00:00:00Z"}
JSON
inject_dispatch_id run-t30 a "$SUITE_TMP/receipt-t30-malformed.json"
run_cli "$SUITE_TMP/t30bad.out" "$SUITE_TMP/t30bad.rc" record-receipt --run run-t30 --node a --receipt "$SUITE_TMP/receipt-t30-malformed.json"
assert_eq "0" "$(cat "$SUITE_TMP/t30bad.rc")" "malformed negative receipt is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t30bad.out")" '"state":"unaccounted"' "malformed negative receipt cannot terminalize as failure"
cat > "$SUITE_TMP/receipt-t30-negative.json" <<'JSON'
{"schema_version":1,"run_id":"run-t30","node_id":"a","branch":"feat-orc-run-t30-a","terminal_state":"failed-permanent","finished_at":"2026-11-28T00:00:00Z"}
JSON
inject_dispatch_id run-t30 a "$SUITE_TMP/receipt-t30-negative.json"
run_cli "$SUITE_TMP/t30missing.out" "$SUITE_TMP/t30missing.rc" record-receipt --run run-t30 --node a --receipt "$SUITE_TMP/receipt-t30-negative.json"
assert_eq "0" "$(cat "$SUITE_TMP/t30missing.rc")" "negative receipt without PR evidence is recorded"
assert_contains "$(cat "$SUITE_TMP/t30missing.out")" '"state":"unaccounted"' "missing PR evidence cannot terminalize as failure"
assert_contains "$(cat "$SUITE_TMP/t30missing.out")" 'missing-pr-number' "missing PR evidence is explicitly classified"
python3 - <<'PY30PR' "$SUITE_TMP/receipt-t30-negative.json"
import json,sys
path=sys.argv[1]
receipt=json.load(open(path))
receipt['pr']=30
json.dump(receipt,open(path,'w'))
PY30PR
run_cli "$SUITE_TMP/t30neg.out" "$SUITE_TMP/t30neg.rc" record-receipt --run run-t30 --node a --receipt "$SUITE_TMP/receipt-t30-negative.json" --pr 30
assert_eq "0" "$(cat "$SUITE_TMP/t30neg.rc")" "independently negative receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t30neg.out")" '"state":"failed-permanent"' "independently negative evidence can terminalize"

echo "=== T31: pre-dispatch negative receipts cannot terminalize through vacuous nonce correlation ==="
run_cli "$SUITE_TMP/t31a.out" "$SUITE_TMP/t31a.rc" approve --graph "$FIXTURES/valid.json" --run run-t31 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t31a.rc")" "run-t31 approval succeeds"
cat > "$SUITE_TMP/receipt-t31.json" <<'JSON'
{"schema_version":1,"run_id":"run-t31","node_id":"a","branch":"feat-orc-run-t31-a","terminal_state":"failed-permanent","finished_at":"2026-11-28T00:00:00Z"}
JSON
run_cli "$SUITE_TMP/t31rec.out" "$SUITE_TMP/t31rec.rc" record-receipt --run run-t31 --node a --receipt "$SUITE_TMP/receipt-t31.json"
assert_eq "0" "$(cat "$SUITE_TMP/t31rec.rc")" "pre-dispatch negative receipt is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t31rec.out")" '"state":"unaccounted"' "pre-dispatch negative receipt cannot terminalize"
if grep -q '"state":"failed-permanent"' "$SUITE_TMP/t31rec.out"; then
  echo "  FAIL: nonce-less pre-dispatch negative evidence terminalized the node"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: nonce-less pre-dispatch negative evidence remains unaccounted"
  PASS=$((PASS + 1))
fi


echo "=== T32: zero-file merged PR evidence is malformed rather than a vacuous scope pass ==="
run_cli "$SUITE_TMP/t32a.out" "$SUITE_TMP/t32a.rc" approve --graph "$FIXTURES/valid.json" --run run-t32 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t32a.rc")" "run-t32 approval succeeds"
run_cli "$SUITE_TMP/t32r.out" "$SUITE_TMP/t32r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t32
assert_eq "0" "$(cat "$SUITE_TMP/t32r.rc")" "run-t32 dispatch succeeds"
ack_offered run-t32 "$SUITE_TMP/t32r.out" t32
cat > "$SUITE_TMP/receipt-t32.json" <<'JSON'
{"schema_version":1,"run_id":"run-t32","node_id":"a","branch":"feat-orc-run-t32-a","pr":31,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t32.json" <<'JSON'
{"schema_version":1,"pr":31,"branch":"feat-orc-run-t32-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":[]}
JSON
inject_dispatch_id run-t32 a "$SUITE_TMP/receipt-t32.json"
run_cli "$SUITE_TMP/t32rec.out" "$SUITE_TMP/t32rec.rc" record-receipt --run run-t32 --node a --receipt "$SUITE_TMP/receipt-t32.json" --postmerge-artifact "$SUITE_TMP/postmerge-t32.json" --pr 31
assert_eq "0" "$(cat "$SUITE_TMP/t32rec.rc")" "zero-file receipt is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t32rec.out")" 'empty-pr-file-list' "zero-file merged PR evidence is explicitly rejected"
assert_contains "$(cat "$SUITE_TMP/t32rec.out")" '"state":"unaccounted"' "zero-file terminal evidence does not complete"


echo "=== T33: wrong-title exact-body child issue collision is foreign, not adoptable ==="
run_cli "$SUITE_TMP/t33p.out" "$SUITE_TMP/t33p.rc" preview --graph "$SUITE_TMP/independent.json" --run run-t33
assert_eq "0" "$(cat "$SUITE_TMP/t33p.rc")" "run-t33 preview succeeds"
python3 - <<'PY33' "$SUITE_TMP/t33p.out" "$SUITE_TMP/reconcile-t33.json"
import json,sys
preview=json.loads(open(sys.argv[1]).read().splitlines()[0])
write=next(item for item in preview['public_writes'] if item['node_id']=='x')
fixture={"schema_version":1,"issues":[{"number":331,"title":"wrong title","body":write['body'],"url":"https://github.com/example/repo/issues/331","state":"OPEN"}],"pull_requests":[],"branches":[],"worktrees":[]}
with open(sys.argv[2],'w') as out: json.dump(fixture,out)
PY33
run_cli "$SUITE_TMP/t33a.out" "$SUITE_TMP/t33a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t33 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t33a.rc")" "run-t33 approval succeeds"
run_cli "$SUITE_TMP/t33r.out" "$SUITE_TMP/t33r.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t33 --reconcile-fixture "$SUITE_TMP/reconcile-t33.json"
assert_eq "0" "$(cat "$SUITE_TMP/t33r.rc")" "run-t33 reconciliation succeeds"
assert_contains "$(cat "$STATE/run-t33/journal.json")" '"foreign_collision":true' "wrong-title exact-body issue is foreign"
if python3 - <<'PY33B' "$STATE/run-t33/journal.json"
import json,sys
raise SystemExit(0 if json.load(open(sys.argv[1]))['nodes']['x']['issue'] is None else 1)
PY33B
then
  echo "  PASS: wrong-title issue is not adopted"
  PASS=$((PASS + 1))
else
  echo "  FAIL: wrong-title issue was adopted as the immutable child issue"
  FAIL=$((FAIL + 1))
fi


echo "=== T34: post-terminal foreign collisions are alarmed without rewriting terminal state ==="
run_cli "$SUITE_TMP/t34a.out" "$SUITE_TMP/t34a.rc" approve --graph "$FIXTURES/valid.json" --run run-t34 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t34a.rc")" "run-t34 approval succeeds"
run_cli "$SUITE_TMP/t34r.out" "$SUITE_TMP/t34r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t34
assert_eq "0" "$(cat "$SUITE_TMP/t34r.rc")" "run-t34 dispatch succeeds"
ack_offered run-t34 "$SUITE_TMP/t34r.out" t34
cat > "$SUITE_TMP/receipt-t34.json" <<'JSON'
{"schema_version":1,"run_id":"run-t34","node_id":"a","branch":"feat-orc-run-t34-a","pr":34,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t34.json" <<'JSON'
{"schema_version":1,"pr":34,"branch":"feat-orc-run-t34-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
inject_dispatch_id run-t34 a "$SUITE_TMP/receipt-t34.json"
run_cli "$SUITE_TMP/t34rec.out" "$SUITE_TMP/t34rec.rc" record-receipt --run run-t34 --node a --receipt "$SUITE_TMP/receipt-t34.json" --postmerge-artifact "$SUITE_TMP/postmerge-t34.json" --pr 34
assert_eq "0" "$(cat "$SUITE_TMP/t34rec.rc")" "run-t34 success receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t34rec.out")" '"state":"complete"' "run-t34 reaches terminal completion"
cp "$STATE/run-t34/journal.json" "$SUITE_TMP/journal-t34-before-collision.json"
cat > "$SUITE_TMP/reconcile-t34.json" <<'JSON'
{"schema_version":1,"issues":[{"number":341,"title":"foreign","body":"feature-orchestrator run: other\nnode: a\nbranch: feat-orc-run-t34-a","url":"https://github.com/example/repo/issues/341","state":"OPEN"}],"pull_requests":[],"branches":[],"worktrees":[]}
JSON
run_cli "$SUITE_TMP/t34foreign.out" "$SUITE_TMP/t34foreign.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t34 --reconcile-fixture "$SUITE_TMP/reconcile-t34.json"
assert_eq "0" "$(cat "$SUITE_TMP/t34foreign.rc")" "post-terminal collision reconciliation succeeds"
python3 - <<'PY34' "$SUITE_TMP/journal-t34-before-collision.json" "$STATE/run-t34/journal.json"
import json,sys
before=json.load(open(sys.argv[1])); after=json.load(open(sys.argv[2]))
assert after['nodes']['a']['state']=='complete', after['nodes']['a']['state']
assert after['nodes']['a']['terminal_receipt']==before['nodes']['a']['terminal_receipt']
assert any(e.get('event')=='post-terminal-foreign-collision-observed' for e in after['reconciliation_events'])
PY34
assert_eq "0" "$?" "post-terminal foreign collision cannot rewrite terminal evidence"


echo "=== T35: adapter negative matrix covers hash/input shape and ack-failure termination ==="
run_cli "$SUITE_TMP/t35a.out" "$SUITE_TMP/t35a.rc" approve --graph "$FIXTURES/valid.json" --run run-t35 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t35a.rc")" "run-t35 approval succeeds"
run_cli "$SUITE_TMP/t35r.out" "$SUITE_TMP/t35r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t35
assert_eq "0" "$(cat "$SUITE_TMP/t35r.rc")" "run-t35 offer succeeds"
t35_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t35/journal.json")
t35_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t35/journal.json")
set +e
node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t35_envelope" --expected-sha256 0000000000000000000000000000000000000000000000000000000000000000 --controller "$CLI" --harness print-command >"$SUITE_TMP/t35badhash.out" 2>&1
t35_badhash_rc=$?
set -e
assert_eq "1" "$t35_badhash_rc" "adapter rejects envelope hash mismatch"
python3 - <<'PY35' "$t35_envelope" "$SUITE_TMP/t35-multi.json"
import json,sys
src,dst=sys.argv[1:]
payload=json.load(open(src))
payload['harness_invoke']['args'].append('second brief')
json.dump(payload,open(dst,'w'))
PY35
set +e
node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$SUITE_TMP/t35-multi.json" --controller "$CLI" --harness print-command >"$SUITE_TMP/t35multi.out" 2>&1
t35_multi_rc=$?
set -e
assert_eq "1" "$t35_multi_rc" "adapter rejects multi-part brief cardinality"
assert_contains "$(cat "$SUITE_TMP/t35multi.out")" 'exactly one brief' "adapter brief-cardinality failure is explicit"
mkdir -p "$SUITE_TMP/t35-bin"
cat > "$SUITE_TMP/t35-bin/claude" <<'SH'
#!/usr/bin/env bash
session=""
verbose=0
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--session-id" ]]; then session="$2"; shift 2;
  elif [[ "$1" == "--verbose" ]]; then verbose=1; shift;
  else shift; fi
done
[[ "$verbose" == 1 ]] || exit 42
printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$session"
if [[ -n "${SOLEUR_ORCHESTRATOR_INGESTION_PATH:-}" ]]; then
  python3 - <<'PYEOF' "$SOLEUR_ORCHESTRATOR_ENVELOPE_FILE" "$SOLEUR_ORCHESTRATOR_INGESTION_PATH" "$SOLEUR_ORCHESTRATOR_ADAPTER_SESSION"
import json,hashlib,os,sys
envelope_file,ingestion_file,session=sys.argv[1:4]
raw=open(envelope_file,'rb').read()
envelope=json.loads(raw)
digest=hashlib.sha256(raw).hexdigest()
assert os.environ.get('SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256') == digest, 'missing or mismatched envelope sha256 environment contract'
proof={"schema_version":1,"kind":"orchestrated-child-ingestion","run_id":envelope["run_id"],"node_id":envelope["node_id"],"dispatch_id":envelope["dispatch_id"],"envelope_sha256":digest,"adapter_session":session,"started_at":"2026-11-28T00:00:00Z"}
open(ingestion_file,'w').write(json.dumps(proof)+'\n')
PYEOF
fi
sleep 20
SH
chmod +x "$SUITE_TMP/t35-bin/claude"
cat > "$SUITE_TMP/t35-controller-wrapper.mjs" <<'JS'
import { spawnSync } from "node:child_process";
const argv = process.argv.slice(2);
const real = process.env.REAL_ORCHESTRATOR_CONTROLLER;
if (argv[0] === "record-dispatch-ack") process.exit(1);
const result = spawnSync(process.execPath, [real, ...argv], { stdio: "inherit" });
process.exit(result.status ?? 1);
JS
set +e
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 REAL_ORCHESTRATOR_CONTROLLER="$CLI" PATH="$SUITE_TMP/t35-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t35_envelope" --expected-sha256 "$t35_hash" --controller "$SUITE_TMP/t35-controller-wrapper.mjs" --harness claude-code >"$SUITE_TMP/t35ackfail.out" 2>&1
t35_ackfail_rc=$?
set -e
assert_eq "1" "$t35_ackfail_rc" "adapter exits nonzero when dispatch acknowledgment fails"
assert_contains "$(cat "$SUITE_TMP/t35ackfail.out")" 'dispatch-adapter-ack-failure' "ack failure is machine-classified"
assert_contains "$(cat "$SUITE_TMP/t35ackfail.out")" '"process_group_empty":true' "ack failure reports child process-group emptiness without treating it as termination proof"
assert_contains "$(cat "$STATE/run-t35/journal.json")" 'dispatch-execution-failed-before-acceptance' "controller journals adapter execution failure"


echo "=== T36: concurrent first production design claims admit exactly one fan-out ==="
T36_STATE="$SUITE_TMP/state-t36"
mkdir -p "$T36_STATE"
run_cli_state "$T36_STATE" "$SUITE_TMP/t36aa.out" "$SUITE_TMP/t36aa.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t36-a --yes
assert_eq "0" "$(cat "$SUITE_TMP/t36aa.rc")" "run-t36-a approval succeeds"
run_cli_state "$T36_STATE" "$SUITE_TMP/t36ab.out" "$SUITE_TMP/t36ab.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t36-b --yes
assert_eq "0" "$(cat "$SUITE_TMP/t36ab.rc")" "run-t36-b approval succeeds"
: > "$SUITE_TMP/gh-t36.log"
(
  set +e
  MOCK_GH_LOG="$SUITE_TMP/gh-t36.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" FEATURE_ORCHESTRATOR_STATE_ROOT="$T36_STATE" node "$CLI" run --graph "$SUITE_TMP/independent.json" --run run-t36-a --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json" >"$SUITE_TMP/t36ra.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t36ra.rc"
) & t36pid1=$!
(
  set +e
  MOCK_GH_LOG="$SUITE_TMP/gh-t36.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" FEATURE_ORCHESTRATOR_STATE_ROOT="$T36_STATE" node "$CLI" run --graph "$SUITE_TMP/independent.json" --run run-t36-b --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-empty.json" >"$SUITE_TMP/t36rb.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t36rb.rc"
) & t36pid2=$!
wait "$t36pid1" || true
wait "$t36pid2" || true
t36_rcs="$(cat "$SUITE_TMP/t36ra.rc")/$(cat "$SUITE_TMP/t36rb.rc")"
if [[ "$t36_rcs" == "0/1" || "$t36_rcs" == "1/0" ]]; then
  echo "  PASS: concurrent same-design production claims admit exactly one run"
  PASS=$((PASS + 1))
else
  echo "  FAIL: concurrent same-design production claim exit codes were $t36_rcs"
  FAIL=$((FAIL + 1))
fi
if grep -q 'active-design-run-collision' "$SUITE_TMP/t36ra.out" "$SUITE_TMP/t36rb.out"; then
  echo "  PASS: losing concurrent same-design run is classified"
  PASS=$((PASS + 1))
else
  echo "  FAIL: losing concurrent same-design run lacks collision classification"
  FAIL=$((FAIL + 1))
fi
T36_CREATE_COUNT=$(grep -c 'issue create' "$SUITE_TMP/gh-t36.log" || true)
assert_eq "2" "$T36_CREATE_COUNT" "concurrent same-design contenders create only one issue set"


echo "=== T37: independently queried failing merge-commit checks block completion ==="
run_cli "$SUITE_TMP/t37a.out" "$SUITE_TMP/t37a.rc" approve --graph "$FIXTURES/valid.json" --run run-t37 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t37a.rc")" "run-t37 approval succeeds"
run_cli "$SUITE_TMP/t37r.out" "$SUITE_TMP/t37r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t37
assert_eq "0" "$(cat "$SUITE_TMP/t37r.rc")" "run-t37 dispatch succeeds"
ack_offered run-t37 "$SUITE_TMP/t37r.out" t37
cat > "$SUITE_TMP/receipt-t37.json" <<'JSON'
{"schema_version":1,"run_id":"run-t37","node_id":"a","branch":"feat-orc-run-t37-a","pr":37,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t37.json" <<'JSON'
{"schema_version":1,"pr":37,"branch":"feat-orc-run-t37-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
inject_dispatch_id run-t37 a "$SUITE_TMP/receipt-t37.json"
cp "$SUITE_TMP/mock-gh-default" "$SUITE_TMP/mock-gh-failing-ci"
python3 - <<'PY37' "$SUITE_TMP/mock-gh-failing-ci"
import sys
p=sys.argv[1]
s=open(p).read()
old='[{ "check_runs": [] }]'
base='[{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-27T23:55:00Z","completed_at":"2026-11-27T23:59:00Z","id":1,"app":{"id":123},"check_suite":{"id":1}}]}]'
matrix='[{"total_count":2,"check_runs":[{"name":"ci","status":"completed","conclusion":"failure","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-27T23:50:00Z","completed_at":"2026-11-27T23:54:00Z","id":1,"app":{"id":123},"check_suite":{"id":1}}]},{"total_count":2,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-28T00:01:00Z","completed_at":"2026-11-28T00:02:00Z","id":2,"app":{"id":123},"check_suite":{"id":1}}]}]'
if base not in s: raise SystemExit('base check payload missing')
s=s.replace(base,matrix)
open(p,'w').write(s)
PY37
chmod +x "$SUITE_TMP/mock-gh-failing-ci"
FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-failing-ci" run_cli "$SUITE_TMP/t37rec.out" "$SUITE_TMP/t37rec.rc" record-receipt --run run-t37 --node a --receipt "$SUITE_TMP/receipt-t37.json" --postmerge-artifact "$SUITE_TMP/postmerge-t37.json" --pr 37
assert_eq "0" "$(cat "$SUITE_TMP/t37rec.rc")" "failing-ci receipt is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t37rec.out")" 'required-check-not-green-at-merge:ci:failure' "independently queried failing checks are named"
assert_contains "$(cat "$SUITE_TMP/t37rec.out")" '"state":"unaccounted"' "child-pass testimony cannot complete when independent checks fail"


echo "=== T38: pre-ack adapter death is classified instead of stranding an offered lease ==="
run_cli "$SUITE_TMP/t38a.out" "$SUITE_TMP/t38a.rc" approve --graph "$FIXTURES/valid.json" --run run-t38 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t38a.rc")" "run-t38 approval succeeds"
run_cli "$SUITE_TMP/t38r.out" "$SUITE_TMP/t38r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t38
assert_eq "0" "$(cat "$SUITE_TMP/t38r.rc")" "run-t38 dispatch succeeds"
python3 - <<'PY38' "$SUITE_TMP/t38r.out" >"$SUITE_TMP/t38-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PY38
IFS=$'\t' read -r t38_node t38_dispatch t38_hash < "$SUITE_TMP/t38-env.tsv"
sleep 30 & t38_pid=$!
run_cli "$SUITE_TMP/t38begin.out" "$SUITE_TMP/t38begin.rc" begin-dispatch-execution --run run-t38 --node "$t38_node" --dispatch-id "$t38_dispatch" --envelope-sha256 "$t38_hash" --session test-session-t38 --adapter-pid "$t38_pid" --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t38begin.rc")" "run-t38 pre-ack execution lease is acquired"
run_cli "$SUITE_TMP/t38live.out" "$SUITE_TMP/t38live.rc" status --run run-t38 --json
assert_contains "$(cat "$SUITE_TMP/t38live.out")" '"state":"offered"' "live pre-ack adapter positive control keeps the lease offered"
kill "$t38_pid" 2>/dev/null || true
wait "$t38_pid" 2>/dev/null || true
run_cli "$SUITE_TMP/t38status.out" "$SUITE_TMP/t38status.rc" status --run run-t38 --json
assert_contains "$(cat "$SUITE_TMP/t38status.out")" '"state":"unaccounted"' "dead pre-ack adapter no longer strands the node as offered"
assert_contains "$(cat "$SUITE_TMP/t38status.out")" 'adapter-lost-before-acceptance' "dead pre-ack adapter has an explicit reconciliation classification"


echo "=== T39: heartbeat freshness requires monotonic stream evidence before reviving a stalled child ==="
run_cli "$SUITE_TMP/t39a.out" "$SUITE_TMP/t39a.rc" approve --graph "$FIXTURES/valid.json" --run run-t39 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t39a.rc")" "run-t39 approval succeeds"
run_cli "$SUITE_TMP/t39r.out" "$SUITE_TMP/t39r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t39
assert_eq "0" "$(cat "$SUITE_TMP/t39r.rc")" "run-t39 dispatch succeeds"
ack_offered run-t39 "$SUITE_TMP/t39r.out" t39
t39_dispatch_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_id"])' "$STATE/run-t39/journal.json")
t39_session=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_ack"]["session"])' "$STATE/run-t39/journal.json")
run_cli "$SUITE_TMP/t39h1.out" "$SUITE_TMP/t39h1.rc" record-heartbeat --run run-t39 --node a --dispatch-id "$t39_dispatch_id" --session "$t39_session" --stream-offset 1
assert_eq "0" "$(cat "$SUITE_TMP/t39h1.rc")" "first monotonic stream heartbeat succeeds"
T39_STALLED_AT=$(python3 - <<'PY39' "$STATE/run-t39/journal.json"
import json,sys,datetime
j=json.load(open(sys.argv[1]))
start=datetime.datetime.fromisoformat(j['nodes']['a']['heartbeat_at'].replace('Z','+00:00'))
print((start+datetime.timedelta(minutes=31)).isoformat().replace('+00:00','Z'))
PY39
)
run_cli "$SUITE_TMP/t39st.out" "$SUITE_TMP/t39st.rc" status --run run-t39 --now "$T39_STALLED_AT" --json
assert_contains "$(cat "$SUITE_TMP/t39st.out")" '"state":"stalled"' "stale stream evidence marks run-t39 stalled"
run_cli "$SUITE_TMP/t39hreplay.out" "$SUITE_TMP/t39hreplay.rc" record-heartbeat --run run-t39 --node a --dispatch-id "$t39_dispatch_id" --session "$t39_session" --stream-offset 1 --at "$T39_STALLED_AT"
assert_eq "0" "$(cat "$SUITE_TMP/t39hreplay.rc")" "exact heartbeat replay is idempotent"
assert_contains "$(cat "$SUITE_TMP/t39hreplay.out")" '"idempotent_replay":true' "exact heartbeat replay does not apply new liveness evidence"
assert_contains "$(cat "$SUITE_TMP/t39hreplay.out")" '"state":"stalled"' "exact heartbeat replay cannot revive a stalled child"
run_cli "$SUITE_TMP/t39hold.out" "$SUITE_TMP/t39hold.rc" record-heartbeat --run run-t39 --node a --dispatch-id "$t39_dispatch_id" --session "$t39_session" --stream-offset 0 --at "$T39_STALLED_AT"
assert_eq "1" "$(cat "$SUITE_TMP/t39hold.rc")" "older stream offset is rejected"
assert_contains "$(cat "$SUITE_TMP/t39hold.out")" 'heartbeat-progress-stale' "older stream offset is classified as stale"
run_cli "$SUITE_TMP/t39h2.out" "$SUITE_TMP/t39h2.rc" record-heartbeat --run run-t39 --node a --dispatch-id "$t39_dispatch_id" --session "$t39_session" --stream-offset 2 --at "$T39_STALLED_AT"
assert_eq "0" "$(cat "$SUITE_TMP/t39h2.rc")" "fresh stream progress heartbeat succeeds"
assert_contains "$(cat "$SUITE_TMP/t39h2.out")" '"state":"active"' "fresh stream evidence can revive a stalled child"


echo "=== T40: design-claim internal verbs refuse direct routing outside the design flock ==="
run_cli "$SUITE_TMP/t40a.out" "$SUITE_TMP/t40a.rc" approve --graph "$FIXTURES/valid.json" --run run-t40 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t40a.rc")" "run-t40 approval succeeds"
run_cli "$SUITE_TMP/t40claim.out" "$SUITE_TMP/t40claim.rc" claim-design-internal --run run-t40
assert_eq "1" "$(cat "$SUITE_TMP/t40claim.rc")" "direct design claim internal verb is refused"
assert_contains "$(cat "$SUITE_TMP/t40claim.out")" 'inside the design-claim flock critical section' "direct claim refusal explains the flock boundary"
run_cli "$SUITE_TMP/t40release.out" "$SUITE_TMP/t40release.rc" release-design-claim-internal --run run-t40
assert_eq "1" "$(cat "$SUITE_TMP/t40release.rc")" "direct design release internal verb is refused"


echo "=== T41: paginated latest required-check attempts determine merge evidence ==="
run_cli "$SUITE_TMP/t41a.out" "$SUITE_TMP/t41a.rc" approve --graph "$FIXTURES/valid.json" --run run-t41 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t41a.rc")" "run-t41 approval succeeds"
run_cli "$SUITE_TMP/t41r.out" "$SUITE_TMP/t41r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t41
assert_eq "0" "$(cat "$SUITE_TMP/t41r.rc")" "run-t41 dispatch succeeds"
ack_offered run-t41 "$SUITE_TMP/t41r.out" t41
cat > "$SUITE_TMP/receipt-t41.json" <<'JSON'
{"schema_version":1,"run_id":"run-t41","node_id":"a","branch":"feat-orc-run-t41-a","pr":41,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t41.json" <<'JSON'
{"schema_version":1,"pr":41,"branch":"feat-orc-run-t41-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
inject_dispatch_id run-t41 a "$SUITE_TMP/receipt-t41.json"
cp "$SUITE_TMP/mock-gh-default" "$SUITE_TMP/mock-gh-t41"
python3 - <<'PY41' "$SUITE_TMP/mock-gh-t41"
import sys
p=sys.argv[1]
s=open(p).read()
s=s.replace('37) branch="feat-orc-run-t37-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;','41) branch="feat-orc-run-t41-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;')
old='[{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-27T23:55:00Z","completed_at":"2026-11-27T23:59:00Z","id":1,"app":{"id":123},"check_suite":{"id":1}}]}]'
new='[{"total_count":2,"check_runs":[{"name":"ci","status":"completed","conclusion":"failure","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-27T23:50:00Z","completed_at":"2026-11-27T23:54:00Z","id":1,"app":{"id":123},"check_suite":{"id":1}}]},{"total_count":2,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","started_at":"2026-11-27T23:55:00Z","completed_at":"2026-11-27T23:59:00Z","id":2,"app":{"id":123},"check_suite":{"id":1}}]}]'
if old not in s: raise SystemExit('mock check-runs payload not found')
s=s.replace(old,new)
open(p,'w').write(s)
PY41
chmod +x "$SUITE_TMP/mock-gh-t41"
MOCK_GH_LOG="$SUITE_TMP/gh-t41.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t41" run_cli "$SUITE_TMP/t41rec.out" "$SUITE_TMP/t41rec.rc" record-receipt --run run-t41 --node a --receipt "$SUITE_TMP/receipt-t41.json" --postmerge-artifact "$SUITE_TMP/postmerge-t41.json" --pr 41
assert_eq "0" "$(cat "$SUITE_TMP/t41rec.rc")" "latest-attempt passing receipt is recorded"
assert_contains "$(cat "$SUITE_TMP/t41rec.out")" '"state":"complete"' "latest successful required-check attempt permits completion"
assert_contains "$(cat "$SUITE_TMP/gh-t41.log")" '--paginate --slurp' "required-check evidence query uses pagination"


echo "=== T42: fixture Claude adapter acceptance journals exit and layers ADR-332 seat liveness ==="
run_cli "$SUITE_TMP/t42a.out" "$SUITE_TMP/t42a.rc" approve --graph "$FIXTURES/valid.json" --run run-t42 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t42a.rc")" "run-t42 approval succeeds"
run_cli "$SUITE_TMP/t42r.out" "$SUITE_TMP/t42r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t42
assert_eq "0" "$(cat "$SUITE_TMP/t42r.rc")" "run-t42 offer succeeds"
t42_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t42/journal.json")
t42_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t42/journal.json")
mkdir -p "$SUITE_TMP/t42-bin"
cat > "$SUITE_TMP/t42-bin/claude" <<'SH'
#!/usr/bin/env bash
session=""
verbose=0
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--session-id" ]]; then session="$2"; shift 2;
  elif [[ "$1" == "--verbose" ]]; then verbose=1; shift;
  else shift; fi
done
[[ "$verbose" == 1 ]] || exit 42
printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$session"
python3 - <<'PYEOF' "$SOLEUR_ORCHESTRATOR_ENVELOPE_FILE" "$SOLEUR_ORCHESTRATOR_INGESTION_PATH" "$SOLEUR_ORCHESTRATOR_ADAPTER_SESSION"
import json,hashlib,os,sys
envelope_file,ingestion_file,session=sys.argv[1:4]
raw=open(envelope_file,'rb').read()
envelope=json.loads(raw)
digest=hashlib.sha256(raw).hexdigest()
assert os.environ.get('SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256') == digest, 'missing or mismatched envelope sha256 environment contract'
proof={"schema_version":1,"kind":"orchestrated-child-ingestion","run_id":envelope["run_id"],"node_id":envelope["node_id"],"dispatch_id":envelope["dispatch_id"],"envelope_sha256":digest,"adapter_session":session,"started_at":"2026-11-28T00:00:00Z"}
open(ingestion_file,'w').write(json.dumps(proof)+'\n')
PYEOF
sleep 0.5
exit 0
SH
chmod +x "$SUITE_TMP/t42-bin/claude"
set +e
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 PATH="$SUITE_TMP/t42-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t42_envelope" --expected-sha256 "$t42_hash" --controller "$CLI" --harness claude-code >"$SUITE_TMP/t42adapter.out" 2>&1
t42_adapter_rc=$?
set -e
assert_eq "0" "$t42_adapter_rc" "fixture adapter exits successfully after accepted child completion"
assert_contains "$(cat "$SUITE_TMP/t42adapter.out")" 'dispatch-adapter-acceptance' "fixture adapter records positive acceptance"
assert_contains "$(cat "$SUITE_TMP/t42adapter.out")" 'dispatch-adapter-child-exit' "fixture adapter emits child-exit evidence"
assert_contains "$(cat "$SUITE_TMP/t42adapter.out")" '"child_exit_recorded":true' "fixture adapter journals exact child exit"
python3 - <<'PYT42' "$STATE/run-t42/journal.json"
import json,sys
node=json.load(open(sys.argv[1]))['nodes']['a']
exit_evidence=node['child_exit']
assert exit_evidence['exit_code'] == 0, exit_evidence
assert exit_evidence['signal'] is None, exit_evidence
print('exact-child-exit-ok')
PYT42
assert_contains "$(cat "$STATE/run-t42/journal.json")" '"state":"active"' "child exit alone does not claim terminal completion"
t42_seat_count=$(find "$STATE/run-t42/adapter-liveness/seats" -type f -name '*.json' 2>/dev/null | wc -l)
assert_eq "1" "$t42_seat_count" "fixture adapter initializes exactly one ADR-332 liveness seat"



echo "=== T43: ambiguous successful ack transport is recovered before termination ==="
run_cli "$SUITE_TMP/t43a.out" "$SUITE_TMP/t43a.rc" approve --graph "$FIXTURES/valid.json" --run run-t43 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t43a.rc")" "run-t43 approval succeeds"
run_cli "$SUITE_TMP/t43r.out" "$SUITE_TMP/t43r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t43
assert_eq "0" "$(cat "$SUITE_TMP/t43r.rc")" "run-t43 offer succeeds"
t43_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t43/journal.json")
t43_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t43/journal.json")
mkdir -p "$SUITE_TMP/t43-bin"
cp "$SUITE_TMP/t42-bin/claude" "$SUITE_TMP/t43-bin/claude"
cat > "$SUITE_TMP/t43-controller-wrapper.mjs" <<'JS'
import { spawnSync } from "node:child_process";
const argv = process.argv.slice(2);
const real = process.env.REAL_ORCHESTRATOR_CONTROLLER;
if (argv[0] === "record-dispatch-ack") {
  spawnSync(process.execPath, [real, ...argv], { stdio: "ignore" });
  process.exit(1);
}
const result = spawnSync(process.execPath, [real, ...argv], { stdio: "inherit" });
process.exit(result.status ?? 1);
JS
set +e
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 REAL_ORCHESTRATOR_CONTROLLER="$CLI" PATH="$SUITE_TMP/t43-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t43_envelope" --expected-sha256 "$t43_hash" --controller "$SUITE_TMP/t43-controller-wrapper.mjs" --harness claude-code >"$SUITE_TMP/t43adapter.out" 2>&1
t43_adapter_rc=$?
set -e
assert_eq "0" "$t43_adapter_rc" "ambiguous successful ack transport is recovered"
assert_contains "$(cat "$SUITE_TMP/t43adapter.out")" '"recovered_after_ambiguous_ack":true' "ack recovery is machine-visible"
if grep -q 'dispatch-adapter-ack-failure' "$SUITE_TMP/t43adapter.out"; then
  echo "  FAIL: ambiguous successful ack was misclassified as ack failure"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: ambiguous successful ack is not misclassified as failure"
  PASS=$((PASS + 1))
fi


echo "=== T44: live nonprogressing pre-ack leases hit an acceptance deadline ==="
run_cli "$SUITE_TMP/t44a.out" "$SUITE_TMP/t44a.rc" approve --graph "$FIXTURES/valid.json" --run run-t44 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t44a.rc")" "run-t44 approval succeeds"
run_cli "$SUITE_TMP/t44r.out" "$SUITE_TMP/t44r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t44
assert_eq "0" "$(cat "$SUITE_TMP/t44r.rc")" "run-t44 offer succeeds"
python3 - <<'PY44' "$SUITE_TMP/t44r.out" >"$SUITE_TMP/t44-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PY44
IFS=$'\t' read -r t44_node t44_dispatch t44_hash < "$SUITE_TMP/t44-env.tsv"
run_cli "$SUITE_TMP/t44begin.out" "$SUITE_TMP/t44begin.rc" begin-dispatch-execution --run run-t44 --node "$t44_node" --dispatch-id "$t44_dispatch" --envelope-sha256 "$t44_hash" --session test-session-t44 --adapter-pid "$$" --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t44begin.rc")" "run-t44 live pre-ack lease is acquired"
t44_after_deadline=$(python3 - <<'PYT44' "$STATE/run-t44/journal.json"
import json,sys,datetime
j=json.load(open(sys.argv[1]))
deadline=datetime.datetime.fromisoformat(j['nodes']['a']['dispatch_execution']['acceptance_deadline_at'].replace('Z','+00:00'))
print((deadline+datetime.timedelta(minutes=1)).isoformat().replace('+00:00','Z'))
PYT44
)
run_cli "$SUITE_TMP/t44status.out" "$SUITE_TMP/t44status.rc" status --run run-t44 --json --now "$t44_after_deadline"
assert_contains "$(cat "$SUITE_TMP/t44status.out")" 'adapter-acceptance-timeout' "live nonprogressing adapter hits acceptance timeout"
assert_contains "$(cat "$SUITE_TMP/t44status.out")" '"state":"unaccounted"' "acceptance timeout fails closed rather than wedging offered"


echo "=== T45: adapter control and ingestion paths are whitespace-safe environment contracts ==="
T45_STATE="$SUITE_TMP/state with space"
mkdir -p "$T45_STATE"
run_cli_state "$T45_STATE" "$SUITE_TMP/t45a.out" "$SUITE_TMP/t45a.rc" approve --graph "$FIXTURES/valid.json" --run run-t45 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t45a.rc")" "run-t45 approval succeeds"
run_cli_state "$T45_STATE" "$SUITE_TMP/t45r.out" "$SUITE_TMP/t45r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t45
assert_eq "0" "$(cat "$SUITE_TMP/t45r.rc")" "run-t45 offer succeeds"
t45_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$T45_STATE/run-t45/journal.json")
t45_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$T45_STATE/run-t45/journal.json")
FEATURE_ORCHESTRATOR_STATE_ROOT="$T45_STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t45_envelope" --expected-sha256 "$t45_hash" --controller "$CLI" --harness print-command >"$SUITE_TMP/t45plan.out" 2>&1
assert_contains "$(cat "$SUITE_TMP/t45plan.out")" 'soleur-orchestrator-env-v1' "adapter prompt declares the environment contract"
if grep -q -- '--orchestrator-envelope-file' "$SUITE_TMP/t45plan.out"; then
  echo "  FAIL: adapter prompt still embeds a whitespace-delimited control-file argument"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: adapter prompt does not embed whitespace-delimited control paths"
  PASS=$((PASS + 1))
fi
python3 - <<'PY45' "$SUITE_TMP/t45plan.out"
import json,sys
plan=json.loads(open(sys.argv[1]).read().splitlines()[0])
assert ' ' in plan['control_file'], plan['control_file']
assert ' ' in plan['ingestion_file'], plan['ingestion_file']
print('whitespace-control-paths-ok')
PY45
mkdir -p "$SUITE_TMP/t45 bin"
cp "$SUITE_TMP/t42-bin/claude" "$SUITE_TMP/t45 bin/claude"
set +e
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 PATH="$SUITE_TMP/t45 bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$T45_STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t45_envelope" --expected-sha256 "$t45_hash" --controller "$CLI" --harness claude-code >"$SUITE_TMP/t45adapter.out" 2>&1
t45_adapter_rc=$?
set -e
assert_eq "0" "$t45_adapter_rc" "whitespace-path adapter execution succeeds end to end"
assert_contains "$(cat "$SUITE_TMP/t45adapter.out")" 'dispatch-adapter-child-exit' "whitespace-path adapter reaches child exit evidence"


echo "=== T46: exact externally verified terminal evidence remains reconcilable after deadline ==="
run_cli "$SUITE_TMP/t46a.out" "$SUITE_TMP/t46a.rc" approve --graph "$FIXTURES/valid.json" --run run-t46 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t46a.rc")" "run-t46 approval succeeds"
run_cli "$SUITE_TMP/t46r.out" "$SUITE_TMP/t46r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t46
assert_eq "0" "$(cat "$SUITE_TMP/t46r.rc")" "run-t46 dispatch succeeds"
ack_offered run-t46 "$SUITE_TMP/t46r.out" t46
python3 - <<'PY46' "$STATE/run-t46/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['nodes']['a']['deadline_at']='2026-11-27T00:00:00Z'
open(p,'w').write(json.dumps(j,indent=2)+'\n')
PY46
cat > "$SUITE_TMP/receipt-t46.json" <<'JSON'
{"schema_version":1,"run_id":"run-t46","node_id":"a","branch":"feat-orc-run-t46-a","pr":46,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t46.json" <<'JSON'
{"schema_version":1,"pr":46,"branch":"feat-orc-run-t46-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
run_cli "$SUITE_TMP/t46status.out" "$SUITE_TMP/t46status.rc" status --run run-t46 --json --now 2026-11-28T00:30:00Z
assert_contains "$(cat "$SUITE_TMP/t46status.out")" '"state":"unaccounted"' "deadline reconciliation first marks the child unaccounted"
assert_contains "$(cat "$SUITE_TMP/t46status.out")" 'deadline-exceeded' "deadline reconciliation is explicit before late evidence"
inject_dispatch_id run-t46 a "$SUITE_TMP/receipt-t46.json"
cp "$SUITE_TMP/mock-gh-default" "$SUITE_TMP/mock-gh-t46"
python3 - <<'PYT46' "$SUITE_TMP/mock-gh-t46"
import sys
p=sys.argv[1]
s=open(p).read().replace('34) branch="feat-orc-run-t34-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;','46) branch="feat-orc-run-t46-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;')
open(p,'w').write(s)
PYT46
chmod +x "$SUITE_TMP/mock-gh-t46"
FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t46" run_cli "$SUITE_TMP/t46rec.out" "$SUITE_TMP/t46rec.rc" record-receipt --run run-t46 --node a --receipt "$SUITE_TMP/receipt-t46.json" --postmerge-artifact "$SUITE_TMP/postmerge-t46.json" --pr 46
assert_eq "0" "$(cat "$SUITE_TMP/t46rec.rc")" "late exact terminal evidence is recorded"
assert_contains "$(cat "$SUITE_TMP/t46rec.out")" '"state":"complete"' "late exact externally verified evidence can complete the node"



echo "=== T47: control mutation verbs reject wrong or missing adapter authority ==="
run_cli "$SUITE_TMP/t47a.out" "$SUITE_TMP/t47a.rc" approve --graph "$FIXTURES/valid.json" --run run-t47 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t47a.rc")" "run-t47 approval succeeds"
run_cli "$SUITE_TMP/t47r.out" "$SUITE_TMP/t47r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t47
assert_eq "0" "$(cat "$SUITE_TMP/t47r.rc")" "run-t47 offer succeeds"
python3 - <<'PY47' "$SUITE_TMP/t47r.out" >"$SUITE_TMP/t47-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PY47
IFS=$'\t' read -r t47_node t47_dispatch t47_hash < "$SUITE_TMP/t47-env.tsv"
run_cli "$SUITE_TMP/t47begin.out" "$SUITE_TMP/t47begin.rc" begin-dispatch-execution --run run-t47 --node "$t47_node" --dispatch-id "$t47_dispatch" --envelope-sha256 "$t47_hash" --session test-session-t47 --adapter-pid "$$" --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t47begin.rc")" "run-t47 execution lease is acquired"
set +e
FEATURE_ORCHESTRATOR_CONTROL_SECRET=wrong-secret FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" record-dispatch-ack --run run-t47 --node "$t47_node" --dispatch-id "$t47_dispatch" --session test-session-t47 --envelope-sha256 "$t47_hash" --child-pid 4242 --child-pgid 4242 --child-pid-start 12345 >"$SUITE_TMP/t47wrong.out" 2>&1
t47wrong_rc=$?
env -u FEATURE_ORCHESTRATOR_CONTROL_SECRET FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" record-dispatch-ack --run run-t47 --node "$t47_node" --dispatch-id "$t47_dispatch" --session test-session-t47 --envelope-sha256 "$t47_hash" --child-pid 4242 --child-pgid 4242 --child-pid-start 12345 >"$SUITE_TMP/t47missing.out" 2>&1
t47missing_rc=$?
set -e
assert_eq "1" "$t47wrong_rc" "wrong control secret is rejected"
assert_eq "1" "$t47missing_rc" "missing control secret is rejected"
assert_contains "$(cat "$SUITE_TMP/t47wrong.out")" 'control-authorization-failed' "wrong control secret has explicit error class"
assert_contains "$(cat "$SUITE_TMP/t47missing.out")" 'control-authorization-failed' "missing control secret has explicit error class"
assert_contains "$(cat "$STATE/run-t47/journal.json")" '"state":"offered"' "unauthorized acknowledgments do not mutate the offered lease"



echo "=== T48: crashed issue creation recovery adopts one exact issue and quarantines byte-identical duplicates ==="
python3 - <<'PY48GRAPH' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t48.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='2'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY48GRAPH
run_cli "$SUITE_TMP/t48a.out" "$SUITE_TMP/t48a.rc" approve --graph "$SUITE_TMP/independent-t48.json" --run run-t48 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t48a.rc")" "run-t48 approval succeeds"
python3 - <<'PY48MARKER' "$STATE/run-t48/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['issue_creation']={'pid':99999999,'pid_start':None,'node_ids':['x'],'started_at':'2026-11-28T00:00:00Z'}
open(p,'w').write(json.dumps(j,indent=2)+'\n')
PY48MARKER
node "$CLI" preview --graph "$SUITE_TMP/independent-t48.json" --run run-t48 >"$SUITE_TMP/t48-preview.json"
python3 - <<'PY48' "$SUITE_TMP/t48-preview.json" "$SUITE_TMP/reconcile-t48.json"
import json,sys
preview=json.load(open(sys.argv[1]))
write=next(item for item in preview['public_writes'] if item['node_id']=='x')
duplicates=[]
for number in (812,811):
    duplicates.append({'url':f'https://github.com/example/repo/issues/{number}','number':number,'title':write['title'],'body':write['body'],'state':'OPEN'})
payload={'schema_version':1,'issues':duplicates,'pull_requests':[],'branches':[],'worktrees':[]}
json.dump(payload,open(sys.argv[2],'w'))
PY48
: > "$SUITE_TMP/gh-t48.log"
MOCK_GH_LOG="$SUITE_TMP/gh-t48.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-create" run_cli "$SUITE_TMP/t48r.out" "$SUITE_TMP/t48r.rc" run --graph "$SUITE_TMP/independent-t48.json" --run run-t48 --write-issues --reconcile-fixture "$SUITE_TMP/reconcile-t48.json"
assert_eq "0" "$(cat "$SUITE_TMP/t48r.rc")" "run-t48 issue recovery succeeds"
assert_contains "$(cat "$STATE/run-t48/journal.json")" 'https://github.com/example/repo/issues/811' "recovery deterministically adopts the lowest exact issue"
assert_contains "$(cat "$STATE/run-t48/journal.json")" 'stale-issue-creation-marker-cleared' "crash recovery clears the dead issue-creation marker before adoption"
assert_contains "$(cat "$STATE/run-t48/journal.json")" 'duplicate-exact-issue' "byte-identical duplicate issues are explicitly quarantined"
assert_contains "$(cat "$STATE/run-t48/journal.json")" 'https://github.com/example/repo/issues/812' "the duplicate issue remains visible for cleanup"
python3 - <<'PY48FIELDS' "$STATE/run-t48/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['x']
assert node['issue']=='https://github.com/example/repo/issues/811', node['issue']
assert node.get('duplicate_issues')==['https://github.com/example/repo/issues/812'], node.get('duplicate_issues')
events=[event for event in journal['reconciliation_events'] if event.get('event')=='duplicate-exact-issue' and event.get('node_id')=='x']
assert events, journal['reconciliation_events']
assert events[-1]['adopted']=='https://github.com/example/repo/issues/811', events[-1]
assert events[-1]['duplicates']==['https://github.com/example/repo/issues/812'], events[-1]
print('canonical-duplicate-journal-fields-ok')
PY48FIELDS
if grep -q 'Ship x' < <(grep 'issue create' "$SUITE_TMP/gh-t48.log"); then
  echo "  FAIL: recovery recreated node x despite exact crashed issues"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: recovery does not recreate an exact crashed issue"
  PASS=$((PASS + 1))
fi


echo "=== T49: adapter-reported pre-ack failure reconciles the offered node immediately ==="
run_cli "$SUITE_TMP/t49a.out" "$SUITE_TMP/t49a.rc" approve --graph "$FIXTURES/valid.json" --run run-t49 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t49a.rc")" "run-t49 approval succeeds"
run_cli "$SUITE_TMP/t49r.out" "$SUITE_TMP/t49r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t49
assert_eq "0" "$(cat "$SUITE_TMP/t49r.rc")" "run-t49 offer succeeds"
python3 - <<'PY49' "$SUITE_TMP/t49r.out" >"$SUITE_TMP/t49-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}	{envelope['dispatch_id']}	{envelope['envelope_sha256']}")
PY49
IFS=$'	' read -r t49_node t49_dispatch t49_hash < "$SUITE_TMP/t49-env.tsv"
run_cli "$SUITE_TMP/t49begin.out" "$SUITE_TMP/t49begin.rc" begin-dispatch-execution --run run-t49 --node "$t49_node" --dispatch-id "$t49_dispatch" --envelope-sha256 "$t49_hash" --session test-session-t49 --adapter-pid "$$" --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t49begin.rc")" "run-t49 execution lease is acquired"
run_cli "$SUITE_TMP/t49fail.out" "$SUITE_TMP/t49fail.rc" record-dispatch-execution-failure --run run-t49 --node "$t49_node" --dispatch-id "$t49_dispatch" --session test-session-t49 --process-group-empty true --detail simulated-pre-ack-failure
assert_eq "0" "$(cat "$SUITE_TMP/t49fail.rc")" "correlated pre-ack failure is recorded"
assert_contains "$(cat "$STATE/run-t49/journal.json")" '"state":"unaccounted"' "pre-ack failure immediately unstrands the offered node"
assert_contains "$(cat "$STATE/run-t49/journal.json")" 'adapter-reported-failure-before-acceptance' "pre-ack failure has an explicit recovery classification"
run_cli "$SUITE_TMP/t49fail2.out" "$SUITE_TMP/t49fail2.rc" record-dispatch-execution-failure --run run-t49 --node "$t49_node" --dispatch-id "$t49_dispatch" --session test-session-t49 --process-group-empty true --detail simulated-pre-ack-failure
assert_eq "0" "$(cat "$SUITE_TMP/t49fail2.rc")" "exact pre-ack failure replay is idempotent"
assert_contains "$(cat "$SUITE_TMP/t49fail2.out")" '"idempotent_replay":true' "pre-ack failure replay is machine-classified"
run_cli "$SUITE_TMP/t49fail3.out" "$SUITE_TMP/t49fail3.rc" record-dispatch-execution-failure --run run-t49 --node "$t49_node" --dispatch-id "$t49_dispatch" --session test-session-t49 --process-group-empty false --detail contradictory-pre-ack-failure
assert_eq "1" "$(cat "$SUITE_TMP/t49fail3.rc")" "contradictory pre-ack failure replay is refused"
assert_contains "$(cat "$SUITE_TMP/t49fail3.out")" 'dispatch-execution-failure-immutable' "pre-ack failure evidence is first-write immutable"


echo "=== T50: machine next-action objects form a closed schema ==="
python3 - <<'PY50' "$SUITE_TMP/t9j.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
allowed={'dispatch','execute-dispatch','ingest-child-evidence','operator-resume','wait','none','probe','resume-child','reconcile'}
assert payload['nodes'], 'status nodes missing'
for node in payload['nodes']:
    kind=node['next_action_kind']
    spec=node['next_action_spec']
    assert kind in allowed, (node['id'],kind)
    assert spec['schema_version']==1, spec
    assert spec['kind']==kind, (kind,spec)
    assert spec['execution_mode'] in {'autonomous','operator-only','passive'}, spec
    assert 'executable' in spec, spec
    assert isinstance(spec.get('argv'),list), spec
    if spec['execution_mode']=='autonomous':
        assert spec['executable'], spec
        assert spec['argv'], spec
    else:
        assert spec['executable'] is None, spec
        assert spec['argv']==[], spec
print('closed-machine-actions-ok')
PY50
assert_contains "$(cat "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/SKILL.md")" 'ingest-child-evidence' "documented machine-action enum includes terminal-evidence ingestion"


echo "=== T51: cleanup keeps gh writes outside the run lock and does not narrate a failed close ==="
run_cli "$SUITE_TMP/t51a.out" "$SUITE_TMP/t51a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t51 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t51a.rc")" "run-t51 approval succeeds"
python3 - <<'PY51' "$STATE/run-t51/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['nodes']['x']['issue']='https://github.com/example/repo/issues/511'
j['nodes']['x']['state']='complete'
json.dump(j,open(p,'w'),indent=2)
PY51
cat > "$SUITE_TMP/mock-gh-t51" <<'SH'
#!/usr/bin/env bash
printf '%s
' "$*" >> "$MOCK_GH_LOG"
printf 'write-started\n' >> "$MOCK_GATE_DIR/write-started"
if [[ "$1" == "issue" && "$2" == "close" ]]; then
  echo 'simulated close failure' >&2
  exit 1
fi
for _ in $(seq 1 100); do
  [[ -f "$MOCK_GATE_DIR/release" ]] && exit 0
  sleep 0.05
done
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh-t51"
: > "$SUITE_TMP/gh-t51.log"
mkdir -p "$SUITE_TMP/t51-gate"
export MOCK_GATE_DIR="$SUITE_TMP/t51-gate"
(
  set +e
  MOCK_GH_LOG="$SUITE_TMP/gh-t51.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t51" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" cleanup-issues --run run-t51 >"$SUITE_TMP/t51clean.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t51clean.rc"
) & t51_cleanup_pid=$!
for _ in $(seq 1 100); do
  [[ -f "$SUITE_TMP/t51-gate/write-started" ]] && break
  sleep 0.05
done
[[ -f "$SUITE_TMP/t51-gate/write-started" ]] || { echo "FATAL: cleanup did not enter a network write" >&2; exit 2; }
t51_start=$(python3 - <<'PYTIME'
import time
print(time.time())
PYTIME
)
run_cli "$SUITE_TMP/t51status.out" "$SUITE_TMP/t51status.rc" status --run run-t51 --json
t51_end=$(python3 - <<'PYTIME'
import time
print(time.time())
PYTIME
)
python3 - <<'PY51TIME' "$t51_start" "$t51_end"
import sys
elapsed=float(sys.argv[2])-float(sys.argv[1])
assert elapsed < 3.0, f'status blocked behind cleanup network writes for {elapsed:.3f}s'
print('cleanup-lock-boundary-ok')
PY51TIME
touch "$SUITE_TMP/t51-gate/release"
wait "$t51_cleanup_pid" || true
assert_eq "0" "$(cat "$SUITE_TMP/t51status.rc")" "status remains available during cleanup network writes"
assert_eq "1" "$(cat "$SUITE_TMP/t51clean.rc")" "cleanup close failure is nonzero"
assert_contains "$(cat "$SUITE_TMP/t51clean.out")" 'simulated close failure' "cleanup names the failed close"
if grep -q 'issue comment https://github.com/example/repo/issues/511' "$SUITE_TMP/gh-t51.log"; then
  echo "  FAIL: cleanup posted a close narrative even though the close failed"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: cleanup does not narrate a failed close"
  PASS=$((PASS + 1))
fi


echo "=== T52: postmerge ci_on_main is independently verified at the merge commit ==="
run_cli "$SUITE_TMP/t52a.out" "$SUITE_TMP/t52a.rc" approve --graph "$FIXTURES/valid.json" --run run-t52 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t52a.rc")" "run-t52 approval succeeds"
run_cli "$SUITE_TMP/t52r.out" "$SUITE_TMP/t52r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t52
assert_eq "0" "$(cat "$SUITE_TMP/t52r.rc")" "run-t52 dispatch succeeds"
ack_offered run-t52 "$SUITE_TMP/t52r.out" t52
cat > "$SUITE_TMP/receipt-t52.json" <<'JSON'
{"schema_version":1,"run_id":"run-t52","node_id":"a","branch":"feat-orc-run-t52-a","pr":52,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"complete","finished_at":"2026-11-28T00:00:00Z"}
JSON
cat > "$SUITE_TMP/postmerge-t52.json" <<'JSON'
{"schema_version":1,"pr":52,"branch":"feat-orc-run-t52-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"skipped","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
inject_dispatch_id run-t52 a "$SUITE_TMP/receipt-t52.json"
cp "$SUITE_TMP/mock-gh-default" "$SUITE_TMP/mock-gh-t52"
python3 - <<'PY52' "$SUITE_TMP/mock-gh-t52"
import sys
p=sys.argv[1]
s=open(p).read()
s=s.replace('37) branch="feat-orc-run-t37-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;','52) branch="feat-orc-run-t52-a"; path="plugins/soleur/skills/alpha/SKILL.md" ;;')
s=s.replace('"status":"completed","conclusion":"success","created_at":"2026-11-28T00:01:00Z"','"status":"completed","conclusion":"failure","created_at":"2026-11-28T00:01:00Z"')
open(p,'w').write(s)
PY52
chmod +x "$SUITE_TMP/mock-gh-t52"
FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t52" run_cli "$SUITE_TMP/t52rec.out" "$SUITE_TMP/t52rec.rc" record-receipt --run run-t52 --node a --receipt "$SUITE_TMP/receipt-t52.json" --postmerge-artifact "$SUITE_TMP/postmerge-t52.json" --pr 52
assert_eq "0" "$(cat "$SUITE_TMP/t52rec.rc")" "postmerge-ci receipt is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t52rec.out")" '"state":"unaccounted"' "child-pass testimony cannot override independently failing postmerge CI"
assert_contains "$(cat "$SUITE_TMP/t52rec.out")" 'postmerge-ci-main-push-run-not-passing:501:failure' "independent postmerge CI failure is named"



echo "=== T53: an offered envelope with no adapter lease hits a bounded recovery deadline ==="
run_cli "$SUITE_TMP/t53a.out" "$SUITE_TMP/t53a.rc" approve --graph "$FIXTURES/valid.json" --run run-t53 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t53a.rc")" "run-t53 approval succeeds"
run_cli "$SUITE_TMP/t53r.out" "$SUITE_TMP/t53r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t53
assert_eq "0" "$(cat "$SUITE_TMP/t53r.rc")" "run-t53 offer succeeds"
T53_AFTER_DEADLINE=$(python3 - <<'PY53' "$STATE/run-t53/journal.json"
import json,sys,datetime
node=json.load(open(sys.argv[1]))['nodes']['a']
deadline=datetime.datetime.fromisoformat(node['offer_acceptance_deadline_at'].replace('Z','+00:00'))
print((deadline+datetime.timedelta(minutes=1)).isoformat().replace('+00:00','Z'))
PY53
)
run_cli "$SUITE_TMP/t53status.out" "$SUITE_TMP/t53status.rc" status --run run-t53 --json --now "$T53_AFTER_DEADLINE"
assert_eq "0" "$(cat "$SUITE_TMP/t53status.rc")" "run-t53 deadline status succeeds"
assert_contains "$(cat "$SUITE_TMP/t53status.out")" '"state":"unaccounted"' "missing adapter lease does not wedge the node as offered"
assert_contains "$(cat "$SUITE_TMP/t53status.out")" 'adapter-lease-not-acquired' "missing adapter lease has an explicit recovery classification"
assert_contains "$(cat "$SUITE_TMP/t53status.out")" '"next_action_kind":"reconcile"' "missing adapter lease requires reconciliation rather than duplicate execution"



echo "=== T54: valid ingestion evidence permits acknowledgment even when the child exits immediately ==="
run_cli "$SUITE_TMP/t54a.out" "$SUITE_TMP/t54a.rc" approve --graph "$FIXTURES/valid.json" --run run-t54 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t54a.rc")" "run-t54 approval succeeds"
run_cli "$SUITE_TMP/t54r.out" "$SUITE_TMP/t54r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t54
assert_eq "0" "$(cat "$SUITE_TMP/t54r.rc")" "run-t54 offer succeeds"
t54_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t54/journal.json")
t54_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t54/journal.json")
mkdir -p "$SUITE_TMP/t54-bin"
sed 's/^sleep 0\.5$/exit 0/' "$SUITE_TMP/t42-bin/claude" > "$SUITE_TMP/t54-bin/claude"
chmod +x "$SUITE_TMP/t54-bin/claude"
set +e
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 PATH="$SUITE_TMP/t54-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t54_envelope" --expected-sha256 "$t54_hash" --controller "$CLI" --harness claude-code >"$SUITE_TMP/t54adapter.out" 2>&1
t54_adapter_rc=$?
set -e
assert_eq "0" "$t54_adapter_rc" "fast-exiting child with exact ingestion evidence is acknowledged"
assert_contains "$(cat "$SUITE_TMP/t54adapter.out")" 'dispatch-adapter-acceptance' "fast-exit adapter acceptance is recorded"
assert_contains "$(cat "$STATE/run-t54/journal.json")" '"state":"active"' "fast-exit acknowledgment reaches active state"



echo "=== T55: production issue creation keeps gh writes outside the run lock ==="
python3 - <<'PY55GRAPH' "$FIXTURES/valid.json" "$SUITE_TMP/valid-t55.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='5'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY55GRAPH
run_cli "$SUITE_TMP/t55a.out" "$SUITE_TMP/t55a.rc" approve --graph "$SUITE_TMP/valid-t55.json" --run run-t55 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t55a.rc")" "run-t55 approval succeeds"
cat > "$SUITE_TMP/mock-gh-t55" <<'SH55'
#!/usr/bin/env bash
if [[ "$1" == "issue" && "$2" == "create" ]]; then
  count_file="$MOCK_GATE_DIR/count"
  count=0
  [[ -f "$count_file" ]] && count=$(cat "$count_file")
  count=$((count + 1))
  printf '%s' "$count" > "$count_file"
  body=""
  title=""
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--body" ]]; then body="$2"; shift 2; continue; fi
    if [[ "$1" == "--title" ]]; then title="$2"; shift 2; continue; fi
    shift
  done
  printf '%s' "$body" > "$MOCK_GATE_DIR/body-$count"
  printf '%s' "$title" > "$MOCK_GATE_DIR/title-$count"
  if [[ "$count" == "1" ]]; then
    printf 'write-started\n' >> "$MOCK_GATE_DIR/write-started"
    for _ in $(seq 1 200); do
      [[ -f "$MOCK_GATE_DIR/release" ]] && break
      sleep 0.05
    done
  fi
  printf 'https://github.com/example/repo/issues/%s\n' "$((960 + count))"
  exit 0
fi
if [[ "$1" == "issue" && "$2" == "view" ]]; then
  number="${3##*/}"
  index=$((number - 960))
  python3 - "$MOCK_GATE_DIR/body-$index" "$number" <<'PYGH'
import json,sys,os
body=open(sys.argv[1]).read() if os.path.exists(sys.argv[1]) else ""
number=int(sys.argv[2])
title=open(sys.argv[1].replace("body-","title-")).read() if os.path.exists(sys.argv[1].replace("body-","title-")) else ""
print(json.dumps({"number":number,"title":title,"body":body,"url":f"https://github.com/example/repo/issues/{number}","state":"OPEN"}))
PYGH
  exit 0
fi
if [[ "$1" == "api" && "$2" == "repos/:owner/:repo" ]]; then
  echo '{"full_name":"example/repo","default_branch":"main"}'
  exit 0
fi
if [[ "$1" == "api" && "$2" == search/issues* ]]; then
  python3 - "$MOCK_GATE_DIR" <<'PYGH'
import json,sys,os,glob
rows=[]
for file in glob.glob(os.path.join(sys.argv[1],'body-*')):
    index=int(file.rsplit('-',1)[1])
    number=960+index
    title_path=file.replace("body-","title-")
    title=open(title_path).read() if os.path.exists(title_path) else ""
    rows.append({"number":number,"title":title,"body":open(file).read(),"html_url":f"https://github.com/example/repo/issues/{number}","state":"open"})
print(json.dumps([{"total_count":len(rows),"incomplete_results":False,"items":rows}]))
PYGH
  exit 0
fi
if [[ "$1" == "pr" && "$2" == "list" ]]; then printf '[]\n'; exit 0; fi
exit 0
SH55
chmod +x "$SUITE_TMP/mock-gh-t55"
mkdir -p "$SUITE_TMP/t55-gate"
export MOCK_GATE_DIR="$SUITE_TMP/t55-gate"
(
  set +e
  FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t55" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/valid-t55.json" --run run-t55 >"$SUITE_TMP/t55run.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t55run.rc"
) & t55_run_pid=$!
for _ in $(seq 1 100); do
  [[ -f "$SUITE_TMP/t55-gate/write-started" ]] && break
  sleep 0.05
done
[[ -f "$SUITE_TMP/t55-gate/write-started" ]] || { echo "FATAL: run did not enter issue creation" >&2; exit 2; }
t55_start=$(python3 - <<'PYTIME'
import time
print(time.time())
PYTIME
)
run_cli "$SUITE_TMP/t55status.out" "$SUITE_TMP/t55status.rc" status --run run-t55 --json
t55_end=$(python3 - <<'PYTIME'
import time
print(time.time())
PYTIME
)
python3 - <<'PY55TIME' "$t55_start" "$t55_end"
import sys
elapsed=float(sys.argv[2])-float(sys.argv[1])
assert elapsed < 3.0, f'status blocked behind issue creation network writes for {elapsed:.3f}s'
print('issue-creation-lock-boundary-ok')
PY55TIME
touch "$SUITE_TMP/t55-gate/release"
wait "$t55_run_pid" || true
assert_eq "0" "$(cat "$SUITE_TMP/t55status.rc")" "status remains available during issue creation network writes"
assert_eq "0" "$(cat "$SUITE_TMP/t55run.rc")" "production issue creation and dispatch succeed after the network write"
python3 - <<'PY55ENV' "$SUITE_TMP/t55run.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
assert len(payload['dispatch_envelopes']) == 1, payload['dispatch_envelopes']
assert payload['dispatch_envelopes'][0]['node_id'] == 'a'
print('post-creation-envelope-ok')
PY55ENV


echo "=== T56: post-reset artifact watch persists until explicit operator clearance ==="
run_cli "$SUITE_TMP/t56a.out" "$SUITE_TMP/t56a.rc" approve --graph "$FIXTURES/valid.json" --run run-t56 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t56a.rc")" "run-t56 approval succeeds"
run_cli "$SUITE_TMP/t56r.out" "$SUITE_TMP/t56r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t56
assert_eq "0" "$(cat "$SUITE_TMP/t56r.rc")" "run-t56 offer succeeds"
python3 - <<'PY56' "$SUITE_TMP/t56r.out" >"$SUITE_TMP/t56-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PY56
IFS=$'\t' read -r t56_node t56_dispatch t56_hash < "$SUITE_TMP/t56-env.tsv"
run_cli "$SUITE_TMP/t56begin.out" "$SUITE_TMP/t56begin.rc" begin-dispatch-execution --run run-t56 --node "$t56_node" --dispatch-id "$t56_dispatch" --envelope-sha256 "$t56_hash" --session test-session-t56 --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t56begin.rc")" "run-t56 execution lease is acquired"
run_cli "$SUITE_TMP/t56reset.out" "$SUITE_TMP/t56reset.rc" reset-dispatch --run run-t56 --node "$t56_node" --yes --confirm-child-terminated
assert_eq "0" "$(cat "$SUITE_TMP/t56reset.rc")" "run-t56 pre-acceptance reset succeeds"
run_cli "$SUITE_TMP/t56scan1.out" "$SUITE_TMP/t56scan1.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t56
assert_eq "0" "$(cat "$SUITE_TMP/t56scan1.rc")" "run-t56 first post-reset scan succeeds"
python3 - <<'PY56A' "$SUITE_TMP/t56scan1.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
assert payload['dispatch_envelopes']==[], payload['dispatch_envelopes']
print('first-scan-no-envelope-ok')
PY56A
run_cli "$SUITE_TMP/t56scan2.out" "$SUITE_TMP/t56scan2.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t56
assert_eq "0" "$(cat "$SUITE_TMP/t56scan2.rc")" "run-t56 second post-reset scan succeeds"
python3 - <<'PY56B' "$SUITE_TMP/t56scan2.out" "$STATE/run-t56/journal.json"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
journal=json.load(open(sys.argv[2]))
assert payload['dispatch_envelopes']==[], payload['dispatch_envelopes']
assert journal['nodes']['a'].get('prior_unaccepted_execution'), 'artifact watch cleared without operator clearance'
print('persistent-artifact-watch-ok')
PY56B
run_cli "$SUITE_TMP/t56clearref.out" "$SUITE_TMP/t56clearref.rc" reset-dispatch --run run-t56 --node "$t56_node" --yes
assert_eq "1" "$(cat "$SUITE_TMP/t56clearref.rc")" "artifact watch clearance requires explicit operator confirmation"
run_cli "$SUITE_TMP/t56clear.out" "$SUITE_TMP/t56clear.rc" reset-dispatch --run run-t56 --node "$t56_node" --yes --confirm-child-terminated
assert_eq "0" "$(cat "$SUITE_TMP/t56clear.rc")" "explicit artifact watch clearance succeeds"
assert_contains "$(cat "$SUITE_TMP/t56clear.out")" '"artifact_watch_cleared":true' "artifact watch clearance is machine-visible"
run_cli "$SUITE_TMP/t56retry.out" "$SUITE_TMP/t56retry.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t56
assert_eq "0" "$(cat "$SUITE_TMP/t56retry.rc")" "post-clearance retry run succeeds"
python3 - <<'PY56ENV' "$SUITE_TMP/t56retry.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
assert len(payload['dispatch_envelopes']) == 1, payload['dispatch_envelopes']
assert payload['dispatch_envelopes'][0]['node_id'] == 'a'
print('post-clearance-envelope-ok')
PY56ENV

echo "=== T57: cleanup comment recovery uses a durable idempotency marker and fails closed on malformed probes ==="
run_cli "$SUITE_TMP/t57a.out" "$SUITE_TMP/t57a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t57 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t57a.rc")" "run-t57 approval succeeds"
python3 - <<'PY57' "$STATE/run-t57/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['nodes']['x']['issue']='https://github.com/example/repo/issues/571'
j['nodes']['x']['state']='complete'
json.dump(j,open(p,'w'),indent=2)
PY57
t57_marker=$(python3 - <<'PY57KEY'
import hashlib
key='x:complete:orchestrator-terminal:https://github.com/example/repo/issues/571'
print('orchestrator-cleanup-key: '+hashlib.sha256(key.encode()).hexdigest())
PY57KEY
)
cat > "$SUITE_TMP/mock-gh-t57" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_LOG"
if [[ "$1" == "issue" && "$2" == "view" ]]; then
  python3 - <<'PYGH'
import json,os
print(json.dumps({"comments":[{"body":"already applied\n\n<!-- "+os.environ["CLEANUP_MARKER"]+" -->"}]}))
PYGH
  exit 0
fi
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh-t57"
: > "$SUITE_TMP/gh-t57.log"
MOCK_GH_LOG="$SUITE_TMP/gh-t57.log" CLEANUP_MARKER="$t57_marker" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t57" run_cli "$SUITE_TMP/t57clean.out" "$SUITE_TMP/t57clean.rc" cleanup-issues --run run-t57 --node x
assert_eq "0" "$(cat "$SUITE_TMP/t57clean.rc")" "cleanup succeeds when the exact marker is already posted"
assert_eq "0" "$(grep -c '^issue comment ' "$SUITE_TMP/gh-t57.log")" "cleanup does not duplicate an already posted idempotent comment"
assert_contains "$(cat "$SUITE_TMP/gh-t57.log")" 'issue close https://github.com/example/repo/issues/571' "cleanup still completes the idempotent close write"
run_cli "$SUITE_TMP/t57ba.out" "$SUITE_TMP/t57ba.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t57b --yes
assert_eq "0" "$(cat "$SUITE_TMP/t57ba.rc")" "run-t57b approval succeeds"
python3 - <<'PY57B' "$STATE/run-t57b/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['nodes']['x']['issue']='https://github.com/example/repo/issues/572'
j['nodes']['x']['state']='complete'
json.dump(j,open(p,'w'),indent=2)
PY57B
cat > "$SUITE_TMP/mock-gh-t57bad" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_LOG"
if [[ "$1" == "issue" && "$2" == "view" ]]; then
  printf 'not-json\n'
  exit 0
fi
exit 0
SH
chmod +x "$SUITE_TMP/mock-gh-t57bad"
: > "$SUITE_TMP/gh-t57bad.log"
set +e
MOCK_GH_LOG="$SUITE_TMP/gh-t57bad.log" FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t57bad" run_cli "$SUITE_TMP/t57bad.out" "$SUITE_TMP/t57bad.rc" cleanup-issues --run run-t57b --node x
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t57bad.rc")" "malformed comment-idempotency probe fails cleanup closed"
assert_contains "$(cat "$SUITE_TMP/t57bad.out")" 'issue-comment-idempotency-probe' "malformed comment probe is explicitly classified"
assert_eq "0" "$(grep -c '^issue comment ' "$SUITE_TMP/gh-t57bad.log")" "malformed probe prevents a possibly duplicate comment write"

echo "=== T58: control mutation matrix refuses wrong authority without journal mutation; lease replay is exact compare-and-set ==="
run_cli "$SUITE_TMP/t58a.out" "$SUITE_TMP/t58a.rc" approve --graph "$FIXTURES/valid.json" --run run-t58 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t58a.rc")" "run-t58 approval succeeds"
run_cli "$SUITE_TMP/t58r.out" "$SUITE_TMP/t58r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t58
assert_eq "0" "$(cat "$SUITE_TMP/t58r.rc")" "run-t58 offer succeeds"
python3 - <<'PY58' "$SUITE_TMP/t58r.out" >"$SUITE_TMP/t58-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PY58
IFS=$'\t' read -r t58_node t58_dispatch t58_hash < "$SUITE_TMP/t58-env.tsv"
run_cli "$SUITE_TMP/t58begin.out" "$SUITE_TMP/t58begin.rc" begin-dispatch-execution --run run-t58 --node "$t58_node" --dispatch-id "$t58_dispatch" --envelope-sha256 "$t58_hash" --session test-session-t58 --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t58begin.rc")" "run-t58 execution lease is acquired"
t58_before=$(sha256sum "$STATE/run-t58/journal.json" | awk '{print $1}')
for verb in record-dispatch-execution-failure record-dispatch-child-exit record-heartbeat; do
  case "$verb" in
    record-dispatch-execution-failure) extra=(--process-group-empty true --detail matrix) ;;
    record-dispatch-child-exit) extra=(--process-group-empty true --exit-code 0) ;;
    record-heartbeat) extra=(--stream-offset 1) ;;
  esac
  set +e
  FEATURE_ORCHESTRATOR_CONTROL_SECRET=wrong-secret FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" "$verb" --run run-t58 --node "$t58_node" --dispatch-id "$t58_dispatch" --session test-session-t58 "${extra[@]}" >"$SUITE_TMP/t58-$verb-wrong.out" 2>&1
  wrong_rc=$?
  env -u FEATURE_ORCHESTRATOR_CONTROL_SECRET FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" "$verb" --run run-t58 --node "$t58_node" --dispatch-id "$t58_dispatch" --session test-session-t58 "${extra[@]}" >"$SUITE_TMP/t58-$verb-missing.out" 2>&1
  missing_rc=$?
  set -e
  assert_eq "1" "$wrong_rc" "$verb rejects a wrong control secret"
  assert_eq "1" "$missing_rc" "$verb rejects a missing control secret"
  assert_contains "$(cat "$SUITE_TMP/t58-$verb-wrong.out")" 'control-authorization-failed' "$verb wrong-secret refusal is classified"
done
run_cli "$SUITE_TMP/t58replay.out" "$SUITE_TMP/t58replay.rc" begin-dispatch-execution --run run-t58 --node "$t58_node" --dispatch-id "$t58_dispatch" --envelope-sha256 "$t58_hash" --session test-session-t58 --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t58replay.rc")" "exact execution-lease replay is idempotent"
run_cli "$SUITE_TMP/t58wrongpid.out" "$SUITE_TMP/t58wrongpid.rc" begin-dispatch-execution --run run-t58 --node "$t58_node" --dispatch-id "$t58_dispatch" --envelope-sha256 "$t58_hash" --session test-session-t58 --adapter-pid 999998 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "1" "$(cat "$SUITE_TMP/t58wrongpid.rc")" "execution-lease replay with a different adapter pid conflicts"
run_cli "$SUITE_TMP/t58wrongsecret.out" "$SUITE_TMP/t58wrongsecret.rc" begin-dispatch-execution --run run-t58 --node "$t58_node" --dispatch-id "$t58_dispatch" --envelope-sha256 "$t58_hash" --session test-session-t58 --adapter-pid 999999 --control-secret-sha256 0000000000000000000000000000000000000000000000000000000000000000
assert_eq "1" "$(cat "$SUITE_TMP/t58wrongsecret.rc")" "execution-lease replay with a different control-secret hash conflicts"
t58_after=$(sha256sum "$STATE/run-t58/journal.json" | awk '{print $1}')
assert_eq "$t58_before" "$t58_after" "unauthorized control mutations leave journal bytes identical"


echo "=== T59: controller-owned evidence copies are revalidated and legacy hashes are explicitly migrated ==="
run_cli "$SUITE_TMP/t59a.out" "$SUITE_TMP/t59a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t59 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t59a.rc")" "run-t59 approval succeeds"
printf '{"schema_version":1,"synthetic":true}\n' > "$SUITE_TMP/t59-receipt.json"
python3 - <<'PY59' "$STATE/run-t59/journal.json" "$SUITE_TMP/t59-receipt.json"
import json,sys
journal_path,receipt=sys.argv[1:]
j=json.load(open(journal_path))
for node in j['nodes'].values():
    node['state']='complete'
    node['evidence_class']='success'
j['nodes']['x']['terminal_receipt']=receipt
json.dump(j,open(journal_path,'w'),indent=2)
PY59
run_cli "$SUITE_TMP/t59status1.out" "$SUITE_TMP/t59status1.rc" status --run run-t59 --json
assert_eq "0" "$(cat "$SUITE_TMP/t59status1.rc")" "run-t59 first evidence status succeeds"
python3 - <<'PY59M' "$STATE/run-t59/journal.json" "$SUITE_TMP/t59-receipt.json" "$SUITE_TMP/t59status1.out"
import json,sys,hashlib
journal=json.load(open(sys.argv[1]))
expected=hashlib.sha256(open(sys.argv[2],'rb').read()).hexdigest()
assert journal['nodes']['x']['terminal_receipt_sha256'] == expected
assert any(event.get('event')=='legacy-evidence-hash-backfilled' for event in journal['reconciliation_events'])
status=json.loads(open(sys.argv[3]).read().splitlines()[0])
assert status['evidence_integrity']['ok'] is True
print('legacy-evidence-migration-ok')
PY59M
printf '{"schema_version":1,"synthetic":"tampered"}\n' > "$SUITE_TMP/t59-receipt.json"
run_cli "$SUITE_TMP/t59status2.out" "$SUITE_TMP/t59status2.rc" status --run run-t59 --json
assert_eq "0" "$(cat "$SUITE_TMP/t59status2.rc")" "run-t59 tampered evidence status remains machine-readable"
assert_contains "$(cat "$SUITE_TMP/t59status2.out")" 'controller-owned-evidence-copy-hash-mismatch' "status names controller-owned evidence tampering"
run_cli "$SUITE_TMP/t59report.out" "$SUITE_TMP/t59report.rc" final-report --run run-t59
assert_eq "0" "$(cat "$SUITE_TMP/t59report.rc")" "run-t59 final report is emitted despite evidence tampering"
assert_contains "$(cat "$SUITE_TMP/t59report.out")" '"classification":"incomplete-evidence"' "evidence tampering prevents a success classification"
assert_contains "$(cat "$SUITE_TMP/t59report.out")" '"partial":true' "evidence tampering forces a partial final report"


echo "=== T60: a post-reset exact PR remains a foreign ownership collision and blocks replacement dispatch ==="
run_cli "$SUITE_TMP/t60a.out" "$SUITE_TMP/t60a.rc" approve --graph "$FIXTURES/valid.json" --run run-t60 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t60a.rc")" "run-t60 approval succeeds"
run_cli "$SUITE_TMP/t60r.out" "$SUITE_TMP/t60r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t60
assert_eq "0" "$(cat "$SUITE_TMP/t60r.rc")" "run-t60 offer succeeds"
python3 - <<'PY60' "$SUITE_TMP/t60r.out" >"$SUITE_TMP/t60-env.tsv"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
envelope=payload['dispatch_envelopes'][0]
print(f"{envelope['node_id']}\t{envelope['dispatch_id']}\t{envelope['envelope_sha256']}")
PY60
IFS=$'\t' read -r t60_node t60_dispatch t60_hash < "$SUITE_TMP/t60-env.tsv"
run_cli "$SUITE_TMP/t60begin.out" "$SUITE_TMP/t60begin.rc" begin-dispatch-execution --run run-t60 --node "$t60_node" --dispatch-id "$t60_dispatch" --envelope-sha256 "$t60_hash" --session test-session-t60 --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t60begin.rc")" "run-t60 execution lease is acquired"
run_cli "$SUITE_TMP/t60reset.out" "$SUITE_TMP/t60reset.rc" reset-dispatch --run run-t60 --node "$t60_node" --yes --confirm-child-terminated
assert_eq "0" "$(cat "$SUITE_TMP/t60reset.rc")" "run-t60 pre-acceptance reset succeeds"
python3 - <<'PY60F' "$STATE/run-t60/journal.json" "$SUITE_TMP/reconcile-t60.json"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['a']
fixture={"schema_version":1,"issues":[],"pull_requests":[{"number":6001,"url":"https://github.com/example/repo/pull/6001","state":"OPEN","branch":node['branch'],"run_id":"run-t60","node_id":"a","graph_hash":journal['graph_hash']}],"branches":[],"worktrees":[]}
json.dump(fixture,open(sys.argv[2],'w'))
PY60F
run_cli "$SUITE_TMP/t60scan.out" "$SUITE_TMP/t60scan.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t60 --reconcile-fixture "$SUITE_TMP/reconcile-t60.json"
assert_eq "0" "$(cat "$SUITE_TMP/t60scan.rc")" "run-t60 post-reset exact-artifact scan succeeds"
python3 - <<'PY60A' "$SUITE_TMP/t60scan.out" "$STATE/run-t60/journal.json"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[0])
journal=json.load(open(sys.argv[2]))
node=journal['nodes']['a']
assert payload['dispatch_envelopes']==[], payload['dispatch_envelopes']
assert node['foreign_collision'] is True
assert node['state']=='unaccounted'
assert node.get('prior_unaccepted_execution'), 'ownership fence disappeared'
print('post-reset-exact-pr-collision-ok')
PY60A


echo "=== T61: ingestion-proof negative matrix fails before acknowledgment ==="
mkdir -p "$SUITE_TMP/t61-bin"
cat > "$SUITE_TMP/t61-bin/claude" <<'SH'
#!/usr/bin/env bash
session=""
verbose=0
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--session-id" ]]; then session="$2"; shift 2;
  elif [[ "$1" == "--verbose" ]]; then verbose=1; shift;
  else shift; fi
done
[[ "$verbose" == 1 ]] || exit 42
printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$session"
python3 - <<'PYEOF' "$SOLEUR_ORCHESTRATOR_ENVELOPE_FILE" "$SOLEUR_ORCHESTRATOR_INGESTION_PATH" "$SOLEUR_ORCHESTRATOR_ADAPTER_SESSION" "${PROOF_MODE:-exact}"
import json,hashlib,sys
envelope_file,ingestion_file,session,mode=sys.argv[1:5]
raw=open(envelope_file,'rb').read()
envelope=json.loads(raw)
digest=hashlib.sha256(raw).hexdigest()
if mode == 'missing':
    raise SystemExit(0)
if mode == 'malformed':
    open(ingestion_file,'w').write('not-json\n')
    raise SystemExit(0)
proof={"schema_version":1,"kind":"orchestrated-child-ingestion","run_id":envelope["run_id"],"node_id":envelope["node_id"],"dispatch_id":envelope["dispatch_id"],"envelope_sha256":digest,"adapter_session":session,"started_at":"2026-11-28T00:00:00Z"}
if mode == 'wrong-session': proof['adapter_session']='bogus-session'
if mode == 'wrong-dispatch': proof['dispatch_id']='bogus-dispatch'
if mode == 'wrong-envelope-hash': proof['envelope_sha256']='0'*64
open(ingestion_file,'w').write(json.dumps(proof)+'\n')
PYEOF
exit 0
SH
chmod +x "$SUITE_TMP/t61-bin/claude"
for mode in missing malformed wrong-session wrong-dispatch wrong-envelope-hash; do
  run_id="run-t61-$mode"
  run_cli "$SUITE_TMP/t61-$mode-a.out" "$SUITE_TMP/t61-$mode-a.rc" approve --graph "$FIXTURES/valid.json" --run "$run_id" --yes
  assert_eq "0" "$(cat "$SUITE_TMP/t61-$mode-a.rc")" "$run_id approval succeeds"
  run_cli "$SUITE_TMP/t61-$mode-r.out" "$SUITE_TMP/t61-$mode-r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run "$run_id"
  assert_eq "0" "$(cat "$SUITE_TMP/t61-$mode-r.rc")" "$run_id offer succeeds"
  envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/$run_id/journal.json")
  hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/$run_id/journal.json")
  set +e
  PROOF_MODE="$mode" FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 PATH="$SUITE_TMP/t61-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$envelope" --expected-sha256 "$hash" --controller "$CLI" --harness claude-code >"$SUITE_TMP/t61-$mode-adapter.out" 2>&1
  adapter_rc=$?
  set -e
  if [[ "$adapter_rc" == "0" ]]; then
    echo "  FAIL: $mode ingestion proof was accepted"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: $mode ingestion proof fails adapter acceptance"
    PASS=$((PASS + 1))
  fi
  python3 - <<'PY61' "$STATE/$run_id/journal.json" "$mode"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['a']
assert node.get('dispatch_ack') is None, node.get('dispatch_ack')
assert node['state']=='unaccounted', node['state']
assert node.get('dispatch_execution',{}).get('state')=='failed-before-acceptance', node.get('dispatch_execution')
print(sys.argv[2]+'-pre-ack-failure-ok')
PY61
done

echo "=== T62: every machine-action kind carries its exact mode and execution invariants ==="
run_cli "$SUITE_TMP/t62a.out" "$SUITE_TMP/t62a.rc" approve --graph "$FIXTURES/valid.json" --run run-t62 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t62a.rc")" "run-t62 approval succeeds"
python3 - <<'PY62' "$CLI" "$STATE" "$STATE/run-t62/journal.json" >"$SUITE_TMP/t62-matrix.out"
import copy,json,os,subprocess,sys
controller,state_root,journal_path=sys.argv[1:4]
base=json.load(open(journal_path))
base_bytes=json.dumps(base,sort_keys=True)

def write_journal(mutator):
    journal=json.loads(base_bytes)
    mutator(journal)
    json.dump(journal,open(journal_path,'w'),indent=2)

def status_node(node_id='a'):
    env=dict(os.environ)
    env['FEATURE_ORCHESTRATOR_STATE_ROOT']=state_root
    result=subprocess.run(['node',controller,'status','--run','run-t62','--json'],env=env,text=True,capture_output=True)
    assert result.returncode==0, result.stderr+result.stdout
    payload=json.loads(result.stdout.strip().splitlines()[-1])
    return next(node for node in payload['nodes'] if node['id']==node_id)

def expect(kind,node_id,mode,required=()):
    node=status_node(node_id)
    spec=node['next_action_spec']
    assert node['next_action_kind']==kind,(kind,node)
    assert spec['kind']==kind,spec
    assert spec['schema_version']==1,spec
    assert spec['execution_mode']==mode,spec
    if mode=='autonomous':
        assert spec['executable'],spec
        assert spec['argv'] and all(isinstance(item,str) and item for item in spec['argv']),spec
    else:
        assert spec['executable'] is None,spec
        assert spec['argv']==[],spec
    for key in required:
        assert key in spec,(key,spec)
    return spec

def linux_start_token(pid):
    stat=open(f'/proc/{pid}/stat').read()
    return stat[stat.rfind(')')+2:].split()[19]

def reset_node(node):
    node['state']='pending'
    node['blocker']=None
    node['next_action']='dispatch'
    node['dispatch_execution']=None
    node['dispatch_ack']=None
    node['child_exit']=None
    node['dispatch_envelope_path']='/tmp/envelope.json'
    node['dispatch_envelope_sha256']='a'*64
    node['dispatch_id']='dispatch-t62'
    node['heartbeat_at']='2099-01-01T00:00:00Z'
    node['deadline_at']='2099-01-01T00:00:00Z'

write_journal(lambda j: reset_node(j['nodes']['a']))
expect('dispatch','a','autonomous',('idempotency_key',))

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='offered')))
spec=expect('execute-dispatch','a','autonomous',('idempotency_key','env_contract'))
assert spec['argv'][0].endswith('dispatch-envelope-adapter.mjs'),spec

live_pid=os.getpid()
live_start=linux_start_token(live_pid)
write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='offered',dispatch_execution={'state':'starting','session':'session-t62','adapter_pid':live_pid,'adapter_pid_start':live_start,'lease_started_at':'2099-01-01T00:00:00Z','acceptance_deadline_at':'2099-01-01T00:00:00Z'})))
spec=expect('wait','a','passive',('wait_on','deadline_at'))
assert spec['wait_on']=='adapter-acceptance',spec

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='active',dispatch_ack={'session':'session-t62','dispatch_id':'dispatch-t62'})))
spec=expect('wait','a','passive',('wait_on','session'))
assert spec['wait_on']=='accepted-child',spec

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='active',child_exit={'exit_code':0,'process_group_empty':True},dispatch_ack={'session':'session-t62','dispatch_id':'dispatch-t62'})))
spec=expect('ingest-child-evidence','a','autonomous',('idempotency_key',))
assert spec['argv'][1]=='record-receipt',spec

write_journal(lambda j: (reset_node(j['nodes']['a']), j.update(stop_requested=True)))
expect('operator-resume','a','operator-only',('operator_command','reason'))

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='complete')))
expect('none','a','passive',('reason',))

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='stalled',dispatch_ack={'session':'session-t62','dispatch_id':'dispatch-t62'})))
expect('probe','a','operator-only',('session','heartbeat_at','deadline_at'))

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='paused-budget-capped',dispatch_ack={'session':'session-t62','dispatch_id':'dispatch-t62'})))
expect('resume-child','a','operator-only',('session','branch'))

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='unaccounted',dispatch_execution={'state':'failed-before-acceptance','session':'session-t62','adapter_pid':999999,'adapter_pid_start':'1','failure':{'detail':'matrix'}})))
spec=expect('reconcile','a','operator-only',('inspect_command','operator_command','receipt_paths','dispatch_execution'))
assert spec['inspect_command'][2]=='inspect-dispatch-execution',spec

write_journal(lambda j: (reset_node(j['nodes']['a']), j['nodes']['a'].update(state='active'), reset_node(j['nodes']['b'])))
spec=expect('wait','b','passive',('wait_on','dependency_ids'))
assert spec['wait_on']=='dependencies',spec
assert spec['dependency_ids']==['a'],spec
print('full-machine-action-matrix-ok')
PY62
assert_contains "$(cat "$SUITE_TMP/t62-matrix.out")" 'full-machine-action-matrix-ok' "all nine machine-action kinds satisfy their exact invariants"

echo "=== T63: ambiguous successful lease acquisition is recovered through inspection before spawn ==="
run_cli "$SUITE_TMP/t63a.out" "$SUITE_TMP/t63a.rc" approve --graph "$FIXTURES/valid.json" --run run-t63 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t63a.rc")" "run-t63 approval succeeds"
run_cli "$SUITE_TMP/t63r.out" "$SUITE_TMP/t63r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t63
assert_eq "0" "$(cat "$SUITE_TMP/t63r.rc")" "run-t63 offer succeeds"
t63_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t63/journal.json")
t63_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t63/journal.json")
mkdir -p "$SUITE_TMP/t63-bin"
cp "$SUITE_TMP/t42-bin/claude" "$SUITE_TMP/t63-bin/claude"
cat > "$SUITE_TMP/t63-controller-wrapper.mjs" <<'JS'
import fs from "node:fs";
import { spawnSync } from "node:child_process";
const argv = process.argv.slice(2);
const real = process.env.REAL_ORCHESTRATOR_CONTROLLER;
const countFile = process.env.T63_INSPECT_COUNT_FILE;
if (argv[0] === "begin-dispatch-execution") {
  spawnSync(process.execPath, [real, ...argv], { stdio: "ignore" });
  process.exit(1);
}
if (argv[0] === "inspect-dispatch-execution") {
  const count = fs.existsSync(countFile) ? Number(fs.readFileSync(countFile, "utf8")) : 0;
  fs.writeFileSync(countFile, String(count + 1));
  if (count === 0) process.exit(1);
}
const result = spawnSync(process.execPath, [real, ...argv], { stdio: "inherit" });
process.exit(result.status ?? 1);
JS
: > "$SUITE_TMP/t63-inspect-count"
set +e
T63_INSPECT_COUNT_FILE="$SUITE_TMP/t63-inspect-count" FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 REAL_ORCHESTRATOR_CONTROLLER="$CLI" PATH="$SUITE_TMP/t63-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t63_envelope" --expected-sha256 "$t63_hash" --controller "$SUITE_TMP/t63-controller-wrapper.mjs" --harness claude-code >"$SUITE_TMP/t63adapter.out" 2>&1
t63_adapter_rc=$?
set -e
assert_eq "0" "$t63_adapter_rc" "ambiguous successful lease acquisition is recovered"
assert_contains "$(cat "$SUITE_TMP/t63adapter.out")" 'dispatch-adapter-acceptance' "recovered lease still reaches dispatch acceptance"
if grep -q 'dispatch-adapter-lease-failure' "$SUITE_TMP/t63adapter.out"; then
  echo "  FAIL: ambiguous successful lease was misclassified as lease failure"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: ambiguous successful lease is not misclassified as failure"
  PASS=$((PASS + 1))
fi
python3 - <<'PY63' "$STATE/run-t63/journal.json" "$SUITE_TMP/t63-inspect-count"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['a']
assert node['state']=='active', node['state']
assert node.get('dispatch_ack'), 'missing dispatch ack'
assert int(open(sys.argv[2]).read()) >= 3, 'missing recovery retry or pre-spawn lease fence inspection'
print('ambiguous-lease-recovery-ok')
PY63

echo "=== T64: post-ack orphaned children are controller-readopted through durable process identity ==="
run_cli "$SUITE_TMP/t64a.out" "$SUITE_TMP/t64a.rc" approve --graph "$FIXTURES/valid.json" --run run-t64 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t64a.rc")" "run-t64 approval succeeds"
run_cli "$SUITE_TMP/t64r.out" "$SUITE_TMP/t64r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t64
assert_eq "0" "$(cat "$SUITE_TMP/t64r.rc")" "run-t64 offer succeeds"
t64_envelope=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_path"])' "$STATE/run-t64/journal.json")
t64_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t64/journal.json")
mkdir -p "$SUITE_TMP/t64-bin"
cat > "$SUITE_TMP/t64-bin/claude" <<'SH'
#!/usr/bin/env bash
session=""
verbose=0
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--session-id" ]]; then session="$2"; shift 2;
  elif [[ "$1" == "--verbose" ]]; then verbose=1; shift;
  else shift; fi
done
[[ "$verbose" == 1 ]] || exit 42
printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$session"
python3 - <<'PYEOF' "$SOLEUR_ORCHESTRATOR_ENVELOPE_FILE" "$SOLEUR_ORCHESTRATOR_INGESTION_PATH" "$SOLEUR_ORCHESTRATOR_ADAPTER_SESSION"
import json,hashlib,os,sys
envelope_file,ingestion_file,session=sys.argv[1:4]
raw=open(envelope_file,'rb').read()
envelope=json.loads(raw)
digest=hashlib.sha256(raw).hexdigest()
assert os.environ.get('SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256') == digest
proof={"schema_version":1,"kind":"orchestrated-child-ingestion","run_id":envelope["run_id"],"node_id":envelope["node_id"],"dispatch_id":envelope["dispatch_id"],"envelope_sha256":digest,"adapter_session":session,"started_at":"2026-11-28T00:00:00Z"}
open(ingestion_file,'w').write(json.dumps(proof)+'\n')
PYEOF
for index in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  printf '{"type":"assistant","session_id":"%s","index":%s}\n' "$session" "$index"
  sleep 0.2
done
exit 0
SH
chmod +x "$SUITE_TMP/t64-bin/claude"
FEATURE_ORCHESTRATOR_ADAPTER_STARTUP_GRACE_MS=10 PATH="$SUITE_TMP/t64-bin:$PATH" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope "$t64_envelope" --expected-sha256 "$t64_hash" --controller "$CLI" --harness claude-code >"$SUITE_TMP/t64adapter.out" 2>&1 &
t64_adapter_pid=$!
for _ in $(seq 1 100); do
  grep -q 'dispatch-adapter-acceptance' "$SUITE_TMP/t64adapter.out" 2>/dev/null && break
  sleep 0.05
done
grep -q 'dispatch-adapter-acceptance' "$SUITE_TMP/t64adapter.out" || { echo "FATAL: t64 adapter did not accept" >&2; exit 2; }
t64_child_pid=$(python3 - <<'PY64PID' "$SUITE_TMP/t64adapter.out"
import json,sys
for line in open(sys.argv[1]):
    if 'dispatch-adapter-acceptance' in line:
        print(json.loads(line)['pid'])
        break
PY64PID
)
kill -9 "$t64_adapter_pid" 2>/dev/null || true
wait "$t64_adapter_pid" 2>/dev/null || true
run_cli "$SUITE_TMP/t64status1.out" "$SUITE_TMP/t64status1.rc" status --run run-t64 --json
assert_eq "0" "$(cat "$SUITE_TMP/t64status1.rc")" "controller can re-adopt a live post-ack orphan"
python3 - <<'PY64LIVE' "$STATE/run-t64/journal.json" "$t64_child_pid"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['a']
ack=node['dispatch_ack']
assert ack['supervision_contract']=='adapter-v1', ack
assert ack['child_pid']==int(sys.argv[2]), (ack,sys.argv[2])
assert ack['child_log'] and ack['control_file'] and ack['ingestion_file'], ack
assert node['state']=='active', node['state']
assert node.get('child_supervision_owner')=='controller-readopted', node.get('child_supervision_owner')
assert 'child_exit' not in node or node['child_exit'] is None, node.get('child_exit')
events=[event['event'] for event in journal['reconciliation_events'] if event.get('node_id')=='a']
assert 'adapter-orphan-readopted' in events, events
assert 'readopted-child-stream-progress' in events, events
print('post-ack-live-readoption-ok')
PY64LIVE
for _ in $(seq 1 100); do
  [[ ! -d "/proc/$t64_child_pid" ]] && break
  sleep 0.05
done
[[ ! -d "/proc/$t64_child_pid" ]] || { echo "FATAL: t64 child did not exit" >&2; exit 2; }
run_cli "$SUITE_TMP/t64status2.out" "$SUITE_TMP/t64status2.rc" status --run run-t64 --json
assert_eq "0" "$(cat "$SUITE_TMP/t64status2.rc")" "controller can reconcile post-ack orphan process exit"
python3 - <<'PY64EXIT' "$STATE/run-t64/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['a']
exit_evidence=node.get('child_exit')
assert exit_evidence, 'missing orphan child exit evidence'
assert exit_evidence['exit_code'] is None, exit_evidence
assert exit_evidence['exit_code_known'] is False, exit_evidence
assert exit_evidence['process_group_empty'] is True, exit_evidence
assert exit_evidence['observation']=='controller-orphan-readoption-process-absent', exit_evidence
events=[event['event'] for event in journal['reconciliation_events'] if event.get('node_id')=='a']
assert 'orphan-child-exit-observed' in events, events
print('post-ack-orphan-exit-reconciliation-ok')
PY64EXIT

echo "=== T65: crashed issue recovery paginates the live author fallback without recreating exact issues ==="
python3 - <<'PY65GRAPH' "$FIXTURES/valid.json" "$SUITE_TMP/independent-t65.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='6'+g['origin']['design_sha256'][1:]
node=g['nodes'][0]
node.update(id='x',title='Ship x',scope='Implement x',depends_on=[],file_hints=['x/'],acceptance=['x passes'])
g['nodes']=[node]
json.dump(g,open(out,'w'))
PY65GRAPH
run_cli "$SUITE_TMP/t65a.out" "$SUITE_TMP/t65a.rc" approve --graph "$SUITE_TMP/independent-t65.json" --run run-t65 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t65a.rc")" "run-t65 approval succeeds"
python3 - <<'PY65MARKER' "$STATE/run-t65/journal.json"
import json,sys
p=sys.argv[1]
j=json.load(open(p))
j['issue_creation']={'pid':99999999,'pid_start':None,'node_ids':['x'],'started_at':'2026-11-28T00:00:00Z'}
open(p,'w').write(json.dumps(j,indent=2)+'\n')
PY65MARKER
node "$CLI" preview --graph "$SUITE_TMP/independent-t65.json" --run run-t65 >"$SUITE_TMP/t65-preview.json"
python3 - <<'PY65WRITE' "$SUITE_TMP/t65-preview.json" "$SUITE_TMP/t65-body" "$SUITE_TMP/t65-title"
import json,sys
preview=json.load(open(sys.argv[1]))
write=next(item for item in preview['public_writes'] if item['node_id']=='x')
open(sys.argv[2],'w').write(write['body'])
open(sys.argv[3],'w').write(write['title'])
PY65WRITE
cat > "$SUITE_TMP/mock-gh-t65" <<'SH'
#!/usr/bin/env python3
import json,os,sys
log=os.environ.get('MOCK_GH_LOG')
if log:
    with open(log,'a') as out: out.write(' '.join(sys.argv[1:])+'\n')
args=sys.argv[1:]
if len(args)>=2 and args[0]=='api' and args[1]=='repos/:owner/:repo':
    print(json.dumps({'full_name':'example/repo','default_branch':'main'}))
elif len(args)>=2 and args[0]=='api' and args[1].startswith('search/issues?'):
    print(json.dumps([{'total_count':0,'incomplete_results':False,'items':[]}]))
elif len(args)>=2 and args[0]=='api' and args[1]=='user':
    print(json.dumps({'login':'orchestrator-bot'}))
elif len(args)>=2 and args[0]=='api' and args[1].startswith('repos/:owner/:repo/issues?creator=orchestrator-bot'):
    body=open(os.environ['MOCK_T65_BODY']).read()
    title=open(os.environ['MOCK_T65_TITLE']).read()
    def issue(number):
        return {'number':number,'title':title,'body':body,'html_url':f'https://github.com/example/repo/issues/{number}','state':'open'}
    unrelated={'number':790,'title':'unrelated','body':'unrelated','html_url':'https://github.com/example/repo/issues/790','state':'open'}
    print(json.dumps([[unrelated],[issue(812),issue(811)]]))
elif len(args)>=2 and args[0]=='pr' and args[1]=='list':
    print('[]')
elif len(args)>=2 and args[0]=='issue' and args[1]=='create':
    print('unexpected issue recreation',file=sys.stderr)
    sys.exit(1)
else:
    print('[]')
SH
chmod +x "$SUITE_TMP/mock-gh-t65"
mkdir -p "$SUITE_TMP/t65-remote.git" "$SUITE_TMP/t65-repo"
git init -q --bare "$SUITE_TMP/t65-remote.git"
git -C "$SUITE_TMP/t65-repo" init -q
git -C "$SUITE_TMP/t65-repo" remote add origin "$SUITE_TMP/t65-remote.git"
: > "$SUITE_TMP/gh-t65.log"
set +e
(
  cd "$SUITE_TMP/t65-repo" || exit 99
  MOCK_T65_BODY="$SUITE_TMP/t65-body" MOCK_T65_TITLE="$SUITE_TMP/t65-title" MOCK_GH_LOG="$SUITE_TMP/gh-t65.log" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t65" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t65.json" --run run-t65 >"$SUITE_TMP/t65run.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t65run.rc"
)
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t65run.rc")" "live author fallback recovery succeeds"
assert_contains "$(cat "$SUITE_TMP/gh-t65.log")" 'api user' "crash recovery queries the live author identity"
assert_contains "$(cat "$SUITE_TMP/gh-t65.log")" 'issues?creator=orchestrator-bot' "crash recovery paginates the author fallback"
python3 - <<'PY65ASSERT' "$STATE/run-t65/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['x']
assert node['issue']=='https://github.com/example/repo/issues/811', node['issue']
assert node.get('duplicate_issues')==['https://github.com/example/repo/issues/812'], node.get('duplicate_issues')
events=[event['event'] for event in journal['reconciliation_events'] if event.get('node_id')=='x']
assert 'adopted-issue' in events, events
assert 'duplicate-exact-issue' in events, events
assert not journal.get('issue_creation_recovery'), journal.get('issue_creation_recovery')
events=[event['event'] for event in journal['reconciliation_events']]
assert 'issue-creation-recovery-complete' in events, events
print('live-author-fallback-pagination-ok')
PY65ASSERT
: > "$SUITE_TMP/gh-t65.log"
set +e
(
  cd "$SUITE_TMP/t65-repo" || exit 99
  MOCK_T65_BODY="$SUITE_TMP/t65-body" MOCK_T65_TITLE="$SUITE_TMP/t65-title" MOCK_GH_LOG="$SUITE_TMP/gh-t65.log" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t65" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t65.json" --run run-t65 >"$SUITE_TMP/t65rerun.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t65rerun.rc"
)
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t65rerun.rc")" "durable author fallback recovery rerun succeeds"
if grep -q 'api user' "$SUITE_TMP/gh-t65.log"; then
  echo "  FAIL: completed exact-issue recovery still uses the broad author fallback"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: completed exact-issue recovery no longer needs the broad author fallback"
  PASS=$((PASS + 1))
fi
if grep -q 'issue create' "$SUITE_TMP/gh-t65.log"; then
  echo "  FAIL: paginated live author fallback recreated an exact crashed issue"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: paginated live author fallback does not recreate an exact crashed issue"
  PASS=$((PASS + 1))
fi

echo "=== T66: production-shaped postmerge CI evidence is event-scoped, paginated, and fail-closed ==="
python3 - <<'PY66' "$CLI" "$FIXTURES/valid.json" "$STATE" "$SUITE_TMP" >"$SUITE_TMP/t66-matrix.out"
import hashlib,json,os,stat,subprocess,sys
controller,fixture,state_root,tmp=sys.argv[1:5]
merge_sha='0123456789abcdef0123456789abcdef01234567'
head_sha='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
control_hash=hashlib.sha256(b'test-control-secret').hexdigest()

mock_path=os.path.join(tmp,'mock-gh-t66')
mock_source='''#!/usr/bin/env python3
import hashlib,json,os,sys
config=json.load(open(os.environ["T66_CONFIG"]))
args=sys.argv[1:]
joined=" ".join(args)
def emit(payload):
    print(json.dumps(payload))
def transport_or_payload(name,payload):
    mode=config.get(name+"_mode","ok")
    if mode=="transport":
        print(f"{name} transport failure",file=sys.stderr)
        sys.exit(1)
    emit(payload)
if len(args)>=2 and args[0]=="pr" and args[1]=="view":
    graph_file=os.path.join(os.environ["FEATURE_ORCHESTRATOR_STATE_ROOT"],config["run_id"],"approved-graph.json")
    graph_hash=hashlib.sha256(open(graph_file,"rb").read()).hexdigest()
    body=f"feature-orchestrator run: {config['run_id']}\\nnode: a\\ngraph sha256: {graph_hash}"
    files=[{"path":config["changed_path"]}]
    emit({"number":config["pr"],"url":f"https://github.com/example/repo/pull/{config['pr']}","state":"MERGED","mergedAt":"2026-11-28T00:00:00Z","mergeCommit":{"oid":config["merge_sha"]},"headRefName":config["branch"],"baseRefName":"main","headRefOid":config["head_sha"],"body":body,"changedFiles":1,"isCrossRepository":False,"files":files})
elif args == ["api","repos/:owner/:repo"]:
    emit({"full_name":"example/repo","default_branch":"main"})
elif args == ["api",f"repos/:owner/:repo/compare/{config['merge_sha']}...main"]:
    transport_or_payload("compare",{"status":"ahead"})
elif args == ["api","repos/:owner/:repo/rules/branches/main","--paginate","--slurp"]:
    transport_or_payload("rules",config["rules_payload"])
elif args == ["api",f"repos/:owner/:repo/actions/runs?event=push&head_sha={config['merge_sha']}&branch=main&per_page=100","--paginate","--slurp"]:
    transport_or_payload("push",config["push_payload"])
elif args == ["api",f"repos/:owner/:repo/commits/{config['head_sha']}/check-runs?per_page=100&filter=all","--paginate","--slurp"]:
    transport_or_payload("checks",config["checks_payload"])
else:
    print("unexpected gh argv: "+joined,file=sys.stderr)
    sys.exit(1)
'''
with open(mock_path,'w') as out:
    out.write(mock_source)
os.chmod(mock_path,os.stat(mock_path).st_mode|stat.S_IXUSR|stat.S_IXGRP|stat.S_IXOTH)

def check_run(name,app_id,row_id,conclusion='success',suite=None):
    return {'name':name,'status':'completed','conclusion':conclusion,'head_sha':head_sha,'started_at':'2026-11-27T23:55:00Z','completed_at':'2026-11-27T23:59:00Z','id':row_id,'app':{'id':app_id},'check_suite':{'id':suite or row_id}}

def base_config(run_id,pr,branch):
    return {
        'run_id':run_id,'pr':pr,'branch':branch,'merge_sha':merge_sha,'head_sha':head_sha,'changed_path':'plugins/soleur/skills/alpha/SKILL.md',
        'rules_payload':[[{'type':'required_status_checks','parameters':{'required_status_checks':[{'context':'ci','integration_id':123},{'context':'oracle-review-required','integration_id':456}]}},{'type':'merge_queue'}]],
        'checks_payload':[{'total_count':2,'check_runs':[check_run('ci',123,101,suite=101)]},{'total_count':2,'check_runs':[check_run('oracle-review-required',456,102,suite=102)]}],
        'push_payload':[{'total_count':1,'workflow_runs':[{'id':501,'head_sha':merge_sha,'event':'push','head_branch':'main','status':'completed','conclusion':'success','created_at':'2026-11-28T00:01:00Z','updated_at':'2026-11-28T00:05:00Z','check_suite_id':501}]}]
    }

def output_json(result):
    lines=[line for line in result.stdout.splitlines() if line.strip()]
    return json.loads(lines[-1])

def cli(args,config_file=None):
    env=os.environ.copy()
    env.update({'FEATURE_ORCHESTRATOR_CONTROL_SECRET':'test-control-secret','FEATURE_ORCHESTRATOR_GH_BIN':mock_path,'FEATURE_ORCHESTRATOR_STATE_ROOT':state_root})
    if config_file: env['T66_CONFIG']=config_file
    return subprocess.run(['node',controller,*args],env=env,text=True,capture_output=True)

def require_ok(result,label):
    assert result.returncode==0,(label,result.returncode,result.stdout,result.stderr)

def setup_case(case,index):
    run_id=f'run-t66-{case}'
    pr=6600+index
    branch=f'feat-orc-{run_id}-a'
    result=cli(['approve','--graph',fixture,'--run',run_id,'--yes'])
    require_ok(result,f'{case} approve')
    result=cli(['run','--offline-mock','--graph',fixture,'--run',run_id])
    require_ok(result,f'{case} run')
    payload=output_json(result)
    envelope=payload['dispatch_envelopes'][0]
    dispatch=envelope['dispatch_id']
    session=f't66-session-{case}'
    common=['--run',run_id,'--node','a','--dispatch-id',dispatch]
    result=cli(['begin-dispatch-execution',*common,'--session',session,'--envelope-sha256',envelope['envelope_sha256'],'--adapter-pid','999999','--control-secret-sha256',control_hash])
    require_ok(result,f'{case} begin')
    result=cli(['record-dispatch-ack',*common,'--session',session,'--envelope-sha256',envelope['envelope_sha256'],'--child-pid','999999','--child-pgid','999999','--child-pid-start','12345'])
    require_ok(result,f'{case} ack')
    result=cli(['record-dispatch-child-exit',*common,'--session',session,'--process-group-empty','true','--exit-code','0'])
    require_ok(result,f'{case} exit')
    receipt={'schema_version':1,'run_id':run_id,'node_id':'a','branch':branch,'pr':pr,'merge_sha':merge_sha,'terminal_state':'complete','finished_at':'2026-11-28T00:00:00Z','dispatch_id':dispatch}
    postmerge={'schema_version':1,'pr':pr,'branch':branch,'merge_commit':merge_sha,'status':'pass','ci_on_main':'pass','production_health':'skipped','live_verification':'skipped','verified_at':'2026-11-28T00:00:00Z','blocking_failures':[],'changed_paths':['plugins/soleur/skills/alpha/SKILL.md']}
    receipt_path=os.path.join(tmp,f'receipt-t66-{case}.json')
    postmerge_path=os.path.join(tmp,f'postmerge-t66-{case}.json')
    open(receipt_path,'w').write(json.dumps(receipt)+'\n')
    open(postmerge_path,'w').write(json.dumps(postmerge)+'\n')
    config=base_config(run_id,pr,branch)
    config_path=os.path.join(tmp,f't66-{case}-config.json')
    return run_id,pr,branch,receipt_path,postmerge_path,config,config_path

scenarios=[]
def add(case,expect,mutator=None,mode=None):
    scenarios.append((case,expect,mutator or (lambda config: None),mode or {}))

def push_multipage(c):
    second=dict(c['push_payload'][0]['workflow_runs'][0])
    second['id']=502
    second['check_suite_id']=502
    c['push_payload']=[c['push_payload'][0],{'total_count':1,'workflow_runs':[second]}]
    for page in c['push_payload']: page['total_count']=2
add('multipage-success','__complete__',push_multipage)
add('oracle-missing','required-check-absent-at-merge:oracle-review-required',lambda c: c.update(checks_payload=[{'total_count':1,'check_runs':[check_run('ci',123,101,suite=101)]}]))
def oracle_red(c):
    c['checks_payload'][1]['check_runs'][0]['conclusion']='failure'
add('oracle-red','required-check-not-green-at-merge:oracle-review-required:failure',oracle_red)
def merge_queue_only(c):
    c['push_payload'][0]['workflow_runs'][0]['event']='merge_group'
add('merge-queue-only','postmerge-ci-main-push-runs-missing',merge_queue_only)
add('missing-push','postmerge-ci-main-push-runs-missing',lambda c: c['push_payload'][0].update(workflow_runs=[],total_count=0))
def push_late_failure(c):
    second=dict(c['push_payload'][0]['workflow_runs'][0])
    second.update(id=502,check_suite_id=502,conclusion='failure')
    c['push_payload']=[c['push_payload'][0],{'total_count':2,'workflow_runs':[second]}]
    c['push_payload'][0]['total_count']=2
add('push-late-failure','postmerge-ci-main-push-run-not-passing:502:failure',push_late_failure)
def push_duplicate_hides_failure(c):
    row=dict(c['push_payload'][0]['workflow_runs'][0])
    c['push_payload']=[{'total_count':2,'workflow_runs':[row]},{'total_count':2,'workflow_runs':[dict(row)]}]
add('push-duplicate-drift','postmerge-push-runs-duplicate-row-id:501',push_duplicate_hides_failure)
def checks_duplicate_hides_failure(c):
    ci=check_run('ci',123,101,suite=101)
    oracle=check_run('oracle-review-required',456,102,suite=102)
    c['checks_payload']=[{'total_count':3,'check_runs':[ci]},{'total_count':3,'check_runs':[oracle,dict(oracle)]}]
add('checks-duplicate-drift','check-runs-duplicate-row-id:102',checks_duplicate_hides_failure)
add('push-count-incomplete','postmerge-ci-push-runs-malformed',lambda c: c['push_payload'][0].update(total_count=2))
add('checks-count-incomplete','ci-check-runs-malformed',lambda c: c['checks_payload'][0].update(total_count=3))
add('push-transport','postmerge-ci-push-runs-transport-failure',None,{'push_mode':'transport'})
add('checks-transport','ci-check-runs-transport-failure',None,{'checks_mode':'transport'})
add('checks-shape','ci-check-runs-malformed',lambda c: c.update(checks_payload=[{'wrong_shape':[]}]))
add('checks-empty','ci-check-runs-missing',lambda c: c.update(checks_payload=[{'total_count':0,'check_runs':[]}]))
add('rules-transport','ci-required-rules-transport-failure',None,{'rules_mode':'transport'})
add('rules-shape','ci-required-rules-malformed',lambda c: c.update(rules_payload={'not':'pages'}))

for index,(case,expect,mutator,modes) in enumerate(scenarios):
    run_id,pr,branch,receipt_path,postmerge_path,config,config_path=setup_case(case,index)
    mutator(config)
    config.update(modes)
    open(config_path,'w').write(json.dumps(config))
    result=cli(['record-receipt','--run',run_id,'--node','a','--receipt',receipt_path,'--postmerge-artifact',postmerge_path,'--pr',str(pr)],config_path)
    require_ok(result,f'{case} record')
    payload=output_json(result)
    reasons=';'.join(payload.get('evidence',{}).get('reasons',[]))
    if expect=='__complete__':
        assert payload['state']=='complete',(case,payload)
        assert payload['evidence']['class']=='success',(case,payload)
    else:
        assert payload['state']!='complete',(case,payload['state'],reasons)
        assert expect in reasons,(case,expect,reasons,payload)
print('production-postmerge-ci-matrix-ok')
PY66
assert_contains "$(cat "$SUITE_TMP/t66-matrix.out")" 'production-postmerge-ci-matrix-ok' "production-shaped postmerge CI matrix passes"



echo "=== T67: dispatch acknowledgment is first-write immutable and exact replay is idempotent ==="
run_cli "$SUITE_TMP/t67a.out" "$SUITE_TMP/t67a.rc" approve --graph "$FIXTURES/valid.json" --run run-t67 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t67a.rc")" "run-t67 approval succeeds"
run_cli "$SUITE_TMP/t67r.out" "$SUITE_TMP/t67r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t67
assert_eq "0" "$(cat "$SUITE_TMP/t67r.rc")" "run-t67 offer succeeds"
ack_offered run-t67 "$SUITE_TMP/t67r.out" t67
t67_dispatch_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_id"])' "$STATE/run-t67/journal.json")
t67_session=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_ack"]["session"])' "$STATE/run-t67/journal.json")
t67_hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["nodes"]["a"]["dispatch_envelope_sha256"])' "$STATE/run-t67/journal.json")
t67_count_before=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ledger"]["approved_dispatch_count"])' "$STATE/run-t67/journal.json")
run_cli "$SUITE_TMP/t67replay.out" "$SUITE_TMP/t67replay.rc" record-dispatch-ack --run run-t67 --node a --dispatch-id "$t67_dispatch_id" --envelope-sha256 "$t67_hash" --session "$t67_session" --child-pid 4242 --child-pgid 4242 --child-pid-start 12345
assert_eq "0" "$(cat "$SUITE_TMP/t67replay.rc")" "exact dispatch-ack replay succeeds idempotently"
assert_contains "$(cat "$SUITE_TMP/t67replay.out")" '"idempotent_replay":true' "exact dispatch-ack replay is explicit"
t67_count_after=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ledger"]["approved_dispatch_count"])' "$STATE/run-t67/journal.json")
assert_eq "$t67_count_before" "$t67_count_after" "exact dispatch-ack replay does not inflate dispatch accounting"
run_cli "$SUITE_TMP/t67mut.out" "$SUITE_TMP/t67mut.rc" record-dispatch-ack --run run-t67 --node a --dispatch-id "$t67_dispatch_id" --envelope-sha256 "$t67_hash" --session "$t67_session" --child-pid 4242 --child-pgid 4242 --child-pid-start 12346
assert_eq "1" "$(cat "$SUITE_TMP/t67mut.rc")" "contradictory dispatch-ack replay is refused"
assert_contains "$(cat "$SUITE_TMP/t67mut.out")" 'dispatch-ack-immutable' "contradictory dispatch-ack replay is classified"
python3 - <<'PY67' "$STATE/run-t67/journal.json"
import json,sys
ack=json.load(open(sys.argv[1]))['nodes']['a']['dispatch_ack']
assert ack['child_pid_start']=='12345',ack
print('dispatch-ack-immutability-ok')
PY67


echo "=== T68: degraded-sequential machine actions remain owned while a child is nonterminal ==="
run_cli "$SUITE_TMP/t68a.out" "$SUITE_TMP/t68a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t68 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t68a.rc")" "run-t68 approval succeeds"
run_cli "$SUITE_TMP/t68r.out" "$SUITE_TMP/t68r.rc" run --offline-mock --graph "$SUITE_TMP/independent.json" --run run-t68
assert_eq "0" "$(cat "$SUITE_TMP/t68r.rc")" "run-t68 offers both independent nodes"
python3 - <<'PY68ENV' "$STATE/run-t68/journal.json" >"$SUITE_TMP/t68-env.tsv"
import json,sys
node=json.load(open(sys.argv[1]))['nodes']['x']
print(f"{node['dispatch_id']}	{node['dispatch_envelope_sha256']}")
PY68ENV
IFS=$'	' read -r t68_dispatch t68_hash < "$SUITE_TMP/t68-env.tsv"
run_cli "$SUITE_TMP/t68status0.out" "$SUITE_TMP/t68status0.rc" status --run run-t68 --json
python3 - <<'PY68INITIAL' "$SUITE_TMP/t68status0.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[-1])
nodes={node['id']:node for node in payload['nodes']}
assert nodes['x']['next_action_spec']['execution_mode']=='autonomous',nodes['x']['next_action_spec']
assert nodes['y']['next_action_spec']['execution_mode']=='passive',nodes['y']['next_action_spec']
assert nodes['y']['next_action_spec']['blocked_by']=='x',nodes['y']['next_action_spec']
PY68INITIAL
run_cli "$SUITE_TMP/t68begin.out" "$SUITE_TMP/t68begin.rc" begin-dispatch-execution --run run-t68 --node x --dispatch-id "$t68_dispatch" --envelope-sha256 "$t68_hash" --session test-session-t68-x --adapter-pid 999999 --control-secret-sha256 d3a736e05e84d8f17decac4eba3dee668372eeb360e4ec3dac1db9b05f0ec363
assert_eq "0" "$(cat "$SUITE_TMP/t68begin.rc")" "run-t68 x execution lease is acquired"
run_cli "$SUITE_TMP/t68ack.out" "$SUITE_TMP/t68ack.rc" record-dispatch-ack --run run-t68 --node x --dispatch-id "$t68_dispatch" --envelope-sha256 "$t68_hash" --session test-session-t68-x --child-pid 4242 --child-pgid 4242 --child-pid-start 12345
assert_eq "0" "$(cat "$SUITE_TMP/t68ack.rc")" "run-t68 x dispatch acknowledgment succeeds"
run_cli "$SUITE_TMP/t68status1.out" "$SUITE_TMP/t68status1.rc" status --run run-t68 --json
python3 - <<'PY68ACTIVE' "$SUITE_TMP/t68status1.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[-1])
nodes={node['id']:node for node in payload['nodes']}
assert nodes['x']['state']=='active',nodes['x']
assert nodes['y']['next_action_kind']=='execute-dispatch',nodes['y']
assert nodes['y']['next_action_spec']['execution_mode']=='passive',nodes['y']['next_action_spec']
assert nodes['y']['next_action_spec']['blocked_by']=='x',nodes['y']['next_action_spec']
print('degraded-sequential-progression-ok')
PY68ACTIVE
python3 - <<'PY68UNACCOUNTED' "$STATE/run-t68/journal.json"
import json,sys
p=sys.argv[1]
journal=json.load(open(p))
journal['nodes']['x']['state']='unaccounted'
journal['nodes']['x']['blocker']='missing-or-ambiguous-terminal-evidence'
json.dump(journal,open(p,'w'),indent=2)
PY68UNACCOUNTED
run_cli "$SUITE_TMP/t68status2.out" "$SUITE_TMP/t68status2.rc" status --run run-t68 --json
python3 - <<'PY68BLOCKED' "$SUITE_TMP/t68status2.out"
import json,sys
payload=json.loads(open(sys.argv[1]).read().splitlines()[-1])
nodes={node['id']:node for node in payload['nodes']}
assert nodes['y']['next_action_spec']['execution_mode']=='passive',nodes['y']['next_action_spec']
assert nodes['y']['next_action_spec']['blocked_by']=='x',nodes['y']['next_action_spec']
print('degraded-sequential-unaccounted-owner-ok')
PY68BLOCKED


echo "=== T69: issue creation compare-and-set cannot be overwritten inside the apply critical section ==="
run_cli "$SUITE_TMP/t69a.out" "$SUITE_TMP/t69a.rc" approve --graph "$SUITE_TMP/independent.json" --run run-t69 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t69a.rc")" "run-t69 approval succeeds"
sleep 30 & t69_pid=$!
t69_start=$(python3 - <<'PY69START' "$t69_pid"
import sys
stat=open(f'/proc/{sys.argv[1]}/stat').read()
print(stat[stat.rfind(')')+2:].split()[19])
PY69START
)
python3 - <<'PY69MARKER' "$STATE/run-t69/journal.json" "$t69_pid" "$t69_start"
import json,sys
p,pid,start=sys.argv[1:]
journal=json.load(open(p))
journal['issue_creation']={'creation_id':'preexisting-t69','pid':int(pid),'pid_start':start,'node_ids':['x','y'],'started_at':'2026-11-28T00:00:00Z'}
open(p,'w').write(json.dumps(journal,indent=2)+'\n')
PY69MARKER
run_cli "$SUITE_TMP/t69apply.out" "$SUITE_TMP/t69apply.rc" run-apply-internal --run run-t69 --graph "$SUITE_TMP/independent.json" --write-issues --scheduling-pass 0 --creator-pid $$
assert_eq "0" "$(cat "$SUITE_TMP/t69apply.rc")" "apply internal verb returns machine output for existing issue creation ownership"
assert_contains "$(cat "$SUITE_TMP/t69apply.out")" '"issueCreationBusy":true' "apply compare-and-set refuses to overwrite issue creation ownership"
python3 - <<'PY69ASSERT' "$STATE/run-t69/journal.json"
import json,sys
marker=json.load(open(sys.argv[1]))['issue_creation']
assert marker['creation_id']=='preexisting-t69',marker
print('issue-creation-cas-ok')
PY69ASSERT
kill "$t69_pid" 2>/dev/null || true
wait "$t69_pid" 2>/dev/null || true


echo "=== T70: production/live negative testimony is unaccounted, never immutable terminal failure ==="
run_cli "$SUITE_TMP/t70a.out" "$SUITE_TMP/t70a.rc" approve --graph "$FIXTURES/valid.json" --run run-t70 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t70a.rc")" "run-t70 approval succeeds"
run_cli "$SUITE_TMP/t70r.out" "$SUITE_TMP/t70r.rc" run --offline-mock --graph "$FIXTURES/valid.json" --run run-t70
assert_eq "0" "$(cat "$SUITE_TMP/t70r.rc")" "run-t70 dispatch succeeds"
ack_offered run-t70 "$SUITE_TMP/t70r.out" t70
cat > "$SUITE_TMP/receipt-t70.json" <<'JSON'
{"schema_version":1,"run_id":"run-t70","node_id":"a","branch":"feat-orc-run-t70-a","pr":70,"merge_sha":"0123456789abcdef0123456789abcdef01234567","terminal_state":"failed-permanent","finished_at":"2026-11-28T00:00:00Z"}
JSON
inject_dispatch_id run-t70 a "$SUITE_TMP/receipt-t70.json"
cat > "$SUITE_TMP/postmerge-t70.json" <<'JSON'
{"schema_version":1,"pr":70,"branch":"feat-orc-run-t70-a","merge_commit":"0123456789abcdef0123456789abcdef01234567","status":"pass","ci_on_main":"pass","production_health":"failed","live_verification":"skipped","verified_at":"2026-11-28T00:00:00Z","blocking_failures":[],"changed_paths":["plugins/soleur/skills/alpha/SKILL.md"]}
JSON
run_cli "$SUITE_TMP/t70rec.out" "$SUITE_TMP/t70rec.rc" record-receipt --run run-t70 --node a --receipt "$SUITE_TMP/receipt-t70.json" --postmerge-artifact "$SUITE_TMP/postmerge-t70.json" --pr 70
assert_eq "0" "$(cat "$SUITE_TMP/t70rec.rc")" "uncorroborated negative testimony is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t70rec.out")" '"class":"uncorroborated-negative-testimony"' "production/live testimony has a closed non-authority evidence class"
assert_contains "$(cat "$SUITE_TMP/t70rec.out")" '"state":"unaccounted"' "production/live testimony cannot immutable-terminalize the node"
if grep -q '"state":"failed-permanent"' "$SUITE_TMP/t70rec.out"; then
  echo "  FAIL: uncorroborated production/live testimony terminalized the node as failed-permanent"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: uncorroborated production/live testimony remains unaccounted"
  PASS=$((PASS + 1))
fi
python3 - <<'PY70B' "$SUITE_TMP/postmerge-t70.json"
import json,sys
p=sys.argv[1]
data=json.load(open(p))
data['status']='fail'
data['blocking_failures']=['production health probe failed']
json.dump(data,open(p,'w'))
PY70B
run_cli "$SUITE_TMP/t70brec.out" "$SUITE_TMP/t70brec.rc" record-receipt --run run-t70 --node a --receipt "$SUITE_TMP/receipt-t70.json" --postmerge-artifact "$SUITE_TMP/postmerge-t70.json" --pr 70
assert_eq "0" "$(cat "$SUITE_TMP/t70brec.rc")" "blocking-failure testimony is recorded for reconciliation"
assert_contains "$(cat "$SUITE_TMP/t70brec.out")" '"class":"uncorroborated-negative-testimony"' "blocking-failure child testimony has the non-authority evidence class"
assert_contains "$(cat "$SUITE_TMP/t70brec.out")" '"state":"unaccounted"' "blocking-failure child testimony cannot immutable-terminalize the node"
if grep -q '"state":"failed-permanent"' "$SUITE_TMP/t70brec.out"; then
  echo "  FAIL: blocking-failure child testimony terminalized the node as failed-permanent"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: blocking-failure child testimony remains unaccounted"
  PASS=$((PASS + 1))
fi


echo "=== T71: first issue-write failure is classified and absence-proof clearance permits exactly-once recovery ==="
python3 - <<'PY71GRAPH' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t71.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='7'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY71GRAPH
run_cli "$SUITE_TMP/t71a.out" "$SUITE_TMP/t71a.rc" approve --graph "$SUITE_TMP/independent-t71.json" --run run-t71 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t71a.rc")" "run-t71 approval succeeds"
cat > "$SUITE_TMP/mock-gh-t71" <<'SH71'
#!/usr/bin/env python3
import json,os,sys
args=sys.argv[1:]
gate=os.environ['MOCK_T71_GATE']
os.makedirs(gate,exist_ok=True)
def rows():
    out=[]
    for name in sorted(os.listdir(gate)):
        if not name.startswith('body-'): continue
        index=int(name.rsplit('-',1)[1])
        number=970+index
        body=open(os.path.join(gate,name)).read()
        title_path=os.path.join(gate,'title-'+str(index))
        title=open(title_path).read() if os.path.exists(title_path) else ''
        out.append({'number':number,'title':title,'body':body,'html_url':f'https://github.com/example/repo/issues/{number}','state':'open'})
    return out
if len(args)>=2 and args[0]=='issue' and args[1]=='create':
    count_file=os.path.join(gate,'count')
    count=int(open(count_file).read()) if os.path.exists(count_file) else 0
    count+=1
    open(count_file,'w').write(str(count))
    title=args[args.index('--title')+1]
    body=args[args.index('--body')+1]
    if count==1:
        if os.environ.get('MOCK_T71_PERSIST_FIRST')=='1':
            open(os.path.join(gate,'body-0'),'w').write(body)
            open(os.path.join(gate,'title-0'),'w').write(title)
        print('simulated ambiguous write failure',file=sys.stderr)
        sys.exit(1)
    index=count-1
    open(os.path.join(gate,f'body-{index}'),'w').write(body)
    open(os.path.join(gate,f'title-{index}'),'w').write(title)
    print(f'https://github.com/example/repo/issues/{970+index}')
    sys.exit(0)
if len(args)>=2 and args[0]=='issue' and args[1]=='view':
    number=int(args[2])
    index=number-970
    body_path=os.path.join(gate,f'body-{index}')
    title_path=os.path.join(gate,f'title-{index}')
    if not os.path.exists(body_path): sys.exit(1)
    print(json.dumps({'number':number,'title':open(title_path).read(),'body':open(body_path).read(),'url':f'https://github.com/example/repo/issues/{number}','state':'OPEN'}))
    sys.exit(0)
if args==['api','repos/:owner/:repo']:
    print(json.dumps({'full_name':'example/repo','default_branch':'main'}))
    sys.exit(0)
if len(args)>=2 and args[0]=='api' and args[1].startswith('search/issues?'):
    if os.environ.get('MOCK_T71_SEARCH_FAIL')=='1':
        print('simulated exact-key search transport failure',file=sys.stderr)
        sys.exit(1)
    items=rows()
    print(json.dumps([{'total_count':len(items),'incomplete_results':False,'items':items}]))
    sys.exit(0)
if args==['api','user']:
    print(json.dumps({'login':'orchestrator-bot'}))
    sys.exit(0)
if len(args)>=2 and args[0]=='api' and args[1].startswith('repos/:owner/:repo/issues?creator='):
    print(json.dumps([rows()]))
    sys.exit(0)
if len(args)>=2 and args[0]=='pr' and args[1]=='list':
    print('[]')
    sys.exit(0)
print('[]')
SH71
chmod +x "$SUITE_TMP/mock-gh-t71"
mkdir -p "$SUITE_TMP/t71-gate" "$SUITE_TMP/t71-remote.git" "$SUITE_TMP/t71-repo"
git init -q --bare "$SUITE_TMP/t71-remote.git"
git -C "$SUITE_TMP/t71-repo" init -q
git -C "$SUITE_TMP/t71-repo" remote add origin "$SUITE_TMP/t71-remote.git"
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t71.json" --run run-t71 >"$SUITE_TMP/t71run.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71run.rc"
)
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t71run.rc")" "first ambiguous issue-write failure exits nonzero"
assert_contains "$(cat "$SUITE_TMP/t71run.out")" '"error_class":"ambiguous-issue-creation"' "first ambiguous issue-write failure uses the closed machine class"
assert_contains "$(cat "$SUITE_TMP/t71run.out")" '"unattempted_nodes":["y"]' "batch failure names nodes never attempted"
if grep -q '"error_class":"internal-error"' "$SUITE_TMP/t71run.out"; then
  echo "  FAIL: first ambiguous issue-write failure was emitted as generic internal-error"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: first ambiguous issue-write failure is not generic internal-error"
  PASS=$((PASS + 1))
fi
python3 - <<'PY71FIRST' "$STATE/run-t71/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert 'issue_creation_uncertain' in journal['nodes']['x'], journal['nodes']['x']
assert 'issue_creation_uncertain' not in journal['nodes']['y'], journal['nodes']['y']
print('issue-write-batch-uncertainty-shape-ok')
PY71FIRST
python3 - <<'PY71PROGRESS' "$STATE/run-t71"
import glob,json,os,sys
files=glob.glob(os.path.join(sys.argv[1],'issue-creation-progress.*.json'))
assert len(files)==1, files
progress=json.load(open(files[0]))
assert progress['schema_version']==1, progress
assert progress['run_id']=='run-t71', progress
assert progress['creation_id']==os.path.basename(files[0])[len('issue-creation-progress.'):-len('.json')], progress
assert progress['attempted']==['x'], progress
assert progress['created']==[], progress
assert len(progress['uncertain'])==1 and progress['uncertain'][0]['node_id']=='x', progress
assert 'simulated ambiguous write failure' in progress['uncertain'][0]['error'], progress
print('issue-write-real-progress-contract-ok')
PY71PROGRESS
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t71.json" --run run-t71 >"$SUITE_TMP/t71blocked.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71blocked.rc"
)
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t71blocked.rc")" "rerun before uncertainty clearance is refused"
assert_contains "$(cat "$SUITE_TMP/t71blocked.out")" '"error_class":"ambiguous-issue-creation"' "rerun refusal uses the closed ambiguous-write class"
assert_eq "1" "$(cat "$SUITE_TMP/t71-gate/count")" "refused rerun does not attempt a replacement issue write"
cat > "$SUITE_TMP/t71-forged-live.json" <<'JSON71FORGED'
{"errors":[],"issues":[],"pull_requests":[],"worktrees":[],"branches":[],"issue_absence_proof":{"run_id":"wrong-run","node_id":"x","author_fallback":true}}
JSON71FORGED
set +e
FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty-internal --run run-t71 --node x --yes --live-file "$SUITE_TMP/t71-forged-live.json" >"$SUITE_TMP/t71forged.out" 2>"$SUITE_TMP/t71forged.err" </dev/null
printf '%s' "$?" >"$SUITE_TMP/t71forged.rc"
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t71forged.rc")" "clearance refuses a forged or incomplete absence-proof payload"
assert_contains "$(cat "$SUITE_TMP/t71forged.out")" '"error_class":"issue-creation-absence-proof-missing"' "forged absence proof uses the closed refusal class"
python3 - <<'PY71STILLBLOCKED' "$STATE/run-t71/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert 'issue_creation_uncertain' in journal['nodes']['x'], journal['nodes']['x']
print('forged-clearance-left-uncertainty-intact')
PY71STILLBLOCKED
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty --run run-t71 --node x >"$SUITE_TMP/t71noyes.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71noyes.rc"
)
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t71noyes.rc")" "clearance without explicit operator yes is refused"
python3 - <<'PY71NOYES' "$STATE/run-t71/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert 'issue_creation_uncertain' in journal['nodes']['x'], journal['nodes']['x']
print('missing-yes-left-uncertainty-intact')
PY71NOYES
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_SEARCH_FAIL=1 MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty --run run-t71 --node x --yes >"$SUITE_TMP/t71transport.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71transport.rc"
)
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t71transport.rc")" "clearance refuses an incomplete live absence proof transport"
assert_contains "$(cat "$SUITE_TMP/t71transport.out")" '"error_class":"reconciliation-transport-failure"' "clearance transport failure uses the closed transport class"
python3 - <<'PY71TRANSPORT' "$STATE/run-t71/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert 'issue_creation_uncertain' in journal['nodes']['x'], journal['nodes']['x']
print('transport-refusal-left-uncertainty-intact')
PY71TRANSPORT
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty --run run-t71 --node x --yes >"$SUITE_TMP/t71clear.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71clear.rc"
)
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t71clear.rc")" "operator absence-proof clearance succeeds"
assert_contains "$(cat "$SUITE_TMP/t71clear.out")" '"absence_proof":true' "clearance requires and records absence proof"
python3 - <<'PY71CLEAR' "$STATE/run-t71/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert 'issue_creation_uncertain' not in journal['nodes']['x'], journal['nodes']['x']
events=[event['event'] for event in journal['reconciliation_events']]
assert 'ambiguous-issue-write-cleared-after-absence-proof' in events, events
print('issue-write-absence-clearance-ok')
PY71CLEAR
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty --run run-t71 --node x --yes >"$SUITE_TMP/t71clearabsent.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71clearabsent.rc"
)
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t71clearabsent.rc")" "repeat clearance is refused once uncertainty is absent"
assert_contains "$(cat "$SUITE_TMP/t71clearabsent.out")" '"error_class":"issue-creation-uncertainty-absent"' "repeat clearance uses the closed uncertainty-absent class"
set +e
(
  cd "$SUITE_TMP/t71-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t71-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t71.json" --run run-t71 >"$SUITE_TMP/t71rerun.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t71rerun.rc"
)
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t71rerun.rc")" "post-clearance issue creation and dispatch succeed"
python3 - <<'PY71DONE' "$STATE/run-t71/journal.json" "$SUITE_TMP/t71-gate/count"
import json,sys
journal=json.load(open(sys.argv[1]))
assert journal['nodes']['x']['issue'].endswith('/971'), journal['nodes']['x']
assert journal['nodes']['y']['issue'].endswith('/972'), journal['nodes']['y']
assert open(sys.argv[2]).read()=='3', open(sys.argv[2]).read()
print('issue-write-exactly-once-recovery-ok')
PY71DONE




echo "=== T74: hidden successful issue write is adopted instead of operator-cleared or duplicated ==="
python3 - <<'PY74GRAPH' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t74.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='a'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY74GRAPH
run_cli "$SUITE_TMP/t74a.out" "$SUITE_TMP/t74a.rc" approve --graph "$SUITE_TMP/independent-t74.json" --run run-t74 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t74a.rc")" "run-t74 approval succeeds"
mkdir -p "$SUITE_TMP/t74-gate" "$SUITE_TMP/t74-remote.git" "$SUITE_TMP/t74-repo"
git init -q --bare "$SUITE_TMP/t74-remote.git"
git -C "$SUITE_TMP/t74-repo" init -q
git -C "$SUITE_TMP/t74-repo" remote add origin "$SUITE_TMP/t74-remote.git"
set +e
(
  cd "$SUITE_TMP/t74-repo" || exit 99
  MOCK_T71_PERSIST_FIRST=1 MOCK_T71_GATE="$SUITE_TMP/t74-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t74.json" --run run-t74 >"$SUITE_TMP/t74run.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t74run.rc"
)
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t74run.rc")" "hidden successful issue write still exits as an ambiguous first failure"
assert_contains "$(cat "$SUITE_TMP/t74run.out")" '"error_class":"ambiguous-issue-creation"' "hidden successful issue write uses the closed machine class"
set +e
(
  cd "$SUITE_TMP/t74-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t74-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty --run run-t74 --node x --yes >"$SUITE_TMP/t74clear.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t74clear.rc"
)
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t74clear.rc")" "exact hidden issue reconciliation succeeds"
assert_contains "$(cat "$SUITE_TMP/t74clear.out")" '"cleared":false' "exact hidden issue is adopted rather than operator-cleared"
assert_contains "$(cat "$SUITE_TMP/t74clear.out")" '"adopted_issue":"https://github.com/example/repo/issues/970"' "adoption names the hidden exact issue"
python3 - <<'PY74ADOPT' "$STATE/run-t74/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert journal['nodes']['x']['issue'].endswith('/970'), journal['nodes']['x']
assert 'issue_creation_uncertain' not in journal['nodes']['x'], journal['nodes']['x']
events=[event['event'] for event in journal['reconciliation_events']]
assert 'ambiguous-issue-write-resolved' in events, events
print('hidden-exact-issue-adoption-ok')
PY74ADOPT
set +e
(
  cd "$SUITE_TMP/t74-repo" || exit 99
  MOCK_T71_GATE="$SUITE_TMP/t74-gate" FEATURE_ORCHESTRATOR_CONTROL_SECRET=test-control-secret FEATURE_ORCHESTRATOR_GH_BIN="$SUITE_TMP/mock-gh-t71" FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" run --write-issues --graph "$SUITE_TMP/independent-t74.json" --run run-t74 >"$SUITE_TMP/t74rerun.out" 2>&1
  printf '%s' "$?" >"$SUITE_TMP/t74rerun.rc"
)
set -e
assert_eq "0" "$(cat "$SUITE_TMP/t74rerun.rc")" "post-adoption batch rerun succeeds"
python3 - <<'PY74DONE' "$STATE/run-t74/journal.json" "$SUITE_TMP/t74-gate/count"
import json,sys
journal=json.load(open(sys.argv[1]))
assert journal['nodes']['x']['issue'].endswith('/970'), journal['nodes']['x']
assert journal['nodes']['y']['issue'].endswith('/971'), journal['nodes']['y']
assert open(sys.argv[2]).read()=='2', open(sys.argv[2]).read()
print('hidden-issue-adoption-prevents-duplicate-write-ok')
PY74DONE



echo "=== T75: clearance internals refuse in-progress writes and inconclusive foreign collisions ==="
python3 - <<'PY75GRAPH' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t75.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='b'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY75GRAPH
run_cli "$SUITE_TMP/t75a.out" "$SUITE_TMP/t75a.rc" approve --graph "$SUITE_TMP/independent-t75.json" --run run-t75 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t75a.rc")" "run-t75 approval succeeds"
python3 - <<'PY75SETUP' "$STATE/run-t75/journal.json" "$SUITE_TMP/t75-live-valid.json"
import json,sys
journal_path,live_path=sys.argv[1:]
journal=json.load(open(journal_path))
journal['nodes']['x']['issue_creation_uncertain']={'at':'2026-11-28T00:00:00Z','creation_id':'75abcd75abcd75ab','error':'ambiguous test write'}
journal['issue_creation']={'creation_id':'75abcd75abcd75ab','pid':12345,'pid_start':'alive-token','node_ids':['x','y'],'started_at':'2026-11-28T00:00:00Z','progress_file':'issue-creation-progress.75abcd75abcd75ab.json'}
open(journal_path,'w').write(json.dumps(journal,indent=2)+'\n')
live={'errors':[],'issues':[],'pull_requests':[],'worktrees':[],'branches':[],'issue_absence_proof':{'run_id':'run-t75','node_id':'x','author_fallback':True,'collected_at':'2026-11-28T00:00:01Z'}}
open(live_path,'w').write(json.dumps(live)+'\n')
PY75SETUP
set +e
FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty-internal --run run-t75 --node x --yes --live-file "$SUITE_TMP/t75-live-valid.json" >"$SUITE_TMP/t75busy.out" 2>"$SUITE_TMP/t75busy.err" </dev/null
printf '%s' "$?" >"$SUITE_TMP/t75busy.rc"
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t75busy.rc")" "clearance refuses while issue creation ownership is in progress"
assert_contains "$(cat "$SUITE_TMP/t75busy.out")" '"error_class":"issue-creation-in-progress"' "in-progress clearance refusal uses the closed machine class"
python3 - <<'PY75FOREIGN' "$STATE/run-t75/journal.json" "$SUITE_TMP/t75-live-foreign.json"
import json,sys
journal_path,live_path=sys.argv[1:]
journal=json.load(open(journal_path))
assert 'issue_creation_uncertain' in journal['nodes']['x'], journal['nodes']['x']
del journal['issue_creation']
open(journal_path,'w').write(json.dumps(journal,indent=2)+'\n')
body='feature-orchestrator run: run-other\nnode: x\nbranch: feat-orc-run-t75-x\ngraph sha256: '+('0'*64)
live={'errors':[],'issues':[{'number':995,'title':'foreign correlated issue','body':body,'url':'https://github.com/example/repo/issues/995','state':'OPEN'}],'pull_requests':[],'worktrees':[],'branches':[],'issue_absence_proof':{'run_id':'run-t75','node_id':'x','author_fallback':True,'collected_at':'2026-11-28T00:00:02Z'}}
open(live_path,'w').write(json.dumps(live)+'\n')
PY75FOREIGN
set +e
FEATURE_ORCHESTRATOR_STATE_ROOT="$STATE" node "$CLI" clear-issue-creation-uncertainty-internal --run run-t75 --node x --yes --live-file "$SUITE_TMP/t75-live-foreign.json" >"$SUITE_TMP/t75foreign.out" 2>"$SUITE_TMP/t75foreign.err" </dev/null
printf '%s' "$?" >"$SUITE_TMP/t75foreign.rc"
set -e
assert_eq "1" "$(cat "$SUITE_TMP/t75foreign.rc")" "clearance refuses a correlated but non-exact issue collision"
assert_contains "$(cat "$SUITE_TMP/t75foreign.out")" '"error_class":"issue-creation-absence-proof-inconclusive"' "foreign-collision clearance refusal uses the inconclusive machine class"
python3 - <<'PY75ASSERT' "$STATE/run-t75/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
node=journal['nodes']['x']
assert 'issue_creation_uncertain' in node, node
assert node['foreign_collision'] is True, node
assert node['state']=='unaccounted', node
assert not node.get('issue'), node
print('foreign-collision-clearance-fail-closed-ok')
PY75ASSERT



echo "=== T72: crashed batch issue creation recovers only attempted nodes as uncertain ==="
python3 - <<'PY72GRAPH' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t72.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='8'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY72GRAPH
run_cli "$SUITE_TMP/t72a.out" "$SUITE_TMP/t72a.rc" approve --graph "$SUITE_TMP/independent-t72.json" --run run-t72 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t72a.rc")" "run-t72 approval succeeds"
sleep 30 & t72_pid=$!
t72_start=$(python3 - <<'PY72START' "$t72_pid"
import sys
stat=open(f'/proc/{sys.argv[1]}/stat').read()
print(stat[stat.rfind(')')+2:].split()[19])
PY72START
)
kill "$t72_pid" 2>/dev/null || true
wait "$t72_pid" 2>/dev/null || true
python3 - <<'PY72MARKER' "$STATE/run-t72/journal.json" "$STATE/run-t72" "$t72_pid" "$t72_start"
import json,sys,os
journal_path,run_dir,pid,start=sys.argv[1:]
creation='72abcd72abcd72ab'
journal=json.load(open(journal_path))
journal['issue_creation']={'creation_id':creation,'pid':int(pid),'pid_start':start,'node_ids':['x','y'],'started_at':'2026-11-28T00:00:00Z','progress_file':f'issue-creation-progress.{creation}.json'}
open(journal_path,'w').write(json.dumps(journal,indent=2)+'\n')
progress={'schema_version':1,'run_id':'run-t72','creation_id':creation,'attempted':['x'],'created':[],'uncertain':[]}
open(os.path.join(run_dir,f'issue-creation-progress.{creation}.json'),'w').write(json.dumps(progress)+'\n')
PY72MARKER
run_cli "$SUITE_TMP/t72initial.out" "$SUITE_TMP/t72initial.rc" run-initial-internal --run run-t72 --graph "$SUITE_TMP/independent-t72.json"
assert_eq "0" "$(cat "$SUITE_TMP/t72initial.rc")" "crashed issue creation marker is recovered"
python3 - <<'PY72ASSERT' "$STATE/run-t72/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
assert 'issue_creation' not in journal, journal.get('issue_creation')
recovery=journal.get('issue_creation_recovery')
assert recovery and recovery['node_ids']==['x'], recovery
assert 'issue_creation_uncertain' not in journal['nodes']['y'], journal['nodes']['y']
print('issue-creation-batch-attempted-subset-ok')
PY72ASSERT


echo "=== T73: missing crashed-batch progress evidence fails closed for the whole batch ==="
python3 - <<'PY73GRAPH' "$SUITE_TMP/independent.json" "$SUITE_TMP/independent-t73.json"
import json,sys
src,out=sys.argv[1:]
g=json.load(open(src))
g['origin']['design_sha256']='9'+g['origin']['design_sha256'][1:]
json.dump(g,open(out,'w'))
PY73GRAPH
run_cli "$SUITE_TMP/t73a.out" "$SUITE_TMP/t73a.rc" approve --graph "$SUITE_TMP/independent-t73.json" --run run-t73 --yes
assert_eq "0" "$(cat "$SUITE_TMP/t73a.rc")" "run-t73 approval succeeds"
python3 - <<'PY73MARKER' "$STATE/run-t73/journal.json"
import json,sys
p=sys.argv[1]
creation='73abcd73abcd73ab'
journal=json.load(open(p))
journal['issue_creation']={'creation_id':creation,'pid':999999,'pid_start':'definitely-stale','node_ids':['x','y'],'started_at':'2026-11-28T00:00:00Z','progress_file':f'issue-creation-progress.{creation}.json'}
open(p,'w').write(json.dumps(journal,indent=2)+'\n')
PY73MARKER
run_cli "$SUITE_TMP/t73initial.out" "$SUITE_TMP/t73initial.rc" run-initial-internal --run run-t73 --graph "$SUITE_TMP/independent-t73.json"
assert_eq "0" "$(cat "$SUITE_TMP/t73initial.rc")" "missing progress crashed issue creation marker is recovered"
python3 - <<'PY73ASSERT' "$STATE/run-t73/journal.json"
import json,sys
journal=json.load(open(sys.argv[1]))
recovery=journal.get('issue_creation_recovery')
assert recovery and recovery['node_ids']==['x','y'], recovery
print('issue-creation-missing-progress-fail-closed-ok')
PY73ASSERT


echo "=== T76: malformed crashed-batch progress evidence invalidates the whole attempt ledger ==="
python3 - <<'PY76GRAPHS' "$SUITE_TMP/independent.json" "$SUITE_TMP"
import json,sys,os
src,outdir=sys.argv[1:]
base=json.load(open(src))
for i,case in enumerate(['wrong-name','wrong-run','wrong-creation','nonarray-attempted','unknown-node','empty-attempted']):
    g=json.loads(json.dumps(base))
    g['origin']['design_sha256']=['30','31','32','33','34','35'][i]+g['origin']['design_sha256'][2:]
    json.dump(g,open(os.path.join(outdir,f'independent-t76-{case}.json'),'w'))
PY76GRAPHS
for t76_case in wrong-name wrong-run wrong-creation nonarray-attempted unknown-node empty-attempted; do
  run_cli "$SUITE_TMP/t76-$t76_case-approve.out" "$SUITE_TMP/t76-$t76_case-approve.rc" approve --graph "$SUITE_TMP/independent-t76-$t76_case.json" --run "run-t76-$t76_case" --yes
  assert_eq "0" "$(cat "$SUITE_TMP/t76-$t76_case-approve.rc")" "run-t76-$t76_case approval succeeds"
  python3 - <<'PY76MARKER' "$STATE/run-t76-$t76_case/journal.json" "$STATE/run-t76-$t76_case" "run-t76-$t76_case" "$t76_case"
import json,sys,os
journal_path,run_dir,run_id,case=sys.argv[1:]
creation='76abcd76abcd76ab'
journal=json.load(open(journal_path))
progress_file=f'issue-creation-progress.{creation}.json'
marker_file='malformed-name.json' if case=='wrong-name' else progress_file
journal['issue_creation']={'creation_id':creation,'pid':999999,'pid_start':'definitely-stale','node_ids':['x','y'],'started_at':'2026-11-28T00:00:00Z','progress_file':marker_file}
open(journal_path,'w').write(json.dumps(journal,indent=2)+'\n')
progress={'schema_version':1,'run_id':run_id,'creation_id':creation,'attempted':['x'],'created':[],'uncertain':[]}
if case=='wrong-run': progress['run_id']='run-other'
if case=='wrong-creation': progress['creation_id']='66abcd66abcd66ab'
if case=='nonarray-attempted': progress['attempted']='x'
if case=='unknown-node': progress['attempted']=['z']
if case=='empty-attempted': progress['attempted']=[]
open(os.path.join(run_dir,progress_file),'w').write(json.dumps(progress)+'\n')
PY76MARKER
  run_cli "$SUITE_TMP/t76-$t76_case.out" "$SUITE_TMP/t76-$t76_case.rc" run-initial-internal --run "run-t76-$t76_case" --graph "$SUITE_TMP/independent-t76-$t76_case.json"
  assert_eq "0" "$(cat "$SUITE_TMP/t76-$t76_case.rc")" "malformed progress marker for $t76_case is recovered"
  python3 - <<'PY76ASSERT' "$STATE/run-t76-$t76_case/journal.json" "$t76_case"
import json,sys
journal=json.load(open(sys.argv[1]))
case=sys.argv[2]
recovery=journal.get('issue_creation_recovery')
expected=[] if case=='empty-attempted' else ['x','y']
assert recovery and recovery['node_ids']==expected, (case,recovery)
if case=='empty-attempted':
    assert all('issue_creation_uncertain' not in node for node in journal['nodes'].values()), journal['nodes']
print('progress-ledger-shape-ok-'+case)
PY76ASSERT
done


echo "=== T77: closingIssuesReferences is queried separately when merged+issue, validates shape/same-repo, and fails closed on refusal ==="
python3 - <<'PY77' "$CLI" "$FIXTURES/valid.json" "$STATE" "$SUITE_TMP" >"$SUITE_TMP/t77-matrix.out"
import hashlib,json,os,signal,stat,subprocess,sys
controller,fixture,state_root,tmp=sys.argv[1:5]
merge_sha='0123456789abcdef0123456789abcdef01234567'
head_sha='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
control_hash=hashlib.sha256(b'test-control-secret').hexdigest()
issue_url='https://github.com/example/repo/issues/555'

tally_stub=os.path.join(tmp,'mock-tally-t77.sh')
with open(tally_stub,'w') as out:
    out.write('#!/usr/bin/env bash\necho "tally: seats=0 ci_cycles=0 fix_rounds=0 agent_rounds=0 ci_wall_s=unmeasured"\n')
os.chmod(tally_stub,os.stat(tally_stub).st_mode|stat.S_IXUSR|stat.S_IXGRP|stat.S_IXOTH)

mock_path=os.path.join(tmp,'mock-gh-t77')
mock_source='''#!/usr/bin/env python3
import hashlib,json,os,signal,sys
config=json.load(open(os.environ["T77_CONFIG"]))
args=sys.argv[1:]
joined=" ".join(args)
def emit(payload):
    print(json.dumps(payload))
if len(args)>=3 and args[0]=="pr" and args[1]=="view":
    if args[2]!=str(config["pr"]):
        print("WRONG_PR_ARG: "+joined,file=sys.stderr)
        sys.exit(64)
    fields=[]
    i=3
    while i<len(args):
        tok=args[i]
        if tok=="--json" and i+1<len(args):
            fields.extend([f.strip() for f in args[i+1].split(",") if f.strip()])
            i+=2
        elif tok.startswith("--json="):
            fields.extend([f.strip() for f in tok.split("=",1)[1].split(",") if f.strip()])
            i+=1
        else:
            print("UNEXPECTED_PR_VIEW_FLAG: "+joined,file=sys.stderr)
            sys.exit(64)
    if not fields:
        print("MISSING_JSON_FLAG: "+joined,file=sys.stderr)
        sys.exit(64)
    with open(config["pr_view_log_path"],"a") as logf:
        logf.write(json.dumps(fields)+"\\n")
    if "closingIssuesReferences" in fields and len(fields)>1:
        print("BUNDLED_CLOSING_FIELD: "+",".join(fields),file=sys.stderr)
        sys.exit(2)
    if fields==["closingIssuesReferences"]:
        mode=config.get("closing_mode","ok")
        if mode=="ok":
            emit({"closingIssuesReferences":[{"number":555,"url":"https://github.com/example/repo/issues/555"}]})
        elif mode=="ok-repo-no-url":
            emit({"closingIssuesReferences":[{"number":555,"repository":{"owner":{"login":"example"},"name":"repo"}}]})
        elif mode=="empty":
            emit({"closingIssuesReferences":[]})
        elif mode=="cross-repo":
            emit({"closingIssuesReferences":[{"number":555,"url":"https://github.com/attacker/other-repo/issues/555"}]})
        elif mode=="non-github-url":
            emit({"closingIssuesReferences":[{"number":555,"url":"https://evil.example/example/repo/issues/555"}]})
        elif mode=="bare-number-no-repo":
            emit({"closingIssuesReferences":[{"number":555}]})
        elif mode=="cross-repo-no-url":
            emit({"closingIssuesReferences":[{"number":555,"repository":{"owner":{"login":"attacker"},"name":"other-repo"}}]})
        elif mode=="refused":
            print("This query asks for something Soleur does not allow through GraphQL.",file=sys.stderr)
            sys.exit(1)
        elif mode=="sigkill":
            os.kill(os.getpid(), signal.SIGKILL)
        elif mode=="not-json":
            print("not-json")
        elif mode=="empty-obj":
            print("{}")
        elif mode=="top-array":
            print("[]")
        elif mode=="null-field":
            print('{"closingIssuesReferences":null}')
        elif mode=="null-element":
            print('{"closingIssuesReferences":[null]}')
        elif mode=="array-element":
            print('{"closingIssuesReferences":[[]]}')
        elif mode=="empty-item":
            print('{"closingIssuesReferences":[{}]}')
        elif mode=="empty-url-item":
            print('{"closingIssuesReferences":[{"number":555,"url":""}]}')
        elif mode=="numeric-url-item":
            print('{"closingIssuesReferences":[{"number":555,"url":123}]}')
        elif mode=="string-number-item":
            print('{"closingIssuesReferences":[{"number":"555"}]}')
        elif mode=="bool-number-item":
            print('{"closingIssuesReferences":[{"number":true}]}')
        else:
            print("unknown closing_mode: "+mode,file=sys.stderr)
            sys.exit(1)
        sys.exit(0)
    graph_file=os.path.join(os.environ["FEATURE_ORCHESTRATOR_STATE_ROOT"],config["run_id"],"approved-graph.json")
    graph_hash=hashlib.sha256(open(graph_file,"rb").read()).hexdigest()
    body=f"feature-orchestrator run: {config['run_id']}\\nnode: a\\ngraph sha256: {graph_hash}"
    files=[{"path":config["changed_path"]}]
    pr_state=config.get("pr_state","MERGED")
    merged_at="2026-11-28T00:00:00Z" if pr_state=="MERGED" else None
    merge_commit={"oid":config["merge_sha"]} if pr_state=="MERGED" else None
    emit({"number":config["pr"],"url":f"https://github.com/example/repo/pull/{config['pr']}","state":pr_state,"mergedAt":merged_at,"mergeCommit":merge_commit,"headRefName":config["branch"],"baseRefName":"main","headRefOid":config["head_sha"],"body":body,"changedFiles":1,"isCrossRepository":False,"files":files})
elif args == ["api","repos/:owner/:repo"]:
    emit({"full_name":"example/repo","default_branch":"main"})
elif args == ["api",f"repos/:owner/:repo/compare/{config['merge_sha']}...main"]:
    emit({"status":"ahead"})
elif args == ["api","repos/:owner/:repo/rules/branches/main","--paginate","--slurp"]:
    emit(config["rules_payload"])
elif args == ["api",f"repos/:owner/:repo/actions/runs?event=push&head_sha={config['merge_sha']}&branch=main&per_page=100","--paginate","--slurp"]:
    emit(config["push_payload"])
elif args == ["api",f"repos/:owner/:repo/commits/{config['head_sha']}/check-runs?per_page=100&filter=all","--paginate","--slurp"]:
    emit(config["checks_payload"])
else:
    print("unexpected gh argv: "+joined,file=sys.stderr)
    sys.exit(1)
'''
with open(mock_path,'w') as out:
    out.write(mock_source)
os.chmod(mock_path,os.stat(mock_path).st_mode|stat.S_IXUSR|stat.S_IXGRP|stat.S_IXOTH)

def check_run(name,app_id,row_id,conclusion='success',suite=None):
    return {'name':name,'status':'completed','conclusion':conclusion,'head_sha':head_sha,'started_at':'2026-11-27T23:55:00Z','completed_at':'2026-11-27T23:59:00Z','id':row_id,'app':{'id':app_id},'check_suite':{'id':suite or row_id}}

def base_config(run_id,pr,branch,log_path):
    return {
        'run_id':run_id,'pr':pr,'branch':branch,'merge_sha':merge_sha,'head_sha':head_sha,
        'changed_path':'plugins/soleur/skills/alpha/SKILL.md',
        'pr_view_log_path':log_path,'closing_mode':'ok','pr_state':'MERGED',
        'rules_payload':[[{'type':'required_status_checks','parameters':{'required_status_checks':[{'context':'ci','integration_id':123}]}},{'type':'merge_queue'}]],
        'checks_payload':[{'total_count':1,'check_runs':[check_run('ci',123,101,suite=101)]}],
        'push_payload':[{'total_count':1,'workflow_runs':[{'id':501,'head_sha':merge_sha,'event':'push','head_branch':'main','status':'completed','conclusion':'success','created_at':'2026-11-28T00:01:00Z','updated_at':'2026-11-28T00:05:00Z','check_suite_id':501}]}]
    }

def output_json(result):
    lines=[line for line in result.stdout.splitlines() if line.strip()]
    return json.loads(lines[-1])

def cli(args,config_file=None):
    env=os.environ.copy()
    env.update({'FEATURE_ORCHESTRATOR_CONTROL_SECRET':'test-control-secret','FEATURE_ORCHESTRATOR_GH_BIN':mock_path,'FEATURE_ORCHESTRATOR_STATE_ROOT':state_root,'FEATURE_ORCHESTRATOR_TALLY_SCRIPT':tally_stub})
    if config_file: env['T77_CONFIG']=config_file
    return subprocess.run(['node',controller,*args],env=env,text=True,capture_output=True)

def require_ok(result,label):
    assert result.returncode==0,(label,result.returncode,result.stdout,result.stderr)

def read_pr_view_log(log_path):
    if not os.path.exists(log_path): return []
    return [json.loads(line) for line in open(log_path) if line.strip()]

def setup_case(case,index,node_issue=issue_url,terminal_state='complete',changed_path='plugins/soleur/skills/alpha/SKILL.md'):
    run_id=f'run-t77-{case}'
    pr=7700+index
    branch=f'feat-orc-{run_id}-a'
    require_ok(cli(['approve','--graph',fixture,'--run',run_id,'--yes']),f'{case} approve')
    result=cli(['run','--offline-mock','--graph',fixture,'--run',run_id])
    require_ok(result,f'{case} run')
    envelope=output_json(result)['dispatch_envelopes'][0]
    dispatch=envelope['dispatch_id']
    session=f't77-session-{case}'
    common=['--run',run_id,'--node','a','--dispatch-id',dispatch]
    require_ok(cli(['begin-dispatch-execution',*common,'--session',session,'--envelope-sha256',envelope['envelope_sha256'],'--adapter-pid','999999','--control-secret-sha256',control_hash]),f'{case} begin')
    require_ok(cli(['record-dispatch-ack',*common,'--session',session,'--envelope-sha256',envelope['envelope_sha256'],'--child-pid','999999','--child-pgid','999999','--child-pid-start','12345']),f'{case} ack')
    require_ok(cli(['record-dispatch-child-exit',*common,'--session',session,'--process-group-empty','true','--exit-code','0']),f'{case} exit')
    journal_path=os.path.join(state_root,run_id,'journal.json')
    journal=json.load(open(journal_path))
    journal['nodes']['a']['issue']=node_issue
    open(journal_path,'w').write(json.dumps(journal,indent=2)+'\n')
    receipt={'schema_version':1,'run_id':run_id,'node_id':'a','branch':branch,'pr':pr,'merge_sha':merge_sha if terminal_state=='complete' else None,'terminal_state':terminal_state,'finished_at':'2026-11-28T00:00:00Z','dispatch_id':dispatch}
    postmerge={'schema_version':1,'pr':pr,'branch':branch,'merge_commit':merge_sha,'status':'pass','ci_on_main':'pass','production_health':'skipped','live_verification':'skipped','verified_at':'2026-11-28T00:00:00Z','blocking_failures':[],'changed_paths':[changed_path]}
    receipt_path=os.path.join(tmp,f'receipt-t77-{case}.json')
    postmerge_path=os.path.join(tmp,f'postmerge-t77-{case}.json')
    open(receipt_path,'w').write(json.dumps(receipt)+'\n')
    open(postmerge_path,'w').write(json.dumps(postmerge)+'\n')
    log_path=os.path.join(tmp,f't77-{case}-pr-view.log')
    if os.path.exists(log_path): os.unlink(log_path)
    config=base_config(run_id,pr,branch,log_path)
    config['changed_path']=changed_path
    config_path=os.path.join(tmp,f't77-{case}-config.json')
    return run_id,pr,receipt_path,postmerge_path,config,config_path,log_path

# Scenario 6: node.issue is null -> skips closing query (exact 1 pr view), succeeds even when broker refuses
run_id,pr,rp,pp,cfg,cp,lp=setup_case('no-issue',0,node_issue=None)
cfg['closing_mode']='refused'
open(cp,'w').write(json.dumps(cfg))
res=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--postmerge-artifact',pp,'--pr',str(pr)],cp)
require_ok(res,'no-issue record')
p=output_json(res)
log=read_pr_view_log(lp)
assert p['state']=='complete' and p['evidence']['class']=='success',p
assert len(log)==1 and 'closingIssuesReferences' not in log[0],log

# Scenario 7a & 7b: node.issue matches closingIssuesReferences (URL match + URL-absent same-repo match) in separate call (exact 2 pr views)
for idx,mode in [(1,'ok'),(2,'ok-repo-no-url')]:
    run_id,pr,rp,pp,cfg,cp,lp=setup_case(f'issue-{mode}',idx)
    cfg['closing_mode']=mode
    open(cp,'w').write(json.dumps(cfg))
    res=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--postmerge-artifact',pp,'--pr',str(pr)],cp)
    require_ok(res,f'{mode} record')
    p=output_json(res)
    log=read_pr_view_log(lp)
    assert p['state']=='complete' and p['evidence']['class']=='success',(mode,p)
    assert len(log)==2 and 'closingIssuesReferences' not in log[0] and log[1]==['closingIssuesReferences'],(mode,log)

# Scenarios 8, 9, 11, 13: reuse one non-terminal run across mismatch/spoof, transport/malformed, ending in ok recovery
run_id,pr,rp,pp,cfg,cp,lp=setup_case('unaccounted-matrix',3)
for mode in ['empty','cross-repo','non-github-url','bare-number-no-repo','cross-repo-no-url']:
    if os.path.exists(lp): os.unlink(lp)
    cfg['closing_mode']=mode
    open(cp,'w').write(json.dumps(cfg))
    res=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--postmerge-artifact',pp,'--pr',str(pr)],cp)
    require_ok(res,f'mismatch-{mode}')
    p=output_json(res)
    reasons=p.get('evidence',{}).get('reasons',[])
    assert p['state']=='unaccounted' and p['evidence']['class']=='malformed-evidence',(mode,p)
    assert 'pr-does-not-close-child-issue' in reasons and 'pr-closing-issues-unverified' not in reasons,(mode,reasons)

for mode in ['refused','sigkill','not-json','empty-obj','top-array','null-field','null-element','array-element','empty-item','empty-url-item','numeric-url-item','string-number-item','bool-number-item']:
    if os.path.exists(lp): os.unlink(lp)
    cfg['closing_mode']=mode
    open(cp,'w').write(json.dumps(cfg))
    res=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--postmerge-artifact',pp,'--pr',str(pr)],cp)
    require_ok(res,f'unverified-{mode}')
    p=output_json(res)
    reasons=p.get('evidence',{}).get('reasons',[])
    assert p['state']=='unaccounted' and p['evidence']['class']=='transport-failure',(mode,p)
    assert 'pr-closing-issues-unverified' in reasons and 'pr-does-not-close-child-issue' not in reasons,(mode,reasons)

# Scenario 13: retry recovery from unaccounted -> complete
if os.path.exists(lp): os.unlink(lp)
cfg['closing_mode']='ok'
open(cp,'w').write(json.dumps(cfg))
res2=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--postmerge-artifact',pp,'--pr',str(pr)],cp)
require_ok(res2,'retry-recovery record')
p2=output_json(res2)
assert p2['state']=='complete' and p2['evidence']['class']=='success',p2

# Scenario 10: broker refusal + out-of-scope file -> closing query ran AND verifyScopeContainment still escalates to failed-permanent
run_id,pr,rp,pp,cfg,cp,lp=setup_case('refused-out-of-scope',4,changed_path='plugins/soleur/skills/unrelated/SKILL.md')
cfg['closing_mode']='refused'
open(cp,'w').write(json.dumps(cfg))
res=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--postmerge-artifact',pp,'--pr',str(pr)],cp)
require_ok(res,'refused-out-of-scope record')
p=output_json(res)
log=read_pr_view_log(lp)
reasons=p.get('evidence',{}).get('reasons',[])
assert ['closingIssuesReferences'] in log,log
assert p['state']=='failed-permanent' and p['evidence']['class']=='negative-state',p
assert p.get('scope_containment',{}).get('ok') is False and 'scope-containment-violation' in reasons,p

# Scenario 12: unmerged PR with paused-budget-capped receipt skips closing query (exact 1 pr view) and preserves negative-state
run_id,pr,rp,pp,cfg,cp,lp=setup_case('unmerged-budget-capped',5,terminal_state='paused-budget-capped')
cfg['closing_mode']='refused'
cfg['pr_state']='OPEN'
open(cp,'w').write(json.dumps(cfg))
res=cli(['record-receipt','--run',run_id,'--node','a','--receipt',rp,'--pr',str(pr)],cp)
require_ok(res,'unmerged-budget-capped record')
p=output_json(res)
log=read_pr_view_log(lp)
assert p['state']=='paused-budget-capped' and p['evidence']['class']=='negative-state',p
assert len(log)==1 and 'closingIssuesReferences' not in log[0],log

print('closing-issues-split-and-fail-closed-ok')
PY77
assert_contains "$(cat "$SUITE_TMP/t77-matrix.out")" 'closing-issues-split-and-fail-closed-ok' "closingIssuesReferences split, validation, and broker-refusal matrix passes"


echo "Passed: $PASS, Failed: $FAIL"
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
