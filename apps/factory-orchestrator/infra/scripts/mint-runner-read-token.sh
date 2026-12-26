#!/usr/bin/env bash
# mint-runner-read-token.sh - the factory-runner host's Doppler read token, minted OUTSIDE Terraform
# (ADR-352 D2, CTO rulings T1 and "T1 read-token order refinement"). The token never enters state:
# runner-apply.sh templates it into user_data, which the locked hcloud provider stores as a hash.
#
#   mint --fd <n>             create ONE read token `factory-runner-host-<utc>` on soleur-factory-runner/stg.
#                             The VALUE is written to file descriptor <n>, which the caller opened (a child
#                             cannot set its caller's environment); the SLUG goes to stderr. Never to
#                             captured stdout, never to argv, never to a file this script opens.
#   --revoke-slug <slug>      revoke exactly that token (runner-apply.sh runs it when it ends before its apply
#                             started; after a failed apply it only prints the command, runbook section 3.0).
#   --revoke-others <slug>    revoke every OTHER token on the config, then assert exactly one remains (run only
#                             after the new host's first post-apply runner_heartbeat line, AP-027: check with
#                             runner-observability-probe.sh --since <apply start>, which runner-apply.sh prints; an
#                             older line can be the replaced host's).
#   --revoke-all              revoke every token on the config, then assert none remains (decommission only).
#   --count                   print the number of tokens on the config (no slug, no value).
#
# Credential: DOPPLER_TOKEN_TF (soleur-infra-privileged/prd), read only from this process's environment and
# handed to curl through a process-substitution config (`-K <(...)`, lib/runner-http.sh), never on argv; a request
# body rides curl's stdin. Invocation:
#   doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh --count
#
# CLOSED ENVIRONMENT (the plugins/soleur/scripts/cloudflare-readonly.sh block): after the xtrace refusal the
# script re-execs itself once under `/usr/bin/env -u <name>...` so only the allowlist below stays readable.
# Residual (as in that file): BASH_ENV, exported functions and LD_PRELOAD act before the re-exec.
#
# Doppler API (documentation basis, docs.doppler.com "Service Tokens" endpoints): POST
# /v3/configs/config/tokens {project, config, name, access} answers token.key and token.slug; GET
# /v3/configs/config/tokens?project&config lists tokens[].slug; DELETE /v3/configs/config/tokens/token
# {project, config, slug} revokes one.
#
# Exit: 0 ok | 2 the HTTP helper could not be loaded | 10 no credential | 11 401/403 | 14 api or response error |
#       64 usage or a refused environment or input | 78 xtrace with a credential.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${DOPPLER_TOKEN_TF:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

# CLOSED ENVIRONMENT. Allowed: DOPPLER_PROJECT DOPPLER_CONFIG (doppler run's own markers, never trusted),
# DOPPLER_TOKEN_TF (the one credential), PATH, LC_ALL, MINT_ENV_CLOSED (one-shot guard), PWD SHLVL _ (bash).
[ "$(type -t compgen)" = builtin ] || { printf 'mint-runner-read-token: refused: the environment cannot be listed\n' >&2; exit 64; }
mapfile -t ENV_NAMES < <(compgen -e)
mapfile -t ENV_FUNCS < <(compgen -A function)
ENV_DROP=()
for ENV_N in ${ENV_NAMES[@]+"${ENV_NAMES[@]}"}; do
  case "$ENV_N" in
    DOPPLER_PROJECT | DOPPLER_CONFIG | DOPPLER_TOKEN_TF | PATH | LC_ALL | MINT_ENV_CLOSED | PWD | SHLVL | _) : ;;
    *) ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "$ENV_N") ;;
  esac
done
for ENV_N in ${ENV_FUNCS[@]+"${ENV_FUNCS[@]}"}; do ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "BASH_FUNC_${ENV_N}%%"); done
if [ "${#ENV_DROP[@]}" -gt 0 ]; then
  if [ -n "${MINT_ENV_CLOSED:-}" ]; then printf 'mint-runner-read-token: refused: the environment is still open after the re-exec\n' >&2; exit 64; fi
  exec /usr/bin/env "${ENV_DROP[@]}" MINT_ENV_CLOSED=1 "$BASH" "$0" "$@"
fi
unset ENV_NAMES ENV_FUNCS ENV_DROP ENV_N

export LC_ALL=C
PATH=/usr/bin:/bin
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

# Absolute tools. The suite rewrites exactly these lines in a sandbox copy.
CURL=/usr/bin/curl
JQ=/usr/bin/jq

API='https://api.doppler.com/v3/configs/config/tokens'
PROJECT='soleur-factory-runner'
CONFIG='stg'
TOKEN_RE='^[A-Za-z0-9._-]{16,512}$'
SLUG_RE='^[A-Za-z0-9-]{8,64}$'

die() { printf 'mint-runner-read-token: %s\n' "$2" >&2; exit "$1"; }
usage() { die 64 'usage: mint-runner-read-token.sh mint --fd <n> | --revoke-slug <slug> | --revoke-others <slug> | --revoke-all | --count'; }

MODE=""
ARG=""
case "${1:-}" in
  mint)
    { [ "$#" -eq 3 ] && [ "$2" = --fd ] && [[ "$3" =~ ^[3-9]$ ]]; } || usage
    MODE=mint ARG="$3" ;;
  --revoke-slug | --revoke-others)
    { [ "$#" -eq 2 ] && [[ "$2" =~ $SLUG_RE ]]; } || usage
    MODE="${1#--}" ARG="$2" ;;
  --count | --revoke-all)
    [ "$#" -eq 1 ] || usage
    MODE="${1#--}" ;;
  *) usage ;;
esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/lib/runner-http.sh
. "$SCRIPT_DIR/lib/runner-http.sh" || { printf 'mint-runner-read-token: refused: the credential HTTP helper lib/runner-http.sh could not be loaded\n' >&2; exit 2; }
[ -n "${DOPPLER_TOKEN_TF:-}" ] || die 10 'no-credential (DOPPLER_TOKEN_TF)'
[ "$DOPPLER_TOKEN_TF" != "$DTF_STANDIN" ] \
  || die 10 "refused: DOPPLER_TOKEN_TF is the infra-credentials loader's withheld stand-in (export the real token)"
[[ "$DOPPLER_TOKEN_TF" =~ $TOKEN_RE ]] || die 64 'refused: DOPPLER_TOKEN_TF shape'

# api <method> <url> [<json body>]: the response body then a final status line, in memory only, through the one
# pinned request helper (lib/runner-http.sh: DOPPLER_TOKEN_TF goes only to api.doppler.com/v3, curl flag pins,
# xtrace refusal). The credential rides a process-substitution curl config, the body curl's stdin.
api() {
  if [ -n "${3:-}" ]; then
    printf '%s' "$3" | http DOPPLER_TOKEN_TF "$1" "$2" -
  else
    http DOPPLER_TOKEN_TF "$1" "$2"
  fi
}
status_of() { st "$1"; }
body_of() { bd "$1"; }
check() { # $1 response; exits on a non-2xx
  local st
  st="$(status_of "$1")"
  case "$st" in
    2??) : ;;
    401 | 403) die 11 "token-invalid-or-lacks-scope ($st)" ;;
    *) die 14 "api-error ($st)" ;;
  esac
}

list_slugs() {
  local r
  r="$(api GET "$API?project=$PROJECT&config=$CONFIG")"
  check "$r"
  body_of "$r" | "$JQ" -r '.tokens[]?.slug // empty' 2>/dev/null || die 14 'bad-response (shape)'
}

revoke() { # $1 slug
  local r
  r="$(api DELETE "$API/token" "{\"project\":\"$PROJECT\",\"config\":\"$CONFIG\",\"slug\":\"$1\"}")"
  check "$r"
}

case "$MODE" in
  count)
    slugs="$(list_slugs)" || exit $?
    printf '%s\n' "$(printf '%s' "$slugs" | grep -c .)"
    ;;
  mint)
    { true >&"$ARG"; } 2>/dev/null || die 64 "refused: file descriptor $ARG is not open for writing"
    name="factory-runner-host-$(date -u +%Y%m%dT%H%M%SZ)"
    r="$(api POST "$API" "{\"project\":\"$PROJECT\",\"config\":\"$CONFIG\",\"name\":\"$name\",\"access\":\"read\"}")"
    check "$r"
    slug="$(body_of "$r" | "$JQ" -r '.token.slug // empty' 2>/dev/null)"
    key="$(body_of "$r" | "$JQ" -r '.token.key // empty' 2>/dev/null)"
    unset r
    [[ "$slug" =~ $SLUG_RE ]] || die 14 'bad-response (slug shape)'
    if ! [[ "$key" =~ ^dp\.st\.[A-Za-z0-9._-]{16,256}$ ]]; then
      revoke "$slug"
      die 14 'bad-response (token shape); the minted slug was revoked'
    fi
    printf '%s' "$key" >&"$ARG"
    unset key
    printf 'mint-runner-read-token: minted slug=%s name=%s\n' "$slug" "$name" >&2
    ;;
  revoke-slug)
    revoke "$ARG"
    printf 'mint-runner-read-token: revoked slug=%s\n' "$ARG" >&2
    ;;
  revoke-all)
    slugs="$(list_slugs)" || exit $?
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      [[ "$s" =~ $SLUG_RE ]] || die 14 'bad-response (slug shape)'
      revoke "$s"
      printf 'mint-runner-read-token: revoked slug=%s\n' "$s" >&2
    done <<<"$slugs"
    left="$(list_slugs)" || exit $?
    [ -z "$left" ] || die 14 'after revoke-all: tokens remain on the config'
    ;;
  revoke-others)
    slugs="$(list_slugs)" || exit $?
    grep -Fqx -- "$ARG" <<<"$slugs" || die 14 "refused: slug $ARG is not on the config; nothing revoked"
    while IFS= read -r s; do
      { [ -n "$s" ] && [ "$s" != "$ARG" ]; } || continue
      [[ "$s" =~ $SLUG_RE ]] || die 14 'bad-response (slug shape)'
      revoke "$s"
      printf 'mint-runner-read-token: revoked slug=%s\n' "$s" >&2
    done <<<"$slugs"
    left="$(list_slugs)" || exit $?
    { [ "$(printf '%s' "$left" | grep -c .)" -eq 1 ] && [ "$left" = "$ARG" ]; } || die 14 'after revoke: the config does not hold exactly the kept token'
    printf 'mint-runner-read-token: exactly one token remains (slug=%s)\n' "$ARG" >&2
    ;;
esac
