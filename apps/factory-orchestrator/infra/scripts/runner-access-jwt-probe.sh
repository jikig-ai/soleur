#!/usr/bin/env bash
# runner-access-jwt-probe.sh - Access verification item (a) of ADR-352 D14, run after A3 (runbook section 3.3).
# Two requests to a runner route where a bypassed origin answers differently from an enforcing one:
#
#   1. POST /v1/reconcile WITH the Worker's service-token headers and an unsigned body: Access admits it,
#      cloudflared's origin Access check validates the JWT, the runner rejects the missing HMAC.
#      Expected: HTTP 401 with body error "invalid_signature".
#   2. The same request WITHOUT service-token headers. Expected: the Access edge answers 401 or 403 and the
#      runner never sees it (no "invalid_signature" body).
#
# Prints `probe=<n> http=<code> verdict=ok|FAIL` per request and never a header value.
# Credentials: FACTORY_RUNNER_ACCESS_CLIENT_ID and FACTORY_RUNNER_ACCESS_CLIENT_SECRET (soleur/dev_factory_staging,
# written by Terraform). Invocation:
#   doppler run --no-fallback -p soleur -c dev_factory_staging -- apps/factory-orchestrator/infra/scripts/runner-access-jwt-probe.sh
#
# CLOSED ENVIRONMENT as plugins/soleur/scripts/cloudflare-readonly.sh.
# Exit: 0 both expectations met | 1 an expectation failed | 10 missing credential | 64 usage or a refused
#       environment or input | 78 xtrace.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${FACTORY_RUNNER_ACCESS_CLIENT_SECRET:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
[ "$(type -t compgen)" = builtin ] || { printf 'runner-access-jwt-probe: refused: the environment cannot be listed\n' >&2; exit 64; }
mapfile -t ENV_NAMES < <(compgen -e)
mapfile -t ENV_FUNCS < <(compgen -A function)
ENV_DROP=()
for ENV_N in ${ENV_NAMES[@]+"${ENV_NAMES[@]}"}; do
  case "$ENV_N" in
    FACTORY_RUNNER_ACCESS_CLIENT_ID | FACTORY_RUNNER_ACCESS_CLIENT_SECRET | DOPPLER_PROJECT | DOPPLER_CONFIG | DOPPLER_ENVIRONMENT | PATH | LC_ALL | JWTP_ENV_CLOSED | PWD | SHLVL | _) : ;;
    *) ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "$ENV_N") ;;
  esac
done
for ENV_N in ${ENV_FUNCS[@]+"${ENV_FUNCS[@]}"}; do ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "BASH_FUNC_${ENV_N}%%"); done
if [ "${#ENV_DROP[@]}" -gt 0 ]; then
  if [ -n "${JWTP_ENV_CLOSED:-}" ]; then printf 'runner-access-jwt-probe: refused: the environment is still open after the re-exec\n' >&2; exit 64; fi
  exec /usr/bin/env "${ENV_DROP[@]}" JWTP_ENV_CLOSED=1 "$BASH" "$0" "$@"
fi
unset ENV_NAMES ENV_FUNCS ENV_DROP ENV_N
export LC_ALL=C
PATH=/usr/bin:/bin
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

CURL=/usr/bin/curl
URL='https://factory-runner-staging.soleur.ai/v1/reconcile'

[ "$#" -eq 0 ] || { printf 'usage: runner-access-jwt-probe.sh\n' >&2; exit 64; }
for n in FACTORY_RUNNER_ACCESS_CLIENT_ID FACTORY_RUNNER_ACCESS_CLIENT_SECRET; do
  [ -n "${!n:-}" ] || { printf 'runner-access-jwt-probe: no-credential (%s)\n' "$n" >&2; exit 10; }
  [[ "${!n}" =~ ^[A-Za-z0-9._-]{8,256}$ ]] || { printf 'runner-access-jwt-probe: refused: %s shape\n' "$n" >&2; exit 64; }
done

BODY='{"probe":"runner-access-jwt-probe"}'
req() { # $1 with|without
  if [ "$1" = with ]; then
    printf '%s' "$BODY" | "$CURL" --disable --noproxy '*' -sS --proto '=https' --tlsv1.2 --max-redirs 0 --max-time 20 --globoff -X POST \
      -K <(printf 'header = "CF-Access-Client-Id: %s"\nheader = "CF-Access-Client-Secret: %s"\nheader = "Content-Type: application/json"\n' \
        "$FACTORY_RUNNER_ACCESS_CLIENT_ID" "$FACTORY_RUNNER_ACCESS_CLIENT_SECRET") \
      --data-binary @- -w '\n%{http_code}' "$URL" 2>/dev/null
  else
    printf '%s' "$BODY" | "$CURL" --disable --noproxy '*' -sS --proto '=https' --tlsv1.2 --max-redirs 0 --max-time 20 --globoff -X POST \
      -H 'Content-Type: application/json' --data-binary @- -w '\n%{http_code}' "$URL" 2>/dev/null
  fi
}
fail=0
r="$(req with)"
code="$(printf '%s' "$r" | tail -n 1)"
if [ "$code" = 401 ] && grep -q '"invalid_signature"' <<<"$(sed '$d' <<<"$r")"; then
  printf 'probe=1 with_service_token http=%s verdict=ok (runner reached through origin Access, HMAC refused)\n' "$code"
else
  printf 'probe=1 with_service_token http=%s verdict=FAIL (want 401 invalid_signature from the runner)\n' "$code"; fail=1
fi
r="$(req without)"
code="$(printf '%s' "$r" | tail -n 1)"
if { [ "$code" = 401 ] || [ "$code" = 403 ]; } && ! grep -q '"invalid_signature"' <<<"$r"; then
  printf 'probe=2 without_service_token http=%s verdict=ok (Access edge refused)\n' "$code"
else
  printf 'probe=2 without_service_token http=%s verdict=FAIL (want the Access 401/403, never the runner)\n' "$code"; fail=1
fi
exit "$fail"
