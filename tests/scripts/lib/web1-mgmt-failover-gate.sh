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
# Derive the current primary web-host private IP from apps/web-platform/infra/variables.tf
# rather than duplicating the literal IP (#12910 web-hosts-generic ratchet). Skip comments,
# quit on first match (no SIGPIPE under pipefail), and clear on missing/malformed so gates
# fail closed rather than matching "https://:9443".
WMFG_PRIMARY_PRIVATE_IP="$(sed -nE '/^[[:space:]]*#/d; /luks_monitor_profile[[:space:]]*=[[:space:]]*"primary"/{s/.*private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p;q}' "${_WMFG_REPO_ROOT}/apps/web-platform/infra/variables.tf" 2>/dev/null || true)"
if [[ "$WMFG_PRIMARY_PRIVATE_IP" =~ ^10\.0\.1\.[0-9]{1,3}$ ]]; then
  WMFG_WEB1_DEPLOY_SERVICE="https://${WMFG_PRIMARY_PRIVATE_IP}:9443"
else
  WMFG_PRIMARY_PRIVATE_IP=""
  WMFG_WEB1_DEPLOY_SERVICE=""
fi

web1_mgmt_cf_zone_id() { printf '%s\n' "$WMFG_CF_ZONE_ID"; }
web1_mgmt_bastion_ssh_service() { printf '%s\n' "$WMFG_BASTION_SSH_SERVICE"; }
WMFG_WEB2_PRIVATE_IP="10.0.1.11"
WMFG_WEB2_DEPLOY_SERVICE="https://10.0.1.11:9443"
WMFG_DEPLOY_CA_POOL="/etc/soleur/webhook-tls-ca.pem"
WMFG_REGISTRY_SERVICE="tcp://10.0.1.30:5000"
# Per-host deploy rules (#12868): "<hostname> <origin>". Each stays on its OWN host in every
# failover (deploy. and ssh. move, these do not), so the origins are fixed here, not read from the plan.
WMFG_HOST_DEPLOY_ROUTES=("deploy-web-1.soleur.ai ${WMFG_WEB1_DEPLOY_SERVICE}" "deploy-web-2.soleur.ai ${WMFG_WEB2_DEPLOY_SERVICE}")
WMFG_HOST_DEPLOY_COUNT=2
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

# _wmfg_check_host_deploy_routes <label> <plan|live> <json>
# Requires, for every per-host deploy hostname, exactly one rule on that host's own origin with
# deploy.'s TLS pin and no override. One jq body reads both shapes, so the plan check and the live
# readback cannot disagree. Refuses when the loop checked fewer hosts than expected.
_wmfg_check_host_deploy_routes() {
  local label="$1" kind="$2" json="$3" route host svc ok n_checked=0
  for route in "${WMFG_HOST_DEPLOY_ROUTES[@]}"; do
    host="${route%% *}"
    svc="${route#* }"
    ok=$(jq -r --arg kind "$kind" --arg host "$host" --arg svc "$svc" --arg ca "$WMFG_DEPLOY_CA_POOL" '
      def rules:
        if $kind == "plan" then
          .resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
          | .change.after.config[0].ingress_rule[]?
          | (.origin_request // []) as $or
          | {hostname, path, service, n: ($or | length), o: ($or[0] // {}
              | {ca: .ca_pool, ntv: .no_tls_verify, ov: [.origin_server_name, .http_host_header, .bastion_mode, .proxy_type]})}
        else
          .result.config.ingress[]?
          | {hostname, path, service, n: 1, o: (.originRequest // {}
              | {ca: .caPool, ntv: .noTLSVerify, ov: [.originServerName, .httpHostHeader, .bastionMode, .proxyType]})}
        end;
      [rules | select(((.hostname // "") | ascii_downcase) == $host)]
      | if length == 1
           and .[0].hostname == $host
           and ((.[0].path // "") == "")
           and ($svc | test("^https://[0-9.]+:9443$"))
           and .[0].service == $svc
           and .[0].n == 1
           and .[0].o.ca == $ca
           and .[0].o.ntv == false
           and all(.[0].o.ov[]; . == null or . == "" or . == false)
        then "1" else "0" end' < "$json" 2>/dev/null || echo "0")
    if [[ "$ok" != "1" ]]; then
      echo "::error::${label}: ABORT — ${host} must have exactly one rule on its own host (${svc:-origin underivable}) with ca_pool=${WMFG_DEPLOY_CA_POOL}, no_tls_verify=false, an empty path and no override. NOTHING applied."
      return 1
    fi
    n_checked=$((n_checked + 1))
  done
  if (( n_checked != WMFG_HOST_DEPLOY_COUNT )); then
    echo "::error::${label}: ABORT — checked ${n_checked} of ${WMFG_HOST_DEPLOY_COUNT} per-host deploy rules. NOTHING applied."
    return 1
  fi
  return 0
}

# Strict non-octal IPv4 validator rejecting private/loopback/link-local/unspecified/multicast
# addresses while permitting public global IPv4s and RFC 5737 TEST-NET ranges for tests.
_wmfg_is_ipv4() {
  local ip="${1:-}"
  [[ "$ip" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || return 1
  local a b c d
  IFS=. read -r a b c d <<<"$ip"
  (( a <= 255 && b <= 255 && c <= 255 && d <= 255 )) || return 1
  # RFC 5737 TEST-NET-1/2/3 allowed for synthesized fixtures
  if (( (a == 192 && b == 0 && c == 2) || (a == 198 && b == 51 && c == 100) || (a == 203 && b == 0 && c == 113) )); then
    return 0
  fi
  # Reject unspecified (0.0.0.0/8), RFC1918 (10/8, 172.16/12, 192.168/16), loopback (127/8),
  # link-local (169.254/16), CGNAT (100.64/10), multicast/reserved (>=224)
  if (( a == 0 || a == 10 || a == 127 || a >= 224 )); then return 1; fi
  if (( a == 172 && b >= 16 && b <= 31 )); then return 1; fi
  if (( a == 192 && b == 168 )); then return 1; fi
  if (( a == 169 && b == 254 )); then return 1; fi
  if (( a == 100 && b >= 64 && b <= 127 )); then return 1; fi
  return 0
}

# Closed 6-rule tunnel plan invariant check:
#  - zero after_unknown on config / ingress_rule / origin_request
#  - config | length == 1; config-level origin_request length <= 1 with no TLS downgrade/overrides
#  - exact 6 ingress rules: deploy.soleur.ai, ssh.soleur.ai, registry.soleur.ai and one
#    deploy-<host>.soleur.ai per web host (all path==""; see _wmfg_check_host_deploy_routes),
#    and trailing catch-all (hostname=="", service=="http_status:404")
#  - case-insensitive loopback/0.0.0.0/::1 rejection across all services
#  - deploy. TLS pin (ca_pool + boolean no_tls_verify=false + origin_request length==1 + no overrides,
#    handling Terraform Cloudflare v4 SDKv2 empty-string "" unset attributes cleanly)
#  - registry. == tcp://10.0.1.30:5000
_wmfg_check_tunnel_plan_common_rules() {
  local gate="$1" plan_json="$2"
  local unknown_bad cfg_len rule_cnt bad_local reg_ok dep_tls_ok dep_ov_bad mgmt_ov_bad cfg_ov_bad catchall_ok
  unknown_bad=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | (.change.after_unknown // {})
     | select((type != "object")
              or ([(.config // {}), (.tunnel_id // false), (.account_id // false) | .. | select(. == true)] | length > 0))] | length' < "$plan_json" 2>/dev/null || echo "")
  cfg_len=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")][0]
    | (.change.after.config // []) | length' < "$plan_json" 2>/dev/null || echo "")
  rule_cnt=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")][0]
    | (.change.after.config[0].ingress_rule // []) | length' < "$plan_json" 2>/dev/null || echo "")
  bad_local=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select((.service // "") | test("(localhost|127\\.|0\\.0\\.0\\.0|::1|::ffff:127\\.)"; "i"))] | length' < "$plan_json" 2>/dev/null || echo "")
  reg_ok=$(jq -r --arg reg "$WMFG_REGISTRY_SERVICE" '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select(((.hostname // "") | ascii_downcase) | startswith("registry."))]
    | if length == 1
         and ((.[0].hostname // "") == "registry.soleur.ai")
         and ((.[0].path // "") == "")
         and (.[0].service == $reg)
      then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")
  dep_tls_ok=$(jq -r --arg ca "$WMFG_DEPLOY_CA_POOL" '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select(((.hostname // "") | ascii_downcase) | startswith("deploy."))]
    | if length == 1
         and ((.[0].hostname // "") == "deploy.soleur.ai")
         and ((.[0].path // "") == "")
         and (((.[0].origin_request // []) | length) == 1)
         and ((.[0].service // "") | startswith("https://"))
         and ((.[0].origin_request[0].ca_pool // "") == $ca)
         and ((.[0].origin_request[0].no_tls_verify | type) == "boolean")
         and (.[0].origin_request[0].no_tls_verify == false)
      then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")
  dep_ov_bad=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select(((.hostname // "") | ascii_downcase) | startswith("deploy."))][0]
    | (.origin_request[0] // {}) as $o
    | [($o.origin_server_name | select(. != null and . != "")),
       ($o.http_host_header   | select(. != null and . != "")),
       ($o.bastion_mode       | select(. != null and . != false)),
       ($o.proxy_type         | select(. != null and . != ""))] | length' < "$plan_json" 2>/dev/null || echo "")
  # Either key on ssh. or registry. would let a token holder choose the destination behind the connector.
  mgmt_ov_bad=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule[]?
     | select(((.hostname // "") | ascii_downcase) | test("^(ssh|registry)\\."))
     | (.origin_request // [])[]
     | select(((.bastion_mode // false) != false) or ((.proxy_type // "") != ""))] | length' < "$plan_json" 2>/dev/null || echo "")
  cfg_ov_bad=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")][0]
    | (.change.after.config[0].origin_request // []) as $arr
    | if ($arr | length) > 1 then "1"
      elif ($arr | length) == 0 then "0"
      else
        ($arr[0] // {}) as $o
        | if ($o.no_tls_verify == true)
             or (($o.origin_server_name // "") != "")
             or (($o.http_host_header // "") != "")
             or (($o.bastion_mode // false) != false)
             or (($o.proxy_type // "") != "")
          then "1" else "0" end
      end' < "$plan_json" 2>/dev/null || echo "")
  catchall_ok=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")][0]
    | (.change.after.config[0].ingress_rule // []) as $r
    | if ($r | length) == 6
         and (($r[5].hostname // "") == "")
         and (($r[5].path // "") == "")
         and ($r[5].service == "http_status:404")
         and all($r[0:5][]; (.path // "") == "")
         and (([$r[0:5][] | (.hostname // "")] | sort) == ["deploy-web-1.soleur.ai", "deploy-web-2.soleur.ai", "deploy.soleur.ai", "registry.soleur.ai", "ssh.soleur.ai"])
      then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")

  plan_gate_assert_numeric "$gate" \
    "unknown_bad=${unknown_bad}" "cfg_len=${cfg_len}" "rule_cnt=${rule_cnt}" \
    "bad_local=${bad_local}" "reg_ok=${reg_ok}" "dep_tls_ok=${dep_tls_ok}" \
    "dep_ov_bad=${dep_ov_bad}" "mgmt_ov_bad=${mgmt_ov_bad}" "cfg_ov_bad=${cfg_ov_bad}" "catchall_ok=${catchall_ok}" || return 1

  if (( unknown_bad != 0 )); then
    echo "::error::${gate}: ABORT — tunnel config has unknown planned attributes in after_unknown. NOTHING applied."
    return 1
  fi
  if (( cfg_len != 1 )); then
    echo "::error::${gate}: ABORT — expected exactly 1 config block in tunnel plan, got ${cfg_len}. NOTHING applied."
    return 1
  fi
  if (( bad_local != 0 )); then
    echo "::error::${gate}: ABORT — tunnel plan contains localhost/loopback/0.0.0.0 ingress service. NOTHING applied."
    return 1
  fi
  if (( reg_ok != 1 )); then
    echo "::error::${gate}: ABORT — registry. ingress rule missing or drifted from ${WMFG_REGISTRY_SERVICE}. NOTHING applied."
    return 1
  fi
  if (( dep_tls_ok != 1 )); then
    echo "::error::${gate}: ABORT — deploy. TLS pin (https + ca_pool=${WMFG_DEPLOY_CA_POOL} + boolean no_tls_verify=false + empty path) missing or weakened. NOTHING applied."
    return 1
  fi
  if (( dep_ov_bad != 0 )); then
    echo "::error::${gate}: ABORT — forbidden origin_request override present on deploy. rule. NOTHING applied."
    return 1
  fi
  if (( mgmt_ov_bad != 0 )); then
    echo "::error::${gate}: ABORT — ssh. or registry. carries a forbidden bastion mode or proxy type. NOTHING applied."
    return 1
  fi
  if (( cfg_ov_bad != 0 )); then
    echo "::error::${gate}: ABORT — forbidden config-level origin_request override or no_tls_verify=true present. NOTHING applied."
    return 1
  fi
  if (( rule_cnt != 6 || catchall_ok != 1 )); then
    echo "::error::${gate}: ABORT — tunnel ingress inventory must be exact closed 6-rule set {deploy,ssh,registry,deploy-web-1,deploy-web-2,http_status:404} (got count=${rule_cnt}). NOTHING applied."
    return 1
  fi
  _wmfg_check_host_deploy_routes "$gate" plan "$plan_json" || return 1
  return 0
}

# web1_mgmt_failover_gate_ssh <plan_json> [live_cfg_json]
# Grades MGMT_SSH saved plan (ssh. -> bastion 10.0.1.70:22).
# Coordinates with open jump-holder PR #14397: a 0-change no-op plan emits ALREADY_CONVERGED
# ONLY when live_cfg_json is provided, has valid .success==true envelope, and confirms live
# first-match ssh.soleur.ai == ssh://10.0.1.70:22 (CTO Item 4).
web1_mgmt_failover_gate_ssh() {
  _wmfg_refuse_xtrace || return $?
  local gate="web1_mgmt_failover_gate_ssh"
  local plan_json="${1:-}" live_cfg_json="${2:-}"

  plan_gate_assert_readable "$gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "$gate" "$plan_json" || return 1

  local total_changes tunnel_changes out_of_scope non_update tunnel_present ssh_count ssh_svc dep_svc before_dep_svc
  total_changes=$(jq -r "${_WMFG_CHANGES_JQ} | length" < "$plan_json" 2>/dev/null || echo "")
  tunnel_changes=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address == \"cloudflare_zero_trust_tunnel_cloudflared_config.web\")] | length" < "$plan_json" 2>/dev/null || echo "")
  out_of_scope=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address != \"cloudflare_zero_trust_tunnel_cloudflared_config.web\")] | length" < "$plan_json" 2>/dev/null || echo "")
  non_update=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.change.actions != [\"update\"])] | length" < "$plan_json" 2>/dev/null || echo "")
  tunnel_present=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")] | length' < "$plan_json" 2>/dev/null || echo "")
  ssh_count=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select(((.hostname // "") | ascii_downcase) | startswith("ssh."))] | length' < "$plan_json" 2>/dev/null || echo "")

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

  ssh_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") == "ssh.soleur.ai")][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  if [[ "$ssh_svc" != "$WMFG_BASTION_SSH_SERVICE" ]]; then
    echo "::error::${gate}: ABORT — ssh. target '${ssh_svc}' != canonical bastion '${WMFG_BASTION_SSH_SERVICE}'. NOTHING applied."
    return 1
  fi

  _wmfg_check_tunnel_plan_common_rules "$gate" "$plan_json" || return 1

  # Cross-route immutability: MGMT_SSH may NEVER repoint deploy. to an unauthorized host (e.g., 10.0.1.20 git-data)
  # or mutate deploy. away from its prior service. Fail closed if primary host IP derivation failed.
  if [[ -z "$WMFG_WEB1_DEPLOY_SERVICE" ]]; then
    echo "::error::${gate}: ABORT — could not derive primary web-host private_ip from apps/web-platform/infra/variables.tf. NOTHING applied."
    return 1
  fi
  dep_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") == "deploy.soleur.ai")][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  if [[ "$dep_svc" != "$WMFG_WEB1_DEPLOY_SERVICE" && "$dep_svc" != "$WMFG_WEB2_DEPLOY_SERVICE" ]]; then
    echo "::error::${gate}: ABORT — deploy. service '${dep_svc}' outside allowed {${WMFG_WEB1_DEPLOY_SERVICE}, ${WMFG_WEB2_DEPLOY_SERVICE}}. NOTHING applied."
    return 1
  fi
  before_dep_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.before.config[0].ingress_rule[]? | select((.hostname // "") == "deploy.soleur.ai")][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  if [[ -n "$before_dep_svc" && "$before_dep_svc" != "$dep_svc" ]]; then
    echo "::error::${gate}: ABORT — MGMT_SSH must not mutate deploy. service ('${before_dep_svc}' -> '${dep_svc}'). NOTHING applied."
    return 1
  fi

  if (( total_changes == 0 )); then
    if [[ -z "$live_cfg_json" || ! -f "$live_cfg_json" || ! -r "$live_cfg_json" ]]; then
      echo "::error::${gate}: ABORT — 0-change no-op plan requires readable live tunnel readback (live tunnel readback required to confirm #14397 convergence). NOTHING applied."
      return 1
    fi
    local env_ok live_cnt live_svc live_fm
    env_ok=$(jq -r 'if .success == true and (.result.config.ingress | type) == "array" then "1" else "0" end' < "$live_cfg_json" 2>/dev/null || echo "0")
    if [[ "$env_ok" != "1" ]]; then
      echo "::error::${gate}: ABORT — malformed live tunnel config envelope on no-op check. NOTHING applied."
      return 1
    fi
    live_cnt=$(tunnel_config_route_count "$live_cfg_json" "ssh" 2>/dev/null) || { echo "::error::${gate}: ABORT — tunnel_config_route_count failed."; return 1; }
    live_svc=$(tunnel_config_route_services "$live_cfg_json" "ssh" 2>/dev/null) || { echo "::error::${gate}: ABORT — tunnel_config_route_services failed."; return 1; }
    live_fm=$(tunnel_config_first_match "$live_cfg_json" "ssh.soleur.ai" 2>/dev/null) || { echo "::error::${gate}: ABORT — tunnel_config_first_match failed."; return 1; }
    if [[ "$live_cnt" != "1" || "$live_svc" != "$WMFG_BASTION_SSH_SERVICE" ]] \
       || ! jq -e --arg svc "$WMFG_BASTION_SSH_SERVICE" '.hostname == "ssh.soleur.ai" and (.path // "") == "" and .service == $svc' <<<"${live_fm#* }" >/dev/null 2>&1; then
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

# web1_mgmt_failover_gate_deploy <plan_json> [expected_web2_ip] [live_cfg_json]
# Grades MGMT_DEPLOY saved plan (deploy. -> web-2 https://10.0.1.11:9443 with ca_pool and
# literal boolean no_tls_verify=false). Explicitly rejects 10.0.1.20 (git-data), pins ssh.
# to bastion (never deleted or failed back), and requires live_cfg_json on 0-change no-op.
web1_mgmt_failover_gate_deploy() {
  _wmfg_refuse_xtrace || return $?
  local gate="web1_mgmt_failover_gate_deploy"
  local plan_json="${1:-}" expected_ip="${2:-$WMFG_WEB2_PRIVATE_IP}" live_cfg_json="${3:-}"

  plan_gate_assert_readable "$gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "$gate" "$plan_json" || return 1

  if [[ "$expected_ip" != "$WMFG_WEB2_PRIVATE_IP" ]]; then
    echo "::error::${gate}: ABORT — expected_web2_ip '${expected_ip}' must be canonical web-2 ${WMFG_WEB2_PRIVATE_IP} (10.0.1.20 is git-data). NOTHING applied."
    return 1
  fi
  local want_service="https://${expected_ip}:9443"

  local total_changes out_of_scope non_update tunnel_present dep_count dep_svc dep_ca dep_ntv_ok dep_bad_override first_match_ok ssh_svc before_ssh_svc
  total_changes=$(jq -r "${_WMFG_CHANGES_JQ} | length" < "$plan_json" 2>/dev/null || echo "")
  out_of_scope=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address != \"cloudflare_zero_trust_tunnel_cloudflared_config.web\")] | length" < "$plan_json" 2>/dev/null || echo "")
  non_update=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.change.actions != [\"update\"])] | length" < "$plan_json" 2>/dev/null || echo "")
  tunnel_present=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")] | length' < "$plan_json" 2>/dev/null || echo "")
  dep_count=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select(((.hostname // "") | ascii_downcase) | startswith("deploy."))] | length' < "$plan_json" 2>/dev/null || echo "")
  dep_ntv_ok=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select(((.hostname // "") | ascii_downcase) | startswith("deploy."))][0] | if (.origin_request[0].no_tls_verify | type == "boolean") and (.origin_request[0].no_tls_verify == false) then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")
  dep_bad_override=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select(((.hostname // "") | ascii_downcase) | startswith("deploy."))][0] | (.origin_request[0] // {}) as $o | [($o.origin_server_name | select(. != null and . != "")), ($o.http_host_header | select(. != null and . != "")), ($o.bastion_mode | select(. != null and . != false)), ($o.proxy_type | select(. != null and . != ""))] | length' < "$plan_json" 2>/dev/null || echo "")
  first_match_ok=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web")
     | .change.after.config[0].ingress_rule // [] | to_entries[]
     | select((.value.hostname // "") as $n
              | $n == "" or ($n | ascii_downcase) == "deploy.soleur.ai"
                or (($n | startswith("*")) and ("deploy.soleur.ai" | endswith($n[1:] | ascii_downcase)))
                or ($n | explode | any(. > 127)))]
    | if (length > 0) and ((.[0].value.hostname // "") == "deploy.soleur.ai") and ((.[0].value.path // "") == "") then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "")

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
    echo "::error::${gate}: ABORT — first-match ordering or empty-path violated for deploy.soleur.ai. NOTHING applied."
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

  dep_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") == "deploy.soleur.ai")][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  dep_ca=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") == "deploy.soleur.ai")][0].origin_request[0].ca_pool // ""' < "$plan_json" 2>/dev/null || echo "")

  if [[ "$dep_svc" != "$want_service" ]]; then
    echo "::error::${gate}: ABORT — deploy. service '${dep_svc}' != canonical '${want_service}'. NOTHING applied."
    return 1
  fi
  if [[ "$dep_ca" != "$WMFG_DEPLOY_CA_POOL" ]]; then
    echo "::error::${gate}: ABORT — deploy. ca_pool '${dep_ca}' != '${WMFG_DEPLOY_CA_POOL}'. NOTHING applied."
    return 1
  fi

  _wmfg_check_tunnel_plan_common_rules "$gate" "$plan_json" || return 1

  # Cross-route immutability: MGMT_DEPLOY requires ssh. already at bastion and unchanged vs before.
  ssh_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.after.config[0].ingress_rule[]? | select((.hostname // "") == "ssh.soleur.ai")][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  if [[ "$ssh_svc" != "$WMFG_BASTION_SSH_SERVICE" ]]; then
    echo "::error::${gate}: ABORT — MGMT_DEPLOY requires ssh. at bastion '${WMFG_BASTION_SSH_SERVICE}', got '${ssh_svc}'. NOTHING applied."
    return 1
  fi
  before_ssh_svc=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_zero_trust_tunnel_cloudflared_config.web") | .change.before.config[0].ingress_rule[]? | select((.hostname // "") == "ssh.soleur.ai")][0].service // ""' < "$plan_json" 2>/dev/null || echo "")
  if [[ -n "$before_ssh_svc" && "$before_ssh_svc" != "$ssh_svc" ]]; then
    echo "::error::${gate}: ABORT — MGMT_DEPLOY must not mutate ssh. service ('${before_ssh_svc}' -> '${ssh_svc}'). NOTHING applied."
    return 1
  fi

  if (( total_changes == 0 )); then
    if [[ -z "$live_cfg_json" || ! -f "$live_cfg_json" || ! -r "$live_cfg_json" ]]; then
      echo "::error::${gate}: ABORT — 0-change no-op MGMT_DEPLOY plan requires readable live tunnel readback. NOTHING applied."
      return 1
    fi
    web1_mgmt_verify_tunnel_readback "$live_cfg_json" "$WMFG_BASTION_SSH_SERVICE" "$want_service" >/dev/null || {
      echo "::error::${gate}: ABORT — live tunnel readback contradicted no-op MGMT_DEPLOY plan. NOTHING applied."
      return 1
    }
    echo "ALREADY_CONVERGED route=MGMT_DEPLOY service=${want_service}"
    return 0
  fi

  echo "PASS route=MGMT_DEPLOY service=${want_service}"
  return 0
}

# web1_mgmt_verify_web2_eligibility <eligibility_json> [now_utc]
# Fail-closed verifier for the complete web-2 read-only serve-gate chain.
# Names every failing field in `failed=<csv>`; when collected_at/valid_until are present, enforces
# ISO-8601 UTC freshness against now_utc (default current UTC).
web1_mgmt_verify_web2_eligibility() {
  _wmfg_refuse_xtrace || return $?
  local elig_json="${1:-}" now_utc="${2:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
  if [[ -z "$elig_json" || ! -f "$elig_json" || ! -r "$elig_json" ]]; then
    echo "::error::web1_mgmt_verify_web2_eligibility: ABORT — eligibility file absent or unreadable (failed=file_unreadable)."
    return 1
  fi
  local failed_csv
  failed_csv=$(jq -r --arg now "$now_utc" '
    if (type != "object") then "not_object"
    else
      [
        (if .legal_audit_pass == true then empty else "legal_audit_pass" end),
        (if .lb_weight_gate_marker_pass == true then empty else "lb_weight_gate_marker_pass" end),
        (if .relay_bind_probe_pass == true then empty else "relay_bind_probe_pass" end),
        (if .per_instance_soak_pass == true then empty else "per_instance_soak_pass" end),
        (if .git_data_luks_prereq_pass == true then empty else "git_data_luks_prereq_pass" end),
        (if .deep_workspace_ready == true then empty else "deep_workspace_ready" end),
        (if .workspace_read_correctness_pass == true then empty else "workspace_read_correctness_pass" end),
        (if .freshness_ok == true then empty else "freshness_ok" end),
        (if .root_disk_fallback == false then empty else "root_disk_fallback" end),
        (if .holder_health_verdict == "PASS" then empty else "holder_health_verdict" end),
        (if ((.lease_generation | type) == "string" and (.lease_generation | length) > 0) then empty else "lease_generation" end),
        (if .mapper_device == "/dev/mapper/workspaces" then empty else "mapper_device" end),
        (if (has("collected_at") or has("valid_until")) then
           if ((.collected_at | type) == "string" and (.valid_until | type) == "string"
               and (.collected_at | test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z"))
               and (.valid_until  | test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z"))
               and (($now | test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")))
               and ((.collected_at | fromdateiso8601? // null) as $ca
                    | (.valid_until | fromdateiso8601? // null) as $vu
                    | ($now | fromdateiso8601? // null) as $nw
                    | ($ca != null and $vu != null and $nw != null and $ca < $vu and $nw < $vu)))
           then empty else "timestamp_freshness" end
         else empty end)
      ] | join(",")
    end' < "$elig_json" 2>/dev/null || echo "invalid_json")
  if [[ -n "$failed_csv" ]]; then
    echo "::error::web1_mgmt_verify_web2_eligibility: ABORT — web-2 eligibility chain incomplete or failed (failed=${failed_csv}; web-2 weight stays 0; HOLD)."
    return 1
  fi
  echo "PASS web2_eligibility=complete"
  return 0
}

# web1_mgmt_failover_gate_fallback <plan_json> <eligibility_json> [expected_ipv4] [live_record_json]
# Grades pre-Q MGMT_FALLBACK saved plan (proxied cloudflare_record.app -> eligible web-2 IPv4).
# Resolves web-1/web-2 IPv4s from .prior_state.values.root_module.resources[] (managed, non-deposed,
# unique) first, falling back to .resource_changes[] no-op rows only when prior_state is absent.
web1_mgmt_failover_gate_fallback() {
  _wmfg_refuse_xtrace || return $?
  local gate="web1_mgmt_failover_gate_fallback"
  local plan_json="${1:-}" elig_json="${2:-}" expected_ipv4="${3:-}" live_record_json="${4:-}"

  web1_mgmt_verify_web2_eligibility "$elig_json" >/dev/null || {
    echo "::error::${gate}: ABORT — pre-Q web-2 eligibility gate failed. NOTHING applied."
    return 1
  }

  plan_gate_assert_readable "$gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "$gate" "$plan_json" || return 1

  local total_changes out_of_scope non_update app_present unknown_bad
  total_changes=$(jq -r "${_WMFG_CHANGES_JQ} | length" < "$plan_json" 2>/dev/null || echo "")
  out_of_scope=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.address != \"cloudflare_record.app\")] | length" < "$plan_json" 2>/dev/null || echo "")
  non_update=$(jq -r "${_WMFG_CHANGES_JQ} | [.[] | select(.change.actions != [\"update\"])] | length" < "$plan_json" 2>/dev/null || echo "")
  app_present=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.app")] | length' < "$plan_json" 2>/dev/null || echo "")
  unknown_bad=$(jq -r '
    [.resource_changes[] | select(.address == "cloudflare_record.app")
     | (.change.after_unknown // {})
     | select((type != "object")
              or ([(.zone_id // false), (.name // false), (.type // false), (.proxied // false), (.content // false) | .. | select(. == true)] | length > 0))] | length' < "$plan_json" 2>/dev/null || echo "")

  plan_gate_assert_numeric "$gate" \
    "total_changes=${total_changes}" "out_of_scope=${out_of_scope}" \
    "non_update=${non_update}" "app_present=${app_present}" "unknown_bad=${unknown_bad}" || return 1

  if (( unknown_bad != 0 )); then
    echo "::error::${gate}: ABORT — cloudflare_record.app has unknown planned attributes in after_unknown. NOTHING applied."
    return 1
  fi
  if (( out_of_scope != 0 )); then
    echo "::error::${gate}: ABORT — ${out_of_scope} out-of-scope resource change(s) in MGMT_FALLBACK plan. NOTHING applied."
    return 1
  fi
  if (( non_update != 0 || total_changes > 1 || app_present != 1 )); then
    echo "::error::${gate}: ABORT — MGMT_FALLBACK must be update/no-op on cloudflare_record.app only. NOTHING applied."
    return 1
  fi

  local has_prior web1_ip web2_ip rec_name rec_type rec_proxied rec_content rec_zone
  has_prior=$(jq -r 'if (.prior_state.values.root_module.resources | type) == "array" then "1" else "0" end' < "$plan_json" 2>/dev/null || echo "0")
  if [[ "$has_prior" == "1" ]]; then
    web1_ip=$(jq -r '
      [.prior_state.values.root_module.resources[]
       | select(.address == "hcloud_server.web[\"web-1\"]" and ((.mode // "managed") == "managed") and ((.deposed_key // "") == ""))]
      | if length == 1 then (.[0].values.ipv4_address // "") else "" end' < "$plan_json" 2>/dev/null || echo "")
    web2_ip=$(jq -r '
      [.prior_state.values.root_module.resources[]
       | select(.address == "hcloud_server.web[\"web-2\"]" and ((.mode // "managed") == "managed") and ((.deposed_key // "") == ""))]
      | if length == 1 then (.[0].values.ipv4_address // "") else "" end' < "$plan_json" 2>/dev/null || echo "")
  else
    web1_ip=$(jq -r '[.resource_changes[] | select(.address == "hcloud_server.web[\"web-1\"]" and .change.actions == ["no-op"])] | if length == 1 then (.[0].change.after.ipv4_address // "") else "" end' < "$plan_json" 2>/dev/null || echo "")
    web2_ip=$(jq -r '[.resource_changes[] | select(.address == "hcloud_server.web[\"web-2\"]" and .change.actions == ["no-op"])] | if length == 1 then (.[0].change.after.ipv4_address // "") else "" end' < "$plan_json" 2>/dev/null || echo "")
  fi
  if ! _wmfg_is_ipv4 "$web1_ip" || ! _wmfg_is_ipv4 "$web2_ip" || [[ "$web1_ip" == "$web2_ip" ]]; then
    echo "::error::${gate}: ABORT — could not resolve distinct public/test web-1/web-2 IPv4s from prior_state or no-op plan rows (web1='${web1_ip}' web2='${web2_ip}'). NOTHING applied."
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
  if [[ "$rec_zone" != "$WMFG_CF_ZONE_ID" ]]; then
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

  if (( total_changes == 0 )); then
    if [[ -z "$live_record_json" || ! -f "$live_record_json" || ! -r "$live_record_json" ]]; then
      echo "::error::${gate}: ABORT — 0-change no-op MGMT_FALLBACK plan requires readable live Cloudflare record readback. NOTHING applied."
      return 1
    fi
    web1_mgmt_verify_apex_fallback_readback "$live_record_json" "$web2_ip" "$web1_ip" "$elig_json" >/dev/null || {
      echo "::error::${gate}: ABORT — live apex record readback contradicted no-op MGMT_FALLBACK plan. NOTHING applied."
      return 1
    }
    echo "ALREADY_CONVERGED route=MGMT_FALLBACK target=web-2 ipv4=${web2_ip}"
    return 0
  fi

  echo "PASS route=MGMT_FALLBACK target=web-2 ipv4=${web2_ip}"
  return 0
}

# web1_mgmt_failover_classify_routes <state_json>
# Classifies ssh., deploy., and fallback routes + authenticated readbacks; returns 0 ONLY on
# READY_FOR_Q (all 3 new+pass and all 5 checks pass), else returns 1 with HOLD_Q and explicit
# roll-forward/rollback criteria (implicit_failback=FORBIDDEN).
# `$moved` tracks every route whose state == "new" (including routes whose readback failed) so
# mutated production routes are never hidden from rollback/roll-forward planners.
web1_mgmt_failover_classify_routes() {
  _wmfg_refuse_xtrace || return $?
  local state_json="${1:-}"
  if [[ -z "$state_json" || ! -f "$state_json" || ! -r "$state_json" ]]; then
    echo "VERDICT=HOLD_Q classification=unknown_state moved=none unmoved=none failed=state_unreadable roll_forward=capture_fresh_route_state rollback=none implicit_failback=FORBIDDEN"
    return 1
  fi

  local parsed
  parsed=$(jq -r '
    def ok_s: . == "old" or . == "new" or . == "partial" or . == "unknown";
    def ok_r: . == "pass" or . == "fail" or . == "unknown";
    if (type != "object") or (.routes | type != "object") or (.checks | type != "object") then
      "INVALID"
    elif ([.routes | keys[]] | sort) != ["deploy","fallback","ssh"]
      or ([.checks | keys[]] | sort) != ["bastion_ssh_verdict","connector_census","deploy_tls_sha_verdict","fallback_eligibility_verdict","registry_ro_verdict"]
    then
      "INVALID"
    elif (all(.routes[]; (.state | ok_s) and (.readback | ok_r)) | not)
      or (all(.checks[]; ok_r) | not)
    then
      "INVALID"
    else
      .routes as $rt | .checks as $ck |
      (["ssh","deploy","fallback"] | map(select($rt[.].state == "new"))) as $moved |
      (["ssh","deploy","fallback"] | map(select($rt[.].state == "old"))) as $unmoved |
      (["ssh","deploy","fallback"] | map(select($rt[.].state == "partial" or $rt[.].state == "unknown" or $rt[.].readback != "pass"))) as $rfail |
      (["connector_census","bastion_ssh_verdict","deploy_tls_sha_verdict","registry_ro_verdict","fallback_eligibility_verdict"] | map(select($ck[.] != "pass"))) as $cfail |
      ($rfail + $cfail | unique) as $failed |
      (if ($moved | length) > 0 then ($moved | join(",")) else "none" end) as $mstr |
      (if ($unmoved | length) > 0 then ($unmoved | join(",")) else "none" end) as $ustr |
      (if ($failed | length) > 0 then ($failed | join(",")) else "none" end) as $fstr |
      if ($moved | length) == 3 and ($rfail | length) == 0 and ($cfail | length) == 0 then
        "READY_FOR_Q|all_new_verified|ssh,deploy,fallback|none|none|proceed_to_Q1|none"
      elif (any($rt[]; .state == "unknown" or .readback == "unknown") or any($ck[]; . == "unknown")) then
        "HOLD_Q|unknown_state|\($mstr)|\($ustr)|\($fstr)|reprobe_unknown_routes_and_checks_before_new_plan|none_until_classified"
      elif ($unmoved | length) == 3 and (all($rt[]; .state == "old")) and ($failed | length) == 0 then
        "HOLD_Q|clean_old|none|ssh,deploy,fallback|none|approve_and_execute_MGMT_SSH_then_MGMT_DEPLOY_then_MGMT_FALLBACK|already_on_old_baseline"
      elif (any($rt[]; .state == "new") and any($rt[]; .state != "new")) or any($rt[]; .state == "partial") then
        "HOLD_Q|partial_split|\($mstr)|\($ustr)|\($fstr)|complete_remaining_routes_via_new_approved_manifest|revert_moved_routes_via_new_approved_plan_only"
      else
        "HOLD_Q|readback_failed|\($mstr)|\($ustr)|\($fstr)|remediate_failed_readbacks_and_reverify_before_Q1|revert_via_new_approved_plan_only"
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
  if [[ -z "$cfg_json" || ! -f "$cfg_json" || ! -r "$cfg_json" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — cfg_json absent or unreadable."
    return 1
  fi
  local ok_json
  ok_json=$(jq -r 'if .success == true and (.result.config.ingress | type) == "array" then "1" else "0" end' < "$cfg_json" 2>/dev/null || echo "0")
  if [[ "$ok_json" != "1" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — malformed tunnel config response."
    return 1
  fi
  local ssh_c ssh_s dep_c dep_s reg_c reg_s dep_ca dep_ntv cfg_ntv fm_dep fm_ssh fm_reg inv_ok bad_local bad_ov
  inv_ok=$(jq -r '
    (.result.config.ingress // []) as $r
    | if ($r | length) == 6
         and (($r[5].hostname // "") == "")
         and (($r[5].path // "") == "")
         and ($r[5].service == "http_status:404")
         and all($r[0:5][]; (.path // "") == "")
         and (([$r[0:5][] | (.hostname // "")] | sort) == ["deploy-web-1.soleur.ai", "deploy-web-2.soleur.ai", "deploy.soleur.ai", "registry.soleur.ai", "ssh.soleur.ai"])
      then "1" else "0" end' < "$cfg_json" 2>/dev/null || echo "0")
  if [[ "$inv_ok" != "1" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — live tunnel ingress inventory must be exact closed 6-rule set {deploy,ssh,registry,deploy-web-1,deploy-web-2,http_status:404} with empty paths."
    return 1
  fi
  _wmfg_check_host_deploy_routes web1_mgmt_verify_tunnel_readback live "$cfg_json" || return 1
  ssh_c=$(tunnel_config_route_count "$cfg_json" "ssh") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ssh count read failed."; return 1; }
  ssh_s=$(tunnel_config_route_services "$cfg_json" "ssh") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ssh service read failed."; return 1; }
  dep_c=$(tunnel_config_route_count "$cfg_json" "deploy") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy count read failed."; return 1; }
  dep_s=$(tunnel_config_route_services "$cfg_json" "deploy") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy service read failed."; return 1; }
  reg_c=$(tunnel_config_route_count "$cfg_json" "registry") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — registry count read failed."; return 1; }
  reg_s=$(tunnel_config_route_services "$cfg_json" "registry") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — registry service read failed."; return 1; }
  dep_ca=$(tunnel_config_route_origin_request "$cfg_json" "deploy" "caPool") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy caPool read failed."; return 1; }
  dep_ntv=$(tunnel_config_route_origin_request "$cfg_json" "deploy" "noTLSVerify") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy noTLSVerify read failed."; return 1; }
  cfg_ntv=$(tunnel_config_origin_request "$cfg_json" "noTLSVerify") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — config originRequest read failed."; return 1; }
  fm_dep=$(tunnel_config_first_match "$cfg_json" "deploy.soleur.ai") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy first-match read failed."; return 1; }
  fm_ssh=$(tunnel_config_first_match "$cfg_json" "ssh.soleur.ai") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ssh first-match read failed."; return 1; }
  fm_reg=$(tunnel_config_first_match "$cfg_json" "registry.soleur.ai") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — registry first-match read failed."; return 1; }
  bad_local=$(jq -r '[.result.config.ingress[]? | select((.service // "") | test("(localhost|127\\.|0\\.0\\.0\\.0|::1|::ffff:127\\.)"; "i"))] | length' < "$cfg_json" 2>/dev/null || echo "1")
  bad_ov=0
  local ov_h ov_k ov_v
  for ov_h in ssh registry; do
    for ov_k in bastionMode proxyType; do
      ov_v=$(tunnel_config_route_origin_request "$cfg_json" "$ov_h" "$ov_k") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ${ov_h} ${ov_k} read failed."; return 1; }
      if [[ "$ov_v" != "absent" && "$ov_v" != '""' && "$ov_v" != "false" ]]; then
        echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ${ov_h}. carries a forbidden bastion mode or proxy type (${ov_k}=${ov_v})."
        return 1
      fi
    done
  done
  for ov_k in originServerName httpHostHeader bastionMode proxyType; do
    ov_v=$(tunnel_config_route_origin_request "$cfg_json" "deploy" "$ov_k") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy ${ov_k} read failed."; return 1; }
    if [[ "$ov_v" != "absent" && "$ov_v" != '""' && "$ov_v" != "false" ]]; then bad_ov=1; fi
    ov_v=$(tunnel_config_origin_request "$cfg_json" "$ov_k") || { echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — config ${ov_k} read failed."; return 1; }
    if [[ "$ov_v" != "absent" && "$ov_v" != '""' && "$ov_v" != "false" ]]; then bad_ov=1; fi
  done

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
  if [[ "$dep_ca" != "\"${WMFG_DEPLOY_CA_POOL}\"" || "$dep_ntv" != "false" || ( "$cfg_ntv" != "absent" && "$cfg_ntv" != "false" ) || "$bad_ov" != "0" ]]; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy. TLS originRequest pin failed (caPool=${dep_ca} noTLSVerify=${dep_ntv} cfgNoTLSVerify=${cfg_ntv} bad_ov=${bad_ov})."
    return 1
  fi
  if ! jq -e --arg svc "$want_deploy" '.hostname == "deploy.soleur.ai" and (.path // "") == "" and .service == $svc' <<<"${fm_dep#* }" >/dev/null 2>&1; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — deploy.soleur.ai first-match mismatch (${fm_dep})."
    return 1
  fi
  if ! jq -e --arg svc "$want_ssh" '.hostname == "ssh.soleur.ai" and (.path // "") == "" and .service == $svc' <<<"${fm_ssh#* }" >/dev/null 2>&1; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — ssh.soleur.ai first-match mismatch (${fm_ssh})."
    return 1
  fi
  if ! jq -e --arg svc "$want_reg" '.hostname == "registry.soleur.ai" and (.path // "") == "" and .service == $svc' <<<"${fm_reg#* }" >/dev/null 2>&1; then
    echo "::error::web1_mgmt_verify_tunnel_readback: ABORT — registry.soleur.ai first-match mismatch (${fm_reg})."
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

# 3. Authenticated pinned bastion SSH verdict (consumes SOLEUR_JUMP_DIAL v=1; accepts optional GHA
# timestamp/tab log prefixes; rejects rehearsal, any non-ok hostkey/banner, jump-only logs, or
# partial target counts).
web1_mgmt_verify_bastion_ssh_verdict() {
  _wmfg_refuse_xtrace || return $?
  local log_file="${1:-}"
  if [[ -z "$log_file" || ! -f "$log_file" || ! -r "$log_file" ]]; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — jump-dial output absent or unreadable."
    return 1
  fi
  if grep -q 'SOLEUR_JUMP_REHEARSAL' "$log_file"; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — SOLEUR_JUMP_REHEARSAL is not a SOLEUR_JUMP_DIAL live bastion verdict."
    return 1
  fi

  local dial_lines _tab=$'\t'
  dial_lines=$(sed -nE "s/^([^${_tab}]+${_tab}[^${_tab}]+${_tab})?([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z[[:space:]]+)?(SOLEUR_JUMP_DIAL[[:space:]].*)\$/\3/p" "$log_file")
  if [[ -z "$dial_lines" ]]; then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — no SOLEUR_JUMP_DIAL lines found."
    return 1
  fi

  local jump_ok=0 downstream_ok=0 verdict_ok=0 line
  while IFS= read -r line; do
    if [[ "$line" == *" hostkey="* ]] && ! [[ "$line" =~ [[:space:]]hostkey=ok([[:space:]]|$) ]]; then
      echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — non-ok hostkey detected (mismatch/failure): ${line}"
      return 1
    fi
    if [[ "$line" == *" banner="* ]] && ! [[ "$line" =~ [[:space:]]banner=(ok|n/a)([[:space:]]|$) ]]; then
      echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — non-ok banner detected: ${line}"
      return 1
    fi
    if [[ "$line" == *" verdict="* ]]; then
      if [[ "$line" =~ ^SOLEUR_JUMP_DIAL\ v=1\ holder=bastion\ verdict=PASS\ targets=([0-9]+)\ ok=([0-9]+)([[:space:]]|$) ]]; then
        local t_n="${BASH_REMATCH[1]}" ok_n="${BASH_REMATCH[2]}"
        if (( t_n < 2 || t_n != ok_n )); then
          echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — partial or insufficient target count targets=${t_n} ok=${ok_n}."
          return 1
        fi
        verdict_ok=1
      else
        echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — non-PASS verdict line: ${line}"
        return 1
      fi
    elif [[ "$line" =~ ^SOLEUR_JUMP_DIAL\ v=1\ holder=bastion\ target=jump\ .*hostkey=ok([[:space:]]|$) ]]; then
      jump_ok=1
    elif [[ "$line" =~ ^SOLEUR_JUMP_DIAL\ v=1\ holder=bastion\ target=([^[:space:]]+)\ .*banner=ok\ hostkey=ok([[:space:]]|$) ]]; then
      if [[ "${BASH_REMATCH[1]}" != "jump" ]]; then
        downstream_ok=$((downstream_ok + 1))
      fi
    fi
  done <<<"$dial_lines"

  if (( jump_ok != 1 )); then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — missing SOLEUR_JUMP_DIAL holder=bastion target=jump hostkey=ok line."
    return 1
  fi
  if (( downstream_ok < 1 )); then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — missing non-jump downstream target banner=ok hostkey=ok line."
    return 1
  fi
  if (( verdict_ok != 1 )); then
    echo "::error::web1_mgmt_verify_bastion_ssh_verdict: ABORT — missing SOLEUR_JUMP_DIAL holder=bastion verdict=PASS line."
    return 1
  fi
  echo "PASS bastion_ssh holder=bastion pinned=true downstream_targets=${downstream_ok}"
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
  if [[ -z "$body_json" || ! -f "$body_json" || ! -r "$body_json" ]]; then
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

# 5. Read-only registry readback verifier (requires real /v2/_catalog repositories array)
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
  if [[ -z "$body_json" || ! -f "$body_json" || ! -r "$body_json" ]] \
     || ! jq -e '(type == "object") and ((.repositories | type) == "array") and ((.errors // null) == null)' < "$body_json" >/dev/null 2>&1; then
    echo "::error::web1_mgmt_verify_registry_readonly: ABORT — registry response is not a valid /v2/_catalog object with repositories array."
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
  if [[ -z "$cf_record_json" || ! -f "$cf_record_json" || ! -r "$cf_record_json" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — cf_record_json absent or unreadable."
    return 1
  fi
  local ok_rec content zone_id
  ok_rec=$(jq -r 'if .success == true and .result.name == "app.soleur.ai" and .result.type == "A" and .result.proxied == true then "1" else "0" end' < "$cf_record_json" 2>/dev/null || echo "0")
  content=$(jq -r '.result.content // ""' < "$cf_record_json" 2>/dev/null || echo "")
  zone_id=$(jq -r '.result.zone_id // ""' < "$cf_record_json" 2>/dev/null || echo "")
  if [[ "$ok_rec" != "1" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — Cloudflare record must be proxied A for app.soleur.ai."
    return 1
  fi
  if [[ -n "$zone_id" && "$zone_id" != "$WMFG_CF_ZONE_ID" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — record zone_id '${zone_id}' != '${WMFG_CF_ZONE_ID}'."
    return 1
  fi
  if [[ "$content" != "$want_web2_ip" || "$content" == "$old_web1_ip" ]]; then
    echo "::error::web1_mgmt_verify_apex_fallback_readback: ABORT — record content '${content}' does not match expected web-2 IPv4 '${want_web2_ip}'."
    return 1
  fi
  echo "PASS apex_fallback host=app.soleur.ai ipv4=${content} proxied=true"
  return 0
}
