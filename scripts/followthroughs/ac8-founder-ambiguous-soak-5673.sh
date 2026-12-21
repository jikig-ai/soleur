#!/usr/bin/env bash
# Follow-through verification for #5673 (AC8 post-deploy soak of PR #5671).
#
# PR #5671 added the connect-time duplicate-solo guard (ADR-044 Amendment
# 2026-06-29). The webhook founder resolver's `soloRows.length > 1` ambiguous
# branch is RETAINED as the backstop canary; it pages as `op:founder-ambiguous`
# (Sentry issue WEB-PLATFORM-3M) whenever a duplicate-solo pair is hit at
# webhook time. AC8 requires that signal to hold at ~0 over a 7-day post-deploy
# soak — proving the connect-time block keeps new duplicates from forming AND
# no pre-existing pair remains. When it holds, this issue closes and ADR-044
# Amendment 2026-06-29 is considered accepted (adopting → accepted).
#
# Asserts ZERO Sentry events at level=error for `op:founder-ambiguous` in the
# window from just-after the PR #5671 deploy (2026-06-29T16:00:00Z, after the
# 14:49Z merge + web-platform-release live-verify success) to now. The directive's
# `earliest=2026-07-06T18:00:00Z` gates the first real check to ≥7 days post-deploy,
# and the explicit `start=` pins the window strictly after deploy so the morning
# 2026-06-29 pre-deploy burst (last seen ~10:44Z) is naturally excluded.
#
# Exit semantics (per sweep-followthroughs.sh contract):
#   0 = PASS       (zero error-level op:founder-ambiguous events; sweeper closes #5673)
#   1 = FAIL       (>=1 event in window; a duplicate slipped past the block — leave open, investigate)
#   * = TRANSIENT  (Sentry API unreachable / auth / parse failure; retry next sweep)
#
# Required env: SENTRY_ACTIONS_RO_TOKEN (wired in scheduled-followthrough-sweeper.yml
#   as secrets.SENTRY_ACTIONS_RO_TOKEN -- the org-level read-only `actions-read-prd` integration, ADR-031;
#   rotation: knowledge-base/engineering/operations/runbooks/sentry-actions-ro-token-rotation.md).
#   Mirrors reconcile-ff-only-sentry-4977.sh.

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

# `op:` tag is set by the webhook founder resolver's reportSilentFallback; the
# retained `soloRows.length > 1` branch fingerprints as op:founder-ambiguous.
# level:error excludes any info-level breadcrumb.
QUERY='op:founder-ambiguous level:error'
QUERY_ENC=$(printf '%s' "$QUERY" | jq -sRr @uri)

# Absolute window start pinned just after the #5671 deploy so pre-deploy events
# (incl. the 2026-06-29 morning burst) cannot contaminate the soak verdict.
START="2026-06-29T16:00:00"
END=$(date -u +%Y-%m-%dT%H:%M:%S)

URL="${API}/organizations/${ORG}/events/?dataset=errors&query=${QUERY_ENC}&start=${START}&end=${END}&per_page=10&field=title&field=timestamp&field=level"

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
  echo "PASS: 0 op:founder-ambiguous error events since deploy ($START..$END) — AC8 soak holds; ADR-044 Amendment 2026-06-29 accepted."
  exit 0
fi

echo "FAIL: $EVENT_COUNT op:founder-ambiguous error event(s) since $START — a duplicate-solo pair was hit at webhook time; run the duplicate-solo-repo-detection runbook and re-point before this can close."
printf '%s' "$BODY" | jq -r '.data[] | "  - \(.title) @ \(.timestamp) (id=\(.id))"' | head -10
exit 1
