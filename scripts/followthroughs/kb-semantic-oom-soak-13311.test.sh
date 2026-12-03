#!/usr/bin/env bash
# Hermetic fixture + mutation tests for scripts/followthroughs/kb-semantic-oom-soak-13311.sh (#13311).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$SCRIPT_DIR/kb-semantic-oom-soak-13311.sh"

PASS=0
FAIL=0
TOTAL=0

SUITE_SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/kb-sem-soak-test.XXXXXX")"
export TMPDIR="$SUITE_SCRATCH"
trap 'rm -rf "$SUITE_SCRATCH"' EXIT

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

run_case() {
  local desc="$1" expect_rc="$2" expect_substr="$3"
  shift 3
  TOTAL=$((TOTAL + 1))

  local fx
  fx="$(mktemp -d)"
  assert_fixture_dir "$fx"

  # Mock betterstack-query.sh
  cat > "$fx/mock-bs.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# Verify least-privilege token scrub
if [[ -n "${SENTRY_ACTIONS_RO_TOKEN:-}" ]]; then
  echo "SENTRY_TOKEN_LEAKED_TO_BETTERSTACK" >&2
  exit 99
fi
sql="$1"
if [[ "${MOCK_BS_FAIL:-0}" == "1" ]]; then exit 3; fi
if [[ "${MOCK_BS_BAD_JSON:-0}" == "1" ]]; then echo "not-json"; exit 0; fi
if [[ "$sql" == *"KB_SEMANTIC_CANARY_PROBE"* ]]; then
  printf '%s' "${MOCK_BS_ANCHOR:-}"
elif [[ "$sql" == *"host-kernel-marker"* ]]; then
  printf '%s' "${MOCK_BS_LIVE:-}"
else
  printf '%s' "${MOCK_BS_OOM:-}"
fi
EOF
  chmod +x "$fx/mock-bs.sh"

  # Mock curl (drains stdin, enforces 6-arg transport confinement + --config -)
  cat > "$fx/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# Drain stdin so process substitution never SIGPIPEs
_stdin="$(cat || true)"
if [[ "${1:-}" != "--disable" || "${2:-}" != "--noproxy" || "${3:-}" != "*" \
   || "${4:-}" != "--proto" || "${5:-}" != "=https" || "${6:-}" != "-g" ]]; then
  echo "CURL_CONFINEMENT_VIOLATION" >&2
  exit 91
fi
url="${*: -1}"
if [[ "${MOCK_CURL_FAIL:-0}" == "1" ]]; then exit 28; fi
status="${MOCK_SENTRY_STATUS:-200}"
default_body='{"data":[]}'
if [[ "$url" == *"container-restart-monitor"* ]]; then
  body="${MOCK_SENTRY_RESTARTS:-$default_body}"
else
  body="${MOCK_SENTRY_KB_ERRS:-$default_body}"
fi
printf '%s\nHTTP_STATUS:%s\n' "$body" "$status"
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
    export MOCK_BS_ANCHOR='{"ts":"2026-11-29 10:00:00","age_s":260000}'
    export MOCK_BS_LIVE='{"utc_buckets":4,"newest_age_s":1200}'
    export MOCK_BS_OOM='{"oom_count":0}'
    env "$@" bash "$PROBE" 2>&1
  ) || rc=$?

  if [[ "$rc" -eq "$expect_rc" ]] && printf '%s\n' "$out" | grep -qF -- "$expect_substr"; then
    PASS=$((PASS + 1))
    echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc (expected rc=$expect_rc substr='$expect_substr', got rc=$rc)"
    echo "        out: $out"
  fi
  rm -rf "$fx"
}

echo "=== kb-semantic-oom-soak-13311.sh tests ==="

run_case "all 5 channels green over >=72h -> PASS (0)" 0 "PASS: 72h Stage 3" MOCK_SENTRY_STATUS=200
run_case "sub-72h deploy anchor -> FAIL (1)" 1 "still soaking" MOCK_BS_ANCHOR='{"ts":"2026-12-02 10:00:00","age_s":1000}'
run_case "missing deploy anchor -> FAIL (1)" 1 "no Stage 3" MOCK_BS_ANCHOR=''
run_case "stale host-kernel-marker positive control -> FAIL (1)" 1 "positive control failed" MOCK_BS_LIVE='{"utc_buckets":4,"newest_age_s":200000}'
run_case "insufficient UTC buckets -> FAIL (1)" 1 "positive control failed" MOCK_BS_LIVE='{"utc_buckets":2,"newest_age_s":600}'
run_case "Better Stack OOM count > 0 -> FAIL (1)" 1 "OOM row" MOCK_BS_OOM='{"oom_count":1}'
run_case "Sentry container-restart-monitor event -> FAIL (1)" 1 "container-restart-monitor" MOCK_SENTRY_RESTARTS='{"data":[{"title":"OOM restart"}]}'
run_case "Sentry kb-semantic-search error event -> FAIL (1)" 1 "kb-semantic-search-errors" MOCK_SENTRY_KB_ERRS='{"data":[{"title":"integrity"}]}'
run_case "Sentry HTTP 401 -> TRANSIENT (2), never false PASS" 2 "HTTP 401" MOCK_SENTRY_STATUS=401
run_case "Sentry malformed JSON (missing .data array) -> TRANSIENT (2)" 2 "missing .data array" MOCK_SENTRY_RESTARTS='{"error":"oops"}'
run_case "Better Stack failure -> TRANSIENT (2)" 2 "exited 3" MOCK_BS_FAIL=1
run_case "Better Stack non-JSON output -> TRANSIENT (2)" 2 "non-JSONEachRow" MOCK_BS_BAD_JSON=1
run_case "missing SENTRY_ACTIONS_RO_TOKEN -> TRANSIENT (2)" 2 "SENTRY_ACTIONS_RO_TOKEN" SENTRY_ACTIONS_RO_TOKEN=""

# Xtrace refusal test (#7797)
TOTAL=$((TOTAL + 1))
x_out=""
x_rc=0
x_out=$(SENTRY_ACTIONS_RO_TOKEN="sntrys_xtrace_test" BETTERSTACK_QUERY_PASSWORD="p" bash -x "$PROBE" 2>&1) || x_rc=$?
if [[ "$x_rc" -eq 78 ]] && printf '%s\n' "$x_out" | grep -qF "refusing to run under xtrace"; then
  PASS=$((PASS + 1))
  echo "  PASS: xtrace with bound credential refuses with exit 78"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: xtrace refusal (got rc=$x_rc)"
fi

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

if [[ "$TOTAL" -lt 14 ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d row(s) ran, expected >= 14.\n' "$TOTAL" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
