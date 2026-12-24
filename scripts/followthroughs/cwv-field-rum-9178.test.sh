#!/usr/bin/env bash
# Exit-code + branch harness for cwv-field-rum-9178.sh (#9178 field-RUM follow-through).
#
# The probe's exit code IS its authorization artifact: sweep-followthroughs.sh closes
# #9178 on 0, comments+leaves-open on 1, renders 2 as NOT YET and 3 as CANNOT ESTABLISH.
# The verdicts that must never lie:
#   * PASS requires a returned row carrying a non-null vital MEASUREMENT — a row
#     count alone (or a `has:` clause trusting the query grammar) is not proof the
#     vitals attachment survived the wire.
#   * FAIL requires a vital-LESS PAGELOAD row — pageload transactions demonstrably
#     landing without the measurements this deploy exists to attach. A window with
#     only navigation rows (which never carry FCP/LCP/TTFB) or none at all must NOT
#     post a public FAIL on a healthy fleet.
#   * The start= pin must reach the wire — the stub records its argv and a case
#     asserts the SOLEUR_FT_EARLIEST-derived start appears in the query URL, so
#     "pinnable strictly after deploy" is pinned mechanically, not by prose.
#
# SEAM: the probe's only I/O is one curl GET. The stub below is FAITHFUL to the
# real invocation `curl -sS -w '\nHTTP_STATUS:%{http_code}'`: it prints the body,
# then the HTTP_STATUS trailer on its own line, and records argv so the query
# construction is asserted, not assumed. No network, no creds.
#
# Values are synthesized (cq-test-fixtures-synthesized-only): every timestamp,
# transaction name and measurement is fabricated in this file.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/cwv-field-rum-9178.sh"
[[ -f "$SUT" ]] || { echo "FATAL: SUT not found at $SUT" >&2; exit 1; }
[[ -x "$SUT" ]] || { echo "FATAL: SUT not executable at $SUT" >&2; exit 1; }

fails=0
passes=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); cases=$((cases + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); cases=$((cases + 1)); }

# Instrument self-test (ADR-193): drive both verdict helpers once and refuse to continue unless
# both counters moved. The two calls are undone so they do not count as cases.
p0=$passes; f0=$fails; c0=$cases
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail, expected)" 2>/dev/null
if (( passes != p0 + 1 || fails != f0 + 1 || cases != c0 + 2 )); then
  printf 'FATAL: verdict helpers did not move their counters (passes %d->%d, fails %d->%d, cases %d->%d)\n' "$p0" "$passes" "$f0" "$fails" "$c0" "$cases" >&2
  exit 1
fi
passes=$p0; fails=$f0; cases=$c0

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

WORK="$(mktemp -d -t cwvrum9178.XXXXXXXX)" || { echo "FATAL: no scratch root" >&2; exit 1; }
assert_fixture_dir "$WORK"
readonly WORK
trap 'rm -rf -- "$WORK"' EXIT INT TERM

EARLIEST="2026-09-27T18:00:00Z"   # fabricated post-deploy pin (deploy+1d shape)

# A Sentry events payload is {"data":[rows]}. Each row carries the fields the
# probe requests; absent measurements serialize as missing keys -> jq reads null.
row() { # <op> <measurements-json-fragment-or-empty>
  local m=""; [[ -n "${2:-}" ]] && m=", $2"
  printf '{"transaction":"/dashboard","timestamp":"2026-09-30T09:00:00+00:00","transaction.op":"%s"%s}\n' "$1" "$m"
}
legacy_title_row() { # <op> <measurements-json-fragment-or-empty>
  local m=""; [[ -n "${2:-}" ]] && m=", $2"
  printf '{"transaction":"/dashboard","title":"LEGACY-TITLE","timestamp":"2026-09-30T09:00:00+00:00","transaction.op":"%s"%s}\n' "$1" "$m"
}
rows_doc() { # rows on stdin -> {"data":[...]}
  printf '{"data":['; paste -sd, -; printf ']}\n'
}

# run_probe <fixture-file> [NAME=val ...] — installs the curl stub, runs the SUT
# under env -i (the sweeper's real shape) with the default env + any extra
# NAME=val overrides (LAST assignment wins inside env). Prints the exit code;
# combined output lands in $WORK/out and the stubbed curl argv in $WORK/last-argv.
run_probe() {
  local fixture="$1"; shift
  mkdir -p "$WORK/bin"
  cat > "$WORK/bin/curl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$WORK/last-argv"
cat > "$WORK/last-stdin"
case "\${CURL_STUB_MODE:-200}" in
  200) cat "$fixture"; printf '\nHTTP_STATUS:200\n' ;;
  401) printf '{"detail":"Invalid token SECRET_MARKER_401"}\nHTTP_STATUS:401\n' ;;
  403) printf '{"detail":"Forbidden SECRET_MARKER_403"}\nHTTP_STATUS:403\n' ;;
  503) printf 'upstream down SECRET_MARKER_503\nHTTP_STATUS:503\n' ;;
  borked) printf 'this is not json SECRET_MARKER_BORKED\nHTTP_STATUS:200\n' ;;
esac
STUB
  chmod +x "$WORK/bin/curl"
  env -i \
    PATH="$WORK/bin:/usr/bin:/bin" \
    HOME="$HOME" \
    SENTRY_ACTIONS_RO_TOKEN=stub-token \
    SOLEUR_FT_EARLIEST="$EARLIEST" \
    "$@" \
    bash "$SUT" >"$WORK/out" 2>&1
  echo $?
}

expect() { # <name> <expected-rc> <branch-marker-substring> — reads $WORK/rc + $WORK/out
  local name="$1" want="$2" marker="$3" got
  got="$(cat "$WORK/rc")"
  if [[ "$got" == "$want" ]] && grep -qF -- "$marker" "$WORK/out"; then
    pass "$name (exit $got)"
  else
    fail "$name — expected exit $want + marker '$marker', got exit $got"
    sed 's/^/        | /' "$WORK/out" >&2
  fi
}

# Prove both expect conjuncts independently with function-local counters;
# the real 34-case floor and parent counters remain outside the instruments.
run_expect_controls() {
  local passes=0 fails=0 cases=0
  printf '0\n' > "$WORK/rc"
  printf 'instrument marker\n' > "$WORK/out"
  expect "instrument CWV expect must-pass" 0 "instrument marker"
  if (( passes != 1 || fails != 0 || cases != 1 )); then
    printf 'FATAL: CWV expect must-pass counters (passes=%d fails=%d cases=%d, expected 1/0/1)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
  printf '0\n' > "$WORK/rc"
  printf 'different output\n' > "$WORK/out"
  expect "instrument CWV expect wrong-marker must-fail" 0 "instrument marker"
  if (( passes != 1 || fails != 1 || cases != 2 )); then
    printf 'FATAL: CWV expect wrong-marker counters (passes=%d fails=%d cases=%d, expected 1/1/2)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
  printf '1\n' > "$WORK/rc"
  printf 'instrument marker\n' > "$WORK/out"
  expect "instrument CWV expect wrong-rc must-fail" 0 "instrument marker"
  if (( passes != 1 || fails != 2 || cases != 3 )); then
    printf 'FATAL: CWV expect wrong-rc counters (passes=%d fails=%d cases=%d, expected 1/2/3)\n' "$passes" "$fails" "$cases" >&2
    return 1
  fi
}
instrument_p0=$passes; instrument_f0=$fails; instrument_c0=$cases
run_expect_controls || exit 1
if (( passes != instrument_p0 || fails != instrument_f0 || cases != instrument_c0 )); then
  printf 'FATAL: CWV expect instruments leaked parent counters (before=%d/%d/%d after=%d/%d/%d)\n' "$instrument_p0" "$instrument_f0" "$instrument_c0" "$passes" "$fails" "$cases" >&2
  exit 1
fi

echo "== cwv-field-rum-9178.sh arms =="

# 1 — PASS: a pageload row carrying vital measurements.
printf '{"data":[%s]}\n' "$(row pageload '"measurements.lcp":1240.5,"measurements.fcp":610.2,"measurements.cls":0.02,"measurements.inp":88,"measurements.ttfb":310.0')" > "$WORK/f1"
run_probe "$WORK/f1" > "$WORK/rc"
expect "vital-bearing pageload -> PASS" 0 "PASS: 1 vital-bearing"

# 2 — FAIL: pageload rows land but NONE carries a vital measurement (the
#    broken-attachment signature this probe exists to catch).
{ row pageload; row pageload; } | rows_doc > "$WORK/f2"
run_probe "$WORK/f2" > "$WORK/rc"
expect "pageloads without any vital -> FAIL" 1 "FAIL: 2 /dashboard pageload"
if grep -qF '  - pageload /dashboard @ 2026-09-30T09:00:00+00:00' "$WORK/out"; then
  pass "FAIL detail renders the migrated transaction field beside the op"
else
  fail "FAIL detail renders the migrated transaction field beside the op :: $(cat "$WORK/out")"
fi

# 3 — NOT YET: zero rows at all. Absence of a sampled pageload is not evidence
#    of a broken pipeline (0.1 sampling + a quiet day) — must never read as FAIL
#    and must never PASS vacuously.
printf '{"data":[]}\n' > "$WORK/f3"
run_probe "$WORK/f3" > "$WORK/rc"
expect "zero rows -> NOT YET" 2 "NOT YET: zero /dashboard pageload"

# 4 — NOT YET: only NAVIGATION rows, none vital-bearing. Navigation transactions
#    cannot carry FCP/LCP/TTFB, so they prove nothing in either direction —
#    the FAIL denominator is pageload rows only.
{ row navigation; row navigation; } | rows_doc > "$WORK/f4"
run_probe "$WORK/f4" > "$WORK/rc"
expect "navigation-only rows -> NOT YET (never FAIL)" 2 "NOT YET"

# 5 — NOT YET: a vital-bearing NAVIGATION alone proves nothing — nav rows
#    legitimately carry cls/inp/lcp but never fcp/ttfb, and the pageload
#    wiring this probe verifies would stay unproven (the masking arm).
printf '{"data":[%s]}\n' "$(row navigation '"measurements.inp":96')" > "$WORK/f5"
run_probe "$WORK/f5" > "$WORK/rc"
expect "vital-bearing navigation only -> NOT YET (unproven pageload)" 2 "NOT YET"

# 5b — FAIL: dark pageload + vital-bearing navigation — the vital-bearing
#     nav must not rescue the verdict (pageload denominator, not any-row).
printf '{"data":[%s,%s]}\n' "$(row pageload)" "$(row navigation '"measurements.inp":96')" > "$WORK/f5b"
run_probe "$WORK/f5b" > "$WORK/rc"
expect "dark pageload + vital nav -> FAIL" 1 "FAIL: 1 /dashboard pageload"

# 6 — PASS mixed window: vital-less pageloads plus ONE vital-bearing PAYLOAD
#    still close PASS (the numerator is "any vital-bearing pageload", not all).
printf '{"data":[%s,%s]}\n' "$(row pageload)" "$(row pageload '"measurements.fcp":540')" > "$WORK/f6"
run_probe "$WORK/f6" > "$WORK/rc"
expect "one vital-bearing among vital-less -> PASS" 0 "PASS: 1 vital-bearing"

# 6c — a retired title key beside the migrated transaction key must not win PASS rendering.
printf '{"data":[%s]}\n' "$(legacy_title_row pageload '"measurements.fcp":540')" > "$WORK/f6c-pass"
run_probe "$WORK/f6c-pass" > "$WORK/rc"
expect "legacy-title vital pageload -> PASS" 0 "PASS: 1 vital-bearing"
if grep -qF '  - pageload /dashboard @ 2026-09-30T09:00:00+00:00' "$WORK/out" && ! grep -qF 'LEGACY-TITLE' "$WORK/out"; then
  pass "PASS detail prefers the migrated transaction over a legacy title sibling"
else
  fail "PASS detail prefers the migrated transaction over a legacy title sibling :: $(cat "$WORK/out")"
fi

# 6d — the same sibling key must not win FAIL rendering.
printf '{"data":[%s]}\n' "$(legacy_title_row pageload)" > "$WORK/f6d-fail"
run_probe "$WORK/f6d-fail" > "$WORK/rc"
expect "legacy-title dark pageload -> FAIL" 1 "FAIL: 1 /dashboard pageload"
if grep -qF '  - pageload /dashboard @ 2026-09-30T09:00:00+00:00' "$WORK/out" && ! grep -qF 'LEGACY-TITLE' "$WORK/out"; then
  pass "FAIL detail prefers the migrated transaction over a legacy title sibling"
else
  fail "FAIL detail prefers the migrated transaction over a legacy title sibling :: $(cat "$WORK/out")"
fi

# 7 — T47b CANNOT ESTABLISH: Sentry auth rejection (401/403) is exit 3 (never exit 2 or raw body echo).
run_probe "$WORK/f1" CURL_STUB_MODE=401 > "$WORK/rc"
expect "HTTP 401 -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: Sentry API authentication/authorization rejected (HTTP 401)"
if ! grep -qF 'SECRET_MARKER_401' "$WORK/out"; then
  pass "HTTP 401 does not echo raw Sentry body"
else
  fail "HTTP 401 leaked raw Sentry body :: $(cat "$WORK/out")"
fi

run_probe "$WORK/f1" CURL_STUB_MODE=403 > "$WORK/rc"
expect "HTTP 403 -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: Sentry API authentication/authorization rejected (HTTP 403)"
if ! grep -qF 'SECRET_MARKER_403' "$WORK/out"; then
  pass "HTTP 403 does not echo raw Sentry body"
else
  fail "HTTP 403 leaked raw Sentry body :: $(cat "$WORK/out")"
fi

# 7b — TRANSIENT: 5xx server error stays exit 2 and never echoes raw body.
run_probe "$WORK/f1" CURL_STUB_MODE=503 > "$WORK/rc"
expect "HTTP 503 -> TRANSIENT" 2 "TRANSIENT: Sentry API returned HTTP 503"
if ! grep -qF 'SECRET_MARKER_503' "$WORK/out"; then
  pass "HTTP 503 does not echo raw Sentry body"
else
  fail "HTTP 503 leaked raw Sentry body :: $(cat "$WORK/out")"
fi

# 8 — TRANSIENT: unparseable body under a 200 (proxy HTML, truncated payload), no raw body echo.
run_probe "$WORK/f1" CURL_STUB_MODE=borked > "$WORK/rc"
expect "unparseable body -> TRANSIENT" 2 "TRANSIENT: could not grade"
if ! grep -qF 'SECRET_MARKER_BORKED' "$WORK/out"; then
  pass "unparseable body does not echo raw Sentry body"
else
  fail "unparseable body leaked raw Sentry body :: $(cat "$WORK/out")"
fi

# 9 — T47b CANNOT ESTABLISH: the credential is unset/empty. Must be exit 3, NEVER 1 or 2.
run_probe "$WORK/f1" SENTRY_ACTIONS_RO_TOKEN= > "$WORK/rc"
expect "SENTRY_ACTIONS_RO_TOKEN empty -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: SENTRY_ACTIONS_RO_TOKEN unusable"

# 9b — a token with a newline would inject a curl config directive on the stdin channel. It must
#     degrade to T47b CANNOT ESTABLISH (exit 3) with ZERO curl calls.
rm -f "$WORK/last-argv"
run_probe "$WORK/f1" SENTRY_ACTIONS_RO_TOKEN="$(printf 'stub\nurl = evil')" > "$WORK/rc"
expect "newline-bearing token -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: SENTRY_ACTIONS_RO_TOKEN unusable"
if [[ ! -e "$WORK/last-argv" ]]; then
  pass "newline-bearing token -> zero curl calls"
else
  fail "newline-bearing token -> curl was called :: $(cat "$WORK/last-argv")"
fi

# 9c — unknown CWV_RUM_PROFILE -> CANNOT ESTABLISH (exit 3) with zero curl calls.
rm -f "$WORK/last-argv"
run_probe "$WORK/f1" CWV_RUM_PROFILE="nonexistent-v99" > "$WORK/rc"
expect "unknown profile -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH: unknown CWV_RUM_PROFILE"
if [[ ! -e "$WORK/last-argv" ]]; then
  pass "unknown profile -> zero curl calls"
else
  fail "unknown profile -> curl was called :: $(cat "$WORK/last-argv")"
fi

# 10 — CANNOT ESTABLISH: no start pin at all. SOLEUR_FT_EARLIEST empty and no
#     CWV_RUM_START override -> refusing to grade an unbounded window is exit 3.
run_probe "$WORK/f1" SOLEUR_FT_EARLIEST= > "$WORK/rc"
expect "no start pin -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH: no post-deploy window start"

# 11 — CANNOT ESTABLISH: a malformed earliest is a PROBE defect to name, not a
#     window to silently widen (date -d accepts natural language).
run_probe "$WORK/f1" SOLEUR_FT_EARLIEST="next friday" > "$WORK/rc"
expect "malformed earliest -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH: window start"

# 12 — NOT YET: a future-dated start. The sweeper's earliest gate makes this
#     unreachable in CI, but a manually-set pin must not produce a verdict.
run_probe "$WORK/f1" SOLEUR_FT_EARLIEST="2999-01-01T00:00:00Z" > "$WORK/rc"
expect "future start -> NOT YET" 2 "NOT YET: window start 2999-01-01T00:00:00 is in the future"

# 13 — CWV_RUM_START overrides SOLEUR_FT_EARLIEST and reaches the wire.
run_probe "$WORK/f1" CWV_RUM_START="2026-09-26T12:00:00Z" > "$WORK/rc"
expect "CWV_RUM_START override -> PASS" 0 "PASS: 1 vital-bearing"
if grep -qF 'start=2026-09-26T12:00:00' "$WORK/last-argv"; then
  pass "the override start reached the query URL (start=2026-09-26T12:00:00)"
else
  fail "override start missing from URL :: $(cat "$WORK/last-argv")"
fi

# 14 — The SOLEUR_FT_EARLIEST pin reaches the wire as start= (the mechanical
#     half of "start= pinnable strictly after deploy"), and the query carries
#     the op scoping + measurement fields the grading depends on.
run_probe "$WORK/f1" > "$WORK/rc"
expect "earliest-pin window -> PASS" 0 "PASS: 1 vital-bearing"
if grep -qF '  - pageload /dashboard @ 2026-09-30T09:00:00+00:00' "$WORK/out"; then
  pass "PASS detail renders the migrated transaction field beside the op"
else
  fail "PASS detail renders the migrated transaction field beside the op :: $(cat "$WORK/out")"
fi
if grep -qF 'start=2026-09-27T18:00:00' "$WORK/last-argv"; then
  pass "SOLEUR_FT_EARLIEST reached the URL as start=2026-09-27T18:00:00 (post-deploy pin)"
else
  fail "earliest pin missing from URL :: $(cat "$WORK/last-argv")"
fi
if grep -qF '/events/?dataset=spans&query=' "$WORK/last-argv"; then
  pass "dataset=spans is the first query parameter after /events/?"
else
  fail "dataset=spans missing or not first :: $(cat "$WORK/last-argv")"
fi
if grep -qF 'is_transaction%3Atrue' "$WORK/last-argv" \
   && grep -qF 'transaction%3A%2Fdashboard' "$WORK/last-argv" \
   && grep -qF 'pageload' "$WORK/last-argv" && grep -qF 'navigation' "$WORK/last-argv"; then
  pass "query carries transaction scope, is_transaction:true, and op scoping"
else
  fail "spans query construction drifted :: $(cat "$WORK/last-argv")"
fi
if grep -qF 'field=transaction&field=timestamp&field=transaction.op' "$WORK/last-argv" \
   && ! grep -qF 'field=title' "$WORK/last-argv"; then
  pass "request selects transaction rather than retired field=title"
else
  fail "transaction/title field migration drifted :: $(cat "$WORK/last-argv")"
fi
if grep -qF 'field=measurements.lcp' "$WORK/last-argv" \
   && grep -qF 'field=measurements.fcp' "$WORK/last-argv" \
   && grep -qF 'field=measurements.cls' "$WORK/last-argv" \
   && grep -qF 'field=measurements.inp' "$WORK/last-argv" \
   && grep -qF 'field=measurements.ttfb' "$WORK/last-argv" \
   && grep -qF 'end=' "$WORK/last-argv"; then
  pass "query carries all five vital measurement fields and end="
else
  fail "measurement field construction drifted :: $(cat "$WORK/last-argv")"
fi

# 14b — the bearer reaches curl on STDIN (--config -), never on argv (#7797: argv is world-readable
#     via /proc/<pid>/cmdline). ABSENT from argv AND present on stdin as a config header line;
#     never loosen this to accept either channel.
run_probe "$WORK/f1" SENTRY_ACTIONS_RO_TOKEN="stub-token-xyz" > "$WORK/rc"
expect "stdin-bearer run -> PASS" 0 "PASS: 1 vital-bearing"
if ! grep -qF 'stub-token-xyz' "$WORK/last-argv" && ! grep -qF 'Authorization' "$WORK/last-argv"; then
  pass "bearer token and Authorization header are ABSENT from curl argv"
else
  fail "bearer leaked onto curl argv :: $(cat "$WORK/last-argv")"
fi
if grep -qxF 'header = "Authorization: Bearer stub-token-xyz"' "$WORK/last-stdin"; then
  pass "bearer arrives on curl stdin as a config header line"
else
  fail "bearer missing from curl stdin :: $(cat "$WORK/last-stdin")"
fi
if grep -qE '^--disable( |$)' "$WORK/last-argv" && grep -qF -- '--config -' "$WORK/last-argv"; then
  pass "curl argv keeps --disable first and reads --config -"
else
  fail "curl argv shape wrong :: $(cat "$WORK/last-argv")"
fi

# 15 — XTRACE REFUSAL: live credential + tracing -> exit 78, never a run.
rc=0
env -i PATH="/usr/bin:/bin" HOME="$HOME" SENTRY_ACTIONS_RO_TOKEN=stub-token \
  bash -x "$SUT" >"$WORK/out" 2>&1 || rc=$?
if [[ "$rc" -eq 78 ]] && grep -qF 'refusing to run under xtrace' "$WORK/out"; then
  pass "xtrace + credential -> refusal (exit 78)"
else
  fail "xtrace refusal — expected 78 + refusal marker, got exit $rc"
  sed 's/^/        | /' "$WORK/out" >&2
fi

# FLOORS AND CONSERVATION (ADR-193): reported with printf + exit, never through the helpers they
# back-stop. MIN_CASES is a literal; raise it in the SAME edit that adds a row.
MIN_CASES=42
if (( cases < MIN_CASES )); then
  printf 'FATAL: only %d cases ran, floor is %d (a gutted harness reports green)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'FATAL: conservation broken: passes=%d fails=%d cases=%d (a verdict helper was neutered)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
printf '\ncwv-field-rum-9178: %d passed, %d failed, cases=%d (floor %d)\n' "$passes" "$fails" "$cases" "$MIN_CASES"
(( fails == 0 ))
