#!/usr/bin/env bash
# Follow-through soak for #13311 (ADR-337 Stage 3): 72h hosted KB semantic OOM soak.
#
# READ-ONLY, verify-completion (CTO T7-r). Evaluates live Better Stack ClickHouse
# (hot remote() UNION ALL archive s3Cluster()) and Sentry Events API channels:
#   1. Deploy anchor: earliest `SYSLOG_IDENTIFIER="ci-deploy"` row with
#      `KB_SEMANTIC_CANARY_PROBE verdict=ok` in the 30d hot+archive window aged >= 72h,
#      plus zero post-anchor non-`ok` `KB_SEMANTIC_CANARY_PROBE verdict=` rows (fail-fast).
#   2. Web-host liveness (`host-kernel-marker`) across >= 3 distinct UTC day buckets,
#      newest row <= 26h old (positive control against silent ingest blackout).
#   3. Zero kernel OOM rows AND zero `soleur-web-platform` OOM/137/fatal rows in Better Stack
#      since the Stage 3 deploy anchor.
#   4. Zero Sentry `feature:"container-restart-monitor" !op:"recovered"` events in the soak window.
#   5. Zero Sentry `feature:"kb-semantic-search" level:error` events in the soak window.
#
# Exit contract (scripts/sweep-followthroughs.sh):
#   0 = PASS             (all 5 checks green over >= 72h -> ready to authorize role-prd flip)
#   1 = FAIL             (post-anchor non-ok canary probe, dead liveness positive control, OOM detected, or Sentry error detected)
#   2 = NOT YET          (deploy anchor absent or soak window < 72h — still soaking)
#   3 = CANNOT ESTABLISH (missing secret, HTTP != 200, query error, or malformed JSON — retry)
#
# Required env (tracker directive secrets=):
#   BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD,
#   SENTRY_ACTIONS_RO_TOKEN.

set -uo pipefail

# (#7797) Refuse to run under shell tracing while any live credential is bound.
case "$-" in
  *x*)
    if [[ -n "${BETTERSTACK_QUERY_PASSWORD:+x}${SENTRY_ACTIONS_RO_TOKEN:+x}" ]]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

export LC_ALL=C

# (#7873) Clear TLS/CA/proxy-subversion env vars before any credentialed curl.
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME \
      HOSTALIASES LOCALDOMAIN RES_OPTIONS \
      OPENSSL_CONF OPENSSL_MODULES OPENSSL_ENGINES LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT

BETTERSTACK_QUERY="${BETTERSTACK_QUERY:-scripts/betterstack-query.sh}"
SOAK_SECONDS="${KB_SEMANTIC_SOAK_SECONDS:-259200}"
LIVENESS_MAX_STALE_SECONDS="${KB_SEMANTIC_LIVENESS_MAX_STALE_SECONDS:-93600}"
MIN_UTC_BUCKETS="${KB_SEMANTIC_MIN_UTC_BUCKETS:-3}"

if ! [[ "$SOAK_SECONDS" =~ ^[0-9]+$ && "$LIVENESS_MAX_STALE_SECONDS" =~ ^[0-9]+$ && "$MIN_UTC_BUCKETS" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: invalid numeric soak configuration" >&2
  exit 3
fi

# (#9597) Bearer-token shape guard — prevents stdin curl config injection.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
if ! _bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}"; then
  echo "TRANSIENT: SENTRY_ACTIONS_RO_TOKEN missing or invalid shape" >&2
  exit 3
fi
for v in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  if [[ -z "${!v:-}" ]]; then
    echo "TRANSIENT: $v not set" >&2
    exit 3
  fi
done
if [[ ! -f "$BETTERSTACK_QUERY" ]]; then
  echo "TRANSIENT: betterstack query helper missing: $BETTERSTACK_QUERY" >&2
  exit 3
fi

readonly BS_UNION="(SELECT dt, raw FROM remote(\$BS_TABLE) UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)"

run_bs_sql() {
  local sql="$1" out="" rc=0
  # Scrub SENTRY_ACTIONS_RO_TOKEN before invoking betterstack-query.sh (least privilege).
  out=$(env -u SENTRY_ACTIONS_RO_TOKEN bash "$BETTERSTACK_QUERY" "$sql" 2>/dev/null) || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "TRANSIENT: Better Stack query exited $rc" >&2
    return 3
  fi
  if [[ -n "$out" ]]; then
    if ! printf '%s\n' "$out" | jq -e -s 'length > 0 and all(.[]; type == "object")' >/dev/null 2>&1; then
      echo "TRANSIENT: Better Stack returned non-JSONEachRow output" >&2
      return 3
    fi
  fi
  printf '%s' "$out"
  return 0
}

# ---- 1. Deploy anchor >= SOAK_SECONDS + post-anchor canary integrity (hot + S3 archive UNION) ----
# CTO T7-r + 2026-12-06: anchor on the EARLIEST SYSLOG_IDENTIFIER="ci-deploy" row with
# KB_SEMANTIC_CANARY_PROBE verdict=ok (`ORDER BY dt ASC LIMIT 1`, never DESC which resets on
# every routine deploy) and fail fast on any subsequent non-ok verdict since that anchor.
# Uses position() (never LIKE, where underscores are single-char wildcards).
ANCHOR_SQL="SELECT toString(dt) AS ts, greatest(0, toInt64(dateDiff('second', dt, now()))) AS age_s FROM ${BS_UNION} WHERE dt >= now() - INTERVAL 30 DAY AND position(raw, '\"SYSLOG_IDENTIFIER\":\"ci-deploy\"') > 0 AND position(raw, 'KB_SEMANTIC_CANARY_PROBE verdict=ok ') > 0 ORDER BY dt ASC LIMIT 1 FORMAT JSONEachRow"
ANCHOR_OUT=$(run_bs_sql "$ANCHOR_SQL") || exit 3
if [[ -z "$ANCHOR_OUT" ]]; then
  echo "NOT YET: no Stage 3 KB_SEMANTIC_CANARY_PROBE verdict=ok ci-deploy anchor observed yet in Better Stack (30d hot+archive)"
  exit 2
fi
ANCHOR_TS=$(printf '%s\n' "$ANCHOR_OUT" | jq -r '.ts // ""' | head -1)
ANCHOR_AGE_S=$(printf '%s\n' "$ANCHOR_OUT" | jq -r '.age_s // ""' | head -1)
if ! [[ "$ANCHOR_AGE_S" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: non-integer anchor age_s='$ANCHOR_AGE_S'" >&2
  exit 3
fi
if ! [[ "$ANCHOR_TS" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}[[:blank:]T][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z?$ ]] || [[ "$ANCHOR_TS" == *$'\t'* ]]; then
  echo "TRANSIENT: malformed anchor timestamp ts='$ANCHOR_TS'" >&2
  exit 3
fi

# ---- 1b. Post-anchor canary regression check (fail-fast before 72h age gate) ----
BAD_CANARY_SQL="SELECT count() AS bad_count FROM ${BS_UNION} WHERE dt >= parseDateTime64BestEffort('${ANCHOR_TS}', 6, 'UTC') AND position(raw, '\"SYSLOG_IDENTIFIER\":\"ci-deploy\"') > 0 AND position(raw, 'KB_SEMANTIC_CANARY_PROBE verdict=') > 0 AND position(raw, 'KB_SEMANTIC_CANARY_PROBE verdict=ok ') = 0 FORMAT JSONEachRow"
BAD_CANARY_OUT=$(run_bs_sql "$BAD_CANARY_SQL") || exit 3
if [[ -z "$BAD_CANARY_OUT" ]]; then
  echo "TRANSIENT: empty aggregate row from Better Stack post-anchor canary regression query" >&2
  exit 3
fi
BAD_CANARY_COUNT=$(printf '%s\n' "$BAD_CANARY_OUT" | jq -r '.bad_count // ""' | head -1)
if ! [[ "$BAD_CANARY_COUNT" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: non-integer bad_count='$BAD_CANARY_COUNT'" >&2
  exit 3
fi
if [[ "$BAD_CANARY_COUNT" -ne 0 ]]; then
  echo "FAIL: observed ${BAD_CANARY_COUNT} non-ok KB_SEMANTIC_CANARY_PROBE row(s) since deploy anchor ${ANCHOR_TS}"
  exit 1
fi

if [[ "$ANCHOR_AGE_S" -lt "$SOAK_SECONDS" ]]; then
  echo "NOT YET: still soaking — deploy anchor ts=${ANCHOR_TS} age_s=${ANCHOR_AGE_S} < required ${SOAK_SECONDS}s (72h)"
  exit 2
fi

# ---- 2. Positive control: host-kernel-marker liveness (>= 3 UTC day buckets, <= 26h fresh) ----
LIVE_SQL="SELECT count(DISTINCT toDate(dt)) AS utc_buckets, greatest(0, toInt64(dateDiff('second', max(dt), now()))) AS newest_age_s FROM ${BS_UNION} WHERE dt >= now() - INTERVAL 4 DAY AND position(raw, '\"SYSLOG_IDENTIFIER\":\"host-kernel-marker\"') > 0 FORMAT JSONEachRow"
LIVE_OUT=$(run_bs_sql "$LIVE_SQL") || exit 3
if [[ -z "$LIVE_OUT" ]]; then
  echo "FAIL: zero host-kernel-marker liveness rows in 4d window (positive control failed)"
  exit 1
fi
UTC_BUCKETS=$(printf '%s\n' "$LIVE_OUT" | jq -r '.utc_buckets // ""' | head -1)
NEWEST_AGE_S=$(printf '%s\n' "$LIVE_OUT" | jq -r '.newest_age_s // ""' | head -1)
if ! [[ "$UTC_BUCKETS" =~ ^[0-9]+$ && "$NEWEST_AGE_S" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: non-integer liveness metrics buckets='$UTC_BUCKETS' newest_age_s='$NEWEST_AGE_S'" >&2
  exit 3
fi
if [[ "$UTC_BUCKETS" -lt "$MIN_UTC_BUCKETS" || "$NEWEST_AGE_S" -gt "$LIVENESS_MAX_STALE_SECONDS" ]]; then
  echo "FAIL: host-kernel-marker positive control failed (utc_buckets=${UTC_BUCKETS} < ${MIN_UTC_BUCKETS} or newest_age_s=${NEWEST_AGE_S} > ${LIVENESS_MAX_STALE_SECONDS})"
  exit 1
fi

# ---- 3. Better Stack: ZERO kernel OOM & ZERO soleur-web-platform OOM/137/fatal rows since deploy anchor ----
OOM_SQL="SELECT count() AS oom_count FROM ${BS_UNION} WHERE dt >= parseDateTime64BestEffort('${ANCHOR_TS}', 6, 'UTC') AND ((position(raw, '\"SYSLOG_IDENTIFIER\":\"kernel\"') > 0 AND (position(raw, 'Out of memory:') > 0 OR position(raw, 'oom-kill') > 0 OR position(raw, 'Killed process') > 0)) OR (position(raw, '\"CONTAINER_NAME\":\"soleur-web-platform\"') > 0 AND (position(raw, 'JavaScript heap out of memory') > 0 OR position(raw, 'ENOMEM') > 0 OR position(raw, 'exit code 137') > 0))) FORMAT JSONEachRow"
OOM_OUT=$(run_bs_sql "$OOM_SQL") || exit 3
if [[ -z "$OOM_OUT" ]]; then
  echo "TRANSIENT: empty aggregate row from Better Stack OOM query" >&2
  exit 3
fi
OOM_COUNT=$(printf '%s\n' "$OOM_OUT" | jq -r '.oom_count // ""' | head -1)
if ! [[ "$OOM_COUNT" =~ ^[0-9]+$ ]]; then
  echo "TRANSIENT: non-integer oom_count='$OOM_COUNT'" >&2
  exit 3
fi
if [[ "$OOM_COUNT" -ne 0 ]]; then
  echo "FAIL: observed ${OOM_COUNT} kernel or soleur-web-platform OOM row(s) since deploy anchor ${ANCHOR_TS}"
  exit 1
fi

# ---- 4 & 5. Sentry Events API: HTTP-200-first, bounded start/end + sort=-timestamp ----
NOW_EPOCH=$(date -u +%s)
START_EPOCH=$(( NOW_EPOCH - SOAK_SECONDS ))
START_ISO=$(date -u -d "@${START_EPOCH}" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -r "$START_EPOCH" '+%Y-%m-%dT%H:%M:%SZ')
END_ISO=$(date -u -d "@${NOW_EPOCH}" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -r "$NOW_EPOCH" '+%Y-%m-%dT%H:%M:%SZ')

check_sentry_zero() {
  local label="$1" query="$2" query_enc="" resp="" http_status="" body="" count="" rc=0 jq_rc=0
  query_enc=$(printf '%s' "$query" | jq -sRr @uri) || jq_rc=$?
  if [[ "$jq_rc" -ne 0 || -z "$query_enc" ]]; then
    echo "TRANSIENT: failed to URL-encode Sentry query for ${label}" >&2
    return 3
  fi
  # Rule 6 (#11553): start=, end=, and sort=-timestamp on the same logical line as /events/.
  # (#7873 Rule D / #9597): 6-arg transport confinement prefix + hard-pinned destination + stdin Bearer header.
  resp=$(curl --disable --noproxy '*' --proto '=https' -g -sS --max-time 20 -w '\nHTTP_STATUS:%{http_code}' -H "Accept: application/json" --config - "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=10&field=title&field=timestamp&sort=-timestamp" < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN")) || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "TRANSIENT: Sentry curl failed for ${label} (rc=${rc})" >&2
    return 3
  fi
  http_status=$(printf '%s\n' "$resp" | tail -n 1 | sed -n 's/^HTTP_STATUS://p' | tr -d '[:space:]')
  body=$(printf '%s\n' "$resp" | sed '$d')
  if [[ "$http_status" != "200" ]]; then
    echo "TRANSIENT: Sentry API returned HTTP ${http_status:-missing} for ${label}" >&2
    return 3
  fi
  if ! printf '%s' "$body" | jq -e '.data | type == "array"' >/dev/null 2>&1; then
    echo "TRANSIENT: Sentry response missing .data array for ${label}" >&2
    return 3
  fi
  count=$(printf '%s' "$body" | jq -r '.data | length')
  if ! [[ "$count" =~ ^[0-9]+$ ]]; then
    echo "TRANSIENT: non-integer Sentry event count for ${label}" >&2
    return 3
  fi
  if [[ "$count" -ne 0 ]]; then
    echo "FAIL: Sentry ${label} returned ${count} event(s) in [${START_ISO}..${END_ISO}]"
    return 1
  fi
  return 0
}

check_sentry_zero "container-restart-monitor" 'feature:"container-restart-monitor" !op:"recovered"' || exit $?
check_sentry_zero "kb-semantic-search-errors" 'feature:"kb-semantic-search" level:error' || exit $?

echo "PASS: 72h Stage 3 KB semantic OOM soak green (anchor_ts=${ANCHOR_TS} age_s=${ANCHOR_AGE_S} post_anchor_bad_canary=0 utc_buckets=${UTC_BUCKETS} newest_age_s=${NEWEST_AGE_S} bs_oom=0 sentry_restarts=0 sentry_kb_errors=0)"
exit 0
