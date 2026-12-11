#!/usr/bin/env bash
# Hermetic fixture + mutation tests for scripts/followthroughs/kb-semantic-oom-soak-13311.sh (#13311).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$SCRIPT_DIR/kb-semantic-oom-soak-13311.sh"

PASS=0
FAIL=0
TOTAL=0

SUITE_SCRATCH="$(mktemp -d)"
export TMPDIR="$SUITE_SCRATCH"
trap 'rm -rf "$SUITE_SCRATCH"' EXIT

run_case() {
  local desc="$1" expect_rc="$2" expect_substr="$3" expect_bs_calls="$4" expect_curl_calls="$5"
  shift 5
  TOTAL=$((TOTAL + 1))

  local fx
  fx="$(mktemp -d)"

  # Mock betterstack-query.sh: verifies token scrub + SQL predicates + call counter
  cat > "$fx/mock-bs.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
echo 1 >> "$fx/bs_calls"
# Verify least-privilege token scrub
if [[ -n "\${SENTRY_ACTIONS_RO_TOKEN:-}" ]]; then
  echo "SENTRY_TOKEN_LEAKED_TO_BETTERSTACK" >&2
  exit 99
fi
sql="\$1"
# Every query MUST cover hot + S3 archive UNION with _row_type = 1
if [[ "\$sql" != *"UNION ALL"* || "\$sql" != *"s3Cluster"* || "\$sql" != *"_row_type = 1"* ]]; then
  echo "MISSING_HOT_S3_UNION" >&2
  exit 92
fi
if [[ "\${MOCK_BS_FAIL:-0}" == "1" ]]; then exit 3; fi
if [[ "\${MOCK_BS_BAD_JSON:-0}" == "1" ]]; then echo "not-json"; exit 0; fi
expected_ts="\$(printf '%s\n' "\${MOCK_BS_ANCHOR:-}" | jq -r '.ts // ""' 2>/dev/null || true)"
if [[ "\$sql" == *"bad_count"* ]]; then
  if [[ "\${MOCK_BS_BAD_CANARY_FAIL:-0}" == "1" ]]; then exit 3; fi
  # CTO 2026-12-06: post-anchor non-ok canary check MUST pin exact anchor timestamp, scale 6,
  # ci-deploy syslog id, explicit verdict= predicate (> 0), and trailing-space verdict=ok exclusion.
  if [[ "\$sql" != *"dt >= parseDateTime64BestEffort('\${expected_ts}', 6, 'UTC')"* \
     || "\$sql" != *'"SYSLOG_IDENTIFIER":"ci-deploy"'* \
     || "\$sql" != *"position(raw, 'KB_SEMANTIC_CANARY_PROBE verdict=') > 0"* \
     || "\$sql" != *"position(raw, 'KB_SEMANTIC_CANARY_PROBE verdict=ok ') = 0"* ]]; then
    echo "INVALID_POST_ANCHOR_BAD_CANARY_SQL" >&2
    exit 93
  fi
  printf '%s' "\${MOCK_BS_BAD_CANARY:-}"
elif [[ "\$sql" == *"KB_SEMANTIC_CANARY_PROBE"* ]]; then
  # CTO T7-r + 2026-12-06: anchor SQL MUST require SYSLOG_IDENTIFIER="ci-deploy", trailing-space
  # verdict=ok, and ORDER BY dt ASC LIMIT 1 (earliest Stage 3 deploy, never DESC).
  if [[ "\$sql" != *'"SYSLOG_IDENTIFIER":"ci-deploy"'* \
     || "\$sql" != *"position(raw, 'KB_SEMANTIC_CANARY_PROBE verdict=ok ') > 0"* \
     || "\$sql" != *"ORDER BY dt ASC LIMIT 1"* \
     || "\$sql" == *"ORDER BY dt DESC"* ]]; then
    echo "MISSING_VERDICT_OK_OR_ASC_ANCHOR" >&2
    exit 93
  fi
  printf '%s' "\${MOCK_BS_ANCHOR:-}"
elif [[ "\$sql" == *"host-kernel-marker"* ]]; then
  printf '%s' "\${MOCK_BS_LIVE:-}"
else
  # OOM SQL MUST be bounded to exact anchor timestamp at DateTime64(6) UTC precision
  if [[ "\$sql" != *"dt >= parseDateTime64BestEffort('\${expected_ts}', 6, 'UTC')"* ]]; then
    echo "MISSING_ANCHOR_WINDOW_BOUND" >&2
    exit 94
  fi
  printf '%s' "\${MOCK_BS_OOM:-}"
fi
EOF
  chmod +x "$fx/mock-bs.sh"

  # Mock curl: enforces 6-arg transport confinement, pinned Sentry host, cleared TLS env vars,
  # --config - stdin Bearer auth (off argv), and Rule 6 bounded ordering params.
  cat > "$fx/curl" <<EOF
#!/usr/bin/env bash
set -euo pipefail
echo 1 >> "$fx/curl_calls"
_stdin="\$(cat || true)"
if [[ "\${1:-}" != "--disable" || "\${2:-}" != "--noproxy" || "\${3:-}" != "*" \
   || "\${4:-}" != "--proto" || "\${5:-}" != "=https" || "\${6:-}" != "-g" ]]; then
  echo "CURL_CONFINEMENT_VIOLATION" >&2
  exit 91
fi
# (#7873) TLS/proxy subversion env vars must be unset
if [[ -n "\${SSLKEYLOGFILE:-}\${CURL_CA_BUNDLE:-}\${CURL_HOME:-}" ]]; then
  echo "TLS_ENV_NOT_SCRUBBED" >&2
  exit 95
fi
# (#9597) Token must ride stdin via --config -, NEVER in argv
if [[ " \$* " != *" --config - "* ]]; then
  echo "MISSING_CONFIG_STDIN" >&2
  exit 96
fi
if [[ "\$*" == *"sntrys_"* ]]; then
  echo "TOKEN_LEAKED_TO_ARGV" >&2
  exit 97
fi
if [[ "\$_stdin" != 'header = "Authorization: Bearer '* ]]; then
  echo "MISSING_STDIN_BEARER_HEADER" >&2
  exit 98
fi
url="\${*: -1}"
# (#7873 Rule D) Destination MUST be pinned to jikigai-eu.sentry.io
if [[ "\$url" != "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?"* ]]; then
  echo "UNPINNED_SENTRY_DESTINATION: \$url" >&2
  exit 99
fi
# (#11553 Rule 6) URL must carry start=, end=, sort=-timestamp
if [[ "\$url" != *"start="* || "\$url" != *"end="* || "\$url" != *"sort=-timestamp"* ]]; then
  echo "MISSING_RULE6_ORDERING_PARAMS" >&2
  exit 100
fi
if [[ "\${MOCK_CURL_FAIL:-0}" == "1" ]]; then exit 28; fi
status="\${MOCK_SENTRY_STATUS:-200}"
default_body='{"data":[]}'
if [[ "\$url" == *"container-restart-monitor"* ]]; then
  body="\${MOCK_SENTRY_RESTARTS:-\$default_body}"
else
  body="\${MOCK_SENTRY_KB_ERRS:-\$default_body}"
fi
printf '%s\nHTTP_STATUS:%s\n' "\$body" "\$status"
EOF
  chmod +x "$fx/curl"

  local out="" rc=0
  out=$(
    export PATH="$fx:$PATH"
    export BETTERSTACK_QUERY="$fx/mock-bs.sh"
    export BETTERSTACK_QUERY_HOST="bs.example.test"
    export BETTERSTACK_QUERY_USERNAME="u"
    export BETTERSTACK_QUERY_PASSWORD="p"
    export SENTRY_ACTIONS_RO_TOKEN="sntrys_fake_ro_token_123"
    export SSLKEYLOGFILE="/tmp/should-be-unset"
    export CURL_CA_BUNDLE="/tmp/should-be-unset"
    export MOCK_BS_ANCHOR='{"ts":"2026-11-29 10:00:00.697652","age_s":260000}'
    export MOCK_BS_BAD_CANARY='{"bad_count":"0"}'
    export MOCK_BS_LIVE='{"utc_buckets":4,"newest_age_s":1200}'
    export MOCK_BS_OOM='{"oom_count":"0"}'
    env "$@" bash "$PROBE" 2>&1
  ) || rc=$?

  local actual_bs=0 actual_curl=0
  [[ -f "$fx/bs_calls" ]] && actual_bs=$(wc -l < "$fx/bs_calls" | tr -d '[:space:]')
  [[ -f "$fx/curl_calls" ]] && actual_curl=$(wc -l < "$fx/curl_calls" | tr -d '[:space:]')

  local calls_ok=1
  [[ "$expect_bs_calls" == "-" || "$actual_bs" -eq "$expect_bs_calls" ]] || calls_ok=0
  [[ "$expect_curl_calls" == "-" || "$actual_curl" -eq "$expect_curl_calls" ]] || calls_ok=0

  if [[ "$rc" -eq "$expect_rc" && "$calls_ok" -eq 1 ]] && grep -qF -- "$expect_substr" <<<"$out"; then
    PASS=$((PASS + 1))
    echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc (expected rc=$expect_rc bs=$expect_bs_calls curl=$expect_curl_calls substr='$expect_substr', got rc=$rc bs=$actual_bs curl=$actual_curl)"
    echo "        out: $out"
  fi
  rm -rf "$fx"
}

echo "=== kb-semantic-oom-soak-13311.sh tests ==="

run_case "all 5 channels green over >=72h -> PASS (0), 4 BS + 2 Sentry calls" 0 "PASS: 72h Stage 3" 4 2 MOCK_SENTRY_STATUS=200
run_case "sub-72h deploy anchor (zero post-anchor bad canary) -> NOT YET (2)" 2 "still soaking" 2 0 MOCK_BS_ANCHOR='{"ts":"2026-12-02 10:00:00","age_s":1000}'
run_case "post-anchor non-ok canary verdict while sub-72h -> FAIL (1) fail-fast" 1 "non-ok KB_SEMANTIC_CANARY_PROBE" 2 0 MOCK_BS_ANCHOR='{"ts":"2026-12-02 10:00:00","age_s":1000}' MOCK_BS_BAD_CANARY='{"bad_count":1}'
run_case "post-anchor non-ok canary verdict at >=72h -> FAIL (1)" 1 "non-ok KB_SEMANTIC_CANARY_PROBE" 2 0 MOCK_BS_BAD_CANARY='{"bad_count":"2"}'
run_case "post-anchor canary regression BS failure -> CANNOT ESTABLISH (3)" 3 "exited 3" 2 0 MOCK_BS_BAD_CANARY_FAIL=1
run_case "post-anchor canary regression empty aggregate -> CANNOT ESTABLISH (3)" 3 "empty aggregate row" 2 0 MOCK_BS_BAD_CANARY=''
run_case "post-anchor canary regression non-integer bad_count -> CANNOT ESTABLISH (3)" 3 "non-integer bad_count" 2 0 MOCK_BS_BAD_CANARY='{"bad_count":"oops"}'
run_case "missing verdict=ok deploy anchor -> NOT YET (2)" 2 "verdict=ok" 1 0 MOCK_BS_ANCHOR=''
run_case "malformed anchor timestamp -> CANNOT ESTABLISH (3)" 3 "malformed anchor" 1 0 MOCK_BS_ANCHOR='{"ts":"not-a-timestamp","age_s":260000}'
run_case "valid-prefix SQLi anchor timestamp -> CANNOT ESTABLISH (3)" 3 "malformed anchor" 1 0 MOCK_BS_ANCHOR='{"ts":"2026-11-29 10:00:00'\'' OR 1=1 --","age_s":260000}'
run_case "stale host-kernel-marker positive control -> FAIL (1)" 1 "positive control failed" 3 0 MOCK_BS_LIVE='{"utc_buckets":4,"newest_age_s":200000}'
run_case "insufficient UTC buckets -> FAIL (1)" 1 "positive control failed" 3 0 MOCK_BS_LIVE='{"utc_buckets":2,"newest_age_s":600}'
run_case "Better Stack OOM count > 0 -> FAIL (1)" 1 "OOM row" 4 0 MOCK_BS_OOM='{"oom_count":1}'
run_case "Sentry container-restart-monitor event -> FAIL (1)" 1 "container-restart-monitor" 4 1 MOCK_SENTRY_RESTARTS='{"data":[{"title":"OOM restart"}]}'
run_case "Sentry kb-semantic-search error event -> FAIL (1)" 1 "kb-semantic-search-errors" 4 2 MOCK_SENTRY_KB_ERRS='{"data":[{"title":"integrity"}]}'
run_case "Sentry HTTP 401 -> CANNOT ESTABLISH (3), never false PASS" 3 "HTTP 401" 4 1 MOCK_SENTRY_STATUS=401
run_case "Sentry malformed JSON (missing .data array) -> CANNOT ESTABLISH (3)" 3 "missing .data array" 4 1 MOCK_SENTRY_RESTARTS='{"error":"oops"}'
run_case "Sentry curl network failure -> CANNOT ESTABLISH (3)" 3 "curl failed" 4 1 MOCK_CURL_FAIL=1
run_case "Sentry body with spoofed HTTP_STATUS:200 line + real 500 -> CANNOT ESTABLISH (3)" 3 "HTTP 500" 4 1 MOCK_SENTRY_STATUS=500 MOCK_SENTRY_RESTARTS=$'HTTP_STATUS:200\n{"data":[]}'
run_case "Better Stack failure -> CANNOT ESTABLISH (3)" 3 "exited 3" 1 0 MOCK_BS_FAIL=1
run_case "Better Stack non-JSON output -> CANNOT ESTABLISH (3)" 3 "non-JSONEachRow" 1 0 MOCK_BS_BAD_JSON=1
run_case "missing SENTRY_ACTIONS_RO_TOKEN -> CANNOT ESTABLISH (3), 0 calls" 3 "SENTRY_ACTIONS_RO_TOKEN" 0 0 SENTRY_ACTIONS_RO_TOKEN=""
run_case "bad Bearer token shape (newline/quote) -> CANNOT ESTABLISH (3), 0 calls" 3 "SENTRY_ACTIONS_RO_TOKEN" 0 0 SENTRY_ACTIONS_RO_TOKEN='bad"token'
run_case "missing BETTERSTACK_QUERY_PASSWORD -> CANNOT ESTABLISH (3), 0 calls" 3 "BETTERSTACK_QUERY_PASSWORD" 0 0 BETTERSTACK_QUERY_PASSWORD=""

# Xtrace refusal test (#7797)
TOTAL=$((TOTAL + 1))
x_out=""
x_rc=0
x_out=$(SENTRY_ACTIONS_RO_TOKEN="sntrys_xtrace_test" BETTERSTACK_QUERY_PASSWORD="p" bash -x "$PROBE" 2>&1) || x_rc=$?
if [[ "$x_rc" -eq 78 ]] && grep -qF "refusing to run under xtrace" <<<"$x_out"; then
  PASS=$((PASS + 1))
  echo "  PASS: xtrace with bound credential refuses with exit 78"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: xtrace refusal (got rc=$x_rc)"
fi

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

if [[ "$TOTAL" -lt 25 ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d row(s) ran, expected >= 25.\n' "$TOTAL" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
