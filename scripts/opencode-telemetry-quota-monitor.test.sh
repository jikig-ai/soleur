#!/usr/bin/env bash
# Unit & threshold/drop/429 mutation suite for W18 external-sink quota monitor.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MON="$REPO_ROOT/scripts/opencode-telemetry-quota-monitor.sh"

passes=0
fails=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# Instrument self-test: drive both pass() and fail() directly and verify both counters move.
_sp=$passes; _sf=$fails
pass "selftest-pass"
fail "selftest-fail-expected" 2>/dev/null
if [[ "$passes" -ne $((_sp + 1)) || "$fails" -ne $((_sf + 1)) ]]; then
  printf 'FATAL: instrument self-test failed\n' >&2
  exit 1
fi
fails=$_sf

# 1. Healthy headroom -> OK (rc=0)
rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=30 W18_SENTRY_UTIL_PCT=40 W18_DROP_OR_429_COUNT=0 bash "$MON")" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"QUOTA_VERDICT=OK"* ]]; then
  pass "healthy utilization reports OK"
else
  fail "expected OK rc=0 got rc=$rc out=$out"
fi

# 2. Better Stack warn threshold (75%) -> WARN (rc=0)
rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=80 W18_SENTRY_UTIL_PCT=40 W18_DROP_OR_429_COUNT=0 bash "$MON")" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"QUOTA_VERDICT=WARN"* ]]; then
  pass "Better Stack warn utilization reports WARN"
else
  fail "expected WARN rc=0 got rc=$rc out=$out"
fi

# 3. Sentry warn threshold (>=75%) -> WARN (rc=0)
rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=20 W18_SENTRY_UTIL_PCT=78 W18_DROP_OR_429_COUNT=0 bash "$MON")" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"QUOTA_VERDICT=WARN"* ]]; then
  pass "Sentry warn utilization reports WARN"
else
  fail "expected Sentry WARN rc=0 got rc=$rc out=$out"
fi

# 4. Better Stack critical threshold (>=90%) -> CRITICAL (rc=1)
rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=92 W18_SENTRY_UTIL_PCT=40 W18_DROP_OR_429_COUNT=0 bash "$MON")" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"QUOTA_VERDICT=CRITICAL"* ]]; then
  pass "Better Stack critical utilization reports CRITICAL"
else
  fail "expected CRITICAL rc=1 got rc=$rc out=$out"
fi

# 5. Sentry critical threshold (>=90%) -> CRITICAL (rc=1)
rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=20 W18_SENTRY_UTIL_PCT=95 W18_DROP_OR_429_COUNT=0 bash "$MON")" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"QUOTA_VERDICT=CRITICAL"* ]]; then
  pass "Sentry critical utilization reports CRITICAL"
else
  fail "expected Sentry CRITICAL rc=1 got rc=$rc out=$out"
fi

# 6. Any 429/drop (>0) even at low utilization -> CRITICAL (rc=1)
rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=10 W18_SENTRY_UTIL_PCT=10 W18_DROP_OR_429_COUNT=1 bash "$MON")" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"QUOTA_VERDICT=CRITICAL"* ]]; then
  pass "429/drop count forces CRITICAL"
else
  fail "expected CRITICAL on drop got rc=$rc out=$out"
fi

# 7. Missing, non-numeric, or inverted thresholds/metrics -> CANNOT_ESTABLISH (rc=3)
rc=0
out="$(bash "$MON")" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"QUOTA_VERDICT=CANNOT_ESTABLISH"* ]]; then
  pass "missing metrics reports CANNOT_ESTABLISH"
else
  fail "expected CANNOT_ESTABLISH rc=3 got rc=$rc out=$out"
fi

rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=abc W18_SENTRY_UTIL_PCT=10 bash "$MON")" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"QUOTA_VERDICT=CANNOT_ESTABLISH"* ]]; then
  pass "non-numeric metrics reports CANNOT_ESTABLISH"
else
  fail "expected CANNOT_ESTABLISH on non-numeric got rc=$rc out=$out"
fi

rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=10 W18_SENTRY_UTIL_PCT=10 W18_WARN_THRESHOLD_PCT='a[0]' bash "$MON")" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"QUOTA_VERDICT=CANNOT_ESTABLISH"* ]]; then
  pass "non-numeric threshold env rejected before arithmetic evaluation"
else
  fail "expected CANNOT_ESTABLISH on non-numeric threshold got rc=$rc out=$out"
fi

rc=0
out="$(W18_BETTERSTACK_UTIL_PCT=10 W18_SENTRY_UTIL_PCT=10 W18_WARN_THRESHOLD_PCT=95 W18_CRIT_THRESHOLD_PCT=80 bash "$MON")" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"QUOTA_VERDICT=CANNOT_ESTABLISH reason=invalid_thresholds"* ]]; then
  pass "WARN_PCT > CRIT_PCT reports CANNOT_ESTABLISH reason=invalid_thresholds"
else
  fail "expected CANNOT_ESTABLISH invalid_thresholds rc=3 got rc=$rc out=$out"
fi

# 8. Refuses xtrace (-x and SHELLOPTS=xtrace) with exit 78
rc=0
out="$(bash -x "$MON" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 ]]; then
  pass "monitor refuses bash -x (rc=78)"
else
  fail "expected bash -x refusal rc=78 got rc=$rc"
fi

rc=0
out="$(env SHELLOPTS=xtrace bash "$MON" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 ]]; then
  pass "monitor refuses SHELLOPTS=xtrace (rc=78)"
else
  fail "expected SHELLOPTS=xtrace refusal rc=78 got rc=$rc"
fi

SELFTEST_PASSES=1
MIN_REAL=12
REAL=$((passes - SELFTEST_PASSES))
if [[ "$REAL" -lt "$MIN_REAL" ]]; then
  printf 'FATAL: anti-vacuity floor tripped (real=%d < min=%d)\n' "$REAL" "$MIN_REAL" >&2
  exit 1
fi

if [[ "$fails" -gt 0 ]]; then
  printf 'SUMMARY: %d passed, %d failed\n' "$REAL" "$fails" >&2
  exit 1
fi
printf 'SUMMARY: %d passed, 0 failed\n' "$REAL"
