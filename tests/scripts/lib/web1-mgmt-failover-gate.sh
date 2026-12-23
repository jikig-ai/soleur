# shellcheck shell=bash
# Management failover saved-plan grader, route-specific partial-failure classifier, and
# authenticated surviving-target readback verifiers for web-1 immutable replacement (Ref #14081).
#
# Sourced library — never executed directly, never installs EXIT traps (ADR-129), never runs
# network or Terraform commands. Reuses tests/scripts/lib/plan-gate-preamble.sh,
# scripts/lib/tunnel-config-read.sh, and scripts/tunnel-connector-census.sh.

_WMFG_LIB_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
_WMFG_REPO_ROOT="$(cd -P "${_WMFG_LIB_DIR}/../../.." && pwd -P)"

if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then
  # shellcheck source=./plan-gate-preamble.sh
  source "${_WMFG_LIB_DIR}/plan-gate-preamble.sh"
fi
if ! declare -F tunnel_config_route_services >/dev/null 2>&1; then
  # shellcheck source=../../../scripts/lib/tunnel-config-read.sh
  source "${_WMFG_REPO_ROOT}/scripts/lib/tunnel-config-read.sh"
fi
if ! declare -F connector_census_strict_from_lock >/dev/null 2>&1; then
  # shellcheck source=../../../scripts/tunnel-connector-census.sh
  source "${_WMFG_REPO_ROOT}/scripts/tunnel-connector-census.sh"
fi

# Canonical private IPs & tunnel pins (apps/web-platform/infra/variables.tf, bastion.tf, tunnel.tf).
# 10.0.1.20 is soleur-git-data (git-data.tf), NEVER web-2 (10.0.1.11) — CTO ruling 2026-12-23 Item 1.
WMFG_BASTION_SSH_SERVICE="ssh://10.0.1.70:22"
WMFG_WEB2_PRIVATE_IP="10.0.1.11"
# shellcheck disable=SC2034  # exported canonical constant for sourcing callers
WMFG_WEB2_DEPLOY_SERVICE="https://10.0.1.11:9443"
WMFG_DEPLOY_CA_POOL="/etc/soleur/webhook-tls-ca.pem"
WMFG_REGISTRY_SERVICE="tcp://10.0.1.30:5000"
WMFG_CF_ZONE_ID="951ce525552201ec6c696b24251abed7"

# Negative action filter: anything other than pure no-op/read counts as a mutation.
_WMFG_CHANGES_JQ='[.resource_changes[] | select(.change.actions != ["no-op"] and .change.actions != ["read"])]'

_wmfg_refuse_xtrace() {
  case "$-" in
    *x*)
      printf '[FATAL] web1-mgmt-failover-gate refuses to run under xtrace\n' >&2
      return 78
      ;;
  esac
}

_wmfg_is_ipv4() {
  local ip="${1:-}"
  [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  local a b c d
  IFS=. read -r a b c d <<<"$ip"
  (( 10#$a <= 255 && 10#$b <= 255 && 10#$c <= 255 && 10#$d <= 255 ))
}

# Validate deploy. and registry. baseline invariants inside a tunnel plan's ingress_rule array.
_wmfg_check_tunnel_plan_common_rules() {
  local gate="$1" plan_json="$2"
  local bad_local reg_ok dep_tls_ok
  bad_local=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select((.service // "") | test("(localhost|127\\.0\\.0\\.1|::1)"))] | length' < "$plan_json" 2>/dev/null || echo "")
  reg_ok=$(jq -r --arg reg "$WMFG_REGISTRY_SERVICE" '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select((.hostname // "") | startswith("registry."))]
    | if length == 1 and .[0].service == $reg then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")
  dep_tls_ok=$(jq -r --arg ca "$WMFG_DEPLOY_CA_POOL" '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select((.hostname // "") | startswith("deploy."))]
    | if length == 1
         and ((.[0].service // "") | startswith("https://"))
         and ((.[0].origin_request[0].ca_pool // "") == $ca)
         and (.[0].origin_request[0].no_tls_verify == false)
      then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")

  plan_gate_assert_numeric "$gate" \
    "bad_local=${bad_local}" "reg_ok=${reg_ok}" "dep_tls_ok=${dep_tls_ok}" || return 1

  if (( bad_local != 0 )); then
    echo "::error::${gate}: ABORT — tunnel plan contains localhost/loopback ingress service. NOTHING applied."
    return 1
  fi
  if (( reg_ok != 1 )); then
    echo "::error::${gate}: ABORT — registry. ingress rule missing or drifted from ${WMFG_REGISTRY_SERVICE}. NOTHING applied."
    return 1
  fi
  if (( dep_tls_ok != 1 )); then
    echo "::error::${gate}: ABORT — deploy. TLS pin (https + ca_pool=${WMFG_DEPLOY_CA_POOL} + boolean no_tls_verify=false) missing or weakened. NOTHING applied."
    return 1
  fi
  return 0
}

# web1_mgmt_failover_gate_ssh <plan_json> [live_cfg_json]
# Grades MGMT_SSH saved plan (ssh. -> bastion 10.0.1.70:22).
# Coordinates with open jump-holder PR #14397: a 0-change no-op plan emits ALREADY_CONVERGED
# ONLY when live_cfg_json is provided and confirms live ssh.* == ssh://10.0.1.70:22 (CTO Item 4).
web1_mgmt_failover_gate_ssh() {
  _wmfg_refuse_xtrace || return $?
  local gate="web1_mgmt_failover_gate_ssh"
  local plan_json="${1:-}" live_cfg_json="${2:-}"

  plan_gate_assert_readable "$gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "$gate" "$plan_json" || return 1

  local total_changes tunnel_changes out_of_scope non_update tunnel_present ssh_count ssh_svc
  total_changes=$(jq -r "${_WMFG_CHANGES_JQ} | length" < "$plan_json" 2>/dev/null || echo "")
  tunnel_changes=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address == \"cloudflare_zero_trust_tunnel_cloudflared_config.web\")] | length" < "$plan_json" 2>/dev/null || echo "")
  out_of_scope=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address != \"cloudflare_zero_trust_tunnel_cloudflared_config.web\")] | length" < "$plan_json" 2>/dev/null || echo "")
  non_update=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.change.actions != [\"update\"])] | length" < "$plan_json" 2>/dev/null || echo "")
  tunnel_present=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")] | length' < "$plan_json" 2>/dev/null || echo "")
  ssh_count=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("ssh."))] | length' < "$plan_json" 2>/dev/null || echo "")

  plan_gate_assert_numeric "$gate" \
    "total_changes=${total_changes}" "tunnel_changes=${tunnel_changes}" \
    "out_of_scope=${out_of_scope}" "non_update=${non_update}" \
    "tunnel_present=${tunnel_present}" "ssh_count=${ssh_count}" || return 1

  if (( out_of_scope != 0 )); then
    echo "::error::${gate}: ABORT — ${out_of_scope} out-of-scope resource change(s) in MGMT_SSH plan. NOTHING applied."
    return 1
  fi
  if (( non_update != 0 )); then
    echo "::error::${gate}: ABORT — MGMT_SSH change must be update only (no create/delete/replace/forget). NOTHING applied."
    return 1
  fi
  if (( tunnel_present != 1 )); then
    echo "::error::${gate}: ABORT — cloudflare_zero_trust_tunnel_cloudflared_config.web absent from plan. NOTHING applied."
    return 1
  fi
  if (( ssh_count != 1 )); then
    echo "::error::${gate}: ABORT — expected exactly 1 ssh. ingress rule, got ${ssh_count}. NOTHING applied."
    return 1
  fi

  ssh_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("ssh."))][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  if [[ "$ssh_svc" != "$WMFG_BASTION_SSH_SERVICE" ]]; then
    echo "::error::${gate}: ABORT — ssh. target '${ssh_svc}' != canonical bastion '${WMFG_BASTION_SSH_SERVICE}'. NOTHING applied."
    return 1
  fi

  _wmfg_check_tunnel_plan_common_rules "$gate" "$plan_json" || return 1

  if (( total_changes == 0 )); then
    if [[ -z "$live_cfg_json" || ! -r "$live_cfg_json" ]]; then
      echo "::error::${gate}: ABORT — 0-change no-op plan requires readable live tunnel readback (live tunnel readback required to confirm #14397 convergence). NOTHING applied."
      return 1
    fi
    local live_cnt live_svc
    live_cnt=$(tunnel_config_route_count "$live_cfg_json" "ssh" 2>/dev/null || echo "")
    live_svc=$(tunnel_config_route_services "$live_cfg_json" "ssh" 2>/dev/null || echo "")
    if [[ "$live_cnt" != "1" || "$live_svc" != "$WMFG_BASTION_SSH_SERVICE" ]]; then
      echo "::error::${gate}: ABORT — live ssh. route count='${live_cnt}' service='${live_svc}' contradicts ${WMFG_BASTION_SSH_SERVICE}. NOTHING applied."
      return 1
    fi
    echo "ALREADY_CONVERGED route=MGMT_SSH service=${WMFG_BASTION_SSH_SERVICE}"
    return 0
  fi

  if (( total_changes != 1 || tunnel_changes != 1 )); then
    echo "::error::${gate}: ABORT — expected 1 tunnel config update, got total=${total_changes} tunnel=${tunnel_changes}. NOTHING applied."
    return 1
  fi

  echo "PASS route=MGMT_SSH mode=transition service=${WMFG_BASTION_SSH_SERVICE}"
  return 0
}

# web1_mgmt_failover_gate_deploy <plan_json> [expected_web2_ip]
# Grades MGMT_DEPLOY saved plan (deploy. -> web-2 https://10.0.1.11:9443 with ca_pool and
# literal boolean no_tls_verify=false). Explicitly rejects 10.0.1.20 (git-data).
web1_mgmt_failover_gate_deploy() {
  _wmfg_refuse_xtrace || return $?
  local gate="web1_mgmt_failover_gate_deploy"
  local plan_json="${1:-}" expected_ip="${2:-$WMFG_WEB2_PRIVATE_IP}"

  plan_gate_assert_readable "$gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "$gate" "$plan_json" || return 1

  if [[ "$expected_ip" != "10.0.1.11" ]]; then
    echo "::error::${gate}: ABORT — expected_web2_ip '${expected_ip}' must be canonical web-2 10.0.1.11 (10.0.1.20 is git-data). NOTHING applied."
    return 1
  fi
  local want_service="https://${expected_ip}:9443"

  local total_changes out_of_scope non_update tunnel_present dep_count dep_svc dep_ca dep_ntv_ok dep_bad_override first_match_ok
  total_changes=$(jq -r "${_WMFG_CHANGES_JQ} | length" < "$plan_json" 2>/dev/null || echo "")
  out_of_scope=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address != \"cloudflare_zero_trust_tunnel_cloudflared_config.web\")] | length" < "$plan_json" 2>/dev/null || echo "")
  non_update=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.change.actions != [\"update\"])] | length" < "$plan_json" 2>/dev/null || echo "")
  tunnel_present=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")] | length' < "$plan_json" 2>/dev/null || echo "")
  dep_count=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("deploy."))] | length' < "$plan_json" 2>/dev/null || echo "")
  dep_ntv_ok=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("deploy."))][0] | if (.origin_request[0].no_tls_verify | type == "boolean") and (.origin_request[0].no_tls_verify == false) then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")
  dep_bad_override=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("deploy."))][0] | (.origin_request[0] // {}) as $o | [($o.origin_server_name // empty), ($o.http_host_header // empty), ($o.bastion_mode // empty), ($o.proxy_type // empty)] | length' < "$plan_json" 2>/dev/null || echo "")
  first_match_ok=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule // [] | to_entries[]
     | select((.value.hostname // "") as $n
              | $n == "" or ($n | ascii_downcase) == "deploy.soleur.ai"
                or (($n | startswith("*")) and ("deploy.soleur.ai" | endswith($n[1:] | ascii_downcase)))
                or ($n | explode | any(. > 127)))]
    | if (length > 0) and ((.[0].value.hostname // "") == "deploy.soleur.ai") then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")

  plan_gate_assert_numeric "$gate" \
    "total_changes=${total_changes}" "out_of_scope=${out_of_scope}" \
    "non_update=${non_update}" "tunnel_present=${tunnel_present}" \
    "dep_count=${dep_count}" "dep_ntv_ok=${dep_ntv_ok}" \
    "dep_bad_override=${dep_bad_override}" "first_match_ok=${first_match_ok}" || return 1

  if (( out_of_scope != 0 )); then
    echo "::error::${gate}: ABORT — ${out_of_scope} out-of-scope resource change(s) in MGMT_DEPLOY plan. NOTHING applied."
    return 1
  fi
  if (( non_update != 0 || total_changes > 1 )); then
    echo "::error::${gate}: ABORT — MGMT_DEPLOY must be at most 1 update on tunnel config. NOTHING applied."
    return 1
  fi
  if (( tunnel_present != 1 || dep_count != 1 )); then
    echo "::error::${gate}: ABORT — expected exactly 1 deploy. ingress rule, got ${dep_count}. NOTHING applied."
    return 1
  fi
  if (( first_match_ok != 1 )); then
    echo "::error::${gate}: ABORT — first-match ordering violated for deploy.soleur.ai. NOTHING applied."
    return 1
  fi
  if (( dep_ntv_ok != 1 )); then
    echo "::error::${gate}: ABORT — deploy. origin_request.no_tls_verify must be literal boolean false. NOTHING applied."
    return 1
  fi
  if (( dep_bad_override != 0 )); then
    echo "::error::${gate}: ABORT — forbidden origin_request override present on deploy. rule. NOTHING applied."
    return 1
  fi

  dep_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("deploy."))][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  dep_ca=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") | startswith("deploy."))][0].origin_request[0].ca_pool // ""' < "$plan_json" 2>/dev/null || echo "")

  if [[ "$dep_svc" != "$want_service" ]]; then
    echo "::error::${gate}: ABORT — deploy. service '${dep_svc}' != canonical '${want_service}'. NOTHING applied."
    return 1
  fi
  if [[ "$dep_ca" != "$WMFG_DEPLOY_CA_POOL" ]]; then
    echo "::error::${gate}: ABORT — deploy. ca_pool '${dep_ca}' != '${WMFG_DEPLOY_CA_POOL}'. NOTHING applied."
    return 1
  fi

  _wmfg_check_tunnel_plan_common_rules "$gate" "$plan_json" || return 1

  echo "PASS route=MGMT_DEPLOY service=${want_service}"
  return 0
}

# web1_mgmt_verify_web2_eligibility <eligibility_json>
# Fail-closed verifier for the complete web-2 read-only serve-gate chain.
web1_mgmt_verify_web2_eligibility() {
  _wmfg_refuse_xtrace || return $?
  local elig_json="${1:-}"
  if [[ -z "$elig_json" || ! -r "$elig_json" ]]; then
    echo "::error::web1_mgmt_verify_web2_eligibility: ABORT — eligibility file absent or unreadable."
    return 1
  fi
  local ok
  ok=$(jq -r '
    if (type != "object") then "0"
    elif (.legal_audit_pass == true)
      and (.lb_weight_gate_marker_pass == true)
      and (.relay_bind_probe_pass == true)
      and (.per_instance_soak_pass == true)
      and (.git_data_luks_prereq_pass == true)
      and (.deep_workspace_ready == true)
      and (.workspace_read_correctness_pass == true)
      and (.freshness_ok == true)
      and (.root_disk_fallback == false)
      and (.holder_health_verdict == "PASS")
      and ((.lease_generation | type) == "string" and (.lease_generation | length) > 0)
      and (.mapper_device == "/dev/mapper/workspaces")
    then "1" else "0" end' < "$elig_json" 2>/dev/null || echo "0")
  if [[ "$ok" != "1" ]]; then
    echo "::error::web1_mgmt_verify_web2_eligibility: ABORT — web-2 eligibility chain incomplete or failed (web-2 weight stays 0; HOLD)."
    return 1
  fi
  echo "PASS web2_eligibility=complete"
  return 0
}

# web1_mgmt_failover_gate_fallback <plan_json> <eligibility_json> [expected_ipv4]
# Grades pre-Q MGMT_FALLBACK saved plan (proxied cloudflare_record.app -> eligible web-2 IPv4).
# Resolves web-1/web-2 IPv4s from .prior_state.values.root_module.resources[] first (for
# -target=cloudflare_record.app plans where non-targeted hosts are absent from .resource_changes[]),
# falling back to .resource_changes[] no-op rows for minimal unit fixtures.
web1_mgmt_failover_gate_fallback() {
  _wmfg_refuse_xtrace || return $?
  local gate="web1_mgmt_failover_gate_fallback"
  local plan_json="${1:-}" elig_json="${2:-}" expected_ipv4="${3:-}"

  web1_mgmt_verify_web2_eligibility "$elig_json" >/dev/null || {
    echo "::error::${gate}: ABORT — pre-Q web-2 eligibility gate failed. NOTHING applied."
    return 1
  }

  plan_gate_assert_readable "$gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "$gate" "$plan_json" || return 1

  local total_changes out_of_scope non_update app_present
  total_changes=$(jq -r "${_WMFG_CHANGES_JQ} | length" < "$plan_json" 2>/dev/null || echo "")
  out_of_scope=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address != \"cloudflare_record.app\")] | length" < "$plan_json" 2>/dev/null || echo "")
  non_update=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.change.actions != [\"update\"])] | length" < "$plan_json" 2>/dev/null || echo "")
  app_present=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")] | length' < "$plan_json" 2>/dev/null || echo "")

  plan_gate_assert_numeric "$gate" \
    "total_changes=${total_changes}" "out_of_scope=${out_of_scope}" \
    "non_update=${non_update}" "app_present=${app_present}" || return 1

  if (( out_of_scope != 0 )); then
    echo "::error::${gate}: ABORT — ${out_of_scope} out-of-scope resource change(s) in MGMT_FALLBACK plan. NOTHING applied."
    return 1
  fi
  if (( non_update != 0 || total_changes > 1 || app_present != 1 )); then
    echo "::error::${gate}: ABORT — MGMT_FALLBACK must be update/no-op on cloudflare_record.app only. NOTHING applied."
    return 1
  fi

  local web1_ip web2_ip rec_name rec_type rec_proxied rec_content rec_zone
  web1_ip=$(jq -r '
    ([.prior_state.values.root_module.resources[]? | select(.address == "hcloud_server.web[\"web-1\"]")][0].values.ipv4_address)
    // ([.resource_changes[] | select(.address == "hcloud_server.web[\"web-1\"]" and .change.actions == ["no-op"])][0].change.after.ipv4_address)
    // ""' < "$plan_json" 2>/dev/null || echo "")
  web2_ip=$(jq -r '
    ([.prior_state.values.root_module.resources[]? | select(.address == "hcloud_server.web[\"web-2\"]")][0].values.ipv4_address)
    // ([.resource_changes[] | select(.address == "hcloud_server.web[\"web-2\"]" and .change.actions == ["no-op"])][0].change.after.ipv4_address)
    // ""' < "$plan_json" 2>/dev/null || echo "")
  if ! _wmfg_is_ipv4 "$web1_ip" || ! _wmfg_is_ipv4 "$web2_ip" || [[ "$web1_ip" == "$web2_ip" ]]; then
    echo "::error::${gate}: ABORT — could not resolve distinct web-1/web-2 IPv4s from prior_state or no-op plan rows (web1='${web1_ip}' web2='${web2_ip}'). NOTHING applied."
    return 1
  fi

  rec_name=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")][0].change.after.name // ""' < "$plan_json" 2>/dev/null || echo "")
  rec_type=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")][0].change.after.type // ""' < "$plan_json" 2>/dev/null || echo "")
  rec_proxied=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")][0].change.after.proxied | if type == "boolean" and . == true then "true" else "false" end' < "$plan_json" 2>/dev/null || echo "false")
  rec_content=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")][0].change.after.content // ""' < "$plan_json" 2>/dev/null || echo "")
  rec_zone=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")][0].change.after.zone_id // ""' < "$plan_json" 2>/dev/null || echo "")

  if [[ "$rec_name" != "app" || "$rec_type" != "A" || "$rec_proxied" != "true" ]]; then
    echo "::error::${gate}: ABORT — cloudflare_record.app must remain proxied A record for 'app' (got name='${rec_name}' type='${rec_type}' proxied='${rec_proxied}'). NOTHING applied."
    return 1
  fi
  if [[ -n "$rec_zone" && "$rec_zone" != "$WMFG_CF_ZONE_ID" ]]; then
    echo "::error::${gate}: ABORT — cloudflare_record.app zone_id '${rec_zone}' != '${WMFG_CF_ZONE_ID}'. NOTHING applied."
    return 1
  fi
  if [[ "$rec_content" != "$web2_ip" || "$rec_content" == "$web1_ip" ]]; then
    echo "::error::${gate}: ABORT — cloudflare_record.app content '${rec_content}' does not match web-2 IPv4 '${web2_ip}'. NOTHING applied."
    return 1
  fi
  if [[ -n "$expected_ipv4" && "$rec_content" != "$expected_ipv4" ]]; then
    echo "::error::${gate}: ABORT — cloudflare_record.app content '${rec_content}' != manifest target_ipv4 '${expected_ipv4}'. NOTHING applied."
    return 1
  fi

  echo "PASS route=MGMT_FALLBACK target=web-2 ipv4=${web2_ip}"
  return 0
}

# web1_mgmt_failover_classify_routes <state_json>
# Classifies ssh., deploy., and fallback routes + authenticated readbacks; returns 0 ONLY on
# READY_FOR_Q (all 3 new+pass and all 5 checks pass), else returns 1 with HOLD_Q and explicit
# roll-forward/rollback criteria (implicit_failback=FORBIDDEN).
web1_mgmt_failover_classify_routes() {
  _wmfg_refuse_xtrace || return $?
  local state_json="${1:-}"
  if [[ -z "$state_json" || ! -r "$state_json" ]]; then
    echo "VERDICT=HOLD_Q classification=unknown_state moved=none unmoved=none failed=state_unreadable roll_forward=capture_fresh_route_state rollback=none implicit_failback=FORBIDDEN"
    return 1
  fi

  local parsed
  parsed=$(jq -r '
    def ok_s: . == "old" or . == "new" or . == "partial" or . == "unknown";
    def ok_r: . == "pass" or . == "fail" or . == "unknown";
    if (type != "object") or (.routes | type != "object") or (.checks | type != "object") then
      "INVALID"
    elif ([.routes | keys[] ] | sort) != ["deploy","fallback","ssh"]
      or ([.checks | keys[] ] | sort) != ["bastion_ssh_verdict","connector_census","deploy_tls_sha_verdict","fallback_eligibility_verdict","registry_ro_verdict"]
    then
      "INVALID"
    elif (all(.routes[]; (.state | ok_s) and (.readback | ok_r)) | not)
      or (all(.checks[]; ok_r) | not)
    then
      "INVALID"
    else
      .routes as $rt | .checks as $ck |
      ([ "ssh", "deploy", "fallback" ] | map(select($rt[.].state == "new" and $rt[.].readback == "pass"))) as $moved |
      ([ "ssh", "deploy", "fallback" ] | map(select($rt[.].state == "old"))) as $unmoved |
      ([ "ssh", "deploy", "fallback" ] | map(select($rt[.].state == "partial" or $rt[.].state == "unknown" or $rt[.].readback != "pass"))) as $rfail |
      ([ "connector_census", "bastion_ssh_verdict", "deploy_tls_sha_verdict", "registry_ro_verdict", "fallback_eligibility_verdict" ] | map(select($ck[.] != "pass"))) as $cfail |
      ($rfail + $cfail | unique) as $failed |
      if ($moved | length) == 3 and ($cfail | length) == 0 then
        "READY_FOR_Q|all_new_verified|ssh,deploy,fallback|none|none|proceed_to_Q1|none"
      elif (any($rt[]; .state == "unknown" or .readback == "unknown") or any($ck[]; . == "unknown")) then
        "HOLD_Q|unknown_state|\(if ($moved|length)>0 then ($moved|join(",")) else "none" end)|\(if ($unmoved|length)>0 then ($unmoved|join(",")) else "none" end)|\(if ($failed|length)>0 then ($failed|join(",")) else "none" end)|reprobe_unknown_routes_and_checks_before_new_plan|none_until_classified"
      elif ($unmoved | length) == 3 and (all($rt[]; .state == "old")) then
        "HOLD_Q|clean_old|none|ssh,deploy,fallback|\(if ($failed|length)>0 then ($failed|join(",")) else "none" end)|approve_and_execute_MGMT_SSH_then_MGMT_DEPLOY_then_MGMT_FALLBACK|already_on_old_baseline"
      elif (any($rt[]; .state == "new") and any($rt[]; .state != "new")) or any($rt[]; .state == "partial") then
        "HOLD_Q|partial_split|\(if ($moved|length)>0 then ($moved|join(",")) else "none" end)|\(if ($unmoved|length)>0 then ($unmoved|join(",")) else "none" end)|\(if ($failed|length)>0 then ($failed|join(",")) else "none" end)|complete_remaining_routes_via_new_approved_manifest|revert_moved_routes_via_new_approved_plan_only"
      else
        "HOLD_Q|readback_failed|\(if ($moved|length)>0 then ($moved|join(",")) else "none" end)|\(if ($unmoved|length)>0 then ($unmoved|join(",")) else "none" end)|\(if ($failed|length)>0 then ($failed|join(",")) else "none" end)|remediate_failed_readbacks_and_reverify_before_Q1|revert_via_new_approved_plan_only"
      end
    end' < "$state_json" 2>/dev/null || echo "INVALID")

  if [[ "$parsed" == "INVALID" || -z "$parsed" ]]; then
    echo "VERDICT=HOLD_Q classification=unknown_state moved=none unmoved=none failed=schema_invalid roll_forward=capture_fresh_route_state rollback=none implicit_failback=FORBIDDEN"
    return 1
  fi

  local verdict cls moved unmoved failed rf rb
  IFS='|' read -r verdict cls moved unmoved failed rf rb <<<"$parsed"
  if [[ "$verdict" == "READY_FOR_Q" ]]; then
    echo "VERDICT=READY_FOR_Q classification=${cls} moved=${moved}"
    return 0
  fi
  echo "VERDICT=HOLD_Q classification=${cls} moved=${moved} unmoved=${unmoved} failed=${failed} roll_forward=${rf} rollback=${rb} implicit_failback=FORBIDDEN"
  return 1
}

# --- Authenticated surviving-target readback verifiers ---

# 1. Live tunnel ingress config readback (reuses scripts/lib/tunnel-config-read.sh)
web1_mgmt_verify_tunnel_readback() {
  _wmfg_refuse_xtrace || return $?
  local cfg_json="${1:-}" want_ssh="${2:-}" want_deploy="${3:-}" want_reg="${4:-$WMFG_REGISTRY_SERVICE}"
  if [[ -z "$cfg_json" || ! -r "$cfg_json" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — cfg_json absent or unreadable."
    return 1
  fi
  local ok_json
  ok_json=$(jq -r 'if .success == true and (.result.config.ingress | type) == "array" then "1" else "0" end' < "$cfg_json" 2>/dev/null || echo "0")
  if [[ "$ok_json" != "1" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — malformed tunnel config response."
    return 1
  fi
  local ssh_c ssh_s dep_c dep_s reg_c reg_s dep_ca dep_ntv cfg_ntv fm bad_local
  ssh_c=$(tunnel_config_route_count "$cfg_json" "ssh")
  ssh_s=$(tunnel_config_route_services "$cfg_json" "ssh")
  dep_c=$(tunnel_config_route_count "$cfg_json" "deploy")
  dep_s=$(tunnel_config_route_services "$cfg_json" "deploy")
  reg_c=$(tunnel_config_route_count "$cfg_json" "registry")
  reg_s=$(tunnel_config_route_services "$cfg_json" "registry")
  dep_ca=$(tunnel_config_route_origin_request "$cfg_json" "deploy" "caPool")
  dep_ntv=$(tunnel_config_route_origin_request "$cfg_json" "deploy" "noTLSVerify")
  cfg_ntv=$(tunnel_config_origin_request "$cfg_json" "noTLSVerify")
  fm=$(tunnel_config_first_match "$cfg_json" "deploy.soleur.ai")
  bad_local=$(jq -r '[.result.config.ingress[]? | select((.service // "") | test("(localhost|127\\.0\\.0\\.1|::1)"))] | length' < "$cfg_json" 2>/dev/null || echo "1")

  if [[ "$bad_local" != "0" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — loopback/localhost rule detected."
    return 1
  fi
  if [[ "$ssh_c" != "1" || "$ssh_s" != "$want_ssh" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ssh. count=${ssh_c} service='${ssh_s}' != '${want_ssh}'."
    return 1
  fi
  if [[ "$dep_c" != "1" || "$dep_s" != "$want_deploy" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy. count=${dep_c} service='${dep_s}' != '${want_deploy}'."
    return 1
  fi
  if [[ "$reg_c" != "1" || "$reg_s" != "$want_reg" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — registry. count=${reg_c} service='${reg_s}' != '${want_reg}'."
    return 1
  fi
  if [[ "$dep_ca" != "\"${WMFG_DEPLOY_CA_POOL}\"" || "$dep_ntv" != "false" || "$cfg_ntv" == "true" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy. TLS originRequest pin failed (caPool=${dep_ca} noTLSVerify=${dep_ntv} cfgNoTLSVerify=${cfg_ntv})."
    return 1
  fi
  if [[ "$fm" != *'"hostname":"deploy.soleur.ai"'* ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy.soleur.ai is not first-match (${fm})."
    return 1
  fi
  echo "PASS tunnel_readback ssh=${ssh_s} deploy=${dep_s} registry=${reg_s}"
  return 0
}

# 2. Fail-closed connector census readback (reuses scripts/tunnel-connector-census.sh)
web1_mgmt_verify_connector_census() {
  _wmfg_refuse_xtrace || return $?
  connector_census_strict_from_lock "${1:-}" "${2:-}" "${3:-}" "${4:-}"
}

# 3. Authenticated pinned bastion SSH verdict (consumes SOLEUR_JUMP_DIAL v=1; rejects TOFU/rehearsal)
web1_mgmt_verify_bastion_ssh_verdict() {
  _wmfg_refuse_xtrace || return $?
  local log_file="${1:-}"
  if [[ -z "$log_file" || ! -r "$log_file" ]]; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — jump-dial output absent or unreadable."
    return 1
  fi
  if grep -q 'SOLEUR_JUMP_REHEARSAL' "$log_file"; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — SOLEUR_JUMP_REHEARSAL is not a SOLEUR_JUMP_DIAL live bastion verdict."
    return 1
  fi
  if grep -qE 'hostkey=(mismatch|unpinned|tofu)|banner=(refused|unreachable|kex_closed|fail)|verdict=FAIL' "$log_file"; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — hostkey mismatch or dial failure detected in SOLEUR_JUMP_DIAL log."
    return 1
  fi
  if ! grep -qE '^SOLEUR_JUMP_DIAL v=1 holder=bastion target=jump .*hostkey=ok' "$log_file"; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — missing SOLEUR_JUMP_DIAL holder=bastion target=jump hostkey=ok line."
    return 1
  fi
  if ! grep -qE '^SOLEUR_JUMP_DIAL v=1 holder=bastion target=[^ ]+ .*banner=ok hostkey=ok' "$log_file"; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — missing target banner=ok hostkey=ok line."
    return 1
  fi
  if ! grep -qE '^SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS' "$log_file"; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — missing SOLEUR_JUMP_DIAL holder=bastion verdict=PASS line."
    return 1
  fi
  echo "PASS bastion_ssh holder=bastion pinned=true"
  return 0
}

# 4. Authenticated web-2 deploy TLS 1.3 + exact served build_sha + host_id readback
web1_mgmt_verify_web2_deploy_readback() {
  _wmfg_refuse_xtrace || return $?
  local http_code="${1:-}" body_json="${2:-}" want_sha="${3:-}" want_host="${4:-web-2}" tls_verdict="${5:-}"
  if [[ "$http_code" != "200" ]]; then
    echo "::error::web1_mgmt_verify_web2_deploy_readback: ABORT — expected HTTP 200, got '${http_code}'."
    return 1
  fi
  if [[ "$tls_verdict" != "tls13_verified" ]]; then
    echo "::error::web1_mgmt_verify_web2_deploy_readback: ABORT — expected tls13_verified, got '${tls_verdict}'."
    return 1
  fi
  if ! [[ "$want_sha" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::web1_mgmt_verify_web2_deploy_readback: ABORT — expected 40-hex build_sha, got '${want_sha}'."
    return 1
  fi
  if [[ -z "$body_json" || ! -r "$body_json" ]]; then
    echo "::error::web1_mgmt_verify_web2_deploy_readback: ABORT — deploy_status_json absent or unreadable."
    return 1
  fi
  local got_host got_sha
  got_host=$(jq -r '.host_id // ""' < "$body_json" 2>/dev/null || echo "")
  got_sha=$(jq -r '.build_sha // ""' < "$body_json" 2>/dev/null || echo "")
  if [[ "$got_host" != "$want_host" ]]; then
    echo "::error::web1_mgmt_verify_web2_deploy_readback: ABORT — host_id '${got_host}' != expected '${want_host}'."
    return 1
  fi
  if [[ "$got_sha" != "$want_sha" ]]; then
    echo "::error::web1_mgmt_verify_web2_deploy_readback: ABORT — build_sha '${got_sha}' != expected '${want_sha}'."
    return 1
  fi
  echo "PASS web2_deploy host_id=${got_host} build_sha=${got_sha} tls=tls13_verified"
  return 0
}

# 5. Read-only registry readback verifier
web1_mgmt_verify_registry_readonly() {
  _wmfg_refuse_xtrace || return $?
  local http_code="${1:-}" body_json="${2:-}" endpoint="${3:-}"
  if [[ "$endpoint" != "$WMFG_REGISTRY_SERVICE" ]]; then
    echo "::error::web1_mgmt_verify_registry_readonly: ABORT — registry endpoint '${endpoint}' != '${WMFG_REGISTRY_SERVICE}'."
    return 1
  fi
  if [[ "$http_code" != "200" ]]; then
    echo "::error::web1_mgmt_verify_registry_readonly: ABORT — expected HTTP 200, got '${http_code}'."
    return 1
  fi
  if [[ -z "$body_json" || ! -r "$body_json" ]] || ! jq -e 'type == "object"' < "$body_json" >/dev/null 2>&1; then
    echo "::error::web1_mgmt_verify_registry_readonly: ABORT — registry response is not a valid JSON object."
    return 1
  fi
  echo "PASS registry_readonly endpoint=${endpoint}"
  return 0
}

# 6. Pre-Q apex fallback readback + web-2 eligibility verifier
web1_mgmt_verify_apex_fallback_readback() {
  _wmfg_refuse_xtrace || return $?
  local cf_record_json="${1:-}" want_web2_ip="${2:-}" old_web1_ip="${3:-}" elig_json="${4:-}"
  if ! _wmfg_is_ipv4 "$want_web2_ip" || ! _wmfg_is_ipv4 "$old_web1_ip" || [[ "$want_web2_ip" == "$old_web1_ip" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — invalid or colliding web-2/web-1 IPv4 arguments."
    return 1
  fi
  web1_mgmt_verify_web2_eligibility "$elig_json" >/dev/null || return 1
  if [[ -z "$cf_record_json" || ! -r "$cf_record_json" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — cf_record_json absent or unreadable."
    return 1
  fi
  local ok_rec content
  ok_rec=$(jq -r 'if .success == true and .result.name == "app.soleur.ai" and .result.type == "A" and .result.proxied == true then "1" else "0" end' < "$cf_record_json" 2>/dev/null || echo "0")
  content=$(jq -r '.result.content // ""' < "$cf_record_json" 2>/dev/null || echo "")
  if [[ "$ok_rec" != "1" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — Cloudflare record must be proxied A for app.soleur.ai."
    return 1
  fi
  if [[ "$content" != "$want_web2_ip" || "$content" == "$old_web1_ip" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — record content '${content}' does not match expected web-2 IPv4 '${want_web2_ip}'."
    return 1
  fi
  echo "PASS apex_fallback host=app.soleur.ai ipv4=${content} proxied=true"
  return 0
}
