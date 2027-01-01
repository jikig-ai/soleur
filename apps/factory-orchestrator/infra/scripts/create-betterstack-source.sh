#!/usr/bin/env bash
# create-betterstack-source.sh - the factory-runner's Better Stack wiring, outside Terraform (ADR-352,
# CTO rulings T12, F15, F17, F23). Run after A1 (the runner Doppler project and stg environment exist).
#
#   create-betterstack-source.sh            find-or-create the log source soleur-factory-runner-stg (Vector
#                                           platform, eu-central-1a, 90 days of retention) and refuse one with
#                                           another region or retention before any Doppler write; FIND the
#                                           Terraform-owned heartbeat of the same name (apps/web-platform/infra,
#                                           60 s period, 180 s grace) and refuse to create it; write
#                                           BETTERSTACK_INGEST_TOKEN and BETTERSTACK_HEARTBEAT_URL into
#                                           soleur-factory-runner/stg; print only the source id, ingest host,
#                                           table identifier and heartbeat id. Creates no alert (F15).
#   create-betterstack-source.sh --pause    pause the heartbeat. Every step that removes the host calls it first
#                                           (runner-apply.sh does so itself for a set that deletes or replaces it;
#                                           re-arming goes through arm-heartbeats.sh, runbook section 3.4).
#
# Credentials (environment only, curl configs on a pipe, never argv): BETTERSTACK_API_TOKEN
# (soleur/prd_terraform) and DOPPLER_TOKEN_TF (soleur-infra-privileged/prd). Invocation:
#   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN -- \
#     doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh
#
# CLOSED ENVIRONMENT as plugins/soleur/scripts/cloudflare-readonly.sh.
# Exit: 0 ok | 1 refused or api error | 2 the HTTP helper could not be loaded | 10 missing credential |
#       64 usage or a refused environment or input | 78 xtrace with a credential.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_API_TOKEN:+x}${BETTERSTACK_INGEST_TOKEN:+x}${DOPPLER_TOKEN_TF:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
[ "$(type -t compgen)" = builtin ] || { printf 'create-betterstack-source: refused: the environment cannot be listed\n' >&2; exit 64; }
mapfile -t ENV_NAMES < <(compgen -e)
mapfile -t ENV_FUNCS < <(compgen -A function)
ENV_DROP=()
for ENV_N in ${ENV_NAMES[@]+"${ENV_NAMES[@]}"}; do
  case "$ENV_N" in
    BETTERSTACK_API_TOKEN | DOPPLER_TOKEN_TF | DOPPLER_PROJECT | DOPPLER_CONFIG | DOPPLER_ENVIRONMENT | PATH | LC_ALL | BSS_ENV_CLOSED | PWD | SHLVL | _) : ;;
    *) ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "$ENV_N") ;;
  esac
done
for ENV_N in ${ENV_FUNCS[@]+"${ENV_FUNCS[@]}"}; do ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "BASH_FUNC_${ENV_N}%%"); done
if [ "${#ENV_DROP[@]}" -gt 0 ]; then
  if [ -n "${BSS_ENV_CLOSED:-}" ]; then printf 'create-betterstack-source: refused: the environment is still open after the re-exec\n' >&2; exit 64; fi
  exec /usr/bin/env "${ENV_DROP[@]}" BSS_ENV_CLOSED=1 "$BASH" "$0" "$@"
fi
unset ENV_NAMES ENV_FUNCS ENV_DROP ENV_N
export LC_ALL=C
PATH=/usr/bin:/bin
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

CURL=/usr/bin/curl
JQ=/usr/bin/jq

NAME='soleur-factory-runner-stg'
# v2, as the bastion source was created (#13157): it is the version seen to honour data_region and logs_retention.
TELEMETRY='https://telemetry.betterstack.com/api/v2/sources'
# The log region and retention that docs/legal/data-protection-disclosure.md names for Better Stack. Without data_region
# the vendor uses the organization default, and a source's region cannot be changed later (#14503: the first one was in
# us-west-2a).
REGION='eu-central-1a'
RETENTION=90
UPTIME='https://uptime.betterstack.com/api/v2/heartbeats'
DOPPLER_SECRETS='https://api.doppler.com/v3/configs/config/secrets'

die() { printf 'create-betterstack-source: %s\n' "$2" >&2; exit "$1"; }
PAUSE=0
case "$#:${1:-}" in
  0:) : ;;
  1:--pause) PAUSE=1 ;;
  *) die 64 'usage: create-betterstack-source.sh [--pause]' ;;
esac
[ -n "${BETTERSTACK_API_TOKEN:-}" ] || die 10 'no-credential (BETTERSTACK_API_TOKEN)'

# http / st / bd / ok2xx: the one pinned request helper (credential -> its own vendor base, curl flag pins,
# xtrace refusal). A request body, if any, comes on stdin (`-`).
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/lib/runner-http.sh
. "$SCRIPT_DIR/lib/runner-http.sh" || { printf 'create-betterstack-source: refused: the credential HTTP helper lib/runner-http.sh could not be loaded\n' >&2; exit 2; }

# Heartbeat: find only (F23). The Terraform resource betteruptime_heartbeat.factory_runner_stg owns it.
r="$(http BETTERSTACK_API_TOKEN GET "$UPTIME?per_page=250")"
ok2xx "$r" || die 1 "heartbeat list answered $(st "$r")"
HB="$(bd "$r" | "$JQ" -c --arg n "$NAME" '[.data[]? | select(.attributes.name == $n)]' 2>/dev/null)" || die 1 'bad-response (heartbeats)'
[ "$(printf '%s' "$HB" | "$JQ" 'length')" = 1 ] || die 1 "refused: expected exactly one heartbeat named $NAME (it is created by apps/web-platform/infra, never here)"
HB_ID="$(printf '%s' "$HB" | "$JQ" -r '.[0].id')"
[[ "$HB_ID" =~ ^[0-9]+$ ]] || die 1 'bad-response (heartbeat id)'

if [ "$PAUSE" -eq 1 ]; then
  r="$(printf '{"paused":true}' | http BETTERSTACK_API_TOKEN PATCH "$UPTIME/$HB_ID" -)"
  ok2xx "$r" || die 1 "heartbeat pause answered $(st "$r")"
  printf 'heartbeat_id=%s paused=true\n' "$HB_ID"
  exit 0
fi
[ -n "${DOPPLER_TOKEN_TF:-}" ] || die 10 'no-credential (DOPPLER_TOKEN_TF)'
[ "$DOPPLER_TOKEN_TF" != "$DTF_STANDIN" ] \
  || die 10 "refused: DOPPLER_TOKEN_TF is the infra-credentials loader's withheld stand-in (export the real token)"

# Source: find or create (Vector platform).
r="$(http BETTERSTACK_API_TOKEN GET "$TELEMETRY?per_page=250")"
ok2xx "$r" || die 1 "source list answered $(st "$r")"
SRC="$(bd "$r" | "$JQ" -c --arg n "$NAME" '[.data[]? | select(.attributes.name == $n)]' 2>/dev/null)" || die 1 'bad-response (sources)'
case "$(printf '%s' "$SRC" | "$JQ" 'length')" in
  1) SRC_JSON="$(printf '%s' "$SRC" | "$JQ" -c '.[0]')"; CREATED=false ;;
  0)
    r="$("$JQ" -nc --arg n "$NAME" --arg g "$REGION" --argjson d "$RETENTION" '{name: $n, platform: "vector", data_region: $g, logs_retention: $d}' | http BETTERSTACK_API_TOKEN POST "$TELEMETRY" -)"
    ok2xx "$r" || die 1 "source create answered $(st "$r")"
    SRC_JSON="$(bd "$r" | "$JQ" -c '.data')"; CREATED=true ;;
  *) die 1 "refused: more than one source named $NAME" ;;
esac
unset r SRC
SRC_ID="$(printf '%s' "$SRC_JSON" | "$JQ" -r '.id')"
INGEST_HOST="$(printf '%s' "$SRC_JSON" | "$JQ" -r '.attributes.ingesting_host // empty')"
TABLE="$(printf '%s' "$SRC_JSON" | "$JQ" -r '"t\(.attributes.team_id | tostring | ltrimstr("t"))_\(.attributes.table_name | strings)_logs"')"
{ [[ "$SRC_ID" =~ ^[0-9]+$ ]] && [[ "$INGEST_HOST" =~ ^[a-z0-9.-]+$ ]]; } || die 1 'bad-response (source id or ingest host)'
# Region, checked on the host that receives the logs, for a found and a created source alike, before any Doppler write.
[[ "$INGEST_HOST" =~ ^[a-z0-9-]+\."$REGION"\.betterstackdata\.com$ ]] \
  || die 1 "refused: source $SRC_ID is not in $REGION (ingest host $INGEST_HOST); Doppler was not written. Its region cannot be changed: delete the source on the owner's go, then run this again"
DAYS="$(printf '%s' "$SRC_JSON" | "$JQ" -r '.attributes.logs_retention')"
[ "$DAYS" = "$RETENTION" ] \
  || die 1 "refused: source $SRC_ID does not keep its logs for $RETENTION days; Doppler was not written. Set its log retention to $RETENTION days in Better Stack on the owner's go, then run this again"
[[ "$TABLE" =~ ^t[0-9]+_[a-z0-9_]+_logs$ ]] || die 1 "bad-response (table of source $SRC_ID); Doppler was not written"
printf '%s' "$SRC_JSON" | "$JQ" -e '.attributes.token | type == "string" and test("\\A[A-Za-z0-9]+\\z")' >/dev/null 2>&1 \
  || die 1 "bad-response (ingest token of source $SRC_ID); Doppler was not written"
printf '%s' "$HB" | "$JQ" -e '.[0].attributes.url | type == "string" and test("\\Ahttps://uptime\\.betterstack\\.com/api/v1/heartbeat/[A-Za-z0-9]{8,128}\\z")' >/dev/null 2>&1 \
  || die 1 'bad-response (heartbeat url); Doppler was not written'

# Write the two values into soleur-factory-runner/stg. Each value goes from the API response through jq on a
# pipe into curl's stdin body; it is never a shell argument and never printed.
st1="$(printf '%s' "$SRC_JSON" | "$JQ" -c '.attributes.token as $t | {project: "soleur-factory-runner", config: "stg", secrets: {BETTERSTACK_INGEST_TOKEN: $t}}' \
  | http DOPPLER_TOKEN_TF POST "$DOPPLER_SECRETS" - | tail -n 1)"
[[ "$st1" == 2?? ]] || die 1 'writing BETTERSTACK_INGEST_TOKEN to soleur-factory-runner/stg failed'
st2="$(printf '%s' "$HB" | "$JQ" -c '.[0].attributes.url as $u | {project: "soleur-factory-runner", config: "stg", secrets: {BETTERSTACK_HEARTBEAT_URL: $u}}' \
  | http DOPPLER_TOKEN_TF POST "$DOPPLER_SECRETS" - | tail -n 1)"
[[ "$st2" == 2?? ]] || die 1 'writing BETTERSTACK_HEARTBEAT_URL to soleur-factory-runner/stg failed'
unset SRC_JSON HB

printf 'source_id=%s created=%s\ningest_host=%s\ntable=%s\nheartbeat_id=%s\n' "$SRC_ID" "$CREATED" "$INGEST_HOST" "$TABLE" "$HB_ID"
printf 'next: land table=%s as RUNNER_BS_TABLE in runner-observability-probe.sh (post-A1 PR, F16) and %s as runner_betterstack_ingest_host in runner.auto.tfvars before A2\n' "$TABLE" "$INGEST_HOST" >&2
