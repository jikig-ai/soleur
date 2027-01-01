# shellcheck shell=bash
# runner-http.sh - the ONE credential-bearing HTTP helper of the factory-runner infra scripts (ADR-352; review
# CS-01 / TD-1 / SA-C1). SOURCED, never executed, by runner-apply.sh, create-betterstack-source.sh,
# mint-runner-read-token.sh and runner-decommission-offtf.sh, after their closed-environment prologue. It uses the
# caller's absolute $CURL and its die <rc> <message>.
#
#   http <credential env name> <method> <url> [<body file> | -]
#     Prints the response body, then a final status line, in memory only. A body file, or `-` for stdin, is sent
#     as JSON on curl's stdin. The credential travels in a process-substitution curl config, never on argv.
#   st <response>   the status line      bd <response>   the body      ok2xx <response>   status is 2xx
#
# Refused before curl runs (each is a die, so inside $(...) the request is simply never made):
#   - xtrace on at call time (78): -x would print the config line that carries the credential (#7797);
#   - a method outside GET|POST|PUT|PATCH|DELETE (1): it rides argv as -X, so CR/LF there would inject a header;
#   - a URL outside the pin table below, or one carrying whitespace, a control character or a backslash (1);
#   - a credential aimed at another vendor's base: the table binds each credential to its own vendor (1);
#   - an empty credential, the infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (#13626), or a value
#     that cannot ride a quoted curl config line (10).
# curl is pinned: --disable (no ~/.curlrc), --noproxy '*', --proto '=https', --tlsv1.2, --max-redirs 0 (a 3xx is
# returned, never followed to another host), --max-time 30, --globoff (a `{a,b}` or `[1-9]` in a URL is sent
# literally, never expanded into one credentialed request per value: review SR-01).

# Source-time refusal as well (the callers refuse xtrace in their own prologue too): nothing below runs traced.
case "$-" in
  *x*) printf '[FATAL] refusing to load the credential HTTP helper under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# The infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (#13626) has the dp.pt. shape on purpose. Every reader
# of DOPPLER_TOKEN_TF compares with this one constant and refuses by name, instead of dying on an opaque Doppler 401.
DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'

# The pin table: API base -> the credentials that may be sent there. One row per vendor base.
http_pinned_creds() { # <url>
  case "$1" in
    https://api.cloudflare.com/client/v4/*) printf '%s' ' CF_FACTORY_API_TOKEN CF_API_TOKEN_DNS_EDIT ' ;;
    https://api.doppler.com/v3/*) printf '%s' ' DOPPLER_TOKEN_TF READ_TOKEN ' ;;
    https://api.hetzner.cloud/v1/*) printf '%s' ' HCLOUD_TOKEN_FACTORY ' ;;
    https://uptime.betterstack.com/api/v2/* | https://telemetry.betterstack.com/api/v[12]/*) printf '%s' ' BETTERSTACK_API_TOKEN ' ;;
    *) return 1 ;;
  esac
}

http() {
  case "$-" in
    *x*) printf '[FATAL] refusing to send a credential under xtrace: -x would print it (see #7797)\n' >&2; exit 78 ;;
  esac
  local cred="$1" method="$2" url="$3" body="${4:-}" want host
  case "$method" in
    GET | POST | PUT | PATCH | DELETE) ;;
    *) die 1 'refused: http method is not one of GET POST PUT PATCH DELETE' ;;
  esac
  case "$url" in
    *[[:space:][:cntrl:]\\]*) die 1 'refused: http destination carries whitespace, a control character or a backslash' ;;
  esac
  want="$(http_pinned_creds "$url")" || die 1 'refused: http destination is not a pinned API base'
  host="${url#https://}"
  host="${host%%/*}"
  [[ "$want" == *" $cred "* ]] || die 1 "refused: $cred is never sent to $host"
  [ -n "${!cred:-}" ] || die 10 "no-credential ($cred)"
  [ "${!cred}" != "$DTF_STANDIN" ] \
    || die 10 "refused: $cred is the infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (export the real token)"
  case "${!cred}" in
    *[[:space:][:cntrl:]\"\\]*) die 10 "refused: $cred cannot ride a quoted curl config line (whitespace, quote or backslash)" ;;
  esac
  local -a pin=(--disable --noproxy '*' -sS --proto '=https' --tlsv1.2 --max-redirs 0 --max-time 30 --globoff -X "$method")
  if [ -z "$body" ]; then
    "$CURL" "${pin[@]}" -K <(printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/json"\n' "${!cred}") \
      -w '\n%{http_code}' "$url" </dev/null 2>/dev/null
  elif [ "$body" = - ]; then
    "$CURL" "${pin[@]}" \
      -K <(printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/json"\nheader = "Content-Type: application/json"\n' "${!cred}") \
      --data-binary @- -w '\n%{http_code}' "$url" 2>/dev/null
  else
    "$CURL" "${pin[@]}" \
      -K <(printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/json"\nheader = "Content-Type: application/json"\n' "${!cred}") \
      --data-binary @- -w '\n%{http_code}' "$url" <"$body" 2>/dev/null
  fi
}
# A request that ends early has no status line: its last line can be a part of the body, so it is never returned.
st() { local s; s="$(printf '%s' "$1" | tail -n 1)"; [[ "$s" =~ ^[0-9]{3}$ ]] || s=no-status; printf '%s' "$s"; }
bd() { printf '%s' "$1" | sed '$d'; }
ok2xx() { case "$(st "$1")" in 2??) return 0 ;; *) return 1 ;; esac; }
