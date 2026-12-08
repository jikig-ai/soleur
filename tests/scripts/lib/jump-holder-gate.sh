# shellcheck shell=bash
# jump-holder-gate.sh — DR-1's verdict and the C2 gate (#12867 J-a; Guards 4 and 5; ADR-327).
#
#   jump_holder_verdict <repo-root>
#     Prints exactly one word and returns 0 (2, and nothing printed, on a missing argument):
#       bastion-committed     the committed jump holder (variables.tf `variable "jump_holder"` default, read by
#                             scripts/lib/jump-holder.sh) is `bastion`. The live config is NOT read.
#       committed-unreadable  the committed default could not be read (jump_holder_committed refused). Not read live.
#       bastion-live          the live ssh. ingress (any rule whose hostname starts with "ssh.") is exactly the bastion's
#                             ssh service, JUMP_GATE_BASTION_SSH_SERVICE (bastion.tf local.bastion_private_ip, port 22;
#                             tests/scripts/test-jump-holder-gate.sh row A1 cross-checks it).
#       live-unreadable       the live read failed, refused (xtrace, a bad token or id shape), or found no ssh. rule.
#       clear                 none of the above: the committed holder is a web host and the live ssh. names no bastion.
#     The live read is scripts/lib/tunnel-config-read.sh's tunnel_config_read (T5, shared with the ingress verifier).
#     Its credentials come from the caller's CF_API_TOKEN / TUNNEL_ACCOUNT_ID / TUNNEL_ID when set; any that is unset is
#     read the way verify-tunnel-ingress-origin.sh reads it: CF_API_TOKEN from Doppler soleur/prd_terraform (DOPPLER_TOKEN
#     from the caller's env), the two ids from `terraform output -raw cf_tunnel_id|cf_tunnel_account_id` of
#     <repo-root>/apps/web-platform/infra (an initialised root with the state backend credentials in env). The loaded values
#     ride only the one read call's environment: nothing is exported to the caller and nothing is printed.
#
#   ci_key_rotation_gate <plan.json> [repo-root]      (C2, R4)
#     PASS (0) when the plan neither deletes nor creates any instance of tls_private_key.ci_ssh, WITHOUT a live read, so
#     an ordinary merge gains no Cloudflare dependency. When it does, PASS only on the verdict `clear`. Anything else,
#     an unreadable plan included, is an ABORT line and 1. Run on `terraform show -json <saved plan>` before every
#     `terraform apply` of apps/web-platform/infra, in every workflow:
#       terraform show -json tfplan > "$RUNNER_TEMP/plan.json"
#       source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
#       ci_key_rotation_gate "$RUNNER_TEMP/plan.json" || exit 1
#     The step needs DOPPLER_TOKEN in env only for the rare plan that touches the key (the loader above).
#     Rotation order (bastion-host.md): drain (holder off the bastion), rotate, replace, flip back.
#
# [repo-root] defaults to the repository this file lives in (never the cwd). Every ABORT names the verdict.
# Sourced, never executed: it defines functions and two constants and changes no shell option.

_JHG_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_JHG_REPO="$(cd "${_JHG_LIB_DIR}/../../.." && pwd)"
# shellcheck source=scripts/lib/jump-holder.sh
source "${_JHG_REPO}/scripts/lib/jump-holder.sh"
# shellcheck source=scripts/lib/tunnel-config-read.sh
source "${_JHG_REPO}/scripts/lib/tunnel-config-read.sh"

JUMP_GATE_BASTION_SSH_SERVICE="ssh://10.0.1.70:22"
JUMP_GATE_CI_KEY_ADDR="tls_private_key.ci_ssh"

jump_holder_verdict() {
  local root="${1:-}" committed tok acct tun cfg rc=0 svcs hit
  [[ -n "$root" ]] || return 2
  committed="$(jump_holder_committed "$root" 2>/dev/null)" || { echo committed-unreadable; return 0; }
  if [[ "$committed" == bastion ]]; then echo bastion-committed; return 0; fi
  # xtrace would print a loaded token: refuse before any credential read.
  case "$-" in *x*) echo live-unreadable; return 0 ;; esac
  tok="${CF_API_TOKEN:-}"; acct="${TUNNEL_ACCOUNT_ID:-}"; tun="${TUNNEL_ID:-}"
  [[ -n "$tok" ]] || tok="$(doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw 2>/dev/null)" || tok=""
  [[ -n "$tun" ]] || tun="$(terraform -chdir="${root}/apps/web-platform/infra" output -raw cf_tunnel_id 2>/dev/null)" || tun=""
  [[ -n "$acct" ]] || acct="$(terraform -chdir="${root}/apps/web-platform/infra" output -raw cf_tunnel_account_id 2>/dev/null)" || acct=""
  # lint-trap-ownership: ok — every return path below rm -f's it, and a sourced library must not trap EXIT over its caller's (ADR-129 rule (c))
  cfg="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/jhg-cfg.XXXXXXXX")" || { echo live-unreadable; return 0; }
  CF_API_TOKEN="$tok" TUNNEL_ACCOUNT_ID="$acct" TUNNEL_ID="$tun" tunnel_config_read "$cfg" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then rm -f -- "$cfg"; echo live-unreadable; return 0; fi
  svcs="$(tunnel_config_route_services "$cfg" ssh 2>/dev/null)" || svcs=""
  rm -f -- "$cfg"
  if [[ -z "$svcs" ]]; then echo live-unreadable; return 0; fi # no ssh. route
  hit="$(jq -Rr --arg b "$JUMP_GATE_BASTION_SSH_SERVICE" '[split(",")[] | select(. == $b)] | length' <<<"$svcs" 2>/dev/null)" || hit=""
  if [[ ! "$hit" =~ ^[0-9]+$ ]]; then echo live-unreadable; return 0; fi
  if [[ "$hit" -gt 0 ]]; then echo bastion-live; return 0; fi
  echo clear
}

# _jhg_why <verdict>: the one-line reason an ABORT prints.
_jhg_why() {
  case "${1:-}" in
    bastion-committed) echo "the committed jump holder (apps/web-platform/infra/variables.tf jump_holder default) is bastion" ;;
    committed-unreadable) echo "the committed jump holder could not be read (scripts/lib/jump-holder.sh refused variables.tf)" ;;
    bastion-live) echo "the LIVE ssh. tunnel ingress is ${JUMP_GATE_BASTION_SSH_SERVICE}, the bastion" ;;
    live-unreadable) echo "the live tunnel ingress could not be read, so it may name the bastion (a failed read is never clear)" ;;
    *) echo "the verdict is not the word clear" ;;
  esac
}

ci_key_rotation_gate() {
  local plan="${1:-}" root="${2:-$_JHG_REPO}" g=ci_key_rotation_gate touched v
  local tail="NOTHING HAS BEEN APPLIED."
  if [[ -z "$plan" || ! -f "$plan" ]] || ! jq -e '.resource_changes | arrays' < "$plan" >/dev/null 2>&1; then
    echo "${g}: ABORT — the plan JSON is unreadable (missing, unparseable or without a resource_changes array); an unreadable plan is not a plan without the key. ${tail}"
    return 1
  fi
  touched="$(jq --arg k "$JUMP_GATE_CI_KEY_ADDR" '[.resource_changes[]
      | select(.address == $k or (.address | startswith($k + "[")))
      | select(.change.actions | any(. == "delete" or . == "create"))] | length' < "$plan" 2>/dev/null)" || touched=""
  if [[ ! "$touched" =~ ^[0-9]+$ ]]; then
    echo "${g}: ABORT — the plan's ${JUMP_GATE_CI_KEY_ADDR} actions did not evaluate. ${tail}"
    return 1
  fi
  if [[ "$touched" -eq 0 ]]; then
    echo "${g}: PASS — the plan neither deletes nor creates ${JUMP_GATE_CI_KEY_ADDR} (no live read)."
    return 0
  fi
  v="$(jump_holder_verdict "$root" 2>/dev/null)"
  if [[ "$v" == clear ]]; then
    echo "${g}: PASS — the plan rotates ${JUMP_GATE_CI_KEY_ADDR} (${touched} instance change(s)) and the jump holder is clear: committed a web host, live ssh. not the bastion."
    return 0
  fi
  echo "${g}: ABORT — ${v:-<empty verdict>}: the plan deletes or creates ${JUMP_GATE_CI_KEY_ADDR} while $(_jhg_why "$v"). The bastion bakes this key as soleur-jump's and is never re-rendered, so rotating it now cuts every CI jump. Order: drain (flip jump_holder to a web host), rotate, bastion-host-replace, flip back. ${tail}"
  return 1
}
