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
    chmod -R u+rwx "$SANDBOX" 2>/dev/null || true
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

make_case_dir() {
  local d="$SANDBOX/$1"
  assert_fixture_dir "$d"
  rm -rf "$d"
  mkdir -p "$d"
  printf '%s' "$d"
}

run_sut() {
  local prefix="$1"; shift
  assert_fixture_dir "${prefix%/*}"
  local rc=0
  "$@" >"${prefix}.out" 2>"${prefix}.err" || rc=$?
  printf '%s' "$rc" >"${prefix}.rc"
}

tsv_field() {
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

d_t10="$(make_case_dir t10)"
assert_fixture_dir "$d_t10"
run_sut "$d_t10/help" bash "$SUT" --help
assert_eq "0" "$(cat "$d_t10/help.rc")" "T10a: --help exits 0"
assert_contains "$(cat "$d_t10/help.out")" "--fixture" "T10a: --help prints --fixture"
assert_contains "$(cat "$d_t10/help.out")" "--save-fetch" "T10a: --help prints --save-fetch"

mkdir -p "$d_t10/bin"
cat >"$d_t10/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'CALLED %s\n' "$*" >> "$GH_LOG"
exit 99
STUB
chmod +x "$d_t10/bin/gh"

: >"$d_t10/gh-xtrace.log"
run_sut "$d_t10/xtrace_help" env GH_LOG="$d_t10/gh-xtrace.log" PATH="$d_t10/bin:$PATH" bash -x "$SUT" --help
assert_eq "78" "$(cat "$d_t10/xtrace_help.rc")" "T10b: bash -x --help exits 78"
assert_contains "$(cat "$d_t10/xtrace_help.err")" "[FATAL]" "T10b: bash -x prints [FATAL]"
assert_eq "0" "$(wc -l <"$d_t10/gh-xtrace.log" | tr -d ' ')" "T10b: bash -x --help makes 0 gh calls"
xtrace_pre_fatal="$(python3 - "$d_t10/xtrace_help.err" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines()
bad = []
for ln in lines:
    if "[FATAL]" in ln and not ln.lstrip("+ ").startswith("printf "):
        break
    s = ln.lstrip("+ ")
    if s.startswith("set ") or s.startswith("case ") or (s.startswith("printf ") and "[FATAL]" in s):
        continue
    if s:
        bad.append(ln)
print(len(bad))
PY
)"
assert_eq "0" "$xtrace_pre_fatal" "T10b: zero traced commands before [FATAL] under bash -x"

: >"$d_t10/gh-xtrace-live.log"
run_sut "$d_t10/xtrace_live" env GH_LOG="$d_t10/gh-xtrace-live.log" PATH="$d_t10/bin:$PATH" bash -x "$SUT"
assert_eq "78" "$(cat "$d_t10/xtrace_live.rc")" "T10c: bash -x live mode exits 78"
assert_eq "0" "$(wc -l <"$d_t10/gh-xtrace-live.log" | tr -d ' ')" "T10c: bash -x live makes 0 gh calls"

: >"$d_t10/gh-gha.log"
run_sut "$d_t10/gha_live" env GITHUB_ACTIONS=true GH_LOG="$d_t10/gh-gha.log" PATH="$d_t10/bin:$PATH" bash "$SUT"
assert_eq "2" "$(cat "$d_t10/gha_live.rc")" "T10d: GITHUB_ACTIONS=true live exits 2"
assert_contains "$(cat "$d_t10/gha_live.err")" "GITHUB_ACTIONS" "T10d: stderr names GITHUB_ACTIONS"
assert_eq "0" "$(wc -l <"$d_t10/gh-gha.log" | tr -d ' ')" "T10d: GITHUB_ACTIONS=true live makes 0 gh calls"

# T10e: Guard 1 strict structural assembly check (bash + embedded Python).
# Threat model: accidental regression on this repo-owned script (not deliberate obfuscation);
# paired with run-time Guard 1 tests (T10b/T10c/T10d/T10f) that assert 0 gh calls on a logging PATH stub.
assembly_check="$(python3 - "$SUT" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
bash_lines = []
heredoc_lines = []
in_heredoc = False
delim = None
for ln in text.splitlines():
    if in_heredoc:
        if ln.strip() == delim:
            in_heredoc = False
            delim = None
            continue
        heredoc_lines.append(ln)
        continue
    stripped = ln.lstrip()
    if stripped.startswith("#"):
        continue
    bash_lines.append(ln)
    # Match real heredoc opener (never <<< here-string)
    m = re.search(r"(?<!<)<<-?\s*['\"]?([A-Za-z0-9_]+)['\"]?", ln)
    if m:
        in_heredoc = True
        delim = m.group(1)

# 1. Zero source / dot anywhere in command position
sources = [l for l in bash_lines if re.search(r"(^|[;&|({!]\s*|\b(?:if|then|elif|else|do)\s+)(source|\.)\s+\S", l)]
# 2. Exactly one gh_api_get definition (either form)
gh_fn_defs = [l for l in bash_lines if re.match(r"^\s*(function\s+)?gh_api_get(\s*\(\))?\s*\{", l)]
# 3. Zero set -x / set -o xtrace / set -oxtrace / shopt -o -s xtrace re-enablers
xtrace_on = [
    l for l in bash_lines
    if re.search(r"(^|[;&|({!]\s*|\b(?:if|then|elif|else|do)\s+)(?:set\s+([^;&|]*\s)?(-[a-zA-Z]*x|-o\s*xtrace)|shopt\s+[^;&|]*-o[^;&|]*xtrace)\b", l)
]
# 4. Scan bash lines outside gh_api_get for ANY command-position gh invocation (counted per match)
in_gh_fn = False
inside_gh_calls = 0
outside_gh_calls = []
gh_cmd_re = re.compile(
    r"(^|[;&|(`{!]\s*|\b(?:if|then|elif|else|do|exec|command|env|timeout|gtimeout)\s+(?:[^;&|]*\s+)?|\"?\$TIMEOUT_BIN\"?\s+(?:[^;&|]*\s+)?)(?:--?\s+)?(?:\\|['\"]?(?:/[^\s'\"]*/)*)?gh['\"]?(?:\s|$|[;&|)])"
)
for l in bash_lines:
    st = l.strip()
    if re.match(r"^(function\s+)?gh_api_get(\s*\(\))?\s*\{", st):
        in_gh_fn = True
        continue
    if in_gh_fn and l.startswith("}"):
        in_gh_fn = False
        continue
    # Strip string-only diagnostic printf and command -v gh presence check
    cleaned = re.sub(r"command\s+-v\s+gh\b", "", st)
    cleaned = re.sub(r"printf\s+'[^']*'", "", cleaned)
    hits = gh_cmd_re.findall(cleaned)
    if in_gh_fn:
        inside_gh_calls += len(hits)
    elif hits:
        outside_gh_calls.append(st)

# 5. All heredoc bodies (embedded Python) have zero subprocess/exec/network/dynamic-import calls
py_net = [
    l for l in heredoc_lines
    if re.search(r"\b(subprocess|urllib|http\.client|socket|asyncio|requests|httpx|aiohttp|importlib|__import__|os\.system|os\.popen|os\.exec\w*|os\.spawn\w*|os\.posix_spawn\w*|pty\.spawn)\b", l)
]
print(f"sources={len(sources)} defs={len(gh_fn_defs)} xtrace_on={len(xtrace_on)} inside={inside_gh_calls} outside={len(outside_gh_calls)} py_net={len(py_net)}")
PY
)"
assert_eq "sources=0 defs=1 xtrace_on=0 inside=1 outside=0 py_net=0" "$assembly_check" "T10e / Guard 1: zero sources, single gh_api_get(), zero xtrace-on, 1 inside / 0 outside gh calls, 0 py network"

# ── T1 + T2 + T3: Telescoping, fractional ISO-8601, sweep-line union, upstream sub-tags, MG rows ──
echo "=== T1 / T2 / T3: Telescoping, sweep-line parallel shards, upstream sub-tags, merge_group ==="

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

# jobs for ci run 1001: 4 parallel shards [60,360] + overlapping job + decoys (skipped / runner_id=None / ue > t_jc+5)
jobs_1001 = {"jobs": [
    {"id": 11001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 10, "run_attempt": 1,
     "created_at": iso(10, ".111"), "started_at": iso(70, ".789"), "completed_at": iso(90, ".999")},
    {"id": 11011, "name": "test-scripts (1/4)", "conclusion": "success", "runner_id": 11, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11012, "name": "test-scripts (2/4)", "conclusion": "success", "runner_id": 12, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11013, "name": "test-scripts (3/4)", "conclusion": "success", "runner_id": 13, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11014, "name": "test-scripts (4/4)", "conclusion": "success", "runner_id": 14, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(60), "completed_at": iso(360)},
    {"id": 11015, "name": "overlap-shard", "conclusion": "success", "runner_id": 15, "run_attempt": 1,
     "created_at": iso(80), "started_at": iso(100), "completed_at": iso(120)},
    # Decoy 1: skipped job with non-zero span [10, 60] (must be excluded from E)
    {"id": 11016, "name": "skipped-decoy", "conclusion": "skipped", "runner_id": 17, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(10), "completed_at": iso(60)},
    # Decoy 2: runnerless job with non-zero span [10, 60] (must be excluded from E)
    {"id": 11017, "name": "runnerless-decoy", "conclusion": "success", "runner_id": None, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(10), "completed_at": iso(60)},
    # Decoy 3: unrelated parallel job finishing after t_jc+5 (ue=500 > 365, must be excluded from E)
    {"id": 11018, "name": "late-parallel-decoy", "conclusion": "success", "runner_id": 18, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(10), "completed_at": iso(500)},
    {"id": 11002, "name": "test", "conclusion": "success", "runner_id": 16, "run_attempt": 1,
     "created_at": iso(360), "started_at": iso(370), "completed_at": iso(380)},
]}
json.dump(jobs_1001, open(os.path.join(base, "jobs_1001.json"), "w"))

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

json.dump({"id": 1003, "created_at": iso(0), "run_started_at": iso(5), "run_attempt": 1},
          open(os.path.join(base, "run_1003.json"), "w"))
jobs_1003 = {"jobs": [
    {"id": 13000, "name": "tenant-integration", "conclusion": "success", "runner_id": 31, "run_attempt": 1,
     "created_at": iso(5), "started_at": iso(25), "completed_at": iso(625)},
    {"id": 13001, "name": "tenant-integration-required", "conclusion": "success", "runner_id": 32, "run_attempt": 1,
     "created_at": iso(625), "started_at": iso(635), "completed_at": iso(655)},
]}
json.dump(jobs_1003, open(os.path.join(base, "jobs_1003.json"), "w"))

# MG run 2001: oracle-review-required at lat=950 (> 900s MG goal -> OVER_GOAL, and > 120*1.3=156 -> BREACH!)
checks_mg = {"check_runs": [
    {"id": 21, "name": "oracle-review-required", "conclusion": "success",
     "started_at": iso(920), "completed_at": iso(950),
     "check_suite": {"id": 6001},
     "details_url": "https://github.com/jikig-ai/soleur/actions/runs/2001/job/21001"},
]}
json.dump(checks_mg, open(os.path.join(base, f"checks_{sha_mg}.json"), "w"))
jobs_2001 = {"jobs": [
    {"id": 21001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 41, "run_attempt": 1,
     "created_at": iso(10), "started_at": iso(920), "completed_at": iso(950)},
]}
json.dump(jobs_2001, open(os.path.join(base, "jobs_2001.json"), "w"))
PY

# T10f: --fixture under GITHUB_ACTIONS=true WITH logging gh stub on PATH (proves 0 gh calls!)
: >"$d_t10/gh-fixture-ci.log"
run_sut "$d_t1/tsv" env GITHUB_ACTIONS=true GH_LOG="$d_t10/gh-fixture-ci.log" PATH="$d_t10/bin:$PATH" \
  DECOMP_REQUIRED="$d_t1/required.txt" DECOMP_BOUNDS="$d_t1/bounds.tsv" \
  bash "$SUT" --fixture "$d_t1" --sample 5 --format tsv
assert_eq "0" "$(cat "$d_t1/tsv.rc")" "T1/T10f: --fixture --format tsv exits 0 under GITHUB_ACTIONS=true"
assert_eq "0" "$(wc -l <"$d_t10/gh-fixture-ci.log" | tr -d ' ')" "T10f: --fixture under GITHUB_ACTIONS=true makes 0 gh calls"

col_count="$(python3 - "$d_t1/tsv.out" <<'PY'
import sys
for ln in open(sys.argv[1], encoding="utf-8"):
    if not ln.startswith("#") and ln.strip():
        print(len(ln.rstrip("\n").split("\t")))
        break
PY
)"
assert_eq "29" "$col_count" "T1: canonical TSV emits exactly 29 columns"

assert_eq "1" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request n)" "T1: oracle n=1"
assert_eq "90" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_lat_s)" "T1: oracle p90_lat_s=90"
assert_eq "0" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_anchor_s)" "T1: oracle p90_anchor_s=0"
assert_eq "10" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_conc_s)" "T1: oracle p90_conc_s=10"
assert_eq "0" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_dag_s)" "T1: oracle p90_dag_s=0"
assert_eq "60" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_queue_s)" "T1: oracle p90_queue_s=60"
assert_eq "20" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request p90_exec_s)" "T1: oracle p90_exec_s=20"
assert_eq "90" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request tail_mean_lat_s)" "T1: oracle tail_mean_lat_s=90"
assert_eq "10" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request tail_mean_conc_s)" "T1: oracle tail_mean_conc_s=10"
assert_eq "0" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request tail_mean_dag_s)" "T1: oracle tail_mean_dag_s=0"
assert_eq "60" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request tail_mean_queue_s)" "T1: oracle tail_mean_queue_s=60"
assert_eq "20" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request tail_mean_exec_s)" "T1: oracle tail_mean_exec_s=20"
assert_eq "runner-queue" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request attribution)" "T1: oracle attribution=runner-queue"
assert_eq "OK" "$(tsv_field "$d_t1/tsv.out" oracle-review-required pull_request goal_status)" "T1: oracle PR goal_status=OK"

# T1 merge_group assertions (distinct bound=120 and OVER_GOAL on 950 > 900s MG goal)
assert_eq "120" "$(tsv_field "$d_t1/tsv.out" oracle-review-required merge_group bound_s)" "T1: oracle merge_group bound_s=120"
assert_eq "BREACH" "$(tsv_field "$d_t1/tsv.out" oracle-review-required merge_group status)" "T1: oracle merge_group status=BREACH"
assert_eq "OVER_GOAL" "$(tsv_field "$d_t1/tsv.out" oracle-review-required merge_group goal_status)" "T1: oracle merge_group goal_status=OVER_GOAL (950 > 900)"
assert_eq "910" "$(tsv_field "$d_t1/tsv.out" oracle-review-required merge_group tail_mean_queue_s)" "T1: oracle merge_group tail_mean_queue_s=910"

# T2 / Guard 2 M3: decoys excluded, 4 parallel shards union=300s (never 1200s)
assert_eq "350" "$(tsv_field "$d_t1/tsv.out" test pull_request p90_dag_s)" "T2/M3: test p90_dag_s=350"
assert_eq "14.3%" "$(tsv_field "$d_t1/tsv.out" test pull_request dag_up_q_pct)" "T2/M3: test dag_up_q_pct=14.3% (skipped/runnerless/late decoys excluded)"
assert_eq "85.7%" "$(tsv_field "$d_t1/tsv.out" test pull_request dag_up_exec_pct)" "T2/M3: test dag_up_exec_pct=85.7% (300/350, not 1200)"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t1/tsv.out" test pull_request attribution)" "T2/M3: test attribution=DAG-position (upstream-exec)"

# T3a & T3b
assert_eq "510" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request p90_lat_s)" "T3a: sentry p90_lat_s=510"
assert_eq "-40" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request p90_anchor_s)" "T3a: sentry signed p90_anchor_s=-40"
assert_eq "-40" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request tail_mean_anchor_s)" "T3a: sentry tail_mean_anchor_s=-40"
assert_eq "0.0%" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request tail_anchor_pct)" "T3a: negative anchor_skew contributes 0.0% positive share"
assert_eq "95.2%" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request dag_up_q_pct)" "T3a: sentry dag_up_q_pct=95.2%"
assert_eq "DAG-position (upstream-queue)" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request attribution)" "T3a: sentry attribution=DAG-position (upstream-queue)"
assert_eq "BREACH" "$(tsv_field "$d_t1/tsv.out" sentry-destroy-required pull_request status)" "T3a: sentry status=BREACH"
assert_eq "96.8%" "$(tsv_field "$d_t1/tsv.out" tenant-integration-required pull_request dag_up_exec_pct)" "T3b: tenant dag_up_exec_pct=96.8%"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t1/tsv.out" tenant-integration-required pull_request attribution)" "T3b: tenant attribution=DAG-position (upstream-exec)"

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
json.dump({"workflow_runs": [
    {"id": 4001, "check_suite_id": 8001, "head_sha": sha1, "created_at": iso(0), "run_started_at": iso(5), "run_attempt": 1},
    {"id": 4002, "check_suite_id": 8002, "head_sha": sha2, "created_at": iso(0), "run_started_at": iso(500), "run_attempt": 2},
]}, open(os.path.join(base, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(base, "runs_merge_group.json"), "w"))
json.dump({"check_runs": [
    {"id": 1, "name": "good-chk", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 8001}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/4001/job/41001"},
    {"id": 2, "name": "sib-rerun", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 8003}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/4003/job/43001"},
    {"id": 3, "name": "carried-chk", "conclusion": "success", "started_at": iso(10), "completed_at": iso(40), "check_suite": {"id": 8004}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/4004/job/44001"},
]}, open(os.path.join(base, f"checks_{sha1}.json"), "w"))
json.dump({"jobs": [{"id": 41001, "name": "good-chk", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(10), "started_at": iso(20), "completed_at": iso(40)}]}, open(os.path.join(base, "jobs_4001.json"), "w"))
json.dump({"id": 4003, "created_at": iso(0), "run_started_at": iso(100), "run_attempt": 2}, open(os.path.join(base, "run_4003.json"), "w"))
json.dump({"id": 4004, "created_at": iso(0), "run_started_at": iso(100), "run_attempt": 1}, open(os.path.join(base, "run_4004.json"), "w"))
json.dump({"jobs": [{"id": 44001, "name": "carried-chk", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(40)}]}, open(os.path.join(base, "jobs_4004.json"), "w"))

d5d = os.path.join(base, "all_rerun")
os.makedirs(d5d, exist_ok=True)
json.dump({"workflow_runs": [{"id": 4002, "check_suite_id": 8002, "head_sha": sha2, "created_at": iso(0), "run_started_at": iso(500), "run_attempt": 2}]}, open(os.path.join(d5d, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(d5d, "runs_merge_group.json"), "w"))
PY
run_sut "$d_t5/out" env DECOMP_REQUIRED="$d_t5/required.txt" DECOMP_BOUNDS="$d_t5/bounds.tsv" \
  bash "$SUT" --fixture "$d_t5" --format tsv
assert_eq "0" "$(cat "$d_t5/out.rc")" "T5a-c: rerun & carried-over exclusions exit 0"
assert_contains "$(cat "$d_t5/out.out")" "# EXCLUDED_RERUN_RUNS=1" "T5a: EXCLUDED_RERUN_RUNS=1"
assert_contains "$(cat "$d_t5/out.out")" "# EXCLUDED_RERUN=2" "T5b-c: EXCLUDED_RERUN=2"
assert_eq "1" "$(tsv_field "$d_t5/out.out" sib-rerun pull_request excl_n)" "T5b: sib-rerun excl_n=1 without /jobs"
assert_eq "1" "$(tsv_field "$d_t5/out.out" carried-chk pull_request excl_n)" "T5c: carried-chk excl_n=1"

run_sut "$d_t5/all_rerun_out" env DECOMP_REQUIRED="$d_t5/required.txt" DECOMP_BOUNDS="$d_t5/bounds.tsv" \
  bash "$SUT" --fixture "$d_t5/all_rerun" --format tsv
assert_eq "3" "$(cat "$d_t5/all_rerun_out.rc")" "T5d: 100%-rerun surface exits 3 fail-closed"
assert_contains "$(cat "$d_t5/all_rerun_out.err")" "::error::dead surface pull_request" "T5d: anchored dead surface pull_request error"

# ── T6 + T7 + T8 + T12: Synthetic, n=12 bimodal p75-filtered tail, attribution rules, edge cases ──
echo "=== T6 / T7 / T8 / T12: Synthetic, n=12 bimodal p75 filter, attribution & edge cases ==="
d_t6="$(make_case_dir t6)"
assert_fixture_dir "$d_t6"
python3 - "$d_t6" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
base = sys.argv[1]
t0 = datetime(2026, 12, 17, 11, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
checks = [
    "cla-check", "cla-evidence", "tenant-bimodal", "exact50-chk", "mixed-chk", "tie-chk",
    "tie-nonalpha", "unmeasured-chk", "zero-comp", "neg-anchor-12b", "mixed-syn-50", "mixed-syn-25",
    "up-mixed", "missing-job", "spoof-url", "selector-chk", "stale-only-chk", "unbound-chk"
]
open(os.path.join(base, "required.txt"), "w").write("\n".join(checks) + "\n")
with open(os.path.join(base, "bounds.tsv"), "w") as f:
    for c in checks:
        if c != "unbound-chk":
            f.write(f"{c}\t500\t500\t0.30\n")

# 12 PR runs: tenant-bimodal has 8 fast (lat=400: q=395, exec=5) + 4 slow (900, 900, 920, 950: dag=850..900, q=20, exec=30)
# Sorted: [400]*8 + [900, 900, 920, 950] -> p50=400, p75=v[8]=900 (strictly excludes all 8 fast runs!),
# p90=v[10]=920 (!= max 950), tail_mean_lat_s=round((900+900+920+950)/4)=918, tail_mean_dag_s=868!
# If tail=reals (mutant!), tail_mean_lat_s drops to 572 and runner-queue inflates to ~46%!
slow_lats = {8: 900, 9: 900, 10: 920, 11: 950}
pr_runs = []
for i in range(12):
    rid = 6000 + i
    sha = f"{i:040x}"
    pr_runs.append({"id": rid, "check_suite_id": 9000 + i, "head_sha": sha, "created_at": iso(0), "run_started_at": iso(1), "run_attempt": 1})
    crs = []
    jobs = []
    if i < 8:
        crs.append({"id": 100+i, "name": "tenant-bimodal", "conclusion": "success", "started_at": iso(395), "completed_at": iso(400), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+1}"})
        jobs.append({"id": rid*10+1, "name": "tenant-bimodal", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(0), "started_at": iso(395), "completed_at": iso(400)})
    else:
        lat = slow_lats[i]
        up_end = lat - 50
        crs.append({"id": 100+i, "name": "tenant-bimodal", "conclusion": "success", "started_at": iso(lat-30), "completed_at": iso(lat), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+1}"})
        jobs.append({"id": rid*10+9, "name": "up", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(0), "started_at": iso(20), "completed_at": iso(up_end)})
        jobs.append({"id": rid*10+1, "name": "tenant-bimodal", "conclusion": "success", "runner_id": 3, "run_attempt": 1, "created_at": iso(up_end), "started_at": iso(lat-30), "completed_at": iso(lat)})

    if i == 0:
        crs.append({"id": 201, "name": "cla-check", "conclusion": "success", "started_at": iso(5), "completed_at": iso(15), "check_suite": {"id": 9000}, "details_url": None})
        crs.append({"id": 202, "name": "cla-evidence", "conclusion": "success", "started_at": iso(5), "completed_at": iso(25), "check_suite": {"id": 9000}, "details_url": "https://github.com/jikig-ai/soleur/runs/154207196622"})
        # T8a: exact 50.0% non-tied single-cause (runner-queue=50s, conc=30s, exec=20s)
        crs.append({"id": 213, "name": "exact50-chk", "conclusion": "success", "started_at": iso(80), "completed_at": iso(100), "check_suite": {"id": 9905}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6905/job/69051"})
        json.dump({"id": 6905, "created_at": iso(0), "run_started_at": iso(30), "run_attempt": 1}, open(os.path.join(base, "run_6905.json"), "w"))
        json.dump({"jobs": [{"id": 69051, "name": "exact50-chk", "conclusion": "success", "runner_id": 4, "run_attempt": 1, "created_at": iso(30), "started_at": iso(80), "completed_at": iso(100)}]}, open(os.path.join(base, "jobs_6905.json"), "w"))
        # T8b: mixed (40% runner-queue + 35% conc + 25% exec)
        crs.append({"id": 203, "name": "mixed-chk", "conclusion": "success", "started_at": iso(75), "completed_at": iso(100), "check_suite": {"id": 9901}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6901/job/69011"})
        json.dump({"id": 6901, "created_at": iso(0), "run_started_at": iso(35), "run_attempt": 1}, open(os.path.join(base, "run_6901.json"), "w"))
        json.dump({"jobs": [{"id": 69011, "name": "mixed-chk", "conclusion": "success", "runner_id": 4, "run_attempt": 1, "created_at": iso(35), "started_at": iso(75), "completed_at": iso(100)}]}, open(os.path.join(base, "jobs_6901.json"), "w"))
        # T8c: exact 50/50 tie DAG-position vs runner-queue
        crs.append({"id": 204, "name": "tie-chk", "conclusion": "success", "started_at": iso(100), "completed_at": iso(100), "check_suite": {"id": 9902}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6902/job/69022"})
        json.dump({"id": 6902, "created_at": iso(0), "run_started_at": iso(0), "run_attempt": 1}, open(os.path.join(base, "run_6902.json"), "w"))
        json.dump({"jobs": [
            {"id": 69021, "name": "up", "conclusion": "success", "runner_id": 5, "run_attempt": 1, "created_at": iso(0), "started_at": iso(0), "completed_at": iso(50)},
            {"id": 69022, "name": "tie-chk", "conclusion": "success", "runner_id": 6, "run_attempt": 1, "created_at": iso(50), "started_at": iso(100), "completed_at": iso(100)},
        ]}, open(os.path.join(base, "jobs_6902.json"), "w"))
        # T8c-nonalpha: exact 50/50 tie concurrency-serialization (50s) vs anchor-skew (+50s) -> COMP_ORDER picks concurrency-serialization ('c' > 'a')
        crs.append({"id": 214, "name": "tie-nonalpha", "conclusion": "success", "started_at": iso(100), "completed_at": iso(100), "check_suite": {"id": 9906}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6906/job/69061"})
        json.dump({"id": 6906, "created_at": iso(50), "run_started_at": iso(100), "run_attempt": 1}, open(os.path.join(base, "run_6906.json"), "w"))
        json.dump({"jobs": [{"id": 69061, "name": "tie-nonalpha", "conclusion": "success", "runner_id": 6, "run_attempt": 1, "created_at": iso(100), "started_at": iso(100), "completed_at": iso(100)}]}, open(os.path.join(base, "jobs_6906.json"), "w"))
        # T12a: D==0 via sub-second fractional timestamps
        crs.append({"id": 205, "name": "zero-comp", "conclusion": "success", "started_at": "2026-12-17T11:00:00.500Z", "completed_at": "2026-12-17T11:00:00.900Z", "check_suite": {"id": 9903}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6903/job/69031"})
        json.dump({"id": 6903, "created_at": "2026-12-17T11:00:00.100Z", "run_started_at": "2026-12-17T11:00:00.200Z", "run_attempt": 1}, open(os.path.join(base, "run_6903.json"), "w"))
        json.dump({"jobs": [{"id": 69031, "name": "zero-comp", "conclusion": "success", "runner_id": 7, "run_attempt": 1, "created_at": "2026-12-17T11:00:00.200Z", "started_at": "2026-12-17T11:00:00.500Z", "completed_at": "2026-12-17T11:00:00.900Z"}]}, open(os.path.join(base, "jobs_6903.json"), "w"))
        # T12b: anchor_skew=-40, conc=20, exec=30 -> latency=10, D=50, conc=40.0%, exec=60.0%, attribution=execution
        crs.append({"id": 215, "name": "neg-anchor-12b", "conclusion": "success", "started_at": iso(-20), "completed_at": iso(10), "check_suite": {"id": 9907}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6907/job/69071"})
        json.dump({"id": 6907, "created_at": iso(-40), "run_started_at": iso(-20), "run_attempt": 1}, open(os.path.join(base, "run_6907.json"), "w"))
        json.dump({"jobs": [{"id": 69071, "name": "neg-anchor-12b", "conclusion": "success", "runner_id": 7, "run_attempt": 1, "created_at": iso(-20), "started_at": iso(-20), "completed_at": iso(10)}]}, open(os.path.join(base, "jobs_6907.json"), "w"))
        # T12d: upstream-mixed + run_started_at=null
        crs.append({"id": 206, "name": "up-mixed", "conclusion": "success", "started_at": iso(105), "completed_at": iso(110), "check_suite": {"id": 9904}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6904/job/69042"})
        json.dump({"id": 6904, "created_at": iso(0), "run_started_at": None, "run_attempt": 1}, open(os.path.join(base, "run_6904.json"), "w"))
        json.dump({"jobs": [
            {"id": 69041, "name": "up", "conclusion": "success", "runner_id": 8, "run_attempt": 1, "created_at": iso(0), "started_at": iso(30), "completed_at": iso(60)},
            {"id": 69042, "name": "up-mixed", "conclusion": "success", "runner_id": 9, "run_attempt": 1, "created_at": iso(100), "started_at": iso(105), "completed_at": iso(110)},
        ]}, open(os.path.join(base, "jobs_6904.json"), "w"))
        # T12e: missing job_id -> excl_n=1
        crs.append({"id": 207, "name": "missing-job", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9904}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6904/job/999999"})
        # T12f: spoofed third-party host -> synthetic (run_1.json does not exist!)
        crs.append({"id": 208, "name": "spoof-url", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9000}, "details_url": "https://evil.example/a/b/actions/runs/1/job/2"})
        # T12f: own check_suite beats nearer foreign suite
        crs.append({"id": 210, "name": "selector-chk", "conclusion": "success", "started_at": iso(1), "completed_at": iso(50), "check_suite": {"id": 7777}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/6901/job/69011"})
        crs.append({"id": 211, "name": "selector-chk", "conclusion": "success", "started_at": iso(40), "completed_at": iso(80), "check_suite": {"id": 9000}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+3}"})
        jobs.append({"id": rid*10+3, "name": "selector-chk", "conclusion": "success", "runner_id": 10, "run_attempt": 1, "created_at": iso(10), "started_at": iso(40), "completed_at": iso(80)})
        # T12f standalone stale-only check (ONLY candidate has completed_at == t_ci -> must be dropped -> unmeasured!)
        crs.append({"id": 216, "name": "stale-only-chk", "conclusion": "success", "started_at": iso(-20), "completed_at": iso(0), "check_suite": {"id": 9000}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+3}"})
        # T13 unbound check
        crs.append({"id": 212, "name": "unbound-chk", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9000}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+4}"})
        jobs.append({"id": rid*10+4, "name": "unbound-chk", "conclusion": "success", "runner_id": 11, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(20)})

    if i in (0, 1):
        crs.append({"id": 300+i, "name": "mixed-syn-50", "conclusion": "success", "started_at": iso(5), "completed_at": iso(15), "check_suite": {"id": 9000+i}, "details_url": None})
    elif i in (2, 3):
        crs.append({"id": 300+i, "name": "mixed-syn-50", "conclusion": "success", "started_at": iso(5), "completed_at": iso(25), "check_suite": {"id": 9000+i}, "details_url": f"https://github.com/jikig-ai/soleur/actions/runs/{rid}/job/{rid*10+5}"})
        jobs.append({"id": rid*10+5, "name": "mixed-syn-50", "conclusion": "success", "runner_id": 12, "run_attempt": 1, "created_at": iso(0), "started_at": iso(5), "completed_at": iso(25)})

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

assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" cla-check pull_request attribution)" "T6: cla-check (details_url=null) -> synthetic"
assert_eq "1" "$(tsv_field "$d_t6/out.out" cla-check pull_request syn_n)" "T6: cla-check syn_n=1"
assert_eq "15" "$(tsv_field "$d_t6/out.out" cla-check pull_request p90_lat_s)" "T6: cla-check p90_lat_s=15"
assert_eq "NA" "$(tsv_field "$d_t6/out.out" cla-check pull_request p90_dag_s)" "T6: cla-check p90_dag_s=NA"
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" cla-evidence pull_request attribution)" "T6: cla-evidence non-job details_url -> synthetic"

# T7: p75 strictly excludes all 8 fast runs (tail=4 slow runs -> tail_mean_lat_s=918, tail_mean_dag_s=868, p90=920 != max 950)
assert_eq "12" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request n)" "T7: tenant-bimodal n=12"
assert_eq "400" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request p50_lat_s)" "T7: p50_lat_s=400"
assert_eq "920" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request p90_lat_s)" "T7: nearest-rank p90 selects 11th value (920, distinct from max 950)"
assert_eq "918" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request tail_mean_lat_s)" "T7: >=p75 tail filter excludes all 8 fast runs (tail_mean_lat_s=918, not 572)"
assert_eq "868" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request tail_mean_dag_s)" "T7: tail_mean_dag_s=868"
assert_eq "20" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request tail_mean_queue_s)" "T7: tail_mean_queue_s=20 (excludes fast-path queue)"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t6/out.out" tenant-bimodal pull_request attribution)" "T7: bimodal >=p75 tail attributes DAG-position (upstream-exec)"

# T8a/b/c/d
assert_eq "runner-queue" "$(tsv_field "$d_t6/out.out" exact50-chk pull_request attribution)" "T8a: exact 50.0% non-tied single-cause -> runner-queue"
assert_eq "mixed (runner-queue+concurrency-serialization)" "$(tsv_field "$d_t6/out.out" mixed-chk pull_request attribution)" "T8b: mixed (runner-queue+concurrency-serialization)"
assert_eq "DAG-position (upstream-exec)" "$(tsv_field "$d_t6/out.out" tie-chk pull_request attribution)" "T8c: 50/50 tie breaks to DAG-position"
assert_eq "concurrency-serialization" "$(tsv_field "$d_t6/out.out" tie-nonalpha pull_request attribution)" "T8c: non-alphabetical 50/50 tie breaks by COMP_ORDER to concurrency-serialization"
assert_eq "unmeasured" "$(tsv_field "$d_t6/out.out" unmeasured-chk pull_request attribution)" "T8d: 0 samples -> unmeasured"

# T12a/b/c/d/e/f
assert_eq "100.0%" "$(tsv_field "$d_t6/out.out" zero-comp pull_request tail_exec_pct)" "T12a: D==0 yields tail_exec_pct=100.0%"
assert_eq "execution" "$(tsv_field "$d_t6/out.out" zero-comp pull_request attribution)" "T12a: D==0 attributes execution"
assert_eq "-40" "$(tsv_field "$d_t6/out.out" neg-anchor-12b pull_request p90_anchor_s)" "T12b: signed p90_anchor_s=-40"
assert_eq "0.0%" "$(tsv_field "$d_t6/out.out" neg-anchor-12b pull_request tail_anchor_pct)" "T12b: tail_anchor_pct=0.0%"
assert_eq "40.0%" "$(tsv_field "$d_t6/out.out" neg-anchor-12b pull_request tail_conc_pct)" "T12b: tail_conc_pct=40.0% (20/50)"
assert_eq "60.0%" "$(tsv_field "$d_t6/out.out" neg-anchor-12b pull_request tail_exec_pct)" "T12b: tail_exec_pct=60.0% (30/50)"
assert_eq "execution" "$(tsv_field "$d_t6/out.out" neg-anchor-12b pull_request attribution)" "T12b: neg-anchor attribution=execution"
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" mixed-syn-50 pull_request attribution)" "T12c: 2/4 synthetic -> synthetic"
assert_eq "execution" "$(tsv_field "$d_t6/out.out" mixed-syn-25 pull_request attribution)" "T12c: 1/4 synthetic -> real-sample attribution"
assert_eq "1" "$(tsv_field "$d_t6/out.out" mixed-syn-25 pull_request syn_n)" "T12c: mixed-syn-25 records syn_n=1"
assert_eq "DAG-position (upstream-mixed)" "$(tsv_field "$d_t6/out.out" up-mixed pull_request attribution)" "T12d: upstream-mixed + run_started_at=null ok"
assert_eq "1" "$(tsv_field "$d_t6/out.out" missing-job pull_request excl_n)" "T12e: missing job_id -> excl_n=1, no traceback"
assert_eq "synthetic" "$(tsv_field "$d_t6/out.out" spoof-url pull_request attribution)" "T12f: spoofed third-party details_url classified synthetic"
assert_eq "80" "$(tsv_field "$d_t6/out.out" selector-chk pull_request p90_lat_s)" "T12f: own check_suite beats nearer foreign suite"
assert_eq "unmeasured" "$(tsv_field "$d_t6/out.out" stale-only-chk pull_request attribution)" "T12f: standalone completed_at<=t_ci dropped -> unmeasured"
assert_eq "—" "$(tsv_field "$d_t6/out.out" unbound-chk pull_request bound_s)" "T13: unbound check emits bound_s=—"
assert_eq "UNBOUND" "$(tsv_field "$d_t6/out.out" unbound-chk pull_request status)" "T13: unbound check emits status=UNBOUND"

# ── T9 / Guard 2 M1: ADR-057 aggregate-only & hostile name sanitization (positive + negative) ──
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
# Positive assertions proving row rendered AND md-inline escaped pipe + backtick
assert_contains "$(cat "$d_t9/markdown.out")" '\|pipeˋtick bell`' "T9 (markdown): positive escaped md-inline cell rendered"
assert_contains "$(cat "$d_t9/markdown.out")" "| 1 (0/0) |" "T9 (markdown): positive n=1 row rendered"
assert_contains "$(cat "$d_t9/tsv.out")" "pull_request	1	0	0" "T9 (tsv): positive n=1 row rendered"

# ── T11 / Guard 2 M2: Mock-gh live round-trip, --save-fetch, 403/429, planner-fail, dead-surface, SIGPIPE ──
echo "=== T11 / Guard 2 M2: Mock-gh live round-trip, --save-fetch, 403/429, planner-fail, dead-surface, SIGPIPE ==="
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

# Raw concatenated 2-page JSON stream with duplicate id=1: p2 carries a later completed_at (60s)
# and details_url=None so removing first-seen .id dedup causes select_check_run to pick p2 and fail p90_lat_s=40.
p1 = {"check_runs": [
    {"id": 1, "name": "oracle-review-required", "conclusion": "success", "started_at": iso(20), "completed_at": iso(40), "check_suite": {"id": 9101}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5001/job/51001"},
]}
p2 = {"check_runs": [
    {"id": 1, "name": "oracle-review-required", "conclusion": "success", "started_at": iso(40), "completed_at": iso(60), "check_suite": {"id": 9101}, "details_url": None},
    {"id": 2, "name": "sentry-destroy-required", "conclusion": "success", "started_at": iso(80), "completed_at": iso(100), "check_suite": {"id": 9103}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5003/job/53001"},
]}
open(os.path.join(fx, f"checks_{sha_pr}.json"), "w").write(json.dumps(p1) + "\n" + json.dumps(p2) + "\n")
open(os.path.join(fx, f"checks_{sha_mg}.json"), "w").write(json.dumps({"check_runs": [
    {"id": 3, "name": "oracle-review-required", "conclusion": "success", "started_at": iso(10), "completed_at": iso(20), "check_suite": {"id": 9102}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/5002/job/52001"},
]}))
json.dump({"jobs": [{"id": 51001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(5), "started_at": iso(20), "completed_at": iso(40)}]}, open(os.path.join(fx, "jobs_5001.json"), "w"))
json.dump({"jobs": [{"id": 52001, "name": "oracle-review-required", "conclusion": "success", "runner_id": 2, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(20)}]}, open(os.path.join(fx, "jobs_5002.json"), "w"))
json.dump({"id": 5003, "created_at": iso(0), "run_started_at": iso(5), "run_attempt": 1}, open(os.path.join(fx, "run_5003.json"), "w"))
jp1 = {"jobs": [{"id": 53000, "name": "detect-changes", "conclusion": "success", "runner_id": 3, "run_attempt": 1, "created_at": iso(5), "started_at": iso(60), "completed_at": iso(75)}]}
jp2 = {"jobs": [{"id": 53001, "name": "sentry-destroy-required", "conclusion": "success", "runner_id": 4, "run_attempt": 1, "created_at": iso(75), "started_at": iso(80), "completed_at": iso(100)}]}
open(os.path.join(fx, "jobs_5003.json"), "w").write(json.dumps(jp1) + "\n" + json.dumps(jp2) + "\n")
PY

cat >"$d_t11/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
if [[ ! -t 0 ]]; then cat >/dev/null 2>&1 || true; fi
args="$*"
printf '%s\n' "$args" >> "$GH_LOG"
for a in "$@"; do
  case "$a" in
    -f|-F|-X|--field|--raw-field|--method)
      printf 'STUB-MISS mutating-flag %s\n' "$args" >> "$GH_LOG"
      printf 'mutating flag forbidden\n' >&2
      exit 64 ;;
  esac
done

case "${STUB_MODE:-ok}" in
  http403)
    printf 'gh: Forbidden (HTTP 403)\n' >&2
    exit 1 ;;
  http429)
    printf 'gh: Too Many Requests (HTTP 429)\n' >&2
    exit 1 ;;
  transient)
    cnt_file="$GH_CNT_FILE"
    cnt="$(cat "$cnt_file" 2>/dev/null || echo 0)"
    cnt=$((cnt + 1))
    printf '%s' "$cnt" > "$cnt_file"
    if [[ "$cnt" -eq 1 ]]; then
      printf 'gh: Internal Server Error (HTTP 500)\n' >&2
      exit 1
    fi ;;
esac

case "$args" in
  "api repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=pull_request&status=success&per_page=100")
    cat "$GH_FX/runs_pull_request.json" ;;
  "api repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=merge_group&status=success&per_page=100")
    cat "$GH_FX/runs_merge_group.json" ;;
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

# T11a: live round-trip + --save-fetch + --fixture byte-identical output + TSV cell assertions
: >"$d_t11/gh_ok.log"
run_sut "$d_t11/live_tsv" env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_ok.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --save-fetch "$d_t11/saved" --format tsv
assert_eq "0" "$(cat "$d_t11/live_tsv.rc")" "T11a: mock-gh live run exits 0"
assert_not_contains "$(cat "$d_t11/gh_ok.log")" "STUB-MISS" "T11a: zero STUB-MISS in gh stub log"
assert_eq "0" "$(grep -cxF "api repos/jikig-ai/soleur/actions/runs/5001" "$d_t11/gh_ok.log" || true)" "T11a: skips actions/runs/5001 (reuses ci_run)"
assert_eq "1" "$(grep -c -F "api repos/jikig-ai/soleur/actions/runs/5003" "$d_t11/gh_ok.log")" "T11a: fetches sibling run 5003 exactly once"
assert_eq "40" "$(tsv_field "$d_t11/live_tsv.out" oracle-review-required pull_request p90_lat_s)" "T11a: oracle PR p90_lat_s=40"
assert_eq "100" "$(tsv_field "$d_t11/live_tsv.out" sentry-destroy-required pull_request p90_lat_s)" "T11a: multi-page sentry PR p90_lat_s=100"
assert_eq "70" "$(tsv_field "$d_t11/live_tsv.out" sentry-destroy-required pull_request p90_dag_s)" "T11a: multi-page jobs_5003 p90_dag_s=70"
assert_eq "20" "$(tsv_field "$d_t11/live_tsv.out" oracle-review-required merge_group p90_lat_s)" "T11a: oracle MG p90_lat_s=20"
# Zero canary SHAs/IDs on live stderr
assert_not_contains "$(cat "$d_t11/live_tsv.err")" "dddddddd" "T11a: live stderr leaks zero head_sha"
assert_not_contains "$(cat "$d_t11/live_tsv.err")" "5003" "T11a: live stderr leaks zero run_id"

run_sut "$d_t11/replayed_tsv" env DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  bash "$SUT" --fixture "$d_t11/saved" --sample 5 --format tsv
assert_eq "0" "$(cat "$d_t11/replayed_tsv.rc")" "T11a: --fixture on --save-fetch dir exits 0"
if cmp -s "$d_t11/live_tsv.out" "$d_t11/replayed_tsv.out"; then
  pass "T11a: --save-fetch + --fixture produces byte-identical TSV"
else
  fail "T11a: --save-fetch + --fixture TSV diverged"
fi

# T11b: bare HTTP 403 AND bare HTTP 429 (neither containing "rate limit") both abort on attempt 1
for code_mode in http403 http429; do
  : >"$d_t11/gh_${code_mode}.log"
  run_sut "$d_t11/rl_${code_mode}" env -u GITHUB_ACTIONS STUB_MODE="$code_mode" GH_LOG="$d_t11/gh_${code_mode}.log" GH_FX="$d_t11/fx" \
    DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
    DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
    bash "$SUT" --sample 5 --format tsv
  assert_eq "3" "$(cat "$d_t11/rl_${code_mode}.rc")" "T11b: bare $code_mode exits 3"
  assert_eq "1" "$(wc -l <"$d_t11/gh_${code_mode}.log" | tr -d ' ')" "T11b: bare $code_mode aborts on attempt 1 (1 call, not 3)"
done

# T11c: transient HTTP 500 succeeds on retry (assert retry count >= 2 and 0 STUB-MISS)
: >"$d_t11/gh_500.log"
rm -f "$d_t11/transient.cnt"
run_sut "$d_t11/retry" env -u GITHUB_ACTIONS STUB_MODE=transient GH_CNT_FILE="$d_t11/transient.cnt" \
  GH_LOG="$d_t11/gh_500.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --format tsv
assert_eq "0" "$(cat "$d_t11/retry.rc")" "T11c: transient HTTP 500 succeeds on retry"
assert_not_contains "$(cat "$d_t11/gh_500.log")" "STUB-MISS" "T11c: zero STUB-MISS during retry"
assert_eq "2" "$(grep -cxF "api repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=pull_request&status=success&per_page=100" "$d_t11/gh_500.log" || true)" "T11c: failed PR runs endpoint retried exactly twice"

# T11d / Guard 2 M2: 1-healthy/1-dead surface exits 3 with anchored stderr in BOTH live and --fixture modes
: >"$d_t11/gh_dead.log"
run_sut "$d_t11/dead_live" env -u GITHUB_ACTIONS STUB_MODE=dead_mg GH_LOG="$d_t11/gh_dead.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --format tsv
assert_eq "3" "$(cat "$d_t11/dead_live.rc")" "T11d/M2: dead merge_group surface exits 3 (live)"
assert_contains "$(cat "$d_t11/dead_live.err")" "::error::dead surface merge_group" "T11d/M2: anchored dead surface merge_group error (live)"
assert_not_contains "$(cat "$d_t11/gh_dead.log")" "STUB-MISS" "T11d: zero STUB-MISS on dead_mg live run"

d_t11_deadfx="$(make_case_dir t11_deadfx)"
assert_fixture_dir "$d_t11_deadfx"
cp "$d_t11/fx/"*.json "$d_t11_deadfx/"
printf '{"check_runs":[]}\n' >"$d_t11_deadfx/checks_eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee.json"
run_sut "$d_t11/dead_fx" env DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  bash "$SUT" --fixture "$d_t11_deadfx" --sample 5 --format tsv
assert_eq "3" "$(cat "$d_t11/dead_fx.rc")" "T11d/M2: dead merge_group surface exits 3 (--fixture)"
assert_contains "$(cat "$d_t11/dead_fx.err")" "::error::dead surface merge_group" "T11d/M2: anchored dead surface merge_group error (--fixture)"

# T11e: SIGPIPE=SIG_IGN produces zero Broken pipe errors in BOTH --fixture AND mock-gh live modes
sigpipe_fx_rc=0
(
  trap '' PIPE
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
    bash "$SUT" --fixture "$d_t11/saved" --sample 5 --format markdown >"$d_t11/sigpipe_fx.out" 2>"$d_t11/sigpipe_fx.err"
) || sigpipe_fx_rc=$?
assert_eq "0" "$sigpipe_fx_rc" "T11e: --fixture runs cleanly under trap '' PIPE"
assert_not_contains "$(cat "$d_t11/sigpipe_fx.err")" "Broken pipe" "T11e: --fixture zero Broken pipe"

: >"$d_t11/gh_sigpipe.log"
sigpipe_live_rc=0
(
  trap '' PIPE
  env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_sigpipe.log" GH_FX="$d_t11/fx" \
    DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
    DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
    bash "$SUT" --sample 5 --format markdown >"$d_t11/sigpipe_live.out" 2>"$d_t11/sigpipe_live.err"
) || sigpipe_live_rc=$?
assert_eq "0" "$sigpipe_live_rc" "T11e: mock-gh live mode runs cleanly under trap '' PIPE"
assert_not_contains "$(cat "$d_t11/sigpipe_live.err")" "Broken pipe" "T11e: live mode zero Broken pipe"

# T11f: planner exit 3 (bad DECOMP_BOUNDS) aborts BEFORE check-runs fetch and writes NO --save-fetch snapshot
: >"$d_t11/gh_planfail.log"
printf 'oracle-review-required\t0\t120\t0.30\n' >"$d_t11/bad_bounds.tsv"
run_sut "$d_t11/planfail" env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_planfail.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/bad_bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --save-fetch "$d_t11/should_not_exist" --format tsv
assert_eq "3" "$(cat "$d_t11/planfail.rc")" "T11f: plan-shas failure exits 3 immediately"
assert_contains "$(cat "$d_t11/planfail.err")" "::error::malformed bounds row" "T11f: plan-shas failure names malformed bounds row"
assert_not_contains "$(cat "$d_t11/gh_planfail.log")" "STUB-MISS" "T11f: zero STUB-MISS before plan-shas failure"
assert_eq "0" "$(grep -c -F "check-runs" "$d_t11/gh_planfail.log" || true)" "T11f: plan-shas failure issues 0 check-runs calls"
if [[ ! -e "$d_t11/should_not_exist" ]]; then
  pass "T11f: plan-shas failure writes no --save-fetch dir"
else
  fail "T11f: --save-fetch dir was unexpectedly created after plan-shas failure"
fi

# T11g: failing --save-fetch (bare & trailing-slash symlink, read-only dir) exits 3 and leaks ZERO SHAs/IDs on stderr
ln -s "$d_t11/saved" "$d_t11/saved_symlink"
: >"$d_t11/gh_symlink.log"
run_sut "$d_t11/save_sym" env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_symlink.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --save-fetch "$d_t11/saved_symlink" --format tsv
assert_eq "3" "$(cat "$d_t11/save_sym.rc")" "T11g: symlink --save-fetch exits 3"
assert_eq "0" "$(wc -l <"$d_t11/gh_symlink.log" | tr -d ' ')" "T11g: symlink --save-fetch aborts before any gh call"

: >"$d_t11/gh_symlink_slash.log"
run_sut "$d_t11/save_sym_slash" env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_symlink_slash.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --save-fetch "$d_t11/saved_symlink/" --format tsv
assert_eq "3" "$(cat "$d_t11/save_sym_slash.rc")" "T11g: trailing-slash symlink --save-fetch/ exits 3"
assert_eq "0" "$(wc -l <"$d_t11/gh_symlink_slash.log" | tr -d ' ')" "T11g: trailing-slash symlink --save-fetch/ aborts before any gh call"

mkdir -p "$d_t11/ro_dir"
chmod 0555 "$d_t11/ro_dir"
: >"$d_t11/gh_ro.log"
run_sut "$d_t11/save_ro" env -u GITHUB_ACTIONS GH_LOG="$d_t11/gh_ro.log" GH_FX="$d_t11/fx" \
  DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  DECOMP_RETRY_SLEEP=0 PATH="$d_t11/bin:$PATH" \
  bash "$SUT" --sample 5 --save-fetch "$d_t11/ro_dir" --format tsv
chmod 0755 "$d_t11/ro_dir"
assert_eq "3" "$(cat "$d_t11/save_ro.rc")" "T11g: unwritable --save-fetch exits 3"
assert_contains "$(cat "$d_t11/save_ro.err")" "::error::failed to copy fetched snapshot payload" "T11g: unwritable --save-fetch names copy failure"
assert_not_contains "$(cat "$d_t11/gh_ro.log")" "STUB-MISS" "T11g: zero STUB-MISS before unwritable --save-fetch"
assert_not_contains "$(cat "$d_t11/save_ro.err")" "dddddddd" "T11g: unwritable --save-fetch leaks zero head_sha on stderr"
assert_not_contains "$(cat "$d_t11/save_ro.err")" "5003" "T11g: unwritable --save-fetch leaks zero run_id on stderr"

# ── T13: Input/bounds/JSON validation, parser parity, exact high-precision margin, no-data report ──
echo "=== T13: Input/bounds/JSON validation, required-checks parity, high-precision margin ==="
d_t13="$(make_case_dir t13)"
assert_fixture_dir "$d_t13"
printf '{"workflow_runs":[]}\n' >"$d_t13/runs_pull_request.json"
printf '{"workflow_runs":[]}\n' >"$d_t13/runs_merge_group.json"
printf 'chk-1\n' >"$d_t13/req_ok.txt"
printf 'chk-1\t100\t100\t0.30\n' >"$d_t13/bounds_ok.tsv"

run_sut "$d_t13/nodata" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13" --format markdown
assert_eq "0" "$(cat "$d_t13/nodata.rc")" "T13: zero listed runs on both surfaces exits 0"
assert_contains "$(cat "$d_t13/nodata.out")" "RUNS_SAMPLED_PR=0" "T13: no-data report prints RUNS_SAMPLED_PR=0"

# Malformed bounds cases -> exit 3 with diagnostic stderr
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
open(os.path.join(d, "req_dup.txt"), "w").write('"foo"\nfoo\n')
open(os.path.join(d, "req_tab.txt"), "w").write("foo\tbar\n")
open(os.path.join(d, "req_noeof.txt"), "w").write("chk-1")
open(os.path.join(d, "req_nul.txt"), "wb").write(b"chk-1\x00\n")
open(os.path.join(d, "req_badutf8.txt"), "wb").write(b"chk-\xff\n")
open(os.path.join(d, "req_inline_hash.txt"), "w").write('"waiver (issue:#123)"\n')
PY
for bcase in b_5col b_dup b_zero b_margin b_noeof b_nul b_badutf8; do
  run_sut "$d_t13/$bcase" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/${bcase}.tsv" \
    bash "$SUT" --fixture "$d_t13" --format tsv
  assert_eq "3" "$(cat "$d_t13/$bcase.rc")" "T13: malformed bounds ($bcase) exits 3"
  assert_contains "$(cat "$d_t13/$bcase.err")" "::error::" "T13: malformed bounds ($bcase) prints ::error::"
done
for rcase in req_empty req_dup req_tab req_noeof req_nul req_badutf8; do
  run_sut "$d_t13/$rcase" env DECOMP_REQUIRED="$d_t13/${rcase}.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
    bash "$SUT" --fixture "$d_t13" --format tsv
  assert_eq "3" "$(cat "$d_t13/$rcase.rc")" "T13: malformed required-checks ($rcase) exits 3"
done
# Valid quoted name with inline '#' parses cleanly
run_sut "$d_t13/req_hash_ok" env DECOMP_REQUIRED="$d_t13/req_inline_hash.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13" --format tsv
assert_eq "0" "$(cat "$d_t13/req_hash_ok.rc")" "T13: quoted required check with inline '#' parses cleanly"
assert_contains "$(cat "$d_t13/req_hash_ok.out")" "waiver (issue:#123)" "T13: quoted inline '#' name preserved"

# Missing fixture dir, missing run_<rid>.json, missing jobs_<rid>.json, malformed/bad-UTF8/unhashable-id JSON -> exit 3
run_sut "$d_t13/missing_dir" bash "$SUT" --fixture "$d_t13/no_such_dir" --format tsv
assert_eq "3" "$(cat "$d_t13/missing_dir.rc")" "T13: missing --fixture dir exits 3"

d_t13_badjson="$(make_case_dir t13_badjson)"
assert_fixture_dir "$d_t13_badjson"
python3 - "$d_t13_badjson" <<'PY'
import os, sys
d = sys.argv[1]
open(os.path.join(d, "runs_pull_request.json"), "wb").write(b"\xff\xfeinvalid")
open(os.path.join(d, "runs_merge_group.json"), "w").write('{"workflow_runs":[]}\n')
PY
run_sut "$d_t13/badutf8_json" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13_badjson" --format tsv
assert_eq "3" "$(cat "$d_t13/badutf8_json.rc")" "T13: invalid UTF-8 JSON payload fails closed exit 3 (no traceback)"

printf '{"workflow_runs":[{"id":[],"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","created_at":"2026-12-17T08:00:00Z"}]}\n' >"$d_t13_badjson/runs_pull_request.json"
run_sut "$d_t13/unhash_id" env DECOMP_REQUIRED="$d_t13/req_ok.txt" DECOMP_BOUNDS="$d_t13/bounds_ok.tsv" \
  bash "$SUT" --fixture "$d_t13_badjson" --format tsv
assert_eq "3" "$(cat "$d_t13/unhash_id.rc")" "T13: unhashable non-scalar JSON id fails closed exit 3"

# Missing sibling run_<rid>.json and missing jobs_<rid>.json
d_t13_missrun="$(make_case_dir t13_missrun)"
assert_fixture_dir "$d_t13_missrun"
cp "$d_t11/fx/"*.json "$d_t13_missrun/"
rm -f "$d_t13_missrun/run_5003.json"
run_sut "$d_t13/miss_run" env DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  bash "$SUT" --fixture "$d_t13_missrun" --format tsv
assert_eq "3" "$(cat "$d_t13/miss_run.rc")" "T13: missing run_<rid>.json fails closed exit 3"

cp "$d_t11/fx/run_5003.json" "$d_t13_missrun/"
rm -f "$d_t13_missrun/jobs_5003.json"
run_sut "$d_t13/miss_jobs" env DECOMP_REQUIRED="$d_t11/fx/required.txt" DECOMP_BOUNDS="$d_t11/fx/bounds.tsv" \
  bash "$SUT" --fixture "$d_t13_missrun" --format tsv
assert_eq "3" "$(cat "$d_t13/miss_jobs.rc")" "T13: missing jobs_<rid>.json fails closed exit 3"

# Exact arbitrary-precision integer margin parity with watch-wallclock-p90-11774.sh (bound=200, p90=300, margin=0.49999999999999999999999999999 -> BREACH)
d_t13_hp="$(make_case_dir t13_hp)"
assert_fixture_dir "$d_t13_hp"
python3 - "$d_t13_hp" <<'PY'
import json, os, sys
from datetime import datetime, timezone, timedelta
d = sys.argv[1]
t0 = datetime(2026, 12, 17, 8, 0, 0, tzinfo=timezone.utc)
iso = lambda s: (t0 + timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%SZ")
sha = "f" * 40
open(os.path.join(d, "req.txt"), "w").write("hp-chk\n")
open(os.path.join(d, "bounds.tsv"), "w").write("hp-chk\t200\t200\t0.4" + ("9" * 28) + "\n")
json.dump({"workflow_runs": [{"id": 7001, "check_suite_id": 7001, "head_sha": sha, "created_at": iso(0), "run_started_at": iso(1), "run_attempt": 1}]}, open(os.path.join(d, "runs_pull_request.json"), "w"))
json.dump({"workflow_runs": []}, open(os.path.join(d, "runs_merge_group.json"), "w"))
json.dump({"check_runs": [{"id": 1, "name": "hp-chk", "conclusion": "success", "started_at": iso(10), "completed_at": iso(300), "check_suite": {"id": 7001}, "details_url": "https://github.com/jikig-ai/soleur/actions/runs/7001/job/71001"}]}, open(os.path.join(d, f"checks_{sha}.json"), "w"))
json.dump({"jobs": [{"id": 71001, "name": "hp-chk", "conclusion": "success", "runner_id": 1, "run_attempt": 1, "created_at": iso(5), "started_at": iso(10), "completed_at": iso(300)}]}, open(os.path.join(d, "jobs_7001.json"), "w"))
PY
run_sut "$d_t13/hp" env DECOMP_REQUIRED="$d_t13_hp/req.txt" DECOMP_BOUNDS="$d_t13_hp/bounds.tsv" \
  bash "$SUT" --fixture "$d_t13_hp" --format tsv
assert_eq "0" "$(cat "$d_t13/hp.rc")" "T13: 29-digit margin runs cleanly"
assert_eq "BREACH" "$(tsv_field "$d_t13/hp.out" hp-chk pull_request status)" "T13: arbitrary-precision integer margin matches watch-wallclock-p90-11774.sh (BREACH)"

# ── T14: CLI validation, empty --fixture/--save-fetch refusal, 64-bit wraparound & octal normalization ──
echo "=== T14: CLI validation, empty-arg refusal, wraparound & octal normalization ==="
d_t14="$(make_case_dir t14)"
assert_fixture_dir "$d_t14"
printf '{"workflow_runs":[]}\n' >"$d_t14/runs_pull_request.json"
printf '{"workflow_runs":[]}\n' >"$d_t14/runs_merge_group.json"
printf 'chk-1\n' >"$d_t14/req.txt"
printf 'chk-1\t100\t100\t0.30\n' >"$d_t14/bounds.tsv"

for bad_args in "--sample 2bad" "--sample 0" "--sample 101" "--sample 18446744073709551621" "--repo ../evil" "--format bogus" "--unknown-flag"; do
  # shellcheck disable=SC2086
  run_sut "$d_t14/cli" env -u GITHUB_ACTIONS GH_LOG="$d_t10/gh-xtrace.log" PATH="$d_t10/bin:$PATH" bash "$SUT" $bad_args
  assert_eq "2" "$(cat "$d_t14/cli.rc")" "T14: invalid CLI ($bad_args) exits 2"
done
# Empty --fixture "" and --save-fetch "" refuse exit 2 with 0 gh calls (never fall back to live mode)
: >"$d_t14/gh_empty_fx.log"
run_sut "$d_t14/empty_fx" env -u GITHUB_ACTIONS GH_LOG="$d_t14/gh_empty_fx.log" PATH="$d_t10/bin:$PATH" bash "$SUT" --fixture ""
assert_eq "2" "$(cat "$d_t14/empty_fx.rc")" "T14: --fixture '' exits 2 (no live fallback)"
assert_eq "0" "$(wc -l <"$d_t14/gh_empty_fx.log" | tr -d ' ')" "T14: --fixture '' makes 0 gh calls"

run_sut "$d_t14/empty_sf" env -u GITHUB_ACTIONS GH_LOG="$d_t14/gh_empty_fx.log" PATH="$d_t10/bin:$PATH" bash "$SUT" --save-fetch ""
assert_eq "2" "$(cat "$d_t14/empty_sf.rc")" "T14: --save-fetch '' exits 2"

run_sut "$d_t14/both_fx_sf" bash "$SUT" --fixture "$d_t14" --save-fetch "$d_t14/out_dir"
assert_eq "2" "$(cat "$d_t14/both_fx_sf.rc")" "T14: --fixture + --save-fetch together exits 2"

run_sut "$d_t14/octal" env DECOMP_REQUIRED="$d_t14/req.txt" DECOMP_BOUNDS="$d_t14/bounds.tsv" DECOMP_RETRY_SLEEP=08 \
  bash "$SUT" --fixture "$d_t14" --sample 08 --format tsv
assert_eq "0" "$(cat "$d_t14/octal.rc")" "T14: --sample 08 and DECOMP_RETRY_SLEEP=08 normalize cleanly without octal error"
assert_contains "$(cat "$d_t14/octal.out")" "# SAMPLE_REQUESTED=8" "T14: --sample 08 prints SAMPLE_REQUESTED=8"

if [[ "$((PASS + FAIL))" -lt 204 ]]; then
  printf '[FATAL] anti-vacuity assertion floor tripped: ran=%d < floor=204\n' "$((PASS + FAIL))" >&2
  exit 2
fi
finish || exit 1
