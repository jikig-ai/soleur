# shellcheck shell=bash
# jump-holder-gate.sh — DR-1's verdict and the C2 gate (#12867 J-a; Guards 4 and 5; ADR-327).
#
#   jump_holder_verdict <repo-root>
#     Prints exactly one word on stdout and returns 0 (2, and nothing printed, on a missing argument):
#       bastion-committed     the committed jump holder (tunnel.tf `local.jump_holder`, read by scripts/lib/jump-holder.sh)
#                             is `bastion`. The live config is NOT read.
#       committed-unreadable  the committed holder could not be read, or names no web target of the bridge's generator
#                             (write-ssh-config.sh --print-web-targets). Not read live.
#       bastion-live          some live ssh. rule (any hostname starting "ssh.") is the bastion's ssh service,
#                             JUMP_GATE_BASTION_SSH_SERVICE (bastion.tf local.bastion_private_ip, port 22; row A1 cross-checks it).
#       live-unexpected       some live ssh. rule is neither the committed holder's ssh://<ip>:22 nor the bastion's (an
#                             out-of-band edit, another spelling of an address): never read as clear.
#       live-unreadable       the live read failed or was refused, or found no ssh. rule.
#       clear                 the committed holder is a web host and EVERY live ssh. rule is exactly its ssh://<ip>:22.
#     Every verdict but `clear` also prints ONE line on stderr, `jump_holder_verdict: <verdict> cause=<word>`, naming what
#     was measured (a loader's exit code, the read helper's code, the services seen). It never holds a credential.
#     The live read is scripts/lib/tunnel-config-read.sh's tunnel_config_read (T5, shared with the ingress verifier).
#     Its credentials come from the caller's CF_API_TOKEN / TUNNEL_ACCOUNT_ID / TUNNEL_ID when set; any that is unset is
#     read the way verify-tunnel-ingress-origin.sh reads it: CF_API_TOKEN from Doppler soleur/prd_terraform (DOPPLER_TOKEN
#     from the caller's env), the two ids from `terraform output -raw cf_tunnel_id|cf_tunnel_account_id` of
#     <repo-root>/apps/web-platform/infra (an initialised root with the state backend credentials in env). The loaded values
#     ride only the one read call's environment: nothing is exported to the caller.
#
#   ci_key_rotation_gate <plan.json> [repo-root]      (C2, R4)
#     PASS (0) when the plan neither deletes, creates nor forgets any instance of tls_private_key.ci_ssh and deletes or
#     forgets no part of the bastion (an address in tests/scripts/lib/bastion-resources.txt, or any hcloud_*.bastion),
#     matched on .address or .previous_address, WITHOUT a live read, so an ordinary merge gains no Cloudflare dependency.
#     When it does, PASS only on the verdict `clear`. Anything else, an unreadable plan included, is an ABORT line and 1.
#     Run on `terraform show -json <saved plan>` before every `terraform apply` of apps/web-platform/infra that a workflow
#     runs (the sweep in tests/scripts/test-jump-holder-gate.sh states which; the applies in scripts/inngest-key-rotate.sh
#     and scripts/key-rotate.sh are guarded by those scripts' own exact-table gates, kr_gate and kk_gate, instead):
#       terraform show -json tfplan > "$RUNNER_TEMP/plan.json"
#       source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
#       ci_key_rotation_gate "$RUNNER_TEMP/plan.json" || exit 1
#     The step needs DOPPLER_TOKEN in env only for the rare plan that touches the key (the loader above).
#     Rotation order (bastion-host.md): drain (holder off the bastion), rotate, replace, flip back.
#
# [repo-root] defaults to the repository this file lives in (never the cwd). Every ABORT is a `::error::` annotation that
# names its verdict (or `unreadable-plan` / `unevaluated`) and a per-verdict remedy.
# Sourced, never executed: it defines functions and the JUMP_GATE_* constants and changes no shell option.

_JHG_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_JHG_REPO="$(cd "${_JHG_LIB_DIR}/../../.." && pwd)"
# shellcheck source=scripts/lib/jump-holder.sh
source "${_JHG_REPO}/scripts/lib/jump-holder.sh"
# shellcheck source=scripts/lib/tunnel-config-read.sh
source "${_JHG_REPO}/scripts/lib/tunnel-config-read.sh"

JUMP_GATE_BASTION_SSH_SERVICE="ssh://10.0.1.70:22"
JUMP_GATE_CI_KEY_ADDR="tls_private_key.ci_ssh"
# A plan that DELETES the bastion server (a replace: user_data, image and location are ForceNew) cuts the jump just as a
# key rotation does, wherever it is applied, so C2 covers it too (review 2026-12-08, #21: the DR-1 sweep marks only a
# literal -replace). So does deleting the bastion's network attachment (an ip change is ForceNew) or its firewall or
# firewall attachment (fix round 2026-12-08): every hcloud_* resource named `bastion` in apps/web-platform/infra/bastion.tf,
# matched by type prefix so a new one is covered, plus every address in the canonical bastion table
# (tests/scripts/lib/bastion-resources.txt; fix round 2: a resource named other than `bastion` joins the family there).
# A create alone (birth, recovery of a server already gone) deletes nothing and needs no read. A rename (moved{}) is
# matched on previous_address, and a `forget` counts as a delete. Residual: a move into a module
# (module.x.hcloud_server.bastion) is not matched (#13764).
JUMP_GATE_BASTION_RE='^hcloud_[a-z0-9_]+[.]bastion([[]|$)'
JUMP_GATE_BASTION_DESC="the bastion (an hcloud_*.bastion resource or a bastion-resources.txt address)"
JUMP_GATE_BASTION_TABLE="${_JHG_REPO}/tests/scripts/lib/bastion-resources.txt"

# _jhg_say <verdict> <cause>: the verdict on stdout, its measured cause on stderr.
_jhg_say() { printf 'jump_holder_verdict: %s cause=%s\n' "$1" "$2" >&2; echo "$1"; }

jump_holder_verdict() {
  local root="${1:-}" committed want tok acct tun cfg rc=0 svcs s n=0 bad="" bas=0
  [[ -n "$root" ]] || return 2
  local why
  # The reader's own reason rides the cause line, sanitized (fix round 2: it was discarded). No temp file (verification
  # pass 2026-12-09, #7): on a refusal the pure reader runs again with only its stderr captured; its reason line is
  # selected by prefix, so xtrace lines cannot become the holder or the reason.
  committed="$(jump_holder_committed "$root" 2>/dev/null)" || {
    why="$(jump_holder_committed "$root" 2>&1 >/dev/null | sed -n 's/^jump_holder_committed: refused (\(.*\))$/\1/p' | head -n1)" || true  # pipefail carries the reader's rc; the captured reason stands
    why="${why//[^A-Za-z0-9=._-]/_}"; why="${why:0:80}"
    _jhg_say committed-unreadable "holder_line_refused(${why:-no_reason})"; return 0; }
  if [[ "$committed" == bastion ]]; then _jhg_say bastion-committed committed_holder=bastion; return 0; fi
  want="$(bash "${root}/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" --print-web-targets 2>/dev/null \
    | awk -v h="$committed" '$1 == h { print "ssh://" $2 ":22" }')" || want=""
  [[ "$want" =~ ^ssh://[0-9.]+:22$ ]] || { _jhg_say committed-unreadable "holder_not_a_web_target(${committed})"; return 0; }
  # xtrace would print a loaded token: refuse before any credential read.
  case "$-" in *x*) _jhg_say live-unreadable xtrace_on; return 0 ;; esac
  tok="${CF_API_TOKEN:-}"; acct="${TUNNEL_ACCOUNT_ID:-}"; tun="${TUNNEL_ID:-}"
  if [[ -z "$tok" ]]; then
    tok="$(doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw 2>/dev/null)" || { _jhg_say live-unreadable "doppler_cf_api_token_rc=$?"; return 0; }
  fi
  if [[ -z "$tun" ]]; then
    tun="$(terraform -chdir="${root}/apps/web-platform/infra" output -raw cf_tunnel_id 2>/dev/null)" || { _jhg_say live-unreadable "terraform_output_cf_tunnel_id_rc=$?"; return 0; }
  fi
  if [[ -z "$acct" ]]; then
    acct="$(terraform -chdir="${root}/apps/web-platform/infra" output -raw cf_tunnel_account_id 2>/dev/null)" || { _jhg_say live-unreadable "terraform_output_cf_tunnel_account_id_rc=$?"; return 0; }
  fi
  # lint-trap-ownership: ok — every return path below rm -f's it, and a sourced library must not trap EXIT over its caller's (ADR-129 rule (c))
  cfg="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/jhg-cfg.XXXXXXXX")" || { _jhg_say live-unreadable mktemp_failed; return 0; }
  CF_API_TOKEN="$tok" TUNNEL_ACCOUNT_ID="$acct" TUNNEL_ID="$tun" tunnel_config_read "$cfg" >/dev/null 2>&1 || rc=$?
  # 78 xtrace, 121 refused before any request (token or id shape), 120 the API answered without success, else curl's code.
  if [[ "$rc" -ne 0 ]]; then rm -f -- "$cfg"; _jhg_say live-unreadable "tunnel_config_read_rc=${rc}"; return 0; fi
  svcs="$(tunnel_config_route_services "$cfg" ssh 2>/dev/null)" || svcs=""
  rm -f -- "$cfg"
  if [[ -z "$svcs" ]]; then _jhg_say live-unreadable no_ssh_route; return 0; fi
  # read -ra, not an unquoted `for s in $svcs`: no field is glob-expanded or dropped (fix round 2).
  local -a arr=()
  IFS=, read -ra arr <<< "$svcs"
  for s in "${arr[@]}"; do
    n=$((n + 1))
    [[ "$s" == "$JUMP_GATE_BASTION_SSH_SERVICE" ]] && bas=$((bas + 1))
    [[ "$s" == "$want" ]] || bad=1
  done
  if [[ "$bas" -gt 0 ]]; then _jhg_say bastion-live "ssh_rules=${n}"; return 0; fi
  # The services are printed sanitized (address characters only): the ingress is ours, but a row is never free text.
  if [[ -n "$bad" ]]; then _jhg_say live-unexpected "ssh_services=$(printf '%s' "$svcs" | tr -c 'A-Za-z0-9.:/,_-' '?' | head -c 200)_want=${want}"; return 0; fi
  echo clear
}

# _jhg_why <verdict>: the one-line reason an ABORT prints. _jhg_remedy <verdict>: what to do next, per verdict.
_jhg_why() {
  case "${1:-}" in
    bastion-committed) echo "the committed jump holder (apps/web-platform/infra/tunnel.tf local.jump_holder) is bastion" ;;
    committed-unreadable) echo "the committed jump holder could not be read or names no bridge web target (scripts/lib/jump-holder.sh, write-ssh-config.sh)" ;;
    bastion-live) echo "the LIVE ssh. tunnel ingress names ${JUMP_GATE_BASTION_SSH_SERVICE}, the bastion" ;;
    live-unexpected) echo "the LIVE ssh. tunnel ingress names a service other than the committed holder's (see the jump_holder_verdict cause line above)" ;;
    live-unreadable) echo "the live tunnel ingress could not be read, so it may name the bastion (a failed read is never clear; the cause line above names the failing read)" ;;
    *) echo "the verdict is not the word clear" ;;
  esac
}
_jhg_remedy() {
  case "${1:-}" in
    bastion-committed|bastion-live) echo "Order: drain (flip tunnel.tf local.jump_holder to a web host and apply), then the refused change (a CI-key rotation, then bastion-host-replace so the bastion bakes the new key; or the bastion replace alone), then flip back (runbooks/bastion-host.md)." ;;
    live-unexpected) echo "Reconcile the ssh. ingress with tunnel.tf (an apply of the tunnel config re-renders it) and re-run." ;;
    committed-unreadable) echo "Fix tunnel.tf's one top-level \`  jump_holder = \"<web-N|bastion>\"\` line (scripts/lib/jump-holder.sh states the rule) and re-run." ;;
    live-unreadable) echo "Fix the failing read named by the cause line (DOPPLER_TOKEN, the state backend credentials, CF_API_TOKEN, or Cloudflare's API) and re-run; do not drain on this verdict alone." ;;
    *) echo "Re-run; if it repeats, read jump_holder_verdict's cause line." ;;
  esac
}

ci_key_rotation_gate() {
  local plan="${1:-}" root="${2:-$_JHG_REPO}" g=ci_key_rotation_gate touched bdel bnames v what
  local tail="This apply has not run."
  # Input contract (fix round 2 of 2026-12-08). A plan document is an object with format_version. Its resource_changes,
  # when present, is a list. A real zero-change plan has NO resource_changes key (`terraform show -json` omits the empty
  # list; measured on Terraform 1.17.2), so absence reads as [], but only on a document that also has planned_values:
  # `terraform show -json` of STATE (or with no argument) prints format_version and no resource_changes either, and
  # grading state would pass a key rotation as "no changes". `has`, not `// []`: `//` turns a present null or false
  # into []. Synthesized fixtures carry format_version like a real plan.
  if [[ -z "$plan" || ! -f "$plan" ]] || ! jq -e 'type == "object" and has("format_version") and (if has("resource_changes") then (.resource_changes | type == "array") else has("planned_values") end)' < "$plan" >/dev/null 2>&1; then
    echo "::error::${g}: ABORT — unreadable-plan: the plan JSON is missing, unparseable, not a terraform show -json plan (no format_version, or state: no resource_changes and no planned_values), or its resource_changes is not a list; an unreadable plan is not a plan without the key. ${tail}"
    return 1
  fi
  local btab
  btab="$(grep -vE '^[[:space:]]*(#|$)' "$JUMP_GATE_BASTION_TABLE" 2>/dev/null | jq -R . | jq -sc .)" || btab=""
  [[ "$btab" == \[\"* ]] || btab=""
  # Each address is matched as it is now and as it was (previous_address: a moved{} rename), with any [index].
  local is_key='def is(a; $k): (a // "") as $x | ($x == $k or ($x | startswith($k + "["))); is(.address; $k) or is(.previous_address; $k)'
  local is_bas='def is(a; $k): (a // "") as $x | ($x == $k or ($x | startswith($k + "["))); def bas(a): (a // "") as $x | (($x | test($r)) or any($t[]; . as $k | is($x; $k))); bas(.address) or bas(.previous_address)'
  touched="$(jq --arg k "$JUMP_GATE_CI_KEY_ADDR" "[(.resource_changes // [])[] | select(${is_key})
      | select(.change.actions | any(. == \"delete\" or . == \"create\" or . == \"forget\"))] | length" < "$plan" 2>/dev/null)" || touched=""
  if [[ -n "$btab" ]]; then
    bdel="$(jq --arg r "$JUMP_GATE_BASTION_RE" --argjson t "$btab" "[(.resource_changes // [])[] | select(${is_bas})
        | select(.change.actions | any(. == \"delete\" or . == \"forget\"))] | length" < "$plan" 2>/dev/null)" || bdel=""
    bnames="$(jq -r --arg r "$JUMP_GATE_BASTION_RE" --argjson t "$btab" "[(.resource_changes // [])[] | select(${is_bas})
        | select(.change.actions | any(. == \"delete\" or . == \"forget\")) | .address] | join(\",\")" < "$plan" 2>/dev/null \
        | tr -cd 'a-z0-9_.,[]"-' | cut -c1-200)" || bnames=""
  else
    bdel=""   # an unreadable bastion table is an unevaluated plan, below
  fi
  if [[ ! "$touched" =~ ^[0-9]+$ || ! "$bdel" =~ ^[0-9]+$ ]]; then
    echo "::error::${g}: ABORT — unevaluated: the plan's ${JUMP_GATE_CI_KEY_ADDR} or ${JUMP_GATE_BASTION_DESC} actions did not evaluate. ${tail}"
    return 1
  fi
  if [[ "$touched" -eq 0 && "$bdel" -eq 0 ]]; then
    echo "${g}: PASS — the plan neither deletes, creates nor forgets ${JUMP_GATE_CI_KEY_ADDR} and deletes or forgets no part of ${JUMP_GATE_BASTION_DESC} (no live read)."
    return 0
  fi
  v="$(jump_holder_verdict "$root")"   # its cause line (stderr) lands in the log above the ABORT
  if [[ "$v" == clear ]]; then
    echo "${g}: PASS — the plan changes ${JUMP_GATE_CI_KEY_ADDR} (${touched}) or deletes ${bnames:-part of the bastion} (${bdel}) and the jump holder is clear: committed a web host, every live ssh. rule its address."
    return 0
  fi
  if [[ "$bdel" -gt 0 ]]; then
    what="the plan deletes ${bnames:-part of the bastion} (a replace or detach) while $(_jhg_why "$v"); destroying the host that may hold the jump cuts every CI jump."
  else
    what="the plan deletes or creates ${JUMP_GATE_CI_KEY_ADDR} while $(_jhg_why "$v"). The bastion bakes this key as soleur-jump's and is never re-rendered, so rotating it while it may hold the jump cuts every CI jump."
  fi
  echo "::error::${g}: ABORT — ${v:-<empty verdict>}: ${what} $(_jhg_remedy "$v") ${tail}"
  return 1
}
