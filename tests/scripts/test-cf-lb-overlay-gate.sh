#!/usr/bin/env bash
# shellcheck shell=bash
# test-cf-lb-overlay-gate.sh — unit tests for tests/scripts/lib/cf-lb-overlay-gate.sh
# (#11181 F3). Feeds synthetic plan JSON; never touches Cloudflare or terraform.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
LIB="$HERE/lib/cf-lb-overlay-gate.sh"
TMP="$(mktemp -d -t cf-lb-gate-test.XXXXXXXX)"
trap 'rm -rf "$TMP"' EXIT
fail=0
checks=0
ok() { checks=$((checks+1)); if [[ "$2" -eq "$3" ]]; then echo "ok: $1"; else echo "FAIL: $1 (want rc $3, got $2)"; fail=1; fi; }
run() { local rc=0; "$@" >/dev/null 2>&1 || rc=$?; return $rc; }

# instrument self-test: both outcomes of ok() must move their own state before any verdict is read. Reported with
# printf + exit, never through ok().
ok "instrument self-test (a match)" 0 0 >/dev/null; st_pass=$fail
ok "instrument self-test (a mismatch)" 1 0 >/dev/null; st_fail=$fail
if [[ "$st_pass" -ne 0 || "$st_fail" -ne 1 || "$checks" -ne 2 ]]; then printf '[FATAL] INSTRUMENT BROKEN: ok() left fail=%s/%s checks=%s\n' "$st_pass" "$st_fail" "$checks"; exit 1; fi
fail=0
checks=0

source "$LIB"

# must_fail <helper...>: a row helper given a false expectation must set fail; a neutered one aborts the suite.
must_fail() {
  local mf_checks=$checks mf_prior=$fail
  fail=0
  "$@" >/dev/null 2>&1
  if [[ "$fail" -ne 1 ]]; then printf '[FATAL] INSTRUMENT BROKEN: %s did not fail on a false expectation\n' "$1"; exit 1; fi
  fail=$mf_prior
  checks=$mf_checks
}

mk() { printf '%s' "$2" > "$TMP/$1.json"; }

REC_NOOP='{"address":"cloudflare_record.lb_staging","change":{"actions":["no-op"]}}'
REC_CREATE='{"address":"cloudflare_record.lb_staging","change":{"actions":["create"],"after":{"name":"lb-staging","type":"A","proxied":true,"content":"203.0.113.10"}}}'
MON='{"address":"cloudflare_load_balancer_monitor.lb_staging","change":{"actions":["create"],"after":{"path":"/health"}}}'
POOL='{"address":"cloudflare_load_balancer_pool.lb_staging","change":{"actions":["create"]}}'
LB='{"address":"cloudflare_load_balancer.lb_staging","change":{"actions":["create"],"after":{"name":"lb-staging.soleur.ai"}}}'
WEB1='{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}}'
WEB2='{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}}'
# The GA fixtures are trimmed from `terraform show -json` of cloudflare-lb.tf itself (Terraform 1.10.5, provider
# 4.52.7): a fresh create carries every cross-reference in after_unknown, never as a value.
A_MON='cloudflare_load_balancer_monitor.web[0]'
A_POOL='cloudflare_load_balancer_pool.web_1[0]'
A_LB='cloudflare_load_balancer.app[0]'
A_POL='cloudflare_notification_policy.web_lb_health[0]'
HTTPS_OK='{"account_id":"66d4f93f7397f196544e9fe84c3557c2","allow_insecure":false,"consecutive_down":2,"consecutive_up":1,"description":"d","expected_body":null,"expected_codes":"200","follow_redirects":null,"header":[{"header":"Host","values":["app.soleur.ai"]}],"interval":60,"method":"GET","path":"/health","port":443,"probe_zone":null,"retries":2,"timeout":5,"type":"https"}'
GA_LB='{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["create"],"before":null,"after":{"adaptive_routing":[],"country_pools":[],"description":"d","enabled":true,"location_strategy":[],"name":"app.soleur.ai","pop_pools":[],"proxied":true,"random_steering":[],"region_pools":[],"rules":[],"session_affinity":"none","session_affinity_attributes":[],"session_affinity_ttl":null,"steering_policy":"off","ttl":null,"zone_id":"951ce525552201ec6c696b24251abed7"},"after_unknown":{"adaptive_routing":[],"country_pools":[],"created_on":true,"default_pool_ids":true,"fallback_pool_id":true,"id":true,"location_strategy":[],"modified_on":true,"pop_pools":[],"random_steering":[],"region_pools":[],"rules":[],"session_affinity_attributes":[]}}}'
GA_POOL='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["create"],"before":null,"after":{"account_id":"66d4f93f7397f196544e9fe84c3557c2","check_regions":["WEU"],"description":null,"enabled":true,"latitude":0,"load_shedding":[],"longitude":0,"minimum_origins":1,"name":"web-1","notification_email":null,"origin_steering":[{"policy":"random"}],"origins":[{"address":"203.0.113.10","enabled":true,"header":[],"name":"web-1","virtual_network_id":"","weight":1},{"address":"203.0.113.20","enabled":true,"header":[],"name":"web-2","virtual_network_id":"","weight":0}]},"after_unknown":{"check_regions":[false],"created_on":true,"id":true,"load_shedding":[],"modified_on":true,"monitor":true,"origin_steering":[{}],"origins":[{"header":[]},{"header":[]}]}}}'
GA_MON="{\"address\":\"${A_MON}\",\"change\":{\"actions\":[\"create\"],\"before\":null,\"after\":${HTTPS_OK},\"after_unknown\":{\"created_on\":true,\"header\":[{\"values\":[false]}],\"id\":true,\"modified_on\":true}}}"
# .configuration of the same plan, trimmed to what the grader reads (a configuration address carries no index).
ga_ref() { printf '{"references":["%s[0].id","%s[0]","%s"]}' "$1" "$1" "$1"; }
GA_CFG="$(printf '{"root_module":{"resources":[{"address":"%s","provider_config_key":"cloudflare","count_expression":{"references":["var.cf_load_balancing_enabled"]},"expressions":{"account_id":{"references":["var.cf_account_id"]}}},{"address":"%s","provider_config_key":"cloudflare","count_expression":{"references":["var.cf_load_balancing_enabled"]},"expressions":{"account_id":{"references":["var.cf_account_id"]},"monitor":%s}},{"address":"%s","provider_config_key":"cloudflare","count_expression":{"references":["var.cf_load_balancing_enabled"]},"expressions":{"zone_id":{"references":["var.cf_zone_id"]},"default_pool_ids":%s,"fallback_pool_id":%s}}]}}' \
  "${A_MON%\[0\]}" "${A_POOL%\[0\]}" "$(ga_ref "${A_MON%\[0\]}")" "${A_LB%\[0\]}" "$(ga_ref "${A_POOL%\[0\]}")" "$(ga_ref "${A_POOL%\[0\]}")")"

# --- record arm ---
mk r1 "{\"resource_changes\":[${REC_CREATE}]}"
run cf_lb_gate_record "$TMP/r1.json"; ok "record: single pinned create passes" $? 0
mk r1b '{"resource_changes":[{"address":"cloudflare_record.lb_staging","change":{"actions":["create"],"after":{"name":"app","type":"A","proxied":true,"content":"203.0.113.66"}}}]}'
run cf_lb_gate_record "$TMP/r1b.json"; ok "record: prod-hostname rename refused" $? 1
mk r1c '{"resource_changes":[{"address":"cloudflare_record.lb_staging","change":{"actions":["create"],"after":{"name":"lb-staging","type":"CNAME","proxied":true,"content":"x.example"}}}]}'
run cf_lb_gate_record "$TMP/r1c.json"; ok "record: non-A type refused" $? 1
mk r1d '{"resource_changes":[{"address":"cloudflare_record.lb_staging","change":{"actions":["create"],"after":{"name":"lb-staging","type":"A","proxied":false,"content":"203.0.113.10"}}}]}'
run cf_lb_gate_record "$TMP/r1d.json"; ok "record: unproxied refused" $? 1
mk r2 "{\"resource_changes\":[${REC_CREATE},{\"address\":\"cloudflare_record.other\",\"change\":{\"actions\":[\"create\"]}}]}"
run cf_lb_gate_record "$TMP/r2.json"; ok "record: extra create refused" $? 1
mk r3 '{"resource_changes":[{"address":"cloudflare_record.lb_staging","change":{"actions":["delete"]}}]}'
run cf_lb_gate_record "$TMP/r3.json"; ok "record: delete refused" $? 1
mk r4 "{\"resource_changes\":[${REC_NOOP}]}"
run cf_lb_gate_record "$TMP/r4.json"; ok "record: converged no-op re-dispatch passes" $? 0
mk r5 '{"resource_changes":[]}'
run cf_lb_gate_record "$TMP/r5.json"; ok "record: empty plan refused" $? 1
mk r6 "{\"resource_changes\":[${REC_NOOP},{\"address\":\"data.hcloud_server.web_1\",\"mode\":\"data\",\"change\":{\"actions\":[\"read\"]}}]}"
run cf_lb_gate_record "$TMP/r6.json"; ok "record: deferred data read tolerated" $? 0
mk r7 "{\"resource_changes\":[${REC_NOOP},{\"address\":\"x.y\",\"change\":{\"actions\":[\"forget\"]}}]}"
run cf_lb_gate_record "$TMP/r7.json"; ok "record: forget verb refused" $? 1

# --- overlay arm ---
mk o1 "{\"resource_changes\":[${REC_NOOP},${MON},${POOL},${LB}]}"
run cf_lb_gate_overlay "$TMP/o1.json"; ok "overlay: LB3 creates + converged record + hostname pass" $? 0
mk o2 "{\"resource_changes\":[${REC_NOOP},{\"address\":\"cloudflare_load_balancer.lb_staging\",\"change\":{\"actions\":[\"create\"],\"after\":{\"name\":\"app.soleur.ai\"}}}]}"
run cf_lb_gate_overlay "$TMP/o2.json"; ok "overlay: app.soleur.ai name refused" $? 1
mk o3 "{\"resource_changes\":[${REC_NOOP},${LB},{\"address\":\"hcloud_server.web\",\"change\":{\"actions\":[\"delete\"]}}]}"
run cf_lb_gate_overlay "$TMP/o3.json"; ok "overlay: destructive change refused" $? 1
mk o4 "{\"resource_changes\":[${REC_NOOP},${LB},{\"address\":\"hcloud_volume.x\",\"change\":{\"actions\":[\"create\"]}}]}"
run cf_lb_gate_overlay "$TMP/o4.json"; ok "overlay: out-of-scope create refused" $? 1
mk o5 "{\"resource_changes\":[${MON},${POOL},${LB}]}"
run cf_lb_gate_overlay "$TMP/o5.json"; ok "overlay: absent record (record arm skipped) refused" $? 1
mk o6 "{\"resource_changes\":[${REC_CREATE},${MON},${POOL},${LB}]}"
run cf_lb_gate_overlay "$TMP/o6.json"; ok "overlay: record create in overlay arm refused (sequencing)" $? 1
mk o7 "{\"resource_changes\":[${REC_NOOP},${LB},{\"address\":\"cloudflare_record.app\",\"change\":{\"actions\":[\"forget\"]}}]}"
run cf_lb_gate_overlay "$TMP/o7.json"; ok "overlay: forget verb refused" $? 1
mk o8 "{\"resource_changes\":[${REC_NOOP},${LB},{\"address\":\"hcloud_server.web[\\\"web-1\\\"]\",\"change\":{\"actions\":[]}}]}"
run cf_lb_gate_overlay "$TMP/o8.json"; ok "overlay: empty-actions entry refused" $? 1
mk o9 "{\"resource_changes\":[${REC_NOOP},${LB},{\"address\":\"x.y\",\"change\":{\"actions\":[\"import\"]}}]}"
run cf_lb_gate_overlay "$TMP/o9.json"; ok "overlay: import verb refused" $? 1

# --- teardown arm ---
mk t1 '{"resource_changes":[{"address":"cloudflare_record.lb_staging","change":{"actions":["delete"]}},{"address":"cloudflare_load_balancer_monitor.lb_staging","change":{"actions":["delete"]}},{"address":"cloudflare_load_balancer_pool.lb_staging","change":{"actions":["delete"]}},{"address":"cloudflare_load_balancer.lb_staging","change":{"actions":["delete"]}}]}'
run cf_lb_gate_teardown "$TMP/t1.json"; ok "teardown: all-four deletes pass" $? 0
mk t2 '{"resource_changes":[{"address":"hcloud_server.web","change":{"actions":["delete"]}}]}'
run cf_lb_gate_teardown "$TMP/t2.json"; ok "teardown: prod delete refused" $? 1
mk t3 '{"resource_changes":[]}'
run cf_lb_gate_teardown "$TMP/t3.json"; ok "teardown: empty (idempotent) passes" $? 0
mk t4 '{"resource_changes":[{"address":"data.hcloud_server.web_1","mode":"data","change":{"actions":["read"]}},{"address":"cloudflare_record.lb_staging","change":{"actions":["delete"]}}]}'
run cf_lb_gate_teardown "$TMP/t4.json"; ok "teardown: deferred data read tolerated" $? 0
mk t5 '{"resource_changes":[{"address":"cloudflare_record.lb_staging","change":{"actions":["create"]}}]}'
run cf_lb_gate_teardown "$TMP/t5.json"; ok "teardown: create refused" $? 1

# --- ga arm ---
# Every row is ONE jq edit of a plan that passes, and asserts the MESSAGE, so a refusal for another reason is red.
# A row whose edit changes nothing is red too (the mutation must land).
GA_BASE="$TMP/ga-base.json"   # fresh create: monitor + pool + LB
GA_PART="$TMP/ga-part.json"   # partial-apply re-dispatch: monitor and pool landed, the LB create did not
GA_PUPD="$TMP/ga-pupd.json"   # the same, after web-2 came back on a new address: the pool plans an update
printf '{"configuration":%s,"resource_changes":[%s,%s,%s,%s,%s]}' "$GA_CFG" "$WEB1" "$WEB2" "$GA_MON" "$GA_POOL" "$GA_LB" > "$GA_BASE"
GA_JQ='def M: .resource_changes[] | select(.address | startswith("cloudflare_load_balancer_monitor."));
def P: .resource_changes[] | select(.address | startswith("cloudflare_load_balancer_pool."));
def L: .resource_changes[] | select(.address | startswith("cloudflare_load_balancer.app[0]"));
def H2: .resource_changes[] | select(.address | startswith("hcloud_server.web[\"web-2"));
def O1: (P).change.after.origins[0]; def O2: (P).change.after.origins[1];
def add($e): .resource_changes += [$e];
def CM: .configuration.root_module.resources[0]; def CP: .configuration.root_module.resources[1]; def CL: .configuration.root_module.resources[2];
'
jq "$GA_JQ"'(M).change |= (.actions=["no-op"] | .after.id="aa11" | .before=.after | .after_unknown={})
  | (P).change |= (.actions=["no-op"] | .after.id="bb22" | .after.monitor="aa11" | .before=.after | .after_unknown={})
  | (L).change |= (.after.default_pool_ids=["bb22"] | .after.fallback_pool_id="bb22" | .after_unknown={"id":true,"default_pool_ids":[false]})' "$GA_BASE" > "$GA_PART"
jq "$GA_JQ"'(H2).change.after.ipv4_address="203.0.113.99" | (P).change.actions=["update"] | O2.address="203.0.113.99"' "$GA_PART" > "$GA_PUPD"
# jq_edit <plan> <edit> <out>: one jq writes the edited plan and proves the edit landed. rc 9 = it changed nothing (the
# compare is by value, so key order and number spelling cannot pass for an edit); any other non-zero = the edit failed.
jq_edit() {
  [[ "$2" == "." ]] || set -- "$1" ". as \$was | ($2) | if . == \$was then (\"\" | halt_error(9)) else . end" "$3"
  jq "$GA_JQ$2" "$1" > "$3"
}
ga_row() { # <label> <base> <jq edit, or . for the base itself> <want rc> <output must contain>
  local f="$TMP/ga-row.json" out rc=0 landed=0
  jq_edit "$2" "$3" "$f" 2>"$TMP/ga-row.err" || landed=$?
  if [[ "$landed" -eq 9 ]]; then ok "ga: $1 (the fixture edit did not land)" 1 0; return; fi
  if [[ "$landed" -ne 0 ]]; then cat "$TMP/ga-row.err"; ok "ga: $1 (the fixture edit failed)" 1 0; return; fi
  out="$(cf_lb_gate_ga "$f" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$4" && "$out" == *"$5"* ]]; then ok "ga: $1" 0 0; else echo "  rc=$rc out=$out"; ok "ga: $1 (want rc $4 and '$5')" 1 0; fi
}
G_PASS="cf-lb-overlay gate[ga-overlay]:"
G_SET="outside the GA create set"
G_ONE="exactly 1 entry"
G_N2="exactly 2 origins"
G_BIND="name-to-IP binding"
G_W="weights are not {web-1:1, web-2:0}"
# ga_row self-test: a refused plan under a must-pass row, a passing plan under a must-refuse row, the right verdict
# with the wrong message, and an edit that does not land must each set fail.
st_checks=$checks
st_prior=$fail
for st in 1 2 3 4; do
  fail=0
  case "$st" in
    1) ga_row "self-test $st EXPECTED FAIL" "$GA_BASE" 'O2.weight=1' 0 "" ;;
    2) ga_row "self-test $st EXPECTED FAIL" "$GA_BASE" . 1 "" ;;
    3) ga_row "self-test $st EXPECTED FAIL" "$GA_BASE" 'O2.weight=1' 1 "no such message" ;;
    4) ga_row "self-test $st EXPECTED FAIL" "$GA_BASE" 'O2.weight=0' 0 "" ;;
  esac >/dev/null
  if [[ "$fail" -ne 1 ]]; then printf '[FATAL] INSTRUMENT BROKEN: ga_row self-test %s did not fail\n' "$st"; exit 1; fi
done
fail=$st_prior
checks=$st_checks
# must-pass shapes
ga_row "fresh create passes (trio creates, unknown ids)" "$GA_BASE" . 0 "$G_PASS 3 create(s)"
ga_row "origins listed web-2 first pass" "$GA_BASE" '(P).change.after.origins |= reverse' 0 "$G_PASS"
ga_row "a no-op monitor that stores follow_redirects=false passes (the provider's read value)" "$GA_PART" '(M).change.after.follow_redirects=false' 0 "$G_PASS"
ga_row "default_pool_ids unknown per element passes" "$GA_BASE" '(L).change |= (.after.default_pool_ids=[null] | .after_unknown.default_pool_ids=[true])' 0 "$G_PASS"
ga_row "a deferred data read is not a change" "$GA_BASE" 'add({address:"data.hcloud_server.x",mode:"data",change:{actions:["read"]}})' 0 "$G_PASS"
ga_row "partial apply: LB create beside a drained no-op pool passes" "$GA_PART" . 0 "$G_PASS 1 create(s)"
ga_row "partial apply: pool and LB creates beside a no-op monitor pass" "$GA_BASE" '(M).change |= (.actions=["no-op"] | .after.id="aa11" | .after_unknown={}) | (P).change |= (.after.monitor="aa11" | del(.after_unknown.monitor))' 0 "$G_PASS 2 create(s)"
ga_row "partial apply: LB create beside a drained pool update (web-2 new IP) passes" "$GA_PUPD" . 0 "$G_PASS"
ga_row "partial apply: LB create beside a pool update that drains web-2 1 -> 0 passes" "$GA_PART" '(P).change |= (.actions=["update"] | .before.origins[1].weight=1)' 0 "$G_PASS"
# the change set
ga_row "record delete refused" "$GA_BASE" 'add({address:"cloudflare_record.app",change:{actions:["delete"]}})' 1 "$G_SET"
ga_row "forget verb refused" "$GA_BASE" 'add({address:"doppler_secret.x",change:{actions:["forget"]}})' 1 "$G_SET"
ga_row "empty-actions entry refused" "$GA_BASE" '(H2).change.actions=[]' 1 "ABORT"
ga_row "an entry with no address that is a change refused" "$GA_BASE" 'add({change:{actions:["create"]}})' 1 "$G_SET"
ga_row "pool replace verb refused" "$GA_BASE" '(P).change.actions=["delete","create"]' 1 "$G_SET"
ga_row "monitor update beside the creates refused" "$GA_PART" '(M).change.actions=["update"]' 1 "$G_SET"
ga_row "LB update refused" "$GA_PART" '(L).change.actions=["update"]' 1 "$G_SET"
ga_row "pool and monitor creates beside an existing LB refused" "$GA_BASE" '(L).change.actions=["no-op"]' 1 "the LB is not a create"
ga_row "a host change refused" "$GA_BASE" '(H2).change.actions=["update"]' 1 "$G_SET"
ga_row "drained pool update without an LB create refused" "$GA_PUPD" '(L).change.actions=["no-op"]' 1 "$G_SET"
ga_row "empty plan refused" "$GA_BASE" '.resource_changes=[]' 1 "zero GA creates"
ga_row "an all-no-op plan refused" "$GA_PART" '(L).change.actions=["no-op"]' 1 "zero GA creates"
ga_row "policy create refused (the drain arm creates it)" "$GA_BASE" 'add({address:"cloudflare_notification_policy.web_lb_health[0]",change:{actions:["create"],after:{}}})' 1 "$G_SET"
# addresses: one entry each, at exactly [0]
ga_row "unindexed pool create refused" "$GA_BASE" '(P).address |= sub("\\[0\\]$";"")' 1 "$G_SET"
ga_row "unindexed monitor create refused" "$GA_BASE" '(M).address |= sub("\\[0\\]$";"")' 1 "$G_SET"
ga_row "unindexed LB create refused" "$GA_BASE" '(L).address |= sub("\\[0\\]$";"")' 1 "$G_SET"
ga_row "unindexed no-op pool refused" "$GA_PART" '(P).address |= sub("\\[0\\]$";"")' 1 "$G_ONE"
ga_row "a second pool create at [1] refused" "$GA_BASE" 'add((P) | .address="cloudflare_load_balancer_pool.web_1[1]")' 1 "$G_SET"
ga_row "a second pool no-op at [1] refused" "$GA_PART" 'add((P) | .address="cloudflare_load_balancer_pool.web_1[1]")' 1 "$G_ONE"
for ga_e in '.change.importing={id:"x"}' '.previous_address="a.b"' '.deposed="abc"'; do
  ga_row "a no-op server entry with ${ga_e%%=*} refused (its address binds the origins)" "$GA_BASE" "(H2)${ga_e}" 1 "state move, import or deposed"
  ga_row "a no-op record with ${ga_e%%=*} refused" "$GA_BASE" "add({address:\"cloudflare_record.app\",change:{actions:[\"no-op\"]}} | ${ga_e})" 1 "state move, import or deposed marker (cloudflare_record.app)"
done
ga_row "a foreign no-op pool refused" "$GA_BASE" 'add({address:"cloudflare_load_balancer_pool.other",change:{actions:["no-op"],after:{}}})' 1 "$G_ONE"
ga_row "no pool entry at all refused" "$GA_PART" 'del(P)' 1 "$G_ONE"
ga_row "no monitor entry at all refused" "$GA_PART" 'del(M)' 1 "$G_ONE"
ga_row "no LB entry refused" "$GA_BASE" 'del(L)' 1 "$G_ONE"
ga_row "a read-verb pool refused" "$GA_PART" '(P).change.actions=["read"]' 1 "neither a create nor a plain no-op"
ga_row "an importing no-op pool refused" "$GA_PART" '(P).change.importing={id:"x"}' 1 "state move, import or deposed"
ga_row "a deposed no-op pool refused" "$GA_PART" '(P).deposed="abc"' 1 "state move, import or deposed"
ga_row "a moved no-op pool refused" "$GA_PART" '(P).previous_address="cloudflare_load_balancer_pool.old"' 1 "state move, import or deposed"
ga_row "an importing pool update refused" "$GA_PUPD" '(P).change.importing={id:"x"}' 1 "state move, import or deposed"
ga_row "a moved no-op monitor refused" "$GA_PART" '(M).previous_address="cloudflare_load_balancer_monitor.old"' 1 "state move, import or deposed"
ga_row "an importing LB create refused" "$GA_PART" '(L).change.importing={id:"x"}' 1 "state move, import or deposed"
# hosts
ga_row "missing web-1 server entry (origins unverifiable) refused" "$GA_BASE" 'del(.resource_changes[0])' 1 "cannot read both web hosts"
ga_row "missing web-2 server entry refused" "$GA_BASE" 'del(H2)' 1 "cannot read both web hosts"
ga_row "both hosts at one address refused" "$GA_BASE" '(H2).change.after.ipv4_address="203.0.113.10" | O2.address="203.0.113.10"' 1 "share one address"
# the pool
for ga_shape in "$GA_BASE" "$GA_PART" "$GA_PUPD"; do
  ga_s="$(basename "$ga_shape" .json)"
  ga_row "$ga_s: a third origin at a pinned IP refused" "$ga_shape" '(P).change.after.origins += [O1 | .name="extra"]' 1 "$G_N2"
  ga_row "$ga_s: web-2 at weight 1 refused" "$ga_shape" 'O2.weight=1' 1 "$G_W"
  ga_row "$ga_s: names swapped across the two IPs refused" "$ga_shape" 'O1.address as $a | O1.address=O2.address | O2.address=$a' 1 "$G_BIND"
  ga_row "$ga_s: pool enabled=false refused" "$ga_shape" '(P).change.after.enabled=false' 1 "pool enabled is false"
  ga_row "$ga_s: session affinity cookie refused" "$ga_shape" '(L).change.after.session_affinity="cookie"' 1 "session_affinity"
  ga_row "$ga_s: monitor allow_insecure refused" "$ga_shape" '(M).change.after.allow_insecure=true' 1 "monitor after="
done
ga_row "single origin refused" "$GA_BASE" '(P).change.after.origins |= .[0:1]' 1 "$G_N2"
ga_row "origins that are not objects refused (jq error)" "$GA_BASE" '(P).change.after.origins=["a","b"]' 1 "could not be graded"
ga_row "zero origins refused" "$GA_BASE" '(P).change.after.origins=[]' 1 "$G_N2"
ga_row "absent origins refused" "$GA_BASE" 'del((P).change.after.origins)' 1 "$G_N2"
ga_row "non-array origins refused" "$GA_BASE" '(P).change.after.origins="xx"' 1 "$G_N2"
ga_row "repointed origin refused" "$GA_BASE" 'O1.address="6.6.6.6"' 1 "$G_BIND"
ga_row "duplicate IP (web-2 at web-1's address) refused" "$GA_BASE" 'O2.address=O1.address' 1 "$G_BIND"
ga_row "renamed origin refused" "$GA_BASE" 'O2.name="standby"' 1 "$G_BIND"
ga_row "web-1 at weight 0 refused" "$GA_BASE" 'O1.weight=0' 1 "$G_W"
ga_row "web-1 at weight 0.5 refused" "$GA_BASE" 'O1.weight=0.5' 1 "$G_W"
ga_row "string weight refused" "$GA_BASE" 'O2.weight="0"' 1 "$G_W"
ga_row "absent web-2 weight refused" "$GA_BASE" 'del(O2.weight)' 1 "$G_W"
ga_row "boolean enabled:false origin refused" "$GA_BASE" 'O2.enabled=false' 1 "origin(s) with enabled=false"
ga_row "string \"false\" origin enabled refused" "$GA_BASE" 'O1.enabled="false"' 1 "origin(s) with enabled=false"
ga_row "string \"false\" pool enabled refused" "$GA_BASE" '(P).change.after.enabled="false"' 1 "pool enabled is false"
# the monitor
ga_row "http monitor refused" "$GA_BASE" '(M).change.after |= (.type="http" | .port=80)' 1 "monitor after="
ga_row "monitor without the Host header refused" "$GA_BASE" '(M).change.after.header=[]' 1 "monitor after="
ga_row "a different path refused" "$GA_PART" '(M).change.after.path="/"' 1 "monitor after="
# the wiring: pool -> monitor, LB -> pool (default and fallback)
ga_row "pool monitor explicit null refused" "$GA_BASE" 'del((P).change.after_unknown.monitor) | (P).change.after.monitor=null' 1 "pool monitor: absent or null"
ga_row "pool monitor absent and not unknown refused" "$GA_BASE" 'del((P).change.after_unknown.monitor)' 1 "pool monitor: absent or null"
ga_row "pool monitor literal id while the monitor is a create refused" "$GA_BASE" 'del((P).change.after_unknown.monitor) | (P).change.after.monitor="ffff"' 1 "pool monitor: a known id"
ga_row "pool monitor foreign id refused" "$GA_PART" '(P).change.after.monitor="ffff"' 1 "pool monitor: not the plan-resolved id"
ga_row "pool monitor unknown while the monitor exists refused" "$GA_PART" '(P).change.after_unknown.monitor=true' 1 "pool monitor: unknown"
ga_row "default_pool_ids literal id while the pool is a create refused" "$GA_BASE" '(L).change |= (.after.default_pool_ids=["ffff"] | del(.after_unknown.default_pool_ids))' 1 "default_pool_ids: a known id"
ga_row "default_pool_ids absent and not unknown refused" "$GA_BASE" 'del((L).change.after_unknown.default_pool_ids)' 1 "default_pool_ids: absent or null"
ga_row "default_pool_ids foreign id refused" "$GA_PART" '(L).change.after.default_pool_ids=["ffff"]' 1 "default_pool_ids: not the plan-resolved id"
ga_row "default_pool_ids with a second id refused" "$GA_PART" '(L).change.after.default_pool_ids += ["ffff"]' 1 "default_pool_ids: not the plan-resolved id"
ga_row "default_pool_ids with a second unknown id refused" "$GA_BASE" '(L).change |= (.after.default_pool_ids=[null,null] | .after_unknown.default_pool_ids=[true,true])' 1 "default_pool_ids: "
ga_row "default_pool_ids with one literal beside one unknown id refused" "$GA_BASE" '(L).change |= (.after.default_pool_ids=["ffff",null] | .after_unknown.default_pool_ids=[false,true])' 1 "default_pool_ids: a known id"
ga_row "default_pool_ids empty refused" "$GA_PART" '(L).change.after.default_pool_ids=[]' 1 "default_pool_ids: not the plan-resolved id"
ga_row "default_pool_ids unknown while the pool exists refused" "$GA_PART" '(L).change.after_unknown.default_pool_ids=true' 1 "default_pool_ids: unknown"
ga_row "fallback_pool_id literal id while the pool is a create refused" "$GA_BASE" '(L).change |= (.after.fallback_pool_id="ffff" | del(.after_unknown.fallback_pool_id))' 1 "fallback_pool_id: a known id"
ga_row "fallback_pool_id absent and not unknown refused" "$GA_BASE" 'del((L).change.after_unknown.fallback_pool_id)' 1 "fallback_pool_id: absent or null"
ga_row "fallback_pool_id foreign id refused" "$GA_PART" '(L).change.after.fallback_pool_id="ffff"' 1 "fallback_pool_id: not the plan-resolved id"
ga_row "an existing pool with no id refused" "$GA_PART" '(P).change |= (del(.after.id) | del(.before.id))' 1 "default_pool_ids: the target has no id"
for ga_k in country_pools pop_pools region_pools rules; do
  ga_row "LB $ga_k routing around the pool refused" "$GA_BASE" "(L).change.after.${ga_k}=[{\"x\":1}]" 1 "routes outside the pool ($ga_k)"
  ga_row "LB $ga_k unknown refused" "$GA_BASE" "(L).change.after_unknown.${ga_k}=true" 1 "routes outside the pool ($ga_k)"
done
# the LB
ga_row "wrong LB hostname refused" "$GA_BASE" '(L).change.after.name="evil.soleur.ai"' 1 "is not {name:app.soleur.ai"
ga_row "disabled LB refused" "$GA_BASE" '(L).change.after.enabled=false' 1 "is not {name:app.soleur.ai"
ga_row "unproxied LB refused" "$GA_BASE" '(L).change.after.proxied=false' 1 "is not {name:app.soleur.ai"
ga_row "string \"false\" LB enabled refused" "$GA_BASE" '(L).change.after.enabled="false"' 1 "is not {name:app.soleur.ai"
ga_row "absent session_affinity refused (the create must state none)" "$GA_BASE" 'del((L).change.after.session_affinity)' 1 "session_affinity"
# CLOSED: one row per shape measured to pass before the after-states were closed (#12983 review), plus the constants
ga_row "origin without an enabled key refused" "$GA_BASE" 'del(O2.enabled)' 1 "an origin carries more than"
ga_row "origin Host header refused" "$GA_BASE" 'O1.header=[{"header":"Host","values":["x"]}]' 1 "an origin carries more than"
ga_row "origin virtual_network_id refused" "$GA_BASE" 'O1.virtual_network_id="v"' 1 "an origin carries more than"
ga_row "origin_steering hash refused" "$GA_BASE" '(P).change.after.origin_steering=[{"policy":"hash"}]' 1 "pool is not the reviewed shape: origin_steering="
ga_row "load_shedding refused" "$GA_BASE" '(P).change.after.load_shedding=[{"default_percent":100,"default_policy":"random"}]' 1 "pool is not the reviewed shape: load_shedding="
ga_row "minimum_origins 2 refused" "$GA_BASE" '(P).change.after.minimum_origins=2' 1 "pool is not the reviewed shape: minimum_origins="
ga_row "a second check region refused (1 bought)" "$GA_BASE" '(P).change.after.check_regions=["EEU","WEU"]' 1 "pool is not the reviewed shape: check_regions="
ga_row "pool name refused" "$GA_BASE" '(P).change.after.name="other"' 1 "pool is not the reviewed shape: name="
ga_row "pool of another account refused" "$GA_BASE" '(P).change.after.account_id="4d5ba6f096b2686fbdd404167dd4e125"' 1 "pool is not the reviewed shape: account_id="
ga_row "pool without an enabled key refused" "$GA_BASE" 'del((P).change.after.enabled)' 1 "pool is not the reviewed shape: enabled=null"
ga_row "monitor of another account refused" "$GA_BASE" '(M).change.after.account_id="4d5ba6f096b2686fbdd404167dd4e125"' 1 "monitor is not the reviewed shape: account_id="
ga_row "monitor interval refused" "$GA_BASE" '(M).change.after.interval=5' 1 "monitor is not the reviewed shape: interval="
ga_row "monitor expected_body refused" "$GA_BASE" '(M).change.after.expected_body="x"' 1 "monitor is not the reviewed shape: expected_body="
ga_row "monitor follow_redirects refused" "$GA_PART" '(M).change.after.follow_redirects=true' 1 "monitor is not the reviewed shape: follow_redirects="
ga_row "monitor create with allow_insecure absent refused" "$GA_BASE" 'del((M).change.after.allow_insecure)' 1 "monitor is not the reviewed shape: allow_insecure=null"
ga_row "LB of another zone refused" "$GA_BASE" '(L).change.after.zone_id="ffffffffffffffffffffffffffffffff"' 1 "load balancer is not the reviewed shape: zone_id="
ga_row "LB steering refused" "$GA_BASE" '(L).change.after.steering_policy="dynamic_latency"' 1 "load balancer is not the reviewed shape: steering_policy="
ga_row "LB adaptive_routing refused" "$GA_BASE" '(L).change.after.adaptive_routing=[{"failover_across_pools":true}]' 1 "load balancer is not the reviewed shape: adaptive_routing="
ga_row "absent LB enabled refused" "$GA_BASE" 'del((L).change.after.enabled)' 1 "is not {name:app.soleur.ai"
ga_row "absent LB proxied refused" "$GA_BASE" 'del((L).change.after.proxied)' 1 "is not {name:app.soleur.ai"
# UNKNOWN: only computed ids, times and references to a create may stay open
ga_row "unknown pool enabled refused" "$GA_BASE" '(P).change |= (del(.after.enabled) | .after_unknown.enabled=true)' 1 "pool leaves enabled unknown"
ga_row "unknown origin weight refused" "$GA_BASE" '(P).change.after_unknown.origins[1].weight=true' 1 "pool leaves origins.1.weight unknown"
ga_row "unknown monitor allow_insecure refused" "$GA_BASE" '(M).change |= (del(.after.allow_insecure) | .after_unknown.allow_insecure=true)' 1 "monitor leaves allow_insecure unknown"
ga_row "unknown LB zone refused" "$GA_BASE" '(L).change.after_unknown.zone_id=true' 1 "load balancer leaves zone_id unknown"
ga_row "an unknown id on a no-op pool refused" "$GA_PART" '(P).change.after_unknown.id=true' 1 "pool leaves id unknown"
# CONFIG
ga_row "no configuration at all refused" "$GA_BASE" 'del(.configuration)' 1 "configuration holds 0 blocks"
ga_row "a provider alias refused" "$GA_BASE" '(CP).provider_config_key="cloudflare.old"' 1 'uses provider "cloudflare.old"'
ga_row "a provisioner refused" "$GA_BASE" '(CL).provisioners=[{"type":"local-exec"}]' 1 "carries a provisioner"
ga_row "a different count refused" "$GA_BASE" '(CM).count_expression={"constant_value":1}' 1 "is not counted on cf_load_balancing_enabled alone"
ga_row "for_each beside the count refused" "$GA_BASE" '(CM).for_each_expression={}' 1 "is not counted on cf_load_balancing_enabled alone"
for ga_c in "CM account_id" "CP account_id" "CP monitor" "CL zone_id" "CL default_pool_ids" "CL fallback_pool_id"; do
  ga_row "configuration ${ga_c} from elsewhere refused" "$GA_BASE" "(${ga_c% *}).expressions.${ga_c#* }.references += [\"data.x.y\"]" 1 ".${ga_c#* } is not the reviewed reference"
done
ga_row "a constant in place of a reference refused" "$GA_BASE" '(CL).expressions.fallback_pool_id={constant_value:"ffff"}' 1 ".fallback_pool_id is not the reviewed reference"
ga_row "a missing reference refused" "$GA_BASE" 'del((CP).expressions.monitor)' 1 ".monitor is not the reviewed reference"
# HCL: the text ga-overlay plans from
ga_hcl_row() { # <label> <old> <new> <want rc> <needle>; one edit of cloudflare-lb.tf in its own directory
  local d="$TMP/ga-hcl" out rc=0
  rm -rf "$d"; mkdir "$d"
  if ! python3 -c 'import sys; s=open(sys.argv[1]).read(); assert s.count(sys.argv[2])==1; open(sys.argv[4],"w").write(s.replace(sys.argv[2],sys.argv[3]))' "$GA_TF" "$2" "$3" "$d/cloudflare-lb.tf" 2>/dev/null || cmp -s "$GA_TF" "$d/cloudflare-lb.tf"; then ok "ga hcl: $1 (the edit did not land)" 1 0; return; fi
  [[ -z "${6:-}" ]] || : > "$d/$6"
  out="$(cf_lb_gate_ga "$GA_BASE" "$d/cloudflare-lb.tf" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$4" && "$out" == *"$5"* ]]; then ok "ga hcl: $1" 0 0; else echo "  rc=$rc out=$out"; ok "ga hcl: $1 (want rc $4 and '$5')" 1 0; fi
}
GA_TF="$HERE/../../apps/web-platform/infra/cloudflare-lb.tf"
GA_DPI='  default_pool_ids = [cloudflare_load_balancer_pool.web_1[0].id]'
G_HCL="is not the reviewed text"
ga_hcl_row "an added comment inside the LB block passes" "$GA_DPI" "  # a note
$GA_DPI # trailing" 0 "$G_PASS"
ga_hcl_row "a foreign literal beside the pool id refused" "$GA_DPI" '  default_pool_ids = [cloudflare_load_balancer_pool.web_1[0].id, "17b5962d775c646f3f9725cbc7a53df4"]' 1 "$G_HCL"
ga_hcl_row "an added LB attribute refused" "$GA_DPI" "$GA_DPI
  ttl = 30" 1 "$G_HCL"
ga_hcl_row "the LB block renamed away refused" 'resource "cloudflare_load_balancer" "app" {' 'resource "cloudflare_load_balancer" "app2" {' 1 "$G_HCL"
ga_hcl_row "a computed pool monitor refused" '  monitor = cloudflare_load_balancer_monitor.web[0].id' '  monitor = split(",", "ffff,${cloudflare_load_balancer_monitor.web[0].id}")[0]' 1 "the pool's monitor line"
G_DECOY="holds a block comment or a heredoc"
GA_LBH='resource "cloudflare_load_balancer" "app" {'
ga_hcl_row "the reviewed block inside a block comment refused" "$GA_LBH" "/*
$GA_LBH" 1 "$G_DECOY"
ga_hcl_row "the reviewed block inside a heredoc refused" "$GA_LBH" "locals { x = <<E
$GA_LBH" 1 "$G_DECOY"
must_fail ga_hcl_row "self-test" "$GA_DPI" "$GA_DPI # x" 1 "no such message"
for ga_f in override.tf lb_override.tf x.tf.json; do
  ga_hcl_row "$ga_f beside the file refused" "$GA_DPI" "$GA_DPI # x" 1 "could override the load balancer" "$ga_f"
done
out="$(cf_lb_gate_ga "$GA_BASE" "$TMP/absent.tf" 2>&1)"; rc=$?
if [[ "$rc" -eq 1 && "$out" == *"cannot read"* ]]; then ok "ga hcl: an unreadable file refused" 0 0; else echo "  rc=$rc $out"; ok "ga hcl: an unreadable file refused" 1 0; fi
ga_row "null after on the LB refused" "$GA_BASE" '(L).change.after=null' 1 "::error::"
# one-index rows for the other graders (the pair of each is that arm's first passing row)
A_MON1="${A_MON%\[0\]}"; A_POL1="${A_POL%\[0\]}"; A_LB1="${A_LB%\[0\]}"; A_POOL1="${A_POOL%\[0\]}"
declare -A IDX_GOOD=()   # grader + mode + whole plan -> its passing pair was graded and passed
idx_row() { # <label> <grader> <mode or ""> <passing plan json> <from address> <to address> <message>
  local out rc=0 f="$TMP/idx-row.json" g="$TMP/idx-good.json"
  printf '%s' "$4" > "$g"
  if ! jq --arg a "$5" --arg b "$6" '. as $was | (.resource_changes[] | select(.address == $a)).address = $b
    | if . == $was then ("" | halt_error(9)) else . end' "$g" > "$f"; then ok "$1 (the address edit did not land)" 1 0; return; fi
  if [[ -z "${IDX_GOOD["$2 $3 $4"]:-}" ]]; then
    if ! "$2" "$g" ${3:+"$3"} >/dev/null 2>&1; then ok "$1 (its passing pair does not pass)" 1 0; return; fi
    IDX_GOOD["$2 $3 $4"]=1
  fi
  out="$("$2" "$f" ${3:+"$3"} 2>&1)" || rc=$?
  if [[ "$rc" -eq 1 && "$out" == *"$7"* ]]; then ok "$1" 0 0; else echo "  rc=$rc out=$out"; ok "$1 (want '$7')" 1 0; fi
}

# --- ga-monitor-fix arm ---
MON_UPD='{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["update"],"after":{"type":"http","port":80,"path":"/health","expected_codes":"200"}}}'
mk mu1 "{\"resource_changes\":[${MON_UPD}]}"
run cf_lb_gate_ga_monitor_update "$TMP/mu1.json"; ok "monitor-fix: pinned http/:80 update passes" $? 0
mk mu2 '{"resource_changes":[{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["update"],"after":{"type":"https","port":443,"path":"/health","expected_codes":"200"}}}]}'
run cf_lb_gate_ga_monitor_update "$TMP/mu2.json"; ok "monitor-fix: https/:443 retained refused" $? 1
mk mu3 '{"resource_changes":[]}'
run cf_lb_gate_ga_monitor_update "$TMP/mu3.json"; ok "monitor-fix: empty plan refused" $? 1
mk mu4 "{\"resource_changes\":[${MON_UPD},{\"address\":\"cloudflare_load_balancer_pool.web_1[0]\",\"change\":{\"actions\":[\"update\"]}}]}"
run cf_lb_gate_ga_monitor_update "$TMP/mu4.json"; ok "monitor-fix: second member smuggled beside refused" $? 1
mk mu5 '{"resource_changes":[{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["delete","create"]}}]}'
run cf_lb_gate_ga_monitor_update "$TMP/mu5.json"; ok "monitor-fix: delete+create (replace) refused" $? 1
mk mu6 '{"resource_changes":[{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["update"],"after":{"type":"http","port":443,"path":"/health","expected_codes":"200"}}}]}'
run cf_lb_gate_ga_monitor_update "$TMP/mu6.json"; ok "monitor-fix: right type wrong port refused" $? 1
mk mu7 "{\"resource_changes\":[${MON_UPD},{\"address\":\"data.hcloud_server.web_1\",\"mode\":\"data\",\"change\":{\"actions\":[\"read\"]}}]}"
run cf_lb_gate_ga_monitor_update "$TMP/mu7.json"; ok "monitor-fix: deferred data read tolerated" $? 0
mk mu8 '{"resource_changes":[{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["update"],"after":{"type":"http","port":80,"path":"/healthz","expected_codes":"200"}}}]}'
run cf_lb_gate_ga_monitor_update "$TMP/mu8.json"; ok "monitor-fix: wrong path refused" $? 1
mk mu9 '{"resource_changes":[{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["update"],"after":{"type":"http","port":80,"path":"/health","expected_codes":"2xx"}}}]}'
run cf_lb_gate_ga_monitor_update "$TMP/mu9.json"; ok "monitor-fix: expected_codes drift refused" $? 1

# --- ga-monitor-https arm (ADR-321 R7) ---
mon_https() { printf '{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["update"],"after":%s}}' "$1"; }
mk mh1 "{\"resource_changes\":[$(mon_https "$HTTPS_OK")]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh1.json"; ok "monitor-https: pinned https/:443 validate-cert Host=app.soleur.ai update passes" $? 0
mk mh2 "{\"resource_changes\":[$(mon_https '{"type":"http","port":80,"path":"/health","expected_codes":"200","allow_insecure":false,"header":[{"header":"Host","values":["app.soleur.ai"]}]}')]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh2.json"; ok "monitor-https: http/:80 refused" $? 1
mk mh3 "{\"resource_changes\":[$(mon_https '{"type":"https","port":443,"path":"/health","expected_codes":"200","allow_insecure":true,"header":[{"header":"Host","values":["app.soleur.ai"]}]}')]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh3.json"; ok "monitor-https: allow_insecure=true (no cert validation) refused" $? 1
mk mh4 "{\"resource_changes\":[$(mon_https '{"type":"https","port":443,"path":"/health","expected_codes":"200"}')]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh4.json"; ok "monitor-https: missing Host header refused" $? 1
mk mh5 "{\"resource_changes\":[$(mon_https '{"type":"https","port":443,"path":"/health","expected_codes":"200","allow_insecure":false,"header":[{"header":"Host","values":["evil.example"]}]}')]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh5.json"; ok "monitor-https: Host other than app.soleur.ai refused" $? 1
mk mh6 "{\"resource_changes\":[$(mon_https '{"type":"https","port":8443,"path":"/health","expected_codes":"200","allow_insecure":false,"header":[{"header":"Host","values":["app.soleur.ai"]}]}')]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh6.json"; ok "monitor-https: right type wrong port refused" $? 1
mk mh7 "{\"resource_changes\":[$(mon_https '{"type":"https","port":443,"path":"/health","expected_codes":"200","allow_insecure":false,"header":[{"header":"Host","values":["app.soleur.ai"]},{"header":"X-Extra","values":["1"]}]}')]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh7.json"; ok "monitor-https: extra header beside Host refused" $? 1
mk mh8 '{"resource_changes":[{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["delete","create"]}}]}'
run cf_lb_gate_ga_monitor_https "$TMP/mh8.json"; ok "monitor-https: delete+create (replace) refused" $? 1
mk mh9 "{\"resource_changes\":[$(mon_https "$HTTPS_OK"),{\"address\":\"cloudflare_load_balancer_pool.web_1[0]\",\"change\":{\"actions\":[\"update\"]}}]}"
run cf_lb_gate_ga_monitor_https "$TMP/mh9.json"; ok "monitor-https: second member smuggled beside refused" $? 1
mk mh10 '{"resource_changes":[]}'
run cf_lb_gate_ga_monitor_https "$TMP/mh10.json"; ok "monitor-https: empty plan refused" $? 1
# The http/:80 grader stays the rollback lever and must refuse the https shape (and the reverse).
run cf_lb_gate_ga_monitor_update "$TMP/mh1.json"; ok "monitor-fix (rollback grader): the https shape is refused" $? 1
run cf_lb_gate_ga_monitor_https "$TMP/mu1.json"; ok "monitor-https: the http/:80 rollback shape is refused" $? 1
run cf_lb_gate_ga_monitor_update "$TMP/nonexistent.json"; ok "monitor-fix: unreadable plan refused" $? 1

# --- ga-pool-update arm ---
# The REAL first-dispatch plan shape is {pool=update, lb=update, policy=create} —
# the notification policy is a NEW resource, so its first plan emits ["create"]
# and the gate must admit it (pool/LB stay update-only).
# The pool entries carry before.id so the repoint pin can resolve the web_1
# pool's identity ("0123abcd" — the same literal GA_LB_UPD's pool references use).
POOL_DRAIN='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}}'
POOL_SERVE='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}'
POOL_NOOP='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["no-op"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}}'
GA_LB_UPD='{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["update"],"after":{"name":"app.soleur.ai","enabled":true,"proxied":true,"session_affinity":"none","steering_policy":"off","default_pool_ids":["0123abcd"],"fallback_pool_id":"0123abcd"}}}'
POLICY_CREATE='{"address":"cloudflare_notification_policy.web_lb_health[0]","change":{"actions":["create"],"after":{"enabled":true,"alert_type":"load_balancing_health_alert"}}}'
POLICY_UPD='{"address":"cloudflare_notification_policy.web_lb_health[0]","change":{"actions":["update"],"after":{"enabled":true,"alert_type":"load_balancing_health_alert"}}}'
mk pu1 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu1.json" drain; ok "pool-update: drain {pool=update,lb=update,policy=create} first-dispatch passes" $? 0
mk pu1b "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},${POLICY_UPD}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu1b.json" drain; ok "pool-update: update-verb policy also admitted" $? 0
mk pu2 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_SERVE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu2.json" drain; ok "pool-update: drain-mode web-2 weight=1 (smuggled flip) refused" $? 1
mk pu3 "{\"resource_changes\":[${WEB1},${POOL_DRAIN}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu3.json" drain; ok "pool-update: web-2 IP unresolvable refused" $? 1
mk pu4 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"6.6.6.6","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu4.json" drain; ok "pool-update: repointed web-1 origin refused" $? 1
mk pu5 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},{\"address\":\"cloudflare_record.app\",\"change\":{\"actions\":[\"update\"]}}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu5.json" drain; ok "pool-update: out-of-set address (record.app) refused" $? 1
mk pu6 '{"resource_changes":[]}'
run cf_lb_gate_ga_pool_update "$TMP/pu6.json" drain; ok "pool-update: empty plan refused" $? 1
mk pu7 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu7.json" bogus; ok "pool-update: invalid mode refused" $? 1
mk pu8 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_SERVE},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu8.json" serve; ok "pool-update: serve-mode 0→1 flip passes (gate chain runs in the job)" $? 0
mk pu9 "{\"resource_changes\":[${WEB1},${WEB2},{\"address\":\"cloudflare_load_balancer_pool.web_1[0]\",\"change\":{\"actions\":[\"create\"],\"after\":{\"origins\":[{\"name\":\"web-1\",\"address\":\"203.0.113.10\",\"weight\":1}]}}}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu9.json" drain; ok "pool-update: create verb on the pool refused" $? 1
mk pu9b "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},${GA_LB}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu9b.json" drain; ok "pool-update: create verb on the LB refused" $? 1
mk pu10 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},{\"address\":\"hcloud_server.web[\\\"web-1\\\"]\",\"change\":{\"actions\":[\"delete\"]}}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu10.json" drain; ok "pool-update: destructive host change refused" $? 1
# Per-IP drain pin: a renamed origin block still resolving web-2's IP is bound by
# the pin regardless of name.
mk pu11 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"standby","address":"203.0.113.20","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu11.json" drain; ok "pool-update: renamed origin at web-2 IP @1 (drain) refused" $? 1
# Duplicate names: a second name=="web-2" @1 must not hide behind the pinned @0.
mk pu12 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu12.json" drain; ok "pool-update: duplicate web-2 origins (@0 hides @1) refused" $? 1
# Origins ⊆ is never enough alone: a pool whose after-state dropped web-1 serves
# nothing at all.
mk pu13 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-2","address":"203.0.113.20","weight":0}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu13.json" drain; ok "pool-update: dropped web-1 (no serving member) refused" $? 1
mk pu14 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[]}}}]}'
out=$(cf_lb_gate_ga_pool_update "$TMP/pu14.json" drain 2>&1); rc=$?; ok "pool-update: empty origins list refused" $rc 1
[[ $rc -eq 1 && "$out" == *"no origins in pool after-state"* ]]; ok "pool-update: empty origins gets the distinct refusal (not a weight verdict)" $? 0
mk pu14b '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu14b.json" drain; ok "pool-update: absent origins key refused" $? 1
# REMNANT-ONLY plans (partial-apply re-dispatch): no pool.web_1 update in the
# graded set is ADMITTED iff the allow-set + attr pins pass on the entries that
# exist — a {policy:create}-only re-dispatch must not wedge into the ungraded
# manual apply. The pool's no-op row carries its id for the repoint pin.
mk pu15 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP},${POLICY_CREATE}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pu15.json" drain 2>&1); rc=$?; ok "pool-update: remnant {policy:create}-only plan admitted" $rc 0
[[ $rc -eq 0 && "$out" == *"no cloudflare_load_balancer_pool.web_1[0] change — grading the remaining change(s) only"* ]]; ok "pool-update: remnant admission prints the distinct degraded-grade notice" $? 0
mk pu15b "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu15b.json" drain; ok "pool-update: remnant {lb=update,policy=create} with pool-id-matching LB admitted" $? 0
# ...but a remnant carrying a drifted LB still refuses — admission grades
# whatever entries exist, it does not skip grading.
mk pu15c "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP},{\"address\":\"cloudflare_load_balancer.app[0]\",\"change\":{\"actions\":[\"update\"],\"after\":{\"enabled\":false}}}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu15c.json" drain; ok "pool-update: remnant {lb.app update enabled:false} refused" $? 1
# An LB naming pool ids when the pool itself is not in the plan AT ALL is
# unprovable — fail closed (no no-op row to read the id off).
mk pu15d "{\"resource_changes\":[${WEB1},${WEB2},${GA_LB_UPD},${POLICY_CREATE}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pu15d.json" drain 2>&1); rc=$?; ok "pool-update: remnant LB pool ids with unresolvable pool identity refused" $rc 1
[[ $rc -eq 1 && "$out" == *"cannot be resolved from the plan's own entries"* ]]; ok "pool-update: unresolvable pool id emits the fail-closed refusal" $? 0
# Serve-mode weight invariant: the drained shape under mode=serve is a refused
# no-flip, not a pass.
mk pu16 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pu16.json" serve; ok "pool-update: serve-mode drained web-2 (no flip) refused" $? 1
# Resource after-state pins refuse EXPLICIT bad values.
mk pu17 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["update"],"after":{"name":"app.soleur.ai","enabled":false}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu17.json" drain; ok "pool-update: lb.app enabled=false refused" $? 1
mk pu18 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["update"],"after":{"name":"app.soleur.ai","session_affinity":"cookie"}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu18.json" drain; ok "pool-update: lb.app session_affinity!=none refused (ADR-068 b.3)" $? 1
mk pu19 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_notification_policy.web_lb_health[0]","change":{"actions":["create"],"after":{"enabled":false,"alert_type":"load_balancing_health_alert"}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu19.json" drain; ok "pool-update: policy enabled=false refused" $? 1
mk pu20 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"","weight":0}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu20.json" drain; ok "pool-update: empty-address origin refused" $? 1

# --- SYMMETRIC-BY-IP escapes (fix-round 2, all verified green pre-fix) ---
# serve: web-1's IP fully dropped — every origin sits at web-2's IP.
mk pu21 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.20","weight":1},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu21.json" serve; ok "pool-update[serve]: web-1 IP fully dropped refused" $? 1
# serve: a third member shadowing at web-1's IP.
mk pu22 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":1},{"name":"extra","address":"203.0.113.10","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu22.json" serve; ok "pool-update[serve]: third member shadowing web-1 IP refused" $? 1
# drain: web-1 under full weight — the drained shape is {1,0}, not {>0,0}.
mk pu23 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":0.5},{"name":"web-2","address":"203.0.113.20","weight":0}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu23.json" drain; ok "pool-update[drain]: web-1 at weight 0.5 refused" $? 1
# drain: a shadow member at web-1's IP carrying hot weight.
mk pu24 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0},{"name":"extra","address":"203.0.113.10","weight":9}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu24.json" drain; ok "pool-update[drain]: shadow member at web-1 IP @9 refused" $? 1
# serve: name/IP swap — canonical names parked on the wrong hosts' IPs.
mk pu25 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.20","weight":1},{"name":"web-2","address":"203.0.113.10","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu25.json" serve; ok "pool-update[serve]: name/IP swap refused" $? 1
# drain: dup-address shadow member at web-2's IP (two records, same address).
mk pu26 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0},{"name":"shadow","address":"203.0.113.20","weight":0}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu26.json" drain; ok "pool-update[drain]: dup-address shadow member refused" $? 1

# --- pin isolators (each isolates ONE pin from the others) ---
# dup name="web-2" parked at web-1's IP @1: every address is in the allow-set,
# so only the name-dup pin (not the IP pins) can refuse it.
mk pu27 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0},{"name":"web-2","address":"203.0.113.10","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu27.json" drain; ok "pool-update: dup name=web-2 at web-1 IP isolates the name-dup pin" $? 1
# serve with the web-2-IP origin RENAMED: the named-web-2 weight pin is what
# refuses (the IP pins alone would pass the renamed member).
mk pu28 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"standby","address":"203.0.113.20","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu28.json" serve; ok "pool-update[serve]: renamed web-2-IP origin isolates the named-web-2 weight pin" $? 1
# serve with web-1 under 1: isolates the web-1 weight pin.
mk pu29 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":0.5},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu29.json" serve; ok "pool-update[serve]: web-1 weight != 1 isolates the web-1 weight pin" $? 1

# --- repoint pins (lb.app pool identity) ---
mk pu30 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["update"],"after":{"name":"app.soleur.ai","default_pool_ids":["deadbeef00"]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu30.json" drain; ok "pool-update: lb.app default_pool_ids repointed to a foreign pool refused" $? 1
mk pu31 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["update"],"after":{"name":"app.soleur.ai","default_pool_ids":[]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu31.json" drain; ok "pool-update: lb.app default_pool_ids present-empty refused" $? 1
mk pu32 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["update"],"after":{"name":"app.soleur.ai","default_pool_ids":["0123abcd"],"fallback_pool_id":"deadbeef00"}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu32.json" drain; ok "pool-update: lb.app fallback_pool_id repointed refused" $? 1
# coercion: a STRING "false" origin enabled pin must not escape tostring.
mk pu33 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0,"enabled":"false"}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu33.json" drain; ok "pool-update: string \"false\" origin enabled refused (tostring coercion)" $? 1
# alert_type pins on update too, not just create.
mk pu34 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0}]}}},{"address":"cloudflare_notification_policy.web_lb_health[0]","change":{"actions":["update"],"after":{"enabled":true,"alert_type":"ssl_recommendation"}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu34.json" drain; ok "pool-update: policy UPDATE alert_type drift refused" $? 1
# boolean enabled:false must refuse too — `.enabled // true` maps false→true in jq
# (the // operator treats boolean false as empty); the pins use the null-only default.
mk pu35 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":0,"enabled":false}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu35.json" drain; ok "pool-update: boolean enabled:false origin refused (drain)" $? 1
mk pu36 '{"resource_changes":[{"address":"hcloud_server.web[\"web-1\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.10"}}},{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.20"}}},{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["update"],"after":{"origins":[{"name":"web-1","address":"203.0.113.10","weight":1,"enabled":false},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}]}'
run cf_lb_gate_ga_pool_update "$TMP/pu36.json" serve; ok "pool-update: boolean enabled:false web-1 refused (serve w1_ok)" $? 1
# Output-capturing assertions: the pass-message suffix is mode-accurate (the old
# ${mode/drain/...} printed a literal "serve" in serve mode).
mk pc1 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},${GA_LB_UPD},${POLICY_CREATE}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pc1.json" drain 2>/dev/null); rc=$?
[[ $rc -eq 0 && "$out" == *"ga-pool-update:drain"*", web-2 weight=0"* ]]; ok "pool-update: drain pass message carries the weight=0 suffix" $? 0
mk pc2 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_SERVE},${GA_LB_UPD},${POLICY_CREATE}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pc2.json" serve 2>/dev/null); rc=$?
# The "}serve" discriminator is load-bearing: the pre-fix lib expanded
# ${mode/drain/...} into the pass line, printing "...{web-2:<ip>}serve — pass" —
# under it THIS assertion goes red (the old output contains the garble it
# guards against).
[[ $rc -eq 0 && "$out" == *"ga-pool-update:serve"*"pass"* && "$out" != *"web-2 weight=0"* && "$out" != *"}serve"* ]]; ok "pool-update: serve pass message carries NO drain suffix and no }serve garble" $? 0

# --- serve against live {web-1:1, web-2:1} (#12363): the pool is a NO-OP, not a 0->1 update ---
# Once web-2 serves (its weight default is then 1), a re-dispatched serve
# plans the pool as ["no-op"]. The wrapper grades it (normalised to an update in a temp
# copy) on the SAME pins as a 0->1 flip, and refuses every shape it cannot prove. Every
# defect fixture carries POLICY_CREATE so the pre-wrapper lib (which skipped the origins
# pins for a pool-less change set) passed it vacuously: these rows are RED before the
# wrapper exists, not merely green after.
POOL_NOOP_SERVE='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["no-op"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}'
POOL_NOOP_W1ZERO='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["no-op"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":0},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}'
POOL_NOOP_MOVED='{"address":"cloudflare_load_balancer_pool.web_1[0]","previous_address":"cloudflare_load_balancer_pool.old","change":{"actions":["no-op"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}'
POOL_REPLACE='{"address":"cloudflare_load_balancer_pool.web_1[0]","change":{"actions":["delete","create"],"before":{"id":"0123abcd"},"after":{"id":"0123abcd","origins":[{"name":"web-1","address":"203.0.113.10","weight":1},{"name":"web-2","address":"203.0.113.20","weight":1}]}}}'
LB_NOOP='{"address":"cloudflare_load_balancer.app[0]","change":{"actions":["no-op"],"after":{"name":"app.soleur.ai","enabled":true,"proxied":true,"session_affinity":"none","default_pool_ids":["0123abcd"],"fallback_pool_id":"0123abcd"}}}'
POLICY_NOOP='{"address":"cloudflare_notification_policy.web_lb_health[0]","change":{"actions":["no-op"],"after":{"enabled":true,"alert_type":"load_balancing_health_alert"}}}'
mk pn1 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_SERVE},${LB_NOOP},${POLICY_NOOP}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pn1.json" serve 2>&1); rc=$?; ok "pool-update: serve with everything no-op against live {1,1} passes" $rc 0
if [[ $rc -eq 0 && "$out" == *"pool already {web-1:1, web-2:1}"* ]]; then ok "pool-update: serve no-op names the already-{1,1} notice" 0 0; else ok "pool-update: serve no-op names the already-{1,1} notice" 1 0; fi
mk pn2 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_SERVE},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn2.json" serve; ok "pool-update: serve no-op pool + policy create passes" $? 0
mk pn3 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn3.json" serve; ok "pool-update: serve no-op pool at web-2 weight 0 refused (not a serving shape)" $? 1
mk pn4 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_W1ZERO},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn4.json" serve; ok "pool-update: serve no-op pool with web-1 at weight 0 refused (origins pins reach the no-op path)" $? 1
mk pn5 "{\"resource_changes\":[${WEB1},${WEB2},${POLICY_CREATE}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pn5.json" serve 2>&1); rc=$?; ok "pool-update: serve with the pool entry absent refused" $rc 1
if [[ $rc -eq 1 && "$out" == *"pool absent from, or ambiguous in, the plan"* ]]; then ok "pool-update: serve pool-absent refusal carries its own distinct message" 0 0; else ok "pool-update: serve pool-absent refusal carries its own distinct message" 1 0; fi
mk pn6 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_REPLACE},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn6.json" serve; ok "pool-update: serve with a replace verb on the pool refused" $? 1
mk pn7 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn7.json" drain; ok "pool-update: drain with only a no-op pool refused (empty change set; drain unchanged)" $? 1
# pn8/pn9: the normalised copy is written BESIDE the plan file and removed on EVERY path. An rm shim records each
# removal naming the copy (positive control: a wrapper that never builds a copy cannot satisfy "the shim saw exactly one
# removal of a .serve-norm. file"), and the plan's directory must hold only the plan afterwards.
PN_DIR="$TMP/pn-plan-dir"; PN_LOG="$TMP/pn-shim.log"
mkdir -p "$PN_DIR"; cp "$TMP/pn1.json" "$PN_DIR/plan.json"; : > "$PN_LOG"
(
  rm() { printf '%s\n' "$*" >> "$PN_LOG"; command rm "$@"; }
  cf_lb_gate_ga_pool_update "$PN_DIR/plan.json" serve >/dev/null 2>&1
)
if [[ "$(ls -A "$PN_DIR")" == "plan.json" ]]; then ok "pool-update: serve no-op leaves no normalised copy behind" 0 0; else ok "pool-update: serve no-op leaves no normalised copy behind" 1 0; fi
if [[ "$(grep -c '\.serve-norm\.' "$PN_LOG")" -eq 1 ]] && grep -qE -- "^-f ${PN_DIR//./\\.}/plan\.json\.serve-norm\.[0-9]+\$" "$PN_LOG"; then ok "pool-update: serve no-op built and removed exactly one copy, BESIDE the plan file (instrument sees where)" 0 0; else ok "pool-update: serve no-op built and removed exactly one copy, BESIDE the plan file (instrument sees where)" 1 0; fi
cp "$TMP/pn4.json" "$PN_DIR/plan.json"; : > "$PN_LOG"
pn9rc=0
(
  rm() { printf '%s\n' "$*" >> "$PN_LOG"; command rm "$@"; }
  cf_lb_gate_ga_pool_update "$PN_DIR/plan.json" serve >/dev/null 2>&1
) || pn9rc=$?
if [[ "$pn9rc" -eq 1 && "$(grep -c '\.serve-norm\.' "$PN_LOG")" -eq 1 ]]; then ok "pool-update: a REFUSED no-op serve is refused (rc 1) after building its copy (instrument sees it)" 0 0; else ok "pool-update: a REFUSED no-op serve is refused (rc 1) after building its copy (instrument sees it)" 1 0; fi
if [[ "$(ls -A "$PN_DIR")" == "plan.json" ]]; then ok "pool-update: a REFUSED no-op serve still removes its copy (directory holds only the plan)" 0 0; else ok "pool-update: a REFUSED no-op serve still removes its copy (directory holds only the plan)" 1 0; fi
# an existing path (file, then dangling symlink) at the copy's name is refused, not overwritten or followed
cp "$TMP/pn1.json" "$PN_DIR/plan.json"
printf 'planted\n' > "$PN_DIR/plan.json.serve-norm.$$"
pn9brc=0; pn9bout="$(cf_lb_gate_ga_pool_update "$PN_DIR/plan.json" serve 2>&1)" || pn9brc=$?
if [[ "$pn9brc" -eq 1 && "$(cat "$PN_DIR/plan.json.serve-norm.$$")" == "planted" && "$pn9bout" == *"cannot write the normalised plan copy"* ]]; then ok "pool-update: an existing file at the copy's name is refused and left untouched" 0 0; else ok "pool-update: an existing file at the copy's name is refused and left untouched" 1 0; fi
rm -f "$PN_DIR/plan.json.serve-norm.$$"; ln -s "$TMP/pn-nonexistent-target" "$PN_DIR/plan.json.serve-norm.$$"
pn9crc=0; cf_lb_gate_ga_pool_update "$PN_DIR/plan.json" serve >/dev/null 2>&1 || pn9crc=$?
if [[ "$pn9crc" -eq 1 && ! -e "$TMP/pn-nonexistent-target" ]]; then ok "pool-update: a symlink at the copy's name is refused and not followed" 0 0; else ok "pool-update: a symlink at the copy's name is refused and not followed" 1 0; fi
rm -f "$PN_DIR/plan.json.serve-norm.$$"
if [[ "$(id -u)" -ne 0 ]]; then
  chmod a-w "$PN_DIR"
  pn9drc=0; pn9dout="$(cf_lb_gate_ga_pool_update "$PN_DIR/plan.json" serve 2>&1)" || pn9drc=$?
  chmod u+w "$PN_DIR"
  if [[ "$pn9drc" -eq 1 && "$pn9dout" == *"cannot write the normalised plan copy"* && "$(ls -A "$PN_DIR")" == "plan.json" ]]; then ok "pool-update: an unwritable plan directory refuses (fail closed, not approve) and leaves nothing behind" 0 0; else ok "pool-update: an unwritable plan directory refuses (fail closed, not approve) and leaves nothing behind" 1 0; fi
else
  ok "pool-update: an unwritable plan directory refuses (skipped as root: chmod does not bind root; counted so the floor is stable)" 0 0
fi
# The post-replace flow the web-host-replace runbook relies on: web-2 comes back on a NEW address and the pool UPDATE moves the origin
# to it (web-2 server entry no-op at .99). Drain admits it at weight 0 and serve at weight 1; if this ever refuses, the runbook is wrong.
WEB2_NEWIP='{"address":"hcloud_server.web[\"web-2\"]","change":{"actions":["no-op"],"after":{"ipv4_address":"203.0.113.99"}}}'
PN_MOVED_SERVE="${POOL_SERVE//203.0.113.20/203.0.113.99}"
PN_MOVED_DRAIN="${POOL_DRAIN//203.0.113.20/203.0.113.99}"
mk pn16a "{\"resource_changes\":[${WEB1},${WEB2_NEWIP},${PN_MOVED_DRAIN},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn16a.json" drain; ok "pool-update: drain admits a pool update that re-points web-2's origin to its new address (post-replace flow)" $? 0
mk pn16b "{\"resource_changes\":[${WEB1},${WEB2_NEWIP},${PN_MOVED_SERVE},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn16b.json" serve; ok "pool-update: serve admits a pool update that re-points web-2's origin to its new address at weight 1" $? 0
mk pn16c "{\"resource_changes\":[${WEB1},${WEB2},${PN_MOVED_SERVE},${GA_LB_UPD},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn16c.json" serve; ok "pool-update: an origin at an address that is NOT web-2's planned address is refused (the repoint bound still bites)" $? 1
mk pn10 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_MOVED},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn10.json" serve; ok "pool-update: serve no-op pool entry carrying previous_address refused (exact normalisation predicate)" $? 1
# Each term of the plain-no-op predicate is pinned at the SERVING shape {1,1}, where the entry would otherwise be admitted.
PN_MODADDR="${POOL_NOOP_SERVE/"$A_POOL"/module.m.$A_POOL}"
mk pn11 "{\"resource_changes\":[${WEB1},${WEB2},${PN_MODADDR},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn11.json" serve; ok "pool-update: a module-addressed no-op pool at the serving shape refused (exact-address term)" $? 1
PN_IDX="${POOL_NOOP_SERVE/"$A_POOL"/${A_POOL%\[0\]}[1]}"
mk pn11b "{\"resource_changes\":[${WEB1},${WEB2},${PN_IDX},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn11b.json" serve; ok "pool-update: a single no-op pool at index [1] at the serving shape refused (exact-address term, suffix form)" $? 1
PN_SECOND="${POOL_NOOP_SERVE/"$A_POOL"/${A_POOL%\[0\]}[1]}"
mk pn12 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_SERVE},${PN_SECOND},${POLICY_CREATE}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pn12.json" serve 2>&1); rc=$?; ok "pool-update: two pool entries (update plus a no-op at index [1]) refused" $rc 1
if [[ $rc -eq 1 && "$out" == *"web_1[0]: ambiguous,"* ]]; then ok "pool-update: two pool entries get the ambiguous verdict, not the absent one" 0 0; else ok "pool-update: two pool entries get the ambiguous verdict, not the absent one" 1 0; fi
out=$(cf_lb_gate_ga_pool_update "$TMP/pn10.json" serve 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"::error::ga-pool-update gate[serve]: the pool no-op entry carries a state move"* ]]; then ok "pool-update: the unplain-noop arm prints its own ::error:: line" 0 0; else ok "pool-update: the unplain-noop arm prints its own ::error:: line" 1 0; fi
PN_READ="${POOL_NOOP/\[\"no-op\"\]/[\"read\"]}"
mk pn13 "{\"resource_changes\":[${WEB1},${WEB2},${PN_READ},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn13.json" serve; ok "pool-update: a read-verb pool entry refused (the default arm is load-bearing: the graded function drops reads)" $? 1
mk pn13b "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_SERVE},{\"change\":{\"actions\":[\"no-op\"]}},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn13b.json" serve; ok "pool-update: an entry with no address key does not crash the verdict (null-safe) and the plan still grades" $? 0
PN_DEPOSED="$(sed 's/^{"address"/{"deposed":"abc","address"/' <<<"$POOL_NOOP_SERVE")"
out=$(cf_lb_gate_ga_pool_update "$TMP/pn13.json" serve 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"::error::ga-pool-update gate[serve]: the pool entry is neither an update nor a plain no-op"* ]]; then ok "pool-update: the default arm prints its own ::error:: line" 0 0; else ok "pool-update: the default arm prints its own ::error:: line" 1 0; fi
mk pn14 "{\"resource_changes\":[${WEB1},${WEB2},${PN_DEPOSED},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn14.json" serve; ok "pool-update: a deposed no-op pool at the serving shape refused (deposed term)" $? 1
PN_IMPORTING="$(sed 's/"change":{"actions":\["no-op"\]/"change":{"importing":{"id":"x"},"actions":["no-op"]/' <<<"$POOL_NOOP_SERVE")"
mk pn15 "{\"resource_changes\":[${WEB1},${WEB2},${PN_IMPORTING},${POLICY_CREATE}]}"
run cf_lb_gate_ga_pool_update "$TMP/pn15.json" serve; ok "pool-update: an importing no-op pool at the serving shape refused (importing term)" $? 1

# The graded inner function has exactly ONE caller, the public wrapper: anything else calling the inner name would bypass
# the serve normalisation and its pool-absent refusal. Scan the whole tree (minus vendored and archived text), not a subset.
# (Name split so this file does not contain the literal.)
pn_inner="_cf_lb_gate_ga_pool_update""_graded"
pn_root="$(cd "$HERE/../.." && pwd)"
pn_all="$(grep -rlF --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=.next --exclude-dir=knowledge-base --exclude-dir=.worktrees "$pn_inner" "$pn_root" 2>/dev/null || true)"
pn_hits="$(grep -vxF "$LIB" <<<"$pn_all" || true)"
# the scan must have SEEN the lib (positive control: an empty root or a failed grep would otherwise read as "no callers"),
# and the lib must DEFINE the function (anchored on the definition line, not a comment mention)
if [[ -z "$pn_hits" ]] && grep -qxF "$LIB" <<<"$pn_all" && grep -qE "^${pn_inner}\(\) \{" "$LIB"; then
  ok "pool-update: nothing in the tree but the lib mentions the graded inner function (the wrapper is the only chokepoint; the lib still defines it)" 0 0
else
  echo "  inner-function mentions outside the lib: ${pn_hits:-none}"
  ok "pool-update: nothing in the tree but the lib mentions the graded inner function (the wrapper is the only chokepoint; the lib still defines it)" 1 0
fi

# --- pool-update: an LB update leaves the reviewed routing, a bound pool monitor is this plan's monitor (CTO D3) ---
PU_MON='{"address":"cloudflare_load_balancer_monitor.web[0]","change":{"actions":["no-op"],"before":{"id":"aa11"},"after":{"id":"aa11"}}}'
printf '{"resource_changes":[%s,%s,%s,%s,%s,%s]}' "$WEB1" "$WEB2" "$PU_MON" "$POOL_DRAIN" "$GA_LB_UPD" "$POLICY_CREATE" | jq '(.resource_changes[] | select(.address | startswith("cloudflare_load_balancer_pool."))).change.after.monitor="aa11"' > "$TMP/pud3.json"
jq "${GA_JQ}O2.weight=1" "$TMP/pud3.json" > "$TMP/pud3s.json"
pu_row() { # <label> <mode> <jq edit, or .> <want rc> <needle>
  local f="$TMP/pu-row.json" b="$TMP/pud3.json" out rc=0
  [[ "$2" == drain ]] || b="$TMP/pud3s.json"
  if ! jq_edit "$b" "$3" "$f" 2>/dev/null; then ok "pool-update[$2]: $1 (the edit did not land)" 1 0; return; fi
  out="$(cf_lb_gate_ga_pool_update "$f" "$2" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$4" && "$out" == *"$5"* ]]; then ok "pool-update[$2]: $1" 0 0; else echo "  rc=$rc out=$out"; ok "pool-update[$2]: $1 (want rc $4 and '$5')" 1 0; fi
}
PU_BAD="update does not leave the reviewed shape ("
PU_MBAD="pool after.monitor is not this plan's monitor"
must_fail pu_row "self-test" drain . 1 "no such message"
for pu_m in drain serve; do
  for pu_e in 'minimum_origins=2' 'check_regions=["EEU","WEU"]' 'load_shedding=[{"default_percent":100}]' 'origin_steering=[{"policy":"hash"}]' 'name="other"' 'account_id="4d5ba6f096b2686fbdd404167dd4e125"' 'notification_email="x"' \
    'origins[0].header=[{"header":"Host","values":["x"]}]' 'origins[1].header=[{"header":"Host","values":["x"]}]' 'origins[0].virtual_network_id="v"'; do
    pu_row "pool update with ${pu_e%%=*} refused" "$pu_m" "(P).change.after.${pu_e}" 1 "the pool update does not leave the reviewed shape ($(sed -E 's/=.*//; s/\[[01]\]//' <<<"$pu_e"))"
  done
  pu_row "pool update with enabled unknown refused" "$pu_m" '(P).change.after_unknown.enabled=true' 1 "reviewed shape (unknown enabled)"
  pu_row "pool update with an origin weight unknown refused" "$pu_m" '(P).change.after_unknown.origins=[{"weight":true}]' 1 "reviewed shape (unknown origins.0.weight)"
  pu_row "pool update carrying the whole reviewed shape passes" "$pu_m" '(P).change.after += {account_id:"66d4f93f7397f196544e9fe84c3557c2",name:(O1.name),minimum_origins:1,check_regions:["WEU"],latitude:0,longitude:0,load_shedding:[],origin_steering:[{"policy":"random"}],description:"d",created_on:"t",modified_on:"t"}' 0 "3 change(s) within"
  for pu_e in name proxied steering_policy; do
    pu_row "LB update without $pu_e refused" "$pu_m" "del((L).change.after.$pu_e)" 1 "${PU_BAD}$pu_e)"
  done
  pu_row "the reviewed LB update passes" "$pu_m" . 0 "3 change(s) within"
  for pu_e in 'name="x.soleur.ai"|name' 'proxied=false|proxied' 'steering_policy="random"|steering_policy' 'default_pool_ids=["0123abcd","0123abcd"]|default_pool_ids' \
    'country_pools=[{"x":1}]|country_pools' 'pop_pools=[{"x":1}]|pop_pools' 'region_pools=[{"x":1}]|region_pools' 'rules=[{"x":1}]|rules'; do
    pu_row "LB update with ${pu_e%|*} refused" "$pu_m" "(L).change.after.${pu_e%|*}" 1 "${PU_BAD}${pu_e#*|})"
  done
  for pu_e in enabled session_affinity default_pool_ids fallback_pool_id; do
    pu_row "LB update without $pu_e refused" "$pu_m" "del((L).change.after.$pu_e)" 1 "${PU_BAD}$pu_e)"
  done
  pu_row "LB update with unknown rules refused" "$pu_m" '(L).change.after_unknown.rules=true' 1 "${PU_BAD}rules)"
  pu_row "LB update with unknown default_pool_ids refused" "$pu_m" '(L).change |= (del(.after.default_pool_ids) | .after_unknown.default_pool_ids=true)' 1 "${PU_BAD}default_pool_ids)"
  pu_row "a no-op LB with the same drift is left alone (drain must not wedge)" "$pu_m" '(L).change |= (.actions=["no-op"] | .after.steering_policy="random")' 0 "2 change(s) within"
  pu_row "a foreign pool monitor refused" "$pu_m" '(P).change.after.monitor="ffff"' 1 "$PU_MBAD"
  pu_row "an unknown pool monitor refused" "$pu_m" '(P).change |= (del(.after.monitor) | .after_unknown.monitor=true)' 1 "$PU_MBAD (unknown)"
  pu_row "a bound pool monitor with no monitor entry refused" "$pu_m" 'del(M)' 1 "$PU_MBAD"
done
pu_row "a no-op pool on a foreign monitor refused" serve '(P).change |= (.actions=["no-op"] | .after.monitor="ffff")' 1 "$PU_MBAD"

# --- address rows: every GA grader refuses its own passing plan once one address loses the [0] or becomes [1] ---
P_MU="{\"resource_changes\":[${MON_UPD}]}"
P_MH="{\"resource_changes\":[$(mon_https "$HTTPS_OK")]}"
P_PD="{\"resource_changes\":[${WEB1},${WEB2},${POOL_DRAIN},${GA_LB_UPD},${POLICY_CREATE}]}"
P_PS="{\"resource_changes\":[${WEB1},${WEB2},${POOL_SERVE},${GA_LB_UPD},${POLICY_CREATE}]}"
P_PN="{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_SERVE},${LB_NOOP},${POLICY_NOOP}]}"
for ix in "" "[1]"; do
  il="${ix:-unindexed}"
  idx_row "monitor-fix: the monitor at $il refused" cf_lb_gate_ga_monitor_update "" "$P_MU" "$A_MON" "$A_MON1$ix" "not 'update cloudflare_load_balancer_monitor.web[0]'"
  idx_row "monitor-https: the monitor at $il refused" cf_lb_gate_ga_monitor_https "" "$P_MH" "$A_MON" "$A_MON1$ix" "not 'update cloudflare_load_balancer_monitor.web[0]'"
  idx_row "pool-update[drain]: the pool at $il refused" cf_lb_gate_ga_pool_update drain "$P_PD" "$A_POOL" "$A_POOL1$ix" "outside the per-verb allow-set"
  idx_row "pool-update[drain]: the LB at $il refused" cf_lb_gate_ga_pool_update drain "$P_PD" "$A_LB" "$A_LB1$ix" "outside the per-verb allow-set"
  idx_row "pool-update[drain]: the policy at $il refused" cf_lb_gate_ga_pool_update drain "$P_PD" "$A_POL" "$A_POL1$ix" "outside the per-verb allow-set"
  idx_row "pool-update[serve]: a pool update at $il refused" cf_lb_gate_ga_pool_update serve "$P_PS" "$A_POOL" "$A_POOL1$ix" "outside the per-verb allow-set"
  idx_row "pool-update[serve]: a no-op pool at $il refused" cf_lb_gate_ga_pool_update serve "$P_PN" "$A_POOL" "$A_POOL1$ix" "non-exact address"
done
# serve's prefilter stays the BARE prefix on purpose: narrowed to [0] it would not see a second no-op at [1].
mk pn17 "{\"resource_changes\":[${WEB1},${WEB2},${POOL_NOOP_SERVE},${PN_IDX},${LB_NOOP},${POLICY_NOOP}]}"
out=$(cf_lb_gate_ga_pool_update "$TMP/pn17.json" serve 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"web_1[0]: ambiguous,"* ]]; then ok "pool-update[serve]: a no-op at [0] beside a no-op at [1] is ambiguous" 0 0; else echo "  rc=$rc $out"; ok "pool-update[serve]: a no-op at [0] beside a no-op at [1] is ambiguous" 1 0; fi

# --- address parity: what the graders name is what cloudflare-lb.tf plans ---
# addr_parity <lib> <tf> [test-file]: one line per violation. The outside anchor is the `count =` line of each resource
# in cloudflare-lb.tf (counted -> [0], uncounted -> bare), never a list copied here. Comment lines of the lib are not
# graded. ONE bare use is exempt by its exact text: the serve wrapper's contains() prefilter (a prefix, not an address).
# With a third argument the same census runs over the test file, whose bare uses must be on the allow-list below.
REPO_ROOT_LB="$(cd "$HERE/../.." && pwd)"
# account and zone constants: one value here, in the soak and in cf-token-scope.sh's NEW_ZONE_ID (CTO D4; the tunnel
# predelete script that held the zone before was deleted by the #12931 Phase 5 cleanup, #13300)
d4_row() { # <label> <lib value> <file> <sed expression printing the sibling value>
  local v; v="$(sed -nE "$4" "$REPO_ROOT_LB/$3" | sort -u)"
  if [[ "$2" =~ ^[0-9a-f]{32}$ && "$v" == "$2" ]]; then ok "constants: $1" 0 0; else echo "  lib=$2 sibling=$v"; ok "constants: $1" 1 0; fi
}
must_fail d4_row "self-test" "$_CF_LB_ZONE_ID" scripts/followthroughs/ga-lb-pool-soak-6027.sh 's/^SOLEUR_CF_ACCOUNT_ID="([0-9a-f]{32})"$/\1/p'
d4_row "the account equals the soak's" "$_CF_LB_ACCOUNT_ID" scripts/followthroughs/ga-lb-pool-soak-6027.sh 's/^[A-Z_]*(ACCOUNT|ACCT)[A-Z_]*=.?([0-9a-f]{32}).*/\2/p'
d4_row "the zone equals cf-token-scope.sh's NEW_ZONE_ID" "$_CF_LB_ZONE_ID" plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh 's/^NEW_ZONE_ID="([0-9a-f]{32})"$/\1/p'
TF_LB="$REPO_ROOT_LB/apps/web-platform/infra/cloudflare-lb.tf"
addr_parity() {
  python3 - "$@" <<'PY'
import re, sys
lib, tf = open(sys.argv[1]).read(), open(sys.argv[2]).read()
want = {}
for m in re.finditer(r'^resource "(cloudflare_\w+)" "(\w+)" \{\n(.*?)^\}', tf, re.M | re.S):
    body = re.sub(r'(?m)#.*$', '', m.group(3))
    want[f"{m.group(1)}.{m.group(2)}"] = "[0]" if re.search(r'(?m)^  count\s*=', body) else ""
if len(want) != 4:
    print(f"expected 4 resources in {sys.argv[2]}, found {len(want)}")
PREFILTER = 'contains("cloudflare_load_balancer_pool.web_1")'
code = "\n".join(l for l in lib.splitlines() if not re.match(r'\s*#', l))
if code.count(PREFILTER) != 1:
    print(f"the serve prefilter appears {code.count(PREFILTER)} times, want 1")
code = code.replace(PREFILTER, "")
# two more bare uses are not plan addresses: the three .configuration blocks (no index there) and the pinned HCL text.
cfg = re.compile(r'(?:config\(\$cfg; |refs_to\()"cloudflare_\w+\.\w+"')
n_cfg = len(cfg.findall(code))
if n_cfg != 6:
    print(f"the lib names {n_cfg} configuration addresses, want 6")
code = cfg.sub("", code)
for base, idx in want.items():
    uses = [m.group(1) for m in re.finditer(re.escape(base) + r'(?!\w)((?:\[\d+\])?)', code)]
    if not uses:
        print(f"the lib never names {base}{idx}")
    for u in sorted(set(u for u in uses if u != idx)):
        print(f"the lib names {base}{u}, the plan says {base}{idx}")
if len(sys.argv) > 3:
    # non-plan uses this file needs: the jq edits that CREATE a second pool at [1], the prefilter's own text, comments.
    ok_lines = re.compile(r'\.address="cloudflare_[^"]*\[1\]"|contains\("cloudflare_|^\s*#')
    n = 0
    for i, l in enumerate(open(sys.argv[3]).read().splitlines(), 1):
        for base, idx in want.items():
            for m in re.finditer(re.escape(base) + r'(?!\w)((?:\[\d+\])?)', l):
                if m.group(1) == idx: n += 1
                elif not ok_lines.search(l): print(f"test line {i}: {base}{m.group(1)} is not a plan address: {l[:80]}")
    if n < 20: print(f"census saw only {n} plan addresses in the test file")
PY
}
ap="$(addr_parity "$LIB" "$TF_LB" "$HERE/test-cf-lb-overlay-gate.sh" 2>&1)"
if [[ -z "$ap" ]]; then ok "address parity: the lib and this file's fixtures name the addresses cloudflare-lb.tf plans" 0 0; else echo "$ap"; ok "address parity: the lib and this file's fixtures name the addresses cloudflare-lb.tf plans" 1 0; fi
ap_mut() { # <label> <src> <old> <new> <needle> <lib|tf|test>; first occurrence replaced
  local m="$TMP/ap-mut" out
  if ! python3 -c 'import sys; s=open(sys.argv[1]).read(); assert sys.argv[2] in s; open(sys.argv[4],"w").write(s.replace(sys.argv[2],sys.argv[3],int(sys.argv[5])))' "$2" "$3" "$4" "$m" "${7:-1}" 2>/dev/null || cmp -s "$m" "$2"; then ok "address parity mutation: $1 did not land" 1 0; return; fi
  case "$6" in
    lib) out="$(addr_parity "$m" "$TF_LB" 2>&1)" ;;
    tf)  out="$(addr_parity "$LIB" "$m" 2>&1)" ;;
    test) out="$(addr_parity "$LIB" "$TF_LB" "$m" 2>&1)" ;;
  esac
  if [[ "$out" == *"$5"* ]]; then ok "address parity mutation: $1 is caught" 0 0; else echo "  out=$out"; ok "address parity mutation: $1 is caught (want '$5')" 1 0; fi
}
for ap_a in "$A_MON" "$A_POOL" "$A_LB" "$A_POL"; do
  ap_mut "a lib literal back to bare (${ap_a%\[0\]})" "$LIB" "\"$ap_a\\\"" "\"${ap_a%\[0\]}\\\"" "the lib names ${ap_a%\[0\]}, the plan says" lib
done
for ap_t in 'resource "cloudflare_load_balancer_monitor" "web"' 'resource "cloudflare_load_balancer_pool" "web_1"' 'resource "cloudflare_notification_policy" "web_lb_health"' 'resource "cloudflare_load_balancer" "app"'; do
  ap_f="$(python3 -c 'import sys,re; s=open(sys.argv[1]).read(); i=s.index(sys.argv[2]); print(s[i:s.index("count =",i)+7])' "$TF_LB" "$ap_t")"
  ap_mut "count removed from $ap_t" "$TF_LB" "$ap_f" "${ap_f%count =}xcount =" "the lib names" tf
done
ap_mut "the extractor finds no resource" "$TF_LB" 'resource "cloudflare' 'resource "xcloudflare' "expected 4 resources" tf -1
ap_mut "the serve prefilter narrowed to [0]" "$LIB" 'contains("cloudflare_load_balancer_pool.web_1")' 'contains("cloudflare_load_balancer_pool.web_1[0]")' "serve prefilter appears 0 times" lib
ap_mut "a fixture back to bare" "$HERE/test-cf-lb-overlay-gate.sh" "GA_LB='{\"address\":\"${A_LB}\"" "GA_LB='{\"address\":\"${A_LB1}\"" "is not a plan address" test

# --- malformed ---
mk m1 'not json'
run cf_lb_gate_record "$TMP/m1.json"; ok "malformed json refused" $? 1
printf '%s\n%s\n' "$(<"$GA_BASE")" "$(<"$GA_BASE")" > "$TMP/m3.json"
run cf_lb_gate_ga "$TMP/m3.json"; ok "two plan documents in one file refused" $? 1
mk m2 '{"resource_changes":[{"address":"x.y","change":{"actions":42}}]}'
run cf_lb_gate_ga "$TMP/m2.json"; ok "unclassifiable actions refused" $? 1

# --- arm allow-list (#12983): the purchase is 2 endpoints, so the staging arms (a third endpoint) refuse ---
# The arm list is read from the workflow's own dispatch options, so a new arm is refused until it is added on purpose.
ARM_OPTS="$(python3 -c 'import sys,yaml; w=yaml.safe_load(open(sys.argv[1])); print("\n".join((w.get("on") or w.get(True))["workflow_dispatch"]["inputs"]["arm"]["options"]))' "$REPO_ROOT_LB/.github/workflows/cf-lb-overlay.yml")"
arm_n=0
while IFS= read -r arm; do
  arm_n=$((arm_n+1)); arm_rc=0; arm_out="$(cf_lb_gate_arm_allowed "$arm" 2>&1)" || arm_rc=$?
  case "$arm" in
    ga-overlay | ga-monitor-fix | ga-monitor-https | ga-pool-update)
      if [[ "$arm_rc" -eq 0 && "$arm_out" == *"$arm"* ]]; then ok "arm gate: $arm may run" 0 0; else ok "arm gate: $arm may run (rc $arm_rc: $arm_out)" 1 0; fi ;;
    staging-record | staging-overlay | staging-teardown)
      if [[ "$arm_rc" -eq 1 && "$arm_out" == "::error::"*"2 endpoints"*"#12983"*"NOTHING planned or applied." ]]; then ok "arm gate: $arm refuses, naming the purchase" 0 0; else ok "arm gate: $arm refuses, naming the purchase (rc $arm_rc: $arm_out)" 1 0; fi ;;
    *) ok "arm gate: dispatch option '$arm' has no reviewed verdict here" 1 0 ;;
  esac
done <<<"$ARM_OPTS"
if [[ "$arm_n" -eq 7 ]]; then ok "arm gate: all 7 dispatch options were graded" 0 0; else ok "arm gate: graded $arm_n dispatch options, want 7" 1 0; fi
for arm in "" "ga-overlay " "GA-OVERLAY" "ga-overlay2" "bogus" $'ga-overlay\nstaging-record'; do
  arm_rc=0; arm_out="$(cf_lb_gate_arm_allowed "$arm" 2>&1)" || arm_rc=$?
  if [[ "$arm_rc" -eq 1 && "$arm_out" == "::error::"*"not an arm this gate knows"* ]]; then ok "arm gate: $(printf '%q' "$arm") refuses as unknown" 0 0; else ok "arm gate: $(printf '%q' "$arm") refuses as unknown (rc $arm_rc: $arm_out)" 1 0; fi
done
arm_rc=0; (set +u; cf_lb_gate_arm_allowed) >/dev/null 2>&1 || arm_rc=$?
ok "arm gate: no argument at all refuses" "$arm_rc" 1

# --- LB-enabled gate (#12931): every arm refuses while cf_load_balancing_enabled defaults false ---
mkv() { printf '%s\n' "$2" > "$TMP/$1.tf"; }
mkv lv_false 'variable "cf_load_balancing_enabled" {
  description = "x"
  type        = bool
  default     = false
}'
mkv lv_true 'variable "cf_load_balancing_enabled" {
  type    = bool
  default = true # turned on in a reviewed PR
}'
mkv lv_absent 'variable "cf_zone_plan_pro" {
  default = true
}'
mkv lv_other_true 'variable "cf_zone_plan_pro" {
  default = true
}

variable "cf_load_balancing_enabled" {
  # default = true   (a commented-out default is not a default)
  default = false
}'
mkv lv_nonliteral 'variable "cf_load_balancing_enabled" {
  default = var.something
}'
run cf_lb_gate_lb_enabled "$TMP/lv_false.tf"; ok "lb gate: default false refuses" $? 1
lb_out="$(cf_lb_gate_lb_enabled "$TMP/lv_false.tf" 2>&1 || true)"
if [[ "$lb_out" == "::error::"*"gated off"*"Re-land it"*"NOTHING planned or applied." ]]; then ok "lb gate: the refusal is a loud ::error:: naming the gate and the way back (re-land)" 0 0; else ok "lb gate: the refusal is a loud ::error:: naming the gate and the way back (re-land)" 1 0; fi
run cf_lb_gate_lb_enabled "$TMP/lv_true.tf"; ok "lb gate: default true (with a trailing comment) proceeds" $? 0
run cf_lb_gate_lb_enabled "$TMP/lv_absent.tf"; ok "lb gate: variable absent refuses (fail closed)" $? 1
run cf_lb_gate_lb_enabled "$TMP/lv_other_true.tf"; ok "lb gate: another variable's true and a commented true do not unlock it" $? 1
run cf_lb_gate_lb_enabled "$TMP/lv_nonliteral.tf"; ok "lb gate: a non-literal default refuses" $? 1
run cf_lb_gate_lb_enabled "$TMP/does-not-exist.tf"; ok "lb gate: an unreadable variables.tf refuses" $? 1
# The committed variables.tf must parse to a literal (whichever way it is set today), and the
# gate's verdict must agree with that literal — never the "unknown" arm.
REAL_VARS="$REPO_ROOT_LB/apps/web-platform/infra/variables.tf"
real_default="$(awk '/^variable "cf_load_balancing_enabled"[[:space:]]*\{/ {f=1; next} f && /^\}/ {exit} f && /^[[:space:]]*default[[:space:]]*=/ {gsub(/[[:space:]]|default|=/, ""); print; exit}' "$REAL_VARS")"
real_rc=0; cf_lb_gate_lb_enabled "$REAL_VARS" >/dev/null 2>&1 || real_rc=$?
case "$real_default" in
  true)  ok "lb gate: committed variables.tf default=true -> gate proceeds" "$real_rc" 0 ;;
  false) ok "lb gate: committed variables.tf default=false -> gate refuses" "$real_rc" 1 ;;
  *)     ok "lb gate: committed variables.tf carries a literal cf_load_balancing_enabled default (got '${real_default}')" 1 0 ;;
esac
# Workflow wiring, by EXACT EQUALITY against the reviewed literals (#12931 review L1-L4: a
# substring grep plus a `needs:` count let `|| true`, step- or job-level continue-on-error and an
# `always()` arm all pass). lb_wiring_violations prints one line per violation; empty = wired.
#   - KEY ALLOWLISTS, not denylists (CTO R3, #12983): a denylist was measured blind to
#     defaults.run.shell, a workflow BASH_ENV and a checkout `with: ref:`. Workflow top level is exactly
#     its 6 keys, workflow env exactly its 5 names, the gate job only if/runs-on/timeout-minutes/steps,
#     its steps only {uses}, {name, run} and {name, run, env}.
#   - lb_enabled_gate: if == the dispatch literal; exactly three steps (SHA-pinned checkout, the flag
#     gate, the arm gate); each run equals its reviewed literal byte for byte; the arm gate's env is
#     exactly {ARM: "${{ inputs.arm }}"}.
#   - workflow env INFRA_DIR == apps/web-platform/infra (the file the gate reads).
#   - the four GA jobs (CTO D7, #12983): exact job keys and environment, the exact ordered step list with each step's
#     keys and `if`, byte-exact Plan-gate and write runs, and the job time caps. The other steps' bodies are not pinned: an
#     edit of the plan, init or typo-guard run is left to review.
#   - every other job is an arm: if == "github.event_name == 'workflow_dispatch' &&
#     inputs.arm == '<arm>'" for an arm in the dispatch options, each option exactly once (no
#     status function can appear), and needs == lb_enabled_gate exactly.
WF_LB="$REPO_ROOT_LB/.github/workflows/cf-lb-overlay.yml"
# shellcheck disable=SC2016  # the literal, unexpanded workflow text is the assertion
LB_GATE_RUN='set -euo pipefail
# shellcheck source=tests/scripts/lib/cf-lb-overlay-gate.sh
source "${GITHUB_WORKSPACE}/tests/scripts/lib/cf-lb-overlay-gate.sh"
cf_lb_gate_lb_enabled "${INFRA_DIR}/variables.tf"
'
# shellcheck disable=SC2016
LB_ARM_RUN='set -euo pipefail
# shellcheck source=tests/scripts/lib/cf-lb-overlay-gate.sh
source "${GITHUB_WORKSPACE}/tests/scripts/lib/cf-lb-overlay-gate.sh"
cf_lb_gate_arm_allowed "$ARM"
'
# shellcheck disable=SC2016
LB_AUDIT_RUN='set -euo pipefail
bash "${GITHUB_WORKSPACE}/scripts/cf-lb-predispatch-audit-check.sh"
'
# The reviewed run-name literal (the \$ keeps the expression unexpanded).
LB_RUN_NAME="\${{ inputs.arm == 'ga-pool-update' && inputs.mode == 'serve' && format('CF LB overlay ga-pool-update serve {0}', inputs.predispatch_audit) || format('CF LB overlay {0}', inputs.arm) }}"
lb_wiring_violations() { # <workflow-file>; violations in WIRING_OUT; rc 0 even with violations, 3 if unparseable
  wiring_run "$TMP/lbw-check.py" "$1"
}
cat > "$TMP/lbw-check.py" <<'PY'
import os, re, sys
try:
    import yaml
    wf = yaml.load(open(sys.argv[1]), Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
except Exception as e:  # unparseable is a violation, never a pass
    print(f"unparseable workflow: {e}"); sys.exit(3)
out = []
v = out.append
DISPATCH = "github.event_name == 'workflow_dispatch'"
on = wf.get("on", wf.get(True)) or {}
try:
    arms = list(on["workflow_dispatch"]["inputs"]["arm"]["options"])
except Exception:
    arms = []; v("no workflow_dispatch arm options")
def keys(what, got, want):
    got = {"on" if k is True else k for k in got} if isinstance(got, dict) else None
    if got != want:
        v(f"{what} keys are {sorted(got) if got is not None else got!r}, want {sorted(want)}")
keys("workflow", wf, {"name", "run-name", "on", "concurrency", "permissions", "env", "jobs"})
# #13351: the pre-dispatch audit gate reads run titles to refuse a reused audit path, so the serve title carries it.
if wf.get("run-name") != os.environ["LB_RUN_NAME"]:
    v(f"workflow run-name is {wf.get('run-name')!r}")
if wf.get("permissions") != {"contents": "read"}:
    v(f"workflow permissions is {wf.get('permissions')!r}")
env = wf.get("env") or {}
keys("workflow env", env, {"TERRAFORM_VERSION", "TF_VAR_terraform_version", "INFRA_DIR", "REHEARSAL_DIR", "PROBE_LOG"})
if env.get("INFRA_DIR") != "apps/web-platform/infra":
    v(f"workflow env INFRA_DIR is {env.get('INFRA_DIR')!r}, not 'apps/web-platform/infra'")
jobs = wf.get("jobs") or {}
g = jobs.get("lb_enabled_gate")
if not isinstance(g, dict):
    v("no lb_enabled_gate job")
    g = {}
keys("lb_enabled_gate", g, {"if", "runs-on", "timeout-minutes", "steps"})
if g.get("if") != DISPATCH:
    v(f"lb_enabled_gate if is {g.get('if')!r}")
if g.get("runs-on") != "ubuntu-24.04":
    v(f"lb_enabled_gate runs-on is {g.get('runs-on')!r}")
steps = g.get("steps") or []
if len(steps) != 3:
    v(f"lb_enabled_gate has {len(steps)} steps, want 3 (checkout, flag gate, arm gate)")
for i, want in enumerate(({"uses"}, {"name", "run"}, {"name", "run", "env"})):
    st = steps[i] if i < len(steps) and isinstance(steps[i], dict) else {}
    keys(f"lb_enabled_gate step {i}", st, want)
    if i == 0 and not re.fullmatch(r"actions/checkout@[0-9a-f]{40}", str(st.get("uses", ""))):
        v("lb_enabled_gate step 0 is not a SHA-pinned actions/checkout")
    if i == 1 and st.get("run") != os.environ["LB_GATE_RUN"]:
        v(f"lb_enabled_gate gate step run differs from the reviewed literal: {st.get('run')!r}")
    if i == 2 and st.get("run") != os.environ["LB_ARM_RUN"]:
        v(f"lb_enabled_gate arm step run differs from the reviewed literal: {st.get('run')!r}")
    if i == 2 and st.get("env") != {"ARM": "${{ inputs.arm }}"}:
        v(f"lb_enabled_gate arm step env is {st.get('env')!r}")
seen = []
for name, j in jobs.items():
    if name == "lb_enabled_gate":
        continue
    if not isinstance(j, dict):
        v(f"job {name} is not a mapping"); continue
    cond = j.get("if")
    arm = next((a for a in arms if cond == f"{DISPATCH} && inputs.arm == '{a}'"), None)
    if arm is None:
        v(f"job {name} if is not an exact arm literal: {cond!r}")
    else:
        seen.append(arm)
    if j.get("needs") not in ("lb_enabled_gate", ["lb_enabled_gate"]):
        v(f"job {name} needs is {j.get('needs')!r}, not lb_enabled_gate")
CO, TF, CR = "actions/checkout", "hashicorp/setup-terraform", "./.github/actions/infra-credentials"
HEAD = [(CO, "uses", None), (TF, "uses with", None), ("Load infra credentials (tiered)", "name uses with", None)]
CRED = ("Extract backend credentials", "env name run", None)
INIT = ("Terraform init (parent root)", "name run working-directory", None)
WRITE = ("Terraform apply (the graded tfplan)", "env name run working-directory", None)
# #13351 (Guard 4): the pre-dispatch audit gate is the FIRST serve-only step of ga_pool_update, before any credential.
AUDIT = ("Pre-dispatch audit gate (serve only \u2014 fail-closed BEFORE credentials and plan)", "env if name run", "inputs.mode == 'serve'")
def mid(guard, pre, plan, gate, post, head=HEAD):
    return head + [(guard, "env name run", None)] + pre + [
        (plan, "env name run working-directory", None), (gate, "name run working-directory", None), WRITE] + post
CONT = "Post-apply continuity check on app.soleur.ai"
GA = {
  "ga_overlay": ("ga-overlay", "cf_lb_gate_ga", "", mid("Typo-guard", [CRED, INIT], "Terraform plan (GA LB trio only)",
    "Plan gate (exactly the GA trio, zero destructive)", [(CONT, "id name run", None),
     ("Post-create pool-health assertion (BOTH origins healthy)", "env if name run", "success() || (failure() && steps.continuity.outcome == 'failure')")]), 45),
  "ga_monitor_fix": ("ga-monitor-fix", "cf_lb_gate_ga_monitor_update", "", mid("Typo-guard", [CRED, INIT], "Terraform plan (GA monitor only)",
    "Plan gate (exactly the monitor update, pinned after-shape)", [("Post-apply pool-health assertion (the monitor now reports truth)", "env name run", None)]), 20),
  "ga_monitor_https": ("ga-monitor-https", "cf_lb_gate_ga_monitor_https", "", mid("Typo-guard",
    [CRED, ("Pre-gate - both pool origins healthy under the CURRENT probe (fail-closed)", "env name run", None), INIT],
    "Terraform plan (GA monitor only, https shape)", "Plan gate (exactly the monitor update, pinned https after-shape)",
    [("Post-apply pool-health assertion (BOTH origins healthy under https/:443)", "env name run", None)]), 20),
  "ga_pool_update": ("ga-pool-update", "cf_lb_gate_ga_pool_update", ' "${POOL_UPDATE_MODE}"', mid("Typo-guard + mode pin",
    [("\u00a7(c) gate chain (serve mode only \u2014 fail-closed BEFORE plan)", "env if name run", "inputs.mode == 'serve'"),
     ("per-instance soak grader (serve only)", "env if name run", "inputs.mode == 'serve'"),
     ("web-2 health precondition (serve mode only)", "env if name run", "inputs.mode == 'serve'"), CRED, INIT,
     ("relay bind probe (serve only)", "env if name run working-directory", "inputs.mode == 'serve'")],
    "Terraform plan (GA pool + LB + health policy)", "Plan gate (updates confined to the pool/LB/policy set, origins plan-resolved)", [(CONT, "name run", None)],
    head=[HEAD[0], AUDIT] + HEAD[1:]), 35),
}
def step_id(st):
    u = str(st.get("uses", ""))
    return st.get("name") or (u.split("@")[0] if re.fullmatch(r"[\w./-]+@[0-9a-f]{40}", u) else u)
for name, (slug, grader, arg, want, cap) in GA.items():
    j = jobs.get(name)
    if not isinstance(j, dict):
        v(f"no {name} job"); continue
    keys(name, j, {"environment", "if", "needs", "runs-on", "steps", "timeout-minutes"} | ({"permissions"} if name == "ga_pool_update" else set()))
    if name == "ga_pool_update" and j.get("permissions") != {"contents": "read", "issues": "read", "actions": "read"}:
        v(f"{name} permissions is {j.get('permissions')!r}")
    if j.get("timeout-minutes") != cap:
        v(f"{name} timeout-minutes is {j.get('timeout-minutes')!r}, want {cap}")
    if j.get("environment") != "web-platform-infra-apply":
        v(f"{name} environment is {j.get('environment')!r}")
    if j.get("runs-on") != "ubuntu-24.04":
        v(f"{name} runs-on is {j.get('runs-on')!r}")
    sts = [st if isinstance(st, dict) else {} for st in j.get("steps") or []]
    got = [(step_id(st), " ".join(sorted(st)), st.get("if")) for st in sts]
    ids = [st["id"] for st in sts if "id" in st]
    if ids != (["continuity"] if name == "ga_overlay" else []):
        v(f"{name} step ids are {ids!r}")
    if got != want:
        d = [(g, w) for g, w in zip(got + [None] * len(want), want + [None] * len(got)) if g != w][0]
        v(f"{name} steps differ from the reviewed list, first at {d[0]!r}, want {d[1]!r}")
    runs = {
      want[[w[0].startswith("Plan gate") for w in want].index(True)][0]: f"""set -euo pipefail
terraform show -json tfplan > "$RUNNER_TEMP/{slug}-plan.json"
source "${{GITHUB_WORKSPACE}}/tests/scripts/lib/cf-lb-overlay-gate.sh"
{grader} "$RUNNER_TEMP/{slug}-plan.json"{arg} || {{
  terraform show -no-color tfplan | grep -E 'will be|Plan:' | head -30 >&2 || true
  exit 1
}}
# C2 (#12867 J-a, R4): grades the saved plan itself; the contract is tests/scripts/lib/jump-holder-gate.sh's header.
# This step carries no Doppler token, so a key-rotating plan refuses as live-unreadable: rotate through ci-ssh-key.tf's Rotation recipe.
# shellcheck source=tests/scripts/lib/jump-holder-gate.sh
source "${{GITHUB_WORKSPACE}}/tests/scripts/lib/jump-holder-gate.sh"
ci_key_rotation_gate tfplan || exit 1
""",
      WRITE[0]: """set -euo pipefail
# shellcheck source=tests/scripts/lib/tf-redact-random-ids.sh
source "${GITHUB_WORKSPACE}/tests/scripts/lib/tf-redact-random-ids.sh"
# shellcheck source=tests/scripts/lib/jump-holder-gate.sh
source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
# C2: refuses unless tfplan is the exact file ci_key_rotation_gate graded (tests/scripts/lib/jump-holder-gate.sh).
# F8 (#12867 C-a, #13894 review ruling E): refuses deleting the host of the only live tunnel connector; reads nothing unless the plan deletes a bastion or web server.
bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan tfplan || exit 1
ci_key_rotation_bound tfplan || exit 1
doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\
  terraform apply -no-color -input=false -auto-approve tfplan 2>&1 | tf_redact_random_ids
"""}
    for st in sts:
        n = st.get("name")
        if n == AUDIT[0]:
            if st.get("run") != os.environ["LB_AUDIT_RUN"]:
                v(f"{name} step '{n}' run differs from the reviewed literal")
            if st.get("env") != {"GH_TOKEN": "${{ github.token }}", "PREDISPATCH_AUDIT": "${{ inputs.predispatch_audit }}"}:
                v(f"{name} step '{n}' env is {st.get('env')!r}")
        if n in runs:
            if st.get("run") != runs[n]:
                v(f"{name} step '{n}' run differs from the reviewed literal")
            if st.get("working-directory") != "${{ env.INFRA_DIR }}":
                v(f"{name} step '{n}' working-directory is {st.get('working-directory')!r}")
            if n == WRITE[0] and st.get("env") != {"DOPPLER_TOKEN": "${{ secrets.DOPPLER_TOKEN }}"}:
                v(f"{name} step '{n}' env is {st.get('env')!r}")
        # #13626: the four GA arms plan the doppler-provider web root and opt in to doppler-token-tf; the three
        # staging arms (lb-staging root: hcloud + cloudflare only) must not.
        loader_with = {"doppler-token-infra-privileged": "${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}", "doppler-token-legacy": "${{ secrets.DOPPLER_TOKEN }}"}
        if not name.startswith("staging_"):
            loader_with = dict(loader_with, **{"doppler-token-tf": True})
        if "with" in st and st["with"] not in ({"terraform_version": "${{ env.TERRAFORM_VERSION }}", "terraform_wrapper": False},
            loader_with):
            v(f"{name} step '{step_id(st)}' with is {st['with']!r}")
if sorted(seen) != sorted(arms) or len(arms) != 7:
    v(f"arm jobs {sorted(seen)} do not cover the 7 dispatch options {sorted(arms)} exactly once")
print("\n".join(out))
PY
# One interpreter serves the checker and both mutators: it compiles each program once and forks a child per call, so every
# call still runs the whole program on its own files with fresh globals. wiring_run sets WIRING_OUT (the child's stdout)
# and returns its exit code; a lost server or a missing answer is rc 125, never a pass.
cat > "$TMP/wiring-server.py" <<'PY'
import os, sys, traceback
import yaml
code = {}
req = sys.stdin.buffer
while True:
    n = req.readline()
    if not n: break
    argv = [os.fsdecode(req.read(int(req.readline()))) for _ in range(int(n))]
    if argv[1] not in code: code[argv[1]] = compile(open(argv[1]).read(), argv[1], "exec")
    pid = os.fork()
    if pid == 0:
        rc = 1
        try:
            os.dup2(os.open("/dev/null", os.O_RDONLY), 0)
            sys.stdout = open(argv[0], "w")
            sys.argv = argv[1:]
            try:
                exec(code[argv[1]], {"__name__": "__main__"}); rc = 0
            except SystemExit as e:
                rc = e.code if isinstance(e.code, int) else 0 if e.code is None else 1
                if rc == 1 and e.code != 1: print(e.code, file=sys.stderr)
            except BaseException: traceback.print_exc()
            sys.stdout.close()
        finally: os._exit(rc)
    print(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), flush=True)
PY
wiring_run() { # <program> <args...>
  local LC_ALL=C a rc=""
  WIRING_OUT=""
  : > "$TMP/wiring.out"
  { printf '%d\n' $(($#+1)); for a in "$TMP/wiring.out" "$@"; do printf '%d\n%s' "${#a}" "$a"; done; } >&"${WIRING[1]}" || return 125
  read -r rc <&"${WIRING[0]}" || return 125
  WIRING_OUT="$(<"$TMP/wiring.out")"
  return "$rc"
}
coproc WIRING {
  LB_GATE_RUN="$LB_GATE_RUN" LB_ARM_RUN="$LB_ARM_RUN" LB_AUDIT_RUN="$LB_AUDIT_RUN" LB_RUN_NAME="$LB_RUN_NAME" exec python3 "$TMP/wiring-server.py"
}
lb_wiring_violations "$WF_LB"; lbw_rc=$?; lbw="$WIRING_OUT"
if [[ "$lbw_rc" -eq 0 && -z "$lbw" ]]; then
  ok "lb gate: the committed workflow's gate job and all 7 arms match the reviewed wiring literals" 0 0
else
  echo "$lbw"; ok "lb gate: the committed workflow's gate job and all 7 arms match the reviewed wiring literals" 1 0
fi
# Mutation rows: each bypass shape must produce a violation. wf_mut copies the workflow with one
# exact replacement (count must be 1, and the copy must differ).
wf_mut() { # <out> <old> <new>
  wiring_run "$TMP/wf-mut.py" "$WF_LB" "$1" "$2" "$3"
}
cat > "$TMP/wf-mut.py" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
if s.count(old) != 1:
    sys.exit(f"wf_mut: '{old[:60]}' occurs {s.count(old)} times")
open(dst, "w").write(s.replace(old, new))
PY
lb_mut_row() { # <label> <old> <new> <violation-needle>
  local m="$TMP/lbw-mut.yml" out rc
  if ! wf_mut "$m" "$2" "$3" || cmp -s "$m" "$WF_LB"; then ok "lb wiring mutation $1: the mutation did not land" 1 0; return; fi
  lb_wiring_violations "$m"; rc=$?; out="$WIRING_OUT"
  if [[ "$rc" -eq 0 && "$out" == *"$4"* ]]; then ok "lb wiring mutation $1 is caught" 0 0
  else echo "$out"; ok "lb wiring mutation $1 is caught (want '$4')" 1 0; fi
}
# shellcheck disable=SC2016  # literal workflow text
lb_mut_row "L1 masked gate call (|| true)" \
  '          cf_lb_gate_lb_enabled "${INFRA_DIR}/variables.tf"' \
  '          cf_lb_gate_lb_enabled "${INFRA_DIR}/variables.tf" || true' "gate step run differs"
lb_mut_row "L2 step-level continue-on-error" \
  '      - name: Refuse while Load Balancing is gated off (cf_load_balancing_enabled)
' '      - name: Refuse while Load Balancing is gated off (cf_load_balancing_enabled)
        continue-on-error: true
' "lb_enabled_gate step 1 keys are"
lb_mut_row "L3 always() on an arm" \
  "    if: github.event_name == 'workflow_dispatch' && inputs.arm == 'ga-overlay'" \
  "    if: always() && github.event_name == 'workflow_dispatch' && inputs.arm == 'ga-overlay'" "job ga_overlay if is not an exact arm literal"
lb_mut_row "L4 job-level continue-on-error" \
  '  lb_enabled_gate:
    if: github.event_name == '"'workflow_dispatch'"'
' '  lb_enabled_gate:
    if: github.event_name == '"'workflow_dispatch'"'
    continue-on-error: true
' "lb_enabled_gate keys are"
lb_mut_row "L5 an arm drops needs" \
  "    if: github.event_name == 'workflow_dispatch' && inputs.arm == 'ga-pool-update'
    needs: lb_enabled_gate
" "    if: github.event_name == 'workflow_dispatch' && inputs.arm == 'ga-pool-update'
" "job ga_pool_update needs is None"
lb_mut_row "L6 INFRA_DIR re-pointed" \
  '  INFRA_DIR: apps/web-platform/infra
' '  INFRA_DIR: apps/web-platform/infra/lb-staging
' "workflow env INFRA_DIR"
lb_mut_row "L7 an arm OR-ed open" \
  "inputs.arm == 'staging-record'" \
  "inputs.arm == 'staging-record' || always()" "job staging_record if is not an exact arm literal"
# The arm gate (#12983 Guard 2) and the key allowlists. STEP3 is the third step's exact text.
# shellcheck disable=SC2016
STEP3='      - name: Refuse arms the purchase does not cover
        env:
          ARM: ${{ inputs.arm }}
        run: |
          set -euo pipefail
          # shellcheck source=tests/scripts/lib/cf-lb-overlay-gate.sh
          source "${GITHUB_WORKSPACE}/tests/scripts/lib/cf-lb-overlay-gate.sh"
          cf_lb_gate_arm_allowed "$ARM"
'
LB_JOB_HEAD="  lb_enabled_gate:
    if: github.event_name == 'workflow_dispatch'
"
lb_mut_row "L8 the arm step deleted" "$STEP3" "" "lb_enabled_gate has 2 steps, want 3"
# shellcheck disable=SC2016
lb_mut_row "L9 masked arm call (|| true)" '          cf_lb_gate_arm_allowed "$ARM"' '          cf_lb_gate_arm_allowed "$ARM" || true' "arm step run differs"
# shellcheck disable=SC2016
lb_mut_row "L10 ARM set to a constant" '          ARM: ${{ inputs.arm }}
        run: |
          set -euo pipefail
          # shellcheck source=tests/scripts/lib/cf-lb-overlay-gate.sh' '          ARM: ga-overlay
        run: |
          set -euo pipefail
          # shellcheck source=tests/scripts/lib/cf-lb-overlay-gate.sh' "arm step env is"
for lb_k in "if: false" "shell: 'true {0}'" "working-directory: /tmp" "continue-on-error: true"; do
  lb_mut_row "L11 ${lb_k%%:*} on the arm step" '      - name: Refuse arms the purchase does not cover
' "      - name: Refuse arms the purchase does not cover
        ${lb_k}
" "lb_enabled_gate step 2 keys are"
done
lb_mut_row "L12 workflow defaults.run.shell" '
permissions:
  contents: read
' "
defaults:
  run:
    shell: 'true {0}'

permissions:
  contents: read
" "workflow keys are"
lb_mut_row "L13 job defaults.run.shell" "$LB_JOB_HEAD" "${LB_JOB_HEAD}    defaults:
      run:
        shell: 'true {0}'
" "lb_enabled_gate keys are"
lb_mut_row "L14 workflow env BASH_ENV" '  INFRA_DIR: apps/web-platform/infra
' '  INFRA_DIR: apps/web-platform/infra
  BASH_ENV: /tmp/x
' "workflow env keys are"
lb_mut_row "L15 job env" "$LB_JOB_HEAD" "${LB_JOB_HEAD}    env:
      BASH_ENV: /tmp/x
" "lb_enabled_gate keys are"
LB_CO="$(awk '/^  lb_enabled_gate:/{j=1} j && /uses: actions\/checkout@/{print; exit}' "$WF_LB")"
LB_TO="    timeout-minutes: 5
    steps:
$LB_CO
"
lb_mut_row "L16 checkout with another ref" "$LB_TO" "${LB_TO}        with:
          ref: some-branch
" "lb_enabled_gate step 0 keys are"
lb_mut_row "L17 checkout on a tag" "$LB_TO" "    timeout-minutes: 5
    steps:
      - uses: actions/checkout@v4
" "not a SHA-pinned actions/checkout"
lb_mut_row "L18 the flag gate call replaced by true" '          cf_lb_gate_lb_enabled "${INFRA_DIR}/variables.tf"' '          true' "gate step run differs"
cat > "$TMP/ga-job-mut.py" <<'PY'
import re, sys
src, dst, job, expr = sys.argv[1:5]
s = open(src).read()
a = s.index(f"\n  {job}:\n") + 1
nx = re.search(r"\n  \w+:\n", s[a + 3:])
z = a + 3 + nx.start() if nx else len(s)
b = s[a:z]
c = eval(expr)
assert c != b
open(dst, "w").write(s[:a] + c + s[z:])
PY
# D7 rows, per GA job: every old text is taken inside that job's own block, so one row cannot land in a sibling.
ga_job_row() { # <label> <job> <python expression over b, the job's text> <needle>
  local m="$TMP/lbw-ga.yml" out rc
  if ! wiring_run "$TMP/ga-job-mut.py" "$WF_LB" "$m" "$2" "$3"; then ok "ga wiring $2: $1 did not land" 1 0; return; fi
  lb_wiring_violations "$m"; rc=$?; out="$WIRING_OUT"
  if [[ "$rc" -eq 0 && "$out" == *"$4"* ]]; then ok "ga wiring $2: $1 is caught" 0 0; else echo "$out"; ok "ga wiring $2: $1 is caught (want '$4')" 1 0; fi
}
must_fail ga_job_row "self-test" ga_overlay 'b.replace("environment: web-platform-infra-apply", "environment: dev")' "no such message"
for gj in ga_overlay ga_monitor_fix ga_monitor_https ga_pool_update; do
  ga_job_row "the grader call masked" "$gj" 'b.replace("-plan.json\" || {", "-plan.json\" || true || {").replace("MODE}\" || {", "MODE}\" || true || {")' "run differs from the reviewed literal"
  ga_job_row "the gate handler exits 0" "$gj" 're.sub(r"(head -30 >&2 \|\| true\n\s+)exit 1", r"\1exit 0", b)' "run differs from the reviewed literal"
  ga_job_row "the write step uses no saved plan" "$gj" 'b.replace("-auto-approve tfplan", "-auto-approve")' "run differs from the reviewed literal"
  ga_job_row "the C2 rotation gate masked (#12867)" "$gj" 'b.replace("ci_key_rotation_gate tfplan || exit 1", "ci_key_rotation_gate tfplan || true", 1)' "run differs from the reviewed literal"
  ga_job_row "the F8 plan guard masked (#13894 ruling E)" "$gj" 'b.replace("connector-guard-plan tfplan || exit 1", "connector-guard-plan tfplan || true", 1)' "run differs from the reviewed literal"
  ga_job_row "the F8 plan guard dropped (#13894 ruling E)" "$gj" 're.sub(r"\n[^\n]*connector-guard-plan tfplan \|\| exit 1", "", b, count=1)' "run differs from the reviewed literal"
  ga_job_row "the C2 bound masked (#12867 fix round 4)" "$gj" 'b.replace("ci_key_rotation_bound tfplan || exit 1", "ci_key_rotation_bound tfplan || true", 1)' "run differs from the reviewed literal"
  ga_job_row "if: false on the gate" "$gj" 're.sub(r"(      - name: Plan gate[^\n]*\n)", r"\1        if: false\n", b)' "steps differ from the reviewed list"
  ga_job_row "continue-on-error on the gate" "$gj" 're.sub(r"(      - name: Plan gate[^\n]*\n)", r"\1        continue-on-error: true\n", b)' "steps differ from the reviewed list"
  ga_job_row "shell on the write step" "$gj" 'b.replace("(the graded tfplan)\n", "(the graded tfplan)\n        shell: bash\n")' "steps differ from the reviewed list"
  ga_job_row "a step between the gate and the write" "$gj" 'b.replace("      - name: Terraform apply (the graded", "      - name: x\n        run: true\n      - name: Terraform apply (the graded")' "steps differ from the reviewed list"
  ga_job_row "the gate step deleted" "$gj" 're.sub(r"      - name: Plan gate.*?(?=      - name: Terraform apply)", "", b, flags=re.S)' "steps differ from the reviewed list"
  ga_job_row "the gate re-pointed at another directory" "$gj" 're.sub(r"(      - name: Plan gate[^\n]*\n        working-directory: )[^\n]*", r"\1/tmp", b)' "working-directory is '/tmp'"
  ga_job_row "a shorter time cap" "$gj" 're.sub(r"timeout-minutes: \d+", "timeout-minutes: 5", b)' "timeout-minutes is 5"
  ga_job_row "environment removed" "$gj" 'b.replace("    environment: web-platform-infra-apply\n", "")' "environment is None"
  ga_job_row "another environment" "$gj" 'b.replace("environment: web-platform-infra-apply", "environment: dev")' "environment is 'dev'"
  ga_job_row "job defaults" "$gj" 'b.replace("    steps:\n", "    defaults:\n      run:\n        shell: bash\n    steps:\n", 1)' "$gj keys are"
  ga_job_row "job env" "$gj" 'b.replace("    steps:\n", "    env:\n      BASH_ENV: /tmp/x\n    steps:\n", 1)' "$gj keys are"
  ga_job_row "job continue-on-error" "$gj" 'b.replace("    steps:\n", "    continue-on-error: true\n    steps:\n", 1)' "$gj keys are"
  ga_job_row "checkout on a tag" "$gj" 're.sub(r"actions/checkout@[0-9a-f]{40} # v4.3.1", "actions/checkout@v4", b)' "steps differ from the reviewed list"
  ga_job_row "the write step's env extended" "$gj" 're.sub(r"(\(the graded tfplan\)\n.*?secrets.DOPPLER_TOKEN }}\n)", r"\1          BASH_ENV: /tmp/x\n", b, flags=re.S)' "env is {"
done
ga_job_row "the post-create health step deleted" ga_overlay 'b[:b.index("      - name: Post-create pool-health")]' "steps differ from the reviewed list"
ga_job_row "the post-create health step skipped after a red continuity check" ga_overlay "b.replace(\"        if: success() || (failure() && steps.continuity.outcome == 'failure')\\n\", \"\")" "steps differ from the reviewed list"
ga_job_row "the continuity step's id renamed" ga_overlay 'b.replace("id: continuity", "id: cont")' "ga_overlay step ids are ['cont']"
ga_job_row "the soak grader no longer serve-only" ga_pool_update 'b.replace("(serve only)\n        if: inputs.mode == '"'serve'"'\n", "(serve only)\n        if: false\n", 1)' "steps differ from the reviewed list"
# #13351 Guard 4 rows: each removes or weakens one piece of the pre-dispatch audit gate's wiring.
ga_job_row "G4-2: the audit gate if: false" ga_pool_update 'b.replace("fail-closed BEFORE credentials and plan)\n        if: inputs.mode == '"'serve'"'\n", "fail-closed BEFORE credentials and plan)\n        if: false\n", 1)' "steps differ from the reviewed list"
ga_job_row "G4-2: the audit gate moved after the credentials (not first)" ga_pool_update 're.sub(r"(      - name: Pre-dispatch audit gate.*?)(      - uses: hashicorp/setup-terraform.*?)(      - name: Typo-guard)", r"\2\1\3", b, count=1, flags=re.S)' "steps differ from the reviewed list"
ga_job_row "G4-2: the audit gate moved after the plan" ga_pool_update 're.sub(r"(      - name: Pre-dispatch audit gate.*?)(      - uses: hashicorp/setup-terraform.*?)(      - name: Plan gate)", r"\2\1\3", b, count=1, flags=re.S)' "steps differ from the reviewed list"
ga_job_row "G4-2: the audit gate deleted" ga_pool_update 're.sub(r"      - name: Pre-dispatch audit gate.*?(?=      - uses: hashicorp/setup-terraform)", "", b, count=1, flags=re.S)' "steps differ from the reviewed list"
ga_job_row "G4-2: the audit gate masked (|| true)" ga_pool_update 'b.replace("cf-lb-predispatch-audit-check.sh\"\n", "cf-lb-predispatch-audit-check.sh\" || true\n", 1)' "run differs from the reviewed literal"
ga_job_row "G4-2: continue-on-error on the audit gate" ga_pool_update 'b.replace("fail-closed BEFORE credentials and plan)\n", "fail-closed BEFORE credentials and plan)\n        continue-on-error: true\n", 1)' "steps differ from the reviewed list"
# shellcheck disable=SC2016  # literal workflow text
ga_job_row "G4-2: the audit input replaced by a constant" ga_pool_update 'b.replace("PREDISPATCH_AUDIT: ${{ inputs.predispatch_audit }}", "PREDISPATCH_AUDIT: knowledge-base/legal/audits/x.md", 1)' "env is {"
# shellcheck disable=SC2016  # literal workflow text
ga_job_row "G4-2: the gate env pins GITHUB_RUN_ATTEMPT (a re-run would read as attempt 1)" ga_pool_update 'b.replace("PREDISPATCH_AUDIT: ${{ inputs.predispatch_audit }}\n", "PREDISPATCH_AUDIT: ${{ inputs.predispatch_audit }}\n          GITHUB_RUN_ATTEMPT: \"1\"\n", 1)' "env is {"
# shellcheck disable=SC2016  # literal workflow text
ga_job_row "G4-2: the gate token dropped" ga_pool_update 'b.replace("          GH_TOKEN: ${{ github.token }}\n", "", 1)' "env is {"
ga_job_row "job permissions removed" ga_pool_update 're.sub(r"    permissions:\n(      \w+: \w+\n)+", "", b, count=1)' "ga_pool_update keys are"
ga_job_row "job permissions widened (issues: write)" ga_pool_update 'b.replace("      issues: read\n", "      issues: write\n", 1)' "ga_pool_update permissions is"
ga_job_row "job permissions lose actions: read" ga_pool_update 'b.replace("      actions: read\n", "", 1)' "ga_pool_update permissions is"
lb_mut_row "G4 run-name removed" "$(grep '^run-name: ' "$WF_LB")
" "" "workflow keys are"
lb_mut_row "G4 run-name loses the audit path" "format('CF LB overlay ga-pool-update serve {0}', inputs.predispatch_audit)" "format('CF LB overlay ga-pool-update serve {0}', inputs.reason)" "workflow run-name is"
lb_mut_row "G4 workflow permissions widened" '
permissions:
  contents: read
' '
permissions:
  contents: write
' "workflow permissions is"

# The post-create poll and the serve health precondition count DISTINCT origins, so web-1 seen from two PoPs is 1.
# Both filters are read out of the workflow and driven; the fixed-record count is the pair that must differ.
pop_json() { printf '{"result":{"pop_health":{"A":{"origins":%s},"B":{"origins":%s}}}}' "$1" "$1"; }
PH2='[{"203.0.113.10":{"healthy":true}},{"203.0.113.20":{"healthy":true}}]'; PH1='[{"203.0.113.10":{"healthy":true}}]'
wf_run() { python3 -c 'import sys,yaml; print([s["run"] for s in yaml.safe_load(open(sys.argv[1]))["jobs"][sys.argv[2]]["steps"] if s.get("name","").startswith(sys.argv[3])][0])' "$WF_LB" "$1" "$2"; }
ph_filter="$(wf_run ga_overlay "Post-create pool-health" | sed -nE "s/^ *ORIGINS=.*jq -r '([^']*)'.*/\1/p")"
# shellcheck disable=SC2016
ph_serve="$(wf_run ga_pool_update "web-2 health precondition" | grep -oE 'jq -r "\(\[\.result\.pop_health.* end\)"')"
ph_row() { # <label> <want> <got>
  if [[ -n "$3" && "$3" == "$2" ]]; then ok "pool health: $1" 0 0; else echo "  got '$3' want '$2'"; ok "pool health: $1" 1 0; fi
}
must_fail ph_row "self-test" 1 2
ph_row "post-create counts 2 for two origins in two PoPs" 2 "$(pop_json "$PH2" | jq -r "${ph_filter:-.}")"
ph_row "post-create counts 1 for one origin in two PoPs" 1 "$(pop_json "$PH1" | jq -r "${ph_filter:-.}")"
ph_row "serve counts 2 for two origins in two PoPs" "n=2 h=true" "$(pop_json "$PH2" | bash -c "${ph_serve:-false}")"
ph_row "serve counts 1 for one origin in two PoPs" "n=1 h=true" "$(pop_json "$PH1" | bash -c "${ph_serve:-false}")"
ph_row "serve counts 0 for no origin" "n=0 h=empty" "$(pop_json "[]" | bash -c "${ph_serve:-false}")"
ph_row "serve shows an unhealthy origin" "n=2 h=false,true" "$(pop_json "${PH2/true/false}" | bash -c "${ph_serve:-false}")"
# The post-create step and the serve precondition themselves, under fakes. `doppler` refuses any argv but the modelled
# prefix and then RUNS the script it was given, with the account id and a synthetic token in its environment; `curl`
# refuses any URL but the two modelled ones, a token in argv, or another stdin, and answers pools.N / health.N (the last
# one repeats). So a wrong config, account, pool name, URL or a bearer in argv is a refusal, recorded in `bad`.
PC="$TMP/pc"; mkdir "$PC"
PC_ACCT="$_CF_LB_ACCOUNT_ID"; PC_TOK="tok-synthetic"
cat > "$PC/doppler" <<'SHIM'
#!/bin/bash
[[ ! -e "$PC/doppler-down" ]] || exit 1
[[ -z "${PC_BOUND:-}" || "$(<"/proc/$PPID/comm")" == timeout ]] || { echo "unbounded" >> "$PC/bad"; exit 97; }
[[ "${*:1:20}" == "run --preserve-env -p soleur -c prd_terraform -- env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u PS4 bash -c" ]] || { echo "doppler argv" >> "$PC/bad"; exit 97; }
CF_ACCOUNT_ID="$PC_ACCT" CF_API_TOKEN="$PC_TOK" "${@:8}"
SHIM
cat > "$PC/curl" <<'SHIM'
#!/bin/bash
[[ "$1" == --disable && " $* " == *" --noproxy * "* && " $* " == *" --max-time 10 "* ]] || { echo "flags" >> "$PC/bad"; exit 98; }
[[ "$*" != *"$PC_TOK"* ]] || { echo "token in argv" >> "$PC/bad"; exit 98; }
[[ "$(</dev/stdin)" == "header = \"Authorization: Bearer $PC_TOK\"" ]] || { echo "stdin" >> "$PC/bad"; exit 98; }
url=""; for a in "$@"; do case "$a" in https://*) url="$a" ;; esac; done
base="https://api.cloudflare.com/client/v4/accounts/$PC_ACCT/load_balancers/pools"
case "$url" in "$base") k=pools ;; "$base/0123abcd/health") k=health ;; *) echo "url $url" >> "$PC/bad"; exit 98 ;; esac
echo "$k" >> "$PC/calls"
n=0; while IFS= read -r a; do [[ "$a" != "$k" ]] || n=$((n+1)); done < "$PC/calls"
while [[ "$n" -gt 1 && ! -e "$PC/$k.$n" ]]; do n=$((n-1)); done
a="$(<"$PC/$k.$n")"
[[ "$a" != FAIL ]] || exit 28
printf '%s' "$a"
SHIM
printf '#!/bin/bash\necho x >> "$PC/sleeps"\n' > "$PC/sleep"
chmod +x "$PC/doppler" "$PC/curl" "$PC/sleep"
PC_W1=web-1
pl() { jq -cn --arg n "$PC_W1" '{success:true, result:([{name:"other",id:"ffff"},{name:($n + "0"),id:"eeee"}] + ($ARGS.positional | map({name:$n, id:.})))}' --args "$@"; }
PL_OK="$(pl 0123abcd)"
step_row() { # <label> <step run> <want rc> <needle> <want sleeps> <pools replies, |-separated> <health replies, |-separated>
  local out rc=0 k v n i
  rm -f "$PC"/pools.* "$PC"/health.* "$PC/bad"; : > "$PC/calls"; : > "$PC/sleeps"; : > "$PC/sum"
  for k in pools health; do
    n=0; [[ "$k" == pools ]] && v="$6" || v="$7"
    while IFS= read -r -d '|' i; do n=$((n+1)); printf '%s' "$i" > "$PC/$k.$n"; done <<<"$v|"
  done
  out="$(PATH="$PC:$PATH" PC="$PC" PC_ACCT="$PC_ACCT" PC_TOK="$PC_TOK" GITHUB_STEP_SUMMARY="$PC/sum" timeout 100 bash -c "$2" 2>&1)" || rc=$?
  n="$(wc -l < "$PC/sleeps")"
  if [[ "$rc" -eq "$3" && "$out" == *"$4"* && "$n" -eq "$5" && ! -e "$PC/bad" ]]; then ok "$1" 0 0
  else echo "  rc=$rc sleeps=$n bad=$(cat "$PC/bad" 2>/dev/null) out=$out"; ok "$1 (want rc $3, $5 sleeps and '$4')" 1 0; fi
}
export PC_BOUND=1
PC_RUN="$(wf_run ga_overlay "Post-create pool-health")"; H2="$(pop_json "$PH2")"; H1="$(pop_json "$PH1")"; HR="$(pop_json "${PH2/true/false}")"
PC_DO="Do NOT re-dispatch ga-overlay: the owner disables the load balancer"
must_fail step_row "self-test" "$PC_RUN" 0 "no such message" 0 "$PL_OK" "$H2"
must_fail step_row "self-test sleeps" "$PC_RUN" 0 "" 3 "$PL_OK" "$H2"
step_row "post-create: both healthy on the first poll passes" "$PC_RUN" 0 "BOTH origins healthy" 0 "$PL_OK" "$H2"
step_row "post-create: a cold pool that turns green passes" "$PC_RUN" 0 "BOTH origins healthy" 3 "$PL_OK" "{}|$HR|$H1|$H2"
step_row "post-create: a failed pool-id read is retried" "$PC_RUN" 0 "BOTH origins healthy" 3 "FAIL|{\"result\":null}||$PL_OK" "$H2"
step_row "post-create: a failed health read is retried" "$PC_RUN" 0 "BOTH origins healthy" 1 "$PL_OK" "FAIL|$H2"
step_row "post-create: one origin in two PoPs stays red" "$PC_RUN" 1 "carried 1 distinct origin(s)" 20 "$PL_OK" "$H1"
step_row "post-create: one red origin stays red" "$PC_RUN" 1 "unhealthy origin(s) (false,true)" 20 "$PL_OK" "$HR"
step_row "post-create: an origin with no healthy key stays red" "$PC_RUN" 1 "unhealthy origin(s) (" 20 "$PL_OK" "$(pop_json '[{"203.0.113.10":{"healthy":true}},{"203.0.113.20":{}}]')"
step_row "post-create: an empty health read stays red" "$PC_RUN" 1 "carried 0 distinct origin(s)" 20 "$PL_OK" ""
for pc_h in "$H1" "$HR" ""; do step_row "post-create: the red text says what to do instead of a re-dispatch" "$PC_RUN" 1 "$PC_DO" 20 "$PL_OK" "$pc_h"; done
for pc_p in "FAIL" "$(pl)" "$(pl x/../y)" "$(pl 0123abcd 0123abce)"; do
  step_row "post-create: no usable pool id is red and says what to do ($pc_p)" "$PC_RUN" 1 "could not be read in 20 polls, so its health is ungraded. The load balancer IS live. $PC_DO" 20 "$pc_p" "$H2"
done
: > "$PC/doppler-down"; step_row "post-create: doppler down throughout is red and says what to do" "$PC_RUN" 1 "$PC_DO" 20 "$PL_OK" "$H2"; rm -f "$PC/doppler-down"
unset PC_BOUND
SV_RUN="$(wf_run ga_pool_update "web-2 health precondition")"
step_row "serve precondition: both healthy passes" "$SV_RUN" 0 "" 0 "$PL_OK" "$H2"
step_row "serve precondition: one origin in two PoPs refuses" "$SV_RUN" 1 "carried 1 distinct origin(s)" 0 "$PL_OK" "$H1"
step_row "serve precondition: a red origin refuses" "$SV_RUN" 1 "an origin reports healthy:false,true" 0 "$PL_OK" "$HR"
step_row "serve precondition: a failed read refuses" "$SV_RUN" 1 "pool-health read failed" 0 "FAIL" "$H2"
step_row "serve precondition: an unreadable health answer refuses" "$SV_RUN" 1 "unparseable pool-health verdict" 0 "$PL_OK" "FAIL"

# --- opt-in web-1 replacement transition gate: Q3, LB_REPOINT, RESTORE (Ref #14081, Phase 3.4) ---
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

W1T_KEY='web-1'
W1T_OLD_IP='198.51.100.10'
W1T_WEB2_IP='203.0.113.10'
W1T_NEW_IP='192.0.2.10'
W1T_DIR="$TMP/w1-transition"
mkdir -p "$W1T_DIR"
W1T_TS_C="$(date -u -d '-1 minute' '+%Y-%m-%dT%H:%M:%SZ')"
W1T_TS_V="$(date -u -d '+1 hour' '+%Y-%m-%dT%H:%M:%SZ')"

_w1t_write_plan() { # <dir> <name> <w1_ip> <w1_weight> <w2_weight> [srv_w1_ip] [jq_filter]
  local dest="$1" fname="$2" o1_ip="$3" w1_w="$4" w2_w="$5"
  local srv_w1_ip="${6:-$o1_ip}" filt="${7:-.}"
  assert_fixture_dir "$dest"
  jq -n \
    --arg w1 "$W1T_KEY" --arg o1ip "$o1_ip" --arg s1ip "$srv_w1_ip" \
    --arg oldip "$W1T_OLD_IP" --arg w2ip "$W1T_WEB2_IP" \
    --argjson w1w "$w1_w" --argjson w2w "$w2_w" '
    {resource_changes: [
      {address: ("hcloud_server.web[" + ($w1 | tojson) + "]"), change: {actions: ["no-op"], after: {ipv4_address: $s1ip}}},
      {address: "hcloud_server.web[\"web-2\"]", change: {actions: ["no-op"], after: {ipv4_address: $w2ip}}},
      {address: "cloudflare_load_balancer_monitor.web[0]", change: {actions: ["no-op"], before: {id: "mon1"}, after: {id: "mon1"}}},
      {address: "cloudflare_load_balancer.app[0]", change: {actions: ["no-op"], after: {name: "app.soleur.ai", enabled: true, proxied: true, session_affinity: "none", default_pool_ids: ["pool1"], fallback_pool_id: "pool1"}}},
      {address: "cloudflare_notification_policy.web_lb_health[0]", change: {actions: ["no-op"], after: {enabled: true}}},
      {
        address: "cloudflare_load_balancer_pool.web_1[0]",
        change: {
          actions: ["update"],
          before: {
            id: "pool1",
            enabled: true,
            monitor: "mon1",
            origins: [
              {name: $w1, address: $oldip, enabled: true, weight: 1},
              {name: "web-2", address: $w2ip, enabled: true, weight: 0}
            ]
          },
          after: {
            id: "pool1",
            enabled: true,
            monitor: "mon1",
            origins: [
              {name: $w1, address: $o1ip, enabled: true, weight: $w1w},
              {name: "web-2", address: $w2ip, enabled: true, weight: $w2w}
            ]
          },
          after_unknown: {origins: [{header: []}, {header: []}]}
        }
      }
    ]}' | jq "$filt" > "${dest}/${fname}"
  printf '%s/%s\n' "$dest" "$fname"
}

_w1t_write_evidence() { # <dir> <name> <phase:Q3|LB_REPOINT|RESTORE> [jq_filter]
  local dest="$1" fname="$2" phase="$3" filt="${4:-.}"
  assert_fixture_dir "$dest"
  local ts_c="$W1T_TS_C" ts_v="$W1T_TS_V"
  case "$phase" in
    Q3)
      jq -n --arg tc "$ts_c" --arg tv "$ts_v" --arg oldip "$W1T_OLD_IP" --arg w2ip "$W1T_WEB2_IP" '
        {
          bundle_id: "b1-synth-001",
          bundle_sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
          collected_at: $tc,
          valid_until: $tv,
          stale: false,
          boundary: "B1",
          sole_target: "Q3",
          fallback_target: "web-2",
          fallback_healthy: true,
          web2_eligible: true,
          lb_disabled: false,
          old_web1_ipv4: $oldip,
          web2_ipv4: $w2ip
        }' | jq "$filt" > "${dest}/${fname}" ;;
    LB_REPOINT)
      jq -n --arg tc "$ts_c" --arg tv "$ts_v" --arg oldip "$W1T_OLD_IP" --arg w2ip "$W1T_WEB2_IP" --arg newip "$W1T_NEW_IP" '
        {
          bundle_id: "b3-synth-001",
          bundle_sha256: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
          collected_at: $tc,
          valid_until: $tv,
          stale: false,
          boundary: "B3",
          sole_target: "LB_REPOINT",
          old_web1_ipv4: $oldip,
          web2_ipv4: $w2ip,
          new_web1_ipv4: $newip,
          fallback_target: "web-2",
          fallback_healthy: true,
          fallback_ipv4: $w2ip,
          fallback_uses_stale_apex: false,
          active_lb_precedence_proven: true,
          lb_disabled: false
        }' | jq "$filt" > "${dest}/${fname}" ;;
    RESTORE)
      jq -n --arg tc "$ts_c" --arg tv "$ts_v" --arg oldip "$W1T_OLD_IP" --arg w2ip "$W1T_WEB2_IP" --arg newip "$W1T_NEW_IP" '
        {
          bundle_id: "b4-synth-001",
          bundle_sha256: "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
          collected_at: $tc,
          valid_until: $tv,
          stale: false,
          boundary: "B4",
          sole_target: "RESTORE",
          old_web1_ipv4: $oldip,
          web2_ipv4: $w2ip,
          new_web1_ipv4: $newip,
          post_r_roster_boot_join_verified: true,
          new_web1_readonly_eligible: true,
          post_apex_censuses_ok: true,
          lb_disabled: false
        }' | jq "$filt" > "${dest}/${fname}" ;;
  esac
  printf '%s/%s\n' "$dest" "$fname"
}

w1t_row() { # <label> <phase> <plan> <ev> <want_rc> <needle> [prior_json]
  local out rc=0
  if [[ -n "${7:-}" ]]; then
    out="$(cf_lb_gate_web1_replacement_transition "$3" "$2" "$4" "$7" 2>&1)" || rc=$?
  else
    out="$(cf_lb_gate_web1_replacement_transition "$3" "$2" "$4" 2>&1)" || rc=$?
  fi
  if [[ "$rc" -eq "$5" && "$out" == *"$6"* ]]; then ok "web1-transition: $1" 0 0
  else echo "  rc=$rc out=$out"; ok "web1-transition: $1 (want rc $5 and '$6')" 1 0; fi
}

# Q3 positive & negative controls
W1T_P_Q3="$(_w1t_write_plan "$W1T_DIR" p-q3.json "$W1T_OLD_IP" 0 1)"
W1T_E_Q3="$(_w1t_write_evidence "$W1T_DIR" e-q3.json Q3)"
must_fail w1t_row "self-test" Q3 "$W1T_P_Q3" "$W1T_E_Q3" 0 "no such message"
must_fail w1t_row "self-test rc" Q3 "$W1T_P_Q3" "$W1T_E_Q3" 1 "gate[web1-replacement:Q3]:"
w1t_row "Q3 valid pool-only weight flip {0,1} passes" Q3 "$W1T_P_Q3" "$W1T_E_Q3" 0 "gate[web1-replacement:Q3]:"
W1T_P_Q3_READ="$(_w1t_write_plan "$W1T_DIR" p-q3-read.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '.resource_changes += [{address:"data.cloudflare_zone.soleur",mode:"data",change:{actions:["read"]}}]')"
w1t_row "Q3 tolerates deferred data read beside pool update" Q3 "$W1T_P_Q3_READ" "$W1T_E_Q3" 0 "gate[web1-replacement:Q3]:"
w1t_row "Q3 rejects wrong boundary (B2)" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-b2.json Q3 '.boundary="B2"')" 1 "boundary"
w1t_row "Q3 rejects wrong sole_target (Q4)" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-st.json Q3 '.sole_target="Q4"')" 1 "sole_target"
w1t_row "Q3 rejects unhealthy fallback" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-fbh.json Q3 '.fallback_healthy=false')" 1 "fallback"
w1t_row "Q3 rejects wrong fallback_target" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-fbt.json Q3 '.fallback_target="old-primary"')" 1 "fallback"
w1t_row "Q3 rejects ineligible web-2" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-w2e.json Q3 '.web2_eligible=false')" 1 "web2_eligible"
w1t_row "Q3 rejects expired B1 evidence" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-exp.json Q3 '.collected_at="2020-01-01T00:00:00Z" | .valid_until="2020-01-01T01:00:00Z"')" 1 "stale"
w1t_row "Q3 rejects unflipped weights {1,0}" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-w10.json "$W1T_OLD_IP" 1 0)" "$W1T_E_Q3" 1 "weight"
w1t_row "Q3 rejects disabled origin" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-diso.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.after.origins[0].enabled=false')" "$W1T_E_Q3" 1 "enabled"
w1t_row "Q3 rejects disabled pool" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-disp.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.after.enabled=false')" "$W1T_E_Q3" 1 "pool"
w1t_row "Q3 rejects origin removal" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-rmo.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.after.origins |= .[1:]')" "$W1T_E_Q3" 1 "2 origins"
w1t_row "Q3 rejects cloudflare_record.app change" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-apex.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '.resource_changes += [{address:"cloudflare_record.app",change:{actions:["update"]}}]')" "$W1T_E_Q3" 1 "cloudflare_record.app"
w1t_row "Q3 rejects LB no-op disabled" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-lbdis.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer.app[0]")).change.after.enabled=false')" "$W1T_E_Q3" 1 "enabled"
w1t_row "Q3 rejects pool replace verb" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-rep.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.actions=["delete","create"]')" "$W1T_E_Q3" 1 "update"

# LB_REPOINT positive & negative controls
W1T_P_REP="$(_w1t_write_plan "$W1T_DIR" p-rep.json "$W1T_NEW_IP" 0 1)"
W1T_E_REP="$(_w1t_write_evidence "$W1T_DIR" e-rep.json LB_REPOINT)"
w1t_row "LB_REPOINT valid pool-only repoint to new IP at {0,1} passes" LB_REPOINT "$W1T_P_REP" "$W1T_E_REP" 0 "gate[web1-replacement:LB_REPOINT]:"
w1t_row "LB_REPOINT refuses APEX_UPDATE transition phase with B3" APEX_UPDATE "$W1T_P_REP" "$W1T_E_REP" 1 "unsupported transition_phase"
w1t_row "LB_REPOINT refuses B3 evidence targeting APEX_UPDATE" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-apex.json LB_REPOINT '.sole_target="APEX_UPDATE"')" 1 "sole_target"
w1t_row "LB_REPOINT refuses new IP equal to old IP" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-sameold.json LB_REPOINT ".new_web1_ipv4=\"${W1T_OLD_IP}\"")" 1 "distinct"
w1t_row "LB_REPOINT refuses new IP equal to web-2 IP" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-samew2.json LB_REPOINT ".new_web1_ipv4=\"${W1T_WEB2_IP}\"")" 1 "distinct"
w1t_row "LB_REPOINT refuses unhealthy fallback" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-fbh.json LB_REPOINT '.fallback_healthy=false')" 1 "fallback"
w1t_row "LB_REPOINT refuses stale-apex fallback targeting destroyed old IP (ip match)" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-staleip.json LB_REPOINT ".fallback_ipv4=\"${W1T_OLD_IP}\"")" 1 "fallback"
w1t_row "LB_REPOINT refuses stale-apex fallback flag" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-staleflag.json LB_REPOINT '.fallback_uses_stale_apex=true')" 1 "stale"
w1t_row "LB_REPOINT refuses unproven active-LB precedence" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-prec.json LB_REPOINT '.active_lb_precedence_proven=false')" 1 "active_lb_precedence_proven"
w1t_row "LB_REPOINT refuses lb_disabled=true" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-lbdis.json LB_REPOINT '.lb_disabled=true')" 1 "lb_disabled"
w1t_row "LB_REPOINT refuses premature weight restore {1,0}" LB_REPOINT "$(_w1t_write_plan "$W1T_DIR" p-rep-w10.json "$W1T_NEW_IP" 1 0)" "$W1T_E_REP" 1 "weight"
w1t_row "LB_REPOINT refuses stale origin address (old IP)" LB_REPOINT "$(_w1t_write_plan "$W1T_DIR" p-rep-oldip.json "$W1T_OLD_IP" 0 1 "$W1T_NEW_IP")" "$W1T_E_REP" 1 "address"
w1t_row "LB_REPOINT refuses cloudflare_record.app update" LB_REPOINT "$(_w1t_write_plan "$W1T_DIR" p-rep-apex.json "$W1T_NEW_IP" 0 1 "$W1T_NEW_IP" '.resource_changes += [{address:"cloudflare_record.app",change:{actions:["update"]}}]')" "$W1T_E_REP" 1 "cloudflare_record.app"

# RESTORE positive & negative controls
W1T_P_RES="$(_w1t_write_plan "$W1T_DIR" p-res.json "$W1T_NEW_IP" 1 0)"
W1T_E_RES="$(_w1t_write_evidence "$W1T_DIR" e-res.json RESTORE)"
w1t_row "RESTORE valid pool-only weight restore {1,0} passes" RESTORE "$W1T_P_RES" "$W1T_E_RES" 0 "gate[web1-replacement:RESTORE]:"
w1t_row "RESTORE refuses wrong boundary (B3)" RESTORE "$W1T_P_RES" "$(_w1t_write_evidence "$W1T_DIR" e-res-b3.json RESTORE '.boundary="B3"')" 1 "boundary"
w1t_row "RESTORE refuses missing post-R roster/boot join" RESTORE "$W1T_P_RES" "$(_w1t_write_evidence "$W1T_DIR" e-res-join.json RESTORE '.post_r_roster_boot_join_verified=false')" 1 "post_r_roster_boot_join_verified"
w1t_row "RESTORE refuses ineligible new web-1" RESTORE "$W1T_P_RES" "$(_w1t_write_evidence "$W1T_DIR" e-res-ro.json RESTORE '.new_web1_readonly_eligible=false')" 1 "new_web1_readonly_eligible"
w1t_row "RESTORE refuses red post-apex censuses" RESTORE "$W1T_P_RES" "$(_w1t_write_evidence "$W1T_DIR" e-res-cen.json RESTORE '.post_apex_censuses_ok=false')" 1 "post_apex_censuses_ok"
w1t_row "RESTORE refuses un-restored weights {0,1}" RESTORE "$(_w1t_write_plan "$W1T_DIR" p-res-w01.json "$W1T_NEW_IP" 0 1)" "$W1T_E_RES" 1 "weight"
w1t_row "RESTORE refuses split weights {1,1}" RESTORE "$(_w1t_write_plan "$W1T_DIR" p-res-w11.json "$W1T_NEW_IP" 1 1)" "$W1T_E_RES" 1 "weight"
w1t_row "RESTORE refuses out-of-scope change" RESTORE "$(_w1t_write_plan "$W1T_DIR" p-res-extra.json "$W1T_NEW_IP" 1 0 "$W1T_NEW_IP" '.resource_changes += [{address:"cloudflare_load_balancer.app[0]",change:{actions:["update"]}}]')" "$W1T_E_RES" 1 "outside"
w1t_row "RESTORE refuses importing marker" RESTORE "$(_w1t_write_plan "$W1T_DIR" p-res-imp.json "$W1T_NEW_IP" 1 0 "$W1T_NEW_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.importing={id:"x"}')" "$W1T_E_RES" 1 "state move"

# Preamble, unknown phase, unreadable evidence controls
w1t_row "missing plan hits plan_gate_assert_readable" Q3 "$W1T_DIR/absent.json" "$W1T_E_Q3" 1 "plan JSON not found"
w1t_row "unclassifiable actions hits plan_gate_assert_classifiable" Q3 "$TMP/m2.json" "$W1T_E_Q3" 1 "unclassifiable plan entry"
w1t_row "missing evidence refused" Q3 "$W1T_P_Q3" "$W1T_DIR/no-ev.json" 1 "evidence"
w1t_row "unknown transition phase refused" BOGUS "$W1T_P_Q3" "$W1T_E_Q3" 1 "unsupported transition_phase"

# Xtrace refusal (PAT-3 / ARCH-4)
W1T_XT_OUT="$(bash -c 'set -x; source "$1"; cf_lb_gate_web1_replacement_transition "$2" Q3 "$3"' _ "$LIB" "$W1T_P_Q3" "$W1T_E_Q3" 2>&1)"; W1T_XT_RC=$?
if [[ "$W1T_XT_RC" -eq 78 && "$W1T_XT_OUT" == *"xtrace"* ]]; then ok "web1-transition: set -x returns 78" 0 0
else echo "  rc=$W1T_XT_RC out=$W1T_XT_OUT"; ok "web1-transition: set -x returns 78" 1 0; fi

# Hardened JSON parser controls: duplicate keys, NaN/Infinity, BOM, multi-doc stream (SEC-04 / CQA-03)
sed 's/"stale": false/"stale": true, "stale": false/' "$W1T_E_Q3" > "$W1T_DIR/e-q3-dup.json"
w1t_row "rejects duplicate keys in evidence JSON" Q3 "$W1T_P_Q3" "$W1T_DIR/e-q3-dup.json" 1 "duplicate JSON key"
sed 's/"enabled": true/"enabled": false, "enabled": true/' "$W1T_P_Q3" > "$W1T_DIR/p-q3-dup.json"
w1t_row "rejects duplicate keys in plan JSON" Q3 "$W1T_DIR/p-q3-dup.json" "$W1T_E_Q3" 1 "duplicate JSON key"
sed 's/"stale": false/"stale": NaN/' "$W1T_E_Q3" > "$W1T_DIR/e-q3-nan.json"
w1t_row "rejects NaN in evidence JSON" Q3 "$W1T_P_Q3" "$W1T_DIR/e-q3-nan.json" 1 "non-finite"
sed 's/"stale": false/"stale": Infinity/' "$W1T_E_Q3" > "$W1T_DIR/e-q3-inf.json"
w1t_row "rejects Infinity in evidence JSON" Q3 "$W1T_P_Q3" "$W1T_DIR/e-q3-inf.json" 1 "non-finite"
{ cat "$W1T_E_Q3"; printf '\n{"extra":true}\n'; } > "$W1T_DIR/e-q3-multidoc.json"
w1t_row "rejects trailing multi-doc JSON stream in evidence" Q3 "$W1T_P_Q3" "$W1T_DIR/e-q3-multidoc.json" 1 "trailing data"
{ cat "$W1T_P_Q3"; printf '\n{"resource_changes":[]}\n'; } > "$W1T_DIR/p-q3-multidoc.json"
w1t_row "rejects trailing multi-doc JSON stream in plan" Q3 "$W1T_DIR/p-q3-multidoc.json" "$W1T_E_Q3" 1 "trailing data"
{ printf '\xef\xbb\xbf'; cat "$W1T_E_Q3"; } > "$W1T_DIR/e-q3-bom.json"
w1t_row "rejects UTF-8 BOM in evidence JSON" Q3 "$W1T_P_Q3" "$W1T_DIR/e-q3-bom.json" 1 "UTF-8 BOM"

# after_unknown fail-closed & state-move/deposed/moved markers (SEC-01 / PAT-1 / CQA-09)
W1T_P_Q3_AU_TRUE="$(_w1t_write_plan "$W1T_DIR" p-q3-au-true.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.after_unknown=true')"
w1t_row "Q3 refuses non-object after_unknown=true on pool" Q3 "$W1T_P_Q3_AU_TRUE" "$W1T_E_Q3" 1 "non-object after_unknown"
W1T_P_Q3_AU_ORIG="$(_w1t_write_plan "$W1T_DIR" p-q3-au-orig.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '(.resource_changes[] | select(.address=="cloudflare_load_balancer_pool.web_1[0]")).change.after_unknown.origins[0].weight=true')"
w1t_row "Q3 refuses unknown origins leaf in after_unknown" Q3 "$W1T_P_Q3_AU_ORIG" "$W1T_E_Q3" 1 "leaves origins unknown"
w1t_row "Q3 refuses deposed marker on resource" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-dep.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '.resource_changes[0].deposed="abcd1234"')" "$W1T_E_Q3" 1 "state move"
w1t_row "Q3 refuses previous_address marker on resource" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-prev.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '.resource_changes[0].previous_address="hcloud_server.old"')" "$W1T_E_Q3" 1 "state move"
w1t_row "Q3 refuses moved marker on resource" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-moved.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '.resource_changes[0].moved=true')" "$W1T_E_Q3" 1 "state move"
w1t_row "Q3 tolerates explicit null deposed/previous_address/importing markers" Q3 "$(_w1t_write_plan "$W1T_DIR" p-q3-nullm.json "$W1T_OLD_IP" 0 1 "$W1T_OLD_IP" '.resource_changes[0].deposed=null | .resource_changes[0].previous_address=null | .resource_changes[0].change.importing=null')" "$W1T_E_Q3" 0 "gate[web1-replacement:Q3]:"

# Mandatory LB_REPOINT fallback fields (UI-04)
W1T_E_REP_NO_FBT="$(_w1t_write_evidence "$W1T_DIR" e-rep-nofbt.json LB_REPOINT 'del(.fallback_target)')"
w1t_row "LB_REPOINT refuses missing fallback_target" LB_REPOINT "$W1T_P_REP" "$W1T_E_REP_NO_FBT" 1 "fallback_target"
W1T_E_REP_NO_FBIP="$(_w1t_write_evidence "$W1T_DIR" e-rep-nofbip.json LB_REPOINT 'del(.fallback_ipv4)')"
w1t_row "LB_REPOINT refuses missing fallback_ipv4" LB_REPOINT "$W1T_P_REP" "$W1T_E_REP_NO_FBIP" 1 "fallback_ipv4"
W1T_E_REP_NO_STALE="$(_w1t_write_evidence "$W1T_DIR" e-rep-nostale.json LB_REPOINT 'del(.fallback_uses_stale_apex)')"
w1t_row "LB_REPOINT refuses missing fallback_uses_stale_apex" LB_REPOINT "$W1T_P_REP" "$W1T_E_REP_NO_STALE" 1 "fallback_uses_stale_apex"
w1t_row "LB_REPOINT refuses null fallback_uses_stale_apex" LB_REPOINT "$W1T_P_REP" "$(_w1t_write_evidence "$W1T_DIR" e-rep-nullstale.json LB_REPOINT '.fallback_uses_stale_apex=null')" 1 "fallback_uses_stale_apex"

# Freshness, bundle identity & prior-bundle non-reuse (SEC-02 / SEC-06 / UI-01)
W1T_TS_FUT_C="$(date -u -d '+10 minutes' '+%Y-%m-%dT%H:%M:%SZ')"
W1T_TS_FUT_V="$(date -u -d '+2 hours' '+%Y-%m-%dT%H:%M:%SZ')"
W1T_TS_TTL25="$(date -u -d '+25 hours' '+%Y-%m-%dT%H:%M:%SZ')"
w1t_row "Q3 rejects future collected_at (> now+5m)" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-fut.json Q3 ".collected_at=\"${W1T_TS_FUT_C}\" | .valid_until=\"${W1T_TS_FUT_V}\"")" 1 "stale"
w1t_row "Q3 rejects TTL > 24h" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-ttl25.json Q3 ".valid_until=\"${W1T_TS_TTL25}\"")" 1 "stale"
w1t_row "Q3 rejects empty bundle_id" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-nobid.json Q3 '.bundle_id="   "')" 1 "bundle_id"
w1t_row "Q3 rejects trailing newline in bundle_sha256" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-nlsha.json Q3 '.bundle_sha256=(.bundle_sha256 + "\n")')" 1 "bundle_sha256"
w1t_row "Q3 rejects inline prior_bundle_ids reuse" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-reid.json Q3 '.prior_bundle_ids=["b1-synth-001"]')" 1 "reuses a prior bundle_id"
w1t_row "Q3 rejects inline prior_bundle_sha256s reuse" Q3 "$W1T_P_Q3" "$(_w1t_write_evidence "$W1T_DIR" e-q3-resha.json Q3 '.prior_bundle_sha256s=["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"]')" 1 "reuses a prior bundle_sha256"
w1t_row "LB_REPOINT rejects prior bundle file sha256/id reuse" LB_REPOINT "$W1T_P_REP" "$W1T_E_REP" 1 "reuses a prior bundle_id" "$W1T_E_REP"
w1t_row "LB_REPOINT passes with distinct prior bundle file (Q3 B1)" LB_REPOINT "$W1T_P_REP" "$W1T_E_REP" 0 "gate[web1-replacement:LB_REPOINT]:" "$W1T_E_Q3"

# cmp -s-verified scratch-copy mutation controls for cf_lb_gate_web1_replacement_transition
w1t_mut_row() { # <label> <old> <new> <phase> <plan> <ev>
  local lbl="$1" old="$2" new="$3" phase="$4" mplan="$5" mev="$6"
  local mlib="$W1T_DIR/mut-cflb.sh" mrc=0
  assert_fixture_dir "$W1T_DIR"
  python3 -I - "$LIB" "$mlib" "$old" "$new" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
assert s.count(old) == 1, f"expected 1 occurrence of {old!r}, got {s.count(old)}"
open(dst, "w").write(s.replace(old, new, 1))
PY
  if cmp -s "$LIB" "$mlib"; then
    ok "web1-transition mutation[$lbl]: scratch copy unchanged" 1 0
    return
  fi
  (
    # shellcheck source=/dev/null
    source "$mlib"
    cf_lb_gate_web1_replacement_transition "$mplan" "$phase" "$mev"
  ) >/dev/null 2>&1 || mrc=$?
  ok "web1-transition mutation[$lbl]: neutering guard flips negative control to rc=0" "$mrc" 0
}
w1t_mut_row "B3-sole-target" \
  'if ev.get("sole_target") != phase:' \
  'if False and ev.get("sole_target") != phase:' \
  LB_REPOINT "$W1T_P_REP" "$W1T_DIR/e-rep-apex.json"
w1t_mut_row "active-lb-precedence" \
  'if ev.get("active_lb_precedence_proven") is not True:' \
  'if False and ev.get("active_lb_precedence_proven") is not True:' \
  LB_REPOINT "$W1T_P_REP" "$W1T_DIR/e-rep-prec.json"
w1t_mut_row "post-apex-censuses" \
  'if ev.get("post_apex_censuses_ok") is not True:' \
  'if False and ev.get("post_apex_censuses_ok") is not True:' \
  RESTORE "$W1T_P_RES" "$W1T_DIR/e-res-cen.json"
w1t_mut_row "out-of-scope-changes" \
  'if bad_changes:' \
  'if False and bad_changes:' \
  Q3 "$W1T_DIR/p-q3-apex.json" "$W1T_E_Q3"
w1t_mut_row "pool-after-unknown-non-object" \
  'if p_unk is not None and p_unk is not False:
    if not isinstance(p_unk, dict):
        abort(f"pool {pool_addr} carries non-object after_unknown ({type(p_unk).__name__})")' \
  'if isinstance(p_unk, dict):' \
  Q3 "$W1T_P_Q3_AU_TRUE" "$W1T_E_Q3"
w1t_mut_row "lb-repoint-mandatory-fallback-stale-flag" \
  'if ev.get("fallback_uses_stale_apex") is not False:' \
  'if ev.get("fallback_uses_stale_apex") is True:' \
  LB_REPOINT "$W1T_P_REP" "$W1T_E_REP_NO_STALE"

# anti-vacuity floor: the suite must have exercised a real battery, not a stubbed one.
if [[ "$checks" -lt 635 ]]; then  # 566 baseline + 73 web1-replacement-transition cases (Ref #14081)
 echo "FAIL: anti-vacuity — only $checks assertions ran"; fail=1; fi

if [[ $fail -eq 0 ]]; then echo "ALL TESTS PASSED ($checks assertions)"; else echo "FAILURES PRESENT"; exit 1; fi
