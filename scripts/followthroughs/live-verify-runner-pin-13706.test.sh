#!/usr/bin/env bash
# Guard 2 (#13706): exit-code and output harness for the follow-through probe
# scripts/followthroughs/live-verify-runner-pin-13706.sh.
#
# PROPERTY. The probe exits 0 only when a COMPLETED workflow_run release has a job named exactly
# `live-verify`, labelled exactly ["ubuntu-24.04"], whose harness step log carries `RESULT: PASS`
# right after the timestamp. Every other case exits 2: `NO-PASS: pinned=<n> runs=<m>` on stdout,
# plus a `TRANSIENT:` stderr line for each read that failed. It never exits 1.
#
# HOW. A strict stub `gh` answers exactly the argument vectors the probe is specified to send,
# from per-row fixture files, and records every call. Any other vector exits 64 and is written
# to `gh.refused`; every row asserts that file is empty, so a dropped or altered flag reddens the
# suite. Fixtures are synthesized (cq-test-fixtures-synthesized-only), shaped like real per-step
# logs: a UTF-8 BOM, CRLF line ends, timestamps, the colour-escaped echoed step source.
#
# HARNESS ROWS. H7 is a must-PASS log with trailing text after `RESULT: PASS`. H8 proves G2 tests
# the label filter: (a) G2's fixture against a probe copy whose label predicate is neutered must
# flip to exit 0, and (b) G2's fixture with the job relabelled to ubuntu-24.04 must flip to exit 0,
# so the stub does return the unpinned job and the label is the only thing keeping G2 at 2. H9 is
# the anti-vacuity floor below.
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
  if [[ -f "$fx/$1.rc" ]]; then exit "$(cat "$fx/$1.rc")"; fi
  [[ -f "$fx/$1" ]] || refuse "no fixture $1 for: $*"
  if [[ "$1" == jobs-* && -f "$fx/drop-labels" ]]; then jq -c 'del(.jobs[].labels)' "$fx/$1"; exit 0; fi
  cat "$fx/$1"
}
if [[ "$*" == "run list --repo jikig-ai/soleur --workflow web-platform-release.yml --event workflow_run --limit 100 --json databaseId,status,createdAt" ]]; then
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

# ── Fixture builders ────────────────────────────────────────────────────────────────────────
HSTEP='Run live-verify harness (verdict enforced by the Enforce step)'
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
      printf '{"databaseId":%s,"status":"%s","createdAt":"2026-12-09T09:00:00Z"}' "${pair%%:*}" "${pair#*:}"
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
step_log() { # step_log <dir> <job id> <result line, or - for none>: a harness step log with echoed source
  local d="$1" j="$2" r="$3"
  assert_fixture_dir "$d"
  {
    printf '%s%s ##[group]Run set +e\r\n' "$BOM" "$TS"
    printf '%s %s[36;1mset +e%s[0m\r\n' "$TS" "$ESC" "$ESC"
    printf '%s %s[36;1mRESULT_LINE=$(grep -E '"'"'^RESULT: '"'"' /tmp/live-verify.out | tail -1)%s[0m\r\n' "$TS" "$ESC" "$ESC"
    printf '%s %s[36;1m  RESULT_LINE="RESULT: CANT-RUN:no-result-line:exit=${rc}"%s[0m\r\n' "$TS" "$ESC" "$ESC"
    printf '%s shell: /usr/bin/bash -e {0}\r\n%s ##[endgroup]\r\n' "$TS" "$TS"
    printf '%s live-verify: signing in as the synthetic principal\r\n' "$TS"
    [[ "$r" == - ]] || printf '%s %s\r\n' "$TS" "$r"
  } >"$d/log-$j-9.txt"
}

# ── Row runner ──────────────────────────────────────────────────────────────────────────────
# probe_row <id> <fixture dir> <want rc> <stdout ERE or -> <stderr ERE, - (must be empty) or *> [probe path]
probe_row() {
  local id="$1" d="$2" want="$3" out_re="$4" err_re="$5" probe="${6:-$PROBE}" rc=0
  assert_fixture_dir "$d"
  LVPIN_FX="$d" LVPIN_RETRY_SLEEP=0 PATH="$STUBBIN:$PATH" \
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
  check "$id: never exit 1" test "$rc" != 1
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
probe_row G2 "$G2" 2 '^NO-PASS: pinned=0 runs=1$' -

echo "=== G3: newest pinned harness skipped, an older pinned PASS ==="
d="$(new_fx G3)"
assert_fixture_dir "$d"
runs_json "$d" 302:completed 301:completed
jobs_json "$d" 302 "$(job 9032 live-verify ubuntu-24.04 skipped skipped)"
jobs_json "$d" 301 "$(job 9031 live-verify ubuntu-24.04 success success)"
step_log "$d" 9031 'RESULT: PASS'
probe_row G3 "$d" 0 'RESULT: PASS' -
check "G3: no step-log fetch for the skipped job" bash -c '! grep -q "actions/jobs/9032/" "$1"' _ "$d/gh.calls"

echo "=== G4: newest pinned job failed its install, an older pinned PASS ==="
d="$(new_fx G4)"
assert_fixture_dir "$d"
runs_json "$d" 402:completed 401:completed
jobs_json "$d" 402 "$(job 9042 live-verify ubuntu-24.04 failure skipped)"
jobs_json "$d" 401 "$(job 9041 live-verify ubuntu-24.04 success success)"
step_log "$d" 9041 'RESULT: PASS'
probe_row G4 "$d" 0 'RESULT: PASS' -

echo "=== G5: only a pinned job whose install failed ==="
d="$(new_fx G5)"
assert_fixture_dir "$d"
runs_json "$d" 501:completed
jobs_json "$d" 501 "$(job 9051 live-verify ubuntu-24.04 failure skipped)"
probe_row G5 "$d" 2 '^NO-PASS: pinned=1 runs=1$' -

echo "=== G6: pinned job, RESULT: FAIL ==="
d="$(new_fx G6)"
assert_fixture_dir "$d"
runs_json "$d" 601:completed
jobs_json "$d" 601 "$(job 9061 live-verify ubuntu-24.04 success success)"
step_log "$d" 9061 'RESULT: FAIL:rail-missing-row'
probe_row G6 "$d" 2 '^NO-PASS: pinned=1 runs=1$' -

echo "=== G7: gh run list fails ==="
d="$(new_fx G7)"
assert_fixture_dir "$d"
printf '1\n' >"$d/runs.json.rc"
probe_row G7 "$d" 2 '^NO-PASS: pinned=0 runs=0$' '^TRANSIENT: gh run list failed$'
check "G7: the listing was retried once" test "$(grep -c '^run list' "$d/gh.calls")" = 2

echo "=== G8: only echoed source plus a real CANT-RUN ==="
d="$(new_fx G8)"
assert_fixture_dir "$d"
runs_json "$d" 801:completed
jobs_json "$d" 801 "$(job 9081 live-verify ubuntu-24.04 success success)"
step_log "$d" 9081 'RESULT: CANT-RUN:browser-launch:Error'
# The emit step's case arm, echoed both colour-escaped and plain-indented after the timestamp.
printf '%s %s[36;1m  "RESULT: PASS"*) RESULT="PASS"; LEVEL="info" ;;%s[0m\r\n%s   "RESULT: PASS"*) RESULT="PASS" ;;\r\n' \
  "$TS" "$ESC" "$ESC" "$TS" >>"$d/log-9081-9.txt"
probe_row G8 "$d" 2 '^NO-PASS: pinned=1 runs=1$' -

echo "=== G9: a pinned job named live-verify-extra ==="
d="$(new_fx G9)"
assert_fixture_dir "$d"
runs_json "$d" 901:completed
jobs_json "$d" 901 "$(job 9091 live-verify-extra ubuntu-24.04 success success)"
step_log "$d" 9091 'RESULT: PASS'
probe_row G9 "$d" 2 '^NO-PASS: pinned=0 runs=1$' -

echo "=== G10: the only pinned job's step-log fetch fails ==="
d="$(new_fx G10)"
assert_fixture_dir "$d"
runs_json "$d" 1001:completed
jobs_json "$d" 1001 "$(job 9101 live-verify ubuntu-24.04 success success)"
printf '1\n' >"$d/log-9101-9.txt.rc"
probe_row G10 "$d" 2 '^NO-PASS: pinned=1 runs=1$' '^TRANSIENT: step log fetch failed for job 9101$'

echo "=== G11: a truncated jobs payload ==="
d="$(new_fx G11)"
assert_fixture_dir "$d"
runs_json "$d" 1101:completed
mapfile -t many < <(for i in $(seq 1 100); do job "$((20000 + i))" "other-$i" ubuntu-latest success success; done)
jobs_json "$d" 1101 "${many[@]}"
jq -c '.total_count = 120' "$d/jobs-1101.json" >"$d/j.tmp" && mv -f -- "$d/j.tmp" "$d/jobs-1101.json"
probe_row G11 "$d" 2 '^NO-PASS: pinned=0 runs=1$' '^TRANSIENT: jobs listing for run 1101 is unreadable or truncated$'

echo "=== G12: newest pinned log fetch fails, an older pinned PASS ==="
d="$(new_fx G12)"
assert_fixture_dir "$d"
runs_json "$d" 1202:completed 1201:completed
jobs_json "$d" 1202 "$(job 9122 live-verify ubuntu-24.04 success success)"
jobs_json "$d" 1201 "$(job 9121 live-verify ubuntu-24.04 success success)"
printf '1\n' >"$d/log-9122-9.txt.rc"
step_log "$d" 9121 'RESULT: PASS'
probe_row G12 "$d" 0 'RESULT: PASS' '^TRANSIENT: step log fetch failed for job 9122$'

echo "=== G13a: a jobs reply of {\"message\":\"Not Found\"} ==="
d="$(new_fx G13a)"
assert_fixture_dir "$d"
runs_json "$d" 1301:completed
printf '{"message":"Not Found"}\n' >"$d/jobs-1301.json"
probe_row G13a "$d" 2 '^NO-PASS: pinned=0 runs=1$' '^TRANSIENT: jobs listing for run 1301'

echo "=== G13b: a run listing that is not JSON ==="
d="$(new_fx G13b)"
assert_fixture_dir "$d"
printf 'Not Found\n' >"$d/runs.json"
probe_row G13b "$d" 2 '^NO-PASS: pinned=0 runs=0$' '^TRANSIENT: gh run list returned an unreadable listing$'

echo "=== G14: an in_progress run whose pinned job already logs PASS ==="
d="$(new_fx G14)"
assert_fixture_dir "$d"
runs_json "$d" 1401:in_progress
jobs_json "$d" 1401 "$(job 9141 live-verify ubuntu-24.04 success success)"
step_log "$d" 9141 'RESULT: PASS'
probe_row G14 "$d" 2 '^NO-PASS: pinned=0 runs=0$' -
check "G14: the in-progress run's jobs were never read" bash -c '! grep -q "runs/1401/" "$1"' _ "$d/gh.calls"

echo "=== G15: a pinned job skipped as a whole (no steps), as when its deploy failed ==="
d="$(new_fx G15)"
assert_fixture_dir "$d"
runs_json "$d" 1501:completed
jobs_json "$d" 1501 "$(jq -cn '{id: 9151, name: "live-verify", labels: ["ubuntu-24.04"], conclusion: "skipped", steps: []}')"
probe_row G15 "$d" 2 '^NO-PASS: pinned=1 runs=1$' -
check "G15: no step-log fetch for the skipped job" bash -c '! grep -q "actions/jobs/9151/" "$1"' _ "$d/gh.calls"

echo "=== G16: a pinned job that ran but has no step by the harness name (renamed) ==="
d="$(new_fx G16)"
assert_fixture_dir "$d"
runs_json "$d" 1601:completed
jobs_json "$d" 1601 "$(jq -cn '{id: 9161, name: "live-verify", labels: ["ubuntu-24.04"], conclusion: "success",
  steps: [{name: "Run the harness", number: 9, conclusion: "success"}]}')"
probe_row G16 "$d" 2 '^NO-PASS: pinned=1 runs=1$' "^TRANSIENT: job 9161 has no step named 'Run live-verify harness"

echo "=== H7: must-PASS, trailing text after RESULT: PASS ==="
d="$(new_fx H7)"
assert_fixture_dir "$d"
runs_json "$d" 1701:completed
jobs_json "$d" 1701 "$(job 9171 live-verify ubuntu-24.04 success success)"
step_log "$d" 9171 'RESULT: PASS (rail row rendered in 2.1s)'
probe_row H7 "$d" 0 'RESULT: PASS \(rail row' -

echo "=== H8a: G2 against a probe whose label filter is neutered ==="
NEUTERED="$WORK/probe-no-label-filter.sh"
assert_fixture_dir "$NEUTERED"
sed 's/select(.name == $job and .labels == \[$label\])/select(.name == $job)/' "$PROBE" >"$NEUTERED"
check "H8a: the neutering edit landed" bash -c '! cmp -s "$1" "$2"' _ "$PROBE" "$NEUTERED"
d="$(new_fx H8a)"
assert_fixture_dir "$d"
cp -- "$G2"/runs.json "$G2"/jobs-102.json "$G2"/log-9002-9.txt "$d/"
probe_row H8a "$d" 0 'RESULT: PASS' - "$NEUTERED"

echo "=== H8b: G2's fixture relabelled to the pin ==="
d="$(new_fx H8b)"
assert_fixture_dir "$d"
cp -- "$G2"/runs.json "$G2"/log-9002-9.txt "$d/"
jq -c '.jobs[].labels = ["ubuntu-24.04"]' "$G2/jobs-102.json" >"$d/jobs-102.json"
probe_row H8b "$d" 0 'RESULT: PASS' -

echo "=== H8c: a stub that drops labels leaves nothing pinned ==="
d="$(new_fx H8c)"
assert_fixture_dir "$d"
cp -- "$G2"/runs.json "$G2"/log-9002-9.txt "$d/"
jq -c '.jobs[].labels = ["ubuntu-24.04"]' "$G2/jobs-102.json" >"$d/jobs-102.json"
: >"$d/drop-labels"
probe_row H8c "$d" 2 '^NO-PASS: pinned=0 runs=1$' -

echo "=== Static: no exit-1 path, no banned word-expansion ==="
check "the probe has no 'exit 1'" bash -c '! grep -nE "\bexit 1\b" "$1"' _ "$PROBE"
check "the probe has no \${VAR:?} gate" bash -c '! grep -nE "\\$\\{[A-Za-z_]+:?\\?" "$1"' _ "$PROBE"
check "the probe's pinned label is the workflow's" grep -qx "LABEL='ubuntu-24.04'" "$PROBE"

echo ""
SELFTEST_PASSES=1
REAL=$((passes - SELFTEST_PASSES))
MIN_ASSERTIONS=115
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
