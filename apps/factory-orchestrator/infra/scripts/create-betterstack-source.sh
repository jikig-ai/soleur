#!/usr/bin/env bash
# create-betterstack-source.sh - the factory-runner's Better Stack wiring, outside Terraform (ADR-352,
# CTO rulings T12, F15, F17, F23). Run after A1 (the runner Doppler project and stg environment exist).
#
#   create-betterstack-source.sh            find-or-create the log source soleur-factory-runner-stg (Vector
#                                           platform); FIND the Terraform-owned heartbeat of the same name
#                                           (apps/web-platform/infra, 60 s period, 180 s grace) and refuse to
#                                           create it; write BETTERSTACK_INGEST_TOKEN and BETTERSTACK_HEARTBEAT_URL
#                                           into soleur-factory-runner/stg; print only the source id, ingest host,
#                                           table identifier and heartbeat id. Creates no alert (F15).
#   create-betterstack-source.sh --pause    pause the heartbeat. Every step that removes the host calls it first
#                                           (runner-apply.sh does so itself for a set that deletes or replaces it;
#                                           re-arming goes through arm-heartbeats.sh, runbook section 3.4).
#
# Credentials (environment only, curl configs on a pipe, never argv): BETTERSTACK_API_TOKEN
# (soleur/prd_terraform) and DOPPLER_TOKEN_TF (soleur-infra-privileged/prd). Invocation:
#   doppler run -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN -- \
#     doppler run -p soleur-infra-privileged -c prd -- apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh
#
# CLOSED ENVIRONMENT as plugins/soleur/scripts/cloudflare-readonly.sh.
# Exit: 0 ok | 1 refused or api error | 10 missing credential | 64 usage | 78 xtrace with a credential.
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
TELEMETRY='https://telemetry.betterstack.com/api/v1/sources'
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

# http <cred env name> <method> <url>; a request body, if any, comes on stdin. Prints body then status.
http() {
  local cred="$1" method="$2" url="$3" want
  # Destination pin, bound to the credential: each token goes only to its own vendor's API.
  case "$url" in
    https://telemetry.betterstack.com/api/v1/* | https://uptime.betterstack.com/api/v2/*) want=BETTERSTACK_API_TOKEN ;;
    https://api.doppler.com/v3/*) want=DOPPLER_TOKEN_TF ;;
    *) die 1 'refused: http destination is not a pinned API base' ;;
  esac
  [ "$cred" = "$want" ] || die 1 "refused: $cred is never sent to ${url%%/api/*}"
  if [ "$method" = GET ]; then
    "$CURL" --disable --noproxy '*' -sS --proto '=https' --tlsv1.2 --max-time 30 -X GET \
      -K <(printf 'header = "Authorization: Bearer %s"\n' "${!cred}") -w '\n%{http_code}' "$url" 2>/dev/null
  else
    "$CURL" --disable --noproxy '*' -sS --proto '=https' --tlsv1.2 --max-time 30 -X "$method" \
      -K <(printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "${!cred}") \
      --data-binary @- -w '\n%{http_code}' "$url" 2>/dev/null
  fi
}
st() { printf '%s' "$1" | tail -n 1; }
bd() { printf '%s' "$1" | sed '$d'; }
ok2xx() { case "$(st "$1")" in 2??) return 0 ;; *) return 1 ;; esac; }

# Heartbeat: find only (F23). The Terraform resource betteruptime_heartbeat.factory_runner_stg owns it.
r="$(http BETTERSTACK_API_TOKEN GET "$UPTIME?per_page=250")"
ok2xx "$r" || die 1 "heartbeat list answered $(st "$r")"
HB="$(bd "$r" | "$JQ" -c --arg n "$NAME" '[.data[]? | select(.attributes.name == $n)]' 2>/dev/null)" || die 1 'bad-response (heartbeats)'
[ "$(printf '%s' "$HB" | "$JQ" 'length')" = 1 ] || die 1 "refused: expected exactly one heartbeat named $NAME (it is created by apps/web-platform/infra, never here)"
HB_ID="$(printf '%s' "$HB" | "$JQ" -r '.[0].id')"
[[ "$HB_ID" =~ ^[0-9]+$ ]] || die 1 'bad-response (heartbeat id)'

if [ "$PAUSE" -eq 1 ]; then
  r="$(printf '{"paused":true}' | http BETTERSTACK_API_TOKEN PATCH "$UPTIME/$HB_ID")"
  ok2xx "$r" || die 1 "heartbeat pause answered $(st "$r")"
  printf 'heartbeat_id=%s paused=true\n' "$HB_ID"
  exit 0
fi
[ -n "${DOPPLER_TOKEN_TF:-}" ] || die 10 'no-credential (DOPPLER_TOKEN_TF)'
# The infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (#13626) has the dp.pt. shape on purpose:
# refused by name, before any use, instead of dying on an opaque Doppler 401.
[ "$DOPPLER_TOKEN_TF" != 'dp.pt.tierAplaceholderNotARealToken0000000000' ] \
  || die 10 "refused: DOPPLER_TOKEN_TF is the infra-credentials loader's withheld stand-in (export the real token)"

# Source: find or create (Vector platform).
r="$(http BETTERSTACK_API_TOKEN GET "$TELEMETRY?per_page=250")"
ok2xx "$r" || die 1 "source list answered $(st "$r")"
SRC="$(bd "$r" | "$JQ" -c --arg n "$NAME" '[.data[]? | select(.attributes.name == $n)]' 2>/dev/null)" || die 1 'bad-response (sources)'
case "$(printf '%s' "$SRC" | "$JQ" 'length')" in
  1) SRC_JSON="$(printf '%s' "$SRC" | "$JQ" -c '.[0]')"; CREATED=false ;;
  0)
    r="$("$JQ" -nc --arg n "$NAME" '{name: $n, platform: "vector"}' | http BETTERSTACK_API_TOKEN POST "$TELEMETRY")"
    ok2xx "$r" || die 1 "source create answered $(st "$r")"
    SRC_JSON="$(bd "$r" | "$JQ" -c '.data')"; CREATED=true ;;
  *) die 1 "refused: more than one source named $NAME" ;;
esac
unset r SRC
SRC_ID="$(printf '%s' "$SRC_JSON" | "$JQ" -r '.id')"
INGEST_HOST="$(printf '%s' "$SRC_JSON" | "$JQ" -r '.attributes.ingesting_host // empty')"
TABLE="$(printf '%s' "$SRC_JSON" | "$JQ" -r '"t\(.attributes.team_id)_\(.attributes.table_name)_logs"')"
[[ "$SRC_ID" =~ ^[0-9]+$ ]] && [[ "$INGEST_HOST" =~ ^[a-z0-9.-]+$ ]] || die 1 'bad-response (source id or ingest host)'

# Write the two values into soleur-factory-runner/stg. Each value goes from the API response through jq on a
# pipe into curl's stdin body; it is never a shell argument and never printed.
st1="$(printf '%s' "$SRC_JSON" | "$JQ" -c '.attributes.token as $t | {project: "soleur-factory-runner", config: "stg", secrets: {BETTERSTACK_INGEST_TOKEN: $t}}' \
  | http DOPPLER_TOKEN_TF POST "$DOPPLER_SECRETS" 2>/dev/null | tail -n 1)"
[[ "$st1" == 2?? ]] || die 1 'writing BETTERSTACK_INGEST_TOKEN to soleur-factory-runner/stg failed'
st2="$(printf '%s' "$HB" | "$JQ" -c '.[0].attributes.url as $u | {project: "soleur-factory-runner", config: "stg", secrets: {BETTERSTACK_HEARTBEAT_URL: $u}}' \
  | http DOPPLER_TOKEN_TF POST "$DOPPLER_SECRETS" 2>/dev/null | tail -n 1)"
[[ "$st2" == 2?? ]] || die 1 'writing BETTERSTACK_HEARTBEAT_URL to soleur-factory-runner/stg failed'
unset SRC_JSON HB

printf 'source_id=%s created=%s\ningest_host=%s\ntable=%s\nheartbeat_id=%s\n' "$SRC_ID" "$CREATED" "$INGEST_HOST" "$TABLE" "$HB_ID"
printf 'next: land table=%s as RUNNER_BS_TABLE in runner-observability-probe.sh (post-A1 PR, F16) and %s as runner_betterstack_ingest_host in runner.auto.tfvars before A2\n' "$TABLE" "$INGEST_HOST" >&2
