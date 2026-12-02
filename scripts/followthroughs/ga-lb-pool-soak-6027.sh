#!/usr/bin/env bash
# Follow-through soak for epic #6027 — GA LB pool health + serving evidence (AC4/AC11).
#
# After the ga-monitor-fix / ga-pool-update arms apply, asserts over the soak window
# [DEPLOY_TS, DEPLOY_TS+7d]:
#   (0) the app.soleur.ai load balancer references the pool (precondition; CTO D6),
#   (a) CF pool-health API reports both distinct origins, every record healthy:true,
#   (b) https://app.soleur.ai/health serves 200,
#   (c) zero Better Stack incidents open in the window.
#
# LIMITS. (0) proves the load balancer references the pool, NOT that it is enabled; the
# references shape is from the docs, unverified live. (c) requests from=<window start day>,
# so an incident that started on an earlier UTC day and stayed open into the window is not
# in the payload and is not counted; one that started earlier that same day is.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS       (all origins healthy + edge 200 + zero incidents in-window)
#   1 = FAIL       (any probe red — leave the tracker open, investigate; a later read
#                   fault does not mask an earlier red leg)
#   2 = NOT YET    (deploy anchor absent/unparseable, or the window has not elapsed
#                   — the mirror of post-deploy-incident-soak.sh's anchor arm; or the
#                   account is not the Soleur one, or the window opens before Load
#                   Balancing was bought or before the pool existed, #12983)
#   3 = TRANSIENT  (API/auth/parse failure — CANNOT ESTABLISH; retry next sweep)
#
# DEPLOY ANCHOR. The sweeper execs probes argv-free under `env -i`; the ONLY
# per-tracker channel is earliest= -> SOLEUR_FT_EARLIEST plus the declared
# secrets= names — DEPLOY_TS_EPOCH has no delivery channel under it. The
# directive's `earliest=<flip+7d>` is the soak window END (the
# post-deploy-incident-soak.sh convention), so deploy_ts = earliest - 7d. A
# manual run may pin DEPLOY_TS_EPOCH directly as an override.
#
# Required env (declare via secrets=): CF_API_TOKEN, CF_ACCOUNT_ID,
#   BETTERSTACK_API_TOKEN — the incident leg is REQUIRED (absent => TRANSIENT,
#   never a silent skip of a finding leg).
#
# ACCOUNT. CF_ACCOUNT_ID must be the Soleur account: the two GitHub secrets hold
# pre-move values until P5-GH-SECRET rotates them (#12983), and the old account's pools
# would grade the wrong load balancer. The rotated CF_API_TOKEN is an account token with
# `Load Balancing: Monitors and Pools: Read` and nothing else, never the infra token.
#
# RETIREMENT: retires when the #6027 tracker closes — nothing else consumes this
# probe. Also NOT YET while cf_load_balancing_enabled is false (the LB gate below is a
# revert guard since #12983 turned the flag on). `gh issue list --label follow-through` first; a closed-within-lookback
# tracker still runs it.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${CF_API_TOKEN:+x}${BETTERSTACK_API_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797).\n' >&2
      exit 78
    fi ;;
esac

export LC_ALL=C
# Same TLS-subversion prologue as betterstack-query.sh / the sibling probes: under
# the sweeper's env -i these are absent anyway; a local doppler run could set them.
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS
export TMPDIR="${TMPDIR:-/var/tmp}"

_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
fail=0
# A leg that already failed stays a FAIL: a later read fault must not mask it.
transient() { printf '[TRANSIENT] %s\n' "$1" >&2; [ "$fail" -eq 0 ] || exit 1; exit 3; }
notyet()    { printf '[NOT YET] %s\n'   "$1" >&2; exit 2; }

# ISO-8601 -> epoch. GNU `date -d` first, BSD/macOS `date -j -f` fallback — the
# sibling probe's conversion, verbatim.
iso_epoch() {
  date -u -d "$1" +%s 2>/dev/null && return 0
  date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null
}
epoch_day() {
  date -u -d "@$1" +%F 2>/dev/null || date -u -r "$1" +%F 2>/dev/null
}
# Canonical ISO-8601 UTC ONLY — earliest= is issue-body data any member can edit,
# and GNU `date -d` accepts natural-language single tokens ("now", "@epoch") that
# would silently move the window (post-deploy-incident-soak.sh precedent).
canonical_iso() { [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; }

command -v jq   >/dev/null 2>&1 || transient "jq not on PATH"
command -v curl >/dev/null 2>&1 || transient "curl not on PATH"

for v in CF_API_TOKEN CF_ACCOUNT_ID; do
  if [ -z "${!v:-}" ]; then transient "$v unset — cannot establish verdict (declare it in the directive's secrets=)"; fi
done
_bearer_ok "${CF_API_TOKEN:-}" || transient "CF_API_TOKEN fails shape guard"
# REQUIRED leg input, never a silent skip — but bound via ${VAR:-} so an absent
# secret exits 3 TRANSIENT instead of unbound-exit-1 under set -u (rc 1 reopens a
# closed tracker on a read fault).
_bearer_ok "${BETTERSTACK_API_TOKEN:-}" || transient "BETTERSTACK_API_TOKEN unset/bad shape — the incident leg cannot be established"

# ── LB gate (#12931, on since #12983) ─────────────────────────────────────────
# While the committed cf_load_balancing_enabled default is anything but true, the GA
# pool, monitor and LB are count = 0 and leg (a) would red the tracker every sweep. The
# verdict is then NOT YET (2), never PASS (the soak never completed) and never FAIL
# (nothing regressed). It sits after the secret gates so an env -i run still exits TRANSIENT first, and before
# any network call. Same parser as cf-lb-overlay.yml's lb_enabled_gate job.
_SOAK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)" || transient "cannot resolve the repository root"
_SOAK_VARS="${_SOAK_ROOT}/apps/web-platform/infra/variables.tf"
[[ -r "$_SOAK_VARS" ]] || transient "cannot read ${_SOAK_VARS} — whether Load Balancing is enabled is unknown"
# shellcheck source=tests/scripts/lib/cf-lb-overlay-gate.sh
source "${_SOAK_ROOT}/tests/scripts/lib/cf-lb-overlay-gate.sh" 2>/dev/null || transient "cannot source the LB gate lib"
if ! cf_lb_gate_lb_enabled "$_SOAK_VARS" >/dev/null 2>&1; then
  notyet "Load Balancing is gated off (cf_load_balancing_enabled defaults false) — the GA pool this soak reads does not exist; NOT YET until the flag is re-landed"
fi

# ── Account pin and window floor (#12983) ─────────────────────────────────────
# Both are literals on purpose: the secret is the value under test, so it cannot also be
# the expectation. The floor is the day Load Balancing was bought on the Soleur account.
SOLEUR_CF_ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"
LB_BOUGHT_EPOCH=1795910400   # 2026-11-29T00:00:00Z
if [[ "$CF_ACCOUNT_ID" != "$SOLEUR_CF_ACCOUNT_ID" ]]; then
  notyet "CF_ACCOUNT_ID is not the Soleur account — the repository secrets likely still hold pre-move values (P5-GH-SECRET, #12983); no call made"
fi

# ── Deploy anchor ─────────────────────────────────────────────────────────────
DEPLOY_TS_EPOCH="${DEPLOY_TS_EPOCH:-}"
ANCHOR_SRC="DEPLOY_TS_EPOCH"
if [[ -z "$DEPLOY_TS_EPOCH" ]]; then
  earliest="${SOLEUR_FT_EARLIEST:-}"
  [[ -n "$earliest" ]] || notyet "no deploy anchor — DEPLOY_TS_EPOCH unset and SOLEUR_FT_EARLIEST absent (under the sweeper, earliest=<flip+7d> is the window END)"
  canonical_iso "$earliest" || notyet "SOLEUR_FT_EARLIEST '${earliest}' is not canonical ISO-8601 UTC (YYYY-MM-DDTHH:MM:SSZ) — issue-body data is not trusted at read"
  earliest_epoch="$(iso_epoch "$earliest" || true)"
  [[ -n "${earliest_epoch:-}" ]] || notyet "SOLEUR_FT_EARLIEST '${earliest}' is not a parseable ISO timestamp"
  DEPLOY_TS_EPOCH=$(( earliest_epoch - 604800 ))
  ANCHOR_SRC="the tracker's earliest="
fi
# No leading zero (bash arithmetic would read octal) and at most 10 digits (no overflow).
[[ "$DEPLOY_TS_EPOCH" =~ ^(0|[1-9][0-9]{0,9})$ ]] || transient "deploy anchor '${DEPLOY_TS_EPOCH}' (from ${ANCHOR_SRC}) not epoch digits"
if (( DEPLOY_TS_EPOCH < LB_BOUGHT_EPOCH )); then
  notyet "soak window opens before Load Balancing was bought on the Soleur account (anchor ${DEPLOY_TS_EPOCH} < ${LB_BOUGHT_EPOCH}) — the anchor from ${ANCHOR_SRC} predates the rebuild"
fi
END=$(( DEPLOY_TS_EPOCH + 604800 ))
NOW=$(date -u +%s)
if (( NOW < END )); then
  notyet "soak window [${DEPLOY_TS_EPOCH} .. ${END}] has not fully elapsed — the sweeper's earliest= gate should already have deferred this"
fi

CF="https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}"
UPTIME_HOST="uptime.betterstack.com"
WORK="$(mktemp -d -t soak6027.XXXXXXXX)" || transient "mktemp failed"
trap 'rm -rf "$WORK"' EXIT

# The bearer rides curl's stdin --config channel, never argv (#9597 Rule E).
cf_get() { # <url> -> body
  curl --disable --noproxy '*' -sf --max-time 10 --proto '=https' --max-redirs 0 \
    --config - "$1" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN")
}

# One Cloudflare read into BODY; a read fault or an envelope without success:true is TRANSIENT.
cf_read() { # <label> <url>
  BODY=$(cf_get "$2") || transient "$1 read failed"
  printf '%s' "$BODY" | jq -e '.success == true' >/dev/null 2>&1 || transient "$1 answered without success:true"
}

cf_read "pool list" "${CF}/load_balancers/pools"
POOLS=$(printf '%s' "$BODY" | jq -c 'if (.result | type) == "array" then [.result[] | select(.name == "web-1")] else error("off-shape") end' 2>/dev/null) \
  || transient "pool list unparseable"
POOL_N=$(printf '%s' "$POOLS" | jq 'length')
[[ "$POOL_N" == 1 ]] || transient "${POOL_N} pools are named web-1 in the account, exactly 1 is required — cannot tell which pool to grade"
POOL_ID=$(printf '%s' "$POOLS" | jq -r '.[0].id')
POOL_CREATED=$(printf '%s' "$POOLS" | jq -r '.[0].created_on // ""')
[[ "$POOL_ID" =~ ^[0-9a-f]+$ ]] || transient "web-1 pool id unresolvable or off-shape ('${POOL_ID}') — refusing to re-interpolate it"
# The window must not open before the pool existed (CTO R4, #12983). Whether the new account's API
# returns created_on is unverified, so an absent or off-shape value is CANNOT ESTABLISH.
[[ "$POOL_CREATED" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]+)?Z$ ]] \
  || transient "web-1 pool created_on absent or off-shape ('${POOL_CREATED}')"
POOL_CREATED_EPOCH="$(iso_epoch "${BASH_REMATCH[1]}Z" || true)"
[[ "$POOL_CREATED_EPOCH" =~ ^[0-9]+$ ]] || transient "web-1 pool created_on '${POOL_CREATED}' does not parse"
if (( POOL_CREATED_EPOCH > DEPLOY_TS_EPOCH )); then
  notyet "pool ${POOL_ID} was created after the soak window opens (${POOL_CREATED} vs anchor ${DEPLOY_TS_EPOCH}) — the anchor from ${ANCHOR_SRC} must not precede the pool's creation"
fi

# (0) the app.soleur.ai load balancer references this pool (CTO D6, #12983). Anything else is
#     CANNOT ESTABLISH: the live shape is unverified, so a miss is never a verdict.
cf_read "pool references" "${CF}/load_balancers/pools/${POOL_ID}/references"
LB_REFS=$(printf '%s' "$BODY" | jq 'if (.result | type) == "array" then [.result[] | select(.reference_type == "referrer" and .resource_type == "load_balancer" and .resource_name == "app.soleur.ai")] | length else error("off-shape") end' 2>/dev/null) \
  || transient "pool references payload unparseable"
[[ "$LB_REFS" =~ ^[1-9][0-9]*$ ]] || transient "no load balancer named app.soleur.ai references pool ${POOL_ID}"

# (a) pool health — two DISTINCT origin addresses are required (the pooled set is {web-1, web-2}; many
#     PoPs reporting one origin are one member), and every record of every PoP must read healthy:true.
#     Fewer than 2 is TRANSIENT, not FAIL: membership truth is unreadable.
cf_read "pool-health" "${CF}/load_balancers/pools/${POOL_ID}/health"
POOL_HEALTH="$BODY"
ORIGINS=$(printf '%s' "$POOL_HEALTH" | jq -r '[.result.pop_health[].origins[] | keys[]] | unique | length' 2>/dev/null || true)
case "$ORIGINS" in ''|*[!0-9]*) transient "pool-health payload unparseable" ;; esac
if [[ "$ORIGINS" -lt 2 ]]; then
  transient "pop_health carried ${ORIGINS} distinct origin(s) — the pooled set is {web-1, web-2}; a member's health record is missing (membership truth unreadable, not a verdict)"
fi
UNHEALTHY=$(printf '%s' "$POOL_HEALTH" | jq '[.result.pop_health[].origins[][] | select(.healthy != true)] | length' 2>/dev/null || true)
case "$UNHEALTHY" in ''|*[!0-9]*) transient "pool-health unhealthy count unparseable" ;; esac
if [ "$UNHEALTHY" -gt 0 ]; then
  printf '[FAIL] %s origin record(s) unhealthy in pool %s\n' "$UNHEALTHY" "$POOL_ID" >&2; fail=1
fi

# (b) edge serving — a transport failure (curl 000) is CANNOT ESTABLISH, not a red.
CODE=$(curl --disable --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 8 \
  --proto '=https' --max-redirs 0 https://app.soleur.ai/health) || CODE=000   # curl already printed 000; appending would read as a red
case "$CODE" in
  [1-5][0-9][0-9]) ;;
  *) transient "edge probe transport failure (curl code ${CODE}) — serving evidence cannot be established" ;;
esac
if [ "$CODE" != "200" ]; then
  printf '[FAIL] app.soleur.ai/health -> %s\n' "$CODE" >&2; fail=1
fi

# (c) incident window [DEPLOY_TS_EPOCH, +7d] — /api/v2/incidents takes from/to as
#     YYYY-MM-DD; page with per_page=50 and walk pagination.next (host-pinned), then
#     re-assert the window bounds client-side on attributes.started_at so a stubbed
#     or drifted page cannot smuggle an out-of-window row (post-deploy-incident-soak
#     .sh pattern). A row started before the window counts if unresolved when it opens.
#     An unparseable timestamp is a transport fault, never a verdict.
FROM_D=$(epoch_day "$DEPLOY_TS_EPOCH") || transient "could not render window start date"
TO_D=$(epoch_day "$END") || transient "could not render window end date"
[[ -n "$FROM_D" && -n "$TO_D" ]] || transient "could not render window dates"

url="https://${UPTIME_HOST}/api/v2/incidents?per_page=50&from=${FROM_D}&to=${TO_D}"
page=0
: > "$WORK/incidents.ndjson"
while [[ -n "$url" ]]; do
  page=$((page + 1))
  [[ "$page" -le 20 ]] || transient "incidents pagination exceeded 20 pages"   # keeps the worst case under the sweeper's 300 s cap
  case "$url" in
    "https://${UPTIME_HOST}/"*) ;;
    *) transient "refusing off-host pagination.next" ;;
  esac
  body=$(curl --disable --noproxy '*' -sS --max-time 10 --proto '=https' --max-redirs 0 \
    -H 'Accept: application/json' --config - "$url" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$BETTERSTACK_API_TOKEN")) \
    || transient "incidents read did not answer"
  printf '%s' "$body" | jq -e '.data | type == "array"' >/dev/null 2>&1 \
    || transient "incidents payload unparseable"
  printf '%s' "$body" | jq -c '.data[]' >> "$WORK/incidents.ndjson" \
    || transient "incidents page could not be recorded"
  url=$(printf '%s' "$body" | jq -r '.pagination.next // empty' 2>/dev/null) \
    || transient "incidents pagination unreadable"
done
INCIDENTS=$(jq -s --argjson s "$DEPLOY_TS_EPOCH" --argjson e "$END" '
  def ep: sub("\\.[0-9]+";"") | sub("\\+00:00$";"Z") | fromdateiso8601;
  [.[].attributes | . as $a | ($a.started_at | ep) as $t
    | select($t <= $e)
    | select($t >= $s or (if ($a | has("resolved_at")) then ($a.resolved_at == null or ($a.resolved_at | ep) > $s)
                          else error("no resolved_at") end))] | length
  ' "$WORK/incidents.ndjson" 2>/dev/null) || INCIDENTS=""
case "$INCIDENTS" in ''|*[!0-9]*) transient "incident window unparseable" ;; esac
if [ "$INCIDENTS" -gt 0 ]; then
  printf '[FAIL] %s Better Stack incident(s) in soak window\n' "$INCIDENTS" >&2; fail=1
fi

if [ "$fail" -eq 0 ]; then
  printf '[PASS] pool %s all origins healthy; edge 200; %d incidents in window\n' "$POOL_ID" "$INCIDENTS"
fi
exit "$fail"
