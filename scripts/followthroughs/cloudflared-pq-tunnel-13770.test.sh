#!/usr/bin/env bash
# Unit, mutation & round-trip tests for scripts/followthroughs/cloudflared-pq-tunnel-13770.sh
# (#13770 Guard 4, Epic #13780 Wave 1.3, ADR-343 C1).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROBE="$SCRIPT_DIR/cloudflared-pq-tunnel-13770.sh"
APT_LIB="$ROOT/apps/web-platform/infra/lib/apt-bounded.sh"

# shellcheck disable=SC1091
source "$APT_LIB"
# shellcheck disable=SC1091
source "$ROOT/scripts/tunnel-connector-census.sh"

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
cleanup() {
  assert_fixture_dir "$WORK"
  rm -rf -- "$WORK"
}
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193): prove both pass() and fail() move their counters.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

# Fake gh binary (passed via FT13770_GH, never named `gh` on PATH so no PJ_TRIPLES collision).
# Strict-argv: validates required flags and server-side query selectors; refuses unknown flags with exit 64.
FAKE_GH="$WORK/fake-gh.sh"
cat > "$FAKE_GH" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE_GH_CALL_LOG"

refuse() {
  printf 'REFUSED: %s\n' "$1" >> "${FAKE_GH_REFUSE_LOG:-/dev/null}"
  echo "FAKE_GH REFUSED: $1" >&2
  exit 64
}

if [[ "${1:-}" == "run" && "${2:-}" == "view" ]]; then
  shift 2
  repo="" jid="" has_log=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --repo) repo="${2:-}"; shift 2 ;;
      --job) jid="${2:-}"; shift 2 ;;
      --log) has_log=1; shift ;;
      *) refuse "run view unknown arg: $1" ;;
    esac
  done
  [[ -n "$repo" && -n "$jid" && "$has_log" -eq 1 ]] || refuse "run view missing --repo/--job/--log"
  f="$FAKE_GH_FIXDIR/job-log-${jid}.txt"
  if [[ -f "$f" ]]; then cat "$f"; exit 0; fi
  exit 1
fi

if [[ "${1:-}" == "api" ]]; then
  shift
  allow_esc=0
  endpoint=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --allow-escape-sequences) allow_esc=1; shift ;;
      -*) refuse "api unknown flag: $1" ;;
      *)
        [[ -z "$endpoint" ]] || refuse "api extra positional arg: $1"
        endpoint="$1"; shift ;;
    esac
  done
  [[ -n "$endpoint" ]] || refuse "api missing endpoint"
  path_only="${endpoint%%\?*}"
  query="${endpoint#*\?}"
  [[ "$query" != "$endpoint" ]] || query=""
  out_file=""
  case "$path_only" in
    repos/*/actions/workflows/apply-web-platform-infra.yml/runs)
      [[ "$query" == *"event=workflow_dispatch"* && "$query" == *"branch=main"* && "$query" == *"status=completed"* && "$query" == *"created=%3E%3D"* && "$query" == *"per_page=100"* ]] \
        || refuse "infra runs missing required query selectors: $query"
      out_file="$FAKE_GH_FIXDIR/infra-runs.json" ;;
    repos/*/actions/workflows/scheduled-inngest-health.yml/runs)
      [[ "$query" == *"branch=main"* && "$query" == *"status=completed"* && "$query" == *"created=%3E%3D"* && "$query" == *"per_page=100"* ]] \
        || refuse "census runs missing required query selectors: $query"
      out_file="$FAKE_GH_FIXDIR/census-runs.json" ;;
    repos/*/actions/runs/*/jobs)
      [[ "$query" == *"per_page=100"* ]] || refuse "jobs missing per_page=100: $query"
      rid="${path_only%/jobs}"
      rid="${rid##*/}"
      out_file="$FAKE_GH_FIXDIR/jobs-${rid}.json" ;;
    repos/*/actions/jobs/*/steps/*/logs)
      # Enforce --allow-escape-sequences (gh >= 2.101.0 rejects ANSI logs without it)
      if [[ "$allow_esc" -ne 1 ]]; then
        echo "the response contains terminal escape sequences; pass --allow-escape-sequences" >&2
        exit 1
      fi
      rest="${path_only#repos/*/actions/jobs/}"
      jid="${rest%%/steps/*}"
      sno="${rest##*/steps/}"
      sno="${sno%/logs}"
      out_file="$FAKE_GH_FIXDIR/step-log-${jid}-${sno}.txt" ;;
    *)
      refuse "unmapped api path: $path_only" ;;
  esac
  if [[ -n "$out_file" && -f "$out_file" ]]; then
    cat "$out_file"
    exit 0
  fi
  echo "FAKE_GH: fixture absent for $endpoint" >&2
  exit 1
fi

refuse "unexpected subcommand: $*"
EOF
chmod 0755 "$FAKE_GH"

GLOBAL_REFUSE_LOG="$WORK/fake-gh.refused"
: > "$GLOBAL_REFUSE_LOG"

run_probe() {
  local fixdir="$1" earliest="$2"
  shift 2
  assert_fixture_dir "$fixdir"
  local call_log="$fixdir/gh.calls"
  : > "$call_log"
  PROBE_RC=0
  PROBE_OUT="$(
    FT13770_GH="$FAKE_GH" \
    FAKE_GH_FIXDIR="$fixdir" \
    FAKE_GH_CALL_LOG="$call_log" \
    FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" \
    GH_TOKEN="ghs_synth_token_for_unit_test_only" \
    SOLEUR_FT_EARLIEST="$earliest" \
    "$@" \
    bash "$PROBE" 2>&1
  )" || PROBE_RC=$?
}

mk_fix() {
  local d="$WORK/$1"
  mkdir -p "$d"
  printf '%s' "$d"
}

write_valid_replace() {
  local d="$1" run_id="$2" job_id="$3" ready_ts="$4"
  assert_fixture_dir "$d"
  cat > "$d/infra-runs.json" <<EOF
{"total_count":1,"workflow_runs":[{"id":${run_id},"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}]}
EOF
  cat > "$d/jobs-${run_id}.json" <<EOF
{"total_count":1,"jobs":[{"id":${job_id},"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"${ready_ts}","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:08:00Z"}]}]}
EOF
  printf 'web_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:08:01Z web-host-replace web-2 — fresh-host Sentry pointer\nweb_host_replace\tSurface fresh-host Sentry breadcrumb trail\t%s fresh-host boot reached fresh_boot_ready\n' "$ready_ts" > "$d/job-log-${job_id}.txt"
}

echo "=== cloudflared-pq-tunnel-13770.test.sh (#13770 Guard 4) ==="

# Case 1: Executable bit + structural never-0/never-1 trap
CASES=$((CASES + 1))
if [[ -x "$PROBE" ]] && grep -qE "trap '.*0\|1.*exit 3.*' EXIT" "$PROBE"; then
  pass "Case 1: probe is executable (0755) and carries structural never-0/never-1 EXIT trap"
else
  fail "Case 1: probe missing +x or structural never-0/never-1 trap"
fi

# Case 2: AP-027 missing SOLEUR_FT_EARLIEST -> exit 3 with 0 gh calls
f2="$(mk_fix c2)"
run_probe "$f2" ""
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* && ! -s "$f2/gh.calls" ]]; then
  pass "Case 2: missing SOLEUR_FT_EARLIEST -> exit 3 with zero gh calls (AP-027)"
else
  fail "Case 2: expected exit 3 + 0 gh calls, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 3: AP-027 malformed SOLEUR_FT_EARLIEST -> exit 3 with 0 gh calls
f3="$(mk_fix c3)"
run_probe "$f3" "2026-12-10"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* && ! -s "$f3/gh.calls" ]]; then
  pass "Case 3: malformed SOLEUR_FT_EARLIEST -> exit 3 with zero gh calls (AP-027)"
else
  fail "Case 3: expected exit 3 + 0 gh calls, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 4: #7797 xtrace refusal with GH_TOKEN / GITHUB_TOKEN / GH_ENTERPRISE_TOKEN -> exit 78, 0 gh calls, no token leak
f4="$(mk_fix c4)"
: > "$f4/gh.calls"
rc4=0
out4="$(
  FT13770_GH="$FAKE_GH" \
  FAKE_GH_FIXDIR="$f4" \
  FAKE_GH_CALL_LOG="$f4/gh.calls" \
  FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" \
  GH_TOKEN="ghs_synth_token_for_unit_test_only" \
  SOLEUR_FT_EARLIEST="2026-12-10T14:00:00Z" \
  bash -x "$PROBE" 2>&1
)" || rc4=$?
rc4b=0
out4b="$(
  FT13770_GH="$FAKE_GH" \
  FAKE_GH_FIXDIR="$f4" \
  FAKE_GH_CALL_LOG="$f4/gh.calls" \
  FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" \
  GH_TOKEN="" GITHUB_TOKEN="ghs_synth_github_token_only" \
  SOLEUR_FT_EARLIEST="2026-12-10T14:00:00Z" \
  bash -x "$PROBE" 2>&1
)" || rc4b=$?
CASES=$((CASES + 1))
if [[ "$rc4" -eq 78 && "$rc4b" -eq 78 && ! -s "$f4/gh.calls" \
   && "$out4" != *"ghs_synth_token_for_unit_test_only"* \
   && "$out4b" != *"ghs_synth_github_token_only"* ]]; then
  pass "Case 4: bash -x with GH_TOKEN or GITHUB_TOKEN -> exit 78, zero gh calls, zero token leak (#7797)"
else
  fail "Case 4: expected exit 78 + 0 calls + no leak, got rc4=$rc4 rc4b=$rc4b"
fi

# Case 5: Missing GH_TOKEN -> exit 3 with 0 gh calls
f5="$(mk_fix c5)"
: > "$f5/gh.calls"
rc5=0
out5="$(
  FT13770_GH="$FAKE_GH" \
  FAKE_GH_FIXDIR="$f5" \
  FAKE_GH_CALL_LOG="$f5/gh.calls" \
  FAKE_GH_REFUSE_LOG="$GLOBAL_REFUSE_LOG" \
  GH_TOKEN="" \
  SOLEUR_FT_EARLIEST="2026-12-10T14:00:00Z" \
  bash "$PROBE" 2>&1
)" || rc5=$?
CASES=$((CASES + 1))
if [[ "$rc5" -eq 3 && "$out5" == *"CANNOT ESTABLISH"* && ! -s "$f5/gh.calls" ]]; then
  pass "Case 5: missing GH_TOKEN -> exit 3 with zero gh calls"
else
  fail "Case 5: expected exit 3 + 0 calls, got rc=$rc5 out=$out5"
fi

# Case 6: plan_only=true run (trail step conclusion=skipped) ignored -> exit 2 NOT YET
f6="$(mk_fix c6)"
cat > "$f6/infra-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":1001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}]}
EOF
cat > "$f6/jobs-1001.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2001,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"2026-12-10T15:03:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"skipped","started_at":"2026-12-10T15:02:00Z"}]}]}
EOF
run_probe "$f6" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* ]]; then
  pass "Case 6: plan_only=true skipped trail step ignored -> exit 2 NOT YET"
else
  fail "Case 6: expected exit 2 NOT YET, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 7: Pre-replace (no web-2 replace yet) -> exit 2 NOT YET
f7="$(mk_fix c7)"
printf '{"total_count":0,"workflow_runs":[]}\n' > "$f7/infra-runs.json"
run_probe "$f7" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* ]]; then
  pass "Case 7: no completed web-2 web_host_replace yet -> exit 2 NOT YET"
else
  fail "Case 7: expected exit 2 NOT YET, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 8: Census job started_at <= replace_ready_ts (even if completed_at > replace_ready_ts) -> exit 2 NOT YET
f8="$(mk_fix c8)"
write_valid_replace "$f8" 1002 2002 "2026-12-10T15:10:00Z"
cat > "$f8/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3001,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:09:00Z"}]}
EOF
cat > "$f8/jobs-3001.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4001,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:09:50Z","completed_at":"2026-12-10T15:11:00Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:10:50Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f8/step-log-4001-4.txt"
run_probe "$f8" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* ]]; then
  pass "Case 8: census job started_at <= replace_ready_ts rejected (even though completed_at > replace_ready_ts) -> exit 2"
else
  fail "Case 8: expected exit 2, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 9: Non-main branch spoof census run -> ignored (exit 2)
f9="$(mk_fix c9)"
write_valid_replace "$f9" 1003 2003 "2026-12-10T15:10:00Z"
cat > "$f9/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3002,"head_branch":"attacker-branch","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:20:00Z"}]}
EOF
run_probe "$f9" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 2 && "$PROBE_OUT" == *"NOT YET"* ]]; then
  pass "Case 9: non-main branch spoof census run ignored -> exit 2"
else
  fail "Case 9: expected exit 2, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 10: Cross-file emitter->parser round-trip with ANSI decoy + UTF-8 BOM + CRLF -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP
f10="$(mk_fix c10)"
write_valid_replace "$f10" 1004 2004 "2026-12-10T15:10:00Z"
cat > "$f10/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3003,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:20:00Z"}]}
EOF
cat > "$f10/jobs-3003.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4003,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
# Drive real classify_connector_census + classify_conn_versions + classify_conn_pqc to build the emitted line!
RT_BODY='{"success":true,"errors":[],"messages":[],"result":[{"id":"a281fb1b0000000000000000000000ab","features":["allow_remote_config","postquantum"],"conns":[{"id":"c1","colo_name":"hel0","client_version":"2026.10.4"}]}]}'
read -r rt_v rt_c <<<"$(classify_connector_census 200 "$RT_BODY")"
read -r rt_vv rt_vb rt_vu <<<"$(classify_conn_versions "$RT_BODY")"
read -r rt_pv rt_pok rt_pm rt_pu <<<"$(classify_conn_pqc 200 "$RT_BODY")"
# Include ANSI-prefixed echoed source decoy + ##[group] + UTF-8 BOM + CRLF before the real emitted line
printf '\357\273\2772026-12-10T15:20:06Z ##[group]Run set -euo pipefail\r\n2026-12-10T15:20:06Z \033[36;1mecho "SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_not_advertised pq_connectors=0 non_pq_connectors=1 unreadable_pq_connectors=0 tunnel=deadbeef"\033[0m\r\n2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=%s count=%s version_verdict=%s below_floor_conns=%s unreadable_conns=%s pqc_verdict=%s pq_connectors=%s non_pq_connectors=%s unreadable_pq_connectors=%s tunnel=6410c1ec\r\n' \
  "$rt_v" "$rt_c" "$rt_vv" "$rt_vb" "$rt_vu" "$rt_pv" "$rt_pok" "$rt_pm" "$rt_pu" > "$f10/step-log-4003-4.txt"
run_probe "$f10" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP"* && "$PROBE_OUT" == *"https://github.com/jikig-ai/soleur/actions/runs/3003"* ]]; then
  pass "Case 10: real classify_conn_pqc round-trip + ANSI decoy/BOM/CRLF -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP"
else
  fail "Case 10: expected exit 5 VERIFIED_READY_FOR_LEDGER_FLIP, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 11: Post-replace run 1 pq_strict followed by run 2 pq_not_advertised -> exit 5 PQC_REGRESSION
f11="$(mk_fix c11)"
write_valid_replace "$f11" 1005 2005 "2026-12-10T15:10:00Z"
cat > "$f11/census-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":3011,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:35:00Z"},
  {"id":3010,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:20:00Z"}
]}
EOF
cat > "$f11/jobs-3010.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4010,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
cat > "$f11/jobs-3011.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4011,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:35:05Z","completed_at":"2026-12-10T15:35:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f11/step-log-4010-4.txt"
printf '2026-12-10T15:35:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_not_advertised pq_connectors=0 non_pq_connectors=1 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f11/step-log-4011-4.txt"
run_probe "$f11" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: PQC_REGRESSION"* ]]; then
  pass "Case 11: second-run pq_not_advertised after clean run -> exit 5 PQC_REGRESSION"
else
  fail "Case 11: expected exit 5 PQC_REGRESSION, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 12: >=2 consecutive post-replace verdict=ok count=1 pq_unreadable unreadable_pq_connectors>=1 -> exit 5 PQC_FEATURES_ABSENT_IN_CF_API
f12="$(mk_fix c12)"
write_valid_replace "$f12" 1006 2006 "2026-12-10T15:10:00Z"
cat > "$f12/census-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":3021,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:35:00Z"},
  {"id":3020,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:20:00Z"}
]}
EOF
cat > "$f12/jobs-3020.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4020,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
cat > "$f12/jobs-3021.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4021,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:35:05Z","completed_at":"2026-12-10T15:35:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_unreadable pq_connectors=0 non_pq_connectors=0 unreadable_pq_connectors=1 tunnel=6410c1ec\n' > "$f12/step-log-4020-4.txt"
printf '2026-12-10T15:35:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_unreadable pq_connectors=0 non_pq_connectors=0 unreadable_pq_connectors=1 tunnel=6410c1ec\n' > "$f12/step-log-4021-4.txt"
run_probe "$f12" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: PQC_FEATURES_ABSENT_IN_CF_API"* ]]; then
  pass "Case 12: >=2 consecutive post-replace pq_unreadable -> exit 5 PQC_FEATURES_ABSENT_IN_CF_API"
else
  fail "Case 12: expected exit 5 PQC_FEATURES_ABSENT_IN_CF_API, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 13: Single transient pq_unreadable run -> exit 3 CANNOT ESTABLISH
f13="$(mk_fix c13)"
write_valid_replace "$f13" 1007 2007 "2026-12-10T15:10:00Z"
cat > "$f13/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3030,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:20:00Z"}]}
EOF
cat > "$f13/jobs-3030.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4030,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_unreadable pq_connectors=0 non_pq_connectors=0 unreadable_pq_connectors=1 tunnel=6410c1ec\n' > "$f13/step-log-4030-4.txt"
run_probe "$f13" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* ]]; then
  pass "Case 13: single transient pq_unreadable -> exit 3 CANNOT ESTABLISH"
else
  fail "Case 13: expected exit 3 CANNOT ESTABLISH, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 14: Pagination truncation (total_count > length on jobs) -> exit 3
f14="$(mk_fix c14)"
cat > "$f14/infra-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":1008,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}]}
EOF
cat > "$f14/jobs-1008.json" <<'EOF'
{"total_count":150,"jobs":[{"id":2008,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"2026-12-10T15:10:00Z","steps":[]}]}
EOF
run_probe "$f14" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* ]]; then
  pass "Case 14: truncated jobs page (total_count > length) -> exit 3 CANNOT ESTABLISH"
else
  fail "Case 14: expected exit 3, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 15: UNKNOWN STEP attribution expiry recovery with before/target/after ##[group]Run fences + 1s clock skew
f15="$(mk_fix c15)"
cat > "$f15/infra-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":1009,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}]}
EOF
cat > "$f15/jobs-1009.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2009,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"2026-12-10T15:10:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:08:00Z"}]}]}
EOF
printf 'web_host_replace\tUNKNOWN STEP\t2026-12-10T15:02:00Z ##[group]Run echo pre-step\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:02:01Z earlier noise\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:07:59Z ##[group]Run bash apps/web-platform/infra/scripts/fresh-host-boot-trail.sh\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:08:01Z \033[36;1mweb-host-replace web-2 decoy\033[0m\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:08:05Z web-host-replace web-2 — fresh-host Sentry pointer\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:10:00Z fresh-host boot reached fresh_boot_ready\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:11:00Z ##[group]Run echo post-step\nweb_host_replace\tUNKNOWN STEP\t2026-12-10T15:11:01Z fresh-host boot reached fresh_boot_ready\n' > "$f15/job-log-2009.txt"
cat > "$f15/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3040,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:20:00Z"}]}
EOF
cat > "$f15/jobs-3040.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4040,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f15/step-log-4040-4.txt"
run_probe "$f15" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP"* && "$PROBE_OUT" == *"replace_ready_ts=2026-12-10T15:10:00Z"* ]]; then
  pass "Case 15: UNKNOWN STEP multi-group fence + 1s skew + ANSI decoy -> exit 5 with exact replace_ready_ts"
else
  fail "Case 15: expected exit 5 + replace_ready_ts=15:10:00Z, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 16: Duplicate verdict lines in step log (cardinality != 1) -> exit 3
f16="$(mk_fix c16)"
write_valid_replace "$f16" 1010 2010 "2026-12-10T15:10:00Z"
cat > "$f16/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3050,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:20:00Z"}]}
EOF
cat > "$f16/jobs-3050.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4050,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n2026-12-10T15:20:21Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f16/step-log-4050-4.txt"
run_probe "$f16" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* ]]; then
  pass "Case 16: duplicate SOLEUR_ORIGIN_HOST_CHURN verdict= lines (cardinality 2 != 1) -> exit 3"
else
  fail "Case 16: expected exit 3, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 17: Non-consecutive pq_unreadable resets counter (pq_unreadable -> pq_strict -> pq_unreadable -> exit 3, NOT 5)
#          and historical pq_unreadable x2 followed by pq_strict recovers cleanly -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP
f17="$(mk_fix c17)"
write_valid_replace "$f17" 1011 2011 "2026-12-10T15:10:00Z"
cat > "$f17/census-runs.json" <<'EOF'
{"total_count":3,"workflow_runs":[
  {"id":3062,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:50:00Z"},
  {"id":3061,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:35:00Z"},
  {"id":3060,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:20:00Z"}
]}
EOF
for pair in "3060:4060:15:20:05" "3061:4061:15:35:05" "3062:4062:15:50:05"; do
  IFS=: read -r r j hh mm ss <<<"$pair"
  cat > "$f17/jobs-${r}.json" <<EOF
{"total_count":1,"jobs":[{"id":${j},"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T${hh}:${mm}:${ss}Z","completed_at":"2026-12-10T${hh}:${mm}:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
done
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_unreadable pq_connectors=0 non_pq_connectors=0 unreadable_pq_connectors=1 tunnel=6410c1ec\n' > "$f17/step-log-4060-4.txt"
printf '2026-12-10T15:35:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f17/step-log-4061-4.txt"
printf '2026-12-10T15:50:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_unreadable pq_connectors=0 non_pq_connectors=0 unreadable_pq_connectors=1 tunnel=6410c1ec\n' > "$f17/step-log-4062-4.txt"
run_probe "$f17" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* ]]; then
  pass "Case 17: non-consecutive pq_unreadable (unread->strict->unread) resets counter -> exit 3 (not false 5)"
else
  fail "Case 17: expected exit 3, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 18: Transient multi_connector cutover drain (pq_not_advertised) followed by steady-state pq_strict -> VERIFIED_READY_FOR_LEDGER_FLIP
f18="$(mk_fix c18)"
write_valid_replace "$f18" 1012 2012 "2026-12-10T15:10:00Z"
cat > "$f18/census-runs.json" <<'EOF'
{"total_count":250,"workflow_runs":[
  {"id":3071,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:35:00Z"},
  {"id":3070,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:20:00Z"}
]}
EOF
cat > "$f18/jobs-3070.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4070,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
cat > "$f18/jobs-3071.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4071,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:35:05Z","completed_at":"2026-12-10T15:35:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=multi_connector count=2 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_not_advertised pq_connectors=1 non_pq_connectors=1 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f18/step-log-4070-4.txt"
printf '2026-12-10T15:35:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f18/step-log-4071-4.txt"
run_probe "$f18" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP"* ]]; then
  pass "Case 18: transient multi_connector drain + total_count=250 converges cleanly to exit 5 VERIFIED_READY_FOR_LEDGER_FLIP"
else
  fail "Case 18: expected exit 5 VERIFIED_READY_FOR_LEDGER_FLIP, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 19: pq_strict paired with version_verdict=below_floor -> exit 3 (never VERIFIED_READY_FOR_LEDGER_FLIP)
f19="$(mk_fix c19)"
write_valid_replace "$f19" 1013 2013 "2026-12-10T15:10:00Z"
cat > "$f19/census-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":3080,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:20:00Z"}]}
EOF
cat > "$f19/jobs-3080.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4080,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=below_floor below_floor_conns=1 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f19/step-log-4080-4.txt"
run_probe "$f19" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* ]]; then
  pass "Case 19: pq_strict with version_verdict=below_floor refused -> exit 3"
else
  fail "Case 19: expected exit 3, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 20: NEWER web-20 (15:40Z > 15:35Z census) rejected + cancelled census step ignored without poisoning clean run
# Putting web-20 AFTER the census ensures weakening `web-2([^0-9]|$)` -> `web-2` breaks this test (exit 2 instead of 5).
f20="$(mk_fix c20)"
cat > "$f20/infra-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":1014,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:38:00Z"},
  {"id":1015,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}
]}
EOF
cat > "$f20/jobs-1014.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2014,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:38:10Z","completed_at":"2026-12-10T15:40:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:39:00Z"}]}]}
EOF
printf 'web_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:39:01Z web-host-replace web-20 — other host\nweb_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:40:00Z fresh-host boot reached fresh_boot_ready\n' > "$f20/job-log-2014.txt"
cat > "$f20/jobs-1015.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2015,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"2026-12-10T15:10:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:08:00Z"}]}]}
EOF
printf 'web_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:08:01Z web-host-replace web-2 — fresh-host Sentry pointer\nweb_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:10:00Z fresh-host boot reached fresh_boot_ready\n' > "$f20/job-log-2015.txt"
cat > "$f20/census-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":3091,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:35:00Z"},
  {"id":3090,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"cancelled","event":"schedule","created_at":"2026-12-10T15:20:00Z"}
]}
EOF
cat > "$f20/jobs-3090.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4090,"name":"connector_census","status":"completed","conclusion":"cancelled","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:10Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"skipped"}]}]}
EOF
cat > "$f20/jobs-3091.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4091,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:35:05Z","completed_at":"2026-12-10T15:35:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:35:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=1 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f20/step-log-4091-4.txt"
run_probe "$f20" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 5 && "$PROBE_OUT" == *"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP"* && "$PROBE_OUT" == *"replace_ready_ts=2026-12-10T15:10:00Z"* ]]; then
  pass "Case 20: web-20 rejected and cancelled connector_census ignored without poisoning clean run -> exit 5"
else
  fail "Case 20: expected exit 5 with replace_ready_ts=15:10:00Z, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 21: Successful web_host_replace with empty/unparseable trail -> exit 3 (never silent exit 2)
f21="$(mk_fix c21)"
cat > "$f21/infra-runs.json" <<'EOF'
{"total_count":1,"workflow_runs":[{"id":1016,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}]}
EOF
cat > "$f21/jobs-1016.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2016,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"2026-12-10T15:10:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:08:00Z"}]}]}
EOF
: > "$f21/job-log-2016.txt"
run_probe "$f21" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* ]]; then
  pass "Case 21: successful web_host_replace with unreadable trail fails closed -> exit 3 (not silent exit 2)"
else
  fail "Case 21: expected exit 3, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 22: EARLY_RE (doppler_read_failed) -> exit 3 AND fork-repo spoof -> exit 2
f22="$(mk_fix c22)"
write_valid_replace "$f22" 1017 2017 "2026-12-10T15:10:00Z"
cat > "$f22/census-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":3095,"head_branch":"main","head_repository":{"full_name":"attacker/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:35:00Z"},
  {"id":3094,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:20:00Z"}
]}
EOF
cat > "$f22/jobs-3094.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4094,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=census_unavailable count=-1 version_verdict=version_unreadable pqc_verdict=pq_unreadable reason=doppler_read_failed\n' > "$f22/step-log-4094-4.txt"
run_probe "$f22" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"CANNOT ESTABLISH"* && "$PROBE_OUT" == *"verdict=census_unavailable"* ]]; then
  pass "Case 22: EARLY_RE doppler_read_failed parsed cleanly + fork-repo spoof ignored -> exit 3"
else
  fail "Case 22: expected exit 3 with verdict=census_unavailable, got rc=$PROBE_RC out=$PROBE_OUT"
fi

# Case 23: Source-read parity against real workflows and fresh-host-boot-trail.sh + zero FAKE_GH refusals
CASES=$((CASES + 1))
if grep -qF 'name: Surface fresh-host Sentry breadcrumb trail' "$ROOT/.github/workflows/apply-web-platform-infra.yml" \
   && grep -qF 'name: Census tunnel connectors (ADR-114 I1)' "$ROOT/.github/workflows/scheduled-inngest-health.yml" \
   && grep -qF 'fresh-host boot reached fresh_boot_ready' "$ROOT/apps/web-platform/infra/scripts/fresh-host-boot-trail.sh" \
   && [[ ! -s "$GLOBAL_REFUSE_LOG" ]]; then
  pass "Case 23: real workflow step names + boot-trail strings match probe constants and strict FAKE_GH recorded 0 refusals"
else
  fail "Case 23: workflow/trail parity failed or FAKE_GH refused calls: $(cat "$GLOBAL_REFUSE_LOG")"
fi

# Case 24: Multi-replace picks newest (15:10Z over 15:05Z), ignores Step-1 fork-repo spoof, and refuses final multi_connector+pq_strict (exit 3)
f24="$(mk_fix c24)"
cat > "$f24/infra-runs.json" <<'EOF'
{"total_count":3,"workflow_runs":[
  {"id":1022,"head_branch":"main","head_repository":{"full_name":"attacker/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:50:00Z"},
  {"id":1021,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:08:00Z"},
  {"id":1020,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"workflow_dispatch","created_at":"2026-12-10T15:00:00Z"}
]}
EOF
cat > "$f24/jobs-1020.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2020,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:01:00Z","completed_at":"2026-12-10T15:05:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:04:00Z"}]}]}
EOF
printf 'web_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:04:01Z web-host-replace web-2 — first\nweb_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:05:00Z fresh-host boot reached fresh_boot_ready\n' > "$f24/job-log-2020.txt"
cat > "$f24/jobs-1021.json" <<'EOF'
{"total_count":1,"jobs":[{"id":2021,"name":"web_host_replace","status":"completed","conclusion":"success","started_at":"2026-12-10T15:08:10Z","completed_at":"2026-12-10T15:10:00Z","steps":[{"name":"Surface fresh-host Sentry breadcrumb trail","number":9,"conclusion":"success","started_at":"2026-12-10T15:09:00Z"}]}]}
EOF
printf 'web_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:09:01Z web-host-replace web-2 — second\nweb_host_replace\tSurface fresh-host Sentry breadcrumb trail\t2026-12-10T15:10:00Z fresh-host boot reached fresh_boot_ready\n' > "$f24/job-log-2021.txt"
cat > "$f24/census-runs.json" <<'EOF'
{"total_count":2,"workflow_runs":[
  {"id":3099,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:20:00Z"},
  {"id":3098,"head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"},"status":"completed","conclusion":"success","event":"schedule","created_at":"2026-12-10T15:07:00Z"}
]}
EOF
cat > "$f24/jobs-3098.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4098,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:07:05Z","completed_at":"2026-12-10T15:07:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:07:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=1 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_not_advertised pq_connectors=0 non_pq_connectors=1 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f24/step-log-4098-4.txt"
cat > "$f24/jobs-3099.json" <<'EOF'
{"total_count":1,"jobs":[{"id":4099,"name":"connector_census","status":"completed","conclusion":"success","started_at":"2026-12-10T15:20:05Z","completed_at":"2026-12-10T15:20:30Z","steps":[{"name":"Census tunnel connectors (ADR-114 I1)","number":4,"conclusion":"success"}]}]}
EOF
printf '2026-12-10T15:20:20Z SOLEUR_ORIGIN_HOST_CHURN verdict=multi_connector count=2 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=2 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=6410c1ec\n' > "$f24/step-log-4099-4.txt"
run_probe "$f24" "2026-12-10T14:00:00Z"
CASES=$((CASES + 1))
if [[ "$PROBE_RC" -eq 3 && "$PROBE_OUT" == *"verdict=multi_connector"* ]]; then
  pass "Case 24: multi-replace picks newest (15:10Z), ignores Step-1 fork spoof, and refuses final multi_connector+pq_strict -> exit 3"
else
  fail "Case 24: expected exit 3 with verdict=multi_connector, got rc=$PROBE_RC out=$PROBE_OUT"
fi

echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

MIN_CASES=24
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
