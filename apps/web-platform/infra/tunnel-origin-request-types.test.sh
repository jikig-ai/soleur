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
# assert <name> <cmd>: on FAIL the predicate's own output (deploy_checks / config_checks name the failing property) is shown.
assert() {
  local out
  if out="$(eval "$2" 2>&1)"; then printf '  PASS: %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL: %s\n' "$1" >&2; [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/      /' >&2; fail=$((fail+1)); fi
}
# Self-test, exiting directly: an assert that never moves the fail counter would turn every row green.
( fail=0; assert "self-test" false >/dev/null 2>&1; [[ "$fail" -eq 1 ]] ) || { echo "FAIL: assert does not count a false predicate" >&2; exit 1; }
TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT
# rule_block <tf> <route> -> the comment-stripped ingress_rule block(s) whose hostname is <route>.${var.app_domain_base}.
rule_block() {
  python3 - "$1" "$2" <<'PY2'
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
    if re.search(r'^\s*hostname\s*=\s*"' + re.escape(sys.argv[2]) + r'\.\$\{var\.app_domain_base\}"', body, re.M):
        out.append(body)
print('\n'.join(out))
PY2
}
rule_block "$TF" registry >"$TMPD/registry.block"

echo "--- #6511: origin_request values match the v4 provider's schema types ---"
# The registry rule's own block (TMPD/registry.block), not a file-wide grep: the deploy. rule's connect_timeout = "5s"
# would otherwise satisfy the registry rows on its own. The bare-number refusal stays file-wide (stricter).

# The load-bearing one. v4 schema: connect_timeout is a STRING Go duration.
assert "registry. rule: connect_timeout is a quoted duration string with a unit (not a bare integer)" \
  "grep -qE '^[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*\"[0-9]+(ns|us|ms|s|m|h)\"' '$TMPD/registry.block'"

# The specific regression: a bare number silently becomes 0s on the origin.
assert "connect_timeout is NOT assigned a bare number (coerces to \"5\" -> parses as 0s)" \
  "! grep -qE '^[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*(#.*)?$' '$TF'"

# The #6357 mitigation's actual value. If someone retunes it, this fails and they must confirm
# the new bound is deliberate — the whole point is that it was silently 0s for weeks.
# Whitespace-tolerant on purpose: a future `terraform fmt` may realign this block if a longer
# sibling key joins origin_request, and the value would still be correct — don't red on alignment.
assert "registry. rule: connect_timeout is 5s (the #6357 fail-fast bound on the registry origin)" \
  "grep -qE '^[[:space:]]*connect_timeout[[:space:]]*=[[:space:]]*\"5s\"' '$TMPD/registry.block'"

# Booleans stay booleans — no_happy_eyeballs is `bool` in the same schema block and was always
# correct. Pinned so a future 'fix everything to strings' sweep doesn't over-correct it.
assert "registry. rule: no_happy_eyeballs is a bare bool (schema: bool), not quoted" \
  "grep -qE '^[[:space:]]*no_happy_eyeballs[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*$' '$TMPD/registry.block'"

# --- #13782 PR 2 (D1): the deploy. rule's origin_request, read from THAT rule's block only ---
# The deploy. origin is web-1's stunnel4 TLS 1.3 terminator. The connector verifies its IP-SAN-only certificate against
# the web-1 certificate at ca_pool (added to cloudflared's trust pool, not an exclusive pin), so: ca_pool exact, no_tls_verify = false, Go-duration strings for both timeouts, and NO
# Host/SNI override (a TLS name of deploy.<base> fails verification against the IP-SAN-only cert, CTO D1 Go evidence).
echo "--- #13782: deploy. origin_request (D1 attribute set) ---"
# deploy_checks <tf> [route, default deploy] -> 0 only when every D1 property holds; prints the first failing property.
deploy_checks() {
  local route="${2:-deploy}" b loc
  loc="tunnel_origin_${route//-/_}"
  b="$(rule_block "$1" "$route")"
  [[ "$(grep -cE '^[[:space:]]*hostname[[:space:]]*=' <<<"$b")" -eq 1 ]] || { echo "not exactly one ${route}. rule"; return 1; }
  grep -qE '^[[:space:]]*service[[:space:]]*=[[:space:]]*local\.'"$loc"'[[:space:]]*$' <<<"$b" || { echo "service is not local.$loc"; return 1; }
  grep -qE '^[[:space:]]*origin_request[[:space:]]*\{' <<<"$b" || { echo "no origin_request block"; return 1; }
  grep -qxE '[[:space:]]*ca_pool[[:space:]]*=[[:space:]]*"/etc/soleur/webhook-tls-ca\.pem"[[:space:]]*' <<<"$b" || { echo "ca_pool is not /etc/soleur/webhook-tls-ca.pem"; return 1; }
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
# (#12868) Each per-host deploy rule carries exactly deploy.'s arguments, on its own local. One rule is mutated at a
# time, the SECOND host's, so a check that reads only the first cannot stay green.
for route in deploy-web-1 deploy-web-2; do
  assert "$route. rule: its own origin local and deploy.'s origin_request arguments" "deploy_checks '$TF' $route"
done
host_mut_red() { # <name> <python editing b, the deploy-web-2 rule's text>
  python3 - "$TF" "$TMPD/h.tf" "$2" <<'PY5'
import sys
s = open(sys.argv[1]).read()
i = s.index('hostname = "deploy-web-2.${var.app_domain_base}"'); j = s.index("Catch-all rule", i)
b = s[i:j]
exec(sys.argv[3])
open(sys.argv[2], "w").write(s[:i] + b + s[j:])
PY5
  if cmp -s "$TF" "$TMPD/h.tf"; then printf '  FAIL: %s (mutation did not land)\n' "$1" >&2; fail=$((fail+1)); return; fi
  if deploy_checks "$TMPD/h.tf" deploy-web-2 >/dev/null || ! deploy_checks "$TMPD/h.tf" deploy-web-1 >/dev/null; then
    printf '  FAIL: %s (mutant passed, or broke the other host)\n' "$1" >&2; fail=$((fail+1))
  else printf '  PASS: %s\n' "$1"; pass=$((pass+1)); fi
}
host_mut_red "mutation: ca_pool removed from deploy-web-2. only reds" 'b = b.replace("        ca_pool            = \"/etc/soleur/webhook-tls-ca.pem\"\n", "")'
host_mut_red "mutation: deploy-web-2. pointed at web-1's origin local reds" 'b = b.replace("local.tunnel_origin_deploy_web_2", "local.tunnel_origin_deploy_web_1")'
host_mut_red "mutation: no_tls_verify = true on deploy-web-2. only reds" 'b = b.replace("no_tls_verify      = false", "no_tls_verify      = true")'
host_mut_red "mutation: a dropped connect_timeout on deploy-web-2. reds" 'b = b.replace("        connect_timeout    = \"5s\"\n", "")'
# Must-PASS non-canonical: a commented-out override and realigned spacing still pass (comment-blind, fmt-tolerant).
sed -E 's#^([[:space:]]*ca_pool)[[:space:]]*=[[:space:]]*(".*")$#\1 = \2\n      \# http_host_header = "deploy.soleur.ai"#' "$TF" >"$TMPD/ok.tf"
assert "must-PASS: a commented-out http_host_header and realigned ca_pool still pass" "! cmp -s '$TF' '$TMPD/ok.tf' && deploy_checks '$TMPD/ok.tf'"

# --- #13782 Q4: nothing outside the deploy. rule may shape what serves deploy. ---
# deploy_checks reads only the deploy. rule's block. Rules are first-match, and a config-level origin_request is the
# default every rule inherits for a key it omits. config_checks pins, on tunnel.tf's text:
#   1. the ingress_rule whose hostname is the literal "deploy.${var.app_domain_base}" is the FIRST ingress_rule (static or
#      dynamic) under config {; a rule ahead of it is named when it is hostname-less, has an empty or non-literal hostname,
#      or is a case variant of deploy.${var.app_domain_base};
#   2. no origin_request block directly under config {, and no dynamic "origin_request" anywhere inside config {;
#   3. no ingress hostname with a `*`, above or below the deploy. rule.
# This is NOT the live check. verify-tunnel-ingress-origin.sh reads the pushed config after every apply: its first-match
# walk (any rule that would serve deploy.<base> ahead of the deploy. rule; it allows a *.<base> rule below it) and its
# config-level TLS keys (six keys absent/false; it allows a config-level originRequest that carries other keys). Only the
# live check sees a rule added outside Terraform, a non-ASCII spelling, or a path; only this one reds before the push.
echo "--- #13782: deploy. rule first, no config-level or dynamic origin_request, no wildcard ingress hostname ---"
# config_checks <tf> -> 0 only when all hold; prints the first failing property.
config_checks() {
  python3 - "$1" <<'PY3'
import re, sys
src = open(sys.argv[1]).read()
src = re.sub(r'/\*.*?\*/', '', src, flags=re.S)
src = '\n'.join(re.sub(r'(^|\s)(#|//).*$', '', l) for l in src.split('\n'))
def block(text, m):
    i = m.end(); depth = 1
    while depth and i < len(text):
        depth += {'{': 1, '}': -1}.get(text[i], 0); i += 1
    return text[m.end():i - 1]
def direct(text):
    # Keep only the text's direct children: every character inside a nested block becomes a space.
    proj, depth = [], 0
    for ch in text:
        proj.append(ch if depth == 0 or ch == '\n' else ' ')
        depth += {'{': 1, '}': -1}.get(ch, 0)
    return ''.join(proj)
r = re.search(r'resource\s+"cloudflare_zero_trust_tunnel_cloudflared_config"\s+"[^"]+"\s*\{', src)
if not r: print("no cloudflare_zero_trust_tunnel_cloudflared_config resource"); sys.exit(1)
res = block(src, r)
c = re.search(r'(^|\s)config\s*\{', res)
if not c: print("no config block"); sys.exit(1)
cfg = block(res, c)
top = direct(cfg)
if re.search(r'(^|\s)origin_request\s*\{', top):
    print("an origin_request block directly under config { (inherited by every rule that omits a key)"); sys.exit(1)
if re.search(r'dynamic\s+"origin_request"\s*\{', cfg):
    print('a dynamic "origin_request" block inside config { (its content is invisible to deploy_checks)'); sys.exit(1)
for h in re.findall(r'(?m)^\s*hostname\s*=\s*"([^"]*)"', cfg):
    if '*' in h: print("a wildcard ingress hostname: " + h); sys.exit(1)
DEPLOY = '"deploy.${var.app_domain_base}"'
rules = []  # (kind, direct-children text) in source order; positions come from the direct-children projection
for m in re.finditer(r'(^|\s)(ingress_rule|dynamic\s+"ingress_rule")\s*\{', top):
    rules.append(('dynamic' if m.group(2).startswith('dynamic') else 'static', block(cfg, m)))
def hostname(body):
    # The rule's own hostname attribute: located on the direct-children projection (so a nested block's key cannot
    # stand in), its value read from the raw text (the projection blanks the braces of ${...}).
    m = re.search(r'(?m)^[ \t]*hostname[ \t]*=', direct(body))
    return re.match(r'[ \t]*(.*?)[ \t]*$', body[m.end():].split('\n', 1)[0]).group(1) if m else None
idx = next((i for i, (k, b) in enumerate(rules) if k == 'static' and hostname(b) == DEPLOY), None)
if idx is None: print("no ingress_rule with hostname = " + DEPLOY); sys.exit(1)
for i, (k, b) in enumerate(rules[:idx]):
    h = hostname(b)
    if k == 'dynamic': why = 'a dynamic "ingress_rule"'
    elif h is None: why = "a hostname-less ingress_rule (it serves every host)"
    elif h == '""': why = "an ingress_rule with an empty hostname (it serves every host)"
    elif not re.fullmatch(r'"([^"$\\]|\$\{var\.app_domain_base\})*"', h): why = "an ingress_rule with a non-literal hostname " + h
    elif h.lower() == DEPLOY: why = "a case variant " + h + " of the deploy. hostname"
    else: why = "the ingress_rule " + h
    print("%s is ingress_rule %d, ahead of the deploy. rule: the deploy. ingress_rule must be the first" % (why, i)); sys.exit(1)
PY3
}
assert "control: tunnel.tf's deploy. rule is the first ingress_rule, with no config-level or dynamic origin_request and no wildcard hostname" "config_checks '$TF'"
# cfg_mut_red <name> <expected message fragment> <python editing s>: the mutant must land, pass deploy_checks (the hole it
# exploits) and red config_checks with ITS OWN message, so a mutant caught by an earlier check cannot stand in for it.
cfg_mut_red() {
  python3 - "$TF" "$TMPD/c.tf" "$3" <<'PY4'
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
open(sys.argv[2], "w").write(s if s != old else old)
PY4
  local out
  if cmp -s "$TF" "$TMPD/c.tf"; then printf '  FAIL: %s (mutation did not land)\n' "$1" >&2; fail=$((fail+1)); return; fi
  if ! deploy_checks "$TMPD/c.tf" >/dev/null; then printf '  FAIL: %s (deploy_checks already reds it: the mutant no longer isolates config_checks)\n' "$1" >&2; fail=$((fail+1)); return; fi
  if out="$(config_checks "$TMPD/c.tf")"; then printf '  FAIL: %s (mutant passed)\n' "$1" >&2; fail=$((fail+1))
  elif [[ "$out" != *"$2"* ]]; then printf '  FAIL: %s (red for another reason: %s)\n' "$1" "$out" >&2; fail=$((fail+1))
  else printf '  PASS: %s\n' "$1"; pass=$((pass+1)); fi
}
# ahead_of_deploy <rule text>: python that inserts <rule text> as an ingress_rule ahead of the deploy. rule.
DEPLOY_OPEN='    ingress_rule {\n      hostname = \"deploy.${var.app_domain_base}\"'
ahead_of_deploy() { printf 's = s.replace("%s", "%s\\n%s", 1)' "$DEPLOY_OPEN" "$1" "$DEPLOY_OPEN"; }
cfg_mut_red "MA: a wildcard *.\${var.app_domain_base} ingress_rule, even BELOW the deploy. rule, reds" "a wildcard ingress hostname" \
  's = s.replace("    ingress_rule {\n      hostname = \"ssh.${var.app_domain_base}\"", "    ingress_rule {\n      hostname = \"*.${var.app_domain_base}\"\n      service  = \"http_status:404\"\n    }\n    ingress_rule {\n      hostname = \"ssh.${var.app_domain_base}\"", 1)'
cfg_mut_red "MB: origin_request { no_tls_verify = true } as the first child of config { reds" "directly under config {" \
  's = s.replace("  config {\n", "  config {\n    origin_request {\n      no_tls_verify = true\n    }\n", 1)'
cfg_mut_red "MC: a hostname-less ingress_rule ahead of the deploy. rule reds" "a hostname-less ingress_rule" \
  "$(ahead_of_deploy '    ingress_rule {\n      service = \"http_status:404\"\n    }')"
cfg_mut_red "MD: a DEPLOY.\${var.app_domain_base} case variant ahead of the deploy. rule reds" "a case variant" \
  "$(ahead_of_deploy '    ingress_rule {\n      hostname = \"DEPLOY.${var.app_domain_base}\"\n      service  = \"http_status:404\"\n    }')"
cfg_mut_red "ME: an empty-hostname ingress_rule ahead of the deploy. rule reds" "an empty hostname" \
  "$(ahead_of_deploy '    ingress_rule {\n      hostname = \"\"\n      service  = \"http_status:404\"\n    }')"
cfg_mut_red "MF: a dynamic \"origin_request\" inside the deploy. rule reds" 'a dynamic "origin_request" block' \
  's = s.replace("      origin_request {\n        ca_pool", "      dynamic \"origin_request\" {\n        for_each = [1]\n        content {\n          no_tls_verify = true\n        }\n      }\n      origin_request {\n        ca_pool", 1)'
cfg_mut_red "MG: a non-literal hostname ingress_rule ahead of the deploy. rule reds" "a non-literal hostname" \
  "$(ahead_of_deploy '    ingress_rule {\n      hostname = local.deploy_alias\n      service  = \"http_status:404\"\n    }')"
cfg_mut_red "MH: a dynamic \"ingress_rule\" ahead of the deploy. rule reds" 'a dynamic "ingress_rule"' \
  "$(ahead_of_deploy '    dynamic \"ingress_rule\" {\n      for_each = []\n      content {\n        service = \"http_status:404\"\n      }\n    }')"
cfg_mut_red "MI: any other literal ingress_rule (ssh2.) ahead of the deploy. rule reds (the deploy. rule must be first)" "the deploy. ingress_rule must be the first" \
  "$(ahead_of_deploy '    ingress_rule {\n      hostname = \"ssh2.${var.app_domain_base}\"\n      service  = \"http_status:404\"\n    }')"

# The assertions above encode V4 semantics. In v5 connect_timeout became an INTEGER, so if the pin
# ever moves to ~> 5.0 these tests would enforce a shape the provider rejects. Fail loudly here
# rather than let the next person "fix" the tests to match a provider they didn't check.
echo "--- provider pin guard (these assertions are v4-specific) ---"
assert "cloudflare provider is still pinned to v4 (connect_timeout=string; v5 makes it an integer)" \
  "grep -A2 'cloudflare = {' '$MAIN' | grep -cE 'version[[:space:]]*=[[:space:]]*\"~> 4\.[0-9]+\"' >/dev/null"

printf '\n=== %s: %d passed, %d failed ===\n' "$(basename "$0")" "$pass" "$fail"
# Floor: rows that silently stop running must not read as green (exactly the rows above).
FLOOR=30  # #12868: +6 (per-host rules and their mutants); #13782 fix round 2: +7 (MC-MI)
[[ $((pass + fail)) -ge "$FLOOR" ]] || { printf 'FAIL: only %d rows ran (floor %d)\n' "$((pass + fail))" "$FLOOR" >&2; exit 1; }
[[ "$fail" -eq 0 ]]
