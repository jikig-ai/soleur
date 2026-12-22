#!/usr/bin/env bash
# Unit & outage-matrix test suite for W41 independent telemetry dead-man scripts.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WRITER="$REPO_ROOT/scripts/opencode-telemetry-deadman-writer.sh"
READER="$REPO_ROOT/scripts/opencode-telemetry-deadman-reader.sh"
ALERT="$REPO_ROOT/scripts/opencode-telemetry-deadman-alert.sh"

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

# 1. All-healthy -> VERDICT=PASS (rc=0)
rc=0
out="$(W41_BETTERSTACK_SEEN=yes W41_SENTRY_SEEN=yes W41_OUTBOX_HEALTHY=yes bash "$READER")" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"VERDICT=PASS"* ]]; then
  pass "reader PASS on all healthy"
else
  fail "reader PASS expected rc=0 got rc=$rc out=$out"
fi

# 2. Partial outage (Better Stack down, Sentry up) -> PARTIAL_OUTAGE (rc=1)
rc=0
out="$(W41_BETTERSTACK_SEEN=no W41_SENTRY_SEEN=yes W41_OUTBOX_HEALTHY=yes bash "$READER")" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"VERDICT=PARTIAL_OUTAGE"* ]]; then
  pass "reader PARTIAL_OUTAGE on Better Stack partition"
else
  fail "reader PARTIAL_OUTAGE expected rc=1 got rc=$rc out=$out"
fi

# 3. Total outage (both external sinks down) -> TOTAL_OUTAGE (rc=1)
rc=0
out="$(W41_BETTERSTACK_SEEN=no W41_SENTRY_SEEN=no W41_OUTBOX_HEALTHY=yes bash "$READER")" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"VERDICT=TOTAL_OUTAGE"* ]]; then
  pass "reader TOTAL_OUTAGE when both sinks down"
else
  fail "reader TOTAL_OUTAGE expected rc=1 got rc=$rc out=$out"
fi

# 4. Unknown or non-yes/no signal -> CANNOT_ESTABLISH (rc=3)
rc=0
out="$(W41_BETTERSTACK_SEEN=unknown W41_SENTRY_SEEN=yes W41_OUTBOX_HEALTHY=yes bash "$READER")" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"VERDICT=CANNOT_ESTABLISH"* ]]; then
  pass "reader CANNOT_ESTABLISH on unknown signal"
else
  fail "reader CANNOT_ESTABLISH expected rc=3 got rc=$rc out=$out"
fi

rc=0
out="$(W41_BETTERSTACK_SEEN=true W41_SENTRY_SEEN=yes W41_OUTBOX_HEALTHY=yes bash "$READER")" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"VERDICT=CANNOT_ESTABLISH"* ]]; then
  pass "reader CANNOT_ESTABLISH on non-allowlisted value (true)"
else
  fail "reader allowlist expected rc=3 got rc=$rc out=$out"
fi

# 5. Alert script stays unarmed dry-run by default (OD-09) and validates verdict allowlist
rc=0
out="$(OPENCODE_DEADMAN_ALERT_ARMED=0 bash "$ALERT" TOTAL_OUTAGE)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"ALERT_UNARMED_DRYRUN"* ]]; then
  pass "alert unarmed dry-run honors OD-09"
else
  fail "alert unarmed dry-run expected rc=0 got rc=$rc out=$out"
fi

rc=0
out="$(OPENCODE_DEADMAN_ALERT_ARMED=0 bash "$ALERT" 'INJECTED"VERDICT' 2>&1)" || rc=$?
if [[ "$rc" -eq 2 ]]; then
  pass "alert rejects non-allowlisted verdict"
else
  fail "alert verdict validation expected rc=2 got rc=$rc"
fi

# 6. Writer refuses xtrace (-x), bad URL, bad correlationId, and control/quote token
rc=0
out="$(bash -x "$WRITER" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 ]]; then
  pass "writer refuses xtrace (-x)"
else
  fail "writer xtrace refusal expected rc=2 got rc=$rc"
fi

rc=0
out="$(OPENCODE_SYNTHETIC_URL="http://insecure.example/api/other" OPENCODE_TELEMETRY_SYNTHETIC_TOKEN="tok" bash "$WRITER" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 ]]; then
  pass "writer refuses non-https or wrong-path URL"
else
  fail "writer URL validation expected rc=2 got rc=$rc"
fi

rc=0
out="$(OPENCODE_SYNTHETIC_URL="https://app.soleur.ai/api/internal/opencode-telemetry-synthetic" OPENCODE_TELEMETRY_SYNTHETIC_TOKEN="tok" bash "$WRITER" 'bad"corr' 2>&1)" || rc=$?
if [[ "$rc" -eq 2 ]]; then
  pass "writer rejects malformed correlationId"
else
  fail "writer correlationId validation expected rc=2 got rc=$rc"
fi

# 7. Stubbed curl tests for writer.sh and armed alert.sh (proves token passed via stdin config, not argv)
STUB_DIR="$(mktemp -d)"
trap 'rm -rf "$STUB_DIR"' EXIT
cat > "$STUB_DIR/curl" <<'STUB'
#!/usr/bin/env bash
printf 'ARGV:%s\n' "$*" > "$STUB_LOG"
cat > "$STUB_STDIN"
printf '%s' "${STUB_HTTP_CODE:-202}"
STUB
chmod +x "$STUB_DIR/curl"

rc=0
out="$(PATH="$STUB_DIR:$PATH" STUB_LOG="$STUB_DIR/w.argv" STUB_STDIN="$STUB_DIR/w.stdin" STUB_HTTP_CODE=202 \
  OPENCODE_SYNTHETIC_URL="https://app.soleur.ai/api/internal/opencode-telemetry-synthetic" \
  OPENCODE_TELEMETRY_SYNTHETIC_TOKEN="synth-token-secret-xyz" \
  bash "$WRITER" "w41-corr-123" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"OK correlation_id=w41-corr-123 http=202"* ]] \
   && ! grep -q "synth-token-secret-xyz" "$STUB_DIR/w.argv" \
   && grep -q "Authorization: Bearer synth-token-secret-xyz" "$STUB_DIR/w.stdin"; then
  pass "writer passes bearer token via curl --config stdin (never argv)"
else
  fail "writer stubbed curl failed rc=$rc out=$out"
fi

rc=0
out="$(PATH="$STUB_DIR:$PATH" STUB_LOG="$STUB_DIR/a.argv" STUB_STDIN="$STUB_DIR/a.stdin" STUB_HTTP_CODE=200 \
  OPENCODE_DEADMAN_ALERT_ARMED=1 \
  OPENCODE_DEADMAN_RECIPIENT="ops-test@example.com" \
  RESEND_API_KEY="re_stub_secret_key" \
  bash "$ALERT" TOTAL_OUTAGE 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"ALERT_SENT verdict=TOTAL_OUTAGE http=200"* ]] \
   && ! grep -q "re_stub_secret_key" "$STUB_DIR/a.argv" \
   && grep -q "Authorization: Bearer re_stub_secret_key" "$STUB_DIR/a.stdin"; then
  pass "armed alert passes Resend key via curl --config stdin (never argv)"
else
  fail "armed alert stubbed curl failed rc=$rc out=$out"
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
