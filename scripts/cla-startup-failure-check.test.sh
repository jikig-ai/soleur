#!/usr/bin/env bash
# cla-startup-failure-check.test.sh — offline battery for scripts/cla-startup-failure-check.sh
# (#13457). Row ids are the plan's Guard 1 ids
# (knowledge-base/project/plans/2026-12-04-fix-cla-startup-failure-drift-check-plan.md, "Guard 1"),
# extended in the review round (CTO rulings R1-R9 in the spec's decision-challenges.md): mutation
# rows, harness rows H1-H3 and X0/X1, controls P1-P4.
#
# FIXTURES ARE SYNTHESIZED (cq-test-fixtures-synthesized-only). The script runs under `env -i`
# against EXACT-ARGV fakes on PATH:
#   * gh accepts exactly the modelled reads (control once, then state/window/comment/latest per
#     watched workflow: full endpoint path, `-X GET`, every -f/-F pair, in order); any other argv
#     exits 64 and lands in refusals.log, which every row asserts empty. It also refuses when the
#     script did not pin GH_HOST, a private GH_CONFIG_DIR under its own TMPDIR, or left an
#     enterprise token set. It records each call's argv NUL-separated (argv-<n>.bin) and serves
#     fixture JSON per (basename, read);
#   * a failed read reproduces real gh 2.106.0 output: exit 1, the JSON error body on stdout,
#     `gh: <msg> (HTTP nnn)` on stderr; the network-failure fixture has no `(HTTP nnn)` line;
#   * date accepts exactly `-u +%s` and prints NOW_EPOCH (or a fixture mode); sleep accepts exactly
#     `5` and only logs it, so the retry costs no wall-clock.
# The clock is 1764849600 = 2025-12-04T12:00:00Z, and the expected `created=>=` value is the
# LITERAL below, never recomputed from the script's constants. One row (R0) runs the real date.
#
# The live canonical pin (P2) reads WATCHED from the script's single `readonly -a WATCHED=(...)`
# line and checks it against the REAL scripts/actions-event-policy-canonical.json, so the #13480
# trigger migration cannot merge without editing this check; on failure it prints the removal
# checklist.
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

# The fake clock and its literal 26h-earlier window start (NOT recomputed: a WINDOW_HOURS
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
T_1D23H='2025-12-02T13:00:00Z'
T_2D1H='2025-12-02T11:00:00Z'
T_3D='2025-12-01T12:00:00Z'
T_9D='2025-11-25T12:00:00Z'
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
# The exact-argv fakes
# ------------------------------------------------------------------------------------------------
BIN="$SUITE_TMP/bin"     # gh, sleep
DBIN="$SUITE_TMP/dbin"   # the fake date, on PATH unless a row runs the real one
mkdir -p "$BIN" "$DBIN" "$SUITE_TMP/home"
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
[[ -z "${GH_ENTERPRISE_TOKEN+x}${GITHUB_ENTERPRISE_TOKEN+x}" ]] || refuse "an enterprise token reached gh"
[[ "${GH_CONFIG_DIR:-}" == "$TMPDIR"/?*/gh && -d "$GH_CONFIG_DIR" ]] || refuse "GH_CONFIG_DIR is not the script's private dir"
R="${STUB_REPO:?STUB_REPO unset}"
S="${STUB_SINCE:?STUB_SINCE unset}"
if [[ "$S" == ANY ]]; then # R0 only: accept the one created=>= value the real clock produced
  for a in "${ARGS[@]}"; do
    [[ "$a" =~ ^created=\>=([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)$ ]] && S="${BASH_REMATCH[1]}"
  done
fi
same() {
  local -a want=("$@")
  local i
  [[ "${#want[@]}" -eq "${#ARGS[@]}" ]] || return 1
  for i in "${!want[@]}"; do [[ "${want[i]}" == "${ARGS[i]}" ]] || return 1; done
  return 0
}
wf=""
rd=""
if same api -X GET "repos/$R/actions/workflows/cla.yml/runs" -f event=pull_request_target \
     -f status=startup_failure -F per_page=1; then wf=cla.yml; rd=control; fi
for b in cla.yml cla-evidence.yml; do
  [[ -z "$wf" ]] || break
  if same api -X GET "repos/$R/actions/workflows/$b"; then wf="$b"; rd=state; break; fi
  if same api -X GET "repos/$R/actions/workflows/$b/runs" -f event=pull_request_target \
       -f status=startup_failure -f "created=>=$S" -F per_page=1; then wf="$b"; rd=window; break; fi
  if same api -X GET "repos/$R/actions/workflows/$b/runs" -f event=issue_comment \
       -f status=startup_failure -f "created=>=$S" -F per_page=1; then wf="$b"; rd=comment; break; fi
  if same api -X GET "repos/$R/actions/workflows/$b/runs" -f event=pull_request_target \
       -f status=completed -F per_page=1; then wf="$b"; rd=latest; break; fi
done
[[ -n "$wf" ]] || refuse "unmodelled argv"
printf '%s %s\n' "$wf" "$rd" >> "$FIX/served.log"
mode=ok
if [[ -f "$FIX/$wf.$rd.mode" ]]; then mode="$(< "$FIX/$wf.$rd.mode")"; fi
if [[ "$mode" == flaky:* ]]; then # fail the first time this read is served, then serve the fixture
  if [[ -f "$FIX/$wf.$rd.flaked" ]]; then mode=ok; else : > "$FIX/$wf.$rd.flaked"; mode="http:${mode#flaky:}:Flaky"; fi
fi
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
cat > "$BIN/sleep" <<'STUB'
#!/usr/bin/env bash
# Fake sleep: the script's only sleep is the 5s retry pause.
[[ "$#" -eq 1 && "$1" == 5 ]] || { printf 'REFUSED sleep: %s\n' "$*" >> "${STUB_FIX:?}/refusals.log"; exit 64; }
printf '%s\n' "$1" >> "$STUB_FIX/sleep.log"
STUB
cat > "$DBIN/date" <<'STUB'
#!/usr/bin/env bash
# Fake date: the script's only date call is `date -u +%s`.
[[ "$#" -eq 2 && "$1" == -u && "$2" == +%s ]] || { printf 'REFUSED date: %s\n' "$*" >> "${STUB_FIX:?}/refusals.log"; exit 64; }
mode=ok
[[ -f "$STUB_FIX/date.mode" ]] && mode="$(< "$STUB_FIX/date.mode")"
case "$mode" in
  ok) printf '%s\n' "${STUB_NOW:?}" ;;
  fail) printf 'date: clock unavailable\n' >&2; exit 1 ;;
  *) printf '%s\n' "$mode" ;;
esac
STUB
chmod +x "$BIN/gh" "$BIN/sleep" "$DBIN/date"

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
state_json() { # <basename> <state>
  printf '{"id":1,"node_id":"W_x","name":"CLA","path":".github/workflows/%s","state":"%s"}\n' "$1" "$2"
}
set_read() { printf '%s\n' "$3" > "${FIX:?}/$1.$2.json"; }      # <basename> <read> <body>
set_mode() { printf '%s\n' "$3" > "${FIX:?}/$1.$2.mode"; }      # <basename> <read> <mode>
sf_window() { # <basename> <count> <id> <created_at> <sha> [event]
  local ev="${6:-pull_request_target}" rd=window
  [[ "$ev" == issue_comment ]] && rd=comment
  set_read "$1" "$rd" "$(runs_json "$2" "$(run_obj "$3" completed '"startup_failure"' "$ev" "$4" "$5")")"
}
latest_run() { # <basename> <id> <conclusion> <created_at> <sha>
  set_read "$1" latest "$(runs_json 2500 "$(run_obj "$2" completed "\"$3\"" pull_request_target "$4" "$5")")"
}

ROW_N=0
FIX=""
SCRIPT_UNDER_TEST="$UNDER_TEST"
TOKEN_MODE="set"; TOKEN_VAL=fake-token
REPO_MODE="set"; REPO_VAL="$REPO_SLUG"
DATE_MODE=fake
STUB_SINCE_VAL="$EXPECTED_SINCE"
BASH_FLAGS=()
EXTRA_ENV=()
NEED=()
ABSENT=()
new_fix() {
  ROW_N=$((ROW_N + 1))
  FIX="$SUITE_TMP/row-$ROW_N"
  assert_fixture_dir "$FIX"
  mkdir -p "$FIX/tmp"
  : > "$FIX/calls.log"; : > "$FIX/refusals.log"; : > "$FIX/served.log"; : > "$FIX/sleep.log"
  set_read cla.yml control "$(runs_json 87 "$(run_obj 6001 completed '"startup_failure"' pull_request_target "$T_9D" "$SHA_B")")"
  local b
  for b in cla.yml cla-evidence.yml; do
    set_read "$b" state "$(state_json "$b" active)"
    set_read "$b" window "$(runs_json 0)"
    set_read "$b" comment "$(runs_json 0)"
    latest_run "$b" 7001 success "$T_1H" "$SHA_A"
  done
  SCRIPT_UNDER_TEST="$UNDER_TEST"
  TOKEN_MODE="set"; TOKEN_VAL=fake-token
  REPO_MODE="set"; REPO_VAL="$REPO_SLUG"
  DATE_MODE=fake
  STUB_SINCE_VAL="$EXPECTED_SINCE"
  BASH_FLAGS=()
  EXTRA_ENV=()
  NEED=()
  ABSENT=()
  ROW_SETUP_ERR=""
}

RUN_RC=0
run_script() { # [script-args...]
  local path="$BIN:$DBIN:$JQ_DIR:/usr/bin:/bin"
  [[ "$DATE_MODE" == real ]] && path="$BIN:$JQ_DIR:/usr/bin:/bin"
  local -a envv=(PATH="$path" HOME="$SUITE_TMP/home" TMPDIR="$FIX/tmp"
    STUB_FIX="$FIX" STUB_REPO="$REPO_SLUG" STUB_SINCE="$STUB_SINCE_VAL" STUB_NOW="$NOW_EPOCH")
  [[ "$TOKEN_MODE" == set ]] && envv+=(GH_TOKEN="$TOKEN_VAL")
  [[ "$REPO_MODE" == set ]] && envv+=(GH_REPO="$REPO_VAL")
  envv+=("${EXTRA_ENV[@]}")
  RUN_RC=0
  env -i "${envv[@]}" bash "${BASH_FLAGS[@]}" "$SCRIPT_UNDER_TEST" "$@" \
    > "$FIX/out.txt" 2> "$FIX/err.txt" || RUN_RC=$?
}

call_count() { local c; c="$(wc -l < "$FIX/calls.log")"; printf '%s' "${c//[!0-9]/}"; }

# row_problems <rc> <verdict> <calls> — prints the first problem found, nothing when the row holds.
row_problems() {
  local want_rc="$1" want_v="$2" want_calls="$3" last line needle leftover
  if [[ -n "$ROW_SETUP_ERR" ]]; then echo "setup: $ROW_SETUP_ERR"; return; fi
  if [[ -s "$FIX/refusals.log" ]]; then echo "fake refusals: $(squash "$FIX/refusals.log")"; return; fi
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
  # A response-derived value must never start a workflow-command line (::notice:: etc.), on either
  # stream: both land in the step log.
  if grep -q '^::' "$FIX/out.txt" "$FIX/err.txt"; then echo "a line starts with '::': $(squash "$FIX/out.txt")"; return; fi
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

check() { # <label> <rc-of-condition> [detail] — record a verdict from a [[ ]] / command result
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
# Instrument self-test (X0/X1): one row built to fail through expect(), one to pass through
# check(). Reported with printf + exit, never through fail(): a neutered pass()/fail()/row_problems
# cannot vouch for itself.
# ------------------------------------------------------------------------------------------------
new_fix
run_script
expect "X0 self-test (must fail: wants exit 99)" 99 clean 9 > /dev/null
check "X1 self-test (must pass)" 0 > /dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 || "$ASSERTED" -ne 2 ]]; then
  printf 'FATAL: instrument self-test: PASS=%s FAIL=%s ASSERTED=%s, want 1/1/2\n' "$PASS" "$FAIL" "$ASSERTED" >&2
  exit 1
fi
PASS=0; FAIL=0; ASSERTED=0

# ------------------------------------------------------------------------------------------------
# Harness self-checks (H1, H3)
# ------------------------------------------------------------------------------------------------
echo "--- harness ---"
new_fix
stub_direct() { # <label-file-suffix> <argv...> -> rc in STUB_RC
  local sfx="$1"; shift
  mkdir -p "$FIX/tmp/direct/gh"
  STUB_RC=0
  env -i PATH="$BIN:$JQ_DIR:/usr/bin:/bin" GH_HOST=github.com GH_TOKEN=fake-token STUB_FIX="$FIX" \
    TMPDIR="$FIX/tmp" GH_CONFIG_DIR="$FIX/tmp/direct/gh" \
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
# argv can be wrong: no -X GET, wrong repo path, status filter dropped, recomputed created=, an
# extra flag).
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
h3_probe "H3e a read with an extra --paginate flag is refused" api -X GET \
  "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" -f event=pull_request_target -f status=completed -F per_page=1 --paginate
h3_probe "H3f a control read on cla-evidence.yml is refused" api -X GET \
  "repos/$REPO_SLUG/actions/workflows/cla-evidence.yml/runs" -f event=pull_request_target -f status=startup_failure -F per_page=1

# ------------------------------------------------------------------------------------------------
# Verdict rows
# ------------------------------------------------------------------------------------------------
echo "--- verdicts ---"

# Clean control: exact argv for all nine reads, in order.
new_fix
run_script
expect "C1 both workflows clean: verdict=clean, exit 0, exactly 9 gh calls, no retry" 0 clean 9
argv_ok=1
argv_detail=""
printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/cla.yml/runs" -f event=pull_request_target \
  -f status=startup_failure -F per_page=1 > "$FIX/want-1.bin"
cmp -s "$FIX/want-1.bin" "$FIX/argv-1.bin" || { argv_ok=0; argv_detail+="call 1 (control) differs; "; }
i=1
for b in cla.yml cla-evidence.yml; do
  for rd in state window comment latest; do
    i=$((i + 1))
    case "$rd" in
      state) printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/$b" ;;
      window) printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/$b/runs" -f event=pull_request_target \
        -f status=startup_failure -f "created=>=2025-12-03T10:00:00Z" -F per_page=1 ;;
      comment) printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/$b/runs" -f event=issue_comment \
        -f status=startup_failure -f "created=>=2025-12-03T10:00:00Z" -F per_page=1 ;;
      latest) printf '%s\0' api -X GET "repos/$REPO_SLUG/actions/workflows/$b/runs" -f event=pull_request_target \
        -f status=completed -F per_page=1 ;;
    esac > "$FIX/want-$i.bin"
    if ! cmp -s "$FIX/want-$i.bin" "$FIX/argv-$i.bin"; then argv_ok=0; argv_detail+="call $i ($b $rd) differs; "; fi
  done
done
[[ -s "$FIX/sleep.log" ]] && { argv_ok=0; argv_detail+="slept on a clean run; "; }
if [[ "$argv_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "C1b the nine argv vectors are exact (-X GET, event, literal created=>=2025-12-03T10:00:00Z, status, per_page=1)" "$row_rc" "$argv_detail"

new_fix
latest_run cla.yml 7002 cancelled "$T_1D" "$SHA_A"
run_script
expect "P1 newest completed run cancelled, windows empty, 1 day old: clean" 0 clean 9

# Row 1: the window read alone shows drift.
new_fix
sf_window cla-evidence.yml 2 9002 "$T_10H" "$SHA_B"
NEED=("cla-startup-failure: drift $EVI past: 2 pull_request_target startup_failure in 26h; newest run 9002 at $T_10H head_sha $SHA_B; ages out at 2025-12-05T04:00:00Z")
run_script
expect "1/3 window total_count 2 on the second workflow, newest completed success: drift past" 1 drift 9

# R1: the issue_comment window (CLA signing comments refused at startup).
new_fix
sf_window cla.yml 3 9102 "$T_1H" "$SHA_A" issue_comment
NEED=("cla-startup-failure: drift $CLA past: 3 issue_comment startup_failure in 26h; newest run 9102 at $T_1H head_sha $SHA_A; ages out at 2025-12-05T13:00:00Z")
run_script
expect "R1a issue_comment window total_count 3, pull_request_target clean: drift past (issue_comment)" 1 drift 9

new_fix
set_mode cla-evidence.yml comment "http:403:Forbidden"
NEED=("cla-startup-failure: unverifiable $EVI: comment read failed http=403")
run_script
expect "R1b issue_comment window read 403: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml comment "$(runs_json 2)"
NEED=("cla-startup-failure: unverifiable $CLA: comment read shape")
run_script
expect "R1c issue_comment window total_count 2 with an empty array: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml comment "$(runs_json 1 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: comment read shape")
run_script
expect "R1d issue_comment window item with event pull_request_target (filter ignored): unverifiable" 2 unverifiable 9

# Row 2: the latest read alone shows drift.
new_fix
latest_run cla.yml 9003 startup_failure "$T_1D" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: newest completed pull_request_target run 9003 at $T_1D head_sha $SHA_A concluded startup_failure (0 in 26h); clears when a newer completed run is not startup_failure")
ABSENT=("ages out")
run_script
expect "2 window empty, newest completed run startup_failure 1 day ago: drift ongoing, no ages-out time" 1 drift 9

new_fix
latest_run cla.yml 9013 startup_failure "$T_9D" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: newest completed pull_request_target run 9013 at $T_9D head_sha $SHA_A concluded startup_failure (0 in 26h); clears when a newer completed run is not startup_failure")
run_script
expect "2c newest completed run startup_failure 9 days ago (older than STALE_DAYS): still drift ongoing" 1 drift 9

# Both arms at once: ongoing names the newest completed run and carries the window count.
new_fix
sf_window cla.yml 5 9004 "$T_10H" "$SHA_B"
latest_run cla.yml 9005 startup_failure "$T_1H" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: newest completed pull_request_target run 9005 at $T_1H head_sha $SHA_A concluded startup_failure (5 in 26h); clears when a newer completed run is not startup_failure")
ABSENT=(" past: ")
run_script
expect "2b window hit and newest completed startup_failure: one drift ongoing line on the newest run" 1 drift 9

# R7: a disabled workflow.
new_fix
set_read cla-evidence.yml state "$(state_json cla-evidence.yml disabled_manually)"
NEED=("cla-startup-failure: drift $EVI disabled: workflow state disabled_manually")
run_script
expect "R7a cla-evidence.yml state disabled_manually: drift disabled" 1 drift 9

new_fix
set_mode cla.yml state "http:404:Not Found"
NEED=("cla-startup-failure: unverifiable $CLA: state read failed http=404")
run_script
expect "R7b state read 404: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml state "$(state_json cla-evidence.yml active)"
NEED=("cla-startup-failure: unverifiable $CLA: state read shape")
run_script
expect "R7c state response for another workflow path: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml state '{"id":1,"path":".github/workflows/cla.yml","state":"active\n::notice::x"}'
NEED=("cla-startup-failure: unverifiable $CLA: state read shape")
ABSENT=("::notice::")
run_script
expect "R7d a state carrying a newline + ::notice:: is shape: unverifiable" 2 unverifiable 9

# R8: a skipped CLA job passes a required check.
new_fix
latest_run cla.yml 9201 skipped "$T_1H" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA skipped: newest completed pull_request_target run 9201 at $T_1H head_sha $SHA_A concluded skipped (a skipped required check counts as passing)")
run_script
expect "R8 newest completed pull_request_target run skipped: drift skipped" 1 drift 9

# R9: the positive control.
new_fix
set_read cla.yml control "$(runs_json 0)"
NEED=("cla-startup-failure: unverifiable control: no startup_failure run found at all (the status=startup_failure filter may no longer work)")
run_script
expect "R9a control total_count 0: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml control "$(runs_json 87 "$(run_obj 6002 completed '"success"' pull_request_target "$T_9D" "$SHA_B")")"
NEED=("cla-startup-failure: unverifiable control: control read shape")
run_script
expect "R9b control item conclusion success (filter ignored): unverifiable" 2 unverifiable 9

new_fix
set_mode cla.yml control "http:403:Forbidden"
NEED=("cla-startup-failure: unverifiable control: control read failed http=403")
run_script
expect "R9c control read 403: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml control "$(runs_json 0)"
sf_window cla.yml 1 9301 "$T_10H" "$SHA_A"
run_script
expect "R9d control empty while a member shows drift: drift outranks the control" 1 drift 9

# Row 4: a failed read is never parsed; 5xx/429/unknown are retried once, 4xx are not.
new_fix
set_mode cla-evidence.yml window "http:403:Forbidden"
set_read cla-evidence.yml window "$(runs_json 1 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $EVI: window read failed http=403")
# The JSON error body on stdout is never parsed or echoed (gh's own stderr line is, as a diag).
ABSENT=('"message"')
run_script
expect "4 window read exit 1 + JSON body + (HTTP 403): unverifiable, http=403, no retry" 2 unverifiable 9
if [[ ! -s "$FIX/sleep.log" ]]; then row_rc=0; else row_rc=1; fi
check "4a a 403 is not retried (no sleep)" "$row_rc" "sleep.log: $(squash "$FIX/sleep.log")"

new_fix
set_mode cla-evidence.yml window net
NEED=("cla-startup-failure: unverifiable $EVI: window read failed http=unknown")
run_script
expect "4b window read network failure twice (no (HTTP nnn) line): http=unknown after one retry" 2 unverifiable 10

new_fix
set_mode cla.yml latest "http:404:Not Found"
NEED=("cla-startup-failure: unverifiable $CLA: latest read failed http=404")
run_script
expect "4c latest read 404: unverifiable, http=404" 2 unverifiable 9
if grep -qFx 'cla-startup-failure: diag latest: gh: Not Found (HTTP 404)' "$FIX/err.txt"; then row_rc=0; else row_rc=1; fi
check "4d the failed read's gh error line reaches stderr as a diag line" "$row_rc" "stderr: $(squash "$FIX/err.txt")"

new_fix
set_mode cla.yml window "flaky:502"
run_script
expect "4e window read 502 once, then served: retried, clean, 10 calls" 0 clean 10
if [[ "$(< "$FIX/sleep.log")" == 5 ]]; then row_rc=0; else row_rc=1; fi
check "4f the retry slept exactly once, 5s" "$row_rc" "sleep.log: $(squash "$FIX/sleep.log")"

new_fix
set_mode cla-evidence.yml latest "flaky:429"
run_script
expect "4g latest read 429 once, then served: retried, clean" 0 clean 10

# Row 7 / consistency.
new_fix
set_read cla.yml window "$(runs_json 1)"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "7 window total_count 1 with an empty array: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml window "$(runs_json 0 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "7b window total_count 0 with a non-empty array: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml latest "$(runs_json 1)"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "7c latest total_count 1 with an empty array: unverifiable" 2 unverifiable 9

# Row 8: a window item the filter should have excluded.
new_fix
set_read cla.yml window "$(runs_json 1 "$(run_obj 1 completed '"success"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "8a window item conclusion success (filter ignored): unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml window "$(runs_json 1 "$(run_obj 1 completed '"startup_failure"' pull_request "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "8b window item event pull_request (filter ignored): unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml window '{"total_count":0,"workflow_runs":{}}'
run_script
expect "8c workflow_runs is an object: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml window '{"total_count":"0","workflow_runs":[]}'
run_script
expect "8d total_count is a string: unverifiable" 2 unverifiable 9

new_fix
set_read cla.yml latest "$(runs_json 2500 "$(run_obj 1 completed '"success"' push "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "8e latest item event push (filter ignored): unverifiable" 2 unverifiable 9

new_fix
sf_window cla.yml 1 9011 "$T_3D" "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
ABSENT=(" past: ")
run_script
expect "8f window item created 3 days ago (created filter ignored): unverifiable, not drift" 2 unverifiable 9

# Row 10.
new_fix
set_read cla.yml latest "$(runs_json 2500 "$(run_obj 1 queued null pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "10 latest item status queued: unverifiable" 2 unverifiable 9

# Row 11: absence of evidence is never clean.
new_fix
set_read cla.yml latest "$(runs_json 0)"
NEED=("CLA checks may not be running: no completed pull_request_target run for $CLA since never")
run_script
expect "11 zero completed runs: no-evidence, exit 3" 3 no-evidence 9

# Row 12: the STALE_DAYS=2 boundary pair (R2).
new_fix
latest_run cla-evidence.yml 7003 success "$T_2D1H" "$SHA_A"
NEED=("CLA checks may not be running: no completed pull_request_target run for $EVI since $T_2D1H")
run_script
expect "12a newest completed run 2d1h old: no-evidence" 3 no-evidence 9

new_fix
latest_run cla-evidence.yml 7004 success "$T_1D23H" "$SHA_A"
run_script
expect "12b newest completed run 1d23h old: clean" 0 clean 9

# Row 13 / 14: precedence.
new_fix
sf_window cla.yml 1 9006 "$T_10H" "$SHA_A"
set_mode cla-evidence.yml window "http:404:Not Found"
NEED=("cla-startup-failure: drift $CLA past: 1 pull_request_target startup_failure in 26h; newest run 9006 at $T_10H head_sha $SHA_A; ages out at 2025-12-05T04:00:00Z")
run_script
expect "13 one member drift + the other 404: drift outranks unverifiable" 1 drift 9
first_line=""
{ IFS= read -r first_line < "$FIX/out.txt"; } 2> /dev/null
if [[ "$first_line" == "cla-startup-failure: drift "* ]]; then row_rc=0; else row_rc=1; fi
check "13b the drift finding is the first output line (the wrapper's annotation reads it)" "$row_rc" "first line: $first_line"

new_fix
sf_window cla.yml 1 9007 "$T_10H" "$SHA_A"
set_mode cla.yml latest "http:500:Internal Server Error"
NEED=("cla-startup-failure: drift $CLA past: 1 pull_request_target startup_failure in 26h; newest run 9007 at $T_10H head_sha $SHA_A; ages out at 2025-12-05T04:00:00Z")
run_script
expect "14 window shows drift while the latest read fails (after one retry): drift" 1 drift 10

new_fix
set_mode cla.yml window "http:502:Bad Gateway"
latest_run cla.yml 9008 startup_failure "$T_1D" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA ongoing: newest completed pull_request_target run 9008 at $T_1D head_sha $SHA_A concluded startup_failure (<invalid> in 26h); clears when a newer completed run is not startup_failure")
run_script
expect "14b window read fails while the newest completed run is startup_failure: drift ongoing" 1 drift 10

new_fix
set_read cla.yml latest "$(runs_json 0)"
set_mode cla-evidence.yml latest "http:403:Forbidden"
run_script
expect "14c no-evidence + unverifiable: unverifiable outranks no-evidence" 2 unverifiable 9

new_fix
latest_run cla.yml 9009 skipped "$T_1H" "$SHA_A"
sf_window cla.yml 1 9010 "$T_10H" "$SHA_B" issue_comment
set_read cla.yml state "$(state_json cla.yml disabled_inactivity)"
run_script
expect "14d disabled + skipped + issue_comment drift on one workflow: one line each" 1 drift 9
if [[ "$(grep -c '^cla-startup-failure: drift ' "$FIX/out.txt")" == 3 ]] \
   && grep -qF "drift $CLA disabled: workflow state disabled_inactivity" "$FIX/out.txt" \
   && grep -qF "drift $CLA skipped: " "$FIX/out.txt" \
   && grep -qF "drift $CLA past: 1 issue_comment " "$FIX/out.txt"; then row_rc=0; else row_rc=1; fi
check "14e the three drift kinds are each reported" "$row_rc" "out: $(squash "$FIX/out.txt")"

# Row 15: credentials and repo checked before any gh call.
new_fix
TOKEN_MODE="set"; TOKEN_VAL=""
run_script
expect "15a empty GH_TOKEN: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
TOKEN_MODE="unset"
NEED=("cla-startup-failure: unverifiable token: GH_TOKEN is empty or unset (locally: GH_TOKEN=\$(gh auth token))")
run_script
expect "15b unset GH_TOKEN: unverifiable, zero gh calls, names the local remedy" 2 unverifiable 0
new_fix
REPO_MODE="set"; REPO_VAL=""
run_script
expect "15c empty GH_REPO: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
REPO_MODE="unset"
run_script
expect "15d unset GH_REPO: unverifiable, zero gh calls" 2 unverifiable 0

# R5: hostile gh configuration in the inherited environment never reaches gh.
new_fix
mkdir -p "$FIX/hostile-gh"
EXTRA_ENV=(GH_CONFIG_DIR="$FIX/hostile-gh" GH_ENTERPRISE_TOKEN=ent-x GITHUB_ENTERPRISE_TOKEN=ent-y)
run_script
expect "R5 inherited GH_CONFIG_DIR + enterprise tokens are replaced before gh runs: clean" 0 clean 9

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
expect "17a created_at carrying a newline + ::notice:: is <invalid> and unverifiable" 2 unverifiable 9

new_fix
sf_window cla.yml 1 9009 '2025-12-04T02:00:00Z\n::notice::x' "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape created_at <invalid>")
ABSENT=("::notice::")
run_script
expect "17b a malformed window created_at is <invalid> and unverifiable" 2 unverifiable 9

new_fix
sf_window cla.yml 1 9010 "$T_10H" 'DEADBEEF::notice::x'
NEED=("cla-startup-failure: drift $CLA past: 1 pull_request_target startup_failure in 26h; newest run 9010 at $T_10H head_sha <invalid>; ages out at 2025-12-05T04:00:00Z")
ABSENT=("DEADBEEF")
run_script
expect "17c head_sha not 40-hex prints <invalid>" 1 drift 9

new_fix
sf_window cla.yml 1 '"12;rm"' "$T_10H" "$SHA_A"
NEED=("cla-startup-failure: drift $CLA past: 1 pull_request_target startup_failure in 26h; newest run <invalid> at $T_10H head_sha $SHA_A; ages out at 2025-12-05T04:00:00Z")
ABSENT=("12;rm")
run_script
expect "17d a non-numeric run id prints <invalid>" 1 drift 9

new_fix
set_read cla.yml latest "$(runs_json 2500 "$(run_obj 7006 completed '"success"' pull_request_target '2025-13-45T99:99:99Z' "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape created_at <invalid>")
run_script
expect "17e a created_at that matches the pattern but does not parse: unverifiable" 2 unverifiable 9

# R6: values that would wrap or break bash arithmetic are a read shape, never clean.
new_fix
set_read cla.yml window "$(runs_json 18446744073709551616 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "R6a window total_count 2^64: unverifiable, never clean" 2 unverifiable 9

new_fix
set_read cla.yml window "$(runs_json 1e300 "$(run_obj 1 completed '"startup_failure"' pull_request_target "$T_1H" "$SHA_A")")"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "R6b window total_count 1e300: unverifiable" 2 unverifiable 9

new_fix
latest_run cla.yml 7008 success '9999-01-01T00:00:00Z' "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "R6c newest run epoch longer than 10 digits: unverifiable" 2 unverifiable 9

# Row 18: per-read jq failure / empty stdout is never zero.
new_fix
set_read cla.yml window '{"total_count":'
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "18a truncated JSON on the window read: unverifiable" 2 unverifiable 9
new_fix
set_read cla.yml latest '{"total_count":'
NEED=("cla-startup-failure: unverifiable $CLA: latest read shape")
run_script
expect "18b truncated JSON on the latest read: unverifiable" 2 unverifiable 9
new_fix
set_mode cla-evidence.yml window empty
NEED=("cla-startup-failure: unverifiable $EVI: window read shape")
run_script
expect "18c gh exit 0 with empty stdout on the window read: unverifiable" 2 unverifiable 9
new_fix
set_mode cla-evidence.yml latest empty
NEED=("cla-startup-failure: unverifiable $EVI: latest read shape")
run_script
expect "18d gh exit 0 with empty stdout on the latest read: unverifiable" 2 unverifiable 9
new_fix
set_read cla.yml window "$(runs_json 0)$(runs_json 0)"
NEED=("cla-startup-failure: unverifiable $CLA: window read shape")
run_script
expect "18e two JSON documents on one read: unverifiable" 2 unverifiable 9

# Row 19: the EXIT trap owns every exit that did not go through finish().
new_fix
mk_copy finish-unmarked 's|^  FINISHED=1$|  FINISHED=0|'
run_script
expect "19b finish() exits without marking FINISHED: the EXIT trap reports unverifiable, exit 2" 2 unverifiable 9

# Row 20: the clock (R3: read from `date -u +%s`, validated as 10 digits).
new_fix
printf 'abc\n' > "$FIX/date.mode"
NEED=("cla-startup-failure: unverifiable $CLA: clock" "cla-startup-failure: unverifiable $EVI: clock")
run_script
expect "20a date prints abc: unverifiable (clock), zero gh calls" 2 unverifiable 0
new_fix
printf '176484960\n' > "$FIX/date.mode"
run_script
expect "20b a 9-digit clock: unverifiable, zero gh calls" 2 unverifiable 0
new_fix
printf 'fail\n' > "$FIX/date.mode"
run_script
expect "20d date exits 1: unverifiable, zero gh calls" 2 unverifiable 0
if grep -qFx 'cla-startup-failure: diag date: date: clock unavailable' "$FIX/err.txt"; then row_rc=0; else row_rc=1; fi
check "20e the date failure reaches stderr as a diag line" "$row_rc" "stderr: $(squash "$FIX/err.txt")"
new_fix
latest_run cla.yml 7007 success "$T_FUTURE" "$SHA_A"
NEED=("cla-startup-failure: unverifiable $CLA: clock")
run_script
expect "20c newest run dated after the clock: unverifiable (clock)" 2 unverifiable 9

# R0: the real /usr/bin/date. Fixtures are dated 2025, so the newest run is stale: no-evidence. The
# window argv must carry now-26h from the real clock.
new_fix
DATE_MODE=real
STUB_SINCE_VAL=ANY
r0_before="$(date -u +%s)"
run_script
r0_after="$(date -u +%s)"
expect "R0 real date: the script reads the system clock (stale 2025 fixtures: no-evidence)" 3 no-evidence 9
r0_created="$(tr '\0' '\n' < "$FIX/argv-4.bin" | sed -n 's/^created=>=//p')"
# shellcheck disable=SC2016 # a jq program: $t is a jq variable
r0_epoch="$("$REAL_JQ" -nr --arg t "$r0_created" '$t | fromdateiso8601' 2> /dev/null)"
if [[ "$r0_epoch" =~ ^[0-9]+$ ]] && (( r0_epoch >= r0_before - 93600 && r0_epoch <= r0_after - 93600 )); then
  row_rc=0; else row_rc=1; fi
check "R0b the real-clock window starts exactly 26h before the run" "$row_rc" \
  "created=$r0_created before=$r0_before after=$r0_after"

# Row 21: a signal mid-run.
new_fix
set_mode cla.yml window term
run_script
sig_last=""
while IFS= read -r line; do sig_last="$line"; done < "$FIX/out.txt"
leftover="$(find "$FIX/tmp" -mindepth 1 -maxdepth 1 -print -quit)"
# Never 0/1/3 (the wrapper's clean/drift/no-evidence codes); the EXIT trap prints the verdict.
case "$RUN_RC" in 0 | 1 | 3) sig_ok=0 ;; *) sig_ok=1 ;; esac
[[ "$sig_last" == "verdict=unverifiable" && -z "$leftover" ]] || sig_ok=0
if [[ "$sig_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "21 SIGTERM from the fake gh: last line verdict=unverifiable, exit not 0/1/3, scratch removed" "$row_rc" \
  "rc=$RUN_RC last='$sig_last' leftover='$leftover'"

# Usage: any argument.
new_fix
run_script --print-watched
if [[ "$RUN_RC" -eq 64 && "$(call_count)" == 0 ]]; then row_rc=0; else row_rc=1; fi
check "M2 any argument (even the retired --print-watched) exits 64 before any gh call" "$row_rc" "rc=$RUN_RC"

# ------------------------------------------------------------------------------------------------
# Canonical pin (P2 live, P3 must-FAIL controls) and the job-name contract (P4)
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
# watched_from <script> <out-file> — WATCHED as one path per line, read from the script's single
# `readonly -a WATCHED=(...)` line; fails when the line is missing or WATCHED is assigned elsewhere.
watched_from() {
  local line
  [[ "$(grep -cE '^[^#]*WATCHED=' "$1")" == 1 ]] || return 1
  line="$(grep -E '^readonly -a WATCHED=\(.*\)$' "$1")" || return 1
  line="${line#readonly -a WATCHED=(}"
  line="${line%)}"
  tr ' ' '\n' <<< "$line" > "$2"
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
wf_rc=0
watched_from "$UNDER_TEST" "$FIX/watched.txt" || wf_rc=$?
pin_rc=0
canonical_pin "$REAL_CANONICAL" "$FIX/watched.txt" > "$FIX/pin-msg.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]]; then cat "$FIX/pin-msg.txt"; fi
if [[ "$wf_rc" -eq 0 && "$pin_rc" -eq 0 ]]; then row_rc=0; else row_rc=1; fi
check "P2 live pin: the single WATCHED line is exactly the CLA pair and inside the real canonical includes" "$row_rc" \
  "watched_from rc=$wf_rc pin rc=$pin_rc"

new_fix
mk_copy short-watched 's|^readonly -a WATCHED=(\.github/workflows/cla\.yml \.github/workflows/cla-evidence\.yml)$|readonly -a WATCHED=(.github/workflows/cla.yml)|'
watched_from "$SCRIPT_UNDER_TEST" "$FIX/watched-short.txt"
pin_rc=0
canonical_pin "$REAL_CANONICAL" "$FIX/watched-short.txt" > "$FIX/pin-msg-p3c.txt" || pin_rc=$?
if [[ -z "$ROW_SETUP_ERR" && "$pin_rc" -ne 0 ]] && grep -qF 'WATCHED is not exactly' "$FIX/pin-msg-p3c.txt"; then row_rc=0; else row_rc=1; fi
check "P3c control: a script with a one-path WATCHED line FAILS the exactly-two pin" "$row_rc" "pin rc=$pin_rc $ROW_SETUP_ERR"

new_fix
mk_copy second-watched 's|^readonly STALE_DAYS=2$|readonly STALE_DAYS=2; WATCHED=(.github/workflows/cla.yml)|'
wf_rc=0
watched_from "$SCRIPT_UNDER_TEST" "$FIX/watched-2.txt" || wf_rc=$?
if [[ -z "$ROW_SETUP_ERR" && "$wf_rc" -ne 0 ]]; then row_rc=0; else row_rc=1; fi
check "P3d control: a second WATCHED assignment FAILS the single-line pin" "$row_rc" "rc=$wf_rc $ROW_SETUP_ERR"

"$REAL_JQ" '{repository, renamed_policies: .policies}' "$REAL_CANONICAL" > "$FIX/syn-renamed.json"
pin_rc=0
canonical_pin "$FIX/syn-renamed.json" "$SUITE_TMP/row-$((ROW_N - 2))/watched.txt" > "$FIX/pin-msg-p3.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]] && grep -qF 'Removal checklist' "$FIX/pin-msg-p3.txt" && grep -qF 'canonical shape' "$FIX/pin-msg-p3.txt"; then row_rc=0; else row_rc=1; fi
check "P3 control: a synthesized canonical with .policies renamed FAILS the pin with the removal checklist" "$row_rc" \
  "pin rc=$pin_rc msg: $(squash "$FIX/pin-msg-p3.txt")"

"$REAL_JQ" '.policies |= map(.conditions.workflow_path.include -= [".github/workflows/cla-evidence.yml"])' \
  "$REAL_CANONICAL" > "$FIX/syn-migrated.json"
pin_rc=0
canonical_pin "$FIX/syn-migrated.json" "$SUITE_TMP/row-$((ROW_N - 2))/watched.txt" > "$FIX/pin-msg-p3b.txt" || pin_rc=$?
if [[ "$pin_rc" -ne 0 ]] && grep -qF 'not in any canonical' "$FIX/pin-msg-p3b.txt"; then row_rc=0; else row_rc=1; fi
check "P3b control: a synthesized canonical without cla-evidence.yml FAILS the membership pin" "$row_rc" \
  "pin rc=$pin_rc msg: $(squash "$FIX/pin-msg-p3b.txt")"

# P4: the required-check contexts the ruleset waits on are the job keys the CLA workflows run, and
# each job still runs on pull_request_target. A rename or a de-triggering `if:` makes every PR wait
# on a check that never arrives (or pass on a skip), and the run-outcome check above reads clean.
RULESET="$REPO_ROOT/infra/github/ruleset-cla-required.tf"
job_contract() { # <workflow-file> <job-key> -> 0 when the job exists and its if: names pull_request_target
  awk -v key="  $2:" '
    $0 == key { injob = 1; next }
    injob && /^  [^ #]/ { injob = 0 }
    injob && /^    if:/ { inif = 1 }
    injob && inif && /github\.event_name == .pull_request_target./ { found = 1 }
    injob && inif && /^    [a-z-]+:/ && !/^    if:/ { inif = 0 }
    END { exit found ? 0 : 1 }' "$1"
}
p4_ok=1
p4_why=""
for pair in "cla.yml cla-check" "cla-evidence.yml cla-evidence"; do
  f="${pair% *}"; k="${pair#* }"
  job_contract "$REPO_ROOT/.github/workflows/$f" "$k" || { p4_ok=0; p4_why+="$f has no job '$k' whose if: names pull_request_target; "; }
  grep -qE "^[[:space:]]*context[[:space:]]*=[[:space:]]*\"$k\"$" "$RULESET" || { p4_ok=0; p4_why+="ruleset has no context \"$k\"; "; }
done
if [[ "$p4_ok" -eq 1 ]]; then row_rc=0; else row_rc=1; fi
check "P4 the ruleset's CLA contexts are the CLA workflows' job keys, each run on pull_request_target" "$row_rc" "$p4_why"

new_fix
sed 's/^  cla-check:$/  cla-check-renamed:/' "$REPO_ROOT/.github/workflows/cla.yml" > "$FIX/cla-renamed.yml"
if cmp -s "$REPO_ROOT/.github/workflows/cla.yml" "$FIX/cla-renamed.yml"; then row_rc=1
elif job_contract "$FIX/cla-renamed.yml" cla-check; then row_rc=1; else row_rc=0; fi
check "P4b control: a renamed cla-check job FAILS the job-name contract" "$row_rc"

# ------------------------------------------------------------------------------------------------
# H2: anti-vacuity floor and accounting. Reported with printf + exit DIRECTLY, never through
# fail(): the X0/X1 self-test above covers a neutered pass()/fail()/row_problems; this covers a
# truncated battery.
# ------------------------------------------------------------------------------------------------
if [[ "$((PASS + FAIL))" -ne "$ASSERTED" ]]; then
  printf '\n[FATAL] accounting: PASS=%d + FAIL=%d != %d rows asserted (a verdict helper is neutered).\n' \
    "$PASS" "$FAIL" "$ASSERTED" >&2
  exit 1
fi
MIN_ROWS=90
if [[ "$((PASS + FAIL))" -lt "$MIN_ROWS" ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d row(s) recorded a verdict, floor is %d.\n' "$((PASS + FAIL))" "$MIN_ROWS" >&2
  exit 1
fi

echo "=== Results: $PASS passed, $FAIL failed ($ASSERTED rows) ==="
[[ "$FAIL" -eq 0 ]]
