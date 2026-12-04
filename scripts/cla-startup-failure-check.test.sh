#!/usr/bin/env bash
# cla-startup-failure-check.test.sh — offline battery for scripts/cla-startup-failure-check.sh
# (#13457). Row ids are the plan's Guard 1 ids
# (knowledge-base/project/plans/2026-12-04-fix-cla-startup-failure-drift-check-plan.md, "Guard 1"):
# mutation rows 1-21, harness rows H1-H3, controls P1-P3.
#
# FIXTURES ARE SYNTHESIZED (cq-test-fixtures-synthesized-only). The script runs under `env -i`
# against an EXACT-ARGV fake `gh` on PATH:
#   * it accepts exactly the two modelled reads per watched workflow (full
#     `repos/<GH_REPO>/actions/workflows/<basename>/runs` path, `-X GET`, every -f/-F pair, in order);
#     any other argv exits 64 and lands in refusals.log, which every row asserts empty;
#   * it records each call's argv NUL-separated (argv-<n>.bin) and serves fixture JSON per
#     (basename, read);
#   * a failed read reproduces real gh 2.106.0 output: exit 1, the JSON error body on stdout,
#     `gh: <msg> (HTTP nnn)` on stderr; the network-failure fixture has no `(HTTP nnn)` line.
# The clock is injected (CLA_CHECK_NOW_FOR_TEST=1764849600 = 2025-12-04T12:00:00Z), and the expected
# `created=>=` value is the LITERAL below, never recomputed from the script's constants.
#
# The live canonical pin (P2) reads WATCHED from the script (--print-watched) and checks it against the
# REAL scripts/actions-event-policy-canonical.json, so the #13480 trigger migration cannot merge
# without editing this check; on failure it prints the removal checklist.
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

SUITE_TMP=""
# shellcheck disable=SC2329 # invoked by the EXIT trap below
cleanup_suite() {
  if [[ -n "${SUITE_TMP:-}" && "$SUITE_TMP" == /?* && -d "$SUITE_TMP" ]]; then rm -rf "${SUITE_TMP:?}"; fi
  return 0
}
# Registered BEFORE sourcing test-helpers.sh, which composes its own sandbox cleanup with it.
trap cleanup_suite EXIT
SUITE_TMP="$(mktemp -d "${TMPDIR}/cla-startup-failure-test.XXXXXXXX")" || {
  echo "FATAL: mktemp failed" >&2; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=/dev/null # resolved at runtime from REPO_ROOT
source "$REPO_ROOT/plugins/soleur/test/test-helpers.sh"
# test-helpers.sh turns errexit on; this suite captures every exit code explicitly instead.
set +e

UNDER_TEST="$REPO_ROOT/scripts/cla-startup-failure-check.sh"
REAL_CANONICAL="$REPO_ROOT/scripts/actions-event-policy-canonical.json"
REAL_JQ="$(command -v jq || true)"
if [[ -z "$REAL_JQ" ]]; then echo "FATAL: jq required" >&2; exit 2; fi
JQ_DIR="$(dirname "$REAL_JQ")"

# The injected clock and its literal 26h-earlier window start (NOT recomputed: a WINDOW_HOURS
# change must show up as an argv the fake gh refuses).
NOW_EPOCH=1764849600
EXPECTED_SINCE='2025-12-03T10:00:00Z'
REPO_SLUG='jikig-ai/soleur'
CLA=.github/workflows/cla.yml
EVI=.github/workflows/cla-evidence.yml

# Timestamps relative to NOW (2025-12-04T12:00:00Z).
T_1H='2025-12-04T11:00:00Z'
T_10H='2025-12-04T02:00:00Z'
T_1D='2025-12-03T12:00:00Z'
T_3D='2025-12-01T12:00:00Z'
T_6D23H='2025-11-27T13:00:00Z'
T_7D1H='2025-11-27T11:00:00Z'
T_FUTURE='2025-12-04T13:00:00Z'
SHA_A='0123456789abcdef0123456789abcdef01234567'
SHA_B='89abcdef0123456789abcdef0123456789abcdef'

PASS=0
FAIL=0
ASSERTED=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() {
  FAIL=$((FAIL + 1))
  echo "  FAIL: $1"; [[ $# -lt 2 ]] || echo "        $2"
}
squash() { tr '\n' ' ' < "$1" | cut -c1-500; }

echo "=== cla-startup-failure-check ==="

# ------------------------------------------------------------------------------------------------
# The exact-argv fake gh
# ------------------------------------------------------------------------------------------------
BIN="$SUITE_TMP/bin"
mkdir -p "$BIN" "$SUITE_TMP/home"
cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
# Exact-argv fake gh for cla-startup-failure-check.test.sh. Refuses every unmodelled argv.
set -u
FIX="${STUB_FIX:?STUB_FIX unset}"
ARGV_STR="$*"
ARGS=("$@")
printf 'call\n' >> "$FIX/calls.log"
n="$(wc -l < "$FIX/calls.log")"
n="${n//[!0-9]/}"
printf '%s\0' "$@" > "$FIX/argv-$n.bin"
refuse() {
  printf 'REFUSED call %s: %s :: %s\n' "$n" "$1" "$ARGV_STR" >> "$FIX/refusals.log"
  printf 'stub: refused (%s)\n' "$1" >&2
  exit 64
}
[[ "${GH_HOST:-}" == "github.com" ]] || refuse "GH_HOST is not pinned to github.com"
[[ "${GH_TOKEN:-}" == "fake-token" ]] || refuse "GH_TOKEN is not the fixture token"
R="${STUB_REPO:?STUB_REPO unset}"
S="${STUB_SINCE:?STUB_SINCE unset}"
same() {
  local -a want=("$@")
  local i
  [[ "${#want[@]}" -eq "${#ARGS[@]}" ]] || return 1
  for i in "${!want[@]}"; do [[ "${want[i]}" == "${ARGS[i]}" ]] || return 1; done
  return 0
}
wf=""
rd=""
for b in cla.yml cla-evidence.yml; do
  if same api -X GET "repos/$R/actions/workflows/$b/runs" -f event=pull_request_target \
       -f status=startup_failure -f "created=>=$S" -F per_page=1; then wf="$b"; rd=window; break; fi
  if same api -X GET "repos/$R/actions/workflows/$b/runs" -f event=pull_request_target \
       -f status=completed -F per_page=1; then wf="$b"; rd=latest; break; fi
done
[[ -n "$wf" ]] || refuse "unmodelled argv"
printf '%s %s\n' "$wf" "$rd" >> "$FIX/served.log"
mode=ok
if [[ -f "$FIX/$wf.$rd.mode" ]]; then mode="$(< "$FIX/$wf.$rd.mode")"; fi
case "$mode" in
  ok) cat "$FIX/$wf.$rd.json"; exit 0 ;;
  empty) exit 0 ;;
  term) kill -TERM "$PPID"; cat "$FIX/$wf.$rd.json"; exit 0 ;;
  net)
    printf 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' >&2
    exit 1 ;;
  http:*)
    rest="${mode#http:}"; code="${rest%%:*}"; msg="${rest#*:}"
    printf '{"message":"%s","documentation_url":"https://docs.github.com/rest","status":"%s"}\n' "$msg" "$code"
    printf 'gh: %s (HTTP %s)\n' "$msg" "$code" >&2
    exit 1 ;;
  *) refuse "unknown fixture mode: $mode" ;;
esac
STUB
chmod +x "$BIN/gh"

# ------------------------------------------------------------------------------------------------
# Fixture builders
# ------------------------------------------------------------------------------------------------
# run_obj <id> <status> <conclusion-json> <event> <created_at> <head_sha> — one workflow run. The
# fork-controlled fields carry markers every row asserts never reach the output.
run_obj() {
  printf '{"id":%s,"name":"CLA Assistant","display_title":"FORK-TITLE-MARKER","head_branch":"FORK-BRANCH-MARKER","head_sha":"%s","event":"%s","status":"%s","conclusion":%s,"created_at":"%s","actor":{"login":"FORK-ACTOR-MARKER"}}' \
    "$1" "$6" "$4" "$2" "$3" "$5"
}
runs_json() { # <total_count> [run-object...]
  local tc="$1"; shift
  local IFS=,
  printf '{"total_count":%s,"workflow_runs":[%s]}\n' "$tc" "$*"
}
set_read() { printf '%s\n' "$3" > "${FIX:?}/$1.$2.json"; }      # <basename> <window|latest> <body>
set_mode() { printf '%s\n' "$3" > "${FIX:?}/$1.$2.mode"; }      # <basename> <window|latest> <mode>
sf_window() { # <basename> <count> <id> <created_at> <sha>
  set_read "$1" window "$(runs_json "$2" "$(run_obj "$3" completed '"startup_failure"' pull_request_target "$4" "$5")")"
}
latest_run() { # <basename> <id> <conclusion> <created_at> <sha>
  set_read "$1" latest "$(runs_json 2500 "$(run_obj "$2" completed "\"$3\"" pull_request_target "$4" "$5")")"
}

ROW_N=0
FIX=""
SCRIPT_UNDER_TEST="$UNDER_TEST"
TOKEN_MODE="set"; TOKEN_VAL=fake-token
REPO_MODE="set"; REPO_VAL="$REPO_SLUG"
CLOCK_MODE="set"; CLOCK_VAL="$NOW_EPOCH"
BASH_FLAGS=()
NEED=()
ABSENT=()
new_fix() {
  ROW_N=$((ROW_N + 1))
  FIX="$SUITE_TMP/row-$ROW_N"
  assert_fixture_dir "$FIX"
  mkdir -p "$FIX/tmp"
  : > "$FIX/calls.log"; : > "$FIX/refusals.log"; : > "$FIX/served.log"
  local b
  for b in cla.yml cla-evidence.yml; do
    set_read "$b" window "$(runs_json 0)"
    latest_run "$b" 7001 success "$T_1H" "$SHA_A"
  done
  SCRIPT_UNDER_TEST="$UNDER_TEST"
  TOKEN_MODE="set"; TOKEN_VAL=fake-token
  REPO_MODE="set"; REPO_VAL="$REPO_SLUG"
  CLOCK_MODE="set"; CLOCK_VAL="$NOW_EPOCH"
  BASH_FLAGS=()
  NEED=()
  ABSENT=()
  ROW_SETUP_ERR=""
}

RUN_RC=0
run_script() { # [script-args...]
  local -a envv=(PATH="$BIN:$JQ_DIR:/usr/bin:/bin" HOME="$SUITE_TMP/home" TMPDIR="$FIX/tmp"
    STUB_FIX="$FIX" STUB_REPO="$REPO_SLUG" STUB_SINCE="$EXPECTED_SINCE")
  [[ "$TOKEN_MODE" == set ]] && envv+=(GH_TOKEN="$TOKEN_VAL")
  [[ "$REPO_MODE" == set ]] && envv+=(GH_REPO="$REPO_VAL")
  [[ "$CLOCK_MODE" == set ]] && envv+=(CLA_CHECK_NOW_FOR_TEST="$CLOCK_VAL")
  RUN_RC=0
  env -i "${envv[@]}" bash "${BASH_FLAGS[@]}" "$SCRIPT_UNDER_TEST" "$@" \
    > "$FIX/out.txt" 2> "$FIX/err.txt" || RUN_RC=$?
}

call_count() { local c; c="$(wc -l < "$FIX/calls.log")"; printf '%s' "${c//[!0-9]/}"; }

# row_problems <rc> <verdict> <calls> — prints the first problem found, nothing when the row holds.
row_problems() {
  local want_rc="$1" want_v="$2" want_calls="$3" last line needle leftover
  if [[ -n "$ROW_SETUP_ERR" ]]; then echo "setup: $ROW_SETUP_ERR"; return; fi
  if [[ -s "$FIX/refusals.log" ]]; then echo "fake gh refusals: $(squash "$FIX/refusals.log")"; return; fi
  if [[ "$RUN_RC" != "$want_rc" ]]; then
    echo "exit $RUN_RC, want $want_rc: $(squash "$FIX/out.txt") | stderr: $(squash "$FIX/err.txt")"; return
  fi
  last=""
  while IFS= read -r line; do last="$line"; done < "$FIX/out.txt"
  if [[ "$last" != "verdict=$want_v" ]]; then echo "last line '$last', want 'verdict=$want_v'"; return; fi
  if [[ "$(call_count)" != "$want_calls" ]]; then echo "gh calls $(call_count), want $want_calls"; return; fi
  for needle in "${NEED[@]}"; do
    if ! grep -qFx -- "$needle" "$FIX/out.txt"; then echo "missing line '$needle': $(squash "$FIX/out.txt")"; return; fi
  done
  for needle in "${ABSENT[@]}" FORK-TITLE-MARKER FORK-BRANCH-MARKER FORK-ACTOR-MARKER fake-token documentation_url; do
    if grep -qF -- "$needle" "$FIX/out.txt" "$FIX/err.txt"; then echo "output carries '$needle': $(squash "$FIX/out.txt")"; return; fi
  done
  # A response-derived value must never start a workflow-command line (::notice:: etc.).
  if grep -q '^::' "$FIX/out.txt"; then echo "a line starts with '::': $(squash "$FIX/out.txt")"; return; fi
  # The script's scratch dir is owned by its EXIT trap: nothing may be left behind.
  leftover="$(find "$FIX/tmp" -mindepth 1 -maxdepth 1 -print -quit)"
  if [[ -n "$leftover" ]]; then echo "scratch left behind: $leftover"; return; fi
}

expect() { # <label> <rc> <verdict> <calls>
  local why
  ASSERTED=$((ASSERTED + 1))
  why="$(row_problems "$2" "$3" "$4")"
  if [[ -z "$why" ]]; then pass "$1"; else fail "$1" "$why"; fi
}

# check <label> <condition-description> — record a verdict from a [[ ]] / command result in $?.
check() { # <label> <rc-of-condition> [detail]
  ASSERTED=$((ASSERTED + 1))
  if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1" "${3:-}"; fi
}

# mk_copy <name> <sed-script> — a mutated copy of the script; ROW_SETUP_ERR when the edit is a no-op.
mk_copy() {
  local d="$SUITE_TMP/copy-$1"
  mkdir -p "$d"
  SCRIPT_UNDER_TEST="$d/cla-startup-failure-check.sh"
  if ! sed -e "$2" "$UNDER_TEST" > "$SCRIPT_UNDER_TEST" 2> "$d/sederr.txt"; then
    ROW_SETUP_ERR="sed failed: $(squash "$d/sederr.txt")"; return 0
  fi
  if cmp -s "$UNDER_TEST" "$SCRIPT_UNDER_TEST"; then ROW_SETUP_ERR="sed changed nothing (vacuous row): $2"; fi
}

if [[ ! -f "$UNDER_TEST" ]]; then
  printf '[FATAL] script under test is missing: %s\n' "$UNDER_TEST" >&2
  echo "=== Results: $PASS passed, $FAIL failed ($ASSERTED rows) ==="
  exit 1
fi

# ------------------------------------------------------------------------------------------------
# Harness self-checks (H1, H3)
# ------------------------------------------------------------------------------------------------
echo "--- harness ---"
new_fix
stub_direct() { # <label-file-suffix> <argv...> -> rc in STUB_RC
  local sfx="$1"; shift
  STUB_RC=0
  env -i PATH="$BIN:$JQ_DIR:/usr/bin:/bin" GH_HOST=github.com GH_TOKEN=fake-token STUB_FIX="$FIX" \
    STUB_REPO="$REPO_SLUG" STUB_SINCE="$EXPECTED_SINCE" "$BIN/gh" "$@" > "$FIX/direct-$sfx.out" 2> /dev/null || STUB_RC=$?
}
stub_direct win api -X GET "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" -f event=pull_request_target \
  -f status=startup_failure -f "created=>=$EXPECTED_SINCE" -F per_page=1
win_rc="$STUB_RC"
stub_direct lat api -X GET "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" -f event=pull_request_target \
  -f status=completed -F per_page=1
lat_rc="$STUB_RC"
h1_ok=1
[[ "$win_rc" -eq 0 && "$lat_rc" -eq 0 && ! -s "$FIX/refusals.log" ]] || h1_ok=0
cmp -s "$FIX/direct-win.out" "$FIX/direct-lat.out" && h1_ok=0
grep -qFx 'cla.yml window' "$FIX/served.log" || h1_ok=0
grep -qFx 'cla.yml latest' "$FIX/served.log" || h1_ok=0
if [[ "$h1_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "H1 the fake gh serves different fixtures to the window and latest reads" "$row_rc" \
  "rc=$win_rc/$lat_rc served: $(squash "$FIX/served.log") refusals: $(squash "$FIX/refusals.log")"

# H3: deliberately wrong argv vectors must each land in the refusal log (one sample per way an
# argv can be wrong: no -X GET, wrong repo path, status filter dropped, extra flag).
h3_probe() { # <label> <argv...>
  local label="$1" before after; shift
  before="$(wc -l < "$FIX/refusals.log")"
  stub_direct h3 "$@"
  after="$(wc -l < "$FIX/refusals.log")"
  if [[ "$STUB_RC" -eq 64 && "$after" -gt "$before" ]]; then row_rc=0; else row_rc=1; fi
  check "$label" "$row_rc" "rc=$STUB_RC refusals before=$before after=$after"
}
h3_probe "H3a a read without -X GET is refused" api "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" \
  -f event=pull_request_target -f status=completed -F per_page=1
h3_probe "H3b a read of another repo path is refused" api -X GET "repos/other/repo/actions/workflows/cla.yml/runs" \
  -f event=pull_request_target -f status=completed -F per_page=1
h3_probe "H3c a latest read without status=completed is refused" api -X GET \
  "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" -f event=pull_request_target -F per_page=1
h3_probe "H3d a window read with a recomputed created= value is refused" api -X GET \
  "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" -f event=pull_request_target -f status=startup_failure \
  -f "created=>=2025-12-03T12:00:00Z" -F per_page=1

# ------------------------------------------------------------------------------------------------
# Verdict rows
# ------------------------------------------------------------------------------------------------
echo "--- verdicts ---"

# Clean control: exact argv for all four reads, in order.
new_fix
run_script
expect "C1 both workflows clean: verdict=clean, exit 0, exactly 4 gh calls" 0 clean 4
argv_ok=1
argv_detail=""
i=0
for b in cla.yml cla-evidence.yml; do
  for rd in window latest; do
    i=$((i + 1))
    if [[ "$rd" == window ]]; then
      printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/$b/runs" -f event=pull_request_target \
        -f status=startup_failure -f "created=>=2025-12-03T10:00:00Z" -F per_page=1 > "$FIX/want-$i.bin"
    else
      printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/$b/runs" -f event=pull_request_target \
        -f status=completed -F per_page=1 > "$FIX/want-$i.bin"
    fi
    if ! cmp -s "$FIX/want-$i.bin" "$FIX/argv-$i.bin"; then argv_ok=0; argv_detail+="call $i ($b $rd) differs; "; fi
  done
done
if [[ "$argv_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "C1b the four argv vectors are exact (-X GET, event, literal created=>=2025-12-03T10:00:00Z, status, per_page=1)" "$row_rc" "$argv_detail"

new_fix
latest_run cla.yml 7002 cancelled "$T_1D" "$SHA_A"
run_script
expect "P1 newest completed run cancelled, window empty, 1 day old: clean" 0 clean 4

# Row 1: the window read alone shows drift.
new_fix
sf_window cla-evidence.yml 2 9002 "$T_10H" "$SHA_B"
NEED=("cla-startup-failure: drift $EVI past: 2 startup_failure in 26h; newest run 9002 at $T_10H head_sha $SHA_B; ages out at 2025-12-05T04:00:00Z")
run_script
expect "1/3 window total_count 2 on the second workflow, newest completed success: drift past" 1 drift 4

# Row 2: the latest read alone shows drift.
new_fix
latest_run cla.yml 9003 startup_failure "$T_3D" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: 0 startup_failure in 26h; newest run 9003 at $T_3D head_sha $SHA_A; ages out at 2025-12-02T14:00:00Z")
run_script
expect "2 window empty, newest completed run startup_failure 3 days ago: drift ongoing" 1 drift 4

# Both arms at once: ongoing names the newest completed run.
new_fix
sf_window cla.yml 5 9004 "$T_10H" "$SHA_B"
latest_run cla.yml 9005 startup_failure "$T_1H" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: 5 startup_failure in 26h; newest run 9005 at $T_1H head_sha $SHA_A; ages out at 2025-12-05T13:00:00Z")
run_script
expect "2b window hit and newest completed startup_failure: drift ongoing on the newest run" 1 drift 4

# Row 4: a failed read is never parsed.
new_fix
set_mode cla-evidence.yml window "http:403:Forbidden"
set_read cla-evidence.yml window "$(runs_json 1 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $EVI: window read failed http=403")
ABSENT=(Forbidden)
run_script
expect "4 window read exit 1 + JSON body + (HTTP 403): unverifiable, http=403" 2 unverifiable 4

new_fix
set_mode cla-evidence.yml window net
NEED=("cla-startup-failure: unverifiable $EVI: window read failed http=unknown")
run_script
expect "4b window read network failure (no (HTTP nnn) line): http=unknown" 2 unverifiable 4

new_fix
set_mode cla.yml latest "http:404:Not Found"
NEED=("cla-startup-failure: unverifiable $CLA: latest read failed http=404")
run_script
expect "4c latest read 404: unverifiable, http=404" 2 unverifiable 4

# Row 7 / consistency.
new_fix
set_read cla.yml window "$(runs_json 1)"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "7 window total_count 1 with an empty array: unverifiable" 2 unverifiable 4

new_fix
set_read cla.yml window "$(runs_json 0 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "7b window total_count 0 with a non-empty array: unverifiable" 2 unverifiable 4

new_fix
set_read cla.yml latest "$(runs_json 1)"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "7c latest total_count 1 with an empty array: unverifiable" 2 unverifiable 4

# Row 8: a window item the filter should have excluded.
new_fix
set_read cla.yml window "$(runs_json 1 "$(run_obj 1 completed '"success"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "8a window item conclusion success (filter ignored): unverifiable" 2 unverifiable 4

new_fix
set_read cla.yml window "$(runs_json 1 "$(run_obj 1 completed '"startup_failure"' pull_request "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "8b window item event pull_request (filter ignored): unverifiable" 2 unverifiable 4

new_fix
set_read cla.yml window '{"total_count":0,"workflow_runs":{}}'
run_script
expect "8c workflow_runs is an object: unverifiable" 2 unverifiable 4

new_fix
set_read cla.yml window '{"total_count":"0","workflow_runs":[]}'
run_script
expect "8d total_count is a string: unverifiable" 2 unverifiable 4

new_fix
set_read cla.yml latest "$(runs_json 2500 "$(run_obj 1 completed '"success"' push "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "8e latest item event push (filter ignored): unverifiable" 2 unverifiable 4

# Row 10.
new_fix
set_read cla.yml latest "$(runs_json 2500 "$(run_obj 1 queued null pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "10 latest item status queued: unverifiable" 2 unverifiable 4

# Row 11: absence of evidence is never clean.
new_fix
set_read cla.yml latest "$(runs_json 0)"
NEED=("CLA checks may not be running: no completed pull_request_target run for $CLA since never")
run_script
expect "11 zero completed runs: no-evidence, exit 3" 3 no-evidence 4

# Row 12: the 7-day boundary pair.
new_fix
latest_run cla-evidence.yml 7003 success "$T_7D1H" "$SHA_A"
NEED=("CLA checks may not be running: no completed pull_request_target run for $EVI since $T_7D1H")
run_script
expect "12a newest completed run 7d1h old: no-evidence" 3 no-evidence 4

new_fix
latest_run cla-evidence.yml 7004 success "$T_6D23H" "$SHA_A"
run_script
expect "12b newest completed run 6d23h old: clean" 0 clean 4

# Row 13 / 14: precedence.
new_fix
sf_window cla.yml 1 9006 "$T_10H" "$SHA_A"
set_mode cla-evidence.yml window "http:404:Not Found"
NEED=("cla-startup-failure: drift $CLA past: 1 startup_failure in 26h; newest run 9006 at $T_10H head_sha $SHA_A; ages out at 2025-12-05T04:00:00Z")
run_script
expect "13 one member drift + the other 404: drift outranks unverifiable" 1 drift 4
first_line=""
{ IFS= read -r first_line < "$FIX/out.txt"; } 2> /dev/null
if [[ "$first_line" == "cla-startup-failure: drift "* ]]; then row_rc=0; else row_rc=1; fi
check "13b the drift finding is the first output line (the wrapper's annotation reads it)" "$row_rc" "first line: $first_line"

new_fix
sf_window cla.yml 1 9007 "$T_10H" "$SHA_A"
set_mode cla.yml latest "http:500:Internal Server Error"
NEED=("cla-startup-failure: drift $CLA past: 1 startup_failure in 26h; newest run 9007 at $T_10H head_sha $SHA_A; ages out at 2025-12-05T04:00:00Z")
run_script
expect "14 window shows drift while the latest read fails: drift" 1 drift 4

new_fix
set_mode cla.yml window "http:502:Bad Gateway"
latest_run cla.yml 9008 startup_failure "$T_1D" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: <invalid> startup_failure in 26h; newest run 9008 at $T_1D head_sha $SHA_A; ages out at 2025-12-04T14:00:00Z")
run_script
expect "14b window read fails while the newest completed run is startup_failure: drift ongoing" 1 drift 4

new_fix
set_read cla.yml latest "$(runs_json 0)"
set_mode cla-evidence.yml latest "http:403:Forbidden"
run_script
expect "14c no-evidence + unverifiable: unverifiable outranks no-evidence" 2 unverifiable 4

# Row 15: credentials and repo checked before any gh call.
new_fix
TOKEN_MODE="set"; TOKEN_VAL=""
run_script
expect "15a empty GH_TOKEN: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
TOKEN_MODE="unset"
run_script
expect "15b unset GH_TOKEN: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
REPO_MODE="set"; REPO_VAL=""
run_script
expect "15c empty GH_REPO: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
REPO_MODE="unset"
run_script
expect "15d unset GH_REPO: unverifiable, zero gh calls" 2 unverifiable 0

# Row 16: xtrace refusal.
new_fix
BASH_FLAGS=(-x)
run_script
xtrace_ok=1
[[ "$RUN_RC" -eq 78 ]] || xtrace_ok=0
grep -qF fake-token "$FIX/err.txt" "$FIX/out.txt" && xtrace_ok=0
[[ "$(call_count)" == 0 ]] || xtrace_ok=0
if [[ "$xtrace_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "16 bash -x: exit 78, no token on stderr, zero gh calls" "$row_rc" "rc=$RUN_RC stderr: $(squash "$FIX/err.txt")"

# Row 17: response-derived fields are validated before printing.
new_fix
latest_run cla.yml 7005 success '2025-12-04T11:00:00Z\n::notice::x' "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape created_at <invalid>")
ABSENT=("::notice::")
run_script
expect "17a created_at carrying a newline + ::notice:: is <invalid> and unverifiable" 2 unverifiable 4

new_fix
sf_window cla.yml 1 9009 '2025-12-04T02:00:00Z\n::notice::x' "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape created_at <invalid>")
ABSENT=("::notice::")
run_script
expect "17b a malformed window created_at is <invalid> and unverifiable" 2 unverifiable 4

new_fix
sf_window cla.yml 1 9010 "$T_10H" 'DEADBEEF::notice::x'
NEED=("cla-startup-failure: drift $CLA past: 1 startup_failure in 26h; newest run 9010 at $T_10H head_sha <invalid>; ages out at 2025-12-05T04:00:00Z")
ABSENT=("DEADBEEF")
run_script
expect "17c head_sha not 40-hex prints <invalid>" 1 drift 4

new_fix
sf_window cla.yml 1 '"12;rm"' "$T_10H" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA past: 1 startup_failure in 26h; newest run <invalid> at $T_10H head_sha $SHA_A; ages out at 2025-12-05T04:00:00Z")
ABSENT=("12;rm")
run_script
expect "17d a non-numeric run id prints <invalid>" 1 drift 4

new_fix
set_read cla.yml latest "$(runs_json 2500 "$(run_obj 7006 completed '"success"' pull_request_target '2025-13-45T99:99:99Z' "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape created_at <invalid>")
run_script
expect "17e a created_at that matches the pattern but does not parse: unverifiable" 2 unverifiable 4

# Row 18: per-read jq failure / empty stdout is never zero.
new_fix
set_read cla.yml window '{"total_count":'
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "18a truncated JSON on the window read: unverifiable" 2 unverifiable 4
new_fix
set_read cla.yml latest '{"total_count":'
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "18b truncated JSON on the latest read: unverifiable" 2 unverifiable 4
new_fix
set_mode cla-evidence.yml window empty
NEED=("cla-startup-failure: unverifiable $EVI: window read shape")
run_script
expect "18c gh exit 0 with empty stdout on the window read: unverifiable" 2 unverifiable 4
new_fix
set_mode cla-evidence.yml latest empty
NEED=("cla-startup-failure: unverifiable $EVI: latest read shape")
run_script
expect "18d gh exit 0 with empty stdout on the latest read: unverifiable" 2 unverifiable 4
new_fix
set_read cla.yml window "$(runs_json 0)$(runs_json 0)"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "18e two JSON documents on one read: unverifiable" 2 unverifiable 4

# Row 19: clean is earned (in-suite mutants of the script).
new_fix
mk_copy short-watched 's|^readonly -a WATCHED=(\.github/workflows/cla\.yml \.github/workflows/cla-evidence\.yml)$|readonly -a WATCHED=(.github/workflows/cla.yml)|'
run_script
expect "19a a shortened WATCHED list never reports clean" 2 unverifiable 2
new_fix
# shellcheck disable=SC2016 # a literal sed pattern: $COMBINED is script text
mk_copy no-finish 's|^finish "\$COMBINED" # the only planned exit after the reads$|:|'
run_script
expect "19b finish() never called: the EXIT trap reports unverifiable, never exit 0" 2 unverifiable 4

# Row 20: the clock seam.
new_fix
CLOCK_VAL=abc
NEED=("cla-startup-failure: unverifiable $CLA: clock" "cla-startup-failure: unverifiable $EVI: clock")
run_script
expect "20a CLA_CHECK_NOW_FOR_TEST=abc: unverifiable (clock), zero gh calls" 2 unverifiable 0
new_fix
CLOCK_VAL=176484960
run_script
expect "20b a 9-digit clock: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
latest_run cla.yml 7007 success "$T_FUTURE" "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: clock")
run_script
expect "20c newest run dated after the clock: unverifiable (clock)" 2 unverifiable 4

# Row 21: a signal mid-run.
new_fix
set_mode cla.yml window term
run_script
sig_last=""
while IFS= read -r line; do sig_last="$line"; done < "$FIX/out.txt"
leftover="$(find "$FIX/tmp" -mindepth 1 -maxdepth 1 -print -quit)"
# Exactly 128+15: never 0/1/3 (the wrapper's clean/drift/no-evidence codes). Measured on bash 5.3:
# removing the script's TERM trap is an EQUIVALENT mutant (bash runs the EXIT trap on a fatal
# signal and re-raises it); the row reddens when the signal path reaches finish() or exits 0.
case "$RUN_RC" in 143) sig_ok=1 ;; *) sig_ok=0 ;; esac
[[ "$sig_last" == "verdict=unverifiable" && -z "$leftover" ]] || sig_ok=0
if [[ "$sig_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "21 SIGTERM from the fake gh: last line verdict=unverifiable, exit 143 (not 0/1/3), scratch removed" "$row_rc" \
  "rc=$RUN_RC last='$sig_last' leftover='$leftover'"

# Modes.
new_fix
TOKEN_MODE="unset"
run_script --print-watched
pw_ok=1
[[ "$RUN_RC" -eq 0 && "$(call_count)" == 0 ]] || pw_ok=0
printf '%s\n' "$CLA" "$EVI" > "$FIX/want-watched.txt"
cmp -s "$FIX/want-watched.txt" "$FIX/out.txt" || pw_ok=0
if [[ "$pw_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "M1 --print-watched prints exactly the two CLA paths, exit 0, no gh call, no token needed" "$row_rc" \
  "rc=$RUN_RC out: $(squash "$FIX/out.txt")"
new_fix
run_script --bogus
if [[ "$RUN_RC" -eq 64 && "$(call_count)" == 0 ]]; then row_rc=0; else row_rc=1; fi
check "M2 an unknown argument exits 64 before any gh call" "$row_rc" "rc=$RUN_RC"

# Row 6: constants pinned (the literal SINCE in C1b is the behavioural pin; these are the text pins).
if grep -qx 'readonly WINDOW_HOURS=26' "$UNDER_TEST"; then row_rc=0; else row_rc=1; fi
check "6a WINDOW_HOURS=26 is pinned" "$row_rc"
if grep -qx 'readonly STALE_DAYS=7' "$UNDER_TEST"; then row_rc=0; else row_rc=1; fi
check "6b STALE_DAYS=7 is pinned" "$row_rc"

# ------------------------------------------------------------------------------------------------
# Canonical pin (P2 live, P3 must-FAIL control)
# ------------------------------------------------------------------------------------------------
echo "--- canonical pin ---"
removal_checklist() { # <reason>
  cat <<EOF
CLA startup_failure check pin FAILED: $1
The watched CLA workflows are no longer (all) pull_request_target workflows in
scripts/actions-event-policy-canonical.json (#13480?). Removal checklist, in the same PR:
  1. delete the 'CLA pull_request_target startup_failure check' step (id cla_startup_failure), its filer
     (cla_startup_failure_issue) and close arm (cla_startup_failure_close) from
     .github/workflows/scheduled-terraform-drift.yml;
  2. delete the three reporter disjuncts naming steps.cla_startup_failure (label, Prepare email content,
     Email notification) and the Sentry check-in (final) term;
  3. drop 'actions: read' from drift-check's job-level permissions and T4''s exact-map pin in
     plugins/soleur/test/terraform-drift-step-order.test.sh;
  4. delete scripts/cla-startup-failure-check.sh, this suite and their registrations;
  5. close any open issue titled 'infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)'.
EOF
}
# canonical_pin <canonical-json> <watched-list-file> -> 0 when the pin holds; the failure message
# (removal checklist) goes to stdout so the caller chooses where it lands.
canonical_pin() {
  local canon="$1" wl="$2"
  [[ -n "$canon" && -n "$wl" ]] || return 2
  local -a w=()
  mapfile -t w < "$wl"
  if [[ "${#w[@]}" -ne 2 || "${w[0]}" != "$CLA" || "${w[1]}" != "$EVI" ]]; then
    removal_checklist "WATCHED is not exactly ($CLA $EVI): ${w[*]}"; return 1
  fi
  if ! "$REAL_JQ" -e '(.policies | type == "array" and length > 0)
        and all(.policies[]; (.conditions.workflow_path.include | type) == "array")' \
       "$canon" > /dev/null 2>&1; then
    removal_checklist "canonical shape: .policies is not a non-empty array of policies with workflow_path.include arrays"
    return 1
  fi
  # shellcheck disable=SC2016 # a jq program: $inc/$p/$ARGS are jq variables
  if ! "$REAL_JQ" -e --args '[.policies[].conditions.workflow_path.include[]] as $inc
        | all($ARGS.positional[]; . as $p | any($inc[]; . == $p))' "${w[@]}" \
       < "$canon" > /dev/null 2>&1; then
    removal_checklist "a watched path is not in any canonical workflow_path.include"
    return 1
  fi
  return 0
}
new_fix
TOKEN_MODE="unset"
run_script --print-watched
cp "$FIX/out.txt" "$FIX/watched.txt"
pin_rc=0
canonical_pin "$REAL_CANONICAL" "$FIX/watched.txt" > "$FIX/pin-msg.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]]; then cat "$FIX/pin-msg.txt"; fi
if [[ "$RUN_RC" -eq 0 && "$pin_rc" -eq 0 ]]; then row_rc=0; else row_rc=1; fi
check "P2 live pin: --print-watched is exactly the CLA pair and inside the real canonical includes" "$row_rc" \
  "print-watched rc=$RUN_RC pin rc=$pin_rc"

"$REAL_JQ" '{repository, renamed_policies: .policies}' "$REAL_CANONICAL" > "$FIX/syn-renamed.json"
pin_rc=0
canonical_pin "$FIX/syn-renamed.json" "$FIX/watched.txt" > "$FIX/pin-msg-p3.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]] && grep -qF 'Removal checklist' "$FIX/pin-msg-p3.txt" && grep -qF 'canonical shape' "$FIX/pin-msg-p3.txt"; then row_rc=0; else row_rc=1; fi
check "P3 control: a synthesized canonical with .policies renamed FAILS the pin with the removal checklist" "$row_rc" \
  "pin rc=$pin_rc msg: $(squash "$FIX/pin-msg-p3.txt")"

"$REAL_JQ" '.policies |= map(.conditions.workflow_path.include -= [".github/workflows/cla-evidence.yml"])' \
  "$REAL_CANONICAL" > "$FIX/syn-migrated.json"
pin_rc=0
canonical_pin "$FIX/syn-migrated.json" "$FIX/watched.txt" > "$FIX/pin-msg-p3b.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]] && grep -qF 'not in any canonical' "$FIX/pin-msg-p3b.txt"; then row_rc=0; else row_rc=1; fi
check "P3b control: a synthesized canonical without cla-evidence.yml FAILS the membership pin" "$row_rc" \
  "pin rc=$pin_rc msg: $(squash "$FIX/pin-msg-p3b.txt")"

printf '%s\n' "$CLA" > "$FIX/watched-short.txt"
pin_rc=0
canonical_pin "$REAL_CANONICAL" "$FIX/watched-short.txt" > "$FIX/pin-msg-p3c.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]] && grep -qF 'WATCHED is not exactly' "$FIX/pin-msg-p3c.txt"; then row_rc=0; else row_rc=1; fi
check "P3c control: a one-path WATCHED list FAILS the exactly-two pin" "$row_rc" "pin rc=$pin_rc"

# ------------------------------------------------------------------------------------------------
# H2: anti-vacuity floor and accounting. Reported with printf + exit DIRECTLY, never through
# fail(): a floor enforced through the verdict helper cannot witness a neutered verdict helper.
# ------------------------------------------------------------------------------------------------
if [[ "$((PASS + FAIL))" -ne "$ASSERTED" ]]; then
  printf '\n[FATAL] accounting: PASS=%d + FAIL=%d != %d rows asserted (a verdict helper is neutered).\n' \
    "$PASS" "$FAIL" "$ASSERTED" >&2
  exit 1
fi
MIN_ROWS=60
if [[ "$((PASS + FAIL))" -lt "$MIN_ROWS" ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d row(s) recorded a verdict, floor is %d.\n' "$((PASS + FAIL))" "$MIN_ROWS" >&2
  exit 1
fi

echo "=== Results: $PASS passed, $FAIL failed ($ASSERTED rows) ==="
[[ "$FAIL" -eq 0 ]]
