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
    /|//|/.) printf 'FATAL: fixture dir %s resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

PASS=0
FAIL=0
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
  MIN_CASES=50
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
BUILD_SHA="4e09dd722d3d7679e902dd8a3faa91a9ceb3b159"
UUID_A="a9366575-0891-4b21-9270-7b3601c914ac"
UUID_B="d2f0c18b-c476-4d94-b26b-96d1a536001a"

make_tunnel_plan() {
  local out="$1" actions="$2" ssh_svc="$3" deploy_svc="$4" ca_pool="$5" no_tls="$6" reg_svc="$7"
  jq -nc --argjson act "$actions" --arg ssh "$ssh_svc" --arg dep "$deploy_svc" \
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
  jq -nc --arg ssh "$ssh_svc" --arg dep "$deploy_svc" \
    --arg ca "$ca_pool" --argjson ntv "$no_tls" --arg reg "$reg_svc" '{
    success: true,
    result: {
      config: {
        ingress: [
          {hostname: "deploy.soleur.ai", service: $dep, originRequest: {caPool: $ca, noTLSVerify: $ntv}},
          {hostname: "ssh.soleur.ai", service: $ssh, originRequest: {}},
          {hostname: "registry.soleur.ai", service: $reg, originRequest: {}},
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
make_tunnel_plan "$TMPD/ssh_update.json" '["update"]' "ssh://10.0.1.70:22" "https://10.0.1.10:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_tunnel_plan "$TMPD/ssh_noop.json" '["no-op"]' "ssh://10.0.1.70:22" "https://10.0.1.10:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_live_tunnel_cfg "$TMPD/live_ssh_bastion.json" "ssh://10.0.1.70:22" "https://10.0.1.10:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
make_live_tunnel_cfg "$TMPD/live_ssh_web1.json" "ssh://10.0.1.10:22" "https://10.0.1.10:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"

assert_ok "SSH-1a: transition update to ssh://10.0.1.70:22 passes" "PASS route=MGMT_SSH" web1_mgmt_failover_gate_ssh "$TMPD/ssh_update.json"
assert_ok "SSH-1b (must-PASS #14397): 0-change no-op plan + live bastion readback -> ALREADY_CONVERGED" "ALREADY_CONVERGED route=MGMT_SSH" web1_mgmt_failover_gate_ssh "$TMPD/ssh_noop.json" "$TMPD/live_ssh_bastion.json"
assert_fail "SSH-1c (CTO Item 4): 0-change no-op plan WITHOUT live readback fails closed" "live tunnel readback required" web1_mgmt_failover_gate_ssh "$TMPD/ssh_noop.json"
assert_fail "SSH-1d (CTO Item 4): 0-change no-op plan with contradicting live web-1 readback fails closed" "live ssh. route" web1_mgmt_failover_gate_ssh "$TMPD/ssh_noop.json" "$TMPD/live_ssh_web1.json"

jq '.resource_changes += [{address:"hcloud_server.web[\"web-1\"]",change:{actions:["delete","create"]}}]' "$TMPD/ssh_update.json" > "$TMPD/ssh_extra.json"
assert_fail "SSH-2a: extra unauthorized resource change rejected" "out-of-scope" web1_mgmt_failover_gate_ssh "$TMPD/ssh_extra.json"

make_tunnel_plan "$TMPD/ssh_wrong_ip.json" '["update"]' "ssh://10.0.1.10:22" "https://10.0.1.10:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "SSH-2b: wrong ssh target 10.0.1.10 rejected" "ssh://10.0.1.70:22" web1_mgmt_failover_gate_ssh "$TMPD/ssh_wrong_ip.json"

make_tunnel_plan "$TMPD/ssh_destroy.json" '["delete","create"]' "ssh://10.0.1.70:22" "https://10.0.1.10:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "SSH-2c: replace/destroy action on tunnel config rejected" "must be update" web1_mgmt_failover_gate_ssh "$TMPD/ssh_destroy.json"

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

jq '.resource_changes[0].change.after.config[0].ingress_rule = [{hostname:"*.soleur.ai",service:"http://10.0.1.10:9000"}] + .resource_changes[0].change.after.config[0].ingress_rule' "$TMPD/dep_ok.json" > "$TMPD/dep_wildcard.json"
assert_fail "DEP-2f: wildcard rule ahead of deploy. rejected (first-match)" "first-match" web1_mgmt_failover_gate_deploy "$TMPD/dep_wildcard.json"

jq '.resource_changes[0].change.after.config[0].ingress_rule[0].origin_request[0].origin_server_name = "evil.example"' "$TMPD/dep_ok.json" > "$TMPD/dep_osn.json"
assert_fail "DEP-2g: forbidden origin_server_name override rejected" "origin_request override" web1_mgmt_failover_gate_deploy "$TMPD/dep_osn.json"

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

make_fallback_plan "$TMPD/fb_unproxied.json" '["update"]' "$WEB2_IP" false "$WEB1_IP" "$WEB2_IP"
assert_fail "FB-2c: proxied=false rejected" "proxied" web1_mgmt_failover_gate_fallback "$TMPD/fb_unproxied.json" "$TMPD/elig_ok.json"

make_fallback_plan "$TMPD/fb_still_web1.json" '["update"]' "$WEB1_IP" true "$WEB1_IP" "$WEB2_IP"
assert_fail "FB-2d: apex content targeting web-1 IPv4 rejected" "web-2 IPv4" web1_mgmt_failover_gate_fallback "$TMPD/fb_still_web1.json" "$TMPD/elig_ok.json"

jq '.resource_changes += [{address:"cloudflare_load_balancer.app[0]",change:{actions:["update"]}}]' "$TMPD/fb_ok.json" > "$TMPD/fb_lb.json"
assert_fail "FB-2e: extra LB change inside MGMT_FALLBACK rejected" "out-of-scope" web1_mgmt_failover_gate_fallback "$TMPD/fb_lb.json" "$TMPD/elig_ok.json"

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

echo "=== 6. Authenticated surviving-target readback verifiers ==="
make_live_tunnel_cfg "$TMPD/live_all_ok.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_ok "RB-1a: live tunnel readback passes on bastion + web-2:9443 + registry" "PASS tunnel_readback" \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_all_ok.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"
make_live_tunnel_cfg "$TMPD/live_bad_dep.json" "ssh://10.0.1.70:22" "https://10.0.1.20:9443" "/etc/soleur/webhook-tls-ca.pem" false "tcp://10.0.1.30:5000"
assert_fail "RB-1b: live tunnel readback rejects deploy pointing to 10.0.1.20" "deploy." \
  web1_mgmt_verify_tunnel_readback "$TMPD/live_bad_dep.json" "ssh://10.0.1.70:22" "https://10.0.1.11:9443"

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

printf '{"host_id":"web-2","build_sha":"%s"}\n' "$BUILD_SHA" > "$TMPD/dep_status_ok.json"
printf '{"host_id":"web-1","build_sha":"%s"}\n' "$BUILD_SHA" > "$TMPD/dep_status_w1.json"
printf '{"host_id":"web-2","build_sha":"0000000000000000000000000000000000000000"}\n' > "$TMPD/dep_status_badsha.json"
assert_ok "RB-4a: web-2 deploy TLS 1.3 + exact build_sha + host_id passes" "PASS web2_deploy" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_ok.json" "$BUILD_SHA" "web-2" "tls13_verified"
assert_fail "RB-4b: web-1 host_id rejected for web-2 deploy readback" "host_id" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_w1.json" "$BUILD_SHA" "web-2" "tls13_verified"
assert_fail "RB-4c: wrong build_sha rejected" "build_sha" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_badsha.json" "$BUILD_SHA" "web-2" "tls13_verified"
assert_fail "RB-4d: unauthenticated/downgraded TLS rejected" "tls13_verified" \
  web1_mgmt_verify_web2_deploy_readback 200 "$TMPD/dep_status_ok.json" "$BUILD_SHA" "web-2" "tls12_or_unverified"

printf '{"repositories":["soleur-web-platform"]}\n' > "$TMPD/reg_ok.json"
assert_ok "RB-5a: read-only registry check passes on 10.0.1.30:5000 HTTP 200" "PASS registry_readonly" \
  web1_mgmt_verify_registry_readonly 200 "$TMPD/reg_ok.json" "tcp://10.0.1.30:5000"
assert_fail "RB-5b: registry HTTP 503 rejected" "HTTP 200" \
  web1_mgmt_verify_registry_readonly 503 "$TMPD/reg_ok.json" "tcp://10.0.1.30:5000"

jq -nc --arg ip "$WEB2_IP" '{success:true,result:{name:"app.soleur.ai",type:"A",proxied:true,content:$ip}}' > "$TMPD/apex_ok.json"
jq -nc --arg ip "$WEB1_IP" '{success:true,result:{name:"app.soleur.ai",type:"A",proxied:true,content:$ip}}' > "$TMPD/apex_w1.json"
assert_ok "RB-6a: apex fallback readback passes on proxied web-2 IPv4 + eligibility" "PASS apex_fallback" \
  web1_mgmt_verify_apex_fallback_readback "$TMPD/apex_ok.json" "$WEB2_IP" "$WEB1_IP" "$TMPD/elig_ok.json"
assert_fail "RB-6b: apex fallback pointing to old web-1 IPv4 rejected" "does not match expected web-2" \
  web1_mgmt_verify_apex_fallback_readback "$TMPD/apex_w1.json" "$WEB2_IP" "$WEB1_IP" "$TMPD/elig_ok.json"

echo "=== 7. Library-copy mutation controls (cmp-verified) ==="
sed 's/WMFG_WEB2_PRIVATE_IP="10.0.1.11"/WMFG_WEB2_PRIVATE_IP="10.0.1.20"/' "$GATE_LIB" > "$TMPD/mut_lib_ip.sh"
if ! cmp -s "$GATE_LIB" "$TMPD/mut_lib_ip.sh"; then
  mut_rc=0
  ( source "$TMPD/mut_lib_ip.sh"; web1_mgmt_failover_gate_deploy "$TMPD/dep_ok.json" ) >/dev/null 2>&1 || mut_rc=$?
  if [[ "$mut_rc" -ne 0 ]]; then
    pass "MUT-1a: library mutant flipping WMFG_WEB2_PRIVATE_IP to 10.0.1.20 causes canonical test to fail"
  else
    fail "MUT-1a: library mutant stayed green"
  fi
else
  fail "MUT-1a: mutant did not alter library"
fi

sed 's/implicit_failback=FORBIDDEN/implicit_failback=ALLOWED/' "$GATE_LIB" > "$TMPD/mut_lib_fb.sh"
if ! cmp -s "$GATE_LIB" "$TMPD/mut_lib_fb.sh"; then
  mut_out=""
  mut_out=$( ( source "$TMPD/mut_lib_fb.sh"; web1_mgmt_failover_classify_routes "$TMPD/routes_split.json" ) 2>&1 || true )
  if [[ "$mut_out" != *"implicit_failback=FORBIDDEN"* ]]; then
    pass "MUT-1b: library mutant weakening implicit_failback=FORBIDDEN caught"
  else
    fail "MUT-1b: mutant still printed FORBIDDEN"
  fi
else
  fail "MUT-1b: mutant did not alter library"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
if (( FAIL > 0 )); then
  exit 1
fi
