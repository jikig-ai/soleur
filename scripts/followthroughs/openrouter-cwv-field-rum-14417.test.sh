#!/usr/bin/env bash
# Exit-code + branch harness for scripts/followthroughs/openrouter-cwv-field-rum-14417.sh
# (W37 #14417 OpenRouter hosted UI field CWV wrapper delegating to cwv-field-rum-9178.sh
# under CWV_RUM_PROFILE=openrouter-14417-v1 + T47b exit-3 auth unification).
#
# Values are synthesized (cq-test-fixtures-synthesized-only).

set -uo pipefail

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/openrouter-cwv-field-rum-14417.sh"
[[ -f "$SUT" ]] || { echo "FATAL: SUT not found at $SUT" >&2; exit 1; }
[[ -x "$SUT" ]] || { echo "FATAL: SUT not executable at $SUT" >&2; exit 1; }

fails=0
passes=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); cases=$((cases + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); cases=$((cases + 1)); }

# Instrument self-test (ADR-193).
p0=$passes; f0=$fails; c0=$cases
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail, expected)" 2>/dev/null
if (( passes != p0 + 1 || fails != f0 + 1 || cases != c0 + 2 )); then
  printf 'FATAL: verdict helpers did not move their counters\n' >&2
  exit 1
fi
passes=$p0; fails=$f0; cases=$c0

WORK="$(mktemp -d -t cwvrum14417.XXXXXXXX)" || { echo "FATAL: no scratch root" >&2; exit 1; }
assert_fixture_dir "$WORK"
readonly WORK
trap 'rm -rf -- "$WORK"' EXIT INT TERM

EARLIEST="2026-12-20T12:00:00Z"
RELEASE="web-platform@2026.12.20-abc1234"
ROUTE="/dashboard/settings/services"

run_probe() {
  local fixture="$1"; shift
  mkdir -p "$WORK/bin"
  cat > "$WORK/bin/curl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$WORK/last-argv"
cat > "$WORK/last-stdin"
case "\${CURL_STUB_MODE:-200}" in
  200) cat "$fixture"; printf '\nHTTP_STATUS:200\n' ;;
  401) printf '{"detail":"Invalid token RAW_401"}\nHTTP_STATUS:401\n' ;;
  403) printf '{"detail":"Forbidden RAW_403"}\nHTTP_STATUS:403\n' ;;
  503) printf 'unavailable RAW_503\nHTTP_STATUS:503\n' ;;
esac
STUB
  chmod +x "$WORK/bin/curl"
  env -i \
    PATH="$WORK/bin:/usr/bin:/bin" \
    HOME="$HOME" \
    SENTRY_ACTIONS_RO_TOKEN=stub-token-14417 \
    SOLEUR_FT_EARLIEST="$EARLIEST" \
    CWV_RUM_RELEASE="$RELEASE" \
    CWV_RUM_ROUTE="$ROUTE" \
    "$@" \
    bash "$SUT" >"$WORK/out" 2>&1
  echo $?
}

expect() {
  local name="$1" want="$2" marker="$3" got
  got="$(cat "$WORK/rc")"
  if [[ "$got" == "$want" ]] && grep -qF -- "$marker" "$WORK/out"; then
    pass "$name (exit $got)"
  else
    fail "$name — expected exit $want + marker '$marker', got exit $got"
    sed 's/^/        | /' "$WORK/out" >&2
  fi
}

echo "== openrouter-cwv-field-rum-14417.sh arms =="

# 1 — PASS: all 5 vitals present, exact route/release, scrub clean.
cat > "$WORK/f-pass.json" <<'EOF'
{"data":[{"transaction":"/dashboard/settings/services","timestamp":"2027-01-16T09:00:00+00:00","transaction.op":"pageload","measurements.lcp":1100.0,"measurements.fcp":520.0,"measurements.cls":0.01,"measurements.inp":72.0,"measurements.ttfb":240.0}]}
EOF
run_probe "$WORK/f-pass.json" > "$WORK/rc"
expect "all 5 vitals + scrub clean -> PASS" 0 "PASS:"
if grep -qF 'release%3Aweb-platform%402026.12.20-abc1234' "$WORK/last-argv" \
   && grep -qF 'transaction%3A%2Fdashboard%2Fsettings%2Fservices' "$WORK/last-argv" \
   && grep -qF 'start=2026-12-20T12:00:00' "$WORK/last-argv"; then
  pass "query pins release, route, and post-deploy start"
else
  fail "query missing release/route/start pin :: $(cat "$WORK/last-argv")"
fi
if ! grep -qF 'stub-token-14417' "$WORK/last-argv" \
   && grep -qxF 'header = "Authorization: Bearer stub-token-14417"' "$WORK/last-stdin"; then
  pass "bearer rides curl stdin only, never argv"
else
  fail "bearer channel broken"
fi

# 2 — FAIL: missing one of the 5 vitals (INP null) -> exit 1 (strict 5-vital bar for #14417).
cat > "$WORK/f-missing-inp.json" <<'EOF'
{"data":[{"transaction":"/dashboard/settings/services","timestamp":"2027-01-16T09:00:00+00:00","transaction.op":"pageload","measurements.lcp":1100.0,"measurements.fcp":520.0,"measurements.cls":0.01,"measurements.inp":null,"measurements.ttfb":240.0}]}
EOF
run_probe "$WORK/f-missing-inp.json" > "$WORK/rc"
expect "missing INP vital -> FAIL" 1 "FAIL:"

# 3 — FAIL: scrub violation (email or secret token in transaction string) -> exit 1.
cat > "$WORK/f-scrub-email.json" <<'EOF'
{"data":[{"transaction":"/dashboard/settings/services/founder@example.test","timestamp":"2027-01-16T09:00:00+00:00","transaction.op":"pageload","measurements.lcp":1100.0,"measurements.fcp":520.0,"measurements.cls":0.01,"measurements.inp":72.0,"measurements.ttfb":240.0}]}
EOF
run_probe "$WORK/f-scrub-email.json" > "$WORK/rc"
expect "unscrubbed email in transaction -> FAIL" 1 "scrub"

cat > "$WORK/f-scrub-key.json" <<'EOF'
{"data":[{"transaction":"/dashboard/settings/services?key=sk-or-v1-leak","timestamp":"2027-01-16T09:00:00+00:00","transaction.op":"pageload","measurements.lcp":1100.0,"measurements.fcp":520.0,"measurements.cls":0.01,"measurements.inp":72.0,"measurements.ttfb":240.0}]}
EOF
run_probe "$WORK/f-scrub-key.json" > "$WORK/rc"
expect "unscrubbed query/key in transaction -> FAIL" 1 "scrub"

# 4 — FAIL: stale release returned -> exit 1.
cat > "$WORK/f-wrong-release.json" <<'EOF'
{"data":[{"transaction":"/dashboard/settings/services","release":"web-platform@old-release","timestamp":"2027-01-16T09:00:00+00:00","transaction.op":"pageload","measurements.lcp":1100.0,"measurements.fcp":520.0,"measurements.cls":0.01,"measurements.inp":72.0,"measurements.ttfb":240.0}]}
EOF
run_probe "$WORK/f-wrong-release.json" > "$WORK/rc"
expect "stale release mismatch -> FAIL" 1 "release"

# 5 — NOT YET: zero pageloads in window -> exit 2.
printf '{"data":[]}\n' > "$WORK/f-empty.json"
run_probe "$WORK/f-empty.json" > "$WORK/rc"
expect "zero pageloads -> NOT YET" 2 "NOT YET:"

# 6 — CANNOT ESTABLISH: missing CWV_RUM_RELEASE pin -> exit 3 (zero curl calls).
rm -f "$WORK/last-argv"
run_probe "$WORK/f-pass.json" CWV_RUM_RELEASE= > "$WORK/rc"
expect "missing CWV_RUM_RELEASE -> CANNOT ESTABLISH" 3 "CWV_RUM_RELEASE"
if [[ ! -e "$WORK/last-argv" ]]; then
  pass "missing CWV_RUM_RELEASE -> zero curl calls"
else
  fail "missing CWV_RUM_RELEASE still invoked curl"
fi

# 7 — T47b CANNOT ESTABLISH: 401/403/missing token -> exit 3, no raw body echo.
run_probe "$WORK/f-pass.json" CURL_STUB_MODE=401 > "$WORK/rc"
expect "HTTP 401 -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: Sentry API authentication/authorization rejected (HTTP 401)"
if ! grep -qF 'RAW_401' "$WORK/out"; then pass "HTTP 401 no raw body"; else fail "HTTP 401 leaked body"; fi

run_probe "$WORK/f-pass.json" CURL_STUB_MODE=403 > "$WORK/rc"
expect "HTTP 403 -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: Sentry API authentication/authorization rejected (HTTP 403)"
if ! grep -qF 'RAW_403' "$WORK/out"; then pass "HTTP 403 no raw body"; else fail "HTTP 403 leaked body"; fi

run_probe "$WORK/f-pass.json" SENTRY_ACTIONS_RO_TOKEN= > "$WORK/rc"
expect "empty token -> CANNOT ESTABLISH (T47b)" 3 "CANNOT ESTABLISH: SENTRY_ACTIONS_RO_TOKEN unusable"

# 8 — TRANSIENT: 503 stays exit 2, no raw body echo.
run_probe "$WORK/f-pass.json" CURL_STUB_MODE=503 > "$WORK/rc"
expect "HTTP 503 -> TRANSIENT" 2 "TRANSIENT: Sentry API returned HTTP 503"
if ! grep -qF 'RAW_503' "$WORK/out"; then pass "HTTP 503 no raw body"; else fail "HTTP 503 leaked body"; fi

# 9 — Xtrace refusal on wrapper itself -> exit 78.
rc=0
env -i PATH="/usr/bin:/bin" HOME="$HOME" SENTRY_ACTIONS_RO_TOKEN=stub-token-14417 \
  bash -x "$SUT" >"$WORK/out" 2>&1 || rc=$?
if [[ "$rc" -eq 78 ]] && grep -qF 'refusing to run under xtrace' "$WORK/out"; then
  pass "wrapper xtrace + credential -> refusal (exit 78)"
else
  fail "wrapper xtrace refusal — got exit $rc"
fi

MIN_CASES=18
if (( cases < MIN_CASES )); then
  printf 'FATAL: only %d cases ran, floor is %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'FATAL: conservation broken: passes=%d fails=%d cases=%d\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
printf '\nopenrouter-cwv-field-rum-14417: %d passed, %d failed, cases=%d (floor %d)\n' "$passes" "$fails" "$cases" "$MIN_CASES"
(( fails == 0 ))
