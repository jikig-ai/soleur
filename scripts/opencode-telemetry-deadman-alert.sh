#!/usr/bin/env bash
# Independent W41 dead-man alert delivery via Resend (unarmed pending OD-09).
# Refuses xtrace and passes bearer token strictly via bc_curl (--config - stdin).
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

VERDICT="${1:-}"
ARMED="${OPENCODE_DEADMAN_ALERT_ARMED:-0}"
RECIPIENT="${OPENCODE_DEADMAN_RECIPIENT:-}"
RESEND_KEY="${RESEND_API_KEY:-}"

if [[ -z "$VERDICT" ]]; then
  echo "ERROR: verdict argument required" >&2
  exit 2
fi

if [[ ! "$VERDICT" =~ ^(PASS|PARTIAL_OUTAGE|TOTAL_OUTAGE|CANNOT_ESTABLISH)$ ]]; then
  echo "ERROR: invalid verdict (allowed: PASS, PARTIAL_OUTAGE, TOTAL_OUTAGE, CANNOT_ESTABLISH)" >&2
  exit 2
fi

if [[ "$VERDICT" == "PASS" ]]; then
  printf 'ALERT_SKIPPED verdict=PASS\n'
  exit 0
fi

if [[ "$ARMED" != "1" ]]; then
  printf 'ALERT_UNARMED_DRYRUN verdict=%s (OD-09 pending)\n' "$VERDICT"
  exit 0
fi

if [[ -z "$RECIPIENT" || -z "$RESEND_KEY" ]]; then
  echo "ERROR: OPENCODE_DEADMAN_RECIPIENT and RESEND_API_KEY required when armed" >&2
  exit 2
fi

if [[ ! "$RECIPIENT" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
  echo "ERROR: OPENCODE_DEADMAN_RECIPIENT is not a valid email address" >&2
  exit 2
fi

if ! bc_ok_var RESEND_KEY; then
  bc_refuse opencode-telemetry-deadman-alert RESEND_KEY || true
  exit 2
fi

RESEND_FROM="alerts@soleur.ai"
BODY=$(printf '{"from":"%s","to":["%s"],"subject":"OpenCode telemetry dead-man: %s","text":"Independent reader verdict: %s"}' "$RESEND_FROM" "$RECIPIENT" "$VERDICT" "$VERDICT")

HTTP_CODE=$(
  bc_curl opencode-telemetry-deadman-alert \
    'Authorization:Bearer :RESEND_KEY' \
    -- \
    -sS -m 10 -o /dev/null -w '%{http_code}' \
    -X POST \
    -H 'Content-Type: application/json' \
    --data-raw "$BODY" \
    "https://api.resend.com/emails"
) || {
  echo "ERROR: Resend alert delivery failed" >&2
  exit 1
}

if [[ "$HTTP_CODE" != "200" && "$HTTP_CODE" != "201" ]]; then
  echo "ERROR: Resend returned HTTP $HTTP_CODE" >&2
  exit 1
fi

printf 'ALERT_SENT verdict=%s http=%s\n' "$VERDICT" "$HTTP_CODE"
