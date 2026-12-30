#!/usr/bin/env bash
# Suite for generic web hosts (#9421 Part 2a, ADR-327): every role a web host holds is a keyed field of
# var.web_hosts, the lists derived from it match every hand-kept copy, the web-1 literals only shrink, and
# the host-bound-state census still holds.
#
# INSTRUMENT. The web-platform root needs a backend for `terraform console`, so the suite copies the
# var.web_hosts and var.web2_lb_weight blocks (variables.tf), tunnel.tf's holder and role-map lines, the LB weight locals
# (cloudflare-lb.tf), the jump role-map locals (tunnel.tf) and the bastion's private-IP literal (bastion.tf)
# into an isolated root, then evaluates the SHIPPED expressions read out of inngest-host.tf and tunnel.tf.
# Variable validations run under `console`, so the refusal rows exercise the real validation blocks.
#
# ANTI-VACUITY. `cases` moves at the CALL SITE of every assertion helper, independently of
# pass()/fail(); the floor and the passes+fails==cases identity are reported by printf + exit 1,
# never through fail() (ADR-193).
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
VARS="$DIR/variables.tf"
LB="$DIR/cloudflare-lb.tf"
INN="$DIR/inngest-host.tf"
TUN="$DIR/tunnel.tf"
SRV="$DIR/server.tf"
CI_YML="$DIR/cloud-init.yml"
UPT="$DIR/uptime-alerts.tf"
BTF="$DIR/bastion.tf"
GEN="$ROOT/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
CENSUS="$ROOT/knowledge-base/engineering/operations/web-host-bound-state-census.md"
SELF_REL="apps/web-platform/infra/web-hosts-generic.test.sh"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# INSTRUMENT SELF-TEST: drive both verdict helpers once; refuse to continue unless both counters moved.
pass "instrument self-test (pass)"
fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
ok() { # <name> <rc>: 0 = holds
  cases=$((cases + 1))
  if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi
}

ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" a b
  ok "selftest ok (must fail)" 1
  eq "selftest eq (must pass)" a a
  ok "selftest ok (must pass)" 0
} > /dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 2)) || "$passes" -ne $((ST_P + 2)) || "$cases" -ne $((ST_C + 4)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/ok self-test left passes=%d fails=%d cases=%d, expected +2/+2/+4.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

harness() { printf '[HARNESS] %s\n' "$1" >&2; exit 2; }
for f in "$VARS" "$LB" "$INN" "$TUN" "$SRV" "$CI_YML" "$UPT" "$BTF" "$GEN" "$CENSUS"; do [[ -f "$f" ]] || harness "missing $f"; done

WORK="$(mktemp -d "${TMPDIR}/web-hosts-generic.XXXXXXXX")" || harness "mktemp failed"
trap 'rm -rf "${WORK:?}"' EXIT

# block <file> <line-prefix>: the brace-balanced block whose first line starts with the prefix.
block() {
  python3 - "$1" "$2" <<'PY'
import sys
p, pre = sys.argv[1], sys.argv[2]
lines = open(p).read().split("\n")
for i, l in enumerate(lines):
    if l.startswith(pre):
        depth, out = 0, []
        for l2 in lines[i:]:
            out.append(l2)
            depth += l2.count("{") - l2.count("}")
            if depth == 0:
                print("\n".join(out)); sys.exit(0)
sys.exit(3)
PY
}

# ── STRUCTURE: each role reads a keyed field, never a key literal ─────────────────────────────
IPS_EXPR="$(grep -E '^[[:space:]]*web_host_private_ips[[:space:]]*=[[:space:]]*join\(' "$INN" | sed -E 's/^[[:space:]]*web_host_private_ips[[:space:]]*=[[:space:]]*//')"
eq "structure: inngest-host.tf derives web_host_private_ips from var.web_hosts (one assignment)" \
  "$(grep -cE '^[[:space:]]*web_host_private_ips[[:space:]]*=[[:space:]]*join\(",", \[for k in sort\(keys\(var\.web_hosts\)\) : var\.web_hosts\[k\]\.private_ip\]\)$' "$INN")" 1
# (#12867 C-a, F10) The ssh. service is local.tunnel_origin_ssh; its expression is read from that local's line.
JUMP_EXPR="$(grep -E '^[[:space:]]*tunnel_origin_ssh[[:space:]]*=[[:space:]]*"ssh://' "$TUN" | sed -E 's/^[[:space:]]*tunnel_origin_ssh[[:space:]]*=[[:space:]]*"ssh:\/\/\$\{(.*)\}:22"$/\1/')"
eq "structure: the ssh. ingress targets the jump holder's address (#12867 J-a)" "$JUMP_EXPR" 'local.jump_holder_private_ip'
# The role map (tunnel.tf): every web host's private_ip plus the bastion's, indexed by local.jump_holder. Read out of tunnel.tf
# for the console rows below, so each must be exactly one line of the reviewed shape.
ROLE_MAP_LINE="$(grep -E '^[[:space:]]*jump_role_private_ips[[:space:]]*=' "$TUN")"
HOLDER_IP_LINE="$(grep -E '^[[:space:]]*jump_holder_private_ip[[:space:]]*=' "$TUN")"
HOLDER_LINE="$(grep -E '^[[:space:]]*jump_holder[[:space:]]*=' "$TUN")"
eq "structure: tunnel.tf holds the jump holder as one local, web-1 (#12867 J-c drain; a local, so no TF_VAR_ override)" \
  "$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+=/ =/' <<<"$HOLDER_LINE")" 'jump_holder = "web-1"'
eq "structure: tunnel.tf's role map is every var.web_hosts private_ip plus local.bastion_private_ip (one line)" \
  "$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+=/ =/' <<<"$ROLE_MAP_LINE")" 'jump_role_private_ips = merge({ for k, h in var.web_hosts : k => h.private_ip }, { bastion = local.bastion_private_ip })'
eq "structure: the holder's address indexes the role map by local.jump_holder (one line)" \
  "$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+=/ =/' <<<"$HOLDER_IP_LINE")" 'jump_holder_private_ip = local.jump_role_private_ips[local.jump_holder]'
# local.bastion_private_ip stays a quoted literal, so the role map adds no bastion resource to the per-merge -target set
# (ADR-327 "Roles"); its value is the bastion's 10.0.1.70.
BIP_LINE="$(grep -E '^[[:space:]]*bastion_private_ip[[:space:]]*=' "$BTF")"
eq "structure: bastion.tf assigns local.bastion_private_ip a quoted string literal, 10.0.1.70 (one line)" \
  "$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+=/ =/' <<<"$BIP_LINE")" 'bastion_private_ip = "10.0.1.70"'
eq "structure: no web_hosts object attribute named jump remains (the holder is local.jump_holder)" \
  "$(block "$VARS" 'variable "web_hosts"' | grep -cE '^[[:space:]]+jump[[:space:]]*=')" 0
eq "structure: no .tf file reads a jump field of a web host" "$(cat "$DIR"/*.tf | grep -vE '^[[:space:]]*#' | grep -cE '\bh\.jump\b|\.jump[[:space:]]*\]|jump[[:space:]]*=[[:space:]]*true')" 0
eq "structure: server.tf connector predicate is membership in var.tunnel_connector_holders (#12867 C-a, F11)" \
  "$(grep -cE '^[[:space:]]*web_tunnel_connector[[:space:]]*=[[:space:]]*contains\(var\.tunnel_connector_holders, each\.key\)[[:space:]]*$' "$SRV")" 1
eq "structure: no web_tunnel_connector predicate names a key" "$(grep -cE 'web_tunnel_connector[[:space:]]*=.*"web-[0-9]+"' "$SRV")" 0

# ── HARNESS: evaluate the shipped blocks and expressions under terraform console ───────────────
# terraform is required everywhere: the console rows ARE the property (a skip would leave a floor-only shell).
command -v terraform >/dev/null 2>&1 || harness "terraform is not installed (the console rows are not optional)"
H="$WORK/h"; mkdir -p "$H"
{
  block "$VARS" 'variable "web_hosts"' || harness "variable web_hosts block not found"
  block "$VARS" 'variable "web2_lb_weight"' || harness "variable web2_lb_weight block not found"
  block "$VARS" 'variable "tunnel_connector_holders"' || harness "variable tunnel_connector_holders block not found"
  block "$LB" 'locals {' || harness "cloudflare-lb.tf locals block not found"
  printf 'locals {\n  %s\n  %s\n  %s\n  %s\n}\n' "$BIP_LINE" "$HOLDER_LINE" "$ROLE_MAP_LINE" "$HOLDER_IP_LINE"
  printf 'locals {\n  derived_ips = %s\n  jump_ip     = %s\n  connector   = one([for k in var.tunnel_connector_holders : k if k != "bastion"])\n  primary     = one([for k, h in var.web_hosts : k if h.luks_monitor_profile == "primary"])\n}\n' "$IPS_EXPR" "$JUMP_EXPR"
} > "$H/main.tf"
grep -q 'web_lb_weights' "$H/main.tf" || harness "the extracted cloudflare-lb.tf locals do not define web_lb_weights"

con() { # con <expr> [terraform -var args...] -> stdout of console (JSON-encoded), rc in CON_RC
  local expr="$1"; shift
  CON_OUT="$(cd "$H" && printf '%s\n' "$expr" | timeout 120 terraform console -no-color "$@" 2>&1)"; CON_RC=$?
  CON_FLAT="$(printf '%s' "$CON_OUT" | tr -d '\342\224\202\225\267\265' | tr -s '[:space:]' ' ')"  # unwrap the boxed diagnostic
}
con 'jsonencode(local.web_lb_weights)';                  eq "console: default pool weights (web-1 1, web-2 0 = drained by default)" "$CON_OUT" '"{\"web-1\":1,\"web-2\":0}"'
con 'jsonencode(local.web_lb_weights)' -var web2_lb_weight=1; eq "console: an explicit 1 serves web-2 (the serve arm's value)" "$CON_OUT" '"{\"web-1\":1,\"web-2\":1}"'
con 'jsonencode(local.web_lb_weights)' -var web2_lb_weight=0; eq "console: an explicit 0 drains web-2 (the row above shows the input is read)" "$CON_OUT" '"{\"web-1\":1,\"web-2\":0}"'
con 'local.derived_ips';                       eq "console: derived web IP list" "$CON_OUT" '"10.0.1.10,10.0.1.11"'
DERIVED_IPS="$(printf '%s' "$CON_OUT" | tr -d '"')"
con 'local.jump_ip';                           eq "console: the jump host is web-1 (#12867 J-c drain)" "$CON_OUT" '"10.0.1.10"'
JUMP_IP="$(printf '%s' "$CON_OUT" | tr -d '"')"
con 'local.jump_role_private_ips["web-2"]';  eq "console: the role map's web-2 entry is web-2's address (the map is read, not web-1 pinned)" "$CON_OUT" '"10.0.1.11"'
con 'local.jump_role_private_ips["bastion"]'; eq "console: the role map's bastion entry is the bastion's literal (the J-b flip's address)" "$CON_OUT" '"10.0.1.70"'
con 'local.connector';                         eq "console: the tunnel connector is web-2 (unchanged)" "$CON_OUT" '"web-2"'
con 'local.primary';                           eq "console: the luks-monitor primary is web-1 (unchanged)" "$CON_OUT" '"web-1"'

W1='"web-1"={location="hel1",private_ip="10.0.1.10",lb_weight=1,luks_monitor_profile="primary"}'
W2='"web-2"={location="hel1",private_ip="10.0.1.11",server_type="cpx22",lb_weight=1}'
W3='"web-3"={location="hel1",private_ip="10.0.1.12",server_type="cpx22"}'
con 'jsonencode(local.web_lb_weights)' -var "web_hosts={${W1},${W2},${W3}}"
eq "third key: web-3 joins the pool drained (declared weight defaults to 0)" "$CON_OUT" '"{\"web-1\":1,\"web-2\":0,\"web-3\":0}"'
con 'local.derived_ips' -var "web_hosts={${W1},${W2},${W3}}"
eq "third key: web-3 joins the derived IP list in key order" "$CON_OUT" '"10.0.1.10,10.0.1.11,10.0.1.12"'
con 'jsonencode(local.web_lb_weights)' -var "web_hosts={${W1},${W2},${W3}}" -var web2_lb_weight=1
eq "third key: serving web-2 does not touch web-1 or web-3" "$CON_OUT" '"{\"web-1\":1,\"web-2\":1,\"web-3\":0}"'
con 'jsonencode(local.web_lb_ungated)'
eq "ungated: today only web-1 serves outside the drain gate" "$CON_OUT" '"[\"web-1\"]"'
W3P='"web-3"={location="hel1",private_ip="10.0.1.12",server_type="cpx22",lb_weight=1}'
con 'jsonencode(local.web_lb_ungated)' -var "web_hosts={${W1},${W2},${W3P}}"
eq "ungated: web-3 declared at weight 1 is a second ungated host (the pool precondition refuses it)" "$CON_OUT" '"[\"web-1\",\"web-3\"]"'
con 'local.web_lb_ungated_ok'
eq "ungated: today's config passes the ungated-host condition" "$CON_OUT" 'true'
con 'local.web_lb_ungated_ok' -var "web_hosts={${W1},${W2},${W3P}}"
eq "ungated: a second ungated host fails the condition" "$CON_OUT" 'false'
W1D='"web-1"={location="hel1",private_ip="10.0.1.10",lb_weight=0,luks_monitor_profile="primary"}'
con 'local.web_lb_ungated_ok' -var "web_hosts={${W1D},${W2},${W3P}}"
eq "ungated: a swap (primary drained, standby web-3 at weight 1) fails the condition" "$CON_OUT" 'false'
# The rows above all keep the primary role on web-1, so these separate "is the primary" from "is web-1" and
# "is the first key" (review: an alias predicate survived the three rows above).
W1J0='"web-1"={location="hel1",private_ip="10.0.1.10",lb_weight=0}'
W1J1='"web-1"={location="hel1",private_ip="10.0.1.10",lb_weight=1}'
W3R1='"web-3"={location="hel1",private_ip="10.0.1.12",server_type="cpx22",lb_weight=1,luks_monitor_profile="primary"}'
W3R0='"web-3"={location="hel1",private_ip="10.0.1.12",server_type="cpx22",lb_weight=0,luks_monitor_profile="primary"}'
con 'local.web_lb_ungated_ok' -var "web_hosts={${W1D},${W2}}"
eq "ungated: no host outside the gate (primary drained, web-2 gated) passes the condition" "$CON_OUT" 'true'
con 'local.web_lb_ungated_ok' -var "web_hosts={${W1J0},${W2},${W3R1}}"
eq "ungated: the primary role moved to web-3, serving ungated, passes (a deliberate role move, CTO ruling)" "$CON_OUT" 'true'
con 'local.web_lb_ungated_ok' -var "web_hosts={${W1J1},${W2},${W3R0}}"
eq "ungated: web-1 serving ungated while web-3 is the primary fails the condition" "$CON_OUT" 'false'
# The precondition is what turns that condition into a refusal; console cannot evaluate resource lifecycle, so pin it.
eq "ungated: the GA pool's precondition is the ungated-host condition" \
  "$(awk '/^resource "cloudflare_load_balancer_pool" "web_1"/,/^}/' "$LB" | grep -cE '^[[:space:]]*condition[[:space:]]*=[[:space:]]*local\.web_lb_ungated_ok[[:space:]]*$')" 1

# ── STRUCTURE: the GA pool's origins (#12659) ─────────────────────────────────────────────────
# origins_shape < cloudflare-lb.tf: every `origins` / `dynamic "origins"` block of the GA pool, whole-line comments
# dropped, whitespace squeezed. One exact-equality row pins the target, name, enabled state and weight of each origin;
# a second block or an added attribute is a deliberate edit here. A block comment or an ambiguous brace is reported, not parsed.
origins_shape() {
  python3 -I -c '
import re, sys
t = sys.stdin.read()
t = "\n".join(l for l in t.split("\n") if not re.match(r"\s*(#|//)", l))
if "/*" in t:
    print("BLOCK-COMMENT"); sys.exit(0)
def balanced(s, i):
    d = 0
    for j in range(s.index("{", i), len(s)):
        d += (s[j] == "{") - (s[j] == "}")
        if d == 0:
            return j + 1
    sys.exit(3)
heads = list(re.finditer(r"(?m)^resource\s+\"cloudflare_load_balancer_pool\"\s+\"web_1\"", t))
if len(heads) != 1:
    print("POOLS=%d" % len(heads)); sys.exit(0)
h = heads[0].start()
# Refuse, rather than lex, what would make the brace count or the label match lie: a brace in a string (a plain ${...}
# excepted) or a trailing comment, a heredoc, an escaped label, and ignore_changes over the origins (which would unpin
# the block from what Terraform applies). The last one reads from the list to the next `}`: `origins` in a trailing
# comment or on a later line of the same block is refused too. The pool ends at the first `}` in column 0, so unequal
# brace counts (a nested block closed there, which terraform fmt would move) are refused.
end = re.compile(r"(?m)^\}").search(t, h)
pool, at, out = t[h:end.end()] if end else "", 0, []
pool = re.sub(r"\$\{[^{}\"\n]*\}", "$", pool)
if not end or pool.count("{") != pool.count("}") or re.search(r"\"[^\"\n]*[{}][^\"\n]*\"|(#|//)[^\n]*[{}]|<{2}|\\u|ignore_changes\s*=\s*(\[[^}]*\borigins\b|all\b)", pool, re.I):
    print("UNREADABLE-POOL"); sys.exit(0)
while True:
    m = re.search(r"(dynamic\s+\"?origins\"?|\borigins)\s*\{", pool[at:])
    if not m:
        break
    end = balanced(pool, at + m.start())
    out.append(" ".join(pool[at + m.start():end].split()))
    at = end
print(" ;; ".join(out))
'
}
ORIGINS_WANT='dynamic "origins" { for_each = var.web_hosts content { name = origins.key address = hcloud_server.web[origins.key].ipv4_address enabled = true weight = local.web_lb_weights[origins.key] } }'
eq "origins: the GA pool has one origins block with the reviewed name, address, enabled and weight" "$(origins_shape < "$LB")" "$ORIGINS_WANT"
# Runs of spaces squeezed first, so a `terraform fmt` re-alignment of the real file cannot stop a mutant landing.
LB_TEXT="$(tr -s ' ' < "$LB")"; LB_PRE="${LB_TEXT%%dynamic \"origins\"*}"; LB_POST="${LB_TEXT#"$LB_PRE"}"
origins_mut() { # origins_mut <name> <want> <from> <to>: mutate the first hit at or after the origins block.
  # <want>: same | differs (another shape was read) | refused (a marker: the pool cannot be read). An empty shape is none.
  local post="${LB_POST/"$3"/"$4"}" got=crashed shape
  cases=$((cases + 1))
  shape="$(origins_shape <<<"$LB_PRE$post")"
  case "$shape" in "$ORIGINS_WANT") got=same ;; UNREADABLE-POOL|BLOCK-COMMENT) got=refused ;; *'origins" {'*) got=differs ;; esac
  if [[ "$post" == "$LB_POST" ]]; then fail "origins mutant: $1 did not land"
  elif [[ "$got" == "$2" ]]; then pass "origins mutant: $1 -> shape $2"
  else fail "origins mutant: $1 -> shape $got, want $2"; fi
}
origins_mut "the name is a literal" differs 'name = origins.key' 'name = "x"'
origins_mut "the address is another host's" differs 'hcloud_server.web[origins.key].ipv4_address' 'hcloud_server.web["web-1"].ipv4_address'
origins_mut "the origin is disabled" differs 'enabled = true' 'enabled = false'
origins_mut "a plain second origins block" differs $'\n}' $'\n  origins {\n    name = "x"\n  }\n}'
origins_mut "an attribute is added" differs 'enabled = true' $'enabled = true\n      port    = 8443'
origins_mut "a brace in a trailing comment hides a second block" refused $'\n}' $'\n  x = 0 # }\n  dynamic origins {\n  }\n}'
origins_mut "a brace in a string hides a second block" refused $'\n}' $'\n  description = "}"\n  dynamic origins {\n  }\n}'
origins_mut "an escaped label" refused $'\n}' $'\n  dynamic "\\u006frigins" {\n  }\n}'
origins_mut "ignore_changes on the origins" refused $'\n}' $'\n  lifecycle {\n    ignore_changes = [origins]\n  }\n}'
origins_mut "ignore_changes on the origins after an indexed entry" refused $'\n}' $'\n  lifecycle {\n    ignore_changes = [check_regions[0], origins]\n  }\n}'
origins_mut "ignore_changes over several lines, a comment with = before the origins" refused $'\n}' $'\n  lifecycle {\n    ignore_changes = [\n      check_regions, # a = b\n      origins,\n    ]\n  }\n}'
origins_mut "a nested block closed in column 0 hides ignore_changes" refused $'\n }\n }\n}' $'\n}\n ignore_changes = [origins]\n }\n}'
origins_mut "ignore_changes on another list before the block (must pass)" same 'dynamic "origins" {' $'lifecycle {\n    ignore_changes = [check_regions]\n  }\n  dynamic "origins" {'
origins_mut "ignore_changes = all" refused $'\n}' $'\n  lifecycle {\n    ignore_changes = all\n  }\n}'
origins_mut "a block comment" refused $'\n}' $'\n  /* x */\n}'
origins_mut "a path glob in a comment changes nothing (must pass)" same $'\n}' $'\n  # apps/*/infra/**\n}'
origins_mut "a heredoc" refused $'\n}' $'\n  description = \x3c\x3cEOT\n}\nEOT\n}'
origins_mut "an interpolated string and an unrelated ignore_changes change nothing (must pass)" same $'\n}' $'\n  description = "web ${var.x}"\n  lifecycle {\n    ignore_changes = [check_regions]\n  }\n}'
origins_mut "re-aligned whitespace and a comment line change nothing (must pass)" same 'enabled = true' $'# a note\n      enabled   =   true'

refuse() { # refuse <name> <web_hosts HCL> <message fragment>
  con 'jsonencode(local.web_lb_weights)' -var "web_hosts=$2"
  cases=$((cases + 1))
  if [[ "$CON_RC" -ne 0 ]] && grep -qF "$3" <<<"$CON_FLAT"; then pass "$1"; else fail "$1 (rc=$CON_RC, want a refusal naming [$3])"; fi
}
refuse "refuse: two luks-monitor primaries" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.11\",luks_monitor_profile=\"primary\"}}" "exactly one primary host"
refuse "refuse: no luks-monitor primary" "{\"web-1\"={location=\"hel1\",private_ip=\"10.0.1.10\"},${W2}}" "exactly one primary host"
refuse "refuse: an unknown luks-monitor profile" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.11\",luks_monitor_profile=\"spare\"}}" "must be primary or standby"
refuse "refuse: a web host keyed bastion (local.jump_holder reserves the name)" "{${W1},${W2},\"bastion\"={location=\"hel1\",private_ip=\"10.0.1.12\"}}" "may not hold a key named bastion"
# (#12867 C-a, F11) The connector holders are var.tunnel_connector_holders: exactly one web host plus an optional bastion.
refuse_holders() { # refuse_holders <name> <holders HCL> <message fragment>
  con 'local.connector' -var "tunnel_connector_holders=$2"
  cases=$((cases + 1))
  if [[ "$CON_RC" -ne 0 ]] && grep -qF "$3" <<<"$CON_FLAT"; then pass "$1"; else fail "$1 (rc=$CON_RC, want a refusal naming [$3])"; fi
}
refuse_holders "refuse: two web-host tunnel connectors" '["web-1","web-2"]' "exactly one element other than bastion"
refuse_holders "refuse: the bastion as the only tunnel connector" '["bastion"]' "exactly one element other than bastion"
refuse "refuse: a duplicate private_ip" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.10\"}}" "private_ip values must be unique"
refuse "refuse: the gateway address (.1)" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.1\"}}" "last octet must be 2-254"
refuse "refuse: an address outside the subnet" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.2.11\"}}" "10.0.1.0/24 private subnet"
refuse "refuse: lb_weight other than 0 or 1" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.11\",lb_weight=2}}" "web_hosts lb_weight must be 0"
refuse "refuse: a negative lb_weight" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.11\",lb_weight=-1}}" "web_hosts lb_weight must be 0"
refuse "refuse: a fractional lb_weight" "{${W1},\"web-2\"={location=\"hel1\",private_ip=\"10.0.1.11\",lb_weight=0.5}}" "web_hosts lb_weight must be 0"
# The committed holder must be a key of the role map: web-1 leaving var.web_hosts fails the plan at the index (a local has
# no validation of its own; the map index is the membership check).
con 'local.jump_ip' -var "web_hosts={${W2},${W3R1}}"
cases=$((cases + 1))
if [[ "$CON_RC" -ne 0 ]] && grep -qF 'does not identify an element' <<<"$CON_FLAT"; then pass "refuse: the committed holder web-1 absent from var.web_hosts fails at the role-map index"; else fail "refuse: the committed holder web-1 absent from var.web_hosts (rc=$CON_RC)" ; fi

# ── PARITY: every hand-kept WEB_HOST_PRIVATE_IPS copy equals the derived list ──────────────────
# Workflows cannot read Terraform at run time, so the copies stay literal; this pins them to the console values.
[[ -n "${DERIVED_IPS:-}" && -n "${JUMP_IP:-}" ]] || harness "the console did not yield the derived IP list and the jump address"
COPIES="$(cd "$ROOT" && git grep -hE '^[[:space:]]*WEB_HOST_PRIVATE_IPS:[[:space:]]*"' -- '.github/workflows/*.yml' | sed -E 's/^[[:space:]]*WEB_HOST_PRIVATE_IPS:[[:space:]]*"([^"]*)".*/\1/')"
NCOPIES="$(printf '%s\n' "$COPIES" | grep -c . || true)"
MIN_COPIES=8
if [[ "$NCOPIES" -lt "$MIN_COPIES" ]]; then
  printf 'web-hosts-generic: FAIL (found %d WEB_HOST_PRIVATE_IPS workflow copies; floor %d - the parity scan may be blind)\n' "$NCOPIES" "$MIN_COPIES" >&2
  exit 1
fi
eq "parity: every workflow WEB_HOST_PRIVATE_IPS copy equals the list derived from var.web_hosts ($NCOPIES copies)" \
  "$(printf '%s\n' "$COPIES" | sort -u | paste -sd'|' -)" "$DERIVED_IPS"
# The singular WEB_HOST_PRIVATE_IP copies are the /mnt/data and git-data operations target (web-1), whichever host
# local.jump_holder names. Pin them to the generator's web-1 row, not to local.jump_ip (#13764).
GEN_TARGETS="$(bash "$GEN" --print-web-targets)" || harness "write-ssh-config.sh --print-web-targets failed"
GEN_WEB1_IP="$(awk -v k=web-1 '$1 == k { print $2; exit }' <<<"$GEN_TARGETS")"
[[ -n "${GEN_WEB1_IP:-}" ]] || harness "write-ssh-config.sh --print-web-targets did not yield a web-1 private IP"
JCOPIES="$(cd "$ROOT" && git grep -hE '^[[:space:]]*WEB_HOST_PRIVATE_IP:[[:space:]]*"' -- '.github/workflows/*.yml' | sed -E 's/^[[:space:]]*WEB_HOST_PRIVATE_IP:[[:space:]]*"([^"]*)".*/\1/')"
NJCOPIES="$(printf '%s\n' "$JCOPIES" | grep -c . || true)"
if [[ "$NJCOPIES" -lt 3 ]]; then
  printf 'web-hosts-generic: FAIL (found %d WEB_HOST_PRIVATE_IP workflow copies; floor 3 - the web-1 parity scan may be blind)\n' "$NJCOPIES" >&2
  exit 1
fi
eq "parity: every workflow WEB_HOST_PRIVATE_IP copy equals write-ssh-config.sh --print-web-targets web-1 row ($NJCOPIES copies)" \
  "$(printf '%s\n' "$JCOPIES" | sort -u | paste -sd'|' -)" "$GEN_WEB1_IP"

# ── RATCHET: web-1 literals outside the knowledge base only shrink ────────────────────────────
# Ceilings are the counts measured when this suite landed (2026-11-10). A later PR that removes a
# literal lowers the ceiling in the same commit; one that adds a literal reds here. PR 7 of the #9421
# sequence drives both to zero. Markdown and the knowledge base are history, not configuration.
# New test fixtures that need a peer host use web-3 / 10.0.1.12, never the prod web-1 literals (#12910).
count_lit() { # count_lit <ERE>
  (cd "$ROOT" && git ls-files -z -- ':!knowledge-base/**' ':!*.md' ":!$SELF_REL" | xargs -0 grep -ohE "$1" 2>/dev/null | wc -l | tr -d ' ')
}
IP_CEIL=292  # +1 at #12867 J-b1 (merged after C-a; measured 292): scripts/jump-flip-preflight.sh it_c4_12880 quotes #12880's citation text verbatim; leaves at #13947. Earlier: +2 at #12867 C-a (measured 289 with the new file untracked, 291 once it is committed): bastion-connector-origins.lock's two web-1 origin rows (10.0.1.10:22 and :9000), the recorded copy of local.bastion_connector_origins that the tftest rows and the bastion lint compare (its fixtures use 10.0.1.12 / web-3). Earlier: -29 at #12867 J-a round 2 (measured 289): the bridge callers no longer carry the web-1 address (the generator owns it). Before that, net 0 at J-a round 1: the ledger rows drop 1 and .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh's target-table row for web-1, the generator's one literal site (its holder row, tests and action.yml read that row or variables.tf) adds 1; the J-a gate suite fixtures use 10.0.1.12. Earlier: +1 at #12867 PR B: bastion-jump-inputs.lock's jump_targets row, the drift detector's recorded copy of the derived jump set (its fixtures use 10.0.1.12; measured 318). Earlier: net +1 at #13479 (#12742 item 6), all in ledger row 6 (scripts/encryption-posture-ledger.json): its tls record now carries 3 (the honest-window URL and two quoted Rejected origin rows, a CLO-ruled measurement record) and its connection label and enforced_at dropped 2; the new guard fixtures use 10.0.1.12 (measured 317). +2 at #12742: the archive hook's target row URL (STALE_URLS in inngest-archive-stale-apps.sh, the data the op exists to remove) and its suite's pin of that URL; both leave when the op retires (#13407). Earlier: re-baselined at the origin/main merge (f6c475f15b): +9 from main's placement-decision-forward-9137 follow-through test (+43 at 4aadbe8109); -1 at #12910 review round 2 (measured 317); +1 at the second #12910 main merge (c265041716): the bastion-lint.py comment from #12873 (measured 318); -4 at #12937 PR2: the new tunnel fixtures use the web-3 literal 10.0.1.12 per the #12910 convention (measured 314)
N_IP="$(count_lit '10\.0\.1\.10([^0-9]|$)')"
cases=$((cases + 1))
if [[ "$N_IP" -le "$IP_CEIL" && "$N_IP" -gt 0 ]]; then pass "ratchet: web-1 private-IP literal count $N_IP <= $IP_CEIL"; else fail "ratchet: web-1 private-IP literal count $N_IP exceeds the ceiling $IP_CEIL (or reads 0 - lower the ceiling to 0 deliberately)"; fi
KEY_CEIL=439  # +2 at #12867 J-e standby drain (measured 439): tunnel.tf local.jump_holder and tests/jump-holder-role.tftest.hcl return to web-1. Earlier: +2 at #13946 (measured 437): server.tf terraform_data.core_pattern_harden (hcloud_server.web["web-1"].id + .ipv4_address; its web-2 twin names web-2). Earlier: -2 at #12867 J-g re-flip to bastion (measured 435): tunnel.tf local.jump_holder and tests/jump-holder-role.tftest.hcl name bastion again (the standby drain restores +2; J-d made the same -2 on 2026-12-25 and J-e restored +2 on 2026-12-26). Earlier: +2 at the #14081 PR 1 merge of main (measured 437): #14272 (J-c drain, holder back to web-1, +2 on main) stacked on this PR's +2. +2 at #14081 PR 1 (measured 435): server.tf terraform_data.webhook_tls_verify_web2_from_web1 (hcloud_server.web["web-1"].id + .ipv4_address, CTO R9; drops at #6964). Earlier: -2 at post-G1b (#10582) flip-back to bastion (measured 433): tunnel.tf local.jump_holder and tests/jump-holder-role.tftest.hcl returned to bastion. Earlier: +2 at #12867 J-c drain (measured 435 on top of #13782's 433): tunnel.tf local.jump_holder and tests/jump-holder-role.tftest.hcl returned to web-1. Earlier: -1 at the #13782 merge of main (measured 433): the #13782 review -1 (server.tf tunnel comment no longer quotes web_hosts["web-1"]) on top of J-b2. Earlier: -2 at #12867 J-b2 (measured 434): tunnel.tf local.jump_holder and tests/jump-holder-role.tftest.hcl flipped from web-1 to bastion (J-c restores +2). Earlier: +6 at #13782 (measured 436): server.tf terraform_data.webhook_tls_install (hcloud_server.web["web-1"].id, .ipv4_address, triggers_replace.bind_ip, templatefile bind_ip) + terraform_data.webhook_tls_ca_web2 (triggers_replace.web1_ip + 3-leg live probe target var.web_hosts["web-1"].private_ip); all drop when web-1 retires (#6964). Earlier: +2 at #12867 J-b1 (merged after C-a; measured 430): jump-flip-preflight.sh _sets_web1 (the J-c revert must restore holder web-1) and the it_uf_c host_name->web-1 heartbeat map; both leave at #13947. Earlier: +4 at #12867 C-a review (#13894, measured 428): four mutation/match texts that must name the REAL tree's web-1 references, so no web-3 fixture can stand in: bastion.test.sh's F15 holder-set default ["web-1", "bastion"], its match on bastion.tf's `if k == "web-1"` origin filter, its read of variables.tf's web-1 entry, and bastion-origins-holder-swap.test.sh's match on tunnel.tf's tunnel_origin_deploy line. All drop with web-1 (PR 7 of #9421). Before that, +5 at #12867 C-a (measured 424): bastion.tf's two web-1 origin filters in local.bastion_connector_origins (F15: the ssh. drain target and deploy. stay web-1, holder-free) and the F15 holder rule contains(["web-1", "bastion"], local.jump_holder) on hcloud_server.bastion and on the tunnel config (tunnel.tf), and tunnel-origin-relative-ingress.test.sh's pin of tunnel_origin_deploy's unchanged expression. Earlier: net 0 at #12867 J-a (measured 419): the bridge callers dropped 2, and +2 for the holder value itself (tunnel.tf local.jump_holder since the 2026-12-08 D2 ruling, F1) and the one holder assert of tests/jump-holder-role.tftest.hcl (every other row there indexes by local.jump_holder). Earlier: re-baselined at 4aadbe8109: +5 from main (host-private-ip.ts, exec-placement-forward test); unchanged at f6c475f15b; +4 at #12910 (ci-deploy.sh resolve_host_key inverts server.tf's web-1 name special case, the T1 collision fixture in host-identity.test.ts, two prod-shaped roster fixtures)
N_KEY="$(count_lit '"web-1"')"
cases=$((cases + 1))
if [[ "$N_KEY" -le "$KEY_CEIL" && "$N_KEY" -gt 0 ]]; then pass "ratchet: \"web-1\" literal count $N_KEY <= $KEY_CEIL"; else fail "ratchet: \"web-1\" literal count $N_KEY exceeds the ceiling $KEY_CEIL (or reads 0 - lower the ceiling to 0 deliberately)"; fi

# ── CENSUS: each row of web-host-bound-state-census.md still holds ────────────────────────────
GW="$DIR/egress-gateway-bootstrap.sh"
ok "census C1: the baked egress-gateway bootstrap creates the token directory" \
  "$(grep -qE '^mkdir -p "\$TOKEN_DIR"$' "$GW" && grep -qE '^TOKEN_DIR="\$\{EGRESS_GW_TOKEN_DIR:-/var/lib/soleur/egress-tokens\}"$' "$GW"; echo $?)"
GW_AT="$(grep -nE '^  - /usr/local/bin/egress-gateway-bootstrap\.sh$' "$CI_YML" | head -1 | cut -d: -f1)"
MOUNT_AT="$(grep -nE -- '-v /var/lib/soleur/egress-tokens:/var/lib/soleur/egress-tokens' "$CI_YML" | head -1 | cut -d: -f1)"
ok "census C1: runcmd runs that bootstrap before the app container mounts the directory" \
  "$([[ -n "$GW_AT" && -n "$MOUNT_AT" && "$GW_AT" -lt "$MOUNT_AT" ]]; echo $?)"
ok "census C2: the only cron path a birth writes is /etc/cron.weekly/docker-cleanup, from user_data; no crontab" \
  "$([[ "$(grep -ohE '/etc/cron[^ ]*' "$CI_YML" "$DIR/soleur-host-bootstrap.sh" | sort -u | paste -sd, -)" == "/etc/cron.weekly/docker-cleanup" ]] && ! grep -qE '(^|[^a-z_])crontab([^a-z_]|$)' "$CI_YML" "$DIR/soleur-host-bootstrap.sh"; echo $?)"
ok "census C2: host timers are enabled from user_data" "$([[ "$(grep -cE '^  - systemctl enable --now [a-z0-9-]+\.timer$' "$CI_YML")" -ge 5 ]]; echo $?)"
ok "census C3: probe heartbeat key names derive from the host key at birth" \
  "$(grep -qE "^HOST_UPPER=\"\\\$\(printf '%s' \"\\\$SOLEUR_HOST_KEY\" \| tr 'a-z-' 'A-Z_'\)\"$" "$DIR/web-probe-envwrite.sh"; echo $?)"
N_KEYS="$(block "$VARS" 'variable "web_hosts"' | sed -n '/^  default = {/,/^  }/p' | grep -cE '^    "web-[0-9]+"[[:space:]]*=')"
N_HB="$(grep -cE '^resource "betteruptime_heartbeat" "host_kernel_web_[0-9]+"' "$UPT")"
eq "census C4: one host-kernel heartbeat per var.web_hosts key ($N_KEYS keys)" "$N_HB" "$N_KEYS"
ok "census C3: each probe URL's Doppler secret is minted per var.web_hosts key" \
  "$([[ "$(awk '/^resource "doppler_secret" "web_(zot_consumer|nic_guard|bash_synthetic)_url"/{r=1} r&&/^  for_each = var\.web_hosts$/{n++; r=0} /^}/{r=0} END{print n+0}' "$DIR/web-probe.tf")" -eq 3 ]]; echo $?)"
ok "census C5: the session-proxy certificate SANs derive from var.web_hosts" \
  "$(grep -qE '^  ip_addresses = \[for h in values\(var\.web_hosts\) : h\.private_ip\]$' "$DIR/proxy-tls.tf" && grep -qE '^  dns_names    = concat\(keys\(var\.web_hosts\), \["localhost"\]\)$' "$DIR/proxy-tls.tf"; echo $?)"
ok "census C6: no Terraform resource derives the relay roster or allowlist (hand-kept Doppler values)" \
  "$(! grep -qE '"(SOLEUR_HOST_ROSTER|SOLEUR_PROXY_PEER_ALLOWLIST)"' < <(grep -hvE '^[[:space:]]*#' "$DIR"/*.tf); echo $?)"
eq "census C7: one committed SSH host-key pin per var.web_hosts key ($N_KEYS keys)" \
  "$(find "$DIR" -maxdepth 1 -name 'web-*-ssh-host-key.pub' | wc -l | tr -d ' ')" "$N_KEYS"

# ── C8 (#12910): placement-id parity. The lease host_id is the var.web_hosts key ci-deploy.sh derives
# from the metadata hostname by inverting server.tf's name expression. For EVERY committed key, the
# name server.tf assigns must round-trip through the real resolve_host_key body back to that key (and no
# key line may be skipped by the census grep); the five key regexes must be one regex; and hcloud_server.web must not create its replacement before
# destroying the old host (a replacement re-acquires its predecessor's leases at the same generation,
# safe only because the two never run at once). ──
SRV_WEB="$(block "$SRV" 'resource "hcloud_server" "web" {')"
NAME_EXPR="$(grep -E '^  name[[:space:]]+= ' <<<"$SRV_WEB" | head -1 | sed -E 's/^  name[[:space:]]+= //')"
# #14081 PR 2a (CTO D5): the name may read local.web_host_name, the one map the probe_silent roster also reads.
# Follow that indirection to the local's ternary (exactly one definition) and judge it in each.key form.
if [[ "$NAME_EXPR" == 'local.web_host_name[each.key]' ]]; then
  _c8_loc="$(grep -E '^  web_host_name[[:space:]]+= \{ for ([a-z]+), _ in var\.web_hosts : \1 => ' "$SRV")"
  if [[ "$(grep -c . <<<"$_c8_loc")" == 1 && "$_c8_loc" =~ ^\ \ web_host_name[[:space:]]+=\ \{\ for\ ([a-z]+),\ _\ in\ var\.web_hosts\ :\ ([a-z]+)\ =\>\ (.*)\ \}$ && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[2]}" ]]; then
    _c8_v="${BASH_REMATCH[1]}"; NAME_EXPR="${BASH_REMATCH[3]}"
    NAME_EXPR="${NAME_EXPR//"$_c8_v == "/each.key == }"; NAME_EXPR="${NAME_EXPR//"\${$_c8_v}"/\${each.key\}}"
  else
    NAME_EXPR="unresolved local.web_host_name"
  fi
fi
NAME_RE='^each\.key == "([a-z0-9-]+)" \? "([a-z0-9-]+)" : "([a-z0-9-]*)\$\{each\.key\}([a-z0-9-]*)"$'
C8_SPECIAL="" C8_SPECIAL_NAME="" C8_PRE="" C8_SUF=""
if [[ "$NAME_EXPR" =~ $NAME_RE ]]; then
  C8_SPECIAL="${BASH_REMATCH[1]}" C8_SPECIAL_NAME="${BASH_REMATCH[2]}" C8_PRE="${BASH_REMATCH[3]}" C8_SUF="${BASH_REMATCH[4]}"
fi
ok "census C8: hcloud_server.web's name is the <key> == <special> ? <name> : <prefix>\${each.key}<suffix> shape resolve_host_key inverts" \
  "$([[ -n "$C8_SPECIAL_NAME" ]]; echo $?)"
TMPDIR_C8="$(mktemp -d "${TMPDIR:-/var/tmp}/c8.XXXXXX")"; C8_FN="$TMPDIR_C8/fn.sh"
awk '/^resolve_host_key\(\) \{/,/^\}/' "$DIR/ci-deploy.sh" > "$C8_FN"
C8_KEYS="$(block "$VARS" 'variable "web_hosts"' | sed -n '/^  default = {/,/^  }/p' | grep -oE '^    "[a-z][a-z0-9-]*"[[:space:]]*=' | sed -E 's/^    "([^"]+)".*/\1/')"
C8_N=0 C8_BAD=""
for k in $C8_KEYS; do
  C8_N=$((C8_N + 1))
  if [[ "$k" == "$C8_SPECIAL" ]]; then nm="$C8_SPECIAL_NAME"; else nm="${C8_PRE}${k}${C8_SUF}"; fi
  printf '%s' "$nm" > "$TMPDIR_C8/hostname"
  got="$( (set -euo pipefail; source "$C8_FN"; SOLEUR_HOST_KEY_METADATA_URL="file://$TMPDIR_C8/hostname" SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key) 2>/dev/null || true)"
  [[ "$got" == "$k" ]] || C8_BAD+="$k->${nm}->[${got}] "
done
ok "census C8: resolve_host_key is extracted from ci-deploy.sh" "$([[ -s "$C8_FN" ]]; echo $?)"
ok "census C8: at least two var.web_hosts keys were round-tripped ($C8_N)" "$([[ "$C8_N" -ge 2 ]]; echo $?)"
# Every non-blank, non-comment line of the default block is a key the loop round-tripped: a key the
# census grep cannot see (a leading digit or capital) must red here, not be silently skipped.
C8_LINES="$(block "$VARS" 'variable "web_hosts"' | sed -n '/^  default = {/,/^  }/p' | sed '1d;$d' | grep -cE '^[[:space:]]*[^[:space:]#]' || true)"
eq "census C8: every line of the var.web_hosts default block was round-tripped" "$C8_N" "$C8_LINES"
eq "census C8: every var.web_hosts key's server name resolves back to the key" "$C8_BAD" ""
# The name of the PRE-key form must never resolve to the special key (soleur-web-1 is not web-1's name).
printf '%s' "${C8_PRE}${C8_SPECIAL}${C8_SUF}" > "$TMPDIR_C8/hostname"
got="$( (set -euo pipefail; source "$C8_FN"; SOLEUR_HOST_KEY_METADATA_URL="file://$TMPDIR_C8/hostname" SOLEUR_HOST_KEY_RETRY_SLEEP=0 resolve_host_key) 2>/dev/null || true)"
eq "census C8: the generic-form name of the special key (${C8_PRE}${C8_SPECIAL}${C8_SUF}) resolves to nothing" "$got" ""
rm -rf "$TMPDIR_C8"; unset TMPDIR_C8 C8_FN got nm k
RE_TS="$(grep -oE '^export const HOST_KEY_RE = /\^[^/]+\$/;$' "$ROOT/apps/web-platform/server/host-identity.ts" | sed -E 's|^export const HOST_KEY_RE = /(.*)/;$|\1|')"
RE_GATE="$(grep -E 'fail "TOP_gated_host_malformed"' "$DIR/lb-weight-gate.sh" | grep -oE '=~ \^[^ ]+\$ \]\]' | sed -E 's/^=~ //; s/ \]\]$//')"
RE_DEPLOY="$(awk '/^resolve_host_key\(\) \{/,/^\}/' "$DIR/ci-deploy.sh" | grep -oE '=~ \^[^ ]+\$ \]\]' | sed -E 's/^=~ //; s/ \]\]$//')"
RE_MARKER="$(awk '/^derive_web_hosts\(\) \{/,/^\}/' "$DIR/lb-weight-gate-with-marker.sh" | grep -oE '\\"\(\[a-z\][^)]*\)\\"' | sed -E 's/^\\"\((.*)\)\\"$/^\1$/')"
# The fifth copy: the jq verifier that mirrors describeHostIdentity for the T3a sticky check.
RE_JQ="$(awk '/^host_key_running_verified\(\) \{/,/^\}/' "$DIR/ci-deploy.sh" | grep -oE '\(\$k \| test\("\^[^"]+\$"\)\)' | sed -E 's/^\(\$k \| test\("(.*)"\)\)$/\1/')"
ok "census C8: the five key regexes are one regex (host-identity.ts = lb-weight-gate.sh = ci-deploy.sh resolve_host_key = derive_web_hosts = the host_key_running_verified jq) [$RE_TS]" \
  "$([[ -n "$RE_TS" && "$RE_TS" == "$RE_GATE" && "$RE_TS" == "$RE_DEPLOY" && "$RE_TS" == "$RE_MARKER" && "$RE_TS" == "$RE_JQ" ]]; echo $?)"
C8_LC="$(python3 - "$SRV" <<'PYEOF'
import sys
lines = open(sys.argv[1]).read().split("\n")
start = next(i for i, l in enumerate(lines) if l.startswith('resource "hcloud_server" "web" {'))
end = next(i for i in range(start + 1, len(lines)) if lines[i] == "}")
body = lines[start:end]
lc = [i for i, l in enumerate(body) if l.strip().startswith("lifecycle {")]
out = []
for i in lc:
    for l in body[i + 1:]:
        if l.startswith("  }"):
            break
        out.append(l.split("#", 1)[0])
print("LIFECYCLE_BLOCKS=%d" % len(lc))
print("\n".join(out))
PYEOF
)"
ok "census C8: hcloud_server.web has a lifecycle block and it carries no create_before_destroy" \
  "$([[ "$C8_LC" == LIFECYCLE_BLOCKS=1* ]] && ! grep -q 'create_before_destroy' <<<"$C8_LC"; echo $?)"
unset C8_LC RE_TS RE_GATE RE_DEPLOY RE_MARKER RE_JQ C8_LINES C8_KEYS C8_N C8_BAD C8_SPECIAL C8_SPECIAL_NAME C8_PRE C8_SUF SRV_WEB NAME_EXPR NAME_RE
ok "census: the doc names all eight rows" "$([[ "$(grep -cE '^\| C[1-8] \|' "$CENSUS")" -eq 8 ]]; echo $?)"

# ── Anti-vacuity floor ────────────────────────────────────────────────────────────────────────
# #12910: +16 (C8: name shape, extraction, key floor, every-line census, round-trip, special-key negative, five-regex parity, lifecycle, and their siblings); floor re-measured 42 -> 58
# #12659: +20 (the GA pool's origins shape and its nineteen mutants); re-measured 58 -> 78
# #12983: +1 (the merge brought the branch's one new case onto main's 78); re-measured 78 -> 79
# #12867 J-a: +5 structure (role map, holder index, bastion literal, no jump attribute, no jump reader), +2 console
# (holder web-2, holder bastion), +2 refusals (unknown holder, default holder absent); the two jump-field refusals became
# one bastion-key refusal (-1); re-measured 79 -> 87
MIN_CASES=87
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'web-hosts-generic: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'web-hosts-generic: FAIL (passes %d + fails %d != cases %d - a helper stopped counting)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'web-hosts-generic: FAIL (%d assertions, %d failed)\n' "$cases" "$fails" >&2
  exit 1
fi
printf 'web-hosts-generic: PASS (%d assertions, 0 failed)\n' "$cases"
