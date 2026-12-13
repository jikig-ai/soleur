#!/usr/bin/env bash
# Pins tunnel.tf's origin_request values to the PINNED cloudflare provider's schema types (#6511).
#
# WHY: `connect_timeout = 5` sat in tunnel.tf from #6357 until #6511 and NEVER took effect. The
# v4 provider schema is `connect_timeout: string` (a Go duration). A bare `5` coerces to "5",
# fails Cloudflare's duration parse, and lands as "0s" — so every apply planned
# `connect_timeout = "0s" -> "5"`, applied it, reported success, and read back "0s" forever. The
# mitigation for the 2026-07-11 502 (#6357) was inert the whole time, and the perpetual `1 to
# change` trained everyone to read apply output as noise.
#
# The old comment asserted `INTEGER seconds (NOT "5s")` — exactly backwards. That IS the v5 shape;
# this repo pins `~> 4.0`. Copying v5/REST-API docs onto a v4 pin is the trap; this test is the
# tripwire for it.
#
# HERMETIC: pure text assertions over the HCL. No terraform, no network, no provider download —
# it runs in the same ungated job as its siblings. It therefore pins the KNOWN-correct shape
# rather than re-deriving the schema; see the provider-version guard below, which fails loudly if
# the pin moves to a major where the correct shape differs.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF="$DIR/tunnel.tf"
MAIN="$DIR/main.tf"
[[ -r "$TF" ]]   || { echo "FAIL: cannot read $TF" >&2; exit 1; }
[[ -r "$MAIN" ]] || { echo "FAIL: cannot read $MAIN" >&2; exit 1; }

pass=0; fail=0
assert() { # <name> <cmd>
  if eval "$2" >/dev/null 2>&1; then printf '  PASS: %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL: %s\n' "$1" >&2; fail=$((fail+1)); fi
}

echo "--- #6511: origin_request values match the v4 provider's schema types ---"

# The load-bearing one. v4 schema: connect_timeout is a STRING Go duration.
assert "connect_timeout is a quoted duration string with a unit (not a bare integer)" \
  "grep -qE '^[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*\"[0-9]+(ns|us|ms|s|m|h)\"' '$TF'"

# The specific regression: a bare number silently becomes 0s on the origin.
assert "connect_timeout is NOT assigned a bare number (coerces to \"5\" -> parses as 0s)" \
  "! grep -qE '^[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*(#.*)?$' '$TF'"

# The #6357 mitigation's actual value. If someone retunes it, this fails and they must confirm
# the new bound is deliberate — the whole point is that it was silently 0s for weeks.
# Whitespace-tolerant on purpose: a future `terraform fmt` may realign this block if a longer
# sibling key joins origin_request, and the value would still be correct — don't red on alignment.
assert "connect_timeout is 5s (the #6357 fail-fast bound on the registry origin)" \
  "grep -qE '^[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*\"5s\"' '$TF'"

# Booleans stay booleans — no_happy_eyeballs is `bool` in the same schema block and was always
# correct. Pinned so a future 'fix everything to strings' sweep doesn't over-correct it.
assert "no_happy_eyeballs is a bare bool (schema: bool), not quoted" \
  "grep -qE '^[[:space:]]*no_happy_eyeballs[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*(#.*)?$' '$TF'"

# --- #13782 PR 2 (D1): the deploy. rule's origin_request, read from THAT rule's block only ---
# The deploy. origin is web-1's stunnel4 TLS 1.3 terminator. The connector verifies its IP-SAN-only certificate against
# the pinned trust anchor, so: ca_pool exact, no_tls_verify = false, Go-duration strings for both timeouts, and NO
# Host/SNI override (a TLS name of deploy.<base> fails verification against the IP-SAN-only cert, CTO D1 Go evidence).
echo "--- #13782: deploy. origin_request (D1 attribute set) ---"
TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT
# deploy_block <tf> -> the comment-stripped ingress_rule block whose hostname is deploy.${var.app_domain_base}.
deploy_block() {
  python3 - "$1" <<'PY2'
import re, sys
src = open(sys.argv[1]).read()
src = re.sub(r'/\*.*?\*/', '', src, flags=re.S)
lines = [re.sub(r'(^|\s)(#|//).*$', '', l) for l in src.split('\n')]
src = '\n'.join(lines)
out = []
for m in re.finditer(r'ingress_rule\s*\{', src):
    i = m.end(); depth = 1
    while depth and i < len(src):
        depth += {'{': 1, '}': -1}.get(src[i], 0); i += 1
    body = src[m.start():i]
    if re.search(r'^\s*hostname\s*=\s*"deploy\.\$\{var\.app_domain_base\}"', body, re.M):
        out.append(body)
print('\n'.join(out))
PY2
}
# deploy_checks <tf> -> 0 only when every D1 property holds; prints the first failing property.
deploy_checks() {
  local b; b="$(deploy_block "$1")"
  [[ "$(grep -cE '^[[:space:]]*hostname[[:space:]]*=' <<<"$b")" -eq 1 ]] || { echo "not exactly one deploy. rule"; return 1; }
  grep -qE '^[[:space:]]*service[[:space:]]*=[[:space:]]*local\.tunnel_origin_deploy[[:space:]]*$' <<<"$b" || { echo "service is not local.tunnel_origin_deploy"; return 1; }
  grep -qE '^[[:space:]]*origin_request[[:space:]]*\{' <<<"$b" || { echo "no origin_request block"; return 1; }
  grep -qxE '[[:space:]]*ca_pool[[:space:]]*=[[:space:]]*"/etc/soleur/webhook-tls-ca\.pem"[[:space:]]*' <<<"$b" || { echo "ca_pool is not the pinned trust anchor"; return 1; }
  grep -qxE '[[:space:]]*no_tls_verify[[:space:]]*=[[:space:]]*false[[:space:]]*' <<<"$b" || { echo "no_tls_verify is not a bare false"; return 1; }
  grep -qxE '[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*"5s"[[:space:]]*' <<<"$b" || { echo "connect_timeout is not \"5s\""; return 1; }
  grep -qxE '[[:space:]]*keep_alive_timeout[[:space:]]*=[[:space:]]*"1m30s"[[:space:]]*' <<<"$b" || { echo "keep_alive_timeout is not the quoted \"1m30s\""; return 1; }
  if grep -qE '^[[:space:]]*(http_host_header|origin_server_name)[[:space:]]*=' <<<"$b"; then echo "a Host/SNI override is present"; return 1; fi
  return 0
}
assert "deploy. rule: service = local.tunnel_origin_deploy with origin_request { ca_pool, no_tls_verify = false, connect_timeout = \"5s\", keep_alive_timeout = \"1m30s\" } and no Host/SNI override" \
  "deploy_checks '$TF'"
assert "tunnel_origin_deploy is the https :9443 terminator origin on web-1's private IP" \
  "grep -qE '^[[:space:]]*tunnel_origin_deploy[[:space:]]*=[[:space:]]*\"https://\\\$\{var\.web_hosts\[\"web-1\"\]\.private_ip\}:9443\"' '$TF'"
# Mutation rows: each property reds on its own. The mutant must differ from tunnel.tf, or the row is a FAIL.
mut_red() { # <name> <sed-expr>
  sed -E "$2" "$TF" >"$TMPD/m.tf"
  if cmp -s "$TF" "$TMPD/m.tf"; then printf '  FAIL: %s (mutation did not land)\n' "$1" >&2; fail=$((fail+1)); return; fi
  if deploy_checks "$TMPD/m.tf" >/dev/null; then printf '  FAIL: %s (mutant passed)\n' "$1" >&2; fail=$((fail+1))
  else printf '  PASS: %s\n' "$1"; pass=$((pass+1)); fi
}
mut_red "mutation: a bare-integer keep_alive_timeout = 90 reds" 's/^([[:space:]]*keep_alive_timeout[[:space:]]*=[[:space:]]*)"1m30s"/\190/'
mut_red "mutation: keep_alive_timeout = \"90s\" (perpetual-diff spelling) reds" 's/^([[:space:]]*keep_alive_timeout[[:space:]]*=[[:space:]]*)"1m30s"/\1"90s"/'
mut_red "mutation: a missing ca_pool reds" '/^[[:space:]]*ca_pool[[:space:]]*=/d'
mut_red "mutation: no_tls_verify = true reds" 's/^([[:space:]]*no_tls_verify[[:space:]]*=[[:space:]]*)false/\1true/'
mut_red "mutation: an http_host_header in the deploy rule reds" 's#^([[:space:]]*ca_pool[[:space:]]*=.*)$#\1\n      http_host_header = "deploy.soleur.ai"#'
mut_red "mutation: an origin_server_name in the deploy rule reds" 's#^([[:space:]]*ca_pool[[:space:]]*=.*)$#\1\n      origin_server_name = "deploy.soleur.ai"#'
# Must-PASS non-canonical: a commented-out override and realigned spacing still pass (comment-blind, fmt-tolerant).
sed -E 's#^([[:space:]]*ca_pool)[[:space:]]*=[[:space:]]*(".*")$#\1 = \2\n      \# http_host_header = "deploy.soleur.ai"#' "$TF" >"$TMPD/ok.tf"
assert "must-PASS: a commented-out http_host_header and realigned ca_pool still pass" "! cmp -s '$TF' '$TMPD/ok.tf' && deploy_checks '$TMPD/ok.tf'"

# The assertions above encode V4 semantics. In v5 connect_timeout became an INTEGER, so if the pin
# ever moves to ~> 5.0 these tests would enforce a shape the provider rejects. Fail loudly here
# rather than let the next person "fix" the tests to match a provider they didn't check.
echo "--- provider pin guard (these assertions are v4-specific) ---"
assert "cloudflare provider is still pinned to v4 (connect_timeout=string; v5 makes it an integer)" \
  "grep -A2 'cloudflare = {' '$MAIN' | grep -cE 'version[[:space:]]*=[[:space:]]*\"~> 4\.[0-9]+\"' >/dev/null"

printf '\n=== %s: %d passed, %d failed ===\n' "$(basename "$0")" "$pass" "$fail"
[[ "$fail" -eq 0 ]]
