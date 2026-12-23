#!/usr/bin/env bash
# Thin dedicated-JWT HTTP client for the sole W41 synthetic heartbeat producer
# (POST /api/internal/opencode-telemetry-synthetic). Performs ZERO independent
# outbox/SDK/Sentry emission (DS-10 / CFO ARCH-08).
set -euo pipefail

case "$-" in
  *x*) echo "ERROR: xtrace (-x) is forbidden with credentials" >&2; exit 78 ;;
esac
case ":${SHELLOPTS:-}:" in
  *:xtrace:*) echo "ERROR: xtrace (SHELLOPTS) is forbidden with credentials" >&2; exit 78 ;;
esac

export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/bearer-curl.sh
source "$SCRIPT_DIR/lib/bearer-curl.sh"

TARGET_URL="${OPENCODE_SYNTHETIC_URL:-}"
TOKEN="${OPENCODE_TELEMETRY_SYNTHETIC_TOKEN:-}"
CORRELATION_ID="${1:-w41-$(date -u +%Y%m%dT%H%M%SZ)}"

if [[ -z "$TARGET_URL" || -z "$TOKEN" ]]; then
  echo "ERROR: OPENCODE_SYNTHETIC_URL and OPENCODE_TELEMETRY_SYNTHETIC_TOKEN are required" >&2
  exit 2
fi

if [[ ! "$CORRELATION_ID" =~ ^[A-Za-z0-9._:-]{1,128}$ ]]; then
  echo "ERROR: correlationId contains disallowed characters" >&2
  exit 2
fi

if [[ ! "$TARGET_URL" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/api/internal/opencode-telemetry-synthetic$ ]]; then
  echo "ERROR: OPENCODE_SYNTHETIC_URL must target /api/internal/opencode-telemetry-synthetic over https" >&2
  exit 2
fi

if ! bc_ok_var TOKEN; then
  bc_refuse opencode-telemetry-deadman-writer TOKEN || true
  exit 2
fi

PAYLOAD=$(printf '{"correlationId":"%s"}' "$CORRELATION_ID")

# Pass Authorization header via bc_curl (--config - via process substitution, ADR-280
# TLS/loader env scrubbing, zero SIGPIPE under pipefail, never on argv).
HTTP_CODE=$(
  bc_curl opencode-telemetry-deadman-writer \
    'Authorization:Bearer :TOKEN' \
    -- \
    -sS --fail-with-body -m 10 -o /dev/null -w '%{http_code}' \
    -X POST \
    -H 'Content-Type: application/json' \
    --data-raw "$PAYLOAD" \
    "$TARGET_URL"
) || {
  echo "ERROR: synthetic heartbeat producer call failed" >&2
  exit 1
}

if [[ "$HTTP_CODE" != "202" ]]; then
  echo "ERROR: unexpected HTTP status $HTTP_CODE (expected 202)" >&2
  exit 1
fi

printf 'OK correlation_id=%s http=%s\n' "$CORRELATION_ID" "$HTTP_CODE"
