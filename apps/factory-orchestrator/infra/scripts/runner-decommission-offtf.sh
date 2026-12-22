#!/usr/bin/env bash
# runner-decommission-offtf.sh - the off-Terraform half of the factory-runner decommission (runbook section 7.3).
# Order: pause the heartbeat FIRST (an armed heartbeat must not page while the host goes away), then delete the
# Better Stack log source soleur-factory-runner-stg, then revoke every read token on soleur-factory-runner/stg and
# prove none is left. The Terraform half is two applies of committed diffs through runner-apply.sh: first
# delete_protection = false on the volume; then prevent_destroy removed and runner_enabled = false.
#
# The heartbeat itself is Terraform-owned (CTO ruling F23, apps/web-platform/infra): this script pauses it and
# names its removal as a web-platform diff; it never deletes it.
#
#   runner-decommission-offtf.sh --confirm soleur-factory-runner-stg
#
# Credentials as create-betterstack-source.sh and mint-runner-read-token.sh (environment only, never argv).
# CLOSED ENVIRONMENT as plugins/soleur/scripts/cloudflare-readonly.sh.
# Exit: 0 ok | 1 a step failed (later steps not run) | 10 missing credential | 64 usage | 78 xtrace.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_API_TOKEN:+x}${DOPPLER_TOKEN_TF:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
[ "$(type -t compgen)" = builtin ] || { printf 'runner-decommission-offtf: refused: the environment cannot be listed\n' >&2; exit 64; }
mapfile -t ENV_NAMES < <(compgen -e)
mapfile -t ENV_FUNCS < <(compgen -A function)
ENV_DROP=()
for ENV_N in ${ENV_NAMES[@]+"${ENV_NAMES[@]}"}; do
  case "$ENV_N" in
    BETTERSTACK_API_TOKEN | DOPPLER_TOKEN_TF | DOPPLER_PROJECT | DOPPLER_CONFIG | DOPPLER_ENVIRONMENT | PATH | LC_ALL | DECOM_ENV_CLOSED | PWD | SHLVL | _) : ;;
    *) ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "$ENV_N") ;;
  esac
done
for ENV_N in ${ENV_FUNCS[@]+"${ENV_FUNCS[@]}"}; do ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "BASH_FUNC_${ENV_N}%%"); done
if [ "${#ENV_DROP[@]}" -gt 0 ]; then
  if [ -n "${DECOM_ENV_CLOSED:-}" ]; then printf 'runner-decommission-offtf: refused: the environment is still open after the re-exec\n' >&2; exit 64; fi
  exec /usr/bin/env "${ENV_DROP[@]}" DECOM_ENV_CLOSED=1 "$BASH" "$0" "$@"
fi
unset ENV_NAMES ENV_FUNCS ENV_DROP ENV_N
export LC_ALL=C
PATH=/usr/bin:/bin
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

CURL=/usr/bin/curl
JQ=/usr/bin/jq
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BSS="$SCRIPT_DIR/create-betterstack-source.sh"
MINT="$SCRIPT_DIR/mint-runner-read-token.sh"
NAME='soleur-factory-runner-stg'
TELEMETRY='https://telemetry.betterstack.com/api/v1/sources'

die() { printf 'runner-decommission-offtf: %s\n' "$2" >&2; exit "$1"; }
[ "$#" -eq 2 ] && [ "$1" = --confirm ] && [ "$2" = "$NAME" ] || die 64 "usage: runner-decommission-offtf.sh --confirm $NAME"
[ -n "${BETTERSTACK_API_TOKEN:-}" ] || die 10 'no-credential (BETTERSTACK_API_TOKEN)'
[ -n "${DOPPLER_TOKEN_TF:-}" ] || die 10 'no-credential (DOPPLER_TOKEN_TF)'
# The infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (#13626) has the dp.pt. shape on purpose:
# refused by name, before any use, instead of dying on an opaque Doppler 401.
[ "$DOPPLER_TOKEN_TF" != 'dp.pt.tierAplaceholderNotARealToken0000000000' ] \
  || die 10 "refused: DOPPLER_TOKEN_TF is the infra-credentials loader's withheld stand-in (export the real token)"

# http: the one pinned request helper (BETTERSTACK_API_TOKEN goes only to the Better Stack API bases, curl flag
# pins, xtrace refusal); this script's copy used to send the token to whatever URL it was handed (review CS-01).
# shellcheck source=SCRIPTDIR/lib/runner-http.sh
. "$SCRIPT_DIR/lib/runner-http.sh" || { printf 'runner-decommission-offtf: refused: the credential HTTP helper lib/runner-http.sh could not be loaded\n' >&2; exit 2; }

# 1. pause first
/bin/bash "$BSS" --pause || die 1 'step 1: heartbeat pause failed; nothing else done'

# 2. delete the log source (absent is fine: re-runnable)
r="$(http BETTERSTACK_API_TOKEN GET "$TELEMETRY?per_page=250")"
case "$(printf '%s' "$r" | tail -n 1)" in 2??) : ;; *) die 1 'step 2: source list failed' ;; esac
ids="$(printf '%s' "$r" | sed '$d' | "$JQ" -r --arg n "$NAME" '.data[]? | select(.attributes.name == $n) | .id' 2>/dev/null)"
[ "$(printf '%s' "$ids" | grep -c .)" -le 1 ] || die 1 "step 2: more than one source named $NAME; delete none"
if [ -n "$ids" ]; then
  [[ "$ids" =~ ^[0-9]+$ ]] || die 1 'step 2: bad source id'
  r="$(http BETTERSTACK_API_TOKEN DELETE "$TELEMETRY/$ids")"
  case "$(printf '%s' "$r" | tail -n 1)" in 2??) printf 'source_id=%s deleted\n' "$ids" ;; *) die 1 'step 2: source delete failed' ;; esac
else
  printf 'source %s already absent\n' "$NAME"
fi

# 3. revoke every token on the runner config, then prove none is left
n="$(/bin/bash "$MINT" --count)" || die 1 'step 3: token count failed'
if [ "$n" -gt 0 ]; then
  /bin/bash "$MINT" --revoke-all || die 1 'step 3: revoke-all failed'
fi
[ "$(/bin/bash "$MINT" --count)" = 0 ] || die 1 'step 3: tokens remain on soleur-factory-runner/stg'
printf 'read tokens on soleur-factory-runner/stg: 0\n'
printf 'next: the two runner-apply.sh decommission applies, then remove betteruptime_heartbeat.factory_runner_stg through an apps/web-platform/infra diff, last (F23; runbook section 7.3)\n'
