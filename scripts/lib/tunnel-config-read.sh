#!/usr/bin/env bash
# tunnel-config-read.sh — the ONE read of the live Cloudflare tunnel ingress config (#12867 J-a, T5).
#
# Shared by apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh (the post-apply ingress verifier) and DR-1
# (tests/scripts/lib/jump-holder-gate.sh, the bastion-replace refusal while the live ssh. ingress names the bastion):
# two parsers of one credentialed read would drift (Ruled by CTO agent, 2026-12-07, T5).
#
#   tunnel_config_read <out-json>
#     Reads GET /accounts/<TUNNEL_ACCOUNT_ID>/cfd_tunnel/<TUNNEL_ID>/configurations into <out-json>. The caller sets
#     CF_API_TOKEN, TUNNEL_ACCOUNT_ID and TUNNEL_ID in its own shell (never on an argv), from the tunnel.tf outputs
#     cf_tunnel_account_id / cf_tunnel_id and Doppler prd_terraform CF_API_TOKEN. Returns:
#       0    the body is in <out-json> and its .success is true
#       78   refused: xtrace is on (it would print the bearer)
#       121  refused: a missing or relative <out-json>, a token that fails the bearer shape check, or a malformed account/tunnel id
#            (no request is made)
#       120  the API answered without .success == true (the body is still in <out-json>, for its .errors)
#       else curl's own exit code (the transfer failed)
#     120/121 sit above every curl exit code, so a caller can tell the helper's verdicts from curl's.
#   tunnel_config_route_services <cfg-json> <route>
#     Prints the services of EVERY ingress rule whose hostname starts with "<route>.", joined by ",": a second rule after
#     a compliant first makes the answer differ from the single expected service.
#   tunnel_config_route_count <cfg-json> <route>
#     Prints how many ingress rules have a hostname starting with "<route>." (the selection the two route readers use).
#   tunnel_config_route_origin_request <cfg-json> <route> <key>
#     (#13782 PR 2, D2) Prints .originRequest[<key>] of EVERY ingress rule whose hostname starts with "<route>.", ONE LINE
#     PER RULE, never joined: the value as JSON (`tojson`), or the literal `absent` when the rule does not carry the key or
#     carries it as null (the CF API omits unset keys). JSON keeps a comma inside one value one value, a string "false"
#     distinct from a boolean false, and a newline inside a value on its own line. `has($k)`, never `// "absent"`, which
#     would turn an explicit false into the fallback. Read it with `mapfile`. A non-object originRequest is a jq error and
#     a non-zero exit, which the caller must treat as a failed read, never as a pass.
#   tunnel_config_origin_request <cfg-json> <key>
#     The same one-line verdict for the CONFIG-LEVEL .result.config.originRequest, the defaults every rule without its own
#     key inherits. A missing config-level originRequest reads as `absent` for every key.
#   tunnel_config_first_match <cfg-json> <hostname>
#     Prints "<index> <rule-json>" of the FIRST ingress rule that would serve <hostname> (rules are first-match), nothing
#     when none would. A rule matches when its hostname is missing or empty, equals <hostname> case-insensitively, is a
#     "*" wildcard whose remainder ends <hostname>, or holds any non-ASCII character: ascii_downcase leaves those alone, and
#     whether cloudflared maps such a spelling (fullwidth, IDNA) onto <hostname> is unverified, so it counts (fail closed).
#     A path does not narrow the match: a path-scoped rule serves some of the host's requests, so it counts. A hostname
#     that is not a string is a jq error and a non-zero exit.
#
# Transport (#7797, #9597): the bearer rides curl's STDIN config (`--config -`), never its argument list; `--disable` first
# (it aborts ~/.curlrc parsing) and `--noproxy '*'` keep a runner-level curlrc or proxy variable from redirecting the
# credentialed request. Sourced, never executed: it defines functions and changes no shell option. It prints nothing.

# The canonical bearer shape guard (byte-equal to the copies tests/scripts/argv-bearer-sweep/05 pins).
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (byte-identical, #7652).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

tunnel_config_read() {
  case "$-" in
    *x*) printf '[FATAL] tunnel_config_read refuses to run under xtrace: it handles a live credential (see #7797)\n' >&2; return 78 ;;
  esac
  local out="${1:-}" rc=0
  # A relative or empty path is the documented 121, refused BEFORE assert_fixture_dir: that canonical copy exits 2,
  # and an `exit` in a sourced library ends the CALLER's shell.
  [[ "$out" == /* ]] || return 121
  assert_fixture_dir "$out"
  _bearer_ok "${CF_API_TOKEN:-}" || return 121
  # Both ids are path segments under the literal api.cloudflare.com host. These anchored shape pins are what keep an
  # env-set value from steering the bearer (lint-shell-trace-credential-refusal Rule D reads them as the pin).
  [[ -n "${TUNNEL_ACCOUNT_ID:-}" && -n "${TUNNEL_ID:-}" ]] || return 121
  [[ "$TUNNEL_ACCOUNT_ID" =~ ^[0-9a-f]{32}$ && "$TUNNEL_ID" =~ ^[0-9a-fA-F-]{36}$ ]] || return 121
  curl --disable --noproxy '*' -sS --max-time 20 --config - \
    "https://api.cloudflare.com/client/v4/accounts/${TUNNEL_ACCOUNT_ID}/cfd_tunnel/${TUNNEL_ID}/configurations" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN") >"$out" || rc=$?
  [[ "$rc" -eq 0 ]] || return "$rc"
  [[ "$(jq -r '.success // false' <"$out" 2>/dev/null)" == "true" ]] || return 120
}

tunnel_config_route_services() {
  jq -r --arg h "${2:?route}." '[.result.config.ingress[]?
           | select((.hostname // "") | startswith($h))
           | .service] | join(",")' <"${1:?cfg-json}"
}

tunnel_config_route_count() {
  jq -r --arg h "${2:?route}." '[.result.config.ingress[]? | select((.hostname // "") | startswith($h))] | length' <"${1:?cfg-json}"
}

tunnel_config_route_origin_request() {
  jq -r --arg h "${2:?route}." --arg k "${3:?key}" '.result.config.ingress[]?
           | select((.hostname // "") | startswith($h))
           | (.originRequest // {}) as $o
           | if ($o|has($k)) and $o[$k] != null then ($o[$k]|tojson) else "absent" end' <"${1:?cfg-json}"
}

tunnel_config_origin_request() {
  jq -r --arg k "${2:?key}" '(.result.config.originRequest // {}) as $o
           | if ($o|has($k)) and $o[$k] != null then ($o[$k]|tojson) else "absent" end' <"${1:?cfg-json}"
}

tunnel_config_first_match() {
  jq -r --arg d "${2:?hostname}" '($d | ascii_downcase) as $d
           | [.result.config.ingress // [] | to_entries[]
              | select((.value.hostname // "") as $n
                       | $n == "" or ($n | ascii_downcase) == $d
                         or (($n | startswith("*")) and ($d | endswith($n[1:] | ascii_downcase)))
                         or ($n | explode | any(. > 127)))]
           | first // empty | "\(.key) \(.value | tojson)"' <"${1:?cfg-json}"
}
