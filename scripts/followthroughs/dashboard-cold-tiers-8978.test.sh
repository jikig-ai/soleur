#!/usr/bin/env bash
# Exit-code + request harness for dashboard-cold-tiers-8978.sh (#8978 cold-tier soak).
#
# The probe's exit code is the follow-through verdict. The spans migration also changes the
# response keys it reads (`transaction` and `span.duration`), so this harness records the curl
# argv/stdin and serves synthesized events payloads — no network, no credential, no production
# event content.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/dashboard-cold-tiers-8978.sh"
[[ -f "$SUT" ]] || { echo "FATAL: SUT not found at $SUT" >&2; exit 1; }
[[ -x "$SUT" ]] || { echo "FATAL: SUT not executable at $SUT" >&2; exit 1; }

fails=0
passes=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }

# Instrument self-test (ADR-193): drive both verdict helpers once and refuse to continue unless
# both counters moved. The two calls are undone so they do not count as cases.
p0=$passes; f0=$fails
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail, expected)" 2>/dev/null
if (( passes != p0 + 1 || fails != f0 + 1 )); then
  printf 'FATAL: verdict helpers did not move their counters (passes %d->%d, fails %d->%d)\n' "$p0" "$passes" "$f0" "$fails" >&2
  exit 1
fi
passes=$p0; fails=$f0

# Byte-for-byte copy of the canonical assertion in plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh drift-checks every copy). Guards the scratch root
# before any write lands under it.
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

WORK="$(mktemp -d -t dashcold8978.XXXXXXXX)" || { echo "FATAL: no scratch root" >&2; exit 1; }
assert_fixture_dir "$WORK"
readonly WORK
trap 'rm -rf -- "$WORK"' EXIT INT TERM

# Synthesized spans-shaped rows. The durations and route names are fabricated here.
printf '{"data":[]}\n' > "$WORK/zero.json"
printf '{"data":[{"transaction":"GET /dashboard","timestamp":"2026-09-30T09:00:00+00:00","span.duration":23000}]}\n' > "$WORK/slow.json"
printf '[{"transaction":"GET /dashboard","timestamp":"2026-09-30T09:00:00+00:00","span.duration":23000}]\n' > "$WORK/bare-slow.json"
printf '{"data":[{"transaction":"GET /dashboard","title":"LEGACY-TITLE","timestamp":"2026-09-30T09:00:00+00:00","span.duration":23000}]}\n' > "$WORK/legacy-title-slow.json"

# run_probe <fixture-file> [NAME=val ...] — installs a strict-PATH curl stub, runs the SUT under
# env -i, prints its exit code. Output lands in $WORK/out; curl argv/stdin land beside it.
run_probe() {
  local fixture="$1"; shift
  mkdir -p "$WORK/bin"
  cat > "$WORK/bin/curl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$WORK/last-argv"
cat > "$WORK/last-stdin"
case "\${CURL_STUB_MODE:-200}" in
  200) cat "$fixture"; printf '\nHTTP_STATUS:200\n' ;;
  410) printf '{"detail":"dataset retired"}\nHTTP_STATUS:410\n' ;;
  borked) printf 'this is not json\nHTTP_STATUS:200\n' ;;
  wrongshape) printf '{}\nHTTP_STATUS:200\n' ;;
  datanull) printf '{"data":null}\nHTTP_STATUS:200\n' ;;
  dataobject) printf '{"data":{"detail":"schema changed"}}\nHTTP_STATUS:200\n' ;;
  dataemptystring) printf '{"data":""}\nHTTP_STATUS:200\n' ;;
  datazero) printf '{"data":0}\nHTTP_STATUS:200\n' ;;
  dataone) printf '{"data":1}\nHTTP_STATUS:200\n' ;;
  datatrue) printf '{"data":true}\nHTTP_STATUS:200\n' ;;
  datafalse) printf '{"data":false}\nHTTP_STATUS:200\n' ;;
  dataemptyobject) printf '{"data":{}}\nHTTP_STATUS:200\n' ;;
  datastring) printf '{"data":"schema changed"}\nHTTP_STATUS:200\n' ;;
  topnull) printf 'null\nHTTP_STATUS:200\n' ;;
  topemptystring) printf '""\nHTTP_STATUS:200\n' ;;
  topzero) printf '0\nHTTP_STATUS:200\n' ;;
  topone) printf '1\nHTTP_STATUS:200\n' ;;
  toptrue) printf 'true\nHTTP_STATUS:200\n' ;;
  topfalse) printf 'false\nHTTP_STATUS:200\n' ;;
esac
STUB
  chmod +x "$WORK/bin/curl"
  env -i \
    PATH="$WORK/bin:/usr/bin:/bin" \
    HOME="$HOME" \
    SENTRY_ACTIONS_RO_TOKEN=stub-token \
    "$@" \
    bash "$SUT" >"$WORK/out" 2>&1
  echo $?
}

expect() { # <name> <expected-rc> <branch-marker-substring> — reads $WORK/rc + $WORK/out
  local name="$1" want="$2" marker="$3" got
  cases=$((cases + 1))
  got="$(cat "$WORK/rc")"
  if [[ "$got" == "$want" ]] && grep -qF -- "$marker" "$WORK/out"; then
    pass "$name (exit $got)"
  else
    fail "$name — expected exit $want + marker '$marker', got exit $got"
    sed 's/^/        | /' "$WORK/out" >&2
  fi
}

check_true() { # <name> <test-command...>
  local name="$1"; shift
  cases=$((cases + 1))
  if "$@"; then
    pass "$name"
  else
    fail "$name"
  fi
}

# Prove both verdict-owning wrappers with function-local counters and
# independent rc/marker axes; parent floors do not inherit instrument totals.
run_check_true_controls() {
  local passes=0 fails=0 cases=0
  check_true "instrument dashboard check_true must-pass" true
  if (( passes != 1 || fails != 0 || cases != 1 )); then
    printf 'FATAL: dashboard check_true must-pass counters (passes=%d fails=%d cases=%d, expected 1/0/1)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
  check_true "instrument dashboard check_true must-fail" false
  if (( passes != 1 || fails != 1 || cases != 2 )); then
    printf 'FATAL: dashboard check_true must-fail counters (passes=%d fails=%d cases=%d, expected 1/1/2)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
}
run_expect_controls() {
  local passes=0 fails=0 cases=0
  printf '0\n' > "$WORK/rc"
  printf 'instrument marker\n' > "$WORK/out"
  expect "instrument dashboard expect must-pass" 0 "instrument marker"
  if (( passes != 1 || fails != 0 || cases != 1 )); then
    printf 'FATAL: dashboard expect must-pass counters (passes=%d fails=%d cases=%d, expected 1/0/1)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
  printf '0\n' > "$WORK/rc"
  printf 'different output\n' > "$WORK/out"
  expect "instrument dashboard expect wrong-marker must-fail" 0 "instrument marker"
  if (( passes != 1 || fails != 1 || cases != 2 )); then
    printf 'FATAL: dashboard expect wrong-marker counters (passes=%d fails=%d cases=%d, expected 1/1/2)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
  printf '1\n' > "$WORK/rc"
  printf 'instrument marker\n' > "$WORK/out"
  expect "instrument dashboard expect wrong-rc must-fail" 0 "instrument marker"
  if (( passes != 1 || fails != 2 || cases != 3 )); then
    printf 'FATAL: dashboard expect wrong-rc counters (passes=%d fails=%d cases=%d, expected 1/2/3)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
}
instrument_p0=$passes; instrument_f0=$fails; instrument_c0=$cases
run_check_true_controls || exit 1
if (( passes != instrument_p0 || fails != instrument_f0 || cases != instrument_c0 )); then
  printf 'FATAL: dashboard check_true instruments leaked parent counters (before=%d/%d/%d after=%d/%d/%d)\n' "$instrument_p0" "$instrument_f0" "$instrument_c0" "$passes" "$fails" "$cases" >&2
  exit 1
fi
run_expect_controls || exit 1
if (( passes != instrument_p0 || fails != instrument_f0 || cases != instrument_c0 )); then
  printf 'FATAL: dashboard expect instruments leaked parent counters (before=%d/%d/%d after=%d/%d/%d)\n' "$instrument_p0" "$instrument_f0" "$instrument_c0" "$passes" "$fails" "$cases" >&2
  exit 1
fi

out_lacks() { ! grep -qF -- "$1" "$WORK/out"; }

argv_has() { grep -qF -- "$1" "$WORK/last-argv"; }
argv_lacks() { ! grep -qF -- "$1" "$WORK/last-argv"; }
bearer_not_in_argv() {
  ! grep -qF 'stub-token-xyz' "$WORK/last-argv" && ! grep -qiE 'Bearer|Authorization' "$WORK/last-argv"
}
argv_transport_ok() {
  grep -qE '^--disable( |$)' "$WORK/last-argv"     && grep -qF -- '--noproxy *' "$WORK/last-argv"     && grep -qF -- '--config -' "$WORK/last-argv"
}

echo "== dashboard-cold-tiers-8978.sh arms =="

# 1 — zero rows in the window is PASS.
run_probe "$WORK/zero.json" > "$WORK/rc"
expect "zero rows -> PASS" 0 "PASS: zero 'GET /dashboard' transactions >15s"

# 2 — one slow row is FAIL. Its request must be the migrated spans request, and its detail line
#     must print the migrated response keys rather than the retired title/transaction.duration.
run_probe "$WORK/slow.json" > "$WORK/rc"
expect "positive span.duration row -> FAIL" 1 "FAIL: 1 'GET /dashboard' transaction(s) >15s"
check_true "dataset=spans is the first query parameter after /events/?" argv_has '/events/?dataset=spans&query='
check_true "spans query carries transaction scope, is_transaction:true, and span.duration:>15000" argv_has 'transaction%3A%22GET%20%2Fdashboard%22%20is_transaction%3Atrue%20span.duration%3A%3E15000'
check_true "request selects transaction, timestamp, and span.duration" argv_has 'field=transaction&field=timestamp&field=span.duration'
check_true "request does not select retired field=title" argv_lacks 'field=title'
check_true "request does not select retired transaction.duration" argv_lacks 'transaction.duration'
check_true "statsPeriod, per_page, newest-first sort, and migrated field order are preserved" argv_has 'statsPeriod=24h&per_page=10&field=transaction&field=timestamp&field=span.duration&sort=-timestamp'
check_true "FAIL detail prints the migrated span.duration value" grep -qF '23000' "$WORK/out"
check_true "FAIL detail prints the migrated transaction value beside the duration" grep -qE '23000 GET /dashboard' "$WORK/out"

# 3 — bearer transport regression: stdin config, never argv.
run_probe "$WORK/slow.json" SENTRY_ACTIONS_RO_TOKEN="stub-token-xyz" > "$WORK/rc"
expect "stdin-bearer run -> FAIL" 1 "FAIL: 1 'GET /dashboard' transaction(s) >15s"
check_true "bearer token and Authorization header are ABSENT from curl argv" bearer_not_in_argv
check_true "bearer arrives on curl stdin as a config header line" grep -qxF 'header = "Authorization: Bearer stub-token-xyz"' "$WORK/last-stdin"
check_true "curl argv keeps --disable first, --noproxy, and reads --config -" argv_transport_ok

# 4 — HTTP non-200 is TRANSIENT, never a verdict.
run_probe "$WORK/slow.json" CURL_STUB_MODE=410 > "$WORK/rc"
expect "HTTP 410 -> TRANSIENT" 2 "TRANSIENT: Sentry API returned 410"

# 5 — malformed JSON under HTTP 200 is TRANSIENT, never a zero-row PASS.
run_probe "$WORK/slow.json" CURL_STUB_MODE=borked > "$WORK/rc"
expect "malformed body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"

# 5b — valid JSON with no .data array is also TRANSIENT. jq's `null | length` is 0,
#      so shape must be proved before count; otherwise `{}` false-PASSes as zero rows.
run_probe "$WORK/slow.json" CURL_STUB_MODE=wrongshape > "$WORK/rc"
expect "valid wrong-shape body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=datanull > "$WORK/rc"
expect "valid null data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=dataobject > "$WORK/rc"
expect "valid non-array data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=dataemptystring > "$WORK/rc"
expect "length-zero string data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=datazero > "$WORK/rc"
expect "length-zero numeric data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=dataone > "$WORK/rc"
expect "nonzero numeric data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=datatrue > "$WORK/rc"
expect "true boolean data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=datafalse > "$WORK/rc"
expect "false boolean data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=dataemptyobject > "$WORK/rc"
expect "length-zero object data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=datastring > "$WORK/rc"
expect "nonempty string data body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=topnull > "$WORK/rc"
expect "top-level null body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=topemptystring > "$WORK/rc"
expect "top-level empty-string body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=topzero > "$WORK/rc"
expect "top-level numeric body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=topone > "$WORK/rc"
expect "top-level nonzero numeric body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=toptrue > "$WORK/rc"
expect "top-level true boolean body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"
run_probe "$WORK/slow.json" CURL_STUB_MODE=topfalse > "$WORK/rc"
expect "top-level false boolean body -> TRANSIENT" 2 "TRANSIENT: unparseable Sentry response"

# A top-level array is an accepted events shape; a slow row there must still grade FAIL.
run_probe "$WORK/bare-slow.json" > "$WORK/rc"
expect "bare-array positive row -> FAIL" 1 "FAIL: 1 'GET /dashboard' transaction(s) >15s"
check_true "bare-array detail prints the migrated span.duration value" grep -qF '23000' "$WORK/out"

# A legacy title key beside the migrated transaction key must not win rendering.
run_probe "$WORK/legacy-title-slow.json" > "$WORK/rc"
expect "legacy-title sibling row -> FAIL" 1 "FAIL: 1 'GET /dashboard' transaction(s) >15s"
check_true "legacy title does not replace the migrated transaction in FAIL detail" out_lacks 'LEGACY-TITLE'

# 6 — invalid token shape refuses before curl.
rm -f "$WORK/last-argv"
run_probe "$WORK/slow.json" SENTRY_ACTIONS_RO_TOKEN="$(printf 'stub\nurl = evil')" > "$WORK/rc"
expect "newline-bearing token -> TRANSIENT" 2 "TRANSIENT: SENTRY_ACTIONS_RO_TOKEN unusable"
check_true "newline-bearing token -> zero curl calls" test ! -e "$WORK/last-argv"

# 7 — xtrace plus a live credential refuses before any request.
rm -f "$WORK/last-argv"
rc=0
env -i PATH="$WORK/bin:/usr/bin:/bin" HOME="$HOME" SENTRY_ACTIONS_RO_TOKEN=stub-token \
  bash -x "$SUT" >"$WORK/out" 2>&1 || rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 78 ]] && grep -qF 'refusing to run under xtrace' "$WORK/out" && test ! -e "$WORK/last-argv"; then
  pass "xtrace + credential -> refusal (exit 78)"
else
  fail "xtrace refusal — expected 78 + refusal marker, got exit $rc"
  sed 's/^/        | /' "$WORK/out" >&2
fi

# FLOORS AND CONSERVATION (ADR-193): reported with printf + exit, never through the helpers they
# back-stop. MIN_CASES is a literal; raise it in the SAME edit that adds a row.
MIN_CASES=39
if (( cases < MIN_CASES )); then
  printf 'FATAL: only %d cases ran, floor is %d (a gutted harness reports green)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'FATAL: conservation broken: passes=%d fails=%d cases=%d (a verdict helper was neutered)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
printf '\ndashboard-cold-tiers-8978: %d passed, %d failed, cases=%d (floor %d)\n' "$passes" "$fails" "$cases" "$MIN_CASES"
(( fails == 0 ))
