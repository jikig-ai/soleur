#!/usr/bin/env bash
# Follow-through verification for #4246 (AC10 of PR #4226).
#
# Asserts ZERO Sentry events at level=error with tag feature:"workspace-reconcile-push"
# in the 24 hours preceding the check. Warning-level events for non-default-branch
# pushes / workspace_not_ready skips / unmapped installs are expected and tolerated.
#
# Exit semantics (per sweep-followthroughs.sh contract):
#   0 = PASS       (zero error-level events; sweeper closes #4246)
#   1 = FAIL       (≥1 error-level event found; sweeper comments, leaves open)
#   * = TRANSIENT  (Sentry API unreachable, auth failure; retry next sweep)
#
# Required env: SENTRY_ACTIONS_RO_TOKEN
#
# Close criteria (from #4246 / PR #4226 AC10):
#   - Query Sentry for the 24h window before now()
#   - Filter to feature:"workspace-reconcile-push" + level:error
#   - Expected: 0 matching events

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797). Shell tracing echoes commands AFTER
# expansion, so a credential is printed the moment it is used. The test below
# covers EVERY credential this file references and uses `${VAR:+x}`, which is
# non-emptiness WITHOUT expanding the value -- `${VAR:-}` would print it here.
# Tracing stays available with the credentials unset, so this refuses a leak
# without blocking a debugging session.
case "$-" in
  *x*)
    if [ -n "${SENTRY_ACTIONS_RO_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (SENTRY_ACTIONS_RO_TOKEN). Unset it to trace safely (see #7797).
' >&2
      exit 78
    fi
    ;;
esac

# Token-shape guard (empty, or any char outside the allowlist, e.g. a newline that would inject a
# curl config directive on the stdin channel below). Never echoes the value.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
if ! _bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}"; then echo "TRANSIENT: SENTRY_ACTIONS_RO_TOKEN unusable" >&2; exit 2; fi

ORG="jikigai-eu"
API="https://sentry.io/api/0"

# Sentry query: filter by feature tag (set via reportSilentFallback's `feature:`
# arg) AND level=error. statsPeriod=24h gives a rolling 24h window.
QUERY='feature:"workspace-reconcile-push" level:error'

# Encode the query for the URL
QUERY_ENC=$(printf '%s' "$QUERY" | jq -sRr @uri)

# `field=` is REQUIRED by the org events endpoint (HTTP 400 "No columns selected" without it,
# measured 2026-09-11); the parse below reads .title and .id, which these columns carry.
URL="${API}/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&statsPeriod=24h&per_page=10&field=title&field=timestamp&sort=-timestamp"

# The bearer rides curl's stdin config channel, never its argument list.
RESP=$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \
  -H "Accept: application/json" \
  --config - "$URL" \
  < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN"))

HTTP_STATUS=$(printf '%s' "$RESP" | sed -n 's/^HTTP_STATUS://p' | tr -d '[:space:]')
BODY=$(printf '%s' "$RESP" | sed '$d')

if [[ "$HTTP_STATUS" != "200" ]]; then
  echo "TRANSIENT: Sentry API returned $HTTP_STATUS" >&2
  printf '%s\n' "$BODY" | head -c 500 >&2
  exit 2
fi

EVENT_COUNT=$(printf '%s' "$BODY" | jq -r '.data | length // 0' 2>/dev/null)

if ! [[ "$EVENT_COUNT" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: could not parse event count from response" >&2
  printf '%s\n' "$BODY" | head -c 500 >&2
  exit 2
fi

if [[ "$EVENT_COUNT" -eq 0 ]]; then
  echo "PASS: 0 workspace-reconcile-push error events in 24h window"
  exit 0
fi

echo "FAIL: $EVENT_COUNT workspace-reconcile-push error event(s) in 24h window"
printf '%s' "$BODY" | jq -r '.data[] | "  - \(.title) (id=\(.id))"' | head -10
exit 1
