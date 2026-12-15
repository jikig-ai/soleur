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
#   ci_key_rotation_gate <saved-plan> [repo-root]      (C2, R4; run-time binding: fix round 4, 2026-12-09)
#     The argument is the SAVED plan (tfplan), never its JSON: a file whose first non-space byte is `{` is refused
#     (json-argument), and so is a path starting with `-`. The gate runs `terraform show -json <saved-plan>` itself (in the
#     cwd; with JUMP_GATE_CHDIR set, `terraform -chdir="$JUMP_GATE_CHDIR" show -json <absolute plan path>`) into a mktemp
#     file, with the plan's sha256 taken before and after the show (a difference is changed-during-show), so the JSON it
#     grades is the applied file's.
#     PASS (0) when the plan neither deletes, creates nor forgets any instance of tls_private_key.ci_ssh or
#     terraform_data.root_authorized_keys (it is replaced exactly when the key changes), changes
#     doppler_secret.deploy_ssh_private_key in no way (any action but no-op/read: an update means the stored key changed),
#     and deletes or forgets no part of the bastion (an address in tests/scripts/lib/bastion-resources.txt, or any
#     hcloud_*.bastion), matched on .address or .previous_address, WITHOUT a live read, so an ordinary merge gains no
#     Cloudflare dependency. When it does, PASS only on the verdict `clear`. Anything else, an unreadable plan included, is
#     an ABORT line and 1. On PASS it records the plan's sha256 under
#     ${RUNNER_TEMP:-${TMPDIR:-/tmp}}/jump-gate-bind/<sha256 of the plan's absolute path> (an unwritable record is an ABORT).
#
#   ci_key_rotation_bound <saved-plan>
#     PASS (0) when the gate's record for this path exists and equals the plan's current sha256; else ABORT `unbound` (no
#     record: the gate did not pass on this path in this job) or `changed` (the bytes differ from what was graded) and 1.
#
#     Every `terraform apply` of apps/web-platform/infra that a workflow runs (the sweep in
#     tests/scripts/test-jump-holder-gate.sh states which; the applies in scripts/inngest-key-rotate.sh and
#     scripts/key-rotate.sh are guarded by those scripts' own exact-table gates, kr_gate and kk_gate, instead) is written:
#       source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
#       ci_key_rotation_gate tfplan || exit 1
#       ...                                   # (the apply step sources the library again if it is another step)
#       ci_key_rotation_bound tfplan || exit 1  # the code line IMMEDIATELY before the apply's logical line
#       terraform apply ... tfplan
#     The step needs DOPPLER_TOKEN in env only for the rare plan that touches the key (the loader above).
#     Rotation order (bastion-host.md): drain (holder off the bastion), rotate, replace, flip back.
#
# [repo-root] defaults to the repository this file lives in (never the cwd). Every ABORT is a `::error::` annotation:
# verdict ABORTs name the verdict and a per-verdict remedy; pre-verdict/binding ABORTs (`json-argument`, `bad-argument`,
# `unreadable-plan`, `changed-during-show`, `unevaluated`, `unrecorded`, `unbound`, `changed`) name their code and diagnostic message.
# Sourced, never executed: it defines functions and the JUMP_GATE_* constants and changes no shell option.

_JHG_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_JHG_REPO="$(cd "${_JHG_LIB_DIR}/../../.." && pwd)"
# shellcheck source=scripts/lib/jump-holder.sh
source "${_JHG_REPO}/scripts/lib/jump-holder.sh"
# shellcheck source=scripts/lib/tunnel-config-read.sh
source "${_JHG_REPO}/scripts/lib/tunnel-config-read.sh"

JUMP_GATE_BASTION_SSH_SERVICE="ssh://10.0.1.70:22"
JUMP_GATE_CI_KEY_ADDR="tls_private_key.ci_ssh"
# The key set (fix round 4, security P3): the Doppler copy of the private half (any change but no-op/read means the stored
# key changed) and the authorized_keys append (replaced exactly when the key changes) roll with the key.
JUMP_GATE_CI_SECRET_ADDR="doppler_secret.deploy_ssh_private_key"
JUMP_GATE_CI_AUTHKEYS_ADDR="terraform_data.root_authorized_keys"
JUMP_GATE_CI_AUTHKEYS_WEB2_ADDR="terraform_data.root_authorized_keys_web2"
JUMP_GATE_KEY_DESC="tls_private_key.ci_ssh, doppler_secret.deploy_ssh_private_key, terraform_data.root_authorized_keys or terraform_data.root_authorized_keys_web2"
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

# _jhg_sha256: the sha256 of stdin as 64 hex digits (sha256sum, or shasum -a 256 on a host without it), or rc 1.
_jhg_sha256() {
  local h
  if command -v sha256sum >/dev/null 2>&1; then h="$(sha256sum)" || return 1; else h="$(shasum -a 256)" || return 1; fi
  h="${h%% *}"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$h"
}
# _jhg_bindrec <plan>: the binding record's path for the plan's absolute path (its directory resolved with pwd -P).
_jhg_bindrec() {
  local d b k
  d="$(dirname -- "$1")"; b="$(basename -- "$1")"
  d="$(cd -- "$d" 2>/dev/null && pwd -P)" || return 1
  k="$(printf '%s' "${d%/}/${b}" | _jhg_sha256)" || return 1
  printf '%s/jump-gate-bind/%s' "${RUNNER_TEMP:-${TMPDIR:-/tmp}}" "$k"
}

ci_key_rotation_gate() {
  local plan="${1:-}" root="${2:-$_JHG_REPO}" g=ci_key_rotation_gate abs rec sum1 sum2 js rc=0
  local tail="This apply has not run."
  if [[ -z "$plan" || "$plan" == -* ]]; then
    echo "::error::${g}: ABORT — bad-argument: the saved plan path is empty or starts with '-'. ${tail}"
    return 1
  fi
  if [[ ! -f "$plan" ]]; then
    echo "::error::${g}: ABORT — unreadable-plan: the saved plan ${plan} is missing or not a file; an unreadable plan is not a plan without the key. ${tail}"
    return 1
  fi
  if [[ "$(LC_ALL=C tr -d ' \t\r\n\f\v\0' < "$plan" 2>/dev/null | head -c1)" == "{" ]]; then
    echo "::error::${g}: ABORT — json-argument: pass the saved plan (tfplan), not its JSON; the gate runs terraform show itself so the graded JSON is the applied plan's. ${tail}"
    return 1
  fi
  if ! abs="$(cd -- "$(dirname -- "$plan")" 2>/dev/null && pwd -P)" || ! rec="$(_jhg_bindrec "$plan")"; then
    echo "::error::${g}: ABORT — unrecorded: the saved plan's absolute path or its binding record path could not be computed. ${tail}"
    return 1
  fi
  abs="${abs%/}/$(basename -- "$plan")"
  rm -f -- "$rec" 2>/dev/null   # a refusal below leaves no record of an earlier pass on this path
  sum1="$(_jhg_sha256 < "$plan")" || sum1=""
  # lint-trap-ownership: ok — every return path below shreds/removes it, and a sourced library must not trap EXIT over its caller's (ADR-129 rule (c))
  js="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/jhg-show.XXXXXXXX")" || {
    echo "::error::${g}: ABORT — unreadable-plan: mktemp for the plan JSON failed. ${tail}"
    return 1; }
  if [[ -n "${JUMP_GATE_CHDIR:-}" ]]; then
    terraform -chdir="$JUMP_GATE_CHDIR" show -json "$abs" > "$js" || rc=$?
  else
    terraform show -json "$plan" > "$js" || rc=$?
  fi
  sum2="$(_jhg_sha256 < "$plan")" || sum2=""
  if [[ -z "$sum1" || "$sum1" != "$sum2" ]]; then
    shred -u -- "$js" 2>/dev/null || rm -f -- "$js"
    echo "::error::${g}: ABORT — changed-during-show: the saved plan's sha256 before terraform show (${sum1:0:12}) differs from after it (${sum2:0:12}), or could not be taken; the JSON graded may not be the plan applied. ${tail}"
    return 1
  fi
  if [[ "$rc" -ne 0 ]]; then
    shred -u -- "$js" 2>/dev/null || rm -f -- "$js"
    echo "::error::${g}: ABORT — unreadable-plan: terraform show -json ${plan} exited ${rc}; an unreadable plan is not a plan without the key. ${tail}"
    return 1
  fi
  rc=0
  _jhg_grade "$js" "$root" || rc=$?
  shred -u -- "$js" 2>/dev/null || rm -f -- "$js"
  [[ "$rc" -eq 0 ]] || return 1
  if ! ( umask 077; mkdir -p -- "${rec%/*}" && chmod 700 -- "${rec%/*}" && printf '%s\n' "$sum1" > "$rec" ) 2>/dev/null; then
    rm -f -- "$rec" 2>/dev/null
    echo "::error::${g}: ABORT — unrecorded: the binding record ${rec} could not be written, so ci_key_rotation_bound cannot tell this plan from another. ${tail}"
    return 1
  fi
  return 0
}

ci_key_rotation_bound() {
  local plan="${1:-}" g=ci_key_rotation_bound rec want have
  local tail="This apply has not run."
  if [[ -z "$plan" || "$plan" == -* ]] || ! rec="$(_jhg_bindrec "$plan")" || [[ ! -f "$rec" ]]; then
    echo "::error::${g}: ABORT — unbound: no ci_key_rotation_gate PASS is recorded for ${plan:-<empty>} in this job (it did not run, refused, or graded another path). ${tail}"
    return 1
  fi
  want="$(head -c 64 -- "$rec" 2>/dev/null)" || want=""
  have="$( [[ -f "$plan" ]] && _jhg_sha256 < "$plan")" || have=""
  if [[ ! "$want" =~ ^[0-9a-f]{64}$ || "$have" != "$want" ]]; then
    echo "::error::${g}: ABORT — changed: ${plan}'s sha256 (${have:0:12}) is not the one ci_key_rotation_gate graded (${want:0:12}); the file was rewritten after the gate. ${tail}"
    return 1
  fi
  echo "${g}: PASS — ${plan} is the plan ci_key_rotation_gate graded (sha256 ${want:0:12})"
  return 0
}

# _jhg_grade <plan.json> <repo-root>: the C2 verdict on one `terraform show -json` document (the gate's own show).
_jhg_grade() {
  local plan="${1:-}" root="${2:-$_JHG_REPO}" g=ci_key_rotation_gate touched tnames bdel bnames v what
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
  local is_key='def is(a; $k): (a // "") as $x | ($x == $k or ($x | startswith($k + "["))); def on($k): is(.address; $k) or is(.previous_address; $k)'
  local is_bas='def is(a; $k): (a // "") as $x | ($x == $k or ($x | startswith($k + "["))); def bas(a): (a // "") as $x | (($x | test($r)) or any($t[]; . as $k | is($x; $k))); bas(.address) or bas(.previous_address)'
  # The key set: the key and the authorized_keys reconcilers (web-1 and web-2, #10582 G1b PR-C) when deleted,
  # created or forgotten; the legacy Doppler secret on any action but no-op/read (defense-in-depth).
  local keysel='(((on($k) or on($a) or on($a2)) and (.change.actions | any(. == "delete" or . == "create" or . == "forget")))
      or (on($s) and (.change.actions | any(. != "no-op" and . != "read"))))'
  touched="$(jq --arg k "$JUMP_GATE_CI_KEY_ADDR" --arg a "$JUMP_GATE_CI_AUTHKEYS_ADDR" --arg a2 "$JUMP_GATE_CI_AUTHKEYS_WEB2_ADDR" --arg s "$JUMP_GATE_CI_SECRET_ADDR" \
      "${is_key}; [(.resource_changes // [])[] | select(${keysel})] | length" < "$plan" 2>/dev/null)" || touched=""
  tnames="$(jq -r --arg k "$JUMP_GATE_CI_KEY_ADDR" --arg a "$JUMP_GATE_CI_AUTHKEYS_ADDR" --arg a2 "$JUMP_GATE_CI_AUTHKEYS_WEB2_ADDR" --arg s "$JUMP_GATE_CI_SECRET_ADDR" \
      "${is_key}; [(.resource_changes // [])[] | select(${keysel}) | .address] | unique | join(\",\")" < "$plan" 2>/dev/null \
      | tr -cd 'a-z0-9_.,[]"-' | cut -c1-200)" || tnames=""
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
    echo "::error::${g}: ABORT — unevaluated: the plan's ${JUMP_GATE_KEY_DESC} or ${JUMP_GATE_BASTION_DESC} actions did not evaluate. ${tail}"
    return 1
  fi
  if [[ "$touched" -eq 0 && "$bdel" -eq 0 ]]; then
    echo "${g}: PASS — the plan neither deletes, creates nor forgets ${JUMP_GATE_CI_KEY_ADDR}, ${JUMP_GATE_CI_AUTHKEYS_ADDR} or ${JUMP_GATE_CI_AUTHKEYS_WEB2_ADDR}, changes no ${JUMP_GATE_CI_SECRET_ADDR}, and deletes or forgets no part of ${JUMP_GATE_BASTION_DESC} (no live read)."
    return 0
  fi
  v="$(jump_holder_verdict "$root")"   # its cause line (stderr) lands in the log above the ABORT
  if [[ "$v" == clear ]]; then
    echo "${g}: PASS — the plan changes ${tnames:-the CI key set} (${touched}) or deletes ${bnames:-part of the bastion} (${bdel}) and the jump holder is clear: committed a web host, every live ssh. rule its address."
    return 0
  fi
  if [[ "$bdel" -gt 0 ]]; then
    what="the plan deletes ${bnames:-part of the bastion} (a replace or detach) while $(_jhg_why "$v"); destroying the host that may hold the jump cuts every CI jump."
  else
    what="the plan changes ${tnames:-the CI key set} (of ${JUMP_GATE_KEY_DESC}) while $(_jhg_why "$v"). The bastion bakes the CI key as soleur-jump's and is never re-rendered, so rotating it while it may hold the jump cuts every CI jump."
  fi
  echo "::error::${g}: ABORT — ${v:-<empty verdict>}: ${what} $(_jhg_remedy "$v") ${tail}"
  return 1
}
