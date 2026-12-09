#!/usr/bin/env bash
# Guard 2 (#13706): exit-code and output harness for the follow-through probe
# scripts/followthroughs/live-verify-runner-pin-13706.sh.
#
# PROPERTY. The probe exits 0 only when a COMPLETED workflow_run release has a job named exactly
# `live-verify`, labelled exactly ["ubuntu-24.04"], whose harness step log carries `RESULT: PASS`
# as the LAST timestamp-anchored `RESULT: ` line. Every other case exits 2: `NO-PASS: pinned=<n>
# ran=<k> runs=<m>` on stdout, plus a `TRANSIENT:` stderr line for each read that failed. It never
# exits 1, not even on an unbound variable.
#
# HOW. A strict stub `gh` answers exactly the argument vectors the probe is specified to send,
# from per-row fixture files, and records every call. Any other vector exits 64 and is written
# to `gh.refused`; every row asserts that file is empty, so a dropped or altered flag reddens the
# suite. Fixtures are synthesized (cq-test-fixtures-synthesized-only), shaped like real per-step
# logs: a UTF-8 BOM, CRLF line ends, timestamps, the colour-escaped echoed step source.
#
# HARNESS ROWS. H7 is a must-PASS log with trailing text after `RESULT: PASS`. H8 proves G2 tests
# the label filter: G2's fixture with the job relabelled to ubuntu-24.04 must flip to exit 0, so the
# stub does return the unpinned job and the label is the only thing keeping G2 at 2. H9 is the
# anti-vacuity floor below. W1/W2 tie the probe's selectors to the workflow they stand for: the
# job key, its `runs-on` and the name of its `id: harness` step are READ from
# web-platform-release.yml, and a copy of that workflow moved to ubuntu-22.04 must not match.
#
# Run: bash scripts/followthroughs/live-verify-runner-pin-13706.test.sh

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$HERE" in
  "" | / | // | /.) printf 'FATAL: suite dir resolved to %q\n' "$HERE" >&2; exit 2 ;;
  /*) : ;;
  *) printf 'FATAL: suite dir %q is relative\n' "$HERE" >&2; exit 2 ;;
esac
PROBE="$HERE/live-verify-runner-pin-13706.sh"
command -v jq >/dev/null 2>&1 || { printf 'FATAL: jq is required\n' >&2; exit 2; }

passes=0
fails=0
cases=0
FAILURES=()
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf '[FAIL] %s\n' "$1"; }
check() { # check <description> <command...>: one case, counted at the call site
  cases=$((cases + 1))
  if "${@:2}"; then pass "$1"; else fail "$1"; fi
}

# Instrument self-test: both helpers must move their counters before any verdict is trusted.
check "instrument self-test: pass() moves its counter" true
( check "instrument self-test: fail() moves its counter" false >/dev/null; [[ "$fails" -eq 1 && "$cases" -eq 2 ]] ) || {
  printf 'FATAL: fail() or check() is inert; no verdict below could be trusted\n'; exit 2; }
[[ "$passes" -eq 1 && "$cases" -eq 1 ]] || { printf 'FATAL: pass() or check() is inert\n'; exit 2; }

check "the probe exists" test -f "$PROBE"

# The canonical fixture-dir assertion (byte-equal to plugins/soleur/test/test-helpers.sh; fixture-dir-operand-assert
# pins the copies): every fixture write below goes through an operand it has refused to accept as relative.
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

WORK="$(mktemp -d "$TMPDIR/lvpin-suite.XXXXXXXX")" || { printf 'FATAL: mktemp -d failed\n' >&2; exit 2; }
case "$WORK" in /*/*) : ;; *) printf 'FATAL: scratch dir %q is not absolute\n' "$WORK" >&2; exit 2 ;; esac
# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# ── The strict stub gh ──────────────────────────────────────────────────────────────────────
assert_fixture_dir "$WORK"
STUBBIN="$WORK/bin"
assert_fixture_dir "$STUBBIN"
mkdir -p -- "$STUBBIN"
cat >"$STUBBIN/gh" <<'STUB'
#!/usr/bin/env bash
# Fixture dir: $LVPIN_FX. Answers only the vectors the probe is specified to send.
fx="${LVPIN_FX:-}"
[[ -n "$fx" && -d "$fx" ]] || exit 64
printf '%s\n' "$*" >>"$fx/gh.calls"
refuse() { printf '%s\n' "$*" >>"$fx/gh.refused"; exit 64; }
answer() { # answer <fixture stem>: an .rc file makes the call fail with that code
  if [[ -f "$fx/$1.rc" ]]; then
    [[ -f "$fx/$1.err" ]] && cat "$fx/$1.err" >&2
    exit "$(cat "$fx/$1.rc")"
  fi
  [[ -f "$fx/$1" ]] || refuse "no fixture $1 for: $*"
  cat "$fx/$1"
}
if [[ "$*" == "run list --repo jikig-ai/soleur --workflow web-platform-release.yml --event workflow_run --limit 100 --json databaseId,status" ]]; then
  answer runs.json
elif [[ "$#" -eq 2 && "$1" == api && "$2" =~ ^repos/jikig-ai/soleur/actions/runs/([0-9]+)/jobs\?per_page=100$ ]]; then
  answer "jobs-${BASH_REMATCH[1]}.json"
elif [[ "$#" -eq 3 && "$1" == api && "$2" == --allow-escape-sequences \
        && "$3" =~ ^repos/jikig-ai/soleur/actions/jobs/([0-9]+)/steps/([0-9]+)/logs$ ]]; then
  answer "log-${BASH_REMATCH[1]}-${BASH_REMATCH[2]}.txt"
else
  refuse "$*"
fi
STUB
chmod +x "$STUBBIN/gh"

# The workflow the probe's selectors stand for. W1 below reads them from it; the fixtures use what it read.
WF="$HERE/../../.github/workflows/web-platform-release.yml"
wf_selectors() { # wf_selectors <workflow file> -> "<runs-on>\n<harness step name>", or nothing
  python3 - "$1" <<'PY' 2>/dev/null
import sys, yaml
job = (yaml.safe_load(open(sys.argv[1])) or {}).get("jobs", {}).get("live-verify") or {}
steps = [s for s in job.get("steps") or [] if isinstance(s, dict) and s.get("id") == "harness"]
if isinstance(job.get("runs-on"), str) and len(steps) == 1 and isinstance(steps[0].get("name"), str):
    print(job["runs-on"]); print(steps[0]["name"])
PY
}
not() { ! "$@"; }
probe_matches_wf() { # probe_matches_wf <workflow file>: the probe's JOB, LABEL and STEP are the workflow's
  local sel label step
  sel="$(wf_selectors "$1")"
  label="$(printf '%s\n' "$sel" | sed -n 1p)"
  step="$(printf '%s\n' "$sel" | sed -n 2p)"
  [[ -n "$label" && -n "$step" ]] || return 1
  grep -qxF "JOB='live-verify'" "$PROBE" && grep -qxF "WF_FILE='web-platform-release.yml'" "$PROBE" \
    && grep -qxF "LABEL='$label'" "$PROBE" && grep -qxF "STEP='$step'" "$PROBE"
}

# ── Fixture builders ────────────────────────────────────────────────────────────────────────
HSTEP="$(wf_selectors "$WF" | sed -n 2p)"
[[ -n "$HSTEP" ]] || { printf 'FATAL: could not read the harness step name from %s\n' "$WF" >&2; exit 2; }
ISTEP='Install Playwright chromium (+ OS deps)'
ESC=$'\x1b'
BOM=$'\xef\xbb\xbf'
TS='2026-12-09T10:00:05.1234567Z'

new_fx() { # new_fx <row id> -> prints the fixture dir
  local d="$WORK/$1"
  case "$d" in "$WORK"/?*) : ;; *) printf 'FATAL: bad fixture dir %q\n' "$d" >&2; exit 2 ;; esac
  mkdir -p -- "$d" && : >"$d/gh.calls" && printf '%s\n' "$d"
}
runs_json() { # runs_json <dir> <id:status>...
  local d="$1" first=1 pair
  assert_fixture_dir "$d"
  shift
  {
    printf '['
    for pair in "$@"; do
      [[ "$first" == 1 ]] || printf ','
      first=0
      printf '{"databaseId":%s,"status":"%s"}' "${pair%%:*}" "${pair#*:}"
    done
    printf ']\n'
  } >"$d/runs.json"
}
job() { # job <job id> <name> <label> <install conclusion> <harness conclusion> -> one job object
  jq -cn --argjson id "$1" --arg name "$2" --arg label "$3" --arg ic "$4" --arg hc "$5" \
    --arg is "$ISTEP" --arg hs "$HSTEP" '
    {id: $id, name: $name, labels: [$label], conclusion: "success", steps: [
      {name: "Set up job", number: 1, conclusion: "success"},
      {name: $is, number: 7, conclusion: $ic},
      {name: $hs, number: 9, conclusion: $hc},
      {name: "Emit result to Sentry + compute block signal", number: 10, conclusion: "success"}]}'
}
jobs_json() { # jobs_json <dir> <run id> <job object>... (total_count = number of jobs)
  local d="$1" run="$2"
  assert_fixture_dir "$d"
  shift 2
  printf '%s\n' "$@" | jq -cs '{total_count: length, jobs: .}' >"$d/jobs-$run.json"
}
step_log() { # step_log <dir> <job id> <result line, or - for none>...: a harness step log with echoed source
  local d="$1" j="$2" r
  assert_fixture_dir "$d"
  shift 2
  {
    printf '%s%s ##[group]Run set +e\r\n' "$BOM" "$TS"
    printf '%s %s[36;1mset +e%s[0m\r\n' "$TS" "$ESC" "$ESC"
    printf '%s %s[36;1mRESULT_LINE=$(grep -E '"'"'^RESULT: '"'"' /tmp/live-verify.out | tail -1)%s[0m\r\n' "$TS" "$ESC" "$ESC"
    printf '%s %s[36;1m  RESULT_LINE="RESULT: CANT-RUN:no-result-line:exit=${rc}"%s[0m\r\n' "$TS" "$ESC" "$ESC"
    printf '%s shell: /usr/bin/bash -e {0}\r\n%s ##[endgroup]\r\n' "$TS" "$TS"
    printf '%s live-verify: signing in as the synthetic principal\r\n' "$TS"
    for r in "$@"; do
      [[ "$r" == - ]] || printf '%s %s\r\n' "$TS" "$r"
    done
  } >"$d/log-$j-9.txt"
}

# ── Row runner ──────────────────────────────────────────────────────────────────────────────
# probe_row <id> <fixture dir> <want rc> <stdout ERE or -> <stderr ERE, - (must be empty) or *> [probe path]
# PROBE_ENV holds extra NAME=value words for the probe's environment (GH_TOKEN is set unless a row
# overrides it with an empty value).
PROBE_ENV=()
probe_row() {
  local id="$1" d="$2" want="$3" out_re="$4" err_re="$5" probe="${6:-$PROBE}" rc=0
  assert_fixture_dir "$d"
  env LVPIN_FX="$d" LVPIN_RETRY_SLEEP=0 GH_TOKEN=stub-token PATH="$STUBBIN:$PATH" "${PROBE_ENV[@]}" \
    bash "$probe" >"$d/stdout" 2>"$d/stderr" </dev/null || rc=$?
  check "$id: exit $want (got $rc)" test "$rc" = "$want"
  check "$id: the stub refused no call" bash -c '! [[ -s "$1" ]]' _ "$d/gh.refused"
  if [[ "$out_re" != - ]]; then
    check "$id: stdout matches /$out_re/" grep -qE -- "$out_re" "$d/stdout"
  fi
  case "$err_re" in
    -) check "$id: stderr is empty" bash -c '! [[ -s "$1" ]]' _ "$d/stderr" ;;
    '*') : ;;
    *) check "$id: stderr matches /$err_re/" grep -qE -- "$err_re" "$d/stderr" ;;
  esac
}

echo "=== G1: one pinned job, a real RESULT: PASS ==="
d="$(new_fx G1)"
assert_fixture_dir "$d"
runs_json "$d" 101:completed
jobs_json "$d" 101 "$(job 9001 live-verify ubuntu-24.04 success success)"
step_log "$d" 9001 'RESULT: PASS'
probe_row G1 "$d" 0 "^$TS RESULT: PASS\$" -

echo "=== G2: a real PASS on ubuntu-latest, nothing pinned ==="
G2="$(new_fx G2)"
assert_fixture_dir "$G2"
runs_json "$G2" 102:completed
jobs_json "$G2" 102 "$(job 9002 live-verify ubuntu-latest success success)"
step_log "$G2" 9002 'RESULT: PASS'
probe_row G2 "$G2" 2 '^NO-PASS: pinned=0 ran=0 runs=1$' -

echo "=== G3: newest pinned harness skipped, an older pinned PASS ==="
d="$(new_fx G3)"
assert_fixture_dir "$d"
runs_json "$d" 302:completed 301:completed
jobs_json "$d" 302 "$(job 9032 live-verify ubuntu-24.04 skipped skipped)"
jobs_json "$d" 301 "$(job 9031 live-verify ubuntu-24.04 success success)"
step_log "$d" 9031 'RESULT: PASS'
probe_row G3 "$d" 0 'RESULT: PASS' -
check "G3: no step-log fetch for the skipped job" bash -c '! grep -q "actions/jobs/9032/" "$1"' _ "$d/gh.calls"

echo "=== G5: only a pinned job whose install failed ==="
d="$(new_fx G5)"
assert_fixture_dir "$d"
runs_json "$d" 501:completed
jobs_json "$d" 501 "$(job 9051 live-verify ubuntu-24.04 failure skipped)"
probe_row G5 "$d" 2 '^NO-PASS: pinned=1 ran=0 runs=1$' -

echo "=== G6: pinned job, RESULT: FAIL ==="
d="$(new_fx G6)"
assert_fixture_dir "$d"
runs_json "$d" 601:completed
jobs_json "$d" 601 "$(job 9061 live-verify ubuntu-24.04 success success)"
step_log "$d" 9061 'RESULT: FAIL:rail-missing-row'
probe_row G6 "$d" 2 '^NO-PASS: pinned=1 ran=1 runs=1$' -

echo "=== G7: gh run list fails ==="
d="$(new_fx G7)"
assert_fixture_dir "$d"
printf '1\n' >"$d/runs.json.rc"
probe_row G7 "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=0$' '^TRANSIENT: gh run list failed \(rc=1\)$'
check "G7: the listing was retried once" test "$(grep -c '^run list' "$d/gh.calls")" = 2

echo "=== G8: only echoed source plus a real CANT-RUN ==="
d="$(new_fx G8)"
assert_fixture_dir "$d"
runs_json "$d" 801:completed
jobs_json "$d" 801 "$(job 9081 live-verify ubuntu-24.04 success success)"
step_log "$d" 9081 'RESULT: CANT-RUN:browser-launch:Error'
# The emit step's case arm, echoed colour-escaped and plain-indented, and two lines whose
# `RESULT: PASS` follows other text: none of them may count, nor end the verdict.
printf '%s %s[36;1m  "RESULT: PASS"*) RESULT="PASS"; LEVEL="info" ;;%s[0m\r\n%s   "RESULT: PASS"*) RESULT="PASS" ;;\r\n' \
  "$TS" "$ESC" "$ESC" "$TS" >>"$d/log-9081-9.txt"
printf '%s # exit=0 RESULT: PASS\r\n%s x=0 RESULT: PASS\r\n' "$TS" "$TS" >>"$d/log-9081-9.txt"
probe_row G8 "$d" 2 '^NO-PASS: pinned=1 ran=1 runs=1$' -

echo "=== G9: a pinned job named live-verify-extra ==="
d="$(new_fx G9)"
assert_fixture_dir "$d"
runs_json "$d" 901:completed
jobs_json "$d" 901 "$(job 9091 live-verify-extra ubuntu-24.04 success success)"
step_log "$d" 9091 'RESULT: PASS'
probe_row G9 "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=1$' -

echo "=== G10: the only pinned job's step-log fetch fails with an HTTP status ==="
d="$(new_fx G10)"
assert_fixture_dir "$d"
runs_json "$d" 1001:completed
jobs_json "$d" 1001 "$(job 9101 live-verify ubuntu-24.04 success success)"
printf '1\n' >"$d/log-9101-9.txt.rc"
printf 'gh: Not Found (HTTP 404) secret-free text that must not be echoed\n' >"$d/log-9101-9.txt.err"
probe_row G10 "$d" 2 '^NO-PASS: pinned=1 ran=1 runs=1$' '^TRANSIENT: step log fetch failed for job 9101 \(rc=1 HTTP 404\)$'
check "G10: no free text from gh's stderr reached the output" bash -c '! grep -q "must not be echoed" "$1" "$2"' _ "$d/stdout" "$d/stderr"

echo "=== G11: a truncated jobs payload ==="
d="$(new_fx G11)"
assert_fixture_dir "$d"
runs_json "$d" 1101:completed
mapfile -t many < <(for i in $(seq 1 100); do job "$((20000 + i))" "other-$i" ubuntu-latest success success; done)
jobs_json "$d" 1101 "${many[@]}"
jq -c '.total_count = 120' "$d/jobs-1101.json" >"$d/j.tmp" && mv -f -- "$d/j.tmp" "$d/jobs-1101.json"
probe_row G11 "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=1$' '^TRANSIENT: jobs listing for run 1101 is unreadable or truncated$'

echo "=== G12: newest pinned log fetch fails, an older pinned PASS ==="
d="$(new_fx G12)"
assert_fixture_dir "$d"
runs_json "$d" 1202:completed 1201:completed
jobs_json "$d" 1202 "$(job 9122 live-verify ubuntu-24.04 success success)"
jobs_json "$d" 1201 "$(job 9121 live-verify ubuntu-24.04 success success)"
printf '1\n' >"$d/log-9122-9.txt.rc"
step_log "$d" 9121 'RESULT: PASS'
probe_row G12 "$d" 0 'RESULT: PASS' '^TRANSIENT: step log fetch failed for job 9122 \(rc=1\)$'

echo "=== G13a: a jobs reply of {\"message\":\"Not Found\"} ==="
d="$(new_fx G13a)"
assert_fixture_dir "$d"
runs_json "$d" 1301:completed
printf '{"message":"Not Found"}\n' >"$d/jobs-1301.json"
probe_row G13a "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=1$' '^TRANSIENT: jobs listing for run 1301'

echo "=== G13b: a run listing that is not JSON ==="
d="$(new_fx G13b)"
assert_fixture_dir "$d"
printf 'Not Found\n' >"$d/runs.json"
probe_row G13b "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=0$' '^TRANSIENT: gh run list returned an unreadable listing$'

echo "=== G14: an in_progress run whose pinned job already logs PASS ==="
d="$(new_fx G14)"
assert_fixture_dir "$d"
runs_json "$d" 1401:in_progress
jobs_json "$d" 1401 "$(job 9141 live-verify ubuntu-24.04 success success)"
step_log "$d" 9141 'RESULT: PASS'
probe_row G14 "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=0$' -
check "G14: the in-progress run's jobs were never read" bash -c '! grep -q "runs/1401/" "$1"' _ "$d/gh.calls"

echo "=== G15: a pinned job skipped as a whole (no steps), as when its deploy failed ==="
d="$(new_fx G15)"
assert_fixture_dir "$d"
runs_json "$d" 1501:completed
jobs_json "$d" 1501 "$(jq -cn '{id: 9151, name: "live-verify", labels: ["ubuntu-24.04"], conclusion: "skipped", steps: []}')"
probe_row G15 "$d" 2 '^NO-PASS: pinned=1 ran=0 runs=1$' -
check "G15: no step-log fetch for the skipped job" bash -c '! grep -q "actions/jobs/9151/" "$1"' _ "$d/gh.calls"

echo "=== G16: a pinned job that ran but has no step by the harness name (renamed) ==="
d="$(new_fx G16)"
assert_fixture_dir "$d"
runs_json "$d" 1601:completed
jobs_json "$d" 1601 "$(jq -cn '{id: 9161, name: "live-verify", labels: ["ubuntu-24.04"], conclusion: "success",
  steps: [{name: "Run the harness", number: 9, conclusion: "success"}]}')"
probe_row G16 "$d" 2 '^NO-PASS: pinned=1 ran=0 runs=1$' "^TRANSIENT: job 9161 has no step named 'Run live-verify harness"

echo "=== G17: PASS, then a later FAIL in the same log: the last RESULT line decides ==="
d="$(new_fx G17)"
assert_fixture_dir "$d"
runs_json "$d" 1701:completed
jobs_json "$d" 1701 "$(job 9171 live-verify ubuntu-24.04 success success)"
step_log "$d" 9171 'RESULT: PASS' 'RESULT: FAIL:rail-missing-row'
probe_row G17 "$d" 2 '^NO-PASS: pinned=1 ran=1 runs=1$' -

echo "=== G18: FAIL, then a later PASS in the same log ==="
d="$(new_fx G18)"
assert_fixture_dir "$d"
runs_json "$d" 1801:completed
jobs_json "$d" 1801 "$(job 9181 live-verify ubuntu-24.04 success success)"
step_log "$d" 9181 'RESULT: FAIL:rail-missing-row' 'RESULT: PASS'
probe_row G18 "$d" 0 "^$TS RESULT: PASS\$" -

echo "=== G19: a NUL byte in the log does not hide a real PASS ==="
d="$(new_fx G19)"
assert_fixture_dir "$d"
runs_json "$d" 1901:completed
jobs_json "$d" 1901 "$(job 9191 live-verify ubuntu-24.04 success success)"
step_log "$d" 9191 'RESULT: PASS'
printf '%s stray\0byte\r\n' "$TS" >"$d/nul.tmp" && cat "$d/nul.tmp" "$d/log-9191-9.txt" >"$d/l.tmp" \
  && mv -f -- "$d/l.tmp" "$d/log-9191-9.txt"
check "G19: the fixture holds a NUL byte" bash -c 'tr -d "\0" <"$1" | cmp -s - "$1"; [[ $? -ne 0 ]]' _ "$d/log-9191-9.txt"
probe_row G19 "$d" 0 'RESULT: PASS' -

echo "=== G20: the pin boundary stops the walk ==="
d="$(new_fx G20)"
assert_fixture_dir "$d"
runs_json "$d" 2003:completed 2002:completed 2001:completed
jobs_json "$d" 2003 "$(job 9203 live-verify ubuntu-24.04 skipped skipped)"
jobs_json "$d" 2002 "$(job 9202 live-verify ubuntu-latest success success)"
jobs_json "$d" 2001 "$(job 9201 live-verify ubuntu-24.04 success success)"
step_log "$d" 9201 'RESULT: PASS'
probe_row G20 "$d" 2 '^NO-PASS: pinned=1 ran=0 runs=2$' -
check "G20: no run older than the boundary was read" bash -c '! grep -q "runs/2001/" "$1"' _ "$d/gh.calls"

echo "=== G21: a pinned job skipped as a whole with empty labels is not a boundary ==="
d="$(new_fx G21)"
assert_fixture_dir "$d"
runs_json "$d" 2102:completed 2101:completed
jobs_json "$d" 2102 "$(jq -cn '{id: 9212, name: "live-verify", labels: [], conclusion: "skipped", steps: []}')"
jobs_json "$d" 2101 "$(job 9211 live-verify ubuntu-24.04 success success)"
step_log "$d" 9211 'RESULT: PASS'
probe_row G21 "$d" 0 'RESULT: PASS' -

echo "=== G22: a pinned job that was not skipped but ran no steps ==="
d="$(new_fx G22)"
assert_fixture_dir "$d"
runs_json "$d" 2201:completed
jobs_json "$d" 2201 "$(jq -cn '{id: 9221, name: "live-verify", labels: ["ubuntu-24.04"], conclusion: "cancelled", steps: []}')"
probe_row G22 "$d" 2 '^NO-PASS: pinned=1 ran=0 runs=1$' '^TRANSIENT: job 9221 ran no steps \(job conclusion: cancelled\)$'

echo "=== G23: the time budget is spent before the first run ==="
d="$(new_fx G23)"
assert_fixture_dir "$d"
runs_json "$d" 2301:completed
jobs_json "$d" 2301 "$(job 9231 live-verify ubuntu-24.04 success success)"
step_log "$d" 9231 'RESULT: PASS'
PROBE_ENV=(LVPIN_BUDGET_SECS=0)
probe_row G23 "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=0$' '^TRANSIENT: time budget of 0s spent after 0 run\(s\)$'
PROBE_ENV=()

echo "=== G24: GH_TOKEN unset ==="
d="$(new_fx G24)"
assert_fixture_dir "$d"
PROBE_ENV=(GH_TOKEN=)
probe_row G24 "$d" 2 '^NO-PASS: pinned=0 ran=0 runs=0$' '^TRANSIENT: GH_TOKEN is unset$'
PROBE_ENV=()
check "G24: gh was never called" bash -c '! [[ -s "$1" ]]' _ "$d/gh.calls"

echo "=== G25: an unbound variable exits 2, never 1, before and after the scratch dir exists ==="
for where in early late; do
  UNBOUND="$WORK/probe-unbound-$where.sh"
  assert_fixture_dir "$UNBOUND"
  if [[ "$where" == early ]]; then
    sed 's/^LIMIT=100$/LIMIT=100; : "$LVPIN_NO_SUCH_VARIABLE"/' "$PROBE" >"$UNBOUND"
  else
    sed '/^trap .rc=/a : "$LVPIN_NO_SUCH_VARIABLE"' "$PROBE" >"$UNBOUND"
  fi
  check "G25-$where: the unbound reference landed" grep -qF 'LVPIN_NO_SUCH_VARIABLE' "$UNBOUND"
  d="$(new_fx "G25-$where")"
  assert_fixture_dir "$d"
  probe_row "G25-$where" "$d" 2 - 'LVPIN_NO_SUCH_VARIABLE: unbound variable' "$UNBOUND"
done

echo "=== H7: must-PASS, trailing text after RESULT: PASS ==="
d="$(new_fx H7)"
assert_fixture_dir "$d"
runs_json "$d" 1701:completed
jobs_json "$d" 1701 "$(job 9171 live-verify ubuntu-24.04 success success)"
step_log "$d" 9171 'RESULT: PASS (rail row rendered in 2.1s)'
probe_row H7 "$d" 0 'RESULT: PASS \(rail row' -

echo "=== H8: G2's fixture relabelled to the pin ==="
d="$(new_fx H8)"
assert_fixture_dir "$d"
cp -- "$G2"/runs.json "$G2"/log-9002-9.txt "$d/"
jq -c '.jobs[].labels = ["ubuntu-24.04"]' "$G2/jobs-102.json" >"$d/jobs-102.json"
probe_row H8 "$d" 0 'RESULT: PASS' -

echo "=== W1/W2: the probe's selectors are the workflow's ==="
check "W1: the probe's job, label and harness step equal web-platform-release.yml's" probe_matches_wf "$WF"
WF22="$WORK/wf-moved-to-22.04.yml"
assert_fixture_dir "$WF22"
python3 - "$WF" "$WF22" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["jobs"]["live-verify"]["runs-on"] = "ubuntu-22.04"
yaml.safe_dump(d, open(sys.argv[2], "w"))
PY
check "W2: the 22.04 edit landed" test "$(wf_selectors "$WF22" | sed -n 1p)" = ubuntu-22.04
check "W2: a workflow moved to ubuntu-22.04 no longer matches the probe" not probe_matches_wf "$WF22"

echo "=== Static: no exit-1 path, no banned word-expansion ==="
check "the probe has no 'exit 1'" bash -c '! grep -nE "\bexit 1\b" "$1"' _ "$PROBE"
check "the probe has no \${VAR:?} gate" bash -c '! grep -nE "\\$\\{[A-Za-z_]+:?\\?" "$1"' _ "$PROBE"

echo ""
SELFTEST_PASSES=1
REAL=$((passes - SELFTEST_PASSES))
MIN_ASSERTIONS=127
if [[ "$cases" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'anti-vacuity floor tripped: only %s case(s) ran, expected at least %s\n' "$cases" "$MIN_ASSERTIONS"
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'ACCOUNTING: %s passed + %s failed != %s cases; a verdict was dropped\n' "$passes" "$fails" "$cases"
  exit 1
fi
printf '=== %s passed (%s real), %s failed, %s cases ===\n' "$passes" "$REAL" "$fails" "$cases"
if (( fails > 0 )); then
  printf 'FAILED: %s\n' "${FAILURES[@]}"
  exit 1
fi
exit 0
