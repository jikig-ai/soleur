#!/usr/bin/env bash
# Follow-through verification for #9178 (dashboard CWV field RUM) and generalized
# CWV field RUM profiles (W37 / #14417 openrouter-14417-v1 + T47b exit-3 auth unification).
#
# Profiles (CWV_RUM_PROFILE):
#   - dashboard-9178-v1 (default): >=1 vital-bearing /dashboard pageload transaction
#     in [START, now] -> exit 0 PASS; vital-less pageloads -> exit 1 FAIL;
#     zero pageloads / navigation-only -> exit 2 NOT YET.
#   - openrouter-14417-v1 (via scripts/followthroughs/openrouter-cwv-field-rum-14417.sh):
#     requires explicit CWV_RUM_RELEASE and CWV_RUM_ROUTE (default
#     /dashboard/settings/services), pageload-only op filter, ALL FIVE vitals
#     (lcp, fcp, cls, inp, ttfb) present across post-deploy pageloads, fail-closed
#     exact release match (including non-null), and scrub proof (case-insensitive
#     path/token/email/PII checks over requested transaction + user.* columns).
#
# start= IS PINNED STRICTLY AFTER DEPLOY:
#   - CWV_RUM_START        — manual/operator override (ISO instant).
#   - SOLEUR_FT_EARLIEST   — forwarded by sweep-followthroughs.sh from earliest=.
#
# Unified Exit Semantics (T47b + sweep-followthroughs.sh contract):
#   0  = PASS
#   1  = FAIL (dark vitals attachment, missing required vital on openrouter-14417-v1,
#        release mismatch/null, or scrub violation)
#   2  = NOT YET / TRANSIENT (zero pageloads, navigation-only, future START,
#        5xx/429/network error, or unparseable JSON)
#   3  = CANNOT ESTABLISH (missing/malformed SENTRY_ACTIONS_RO_TOKEN, HTTP 401/403
#        auth/authorization rejection, missing/malformed START, unknown profile,
#        or missing/malformed CWV_RUM_RELEASE/CWV_RUM_ROUTE on openrouter-14417-v1)
#   78 = REFUSED under xtrace (-x) with live credential set (#7797)
#
# Error messages are closed classified strings: raw Sentry HTTP bodies and
# unvalidated env inputs are never echoed into stdout/stderr or public comments.
#
# Required env: SENTRY_ACTIONS_RO_TOKEN (wired in scheduled-followthrough-sweeper.yml
#   as secrets.SENTRY_ACTIONS_RO_TOKEN — org-level read-only `actions-read-prd`,
#   ADR-031; rotation: knowledge-base/engineering/operations/runbooks/sentry-actions-ro-token-rotation.md).

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797): tracing echoes commands after
# expansion — a credential prints the moment it is used.
case "$-" in
  *x*)
    if [ -n "${SENTRY_ACTIONS_RO_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (SENTRY_ACTIONS_RO_TOKEN). Unset it to trace safely (see #7797).\n' >&2
      exit 78
    fi
    ;;
esac

# T47b token-shape guard (empty, or any char outside the allowlist, e.g. a newline that would
# inject a curl config directive on the stdin channel below). Never echoes the value.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
if ! _bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}"; then
  echo "CANNOT ESTABLISH: SENTRY_ACTIONS_RO_TOKEN unusable (missing or malformed token)" >&2
  exit 3
fi

PROFILE="${CWV_RUM_PROFILE:-dashboard-9178-v1}"
ROUTE_FILTER=""
RELEASE_FILTER=""
REQ_RELEASE=""
OP_CLAUSE="(transaction.op:pageload OR transaction.op:navigation)"
REQUIRE_ALL_FIVE=0
REQUIRE_SCRUB_PROOF=0
ROUTE_LABEL="/dashboard"

case "$PROFILE" in
  dashboard-9178-v1)
    ROUTE_FILTER="transaction:/dashboard"
    ROUTE_LABEL="/dashboard"
    ;;
  openrouter-14417-v1)
    REQ_RELEASE="${CWV_RUM_RELEASE:-}"
    if ! [[ "$REQ_RELEASE" =~ ^[A-Za-z0-9._:@/+=-]{4,128}$ ]]; then
      echo "CANNOT ESTABLISH: openrouter-14417-v1 requires a valid CWV_RUM_RELEASE pin." >&2
      exit 3
    fi
    REQ_ROUTE="${CWV_RUM_ROUTE:-/dashboard/settings/services}"
    if ! [[ "$REQ_ROUTE" =~ ^/[A-Za-z0-9/_-]{1,128}$ ]]; then
      echo "CANNOT ESTABLISH: openrouter-14417-v1 requires a valid CWV_RUM_ROUTE path pin." >&2
      exit 3
    fi
    ROUTE_FILTER="transaction:${REQ_ROUTE}"
    RELEASE_FILTER="release:${REQ_RELEASE}"
    OP_CLAUSE="transaction.op:pageload"
    ROUTE_LABEL="$REQ_ROUTE"
    REQUIRE_ALL_FIVE=1
    REQUIRE_SCRUB_PROOF=1
    ;;
  *)
    echo "CANNOT ESTABLISH: unknown CWV_RUM_PROFILE (expected dashboard-9178-v1 or openrouter-14417-v1)." >&2
    exit 3
    ;;
esac

ORG="jikigai-eu"
API="https://sentry.io/api/0"

# Post-deploy window start. ISO instant, `Z` optional; validated before it
# reaches the URL because `date -d` accepts natural language ("next friday").
START="${CWV_RUM_START:-${SOLEUR_FT_EARLIEST:-}}"
if [[ -z "$START" ]]; then
  echo "CANNOT ESTABLISH: no post-deploy window start — SOLEUR_FT_EARLIEST unset/empty and no CWV_RUM_START override; refusing to grade an unbounded window." >&2
  exit 3
fi
if ! [[ "$START" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z?$ ]]; then
  echo "CANNOT ESTABLISH: window start is not an ISO instant (YYYY-MM-DDTHH:MM:SS[Z]); refusing to grade." >&2
  exit 3
fi
if ! date -u -d "$START" +%s >/dev/null 2>&1; then
  echo "CANNOT ESTABLISH: window start does not parse as a date; refusing to grade." >&2
  exit 3
fi
START="${START%Z}"
END=$(date -u +%Y-%m-%dT%H:%M:%S)
if [[ "$START" > "$END" ]]; then
  echo "NOT YET: window start $START is in the future (now $END) — the post-deploy window has not opened." >&2
  exit 2
fi

# Single QUERY / QUERY_ENC / /events/?dataset=spans constructor (pinned by scan_spans).
QUERY="${ROUTE_FILTER}${RELEASE_FILTER:+ ${RELEASE_FILTER}} is_transaction:true ${OP_CLAUSE}"
QUERY_ENC=$(printf '%s' "$QUERY" | jq -sRr @uri)
URL="${API}/organizations/${ORG}/events/?dataset=spans&query=${QUERY_ENC}&start=${START}&end=${END}&per_page=100&field=transaction&field=timestamp&field=transaction.op&field=measurements.lcp&field=measurements.fcp&field=measurements.cls&field=measurements.inp&field=measurements.ttfb&field=release&field=user.email&field=user.ip&field=user.id&sort=-timestamp"

# The bearer rides curl's stdin config channel, never its argument list.
RESP=$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \
  -H "Accept: application/json" \
  --config - "$URL" \
  < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN"))

HTTP_STATUS=$(printf '%s' "$RESP" | sed -n '$s/^HTTP_STATUS://p' | tr -d '[:space:]')
BODY=$(printf '%s' "$RESP" | sed '$d')

# T47b unified auth classification: 401/403 -> exit 3 CANNOT ESTABLISH; other non-200 -> exit 2 TRANSIENT.
# Never echo raw Sentry response bodies into logs/comments.
if [[ "$HTTP_STATUS" == "401" || "$HTTP_STATUS" == "403" ]]; then
  echo "CANNOT ESTABLISH: Sentry API authentication/authorization rejected (HTTP ${HTTP_STATUS})" >&2
  exit 3
fi
if [[ "$HTTP_STATUS" != "200" ]]; then
  echo "TRANSIENT: Sentry API returned HTTP ${HTTP_STATUS:-000}" >&2
  exit 2
fi

read -r ROWS PAGELOADS VITALS PAGELOAD_VITALS LCP_C FCP_C CLS_C INP_C TTFB_C SCRUB_BAD RELEASE_BAD < <(
  printf '%s' "$BODY" | jq -r --arg req_rel "$REQ_RELEASE" '
    (if type == "array" then . else .data end) as $d
    | if ($d | type) != "array" then error("no data array") else
        [ ($d | length),
          ([$d[] | select(."transaction.op" == "pageload")] | length),
          ([$d[] | select(
              (."measurements.lcp"  != null) or
              (."measurements.fcp"  != null) or
              (."measurements.cls"  != null) or
              (."measurements.inp"  != null) or
              (."measurements.ttfb" != null))] | length),
          ([$d[] | select(."transaction.op" == "pageload") | select(
              (."measurements.lcp"  != null) or
              (."measurements.fcp"  != null) or
              (."measurements.cls"  != null) or
              (."measurements.inp"  != null) or
              (."measurements.ttfb" != null))] | length),
          ([$d[] | select(."transaction.op" == "pageload" and ."measurements.lcp"  != null)] | length),
          ([$d[] | select(."transaction.op" == "pageload" and ."measurements.fcp"  != null)] | length),
          ([$d[] | select(."transaction.op" == "pageload" and ."measurements.cls"  != null)] | length),
          ([$d[] | select(."transaction.op" == "pageload" and ."measurements.inp"  != null)] | length),
          ([$d[] | select(."transaction.op" == "pageload" and ."measurements.ttfb" != null)] | length),
          ([$d[] | select(
              ((."transaction" // "" | tostring) | test("(@|%40|\uFF20|sk-or-|bearer|[?]|%3f|token=|code=|api_key=|secret=|password=|eyJ)"; "i")) or
              (."user.email" != null) or (."user.ip" != null) or (."user.id" != null) or (.email != null)
            )] | length),
          ([$d[] | select($req_rel != "" and ((.release // "") != $req_rel))] | length)
        ] | @tsv
      end' 2>/dev/null
)

if ! [[ "${ROWS:-}" =~ ^[0-9]+$ && "${PAGELOADS:-}" =~ ^[0-9]+$ && "${VITALS:-}" =~ ^[0-9]+$ && "${PAGELOAD_VITALS:-}" =~ ^[0-9]+$ \
     && "${LCP_C:-}" =~ ^[0-9]+$ && "${FCP_C:-}" =~ ^[0-9]+$ && "${CLS_C:-}" =~ ^[0-9]+$ && "${INP_C:-}" =~ ^[0-9]+$ && "${TTFB_C:-}" =~ ^[0-9]+$ \
     && "${SCRUB_BAD:-}" =~ ^[0-9]+$ && "${RELEASE_BAD:-}" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: could not grade the Sentry response (window $START..$END)" >&2
  exit 2
fi

if (( REQUIRE_SCRUB_PROOF == 1 )) && (( SCRUB_BAD > 0 )); then
  echo "FAIL: $SCRUB_BAD returned transaction row(s) violated scrub proof on profile $PROFILE ($ROUTE_LABEL since $START)" >&2
  exit 1
fi

if [[ -n "$REQ_RELEASE" ]] && (( RELEASE_BAD > 0 )); then
  echo "FAIL: $RELEASE_BAD returned transaction row(s) had missing/mismatched release on profile $PROFILE (expected $REQ_RELEASE)" >&2
  exit 1
fi

if (( REQUIRE_ALL_FIVE == 1 )); then
  if (( PAGELOADS == 0 )); then
    echo "NOT YET: zero $ROUTE_LABEL pageload transactions for release $REQ_RELEASE since $START ($ROWS other row(s)); retry next sweep."
    exit 2
  fi
  if (( LCP_C > 0 && FCP_C > 0 && CLS_C > 0 && INP_C > 0 && TTFB_C > 0 )); then
    echo "PASS: $PAGELOAD_VITALS vital-bearing $ROUTE_LABEL pageload transaction(s) for release $REQ_RELEASE since $START (lcp=$LCP_C fcp=$FCP_C cls=$CLS_C inp=$INP_C ttfb=$TTFB_C; scrub clean; profile $PROFILE)"
    exit 0
  fi
  echo "FAIL: $PAGELOADS $ROUTE_LABEL pageload transaction(s) for release $REQ_RELEASE since $START missing required vital(s) (lcp=$LCP_C fcp=$FCP_C cls=$CLS_C inp=$INP_C ttfb=$TTFB_C; profile $PROFILE)" >&2
  exit 1
fi

if [[ "$PAGELOAD_VITALS" -gt 0 ]]; then
  echo "PASS: $PAGELOAD_VITALS vital-bearing /dashboard pageload transaction(s) since $START ($ROWS row(s), $PAGELOADS pageload, $VITALS vital-bearing overall) — field RUM is landing (#9178)"
  printf '%s\n' "$BODY" | jq -r '(if type == "array" then . else .data end)[] | select((."measurements.lcp" != null) or (."measurements.fcp" != null) or (."measurements.cls" != null) or (."measurements.inp" != null) or (."measurements.ttfb" != null)) | "  - \(."transaction.op") \(."transaction") @ \(.timestamp) lcp=\(."measurements.lcp" // "-") fcp=\(."measurements.fcp" // "-")"' | head -10
  exit 0
fi

if [[ "$PAGELOADS" -gt 0 ]]; then
  echo "FAIL: $PAGELOADS /dashboard pageload transaction(s) landed since $START and NONE carries web-vital measurements — transactions reach Sentry but the vitals attachment is dark (#9178: browserTracingIntegration/webVitals wiring regression)" >&2
  printf '%s\n' "$BODY" | jq -r '(if type == "array" then . else .data end)[] | "  - \(."transaction.op") \(."transaction") @ \(.timestamp)"' | head -10 >&2
  exit 1
fi

echo "NOT YET: zero /dashboard pageload transactions since $START ($ROWS navigation-only/other row(s)) — no sampled dashboard pageload yet at the 0.1 rate, or tracing is entirely dark; retry next sweep."
exit 2
