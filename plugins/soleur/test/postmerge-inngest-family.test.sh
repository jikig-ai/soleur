#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # A && B || why is the assertion idiom; jq programs are single-quoted on purpose
# Suite for plugins/soleur/skills/postmerge/scripts/inngest-open-incidents.sh -- Guard 3 of the
# plan's Guard Contract (knowledge-base/project/plans/archive/20261204-171624-2026-12-04-fix-retro-13415-batch-proposals-and-13494-plan.md):
# postmerge P3.5 prints every open issue carrying ANY `ci/inngest-*` label, once each, as one
# sanitized line, and prints a could-not-read line instead of nothing when a read fails.
#
# ── THE SEAM ─────────────────────────────────────────────────────────────────────────────────
# `gh` is a PATH stub that answers exactly the two argv shapes the script is meant to send and
# refuses anything else with exit 64, appending the argv to $REFUSAL_LOG. Every row asserts that
# log is empty, so a dropped `--state open`, a missing limit or an extra `--jq` is a red row rather
# than a could-not-read line that happens to match.
#
# The stub is QUERY-AWARE: it parses the `label:"a","b",...` list out of `--search` and returns
# only the fixture issues that are open and carry at least one of those labels. A stub that
# ignored the query would print every fixture issue under a hardcoded-label mutant, and R1/R2
# would pass for the wrong reason. It does not apply `--jq` itself: `label list` fixtures are
# already the post-`--jq` shape (one name per line), and `issue list` is sent WITHOUT `--jq`.
#
# R1's label fixture is the live `gh label list --search ci/inngest-` capture of 2026-12-04
# (16 names, in gh's order); issue fixtures are synthesized.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/../skills/postmerge/scripts/inngest-open-incidents.sh"

passes=0; fails=0; CASES_RUN=0; FAILED=()
pass() { passes=$((passes + 1)); echo "  PASS: $1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); echo "  FAIL: $1" >&2; }

# Instrument self-test: drive pass() and fail() once each and require both to record. A
# neutered helper exits here, before any row can go quiet behind it.
_iv_p="$passes"; _iv_f="$fails"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$passes" -ne $((_iv_p + 1)) || "$fails" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] instrument self-test: the verdict helpers did not both record\n' >&2; exit 1
fi
passes=0; fails=0; FAILED=(); CASES_RUN=0

[[ -f "$SUT" ]] || { echo "[FATAL] SUT not found at $SUT" >&2; exit 1; }
command -v jq >/dev/null || { echo "[FATAL] jq required" >&2; exit 1; }
TIMEOUT_BIN="$(command -v timeout)" || { echo "[FATAL] timeout(1) required" >&2; exit 1; }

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

SANDBOX="$(mktemp -d)" || { echo "[FATAL] mktemp failed" >&2; exit 1; }
assert_fixture_dir "$SANDBOX"
trap 'rm -rf "$SANDBOX"' EXIT

# ── the stub ────────────────────────────────────────────────────────────────────────────────
BIN="$SANDBOX/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'GH'
#!/usr/bin/env bash
# gh PATH stub. Fixtures under $FX: labels.txt (post---jq label names), labels.fail,
# issues.json (every fixture issue, each with a "state"), issues.fail.
printf '%s\n' "$*" >> "$STUB_LOG"
refuse() { printf '%s\n' "$*" >> "$REFUSAL_LOG"; echo "gh stub: unexpected argv: $*" >&2; exit 64; }
if [[ $# -eq 10 && "$1" == label && "$2" == list && "$3" == --search && "$4" == ci/inngest- \
      && "$5" == --limit && "$6" == 200 && "$7" == --json && "$8" == name \
      && "$9" == --jq && "${10}" == '.[].name' ]]; then
  [[ -f "$FX/labels.fail" ]] && { echo "gh stub: label list failed" >&2; exit 1; }
  cat "$FX/labels.txt"; exit 0
fi
if [[ $# -eq 10 && "$1" == issue && "$2" == list && "$3" == --state && "$4" == open \
      && "$5" == -L && "$6" == 100 && "$7" == --search \
      && "$9" == --json && "${10}" == number,title,createdAt,labels ]]; then
  q="$8"
  [[ "$q" =~ ^label:\"[^\",]+\"(,\"[^\",]+\")*$ ]] || refuse "$@"
  [[ -f "$FX/issues.fail" ]] && { echo "gh stub: issue search failed" >&2; exit 1; }
  IFS=, read -ra parts <<<"${q#label:}"
  wanted='[]'
  for p in "${parts[@]}"; do
    wanted="$(jq -c --arg l "${p//\"/}" '. + [$l]' <<<"$wanted")"
  done
  jq -c --argjson w "$wanted" \
    '[.[] | select(.state == "open") | select(any(.labels[].name; . as $n | $w | index($n))) | del(.state)]' \
    "$FX/issues.json"
  exit 0
fi
refuse "$@"
GH
chmod +x "$BIN/gh"

LIVE_LABELS='ci/inngest-down
ci/inngest-rls
ci/inngest-dedicated-host
ci/inngest-restart-exhausted
ci/inngest-probe-unavailable
ci/inngest-pool-probe
ci/inngest-gate-witness
ci/inngest-no-live-scheduler
ci/guard-broken
inngest-pin-drift
ci/main-broken
bot-fix/verified
domain/engineering
ci/auth-broken
bot-fix/reverted
ci/realtime-broken'

# issue <n> <state> <title> <label>... -> one JSON object
issue() {
  local n="$1" st="$2" t="$3"; shift 3
  jq -cn --argjson n "$n" --arg s "$st" --arg t "$t" '$ARGS.positional as $l
    | {number: $n, state: $s, title: $t, createdAt: "2026-12-03T10:00:00Z",
       labels: [$l[] | {name: .}]}' --args "$@"
}

mkrow() { # <name> <labels-text> <issues-json-array> -> sets ROW
  ROW="$SANDBOX/rows/$1"; assert_fixture_dir "$ROW"
  rm -rf "$ROW"; mkdir -p "$ROW"
  printf '%s\n' "$2" > "$ROW/labels.txt"
  printf '%s\n' "$3" > "$ROW/issues.json"
}

run() { # [sut-args...] against $ROW
  assert_fixture_dir "$ROW"
  : > "$ROW/log"; : > "$ROW/refused"
  env FX="$ROW" STUB_LOG="$ROW/log" REFUSAL_LOG="$ROW/refused" PATH="$BIN:$PATH" \
    "$TIMEOUT_BIN" 30 "$BASH" "$SUT" "$@" > "$ROW/out" 2> "$ROW/err"
  echo $? > "$ROW/rc"
}

why() { echo "      why: $*" >&2; return 1; }
case_ok() { CASES_RUN=$((CASES_RUN + 1)); if "${@:2}"; then pass "$1"; else fail "$1"; fi; }
rc_is()      { [[ "$(cat "$ROW/rc")" == "$1" ]] || why "rc=$(cat "$ROW/rc"), want $1; err: $(head -2 "$ROW/err")"; }
out_is()     { [[ "$(cat "$ROW/out")" == "$1" ]] || why "stdout is not exactly: $1 -- got: $(head -3 "$ROW/out")"; }
out_empty()  { [[ ! -s "$ROW/out" ]] || why "stdout not empty: $(head -3 "$ROW/out")"; }
out_has()    { grep -Fq -- "$1" "$ROW/out" || why "stdout lacks: $1 -- got: $(head -3 "$ROW/out")"; }
out_lacks()  { ! grep -Fq -- "$1" "$ROW/out" || why "stdout holds: $1"; }
out_lines()  { local n; n="$(grep -c '' "$ROW/out")"; [[ "$n" == "$1" ]] || why "want $1 stdout line(s), got $n"; }
lines_naming() { local n; n="$(grep -cF -- "$1" "$ROW/out")"; [[ "$n" == "$2" ]] || why "want $2 line(s) naming $1, got $n"; }
no_refusal() { [[ ! -s "$ROW/refused" ]] || why "stub refused argv: $(head -1 "$ROW/refused")"; }
calls()      { local n; n="$(grep -c "^$1 " "$ROW/log")"; [[ "$n" == "$2" ]] || why "want $2 '$1' call(s), got $n"; }
query()      { grep '^issue list ' "$ROW/log" | head -1; }
query_has()  { grep -Fq -- "$1" <<<"$(query)" || why "issue-search argv lacks $1: $(query)"; }
query_lacks(){ ! grep -Fq -- "$1" <<<"$(query)" || why "issue-search argv names $1: $(query)"; }

# ── harness self-test: the stub refuses an argv the script must not send ─────────────────────
echo "== harness"
mkrow H1 "$LIVE_LABELS" '[]'
env FX="$ROW" STUB_LOG="$ROW/log" REFUSAL_LOG="$ROW/refused" "$BIN/gh" issue list --label ci/inngest-down \
  >/dev/null 2>&1
h_rc=$?
case_ok "H1 stub exits 64 on an unexpected argv" test "$h_rc" -eq 64
case_ok "H1 stub logs the refusal" test -s "$ROW/refused"

# ── rows ────────────────────────────────────────────────────────────────────────────────────
echo "== R1 approved case: an issue labelled only ci/inngest-dedicated-host"
mkrow R1 "$LIVE_LABELS" "[$(issue 9001 open 'dedicated host link down' ci/inngest-dedicated-host)]"
run
case_ok "R1 rc 0" rc_is 0
case_ok "R1 names #9001" out_has '#9001'
case_ok "R1 names ci/inngest-dedicated-host" out_has 'ci/inngest-dedicated-host'
case_ok "R1 advisory line shape" out_is 'ADVISORY: open inngest incident #9001 [ci/inngest-dedicated-host] dedicated host link down (opened 2026-12-03T10:00:00Z) — read it before reporting that armed reminders or scheduled crons ran.'
case_ok "R1 no stub refusal" no_refusal

echo "== R1b no hardcoded label list"
mkrow R1b "$LIVE_LABELS
ci/inngest-zz-fixture" "[$(issue 9005 open 'fixture-only family label' ci/inngest-zz-fixture)]"
run
case_ok "R1b rc 0" rc_is 0
case_ok "R1b query names the listed fixture label" query_has '"ci/inngest-zz-fixture"'
case_ok "R1b prints its issue" out_has '#9005 [ci/inngest-zz-fixture]'
case_ok "R1b no stub refusal" no_refusal

echo "== R2 second member"
mkrow R2 "$LIVE_LABELS" "[$(issue 9002 open 'inngest down' ci/inngest-down),$(issue 9003 open 'no live scheduler' ci/inngest-no-live-scheduler)]"
run
case_ok "R2 rc 0" rc_is 0
case_ok "R2 prints #9002" out_has '#9002 [ci/inngest-down]'
case_ok "R2 prints #9003" out_has '#9003 [ci/inngest-no-live-scheduler]'
case_ok "R2 two lines" out_lines 2
case_ok "R2 no stub refusal" no_refusal

echo "== R3 an issue with two family labels prints once, from one search"
mkrow R3 "$LIVE_LABELS" "[$(issue 9004 open 'down and rls' ci/inngest-down ci/inngest-rls priority/p1-high)]"
run
case_ok "R3 rc 0" rc_is 0
case_ok "R3 exactly one line names #9004" lines_naming '#9004' 1
case_ok "R3 both family labels, no others" out_has '#9004 [ci/inngest-down, ci/inngest-rls] down and rls'
case_ok "R3 exactly one issue list call" calls 'issue list' 1
case_ok "R3 exactly one label list call" calls 'label list' 1
case_ok "R3 no stub refusal" no_refusal

echo "== R4 exact prefix: fuzzy search hits are not queried"
mkrow R4 "$LIVE_LABELS
ci/inngest" "[$(issue 9006 open 'down' ci/inngest-down),$(issue 8001 open 'guard broken' ci/guard-broken),$(issue 8002 open 'bare prefix' ci/inngest)]"
run
case_ok "R4 rc 0" rc_is 0
case_ok "R4 query lacks ci/guard-broken" query_lacks '"ci/guard-broken"'
case_ok "R4 query lacks inngest-pin-drift" query_lacks '"inngest-pin-drift"'
case_ok "R4 query lacks ci/main-broken" query_lacks '"ci/main-broken"'
case_ok "R4 query lacks the bare ci/inngest" query_lacks '"ci/inngest"'
case_ok "R4 query still names a family label" query_has '"ci/inngest-down"'
case_ok "R4 non-family issues do not print" out_lines 1
case_ok "R4 no stub refusal" no_refusal

echo "== R5 no open incidents (must-PASS)"
mkrow R5 "$LIVE_LABELS" "[$(issue 9007 closed 'old outage' ci/inngest-down),$(issue 8003 open 'other' ci/main-broken)]"
case_ok "R5 precondition: label fixture serves a family label" grep -q '^ci/inngest-' "$ROW/labels.txt"
run
case_ok "R5 rc 0" rc_is 0
case_ok "R5 prints the no-open line" out_is 'no open ci/inngest-* incidents (8 family labels read)'
case_ok "R5 label list ran" calls 'label list' 1
case_ok "R5 issue search ran" calls 'issue list' 1
case_ok "R5 no stub refusal" no_refusal

echo "== R6 label list fails"
mkrow R6 "$LIVE_LABELS" "[$(issue 9001 open 'x' ci/inngest-down)]"
: > "$ROW/labels.fail"
run
case_ok "R6 rc 0" rc_is 0
case_ok "R6 one could-not-read line" out_is 'could not read ci/inngest-* incidents (label list failed)'
case_ok "R6 no issue search" calls 'issue list' 0
case_ok "R6 no stub refusal" no_refusal

echo "== R6b zero family labels"
mkrow R6b 'ci/guard-broken
inngest-pin-drift
ci/main-broken
ci/inngest' "[$(issue 8001 open 'guard broken' ci/guard-broken)]"
run
case_ok "R6b rc 0" rc_is 0
case_ok "R6b one could-not-read line" out_is 'could not read ci/inngest-* incidents (no family labels found)'
case_ok "R6b no issue search" calls 'issue list' 0
case_ok "R6b no stub refusal" no_refusal

echo "== R7 issue search fails"
mkrow R7 "$LIVE_LABELS" "[$(issue 9001 open 'x' ci/inngest-down)]"
: > "$ROW/issues.fail"
run
case_ok "R7 rc 0" rc_is 0
case_ok "R7 one could-not-read line" out_is 'could not read ci/inngest-* incidents (issue search failed)'
case_ok "R7 search was attempted" calls 'issue list' 1
case_ok "R7 no stub refusal" no_refusal

echo "== R7b issue search returns a non-array"
mkrow R7b "$LIVE_LABELS" '{"message":"not an array"}'
run
case_ok "R7b rc 0" rc_is 0
case_ok "R7b one could-not-read line" out_is 'could not read ci/inngest-* incidents (issue search returned unreadable data)'
case_ok "R7b no stub refusal" no_refusal

echo "== R9 hostile title"
hostile="$(jq -cn '[{number: 9001, state: "open",
  title: "real title\n#9999 forged\r\u001b[31mred sep par\u0085nel\u007fdel\u202ebidi\u009bcsi\u2066iso",
  createdAt: "2026-12-03T10:00:00Z", labels: [{name: "ci/inngest-dedicated-host"}]}]')"
mkrow R9 "$LIVE_LABELS" "$hostile"
run
hex=" $(od -An -v -tx1 "$ROW/out" | awk '{for (i = 1; i <= NF; i++) printf "%s ", $i}')"
case_ok "R9 rc 0" rc_is 0
case_ok "R9 exactly one line" out_lines 1
case_ok "R9 the line names #9001" lines_naming '#9001' 1
case_ok "R9 no line starts with #9999" test "$(grep -c '^#9999' "$ROW/out")" -eq 0
n0a="$(od -An -v -tx1 "$ROW/out" | awk '{for (i = 1; i <= NF; i++) if ($i == "0a") n++} END {print n + 0}')"
case_ok "R9 the only 0a byte is the final newline" test "$n0a" -eq 1
case_ok "R9 ends with a newline" test "${hex: -3}" == "0a "
case_ok "R9 no 0d byte" test "${hex/ 0d /}" == "$hex"
case_ok "R9 no 1b byte" test "${hex/ 1b /}" == "$hex"
case_ok "R9 no 7f byte" test "${hex/ 7f /}" == "$hex"
case_ok "R9 no U+2028 bytes" test "${hex/ e2 80 a8 /}" == "$hex"
case_ok "R9 no U+2029 bytes" test "${hex/ e2 80 a9 /}" == "$hex"
case_ok "R9 no U+0085 bytes" test "${hex/ c2 85 /}" == "$hex"
case_ok "R9 no U+202E bytes" test "${hex/ e2 80 ae /}" == "$hex"
case_ok "R9 no U+009B bytes" test "${hex/ c2 9b /}" == "$hex"
case_ok "R9 no U+2066 bytes" test "${hex/ e2 81 a6 /}" == "$hex"
case_ok "R9 title text survives as spaces" out_has 'real title #9999 forged'
case_ok "R9 no stub refusal" no_refusal

echo "== R10 a family label name that would splice into the search"
mkrow R10 "$LIVE_LABELS
ci/inngest-x\" -label:\"ci/inngest-down" "$(issue 9002 open 'inngest down' ci/inngest-down | jq -cs .)"
run
case_ok "R10 precondition: fixture carries the hostile name" grep -qF 'ci/inngest-x" -label:' "$ROW/labels.txt"
case_ok "R10 rc 0" rc_is 0
case_ok "R10 one could-not-read line" out_is 'could not read ci/inngest-* incidents (unexpected family label name)'
case_ok "R10 no issue search" calls 'issue list' 0

echo "== W the postmerge SKILL.md wire"
PM_SKILL="$SCRIPT_DIR/../skills/postmerge/SKILL.md"
# shellcheck disable=SC2016
wire_n="$(grep -cF 'bash "${CLAUDE_PLUGIN_ROOT}/skills/postmerge/scripts/inngest-open-incidents.sh"' "$PM_SKILL")"
case_ok "W1 SKILL.md runs the script exactly once" test "$wire_n" -eq 1
case_ok "W2 SKILL.md has no single-label inngest read" bash -c '! grep -qE -- "--label[ =]\"?ci/inngest-down" "$1"' _ "$PM_SKILL"

echo "== U usage"
mkrow U1 "$LIVE_LABELS" '[]'
run --help
case_ok "U1 --help rc 0" rc_is 0
case_ok "U1 --help prints usage" out_has 'Usage:'
case_ok "U1 --help calls no gh" calls 'label list' 0
run --bogus
case_ok "U2 unknown argument rc 2" rc_is 2
case_ok "U2 unknown argument calls no gh" calls 'label list' 0

# ── anti-vacuity accounting ──────────────────────────────────────────────────────────────────
echo
echo "cases_run=$CASES_RUN passes=$passes fails=$fails ledger=${#FAILED[@]}"
_min_cases=79
if [[ "$CASES_RUN" -lt "$_min_cases" ]]; then
  printf '[FATAL] assertion floor: only %s case(s) ran, floor is %s\n' "$CASES_RUN" "$_min_cases" >&2; exit 1
fi
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] %s verdicts for %s cases\n' "$((passes + fails))" "$CASES_RUN" >&2; exit 1
fi
if [[ "${#FAILED[@]}" -ne "$fails" ]]; then
  printf '[FATAL] ledger/counter disagree: %s vs %s\n' "${#FAILED[@]}" "$fails" >&2; exit 1
fi
if [[ "${#FAILED[@]}" -ne 0 ]]; then
  printf '[FATAL] %s failing assertion(s):\n' "${#FAILED[@]}" >&2
  printf '  - %s\n' "${FAILED[@]}" >&2; exit 1
fi
echo "postmerge-inngest-family: all $passes cases passed"
