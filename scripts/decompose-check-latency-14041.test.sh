#!/usr/bin/env bash
# decompose-check-latency-14041.test.sh — offline fixture & mock-gh test suite
# for scripts/decompose-check-latency-14041.sh (#14041, epic #11556).
#
# Covers Guard Contract 1 (M1-M3), Guard Contract 2 (M1-M3), and Scenarios T1-T14.
# Zero network calls; runs safely under GITHUB_ACTIONS=true and trap '' PIPE.

export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

REPO_ROOT="$(python3 -c 'import os,sys; print(os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1]))))' "${BASH_SOURCE[0]}")"
SUT="$REPO_ROOT/scripts/decompose-check-latency-14041.sh"

PASS=0
FAIL=0
FAILED=()

pass() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); FAILED+=("$1"); printf '  FAIL: %s\n' "$1" >&2; }

# Instrument self-test: prove pass() and fail() both mutate counters before trusting any assertion.
_iv_p="$PASS"; _iv_f="$FAIL"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$PASS" -ne $((_iv_p + 1)) || "$FAIL" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: pass/fail counters did not increment\n' >&2
  exit 1
fi
PASS=0; FAIL=0; FAILED=()

# Canonical copy — byte-for-byte identical to plugins/soleur/test/test-helpers.sh (#7652).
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

assert_fixture_dir "$TMPDIR"
SANDBOX="$(mktemp -d "${TMPDIR%/}/decomp-14041-test.XXXXXXXX")" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
assert_fixture_dir "$SANDBOX"

cleanup() {
  trap '' INT TERM HUP
  if [[ -n "${SANDBOX:-}" ]]; then
    assert_fixture_dir "$SANDBOX"
    rm -rf "$SANDBOX"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

assert_eq() {
  local want="$1" got="$2" msg="$3"
  if [[ "$want" == "$got" ]]; then
    pass "$msg"
  else
    fail "$msg (want='$want' got='$got')"
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if grep -Fq -- "$needle" <<<"$haystack"; then
    pass "$msg"
  else
    fail "$msg (missing '$needle')"
  fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if grep -Fq -- "$needle" <<<"$haystack"; then
    fail "$msg (unexpected '$needle')"
  else
    pass "$msg"
  fi
}

finish() {
  local ran=$((PASS + FAIL))
  printf '=== Results: %d passed, %d failed (ran=%d) ===\n' "$PASS" "$FAIL" "$ran"
  if [[ "$FAIL" -gt 0 ]]; then
    printf 'FAILED ASSERTIONS:\n' >&2
    printf '  - %s\n' "${FAILED[@]}" >&2
    return 1
  fi
  return 0
}

# Helper: build fixtures cleanly in Python under $SANDBOX/<name>.
make_case_dir() {
  local d="$SANDBOX/$1"
  assert_fixture_dir "$d"
  rm -rf "$d"
  mkdir -p "$d"
  printf '%s' "$d"
}

run_sut() {
  # Usage: run_sut <out_prefix> <cmd...>
  local prefix="$1"; shift
  assert_fixture_dir "${prefix%/*}"
  local rc=0
  "$@" >"${prefix}.out" 2>"${prefix}.err" || rc=$?
  printf '%s' "$rc" >"${prefix}.rc"
}

tsv_field() {
  # Extract column (1-based) from TSV output for (check, surface).
  python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys
path, check, surface, col_name = sys.argv[1:5]
headers = None
for line in open(path, encoding="utf-8"):
    if line.startswith("#") or not line.strip():
        continue
    parts = line.rstrip("\n").split("\t")
    if headers is None:
        headers = parts
        continue
    if len(parts) == len(headers) and parts[0] == check and parts[1] == surface:
        print(parts[headers.index(col_name)])
        sys.exit(0)
sys.exit(1)
PY
}

# ── Guard 1 / T10: xtrace exit 78 & GITHUB_ACTIONS=true refusal & single gh chokepoint ──
echo "=== T10 / Guard 1: xtrace, GITHUB_ACTIONS refusal, chokepoint ==="

if [[ ! -f "$SUT" ]]; then
  fail "SUT exists at scripts/decompose-check-latency-14041.sh"
  exit 1
fi
pass "SUT exists at scripts/decompose-check-latency-14041.sh"

# T10a: --help exits 0 and prints --fixture
d_t10="$(make_case_dir t10)"
assert_fixture_dir "$d_t10"
run_sut "$d_t10/help" bash "$SUT" --help
assert_eq "0" "$(cat "$d_t10/help.rc")" "T10a: --help exits 0"
assert_contains "$(cat "$d_t10/help.out")" "--fixture" "T10a: --help prints --fixture"
assert_contains "$(cat "$d_t10/help.out")" "--save-fetch" "T10a: --help prints --save-fetch"

# Create a logging gh stub that fails loud if ever called in refused modes
mkdir -p "$d_t10/bin"
cat >"$d_t10/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'CALLED %s\n' "$*" >> "$GH_LOG"
exit 99
STUB
chmod +x "$d_t10/bin/gh"

# T10b: bash -x --help exits 78 with zero traced commands before [FATAL]
: >"$d_t10/gh-xtrace.log"
run_sut "$d_t10/xtrace_help" env GH_LOG="$d_t10/gh-xtrace.log" PATH="$d_t10/bin:$PATH" bash -x "$SUT" --help
assert_eq "78" "$(cat "$d_t10/xtrace_help.rc")" "T10b: bash -x --help exits 78"
assert_contains "$(cat "$d_t10/xtrace_help.err")" "[FATAL]" "T10b: bash -x prints [FATAL]"
assert_eq "0" "$(wc -l <"$d_t10/gh-xtrace.log" | tr -d ' ')" "T10b: bash -x --help makes 0 gh calls"
# Check zero non-set/case traced commands before [FATAL]
xtrace_pre_fatal="$(python3 - "$d_t10/xtrace_help.err" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines()
bad = []
for ln in lines:
    if "[FATAL]" in ln:
        break
    s = ln.lstrip("+ ")
    if s.startswith("set ") or s.startswith("case ") or s.startswith("printf "):
        continue
    if s:
        bad.append(ln)
print(len(bad))
PY
)"
assert_eq "0" "$xtrace_pre_fatal" "T10b: zero traced commands before [FATAL] under bash -x"

# T10c: bash -x live mode exits 78 with 0 gh calls
: >"$d_t10/gh-xtrace-live.log"
run_sut "$d_t10/xtrace_live" env GH_LOG="$d_t10/gh-xtrace-live.log" PATH="$d_t10/bin:$PATH" bash -x "$SUT"
assert_eq "78" "$(cat "$d_t10/xtrace_live.rc")" "T10c: bash -x live mode exits 78"
assert_eq "0" "$(wc -l <"$d_t10/gh-xtrace-live.log" | tr -d ' ')" "T10c: bash -x live makes 0 gh calls"

# T10d: GITHUB_ACTIONS=true live mode exits 2 with 0 gh calls
: >"$d_t10/gh-gha.log"
run_sut "$d_t10/gha_live" env GITHUB_ACTIONS=true GH_LOG="$d_t10/gh-gha.log" PATH="$d_t10/bin:$PATH" bash "$SUT"
assert_eq "2" "$(cat "$d_t10/gha_live.rc")" "T10d: GITHUB_ACTIONS=true live exits 2"
assert_contains "$(cat "$d_t10/gha_live.err")" "GITHUB_ACTIONS" "T10d: stderr names GITHUB_ACTIONS"
assert_eq "0" "$(wc -l <"$d_t10/gh-gha.log" | tr -d ' ')" "T10d: GITHUB_ACTIONS=true live makes 0 gh calls"

# T10e: Guard 1 assembly — zero sourced files, single gh_api_get(), single gh invocation chokepoint
assembly_check="$(python3 - "$SUT" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
# Split off embedded python heredoc so we inspect bash wrapper lines only
bash_lines = []
in_heredoc = False
delim = None
for ln in text.splitlines():
    if in_heredoc:
        if ln.strip() == delim:
            in_heredoc = False
            delim = None
        continue
    m = re.search(r"<<-?\s*'?([A-Za-z0-9_]+)'?", ln)
    bash_lines.append(ln)
    if m:
        in_heredoc = True
        delim = m.group(1)

sources = [l for l in bash_lines if re.match(r"^\s*(source|\.)\s+", l)]
gh_fn_defs = [l for l in bash_lines if re.match(r"^\s*gh_api_get\s*\(\)", l)]
# Find gh_api_get body range
in_gh_fn = False
outside_gh_calls = []
for l in bash_lines:
    stripped = l.strip()
    if stripped.startswith("#"):
        continue
    if re.match(r"^gh_api_get\s*\(\)", stripped):
        in_gh_fn = True
        continue
    if in_gh_fn and stripped == "}":
        in_gh_fn = False
        continue
    if not in_gh_fn:
        # Ignore command -v gh tool checks
        cleaned = re.sub(r"command\s+-v\s+gh\b", "", stripped)
        if re.search(r"(^|[;&|(]\s*)(command\s+|env\s+[^;&|]*\s+)?['\"]?gh['\"]?\s+api\b", cleaned):
            outside_gh_calls.append(stripped)
print(f"sources={len(sources)} defs={len(gh_fn_defs)} outside={len(outside_gh_calls)}")
PY
)"
assert_eq "sources=0 defs=1 outside=0" "$assembly_check" "T10e / Guard 1: zero sources, single gh_api_get(), zero outside gh api calls"

# ── T1 + T2 + T3: Telescoping, fractional ISO-8601, sweep-line union, upstream sub-tags ──
echo "=== T1 / T2 / T3: Telescoping, sweep-line parallel shards, upstream sub-tags ==="

d_t1="$(make_case_dir t1)"
assert_fixture_dir "$d_t1"
python3 - "$d_t1" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta

base = sys.argv[1]
t0 = datetime(2026, 12, 17, 8, 0, 0, tzinfo=timezone.utc)
def iso(sec, frac=""):
    dt = t0 + timedelta(seconds=sec)
    return dt.strftime("%Y-%m-%dT%H:%M:%S") + frac + "Z"

req = [
    "oracle-review-required",
    "sentry-destroy-required",
    "tenant-integration-required",
    "test",
]
with open(os.path.join(base, "required.txt"), "w", encoding="utf-8", newline="\n") as f:
    for r in req:
        f.write(r + "\n")

with open(os.path.join(base, "bounds.tsv"), "w", encoding="utf-8", newline="\n") as f:
    f.write("oracle-review-required\t180\t120\t0.30\n")
    f.write("sentry-destroy-required\t180\t120\t0.30\n")
    f.write("tenant-integration-required\t960\t180\t0.30\n")
    f.write("test\t2220\t2100\t0.30\n")

sha_pr = "a" * 40
sha_mg = "b" * 40

# PR ci.yml run (id=1001, created at t0+0.456Z)
runs_pr = {"workflow_runs": [{
    "id": 1001, "check_suite_id": 5001, "head_sha": sha_pr,
    "created_at": iso(0, ".456"), "run_started_at": iso(5, ".123"), "run_attempt": 1
}]}
runs_mg = {"workflow_runs": [{
    "id": 2001, "check_suite_id": 6001, "head_sha": sha_mg,
    "created_at": iso(0), "run_started_at": iso(2), "run_attempt": 1
}]}
json.dump(runs_pr, open(os.path.join(base, "runs_pull_request.json"), "w"))
json.dump(runs_mg, open(os.path.join(base, "runs_merge_group.json"), "w"))

# PR checks:
# 1) oracle-review-required in ci.yml (1001): root job (t_first_job = t0+10, jc=t0+10, js=t0+70, je=t0+90)
#    anchor_skew=0, conc=10, dag=0, queue=60, exec=20, lat=90 -> runner-queue (66.7%)
# 2) test in ci.yml (1001): preceded by 4 parallel upstream shards ALL executing [t0+60, t0+360] (300s)
#    plus staggered overlap job A exec [t0+70, t0+110] and job B queue [t0+80, t0+100] (completely inside E)
#    and job C queue [t0+10, t0+60] (50s queue before E) -> total dag=350s: exec=300, queue=50, gap=0
#    test job itself: jc=t0+360, js=t0+370, je=t0+380 -> conc=10, dag=350, queue=10, exec=10, lat=380
# 3) sentry-destroy-required in sibling run 1002:
#    own_run created at t0-40 (negative anchor_skew = -40!), first_job (detect-changes) created at t0+60 (conc=100)
#    detect-changes: jc=t0+60, js=t0+460 (400s queue), je=t0+480 (20s exec); plan_pr skipped
#    sentry-destroy-required: jc=t0+480 (dag=420: up_q=400, up_exec=20, gap=0 -> upstream-queue), js=t0+490 (q=10), je=t0+510 (exec=20)
#    lat = 510 - 0 = 510; raw sum = -40 + 100 + 420 + 10 + 20 = 510!
# 4) tenant-integration-required in sibling run 1003:
#    own_run created at t0+0, first_job (tenant-integration) jc=t0+5 (conc=5), js=t0+25 (20s q), je=t0+625 (600s exec)
#    tenant-integration-required: jc=t0+625 (dag=620: up_exec=600, up_q=20 -> upstream-exec), js=t0+635 (q=10), je=t0+655 (exec=20)
#    lat = 655
checks_pr = {"check_runs": [
    {"id": 11, "name": "oracle-review-required", "conclusion": "success",
     "started_at": iso(70, ".789"), "completed_at": iso(90, ".999"),
     "check_suite": {"id": 5001},
     "details_url": "https://github.com/jikig-ai/soleur/actions/runs/1001/job/11001"},
    {"id": 12, "name": "test", "conclusion": "success",
     "started_at": iso(370), "completed_at": iso(380),
     "check_suite": {"id": 5001},
     "details_url": "https://github.com/jikig-ai/soleur/actions/runs/1001/job/11002"},
    {"id": 13, "name": "sentry-destroy-required", "conclusion": "success",
     "started_at": iso(490), "completed_at": iso(510),
     "check_suite": {"id": 5002},
     "details_url": "https://github.com/jikig-ai/soleur/actions/runs/1002/job/12001?check_suite_focus=true"},
    {"id": 14, "name": "tenant-integration-required", "conclusion": "success",
     "started_at": iso(635), "completed_at": iso(655),
     "check_suite": {"id": 5003},
     "details_url": "https://github.com/jikig-ai/soleur/actions/runs/1003/job/13001"},
]}
json.dump(checks_pr, open(os.path.join(base, f"checks_{sha_pr}.json"), "w"))

# jobs for ci run 1001
jobs_1001 = {"jobs": [
    {"id": 11001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 10, "run_attempt": 1,
     "created_at": iso(10, ".111"), "started_at": iso(70, ".789"), "completed_at": iso(90, ".999")},
    # 4 parallel shards ALL executing [60, 360] with queue [10, 60]
    {"id": 11011, "name": "test-scripts (1/4)", "conclusion": "success", "runner_id": 11, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11012, "name": "test-scripts (2/4)", "conclusion": "success", "runner_id": 12, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11013, "name": "test-scripts (3/4)", "conclusion": "success", "runner_id": 13, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11014, "name": "test-scripts (4/4)", "conclusion": "success", "runner_id": 14, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    # Overlapping job whose queue [80, 100] sits completely inside shards' exec [60, 360]
    {"id": 11015, "name": "overlap-shard", "conclusion": "success", "runner_id": 15, "run_attempt": 1,
     "created_at": iso(80), "started_at": iso(100), "completed_at": iso(120)},
    {"id": 11002, "name": "test", "conclusion": "success", "runner_id": 16, "run_attempt": 1,
     "created_at": iso(360), "started_at": iso(370), "completed_at": iso(380)},
]}
json.dump(jobs_1001, open(os.path.join(base, "jobs_1001.json"), "w"))

# run 1002 + jobs 1002
json.dump({"id": 1002, "created_at": iso(-40), "run_started_at": iso(60), "run_attempt": 1},
          open(os.path.join(base, "run_1002.json"), "w"))
jobs_1002 = {"jobs": [
    {"id": 12000, "name": "detect-changes", "conclusion": "success", "runner_id": 21, "run_attempt": 1,
     "created_at": iso(60), "started_at": iso(460), "completed_at": iso(480)},
    {"id": 12002, "name": "plan_pr", "conclusion": "skipped", "runner_id": None, "run_attempt": 1,
     "created_at": iso(480), "started_at": iso(480), "completed_at": iso(480)},
    {"id": 12001, "name": "sentry-destroy-required", "conclusion": "success", "runner_id": 22, "run_attempt": 1,
     "created_at": iso(480), "started_at": iso(490), "completed_at": iso(510)},
]}
json.dump(jobs_1002, open(os.path.join(base, "jobs_1002.json"), "w"))

# run 1003 + jobs 1003
json.dump({"id": 1003, "created_at": iso(0), "run_started_at": iso(5), "run_attempt": 1},
          open(os.path.join(base, "run_1003.json"), "w"))
jobs_1003 = {"jobs": [
    {"id": 13000, "name": "tenant-integration", "conclusion": "success", "runner_id": 31, "run_attempt": 1,
     "created_at": iso(5), "started_at": iso(25), "completed_at": iso(625)},
    {"id": 13001, "name": "tenant-integration-required", "conclusion": "success", "runner_id": 32, "run_attempt": 1,
     "created_at": iso(625), "started_at": iso(635), "completed_at": iso(655)},
]}
json.dump(jobs_1003, open(os.path.join(base, "jobs_1003.json"), "w"))

# MG run 2001 (minimal valid surface so dead-surface check does not trip)
checks_mg = {"check_runs": [
    {"id": 21, "name": "oracle-review-required", "conclusion": "success",
     "started_at": iso(10), "completed_at": iso(30),
     "check_suite": {"id": 6001},
     "details_url": "https://github.com/jikig-ai/soleur/actions/runs/2001/job/21001"},
]}
json.dump(checks_mg, open(os.path.join(base, f"checks_{sha_mg}.json"), "w"))
jobs_2001 = {"jobs": [
    {"id": 21001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 41, "run_attempt": 1,
     "created_at": iso(5), "started_at": iso(10), "completed_at": iso(30)},
]}
json.dump(jobs_2001, open(os.path.join(base, "jobs_2001.json"), "w"))
PY

# Run under GITHUB_ACTIONS=true to ALSO verify --fixture works in CI (T10f)
run_sut "$d_t1/tsv" env GITHUB_ACTIONS=true DECOMP_REQUIRED="$d_t1/required.txt" DECOMP_BOUNDS="$d_t1/bounds.tsv" \
  bash "$SUT" --fixture "$d_t1" --sample 5 --format tsv
assert_eq "0" "$(cat "$d_t1/tsv.rc")" "T1/T10f: --fixture --format tsv exits 0 under GITHUB_ACTIONS=true"

# Verify 29 columns in TSV header
col_count="$(python3 - "$d_t1/tsv.out" <<'PY'
import sys
for ln in open(sys.argv[1], encoding="utf-8"):
    if not ln.startswith("#") and ln.strip():
        print(len(ln.rstrip("\n").split("\t")))
        break
PY
)"
assert_eq "29" "$col_count" "T1: canonical TSV emits exactly 29 columns"

# T1: oracle-review-required PR golden values
assert_eq "90" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_lat_s)" "T1: oracle p90_lat_s=90"
assert_eq "0" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_anchor_s)" "T1: oracle p90_anchor_s=0"
assert_eq "10" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_conc_s)" "T1: oracle p90_conc_s=10"
assert_eq "0" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_dag_s)" "T1: oracle p90_dag_s=0"
assert_eq "60" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_queue_s)" "T1: oracle p90_queue_s=60"
assert_eq "20" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_exec_s)" "T1: oracle p90_exec_s=20"
assert_eq "runner-queue" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request attribution)" "T1: oracle attribution=runner-queue"
assert_eq "OK" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request goal_status)" "T1: oracle goal_status=OK"

# T2 / Guard 2 M3: test PR parallel 4-shard union (exec=300/350=85.7%, queue=50/350=14.3%, never double-counted)
assert_eq "350" "$(tsv_field "$d_t1/tsv.out" test pull_request p90_dag_s)" "T2/M3: test p90_dag_s=350"
assert_eq "14.3%" "$(tsv_field "$d_t1/tsv.out" test pull_request dag_up_q_pct)" "T2/M3: test dag_up_q_pct=14.3% (50/350)"
assert_eq "85.7%" "$(tsv_field "$d_t1/tsv.out" test pull_request dag_up_exec_pct)" "T2/M3: test dag_up_exec_pct=85.7% (300/350, not 1200)"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t1/tsv.out" test pull_request attribution)" "T2/M3: test attribution=DAG-position (upstream-exec)"

# T3a: sentry-destroy-required negative anchor_skew=-40 + upstream-queue (400/420=95.2%)
assert_eq "510" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request p90_lat_s)" "T3a: sentry p90_lat_s=510"
assert_eq "-40" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request p90_anchor_s)" "T3a: sentry signed p90_anchor_s=-40"
assert_eq "-40" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request tail_mean_anchor_s)" "T3a: sentry tail_mean_anchor_s=-40"
assert_eq "0.0%" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request tail_anchor_pct)" "T3a: negative anchor_skew contributes 0.0% positive share"
assert_eq "95.2%" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request dag_up_q_pct)" "T3a: sentry dag_up_q_pct=95.2%"
assert_eq "DAG-position (upstream-queue)" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request attribution)" "T3a: sentry attribution=DAG-position (upstream-queue)"
assert_eq "BREACH" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request status)" "T3a: sentry status=BREACH (510 > 180*1.3=234)"

# T3b: tenant-integration-required upstream-exec (600/620=96.8%)
assert_eq "96.8%" "$(tsv_field "$d_t1/tsv.out" tenant-integration-required pull_request dag_up_exec_pct)" "T3b: tenant dag_up_exec_pct=96.8%"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t1/tsv.out" tenant-integration-required pull_request attribution)" "T3b: tenant attribution=DAG-position (upstream-exec)"

# T1 share sum invariant across all measured rows
share_ok="$(python3 - "$d_t1/tsv.out" <<'PY'
import sys
headers = None
bad = 0
for ln in open(sys.argv[1], encoding="utf-8"):
    if ln.startswith("#") or not ln.strip(): continue
    parts = ln.rstrip("\n").split("\t")
    if headers is None: headers = parts; continue
    d = dict(zip(headers, parts))
    if d["tail_exec_pct"] == "NA": continue
    s = sum(float(d[k].rstrip("%")) for k in ["tail_anchor_pct","tail_conc_pct","tail_dag_pct","tail_queue_pct","tail_exec_pct"])
    if abs(s - 100.0) > 0.3:
        bad += 1
print(bad)
PY
)"
assert_eq "0" "$share_ok" "T1: all measured rows have tail shares summing to 100.0% (+/-0.3%)"

# ── T4: Clock-skew jitter clamp (-3s) vs corrupt exclusion (-30s) ──
echo "=== T4: Clock-skew jitter clamp vs corrupt exclusion ==="
d_t4="$(make_case_dir t4)"
assert_fixture_dir "$d_t4"
python3 - "$d_t4" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
base = sys.argv[1]
t0 = datetime(2026, 12, 17, 9, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
open(os.path.join(base, "required.txt"), "w").write("chk-a\nchk-b\n")
open(os.path.join(base, "bounds.tsv"), "w").write("chk-a\t300\t300\t0.30\nchk-b\t300\t300\t0.30\n")
sha = "c" * 40
json.dump({"workflow_runs": [{"id": 3001, "check_suite_id": 7001, "head_sha": sha, "created_at": iso(0), "run_started_at": iso(2), "run_attempt": 1}]}, open(os.path.join(base, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(base, "runs_merge_group.json"), "w"))
# chk-a: completed_at = started_at - 3s (clamped to 0, clamp_delta_s=3, CLOCK_SKEW_CLAMPED=1)
# chk-b: started_at = created_at - 30s (< -5 -> excluded, EXCLUDED_UNTIMED=1)
json.dump({"check_runs": [
    {"id": 1, "name": "chk-a", "conclusion": "success", "started_at": iso(50), "completed_at": iso(47), "check_suite": {"id": 7001}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/3001/job/31001"},
    {"id": 2, "name": "chk-b", "conclusion": "success", "started_at": iso(30), "completed_at": iso(80), "check_suite": {"id": 7001}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/3001/job/31002"},
]}, open(os.path.join(base, f"checks_{sha}.json"), "w"))
json.dump({"jobs": [
    {"id": 31001, "name": "chk-a", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(10), "started_at": iso(50), "completed_at": iso(47)},
    {"id": 31002, "name": "chk-b", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(60), "started_at": iso(30), "completed_at": iso(80)},
]}, open(os.path.join(base, "jobs_3001.json"), "w"))
PY
run_sut "$d_t4/out" env DECOMP_REQUIRED="$d_t4/required.txt" DECOMP_BOUNDS="$d_t4/bounds.tsv" \
  bash "$SUT" --fixture "$d_t4" --format tsv
assert_eq "0" "$(cat "$d_t4/out.rc")" "T4: jitter clamp + corrupt exclusion exits 0"
assert_contains "$(cat "$d_t4/out.out")" "# CLOCK_SKEW_CLAMPED=1" "T4: CLOCK_SKEW_CLAMPED=1"
assert_contains "$(cat "$d_t4/out.out")" "# EXCLUDED_UNTIMED=1" "T4: EXCLUDED_UNTIMED=1"
assert_eq "0" "$(tsv_field "$d_t4/out.out" chk-a pull_request p90_exec_s)" "T4: chk-a clamped execution_s=0"
assert_eq "1" "$(tsv_field "$d_t4/out.out" chk-b pull_request excl_n)" "T4: chk-b excl_n=1"
assert_eq "unmeasured" "$(tsv_field "$d_t4/out.out" chk-b pull_request attribution)" "T4: chk-b unmeasured after exclusion"

# ── T5: Re-run & carried-over job exclusion + 100%-rerun fail-closed ──
echo "=== T5: Re-run & carried-over exclusion + 100%-rerun exit 3 ==="
d_t5="$(make_case_dir t5)"
assert_fixture_dir "$d_t5"
python3 - "$d_t5" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
base = sys.argv[1]
t0 = datetime(2026, 12, 17, 10, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
open(os.path.join(base, "required.txt"), "w").write("good-chk\nsib-rerun\ncarried-chk\n")
open(os.path.join(base, "bounds.tsv"), "w").write("good-chk\t300\t300\t0.30\nsib-rerun\t300\t300\t0.30\ncarried-chk\t300\t300\t0.30\n")
sha1 = "1" * 40; sha2 = "2" * 40
# Run 4001: attempt 1 (valid); Run 4002: attempt 2 (EXCLUDED_RERUN_RUNS=1)
json.dump({"workflow_runs": [
    {"id": 4001, "check_suite_id": 8001, "head_sha": sha1, "created_at": iso(0), "run_started_at": iso(5), "run_attempt": 1},
    {"id": 4002, "check_suite_id": 8002, "head_sha": sha2, "created_at": iso(0), "run_started_at": iso(500), "run_attempt": 2},
]}, open(os.path.join(base, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(base, "runs_merge_group.json"), "w"))
json.dump({"check_runs": [
    {"id": 1, "name": "good-chk", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 8001}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/4001/job/41001"},
    # sib-rerun points to run 4003 whose run_attempt=2 (NO jobs_4003.json created -> proves /jobs is never opened!)
    {"id": 2, "name": "sib-rerun", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 8003}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/4003/job/43001"},
    # carried-chk in run 4004 where job.started_at (t0+10) < own_run.run_started_at (t0+100) - 5
    {"id": 3, "name": "carried-chk", "conclusion": "success", "started_at": iso(10), "completed_at": iso(40), "check_suite": {"id": 8004}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/4004/job/44001"},
]}, open(os.path.join(base, f"checks_{sha1}.json"), "w"))
json.dump({"jobs": [{"id": 41001, "name": "good-chk", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(10), "started_at": iso(20), "completed_at": iso(40)}]}, open(os.path.join(base, "jobs_4001.json"), "w"))
json.dump({"id": 4003, "created_at": iso(0), "run_started_at": iso(100), "run_attempt": 2}, open(os.path.join(base, "run_4003.json"), "w"))
json.dump({"id": 4004, "created_at": iso(0), "run_started_at": iso(100), "run_attempt": 1}, open(os.path.join(base, "run_4004.json"), "w"))
json.dump({"jobs": [{"id": 44001, "name": "carried-chk", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(40)}]}, open(os.path.join(base, "jobs_4004.json"), "w"))

# Sub-case 5d: 100% rerun ci_runs -> exit 3
d5d = os.path.join(base, "all_rerun")
os.makedirs(d5d, exist_ok=True)
json.dump({"workflow_runs": [{"id": 4002, "check_suite_id": 8002, "head_sha": sha2, "created_at": iso(0), "run_started_at": iso(500), "run_attempt": 2}]}, open(os.path.join(d5d, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(d5d, "runs_merge_group.json"), "w"))
PY
run_sut "$d_t5/out" env DECOMP_REQUIRED="$d_t5/required.txt" DECOMP_BOUNDS="$d_t5/bounds.tsv" \
  bash "$SUT" --fixture "$d_t5" --format tsv
assert_eq "0" "$(cat "$d_t5/out.rc")" "T5a-c: rerun & carried-over exclusions exit 0"
assert_contains "$(cat "$d_t5/out.out")" "# EXCLUDED_RERUN_RUNS=1" "T5a: EXCLUDED_RERUN_RUNS=1"
assert_contains "$(cat "$d_t5/out.out")" "# EXCLUDED_RERUN=2" "T5b-c: EXCLUDED_RERUN=2 (own_run attempt>1 + carried-over)"
assert_eq "1" "$(tsv_field "$d_t5/out.out" sib-rerun pull_request excl_n)" "T5b: sib-rerun excl_n=1 without /jobs"
assert_eq "1" "$(tsv_field "$d_t5/out.out" carried-chk pull_request excl_n)" "T5c: carried-chk excl_n=1"

run_sut "$d_t5/all_rerun_out" env DECOMP_REQUIRED="$d_t5/required.txt" DECOMP_BOUNDS="$d_t5/bounds.tsv" \
  bash "$SUT" --fixture "$d_t5/all_rerun" --format tsv
assert_eq "3" "$(cat "$d_t5/all_rerun_out.rc")" "T5d: 100%-rerun surface exits 3 fail-closed"
assert_contains "$(cat "$d_t5/all_rerun_out.err")" "pull_request" "T5d: error names dead surface pull_request"

# ── T6 + T7 + T8 + T12: Synthetic, nearest-rank p90 (n=12 bimodal), attribution rules, boundary cases ──
echo "=== T6 / T7 / T8 / T12: Synthetic, n=12 bimodal p90, attribution & edge cases ==="
d_t6="$(make_case_dir t6)"
assert_fixture_dir "$d_t6"
python3 - "$d_t6" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
base = sys.argv[1]
t0 = datetime(2026, 12, 17, 11, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
checks = [
    "cla-check", "cla-evidence", "tenant-bimodal", "mixed-chk", "tie-chk",
    "unmeasured-chk", "zero-comp", "mixed-syn-50", "mixed-syn-25",
    "up-mixed", "missing-job", "spoof-url", "selector-chk", "unbound-chk"
]
open(os.path.join(base, "required.txt"), "w").write("\n".join(checks) + "\n")
with open(os.path.join(base, "bounds.tsv"), "w") as f:
    for c in checks:
        if c != "unbound-chk":
            f.write(f"{c}\t500\t500\t0.30\n")

# Create 12 PR runs (for n=12 nearest-rank p90 -> index 10 = 11th sorted value)
pr_runs = []
for i in range(12):
    rid = 6000 + i
    sha = f"{i:040x}"
    pr_runs.append({"id": rid, "check_suite_id": 9000 + i, "head_sha": sha, "created_at": iso(0), "run_started_at": iso(1), "run_attempt": 1})
    crs = []
    jobs = []
    # tenant-bimodal: 10 fast (lat=30: q=25, exec=5), 2 slow (lat=900: dag=850 up_exec=830 up_q=20, q=20, exec=30; last one 950)
    if i < 10:
        lat = 30
        crs.append({"id": 100+i, "name": "tenant-bimodal", "conclusion": "success", "started_at": iso(25), "completed_at": iso(30), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+1}"})
        jobs.append({"id": rid*10+1, "name": "tenant-bimodal", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(0), "started_at": iso(25), "completed_at": iso(30)})
    else:
        lat = 900 if i == 10 else 950
        up_end = lat - 50
        crs.append({"id": 100+i, "name": "tenant-bimodal", "conclusion": "success", "started_at": iso(lat-30), "completed_at": iso(lat), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+1}"})
        jobs.append({"id": rid*10+9, "name": "up", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(0), "started_at": iso(20), "completed_at": iso(up_end)})
        jobs.append({"id": rid*10+1, "name": "tenant-bimodal", "conclusion": "success", "runner_id": 3, "run_attempt": 1, "created_at": iso(up_end), "started_at": iso(lat-30), "completed_at": iso(lat)})

    if i == 0:
        # cla-check: details_url null -> synthetic
        crs.append({"id": 201, "name": "cla-check", "conclusion": "success", "started_at": iso(5), "completed_at": iso(15), "check_suite": {"id": 9000}, "details_url": None})
        # cla-evidence: non-job details_url -> synthetic
        crs.append({"id": 202, "name": "cla-evidence", "conclusion": "success", "started_at": iso(5), "completed_at": iso(25), "check_suite": {"id": 9000}, "details_url": "https://github.com/jikig-ai/soleur/runs/154207196622"})
        # mixed-chk: 40% runner-queue (40s) + 35% concurrency (35s) + 25% exec (25s) in sibling run 6901
        crs.append({"id": 203, "name": "mixed-chk", "conclusion": "success", "started_at": iso(75), "completed_at": iso(100), "check_suite": {"id": 9901}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6901/job/69011"})
        json.dump({"id": 6901, "created_at": iso(0), "run_started_at": iso(35), "run_attempt": 1}, open(os.path.join(base, "run_6901.json"), "w"))
        json.dump({"jobs": [{"id": 69011, "name": "mixed-chk", "conclusion": "success", "runner_id": 4, "run_attempt": 1, "created_at": iso(35), "started_at": iso(75), "completed_at": iso(100)}]}, open(os.path.join(base, "jobs_6901.json"), "w"))
        # tie-chk: exact 50/50 tie between DAG-position (50s) and runner-queue (50s) in run 6902
        crs.append({"id": 204, "name": "tie-chk", "conclusion": "success", "started_at": iso(100), "completed_at": iso(100), "check_suite": {"id": 9902}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6902/job/69022"})
        json.dump({"id": 6902, "created_at": iso(0), "run_started_at": iso(0), "run_attempt": 1}, open(os.path.join(base, "run_6902.json"), "w"))
        json.dump({"jobs": [
            {"id": 69021, "name": "up", "conclusion": "success", "runner_id": 5, "run_attempt": 1, "created_at": iso(0), "started_at": iso(0), "completed_at": iso(50)},
            {"id": 69022, "name": "tie-chk", "conclusion": "success", "runner_id": 6, "run_attempt": 1, "created_at": iso(50), "started_at": iso(100), "completed_at": iso(100)},
        ]}, open(os.path.join(base, "jobs_6902.json"), "w"))
        # zero-comp (T12a): all components 0 (D==0) in run 6903 (note completed_at > t0 needed for selector, so t_own = t0+1, t_first=t0+1, jc=js=je=t0+1 -> anchor_skew=1 -> wait make t_own=t0-1? No, use anchor_skew=0 and completed_at=t0+0? Wait: selector requires completed_at > t_ci, so to make D==0 with completed_at > t_ci, set t_own = t0+1? No, set anchor_skew = -1 (Wait: if t_own = t0+1 then anchor_skew = +1 > 0). Actually if t_ci = 0, t_je = 1, raw sum must equal 1, so D=0 happens when latency_s=1 and anchor_skew=-... no! If latency_s = 1 and anchor_skew = 1? No, max(0, anchor_skew) = 1. When can D==0? Only when t_je - t_ci == 0? No, selector has completed_at > t_ci; unless fractional seconds! t_ci = 0.000Z, t_je = 0.900Z -> completed_at > t_ci in ISO, truncated int(t_je) - int(t_ci) == 0! Awesome!)
        crs.append({"id": 205, "name": "zero-comp", "conclusion": "success", "started_at": "2026-12-17T11:00:00.500Z", "completed_at": "2026-12-17T11:00:00.900Z", "check_suite": {"id": 9903}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6903/job/69031"})
        json.dump({"id": 6903, "created_at": "2026-12-17T11:00:00.100Z", "run_started_at": "2026-12-17T11:00:00.200Z", "run_attempt": 1}, open(os.path.join(base, "run_6903.json"), "w"))
        json.dump({"jobs": [{"id": 69031, "name": "zero-comp", "conclusion": "success", "runner_id": 7, "run_attempt": 1, "created_at": "2026-12-17T11:00:00.200Z", "started_at": "2026-12-17T11:00:00.500Z", "completed_at": "2026-12-17T11:00:00.900Z"}]}, open(os.path.join(base, "jobs_6903.json"), "w"))
        # up-mixed (T12d): dag=100, up_q=30, up_exec=30, gap=40 -> upstream-mixed
        crs.append({"id": 206, "name": "up-mixed", "conclusion": "success", "started_at": iso(105), "completed_at": iso(110), "check_suite": {"id": 9904}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6904/job/69042"})
        json.dump({"id": 6904, "created_at": iso(0), "run_started_at": None, "run_attempt": 1}, open(os.path.join(base, "run_6904.json"), "w"))
        json.dump({"jobs": [
            {"id": 69041, "name": "up", "conclusion": "success", "runner_id": 8, "run_attempt": 1, "created_at": iso(0), "started_at": iso(30), "completed_at": iso(60)},
            {"id": 69042, "name": "up-mixed", "conclusion": "success", "runner_id": 9, "run_attempt": 1, "created_at": iso(100), "started_at": iso(105), "completed_at": iso(110)},
        ]}, open(os.path.join(base, "jobs_6904.json"), "w"))
        # missing-job (T12e): job_id not in jobs_6904.json -> excl_n=1, no traceback
        crs.append({"id": 207, "name": "missing-job", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9904}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6904/job/999999"})
        # spoof-url (T12f): third-party host -> classified synthetic (never looks up run_1.json!)
        crs.append({"id": 208, "name": "spoof-url", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9000}, "details_url": "https://evil.example/a/b/actions/runs/1/job/2"})
        # selector-chk (T12f): stale completed_at<=t0 dropped; foreign suite closer to t0 beaten by own check_suite
        crs.append({"id": 209, "name": "selector-chk", "conclusion": "success", "started_at": iso(-20), "completed_at": iso(0), "check_suite": {"id": 9000}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+1}"})
        crs.append({"id": 210, "name": "selector-chk", "conclusion": "success", "started_at": iso(1), "completed_at": iso(50), "check_suite": {"id": 7777}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6901/job/69011"})
        crs.append({"id": 211, "name": "selector-chk", "conclusion": "success", "started_at": iso(40), "completed_at": iso(80), "check_suite": {"id": 9000}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+3}"})
        jobs.append({"id": rid*10+3, "name": "selector-chk", "conclusion": "success", "runner_id": 10, "run_attempt": 1, "created_at": iso(10), "started_at": iso(40), "completed_at": iso(80)})
        # unbound-chk (T13): missing from bounds.tsv -> bound=—, status=UNBOUND
        crs.append({"id": 212, "name": "unbound-chk", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9000}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+4}"})
        jobs.append({"id": rid*10+4, "name": "unbound-chk", "conclusion": "success", "runner_id": 11, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(20)})

    # mixed-syn-50 (T12c): 2 syn + 2 real across runs 0..3 -> synthetic
    if i in (0, 1):
        crs.append({"id": 300+i, "name": "mixed-syn-50", "conclusion": "success", "started_at": iso(5), "completed_at": iso(15), "check_suite": {"id": 9000+i}, "details_url": None})
    elif i in (2, 3):
        crs.append({"id": 300+i, "name": "mixed-syn-50", "conclusion": "success", "started_at": iso(5), "completed_at": iso(25), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+5}"})
        jobs.append({"id": rid*10+5, "name": "mixed-syn-50", "conclusion": "success", "runner_id": 12, "run_attempt": 1, "created_at": iso(0), "started_at": iso(5), "completed_at": iso(25)})

    # mixed-syn-25 (T12c): 1 syn + 3 real across runs 0..3 -> real attribution (execution)
    if i == 0:
        crs.append({"id": 400+i, "name": "mixed-syn-25", "conclusion": "success", "started_at": iso(5), "completed_at": iso(15), "check_suite": {"id": 9000+i}, "details_url": None})
    elif i in (1, 2, 3):
        crs.append({"id": 400+i, "name": "mixed-syn-25", "conclusion": "success", "started_at": iso(5), "completed_at": iso(45), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+6}"})
        jobs.append({"id": rid*10+6, "name": "mixed-syn-25", "conclusion": "success", "runner_id": 13, "run_attempt": 1, "created_at": iso(0), "started_at": iso(5), "completed_at": iso(45)})

    json.dump({"check_runs": crs}, open(os.path.join(base, f"checks_{sha}.json"), "w"))
    json.dump({"jobs": jobs}, open(os.path.join(base, f"jobs_{rid}.json"), "w"))

json.dump({"workflow_runs": pr_runs}, open(os.path.join(base, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(base, "runs_merge_group.json"), "w"))
PY

run_sut "$d_t6/out" env DECOMP_REQUIRED="$d_t6/required.txt" DECOMP_BOUNDS="$d_t6/bounds.tsv" \
  bash "$SUT" --fixture "$d_t6" --sample 30 --format tsv
assert_eq "0" "$(cat "$d_t6/out.rc")" "T6/T7/T8/T12: fixture run exits 0"

# T6 synthetic checks
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" cla-check pull_request attribution)" "T6: cla-check (details_url=null) -> synthetic"
assert_eq "1" "$(tsv_field "$d_t6/out.out" cla-check pull_request syn_n)" "T6: cla-check syn_n=1"
assert_eq "15" "$(tsv_field "$d_t6/out.out" cla-check pull_request p90_lat_s)" "T6: cla-check p90_lat_s=15"
assert_eq "NA" "$(tsv_field "$d_t6/out.out" cla-check pull_request p90_dag_s)" "T6: cla-check p90_dag_s=NA"
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" cla-evidence pull_request attribution)" "T6: cla-evidence non-job details_url -> synthetic"

# T7 nearest-rank p90 on n=12 bimodal (sorted: 10x30, 900, 950 -> index 10 = 900, distinct from max 950!)
assert_eq "900" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request p90_lat_s)" "T7: nearest-rank p90 selects 11th value (900, not max 950)"
assert_eq "30" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request p50_lat_s)" "T7: p50_lat_s=30"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request attribution)" "T7: bimodal >=p75 tail attributes DAG-position (upstream-exec)"

# T8 attribution rules
assert_eq "mixed (runner-queue+concurrency-serialization)" "$(tsv_field "$d_t6/out.out" mixed-chk pull_request attribution)" "T8b: mixed (runner-queue+concurrency-serialization)"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t6/out.out" tie-chk pull_request attribution)" "T8c: 50/50 tie breaks to DAG-position"
assert_eq "unmeasured" "$(tsv_field "$d_t6/out.out" unmeasured-chk pull_request attribution)" "T8d: 0 samples -> unmeasured"

# T12 boundary cases
assert_eq "100.0%" "$(tsv_field "$d_t6/out.out" zero-comp pull_request tail_exec_pct)" "T12a: D==0 yields tail_exec_pct=100.0%"
assert_eq "execution" "$(tsv_field "$d_t6/out.out" zero-comp pull_request attribution)" "T12a: D==0 attributes execution"
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" mixed-syn-50 pull_request attribution)" "T12c: 2/4 synthetic -> synthetic"
assert_eq "execution" "$(tsv_field "$d_t6/out.out" mixed-syn-25 pull_request attribution)" "T12c: 1/4 synthetic -> real-sample attribution"
assert_eq "1" "$(tsv_field "$d_t6/out.out" mixed-syn-25 pull_request syn_n)" "T12c: mixed-syn-25 records syn_n=1"
assert_eq "DAG-position (upstream-mixed)" "$(tsv_field "$d_t6/out.out" up-mixed pull_request attribution)" "T12d: upstream-mixed when both <50% + run_started_at=null ok"
assert_eq "1" "$(tsv_field "$d_t6/out.out" missing-job pull_request excl_n)" "T12e: missing job_id -> excl_n=1, no traceback"
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" spoof-url pull_request attribution)" "T12f: spoofed third-party details_url classified synthetic"
assert_eq "80" "$(tsv_field "$d_t6/out.out" selector-chk pull_request p90_lat_s)" "T12f: own check_suite beats nearer foreign suite, stale dropped"
assert_eq "—" "$(tsv_field "$d_t6/out.out" unbound-chk pull_request bound_s)" "T13: unbound check emits bound_s=—"
assert_eq "UNBOUND" "$(tsv_field "$d_t6/out.out" unbound-chk pull_request status)" "T13: unbound check emits status=UNBOUND"

# ── T9 / Guard 2 M1: ADR-057 zero canary IDs/SHAs/PRs/runners/actors + hostile name sanitization ──
echo "=== T9 / Guard 2 M1: ADR-057 aggregate-only & hostile name sanitization ==="
d_t9="$(make_case_dir t9)"
assert_fixture_dir "$d_t9"
python3 - "$d_t9" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
base = sys.argv[1]
t0 = datetime(2026, 12, 17, 12, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
hostile = "evil::error::##[cmd]|pipe`tick\x07bell"
open(os.path.join(base, "required.txt"), "w", encoding="utf-8").write(hostile + "\n")
open(os.path.join(base, "bounds.tsv"), "w", encoding="utf-8").write(f"{hostile}\t300\t300\t0.30\n")
canary_sha = "deadbeef" * 5
json.dump({"workflow_runs": [{
    "id": 999888777, "check_suite_id": 555444333, "head_sha": canary_sha,
    "created_at": iso(0), "run_started_at": iso(2), "run_attempt": 1,
    "actor": {"login": "mallory-secret"}, "pull_requests": [{"number": 887766}],
    "name": "PR #887766"
}]}, open(os.path.join(base, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(base, "runs_merge_group.json"), "w"))
json.dump({"check_runs": [{
    "id": 777666555, "name": hostile, "conclusion": "success",
    "started_at": iso(10), "completed_at": iso(30),
    "check_suite": {"id": 555444333},
    "details_url": "https://github.com/jikig-ai/soleur/actions/runs/999888777/job/666555444"
}]}, open(os.path.join(base, f"checks_{canary_sha}.json"), "w"))
json.dump({"jobs": [{
    "id": 666555444, "name": hostile, "conclusion": "success",
    "runner_id": 42, "runner_name": "GitHub Actions 424242", "run_attempt": 1,
    "created_at": iso(5), "started_at": iso(10), "completed_at": iso(30)
}]}, open(os.path.join(base, "jobs_999888777.json"), "w"))
PY
for fmt in markdown tsv; do
  run_sut "$d_t9/$fmt" env DECOMP_REQUIRED="$d_t9/required.txt" DECOMP_BOUNDS="$d_t9/bounds.tsv" \
    bash "$SUT" --fixture "$d_t9" --format "$fmt"
  assert_eq "0" "$(cat "$d_t9/$fmt.rc")" "T9 ($fmt): hostile name run exits 0"
  combined="$(cat "$d_t9/$fmt.out" "$d_t9/$fmt.err")"
  assert_not_contains "$combined" "deadbeef" "T9/M1 ($fmt): zero canary head_sha"
  assert_not_contains "$combined" "999888777" "T9/M1 ($fmt): zero canary run_id"
  assert_not_contains "$combined" "887766" "T9/M1 ($fmt): zero canary PR number"
  assert_not_contains "$combined" "GitHub Actions 424242" "T9/M1 ($fmt): zero canary runner_name"
  assert_not_contains "$combined" "mallory-secret" "T9/M1 ($fmt): zero canary actor"
  assert_not_contains "$combined" "::error::" "T9 ($fmt): neutralized ::error::"
  assert_not_contains "$combined" "##[" "T9 ($fmt): neutralized ##["
  has_ctrl="$(python3 - "$d_t9/$fmt.out" <<'PY'
import sys
b = open(sys.argv[1], "rb").read()
print(1 if b"\x07" in b else 0)
PY
)"
  assert_eq "0" "$has_ctrl" "T9 ($fmt): C0 bell byte neutralized"
done

# ── T11 / Guard 2 M2: Mock-gh live round-trip, --save-fetch, multi-page, STUB-MISS, 403 abort, retry, dead-surface, SIGPIPE ──
echo "=== T11 / Guard 2 M2: Mock-gh live round-trip, --save-fetch, rate-limit, dead-surface, SIGPIPE ==="
d_t11="$(make_case_dir t11)"
assert_fixture_dir "$d_t11"
mkdir -p "$d_t11/bin" "$d_t11/fx" "$d_t11/saved"

python3 - "$d_t11/fx" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
fx = sys.argv[1]
t0 = datetime(2026, 12, 17, 13, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
open(os.path.join(fx, "required.txt"), "w").write("oracle-review-required\nsentry-destroy-required\n")
open(os.path.join(fx, "bounds.tsv"), "w").write("oracle-review-required\t180\t120\t0.30\nsentry-destroy-required\t180\t120\t0.30\n")
sha_pr = "d" * 40
sha_mg = "e" * 40
json.dump({"workflow_runs": [{"id": 5001, "check_suite_id": 9101, "head_sha": sha_pr, "created_at": iso(0), "run_started_at": iso(2), "run_attempt": 1}]}, open(os.path.join(fx, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": [{"id": 5002, "check_suite_id": 9102, "head_sha": sha_mg, "created_at": iso(0), "run_started_at": iso(2), "run_attempt": 1}]}, open(os.path.join(fx, "runs_merge_group.json"), "w"))

# Raw concatenated 2-page JSON stream for checks_{sha_pr} (testing raw_decode + .id dedup!)
p1 = {"check_runs": [
    {"id": 1, "name": "oracle-review-required", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 9101}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5001/job/51001"},
]}
p2 = {"check_runs": [
    {"id": 1, "name": "oracle-review-required", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 9101}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5001/job/51001"},
    {"id": 2, "name": "sentry-destroy-required", "conclusion": "success", "started_at": iso(80), "completed_at": iso(100), "check_suite": {"id": 9103}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5003/job/53001"},
]}
open(os.path.join(fx, f"checks_{sha_pr}.json"), "w").write(json.dumps(p1) + "\n" + json.dumps(p2) + "\n")
open(os.path.join(fx, f"checks_{sha_mg}.json"), "w").write(json.dumps({"check_runs": [
    {"id": 3, "name": "oracle-review-required", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9102}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5002/job/52001"},
]}))
# Jobs for 5001, 5002, 5003 + run 5003 (note: run 5001/5002 must NEVER be fetched via actions/runs/{id}!)
json.dump({"jobs": [{"id": 51001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(5), "started_at": iso(20), "completed_at": iso(40)}]}, open(os.path.join(fx, "jobs_5001.json"), "w"))
json.dump({"jobs": [{"id": 52001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(20)}]}, open(os.path.join(fx, "jobs_5002.json"), "w"))
json.dump({"id": 5003, "created_at": iso(0), "run_started_at": iso(5), "run_attempt": 1}, open(os.path.join(fx, "run_5003.json"), "w"))
# Multi-page raw concatenated jobs stream for 5003
jp1 = {"jobs": [{"id": 53000, "name": "detect-changes", "conclusion": "success", "runner_id": 3, "run_attempt": 1, "created_at": iso(5), "started_at": iso(60), "completed_at": iso(75)}]}
jp2 = {"jobs": [{"id": 53001, "name": "sentry-destroy-required", "conclusion": "success", "runner_id": 4, "run_attempt": 1, "created_at": iso(75), "started_at": iso(80), "completed_at": iso(100)}]}
open(os.path.join(fx, "jobs_5003.json"), "w").write(json.dumps(jp1) + "\n" + json.dumps(jp2) + "\n")
PY

cat >"$d_t11/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
# Drain stdin if any (learning 2026-12-01 SIGPIPE-safe stub)
if [[ ! -t 0 ]]; then cat >/dev/null 2>&1 || true; fi
args="$*"
printf '%s\n' "$args" >> "$GH_LOG"
# Refuse any mutating flag (-f/-F/-X)
for a in "$@"; do
  case "$a" in
    -f|-F|-X|--field|--raw-field|--method)
      printf 'STUB-MISS mutating-flag %s\n' "$args" >> "$GH_LOG"
      printf 'mutating flag forbidden\n' >&2
      exit 64 ;;
  esac
done

if [[ "${STUB_MODE:-ok}" == "ratelimit" ]]; then
  printf 'gh: API rate limit exceeded (HTTP 403)\n' >&2
  exit 1
fi

if [[ "${STUB_MODE:-ok}" == "transient" ]]; then
  cnt_file="$GH_FX/.transient_cnt"
  cnt="$(cat "$cnt_file" 2>/dev/null || echo 0)"
  cnt=$((cnt + 1))
  printf '%s' "$cnt" > "$cnt_file"
  if [[ "$cnt" -eq 1 ]]; then
    printf 'gh: Internal Server Error (HTTP 500)\n' >&2
    exit 1
  fi
fi

case "$args" in
  "api repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=pull_request&status=success&per_page=100")
    cat "$GH_FX/runs_pull_request.json" ;;
  "api repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=merge_group&status=success&per_page=100")
    if [[ "${STUB_MODE:-ok}" == "dead_mg" ]]; then
      cat "$GH_FX/runs_merge_group.json"
    else
      cat "$GH_FX/runs_merge_group.json"
    fi ;;
  "api --paginate repos/jikig-ai/soleur/commits/"*"/check-runs?per_page=100")
    sha="${args#*commits/}"; sha="${sha%%/check-runs*}"
    if [[ "${STUB_MODE:-ok}" == "dead_mg" && "$sha" == "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" ]]; then
      printf '{"check_runs":[]}\n'
    else
      cat "$GH_FX/checks_${sha}.json"
    fi ;;
  "api repos/jikig-ai/soleur/actions/runs/5003")
    cat "$GH_FX/run_5003.json" ;;
  "api --paginate repos/jikig-ai/soleur/actions/runs/"*"/jobs?per_page=100&filter=latest")
    rid="${args#*actions/runs/}"; rid="${rid%%/jobs*}"
    cat "$GH_FX/jobs_${rid}.json" ;;
  *)
    printf 'STUB-MISS %s\n' "$args" >> "$GH_LOG"
    printf 'STUB-MISS: %s\n' "$args" >&2
    exit 64 ;;
esac
STUB
chmod +x "$d_t11/bin/gh"

# T11a: live round-trip + --save-fetch + --fixture byte-identical output + zero STUB-MISS + skips actions/runs/5001
: >"$d_t11/gh_ok.log"
run_sut "$d_t11/live_tsv" env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_ok.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --save-fetch "$d_t11/saved" --format tsv
assert_eq "0" "$(cat "$d_t11/live_tsv.rc")" "T11a: mock-gh live run exits 0"
assert_not_contains "$(cat "$d_t11/gh_ok.log")" "STUB-MISS" "T11a: zero STUB-MISS in gh stub log"
assert_eq "0" "$(grep -cxF "api repos/jikig-ai/soleur/actions/runs/5001" "$d_t11/gh_ok.log" || true)" "T11a: skips actions/runs/5001 (reuses ci_run)"
assert_eq "1" "$(grep -c -F "api repos/jikig-ai/soleur/actions/runs/5003" "$d_t11/gh_ok.log")" "T11a: fetches sibling run 5003 exactly once"

run_sut "$d_t11/replayed_tsv" env DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  bash "$SUT" --fixture "$d_t11/saved" --sample 5 --format tsv
assert_eq "0" "$(cat "$d_t11/replayed_tsv.rc")" "T11a: --fixture on --save-fetch dir exits 0"
if cmp -s "$d_t11/live_tsv.out" "$d_t11/replayed_tsv.out"; then
  pass "T11a: --save-fetch + --fixture produces byte-identical TSV"
else
  fail "T11a: --save-fetch + --fixture TSV diverged"
fi

# T11b: HTTP 403 rate-limit aborts on attempt 1 (1 call, not 3)
: >"$d_t11/gh_403.log"
run_sut "$d_t11/rl" env -u GITHUB_ACTIONS STUB_MODE=ratelimit GH_LOG="$d_t11/gh_403.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --format tsv
assert_eq "3" "$(cat "$d_t11/rl.rc")" "T11b: HTTP 403 rate-limit exits 3"
assert_eq "1" "$(wc -l <"$d_t11/gh_403.log" | tr -d ' ')" "T11b: HTTP 403 aborts on attempt 1 (1 call, not 3)"

# T11c: transient HTTP 500 succeeds on retry
: >"$d_t11/gh_500.log"
rm -f "$d_t11/fx/.transient_cnt"
run_sut "$d_t11/retry" env -u GITHUB_ACTIONS STUB_MODE=transient GH_LOG="$d_t11/gh_500.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --format tsv
assert_eq "0" "$(cat "$d_t11/retry.rc")" "T11c: transient HTTP 500 succeeds on retry"

# T11d / Guard 2 M2: 1-healthy/1-dead surface exits 3 in BOTH live and --fixture modes
: >"$d_t11/gh_dead.log"
run_sut "$d_t11/dead_live" env -u GITHUB_ACTIONS STUB_MODE=dead_mg GH_LOG="$d_t11/gh_dead.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --format tsv
assert_eq "3" "$(cat "$d_t11/dead_live.rc")" "T11d/M2: dead merge_group surface exits 3 (live)"
assert_contains "$(cat "$d_t11/dead_live.err")" "merge_group" "T11d/M2: dead surface error names merge_group"

d_t11_deadfx="$(make_case_dir t11_deadfx)"
assert_fixture_dir "$d_t11_deadfx"
cp "$d_t11/fx/"*.json "$d_t11_deadfx/"
printf '{"check_runs":[]}\n' >"$d_t11_deadfx/checks_eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee.json"
run_sut "$d_t11/dead_fx" env DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  bash "$SUT" --fixture "$d_t11_deadfx" --sample 5 --format tsv
assert_eq "3" "$(cat "$d_t11/dead_fx.rc")" "T11d/M2: dead merge_group surface exits 3 (--fixture)"

# T11e: SIGPIPE=SIG_IGN produces zero Broken pipe errors
sigpipe_rc=0
(
  trap '' PIPE
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
    bash "$SUT" --fixture "$d_t11/saved" --sample 5 --format markdown >"$d_t11/sigpipe.out" 2>"$d_t11/sigpipe.err"
) || sigpipe_rc=$?
assert_eq "0" "$sigpipe_rc" "T11e: runs cleanly under trap '' PIPE"
assert_not_contains "$(cat "$d_t11/sigpipe.err")" "Broken pipe" "T11e: zero Broken pipe under trap '' PIPE"

# ── T13: Input/bounds validation & no-data report ──
echo "=== T13: Input/bounds validation & zero-runs no-data report ==="
d_t13="$(make_case_dir t13)"
assert_fixture_dir "$d_t13"
printf '{"workflow_runs":[]}\n' >"$d_t13/runs_pull_request.json"
printf '{"workflow_runs":[]}\n' >"$d_t13/runs_merge_group.json"
printf 'chk-1\n' >"$d_t13/req_ok.txt"
printf 'chk-1\t100\t100\t0.30\n' >"$d_t13/bounds_ok.tsv"

# Zero runs on both surfaces -> exit 0 explicit no-data report
run_sut "$d_t13/nodata" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13" --format markdown
assert_eq "0" "$(cat "$d_t13/nodata.rc")" "T13: zero listed runs on both surfaces exits 0"
assert_contains "$(cat "$d_t13/nodata.out")" "RUNS_SAMPLED_PR=0" "T13: no-data report prints RUNS_SAMPLED_PR=0"

# Malformed bounds cases -> exit 3
printf 'chk-1\t100\t100\t0.30\textra\n' >"$d_t13/b_5col.tsv"
printf 'chk-1\t100\t100\t0.30\nchk-1\t200\t200\t0.30\n' >"$d_t13/b_dup.tsv"
printf 'chk-1\t0\t100\t0.30\n' >"$d_t13/b_zero.tsv"
printf 'chk-1\t100\t100\t2.0\n' >"$d_t13/b_margin.tsv"
printf 'chk-1\t100\t100\t0.30' >"$d_t13/b_noeof.tsv"
python3 - "$d_t13" <<'PY'
import os, sys
d = sys.argv[1]
open(os.path.join(d, "b_nul.tsv"), "wb").write(b"chk-1\x00\t100\t100\t0.30\n")
open(os.path.join(d, "b_badutf8.tsv"), "wb").write(b"chk-\xff\t100\t100\t0.30\n")
open(os.path.join(d, "req_empty.txt"), "w").write("# only comments\n\n")
PY
for bcase in b_5col b_dup b_zero b_margin b_noeof b_nul b_badutf8; do
  run_sut "$d_t13/$bcase" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/${bcase}.tsv" \
    bash "$SUT" --fixture "$d_t13" --format tsv
  assert_eq "3" "$(cat "$d_t13/$bcase.rc")" "T13: malformed bounds ($bcase) exits 3"
done
run_sut "$d_t13/req_empty" env DECOMP_REQUIRED="$d_t13/req_empty.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13" --format tsv
assert_eq "3" "$(cat "$d_t13/req_empty.rc")" "T13: empty required-checks exits 3"

# ── T14: CLI validation & octal normalization ──
echo "=== T14: CLI validation & octal normalization ==="
d_t14="$(make_case_dir t14)"
assert_fixture_dir "$d_t14"
for bad_args in "--sample 2bad" "--sample 0" "--sample 101" "--repo ../evil" "--format bogus" "--unknown-flag"; do
  # shellcheck disable=SC2086
  run_sut "$d_t14/cli" bash "$SUT" --fixture "$d_t13" $bad_args
  assert_eq "2" "$(cat "$d_t14/cli.rc")" "T14: invalid CLI ($bad_args) exits 2"
done
# Leading zero --sample 08 normalizes to 8 without bash octal error
run_sut "$d_t14/octal" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13" --sample 08 --format tsv
assert_eq "0" "$(cat "$d_t14/octal.rc")" "T14: --sample 08 normalizes cleanly without octal error"
assert_contains "$(cat "$d_t14/octal.out")" "# SAMPLE_REQUESTED=8" "T14: --sample 08 prints SAMPLE_REQUESTED=8"

if [[ "$((PASS + FAIL))" -lt 124 ]]; then
  printf '[FATAL] anti-vacuity assertion floor tripped: ran=%d < floor=124\n' "$((PASS + FAIL))" >&2
  exit 2
fi
finish || exit 1
