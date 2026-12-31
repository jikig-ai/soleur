#!/usr/bin/env bash
# Tests for tests/scripts/lib/web1-mgmt-failover-gate.sh (Ref #14081).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GATE_LIB="$SCRIPT_DIR/lib/web1-mgmt-failover-gate.sh"
LOCK_FILE="$REPO_ROOT/apps/web-platform/infra/tunnel-connector-holders.lock"

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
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

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193)
_st_p=$PASS; _st_f=$FAIL
pass "self-test pass" >/dev/null
fail "self-test fail" >/dev/null
if [[ $((PASS - _st_p)) -ne 1 || $((FAIL - _st_f)) -ne 1 ]]; then
  printf 'test-web1-mgmt-failover-gate: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_wmfg_floor() {
  local rc="${_wmfg_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=126
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-mgmt-failover-gate: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-mgmt-failover-gate: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_wmfg_rc=$?; _wmfg_floor' EXIT

# shellcheck source=./lib/web1-mgmt-failover-gate.sh
source "$GATE_LIB"

assert_ok() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
  local rc=0 out=""
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc=0 + '$want', got rc=$rc out='$out')"
  fi
}

assert_fail() {
  local label="$1" want="$2"
  shift 2
  CASES=$((CASES + 1))
  local rc=0 out=""
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc!=0 + '$want', got rc=$rc out='$out')"
  fi
}

# --- Shared fixtures ---
WEB1_IP="198.51.100.10"
WEB2_IP="198.51.100.22"
WEB2_ALT_IP="203.0.113.44"
BUILD_SHA="1111111111111111111111111111111111111111"
UUID_A="11111111-2222-4333-8444-555555555555"
UUID_B="22222222-3333-4444-8555-666666666666"

# The per-host rules carry their own pin, so a case that varies deploy.'s TLS
# arguments cannot go red on a per-host rule instead.
HOST_RULE_CA="/etc/soleur/webhook-tls-ca.pem"

make_tunnel_plan() {
  local out="$1" actions="$2" ssh_svc="$3" deploy_svc="$4" ca_pool="$5" no_tls="$6" reg_svc="$7"
  assert_fixture_dir "$out"
  jq -nc --argjson act "$actions" --arg ssh "$ssh_svc" --arg dep "$deploy_svc" \
    --arg w1 "$WMFG_WEB1_DEPLOY_SERVICE" --arg w2 "$WMFG_WEB2_DEPLOY_SERVICE" --arg pin "$HOST_RULE_CA" \
    --arg ca "$ca_pool" --argjson ntv "$no_tls" --arg reg "$reg_svc" '{
    resource_changes: [
      {
        address: "cloudflare_zero_trust_tunnel_cloudflared_config.web",
        change: {
          actions: $act,
          after: {
            config: [{
              ingress_rule: [
                {hostname: "deploy.soleur.ai", service: $dep, origin_request: [{ca_pool: $ca, no_tls_verify: $ntv}]},
                {hostname: "ssh.soleur.ai", service: $ssh, origin_request: []},
                {hostname: "registry.soleur.ai", service: $reg, origin_request: []},
                {hostname: "deploy-web-1.soleur.ai", service: $w1, origin_request: [{ca_pool: $pin, no_tls_verify: false}]},
                {hostname: "deploy-web-2.soleur.ai", service: $w2, origin_request: [{ca_pool: $pin, no_tls_verify: false}]},
                {service: "http_status:404"}
              ]
            }]
          }
        }
      }
    ]
  }' > "$out"
}

make_live_tunnel_cfg() {
  local out="$1" ssh_svc="$2" deploy_svc="$3" ca_pool="$4" no_tls="$5" reg_svc="$6"
  assert_fixture_dir "$out"
  jq -nc --arg ssh "$ssh_svc" --arg dep "$deploy_svc" \
    --arg w1 "$WMFG_WEB1_DEPLOY_SERVICE" --arg w2 "$WMFG_WEB2_DEPLOY_SERVICE" --arg pin "$HOST_RULE_CA" \
    --arg ca "$ca_pool" --argjson ntv "$no_tls" --arg reg "$reg_svc" '{
    success: true,
    result: {
      config: {
        ingress: [
          {hostname: "deploy.soleur.ai", service: $dep, originRequest: {caPool: $ca, noTLSVerify: $ntv}},
          {hostname: "ssh.soleur.ai", service: $ssh, originRequest: {}},
          {hostname: "registry.soleur.ai", service: $reg, originRequest: {}},
          {hostname: "deploy-web-1.soleur.ai", service: $w1, originRequest: {caPool: $pin, noTLSVerify: false}},
          {hostname: "deploy-web-2.soleur.ai", service: $w2, originRequest: {caPool: $pin, noTLSVerify: false}},
          {service: "http_status:404"}
        ]
      }
    }
  }' > "$out"
}

cat > "$TMPD/elig_ok.json" <<'EOF'
{
  "legal_audit_pass": true,
  "lb_weight_gate_marker_pass": true,
  "relay_bind_probe_pass": true,
  "per_instance_soak_pass": true,
  "git_data_luks_prereq_pass": true,
  "deep_workspace_ready": true,
  "workspace_read_correctness_pass": true,
  "freshness_ok": true,
  "root_disk_fallback": false,
  "holder_health_verdict": "PASS",
  "lease_generation": "gen-20261223-01",
  "mapper_device": "/dev/mapper/workspaces"
}
EOF

make_fallback_plan() {
  local out="$1" actions="$2" content="$3" proxied="$4" w1_ip="$5" w2_ip="$6"
  assert_fixture_dir "$out"
  jq -nc --argjson act "$actions" --arg c "$content" --argjson pr "$proxied" \
    --arg w1 "$w1_ip" --arg w2 "$w2_ip" '{
    resource_changes: [
      {address: "hcloud_server.web[\"web-1\"]", change: {actions: ["no-op"], after: {ipv4_address: $w1}}},
      {address: "hcloud_server.web[\"web-2\"]", change: {actions: ["no-op"], after: {ipv4_address: $w2}}},
      {
        address: "cloudflare_record.app",
        change: {
          actions: $act,
          after: {
            zone_id: "951ce525552201ec6c696b24251abed7",
            name: "app",
            type: "A",
            proxied: $pr,
            content: $c
          }
        }
      }
    ]
  }' > "$out"
}

echo "=== 1. Plan-gate-preamble fail-closed inputs ==="
printf '{"resource_changes":null}\n' > "$TMPD/plan_null.json"
printf '{"resource_changes":[{"address":"cloudflare_record.app","change":{"actions":[]}}]}\n' > "$TMPD/plan_empty_act.json"
assert_fail "PRE-1a: resource_changes:null aborts SSH gate" "ABORT" web1_mgmt_failover_gate_ssh "$TMPD/plan_null.json"
assert_fail "PRE-1b: empty actions:[] aborts DEPLOY gate" "ABORT" web1_mgmt_failover_gate_deploy "$TMPD/plan_empty_act.json"
assert_fail "PRE-1c: resource_changes:null aborts FALLBACK gate" "ABORT" web1_mgmt_failover_gate_fallback "$TMPD/plan_null.json" "$TMPD/elig_ok.json"

echo "=== 2. MGMT_SSH saved-plan gate + #14397 coordination ==="
make_tunnel_plan "$TMPD/ssh_update.json" '["update"]' "ssh://10.0.1.70:22" "$WMFG_WEB1_DEPLOY_SERVICE" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_tunnel_plan "$TMPD/ssh_noop.json" '["no-op"]' "ssh://10.0.1.70:22" "$WMFG_WEB1_DEPLOY_SERVICE" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_live_tunnel_cfg "$TMPD/live_ssh_bastion.json" "ssh://10.0.1.70:22" "$WMFG_WEB1_DEPLOY_SERVICE" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_live_tunnel_cfg "$TMPD/live_ssh_peer.json" "ssh://10.0.1.12:22" "$WMFG_WEB1_DEPLOY_SERVICE" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"

assert_ok "SSH-1a: transition update to ssh://10.0.1.70:22 passes" "PASS route=MGMT_SSH" web1_mgmt_failover_gate_ssh "$TMPD/ssh_update.json"
assert_ok "SSH-1b (must-PASS #14397): 0-change no-op plan + live bastion readback -> ALREADY_CONVERGED" "ALREADY_CONVERGED route=MGMT_SSH" web1_mgmt_failover_gate_ssh "$TMPD/ssh_noop.json" "$TMPD/live_ssh_bastion.json"
assert_fail "SSH-1c (CTO Item 4): 0-change no-op plan WITHOUT live readback fails closed" "live tunnel readback required" web1_mgmt_failover_gate_ssh "$TMPD/ssh_noop.json"
assert_fail "SSH-1d (CTO Item 4): 0-change no-op plan with contradicting live peer readback fails closed" "live ssh. route" web1_mgmt_failover_gate_ssh "$TMPD/ssh_noop.json" "$TMPD/live_ssh_peer.json"

jq '.resource_changes += [{address:"hcloud_server.web[\"web-3\"]",change:{actions:["delete","create"]}}]' "$TMPD/ssh_update.json" > "$TMPD/ssh_extra.json"
assert_fail "SSH-2a: extra unauthorized resource change rejected" "out-of-scope" web1_mgmt_failover_gate_ssh "$TMPD/ssh_extra.json"

make_tunnel_plan "$TMPD/ssh_wrong_ip.json" '["update"]' "ssh://10.0.1.12:22" "$WMFG_WEB1_DEPLOY_SERVICE" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "SSH-2b: wrong ssh target 10.0.1.12 rejected" "ssh://10.0.1.70:22" web1_mgmt_failover_gate_ssh "$TMPD/ssh_wrong_ip.json"

make_tunnel_plan "$TMPD/ssh_destroy.json" '["delete","create"]' "ssh://10.0.1.70:22" "$WMFG_WEB1_DEPLOY_SERVICE" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "SSH-2c: replace/destroy action on tunnel config rejected" "must be update" web1_mgmt_failover_gate_ssh "$TMPD/ssh_destroy.json"

# Cross-route immutability + closed 6-rule inventory + after_unknown + config[1]
make_tunnel_plan "$TMPD/ssh_hijack_dep.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.20:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "SSH-2d: MGMT_SSH repointing deploy. to 10.0.1.20 rejected" "outside allowed" web1_mgmt_failover_gate_ssh "$TMPD/ssh_hijack_dep.json"

jq '.resource_changes[0].change.after.config += [.resource_changes[0].change.after.config[0]]' "$TMPD/ssh_update.json" > "$TMPD/ssh_cfg2.json"
assert_fail "SSH-2e: second config[1] block in tunnel plan rejected" "exactly 1 config block" web1_mgmt_failover_gate_ssh "$TMPD/ssh_cfg2.json"

jq '.resource_changes[0].change.after_unknown = {"config": true}' "$TMPD/ssh_update.json" > "$TMPD/ssh_unk.json"
assert_fail "SSH-2f: after_unknown.config=true in tunnel plan rejected" "after_unknown" web1_mgmt_failover_gate_ssh "$TMPD/ssh_unk.json"

# P1 regression: real Terraform 1.10 shape-mirrored after_unknown.config skeleton with zero true leaves MUST PASS
jq '.resource_changes[0].change.after_unknown = {"config":[{"ingress_rule":[{"origin_request":[{}]},{},{},{}],"origin_request":[]}]}' "$TMPD/ssh_update.json" > "$TMPD/ssh_tf110_skel.json"
assert_ok "SSH-1e (must-PASS TF 1.10 real shape): nested empty after_unknown.config skeleton passes" "PASS route=MGMT_SSH" web1_mgmt_failover_gate_ssh "$TMPD/ssh_tf110_skel.json"

jq '.resource_changes[0].change.after_unknown = {"config":[{"ingress_rule":[{"service":true},{},{},{}]}]}' "$TMPD/ssh_update.json" > "$TMPD/ssh_unk_leaf.json"
assert_fail "SSH-2h: nested after_unknown leaf service=true rejected" "after_unknown" web1_mgmt_failover_gate_ssh "$TMPD/ssh_unk_leaf.json"

jq '.resource_changes[0].change.after_unknown = {"tunnel_id": true}' "$TMPD/ssh_update.json" > "$TMPD/ssh_unk_tid.json"
assert_fail "SSH-2i: after_unknown.tunnel_id=true rejected" "after_unknown" web1_mgmt_failover_gate_ssh "$TMPD/ssh_unk_tid.json"

jq '.resource_changes[0].change.after_unknown = []' "$TMPD/ssh_update.json" > "$TMPD/ssh_unk_arr.json"
assert_fail "SSH-2j: non-object after_unknown=[] rejected" "after_unknown" web1_mgmt_failover_gate_ssh "$TMPD/ssh_unk_arr.json"

jq '.resource_changes[0].change.after.config[0].ingress_rule[1].path = "/break"' "$TMPD/ssh_update.json" > "$TMPD/ssh_path.json"
assert_fail "SSH-2k: path-scoped ssh.soleur.ai rule rejected in MGMT_SSH" "closed 6-rule" web1_mgmt_failover_gate_ssh "$TMPD/ssh_path.json"

jq '.resource_changes[0].change.after.config[0].ingress_rule = [{hostname:"rogue.soleur.ai",service:"http://10.0.1.12:8080"}] + .resource_changes[0].change.after.config[0].ingress_rule' "$TMPD/ssh_update.json" > "$TMPD/ssh_extra_rule.json"
assert_fail "SSH-2g: extra rogue ingress rule rejected by closed 6-rule inventory" "closed 6-rule" web1_mgmt_failover_gate_ssh "$TMPD/ssh_extra_rule.json"

echo "=== 3. MGMT_DEPLOY saved-plan gate (canonical 10.0.1.11:9443; 10.0.1.20 RED) ==="
make_tunnel_plan "$TMPD/dep_ok.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_ok "DEP-1a: canonical web-2 https://10.0.1.11:9443 with ca_pool and no_tls_verify=false passes" "PASS route=MGMT_DEPLOY" web1_mgmt_failover_gate_deploy "$TMPD/dep_ok.json"

make_tunnel_plan "$TMPD/dep_gitdata.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.20:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "DEP-2a (CTO Item 1): git-data IP 10.0.1.20:9443 rejected" "https://10.0.1.11:9443" web1_mgmt_failover_gate_deploy "$TMPD/dep_gitdata.json"
assert_fail "DEP-2b (CTO Item 1): caller passing 10.0.1.20 as expected_web2_ip rejected" "must be canonical web-2 10.0.1.11" web1_mgmt_failover_gate_deploy "$TMPD/dep_gitdata.json" "10.0.1.20"

make_tunnel_plan "$TMPD/dep_notls_true.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" true "tcp://10.0.1.30:5000"
assert_fail "DEP-2c: no_tls_verify=true rejected" "no_tls_verify" web1_mgmt_failover_gate_deploy "$TMPD/dep_notls_true.json"

make_tunnel_plan "$TMPD/dep_notls_str.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" '"false"' "tcp://10.0.1.30:5000"
assert_fail "DEP-2d: string no_tls_verify=\"false\" rejected (must be boolean false)" "no_tls_verify" web1_mgmt_failover_gate_deploy "$TMPD/dep_notls_str.json"

make_tunnel_plan "$TMPD/dep_bad_ca.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/tmp/rogue.pem" false "tcp://10.0.1.30:5000"
assert_fail "DEP-2e: wrong ca_pool rejected" "ca_pool" web1_mgmt_failover_gate_deploy "$TMPD/dep_bad_ca.json"

jq '.resource_changes[0].change.after.config[0].ingress_rule = [{hostname:"*.soleur.ai",service:"http://10.0.1.12:9000"}] + .resource_changes[0].change.after.config[0].ingress_rule' "$TMPD/dep_ok.json" > "$TMPD/dep_wildcard.json"
assert_fail "DEP-2f: wildcard rule ahead of deploy. rejected (first-match)" "first-match" web1_mgmt_failover_gate_deploy "$TMPD/dep_wildcard.json"

jq '.resource_changes[0].change.after.config[0].ingress_rule[0].origin_request[0].origin_server_name = "evil.example"' "$TMPD/dep_ok.json" > "$TMPD/dep_osn.json"
assert_fail "DEP-2g: forbidden origin_server_name override rejected" "origin_request override" web1_mgmt_failover_gate_deploy "$TMPD/dep_osn.json"

# Must-PASS Terraform SDKv2 shape: unset origin_request attributes materialize as "" / false
jq '.resource_changes[0].change.after.config[0].ingress_rule[0].origin_request[0] += {"origin_server_name":"","http_host_header":"","bastion_mode":false,"proxy_type":""}' \
  "$TMPD/dep_ok.json" > "$TMPD/dep_sdkv2_empty.json"
assert_ok "DEP-1b (SDKv2 realistic shape): empty-string/false origin_request defaults pass" "PASS route=MGMT_DEPLOY" web1_mgmt_failover_gate_deploy "$TMPD/dep_sdkv2_empty.json"

# MGMT_DEPLOY cross-route immutability (cannot flip ssh. off bastion) + 0-change no-op requires live readback
make_tunnel_plan "$TMPD/dep_ssh_peer.json" '["update"]' "ssh://10.0.1.12:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "DEP-2h: MGMT_DEPLOY with ssh. off bastion rejected" "requires ssh. at bastion" web1_mgmt_failover_gate_deploy "$TMPD/dep_ssh_peer.json"

make_tunnel_plan "$TMPD/dep_noop.json" '["no-op"]' "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_live_tunnel_cfg "$TMPD/live_dep_web2.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "DEP-2i: 0-change no-op MGMT_DEPLOY without live readback rejected" "requires readable live tunnel readback" web1_mgmt_failover_gate_deploy "$TMPD/dep_noop.json"
assert_ok "DEP-1c: 0-change no-op MGMT_DEPLOY with matching live readback -> ALREADY_CONVERGED" "ALREADY_CONVERGED route=MGMT_DEPLOY" web1_mgmt_failover_gate_deploy "$TMPD/dep_noop.json" "10.0.1.11" "$TMPD/live_dep_web2.json"

echo "=== 3b. Per-host deploy rules in both saved-plan gates (#12868) ==="
# Each case edits the PLAN copy and the LIVE copy of one rule, so the two readers
# cannot drift apart. `PR` / `LR` are the two rule-list paths.
PR='.resource_changes[0].change.after.config[0].ingress_rule'
LR='.result.config.ingress'
make_live_tunnel_cfg "$TMPD/live_host_ok.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"

# host_rule_red <label> <want> <plan-filter> <live-filter>
host_rule_red() {
  local label="$1" want="$2" pf="$3" lf="$4" slug="${1%%:*}"
  assert_fixture_dir "$TMPD"
  jq "$pf" "$TMPD/ssh_update.json" > "$TMPD/${slug}_ssh.json"
  jq "$pf" "$TMPD/dep_ok.json" > "$TMPD/${slug}_dep.json"
  jq "$lf" "$TMPD/live_host_ok.json" > "$TMPD/${slug}_live.json"
  assert_fail "$label [MGMT_SSH plan]" "$want" web1_mgmt_failover_gate_ssh "$TMPD/${slug}_ssh.json"
  assert_fail "$label [MGMT_DEPLOY plan]" "$want" web1_mgmt_failover_gate_deploy "$TMPD/${slug}_dep.json"
  assert_fail "$label [live readback]" "$want" \
    web1_mgmt_verify_tunnel_readback "$TMPD/${slug}_live.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"
}

host_rule_red "HR-1: web-1 and web-2 origins swapped" "deploy-web-1.soleur.ai" \
  "$PR |= ((.[3].service) as \$a | (.[4].service) as \$b | .[3].service = \$b | .[4].service = \$a)" \
  "$LR |= ((.[3].service) as \$a | (.[4].service) as \$b | .[3].service = \$b | .[4].service = \$a)"
host_rule_red "HR-2: only the SECOND host's rule points at the wrong host" "deploy-web-2.soleur.ai" \
  "${PR}[4].service = ${PR}[3].service" "${LR}[4].service = ${LR}[3].service"
host_rule_red "HR-3: second rule for a per-host name after a compliant first" "closed 6-rule" \
  "$PR |= (.[0:5] + [.[4] + {service: \"https://10.0.1.12:9443\"}] + .[5:])" \
  "$LR |= (.[0:5] + [.[4] + {service: \"https://10.0.1.12:9443\"}] + .[5:])"
host_rule_red "HR-4: ca_pool dropped from one per-host rule" "deploy-web-2.soleur.ai" \
  "del(${PR}[4].origin_request[0].ca_pool)" "del(${LR}[4].originRequest.caPool)"
host_rule_red "HR-5: verification off on one per-host rule" "deploy-web-1.soleur.ai" \
  "${PR}[3].origin_request[0].no_tls_verify = true" "${LR}[3].originRequest.noTLSVerify = true"
host_rule_red "HR-6: server-name override on one per-host rule" "deploy-web-2.soleur.ai" \
  "${PR}[4].origin_request[0].origin_server_name = \"evil.example\"" "${LR}[4].originRequest.originServerName = \"evil.example\""
host_rule_red "HR-7: path on a per-host rule" "closed 6-rule" \
  "${PR}[3].path = \"/hooks/deploy\"" "${LR}[3].path = \"/hooks/deploy\""
host_rule_red "HR-8: a per-host rule missing" "closed 6-rule" "del(${PR}[4])" "del(${LR}[4])"
host_rule_red "HR-9: plain-http per-host origin" "deploy-web-1.soleur.ai" \
  "${PR}[3].service |= sub(\"^https\"; \"http\")" "${LR}[3].service |= sub(\"^https\"; \"http\")"

host_rule_red "HR-9a: host-header override on one per-host rule" "deploy-web-2.soleur.ai" \
  "${PR}[4].origin_request[0].http_host_header = \"evil.example\"" "${LR}[4].originRequest.httpHostHeader = \"evil.example\""
host_rule_red "HR-9b: bastion mode on one per-host rule" "deploy-web-1.soleur.ai" \
  "${PR}[3].origin_request[0].bastion_mode = true" "${LR}[3].originRequest.bastionMode = true"
host_rule_red "HR-9c: proxy type on one per-host rule" "deploy-web-2.soleur.ai" \
  "${PR}[4].origin_request[0].proxy_type = \"socks\"" "${LR}[4].originRequest.proxyType = \"socks\""

host_rule_red "HR-9e: bastion mode on the ssh. rule" "forbidden bastion mode or proxy type" \
  "(${PR}[] | select(.hostname == \"ssh.soleur.ai\")).origin_request = [{bastion_mode: true}]" \
  "(${LR}[] | select(.hostname == \"ssh.soleur.ai\")).originRequest = {bastionMode: true}"
host_rule_red "HR-9f: proxy type on the registry. rule" "forbidden bastion mode or proxy type" \
  "(${PR}[] | select(.hostname == \"registry.soleur.ai\")).origin_request = [{proxy_type: \"socks\"}]" \
  "(${LR}[] | select(.hostname == \"registry.soleur.ai\")).originRequest = {proxyType: \"socks\"}"

# A second origin_request block exists only in a plan; the live API has one object per rule.
jq "${PR}[4].origin_request += [${PR}[4].origin_request[0]]" "$TMPD/dep_ok.json" > "$TMPD/HR-9d_dep.json"
assert_fail "HR-9d: a second origin_request block on one per-host rule [MGMT_DEPLOY plan]" "deploy-web-2.soleur.ai" web1_mgmt_failover_gate_deploy "$TMPD/HR-9d_dep.json"

# In a failover deploy. and ssh. move; with deploy. on web-2 the per-host rules stay home.
assert_ok "HR-10 (must-PASS): deploy. on web-2 with both per-host rules on their own hosts" "PASS tunnel_readback" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_host_ok.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

echo "=== 4. Pre-Q MGMT_FALLBACK saved-plan gate + web-2 eligibility ==="
make_fallback_plan "$TMPD/fb_ok.json" '["update"]' "$WEB2_IP" true "$WEB1_IP" "$WEB2_IP"
make_fallback_plan "$TMPD/fb_alt.json" '["update"]' "$WEB2_ALT_IP" true "$WEB1_IP" "$WEB2_ALT_IP"
assert_ok "FB-1a: proxied cloudflare_record.app -> eligible web-2 IPv4 passes" "PASS route=MGMT_FALLBACK" web1_mgmt_failover_gate_fallback "$TMPD/fb_ok.json" "$TMPD/elig_ok.json" "$WEB2_IP"
assert_ok "FB-1b (must-PASS non-canonical): alternative RFC 5737 web-2 IPv4 passes" "ipv4=${WEB2_ALT_IP}" web1_mgmt_failover_gate_fallback "$TMPD/fb_alt.json" "$TMPD/elig_ok.json" "$WEB2_ALT_IP"

# Real -target=cloudflare_record.app shape: web-1/web-2 live ONLY in .prior_state, absent from .resource_changes
jq -nc --arg w1 "$WEB1_IP" --arg w2 "$WEB2_IP" '{
  prior_state: {
    values: {
      root_module: {
        resources: [
          {address: "hcloud_server.web[\"web-1\"]", values: {ipv4_address: $w1}},
          {address: "hcloud_server.web[\"web-2\"]", values: {ipv4_address: $w2}}
        ]
      }
    }
  },
  resource_changes: [
    {
      address: "cloudflare_record.app",
      change: {
        actions: ["update"],
        after: {zone_id: "951ce525552201ec6c696b24251abed7", name: "app", type: "A", proxied: true, content: $w2}
      }
    }
  ]
}' > "$TMPD/fb_prior_state.json"
assert_ok "FB-1c (real -target shape): resolves web-1/web-2 IPv4 from prior_state when absent from resource_changes" "PASS route=MGMT_FALLBACK" web1_mgmt_failover_gate_fallback "$TMPD/fb_prior_state.json" "$TMPD/elig_ok.json" "$WEB2_IP"
assert_fail "FB-1d: manifest target_ipv4 mismatch against plan content rejected" "manifest target_ipv4" web1_mgmt_failover_gate_fallback "$TMPD/fb_prior_state.json" "$TMPD/elig_ok.json" "$WEB2_ALT_IP"

jq '.workspace_read_correctness_pass = false' "$TMPD/elig_ok.json" > "$TMPD/elig_bad_ws.json"
assert_fail "FB-2a: workspace_read_correctness_pass=false rejected" "eligibility" web1_mgmt_failover_gate_fallback "$TMPD/fb_ok.json" "$TMPD/elig_bad_ws.json"

jq '.root_disk_fallback = true' "$TMPD/elig_ok.json" > "$TMPD/elig_root_fb.json"
assert_fail "FB-2b: root_disk_fallback=true rejected" "eligibility" web1_mgmt_failover_gate_fallback "$TMPD/fb_ok.json" "$TMPD/elig_root_fb.json"

jq '. + {"collected_at":"2026-12-23T14:00:00Z\n","valid_until":"2026-12-23T16:00:00Z"}' "$TMPD/elig_ok.json" > "$TMPD/elig_nl_ts.json"
assert_fail "FB-2j: trailing-newline timestamp in eligibility rejected" "timestamp_freshness" web1_mgmt_verify_web2_eligibility "$TMPD/elig_nl_ts.json" "2026-12-23T15:00:00Z"

jq '. + {"collected_at":"2026-12-23T14:00:00Z","valid_until":"9999-99-99T99:99:99Z"}' "$TMPD/elig_ok.json" > "$TMPD/elig_bad_cal.json"
assert_fail "FB-2k: impossible calendar timestamp 9999-99-99 in eligibility rejected" "timestamp_freshness" web1_mgmt_verify_web2_eligibility "$TMPD/elig_bad_cal.json" "2026-12-23T15:00:00Z"

make_fallback_plan "$TMPD/fb_unproxied.json" '["update"]' "$WEB2_IP" false "$WEB1_IP" "$WEB2_IP"
assert_fail "FB-2c: proxied=false rejected" "proxied" web1_mgmt_failover_gate_fallback "$TMPD/fb_unproxied.json" "$TMPD/elig_ok.json"

make_fallback_plan "$TMPD/fb_still_web1.json" '["update"]' "$WEB1_IP" true "$WEB1_IP" "$WEB2_IP"
assert_fail "FB-2d: apex content targeting web-1 IPv4 rejected" "web-2 IPv4" web1_mgmt_failover_gate_fallback "$TMPD/fb_still_web1.json" "$TMPD/elig_ok.json"

jq '.resource_changes += [{address:"cloudflare_load_balancer.app[0]",change:{actions:["update"]}}]' "$TMPD/fb_ok.json" > "$TMPD/fb_lb.json"
assert_fail "FB-2e: extra LB change inside MGMT_FALLBACK rejected" "out-of-scope" web1_mgmt_failover_gate_fallback "$TMPD/fb_lb.json" "$TMPD/elig_ok.json"

# Strict zone_id, after_unknown, deposed prior_state, and 0-change no-op live readback on MGMT_FALLBACK
jq 'del(.resource_changes[2].change.after.zone_id)' "$TMPD/fb_ok.json" > "$TMPD/fb_no_zone.json"
assert_fail "FB-2f: missing zone_id on cloudflare_record.app rejected" "zone_id" web1_mgmt_failover_gate_fallback "$TMPD/fb_no_zone.json" "$TMPD/elig_ok.json"

jq '.resource_changes[2].change.after_unknown = {"content": true}' "$TMPD/fb_ok.json" > "$TMPD/fb_unk.json"
assert_fail "FB-2g: after_unknown.content=true on cloudflare_record.app rejected" "after_unknown" web1_mgmt_failover_gate_fallback "$TMPD/fb_unk.json" "$TMPD/elig_ok.json"

jq '.prior_state.values.root_module.resources[1].deposed_key = "deadbeef"' "$TMPD/fb_prior_state.json" > "$TMPD/fb_deposed.json"
assert_fail "FB-2h: deposed web-2 instance in prior_state rejected" "could not resolve" web1_mgmt_failover_gate_fallback "$TMPD/fb_deposed.json" "$TMPD/elig_ok.json" "$WEB2_IP"

make_fallback_plan "$TMPD/fb_noop.json" '["no-op"]' "$WEB2_IP" true "$WEB1_IP" "$WEB2_IP"
jq -nc --arg ip "$WEB2_IP" '{success:true,result:{zone_id:"951ce525552201ec6c696b24251abed7",name:"app.soleur.ai",type:"A",proxied:true,content:$ip}}' > "$TMPD/apex_live_ok.json"
assert_fail "FB-2i: 0-change no-op MGMT_FALLBACK without live record readback rejected" "requires readable live Cloudflare record readback" web1_mgmt_failover_gate_fallback "$TMPD/fb_noop.json" "$TMPD/elig_ok.json" "$WEB2_IP"
assert_ok "FB-1e: 0-change no-op MGMT_FALLBACK with matching live record readback -> ALREADY_CONVERGED" "ALREADY_CONVERGED route=MGMT_FALLBACK" web1_mgmt_failover_gate_fallback "$TMPD/fb_noop.json" "$TMPD/elig_ok.json" "$WEB2_IP" "$TMPD/apex_live_ok.json"

echo "=== 5. Route-specific partial-failure classification ==="
cat > "$TMPD/routes_all_new.json" <<'EOF'
{
  "routes": {
    "ssh": {"state": "new", "readback": "pass"},
    "deploy": {"state": "new", "readback": "pass"},
    "fallback": {"state": "new", "readback": "pass"}
  },
  "checks": {
    "connector_census": "pass",
    "bastion_ssh_verdict": "pass",
    "deploy_tls_sha_verdict": "pass",
    "registry_ro_verdict": "pass",
    "fallback_eligibility_verdict": "pass"
  }
}
EOF

assert_ok "CLS-1a: all 3 routes new+pass and all 5 checks pass -> READY_FOR_Q" "VERDICT=READY_FOR_Q classification=all_new_verified" web1_mgmt_failover_classify_routes "$TMPD/routes_all_new.json"

jq '.routes.deploy.state = "old" | .routes.fallback.state = "old"' "$TMPD/routes_all_new.json" > "$TMPD/routes_split.json"
assert_fail "CLS-2a: split state (ssh=new, deploy=old, fallback=old) -> HOLD_Q partial_split + implicit_failback=FORBIDDEN" "classification=partial_split" web1_mgmt_failover_classify_routes "$TMPD/routes_split.json"
assert_fail "CLS-2b: split state explicitly forbids implicit failback" "implicit_failback=FORBIDDEN" web1_mgmt_failover_classify_routes "$TMPD/routes_split.json"

jq '.routes.ssh.state = "old" | .routes.deploy.state = "old" | .routes.fallback.state = "old"' "$TMPD/routes_all_new.json" > "$TMPD/routes_old.json"
assert_fail "CLS-2c: all routes still old -> HOLD_Q clean_old" "classification=clean_old" web1_mgmt_failover_classify_routes "$TMPD/routes_old.json"

jq '.checks.deploy_tls_sha_verdict = "fail"' "$TMPD/routes_all_new.json" > "$TMPD/routes_rb_fail.json"
assert_fail "CLS-2d: all routes new but deploy_tls_sha_verdict=fail -> HOLD_Q readback_failed" "classification=readback_failed" web1_mgmt_failover_classify_routes "$TMPD/routes_rb_fail.json"

jq '.routes.fallback.state = "unknown"' "$TMPD/routes_all_new.json" > "$TMPD/routes_unk.json"
assert_fail "CLS-2e: unknown route state -> HOLD_Q unknown_state" "classification=unknown_state" web1_mgmt_failover_classify_routes "$TMPD/routes_unk.json"

jq '.routes.ssh.readback = "fail" | .routes.deploy.state = "old" | .routes.fallback.state = "old"' "$TMPD/routes_all_new.json" > "$TMPD/routes_moved_fail.json"
assert_fail "CLS-2f: mutated route with failed readback still reported in moved=ssh" "moved=ssh" web1_mgmt_failover_classify_routes "$TMPD/routes_moved_fail.json"

jq '.checks.connector_census = "fail"' "$TMPD/routes_old.json" > "$TMPD/routes_old_chkfail.json"
assert_fail "CLS-2g: all old routes with failing connector_census -> readback_failed (not clean_old)" "classification=readback_failed" web1_mgmt_failover_classify_routes "$TMPD/routes_old_chkfail.json"

echo "=== 6. Authenticated surviving-target readback verifiers ==="
make_live_tunnel_cfg "$TMPD/live_all_ok.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_ok "RB-1a: live tunnel readback passes on bastion + web-2:9443 + registry" "PASS tunnel_readback" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_all_ok.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"
make_live_tunnel_cfg "$TMPD/live_bad_dep.json" "ssh://10.0.1.70:22" "https://10.0.1.20:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "RB-1b: live tunnel readback rejects deploy pointing to 10.0.1.20" "deploy." \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_bad_dep.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

jq '.result.config.originRequest = "not-an-object"' "$TMPD/live_all_ok.json" > "$TMPD/live_bad_or.json"
assert_fail "RB-1c: non-object config.originRequest fails closed in tunnel readback" "config originRequest read failed" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_bad_or.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

jq '.result.config.ingress[1].path = "/break"' "$TMPD/live_all_ok.json" > "$TMPD/live_ssh_path.json"
assert_fail "RB-1d: path-scoped live ssh.soleur.ai rejected in tunnel readback" "closed 6-rule" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_ssh_path.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

jq '.result.config.ingress = [{hostname:"*.soleur.ai",service:"ssh://10.0.1.12:22"}] + .result.config.ingress' "$TMPD/live_all_ok.json" > "$TMPD/live_shadow.json"
assert_fail "RB-1e: extra/shadowing live ingress rule rejected in tunnel readback" "closed 6-rule" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_shadow.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

jq '.result.config.ingress = [.result.config.ingress[0], {hostname:"SSH.soleur.ai",service:"ssh://10.0.1.12:22"}, .result.config.ingress[2:][]]' "$TMPD/live_all_ok.json" > "$TMPD/live_case_ssh.json"
assert_fail "RB-1f: case-variant SSH.soleur.ai rejected in tunnel readback" "closed 6-rule" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_case_ssh.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

CONN_OK=$(jq -nc --arg a "$UUID_A" --arg b "$UUID_B" '{success:true,result:[{id:"c1",features:["postquantum"],conns:[{id:"x1",colo_name:"hel01",client_version:"2026.10.4",client_id:$a}]},{id:"c2",features:["postquantum"],conns:[{id:"x2",colo_name:"fra01",client_version:"2026.10.4",client_id:$b}]}]}')
assert_ok "RB-2a: connector census readback passes against committed lockfile" "PASS live=2" \
  web1_mgmt_verify_connector_census 200 "$CONN_OK" "$LOCK_FILE" "${UUID_A},${UUID_B}"
assert_fail "RB-2b: connector census readback holds on HTTP 500" "HOLD reason=census_unavailable" \
  web1_mgmt_verify_connector_census 500 "$CONN_OK" "$LOCK_FILE" "${UUID_A},${UUID_B}"

cat > "$TMPD/dial_ok.log" <<'EOF'
SOLEUR_JUMP_DIAL v=1 holder=bastion target=jump host=10.0.1.70 banner=ok hostkey=ok
SOLEUR_JUMP_DIAL v=1 holder=bastion target=web-2 host=10.0.1.11 banner=ok hostkey=ok
SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=2 ok=2
EOF
assert_ok "RB-3a: pinned SOLEUR_JUMP_DIAL bastion PASS accepted" "PASS bastion_ssh" web1_mgmt_verify_bastion_ssh_verdict "$TMPD/dial_ok.log"

sed 's/SOLEUR_JUMP_DIAL/SOLEUR_JUMP_REHEARSAL/g' "$TMPD/dial_ok.log" > "$TMPD/dial_reh.log"
assert_fail "RB-3b: SOLEUR_JUMP_REHEARSAL rejected as bastion SSH verdict" "SOLEUR_JUMP_DIAL" web1_mgmt_verify_bastion_ssh_verdict "$TMPD/dial_reh.log"

sed 's/hostkey=ok/hostkey=mismatch/' "$TMPD/dial_ok.log" > "$TMPD/dial_mm.log"
assert_fail "RB-3c: hostkey=mismatch rejected" "mismatch" web1_mgmt_verify_bastion_ssh_verdict "$TMPD/dial_mm.log"

cat > "$TMPD/dial_gha_ok.log" <<'EOF'
jump-dial	Run probe	2026-12-23T14:00:01.1234567Z SOLEUR_JUMP_DIAL v=1 holder=bastion target=jump host=10.0.1.70 banner=ok hostkey=ok
jump-dial	Run probe	2026-12-23T14:00:02.1234567Z SOLEUR_JUMP_DIAL v=1 holder=bastion target=web-2 host=10.0.1.11 banner=ok hostkey=ok
jump-dial	Run probe	2026-12-23T14:00:03.1234567Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=2 ok=2
EOF
assert_ok "RB-3d: GHA timestamp/tab-prefixed SOLEUR_JUMP_DIAL PASS accepted" "PASS bastion_ssh" web1_mgmt_verify_bastion_ssh_verdict "$TMPD/dial_gha_ok.log"

cat > "$TMPD/dial_jump_only.log" <<'EOF'
SOLEUR_JUMP_DIAL v=1 holder=bastion target=jump host=10.0.1.70 banner=ok hostkey=ok
SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=1 ok=1
EOF
assert_fail "RB-3e: jump-only SOLEUR_JUMP_DIAL (targets=1, no downstream target) rejected" "insufficient target count" web1_mgmt_verify_bastion_ssh_verdict "$TMPD/dial_jump_only.log"

printf '{"host_id":"web-2","build_sha":"%s"}\n' "$BUILD_SHA" > "$TMPD/dep_status_ok.json"
printf '{"host_id":"web-3","build_sha":"%s"}\n' "$BUILD_SHA" > "$TMPD/dep_status_peer.json"
printf '{"host_id":"web-2","build_sha":"0000000000000000000000000000000000000000"}\n' > "$TMPD/dep_status_badsha.json"
assert_ok "RB-4a: web-2 deploy TLS 1.3 + exact build_sha + host_id passes" "PASS web2_deploy" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_ok.json" "$BUILD_SHA" "web-2" "tls13_verified"
assert_fail "RB-4b: non-web-2 host_id rejected for web-2 deploy readback" "host_id" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_peer.json" "$BUILD_SHA" "web-2" "tls13_verified"
assert_fail "RB-4c: wrong build_sha rejected" "build_sha" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_badsha.json" "$BUILD_SHA" "web-2" "tls13_verified"
assert_fail "RB-4d: unauthenticated/downgraded TLS rejected" "tls13_verified" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_ok.json" "$BUILD_SHA" "web-2" "tls12_or_unverified"

printf '{"repositories":["soleur-web-platform"]}\n' > "$TMPD/reg_ok.json"
printf '{"errors":[{"code":"UNAUTHORIZED"}]}\n' > "$TMPD/reg_err.json"
assert_ok "RB-5a: read-only registry check passes on 10.0.1.30:5000 HTTP 200" "PASS registry_readonly" \
  web1_mgmt_verify_registry_readonly 200 "$TMPD/reg_ok.json" "tcp://10.0.1.30:5000"
assert_fail "RB-5b: registry HTTP 503 rejected" "HTTP 200" \
  web1_mgmt_verify_registry_readonly 503 "$TMPD/reg_ok.json" "tcp://10.0.1.30:5000"
assert_fail "RB-5c: registry HTTP 200 without repositories array rejected" "repositories array" \
  web1_mgmt_verify_registry_readonly 200 "$TMPD/reg_err.json" "tcp://10.0.1.30:5000"

jq -nc --arg ip "$WEB2_IP" '{success:true,result:{name:"app.soleur.ai",type:"A",proxied:true,content:$ip}}' > "$TMPD/apex_ok.json"
jq -nc --arg ip "$WEB1_IP" '{success:true,result:{name:"app.soleur.ai",type:"A",proxied:true,content:$ip}}' > "$TMPD/apex_w1.json"
assert_ok "RB-6a: apex fallback readback passes on proxied web-2 IPv4 + eligibility" "PASS apex_fallback" \
  web1_mgmt_verify_apex_fallback_readback "$TMPD/apex_ok.json" "$WEB2_IP" "$WEB1_IP" "$TMPD/elig_ok.json"
assert_fail "RB-6b: apex fallback pointing to old web-1 IPv4 rejected" "does not match expected web-2" \
  web1_mgmt_verify_apex_fallback_readback "$TMPD/apex_w1.json" "$WEB2_IP" "$WEB1_IP" "$TMPD/elig_ok.json"

echo "=== 7. Terraform HCL constant parity check ==="
CASES=$((CASES + 1))
if [[ "$WMFG_PRIMARY_PRIVATE_IP" =~ ^10\.0\.1\.[0-9]{1,3}$ ]] \
   && [[ "$WMFG_WEB1_DEPLOY_SERVICE" == "https://${WMFG_PRIMARY_PRIVATE_IP}:9443" ]] \
   && grep -q 'bastion_private_ip *= *"10.0.1.70"' "$REPO_ROOT/apps/web-platform/infra/bastion.tf" \
   && grep -q 'private_ip *= *"10.0.1.11"' "$REPO_ROOT/apps/web-platform/infra/variables.tf" \
   && grep -q 'registry_private_ip *= *"10.0.1.30"' "$REPO_ROOT/apps/web-platform/infra/zot-registry.tf" \
   && grep -q '/etc/soleur/webhook-tls-ca.pem' "$REPO_ROOT/apps/web-platform/infra/tunnel.tf"; then
  pass "PAR-1: gate constants match apps/web-platform/infra/{bastion,variables,zot-registry,tunnel}.tf"
else
  fail "PAR-1: gate constants drifted from apps/web-platform/infra/*.tf"
fi

echo "=== 8. Library-copy mutation controls (cmp-verified) ==="
sed 's/WMFG_WEB2_PRIVATE_IP="10.0.1.11"/WMFG_WEB2_PRIVATE_IP="10.0.1.20"/' "$GATE_LIB" > "$TMPD/mut_lib_ip.sh"
CASES=$((CASES + 1))
if ! cmp -s "$GATE_LIB" "$TMPD/mut_lib_ip.sh"; then
  mut_rc=0
  mut_out=""
  mut_out=$( ( source "$TMPD/mut_lib_ip.sh"; web1_mgmt_failover_gate_deploy "$TMPD/dep_ok.json" ) 2>&1 ) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"https://10.0.1.20:9443"* ]]; then
    pass "MUT-1a: library mutant flipping WMFG_WEB2_PRIVATE_IP to 10.0.1.20 fails canonical test with exact 10.0.1.20 mismatch"
  else
    fail "MUT-1a: expected rc=1 + 10.0.1.20 mismatch, got rc=$mut_rc out='$mut_out'"
  fi
else
  fail "MUT-1a: mutant did not alter library"
fi

sed 's/implicit_failback=FORBIDDEN/implicit_failback=ALLOWED/' "$GATE_LIB" > "$TMPD/mut_lib_fb.sh"
CASES=$((CASES + 1))
if ! cmp -s "$GATE_LIB" "$TMPD/mut_lib_fb.sh"; then
  mut_rc=0
  mut_out=""
  mut_out=$( ( source "$TMPD/mut_lib_fb.sh"; web1_mgmt_failover_classify_routes "$TMPD/routes_split.json" ) 2>&1 ) || mut_rc=$?
  if [[ "$mut_rc" -eq 1 && "$mut_out" == *"implicit_failback=ALLOWED"* && "$mut_out" != *"implicit_failback=FORBIDDEN"* ]]; then
    pass "MUT-1b: library mutant weakening implicit_failback=FORBIDDEN caught with exact divergence"
  else
    fail "MUT-1b: unexpected mutant behavior (rc=$mut_rc out='$mut_out')"
  fi
else
  fail "MUT-1b: mutant did not alter library"
fi

# The per-host loop must refuse when it checked nothing (an emptied host table).
sed 's/^WMFG_HOST_DEPLOY_ROUTES=.*/WMFG_HOST_DEPLOY_ROUTES=()/' "$GATE_LIB" > "$TMPD/mut_lib_hosts.sh"
for mut_case in "MUT-1c plan web1_mgmt_failover_gate_ssh $TMPD/ssh_update.json" \
                "MUT-1d live web1_mgmt_verify_tunnel_readback $TMPD/live_host_ok.json ssh://10.0.1.70:22 https://10.0.1.11:9443"; do
  read -r mut_id mut_side mut_fn mut_args <<<"$mut_case"
  CASES=$((CASES + 1))
  mut_rc=0
  mut_out=""
  # shellcheck disable=SC2086  # mut_args is a deliberate word list
  mut_out=$( ( source "$TMPD/mut_lib_hosts.sh"; "$mut_fn" $mut_args ) 2>&1 ) || mut_rc=$?
  if ! cmp -s "$GATE_LIB" "$TMPD/mut_lib_hosts.sh" && [[ "$mut_rc" -ne 0 && "$mut_out" == *"checked 0 of 2 per-host"* ]]; then
    pass "$mut_id: $mut_side reader refuses when the per-host loop checks zero hosts"
  else
    fail "$mut_id: $mut_side reader accepted an empty per-host loop (rc=$mut_rc out='$mut_out')"
  fi
done

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
