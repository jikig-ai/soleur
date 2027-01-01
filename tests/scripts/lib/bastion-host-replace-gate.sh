# shellcheck shell=bash
# Sourced plan gate for the bastion-host-replace dispatch (#12879, Guard 1; ADR-327 step 2b).
#
# THE ONLY CHECK BETWEEN THIS PLAN AND A DESTROY. The per-PR apply excludes every bastion address
# (OPERATOR_APPLIED_EXCLUSIONS) and the dispatch job's `if:` is exclusive with it, so nothing upstream
# grades this plan. Every arm below is load-bearing.
#
# PASS (rc=0) iff the plan matches ONE of two arms:
#
#   replace   (pin = a server id)  the dispatch pin, the Hetzner API and the plan's before.id name the
#             same ONE server (exactly one `soleur-bastion`, label role=bastion), compared as strings:
#             before.id is a string in plan JSON, the API id a number. The plan destroys exactly it
#             and recreates it; its NIC (before.server_id = pin, before.ip 10.0.1.70) is recreated,
#             or a bare create after a partial replace; its firewall attachment is an update or a bare
#             create (before null) and binds the NEW, still-unknown id (Q-R2); and the firewall's LIVE
#             binding is exactly the pinned server, or empty (a partial replace that never re-bound it).
#   recovery  (pin = none)  no soleur-bastion in the API AND none in prior_state: a bare create. The
#             attachment is a bare create or an update, and the firewall's LIVE binding is empty (Q-R1).
#             This departs from web-host-replace-gate.sh, which routes a bare create to the birth
#             route: here only this gate reads the API, so only it can prove zero servers (ADR-327
#             2026-11-28 addendum).
#
# THE LIVE BINDING (Q-R1 and Q-R2, amended 2026-11-28 on measurement): what an attachment update can unbind
# is what the firewall binds NOW, which the plan carries as hcloud_firewall.bastion's after.apply_to (the
# provider's Read fills it; the firewall is no-op). before.server_ids is state plus live and never shrinks,
# and the provider's Update never removes by it, so its values do not gate: it only has to be readable.
# The rule, the attachment-before rule (readable, no label selector, this firewall) and both messages live
# in bastion-gate-common.sh; its header has the measured provider facts. A missing, unknown, null or
# malformed apply_to, a second entry, another server, any label selector, or an apply_to in the firewall's
# configuration is LIVE BINDING, never a pass. The TOCTOU step re-reads the same binding before the apply.
#
# On BOTH arms: the host key and the firewall are exactly no-op (a key rotation is #13116), every other
# bastion-resources.txt member is exactly no-op (so an address step 3 adds is never destroy-eligible by
# default), nothing outside the list changes (betteruptime_heartbeat.bastion, which user_data references, is
# upstream and off the list: any planned change to it is refused by name; that the render still references
# it is terraform-target-parity.test.ts's, not this gate's), the replacement is cpx12 /
# soleur-bastion / role=bastion, and the create-side checks shared with the birth gate hold
# (bastion-gate-common.sh: NIC IP pin, inline firewall_ids, zero-rule firewall, no label binding, the
# attachment binding read from configuration references).
#
# Lost state while Hetzner still holds soleur-bastion is REFUSED (#13117, which depends on #13116:
# losing state loses the host key). There is no third arm.
#
# PER-ADDRESS ACTIONS (the allow-set is bastion-resources.txt beside this file; no override):
#   hcloud_server.bastion               replace: ["delete","create"]           recovery: ["create"]
#   hcloud_server_network.bastion       replace: ["delete","create"]|["create"] recovery: ["create"]
#   hcloud_firewall_attachment.bastion  replace: ["update"]|["create"]         recovery: ["update"]|["create"]
#   every other listed address          ["no-op"]
#
# OUTPUT. Only addresses, actions, ids and attribute names are printed, never a value: on a replace the
# plan JSON carries the host's private key in clear text (the key is a no-op, so prior_state and its
# change hold every private_key_* field). API strings are printed through @json; an API id or before.id
# only once the whole value is digits (anything else prints <non-numeric>, which equals no pin). Every
# ABORT ends with "NOTHING HAS BEEN DESTROYED — this gate runs before the apply."
#
# R10 (#12867 J-a; Ruled by CTO agent 2026-12-07, amended 2026-12-08 D1). A replace never mints a host key; rotation is
# #13116's pin-first sequence. The per-address table enforces it on BOTH arms, recovery included: the host key's row is
# exactly ["no-op"], an indexed key address is out of scope, and a deposed second entry fails "exactly once". There is no
# separate host-key function: it refused only plans this gate already refuses.
#
# DR-1 (#12867 J-a). bastion_replace_jump_refusal <pin> [repo-root] runs after this gate in the plan step and again in the
# TOCTOU step: pin `none` (recovery) returns 0 without a read; any other pin refuses unless
# tests/scripts/lib/jump-holder-gate.sh's jump_holder_verdict is exactly `clear` (the committed jump holder is a web host
# AND the live ssh. ingress is not the bastion AND the live read succeeded). Replacing the bastion while it holds the
# jump would cut every CI dial through it.
#
# Usage:  source tests/scripts/lib/bastion-host-replace-gate.sh
#         bastion_host_replace_gate <plan-json> <expected-id|none> <hetzner-servers-json-file>  # 0 PASS, 1 ABORT
#         bastion_replace_jump_refusal <pin|none> [repo-root]                                 # DR-1: 0 PASS, 1 ABORT
#         bastion_replace_identity <pin|none> <hetzner-servers-json-file> <before-id|none>     # the gate's identity check
#         bastion_replace_next_dispatch <pre-ids|none> <hetzner-servers-json-file|-> <0|1|unread>
#
# The literal addresses, IP, name, role and server type are bastion-gate-common.sh's _BGC_* constants.

# shellcheck source=tests/scripts/lib/plan-gate-preamble.sh
if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then
  _BHRG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=/dev/null
  source "${_BHRG_DIR}/plan-gate-preamble.sh"
fi
# The create-side checks shared with bastion-host-birth-gate.sh (R3): sourced UNCONDITIONALLY from this
# file's own directory (see that file's header); a failed source makes the calls return 127 and refuse.
# shellcheck source=tests/scripts/lib/bastion-gate-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/bastion-gate-common.sh"
_BHRG_LIST="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/bastion-resources.txt"
# DR-1's verdict (and C2): sourced UNCONDITIONALLY from this file's own directory, like bastion-gate-common.sh above.
# Under the workflow's `bash -e` a failed source stops the step at this line. Without -e it leaves jump_holder_verdict
# undefined: the call returns 127 with an empty verdict, DR-1 refuses, and the declare -F fallback below names why.
# shellcheck source=tests/scripts/lib/jump-holder-gate.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/jump-holder-gate.sh"
# The one copy of the dispatch command template (_bbv_dispatch_line), loaded by next_dispatch only.
_BHRG_BBV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/lib/bastion-boot-verify.sh"
_BHRG_TAIL="NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Next: dispatch with plan_only=true and read the summary's live-id and next-dispatch lines."

_bhrg_abort() { echo "${1}: ABORT — ${2} ${_BHRG_TAIL}"; }

# _bhrg_pin_ok <pin>: the pin's shape, under LC_ALL=C (a locale must not widen [0-9]).
_bhrg_pin_ok() { local LC_ALL=C; [[ "${1:-}" =~ ^([1-9][0-9]{0,11}|none)$ ]]; }

# bastion_replace_identity <pin|none> <servers-doc> <before-id|none> [gate-name]
# The identity the gate checks on the saved server read: count 1, the exact name, role bastion, and
# id == pin == before.id; or count 0 and no before for `none`. Any unreadable document refuses. (The
# TOCTOU step does not call it: its fresh read must project-equal this graded document.)
bastion_replace_identity() {
  local pin="${1:-}" doc="${2:-}" before="${3:-}" g="${4:-bastion_replace_identity}" n ids
  if ! _bhrg_pin_ok "$pin"; then
    _bhrg_abort "$g" "pin argument malformed: it must be a Hetzner server id (^[1-9][0-9]{0,11}\$) or the literal none."
    return 1
  fi
  if [[ -z "$doc" || ! -f "$doc" ]] || ! jq -e '.servers | arrays' < "$doc" >/dev/null 2>&1; then
    _bhrg_abort "$g" "HETZNER DOCUMENT UNREADABLE: the server read has no .servers array (missing, unparseable or not an array). An unreadable answer is not zero servers."
    return 1
  fi
  n=$(jq '.servers | length' < "$doc" 2>/dev/null)
  plan_gate_assert_numeric "$g" "api_count=${n}" || return 1
  ids=$(jq -r '[.servers[] | (.id | tostring) | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end] | join(",")' < "$doc" 2>/dev/null)
  if [[ "$pin" == none ]]; then
    if [[ "$n" -ne 0 ]]; then
      _bhrg_abort "$g" "LOST STATE: pin none but the Hetzner project still holds ${n} soleur-bastion server(s) (ids ${ids:-none}). This route refuses lost state while a server is live: that is #13117, which depends on #13116 (losing state loses the host key). Do not use the birth route either."
      return 1
    fi
    if [[ "$before" != none ]]; then
      _bhrg_abort "$g" "RECOVERY REFUSED: pin none but the plan's hcloud_server.bastion carries a before (state holds it). Pin the id the API reports instead."
      return 1
    fi
    return 0
  fi
  if [[ "$n" -gt 1 ]]; then
    _bhrg_abort "$g" "API COUNT: ${n} servers are named soleur-bastion (ids ${ids}); refusing to guess which one this dispatch may destroy. Inspect the Hetzner project now."
    return 1
  fi
  if [[ "$n" -eq 0 ]]; then
    _bhrg_abort "$g" "IDENTITY MISMATCH: pin=${pin} but the Hetzner project holds no soleur-bastion (api_ids=none, before.id=${before}). If a prior replace destroyed it, re-dispatch with expected_bastion_server_id=none."
    return 1
  fi
  if ! jq -e --arg n "$_BGC_NAME" '.servers[0].name == $n' < "$doc" >/dev/null 2>&1; then
    _bhrg_abort "$g" "API NAME MISMATCH: the server the API returned is named $(jq -c '.servers[0].name | @json' < "$doc" 2>/dev/null), not exactly \"${_BGC_NAME}\" (the ?name= filter is never trusted alone)."
    return 1
  fi
  if ! jq -e --arg r "$_BGC_ROLE" '.servers[0].labels.role == $r' < "$doc" >/dev/null 2>&1; then
    _bhrg_abort "$g" "API ROLE MISMATCH: soleur-bastion's role label is $(jq -c '.servers[0].labels.role | @json' < "$doc" 2>/dev/null), not \"${_BGC_ROLE}\"."
    return 1
  fi
  if ! jq -e '(.servers[0].id | type) == "number" and (.servers[0].id | tostring | test("\\A[0-9]+\\z"))' < "$doc" >/dev/null 2>&1; then
    _bhrg_abort "$g" "API ID NOT NUMERIC: the API's server id is not a number."
    return 1
  fi
  if ! jq -e --arg pin "$pin" --arg b "$before" '(.servers[0].id | tostring) == $pin and $pin == $b' < "$doc" >/dev/null 2>&1; then
    _bhrg_abort "$g" "IDENTITY MISMATCH: pin=${pin} api_ids=${ids} before.id=${before}. All three must name the same server: the dispatch input, the live Hetzner API and the plan's hcloud_server.bastion before.id."
    return 1
  fi
  return 0
}

# bastion_replace_jump_refusal <pin|none> [repo-root]: DR-1 (header). The repo root defaults to this file's repository.
bastion_replace_jump_refusal() {
  local pin="${1-}" root="${2:-}" g=bastion_replace_jump_refusal v why
  if ! _bhrg_pin_ok "$pin"; then
    _bhrg_abort "$g" "pin argument malformed: it must be a Hetzner server id (^[1-9][0-9]{0,11}\$) or the literal none."
    return 1
  fi
  if [[ "$pin" == none ]]; then
    echo "${g}: PASS — pin none (recovery): no bastion is live to hold the jump; no live read."
    return 0
  fi
  [[ -n "$root" ]] || root="${_JHG_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
  v="$(jump_holder_verdict "$root")"   # its cause line (stderr) lands in the log above the ABORT
  if [[ "$v" == clear ]]; then
    echo "${g}: PASS — the jump holder is clear (committed a web host, every live ssh. rule is its address): replacing the bastion cuts no CI dial."
    return 0
  fi
  if declare -F _jhg_why >/dev/null 2>&1; then why="$(_jhg_why "$v"). $(_jhg_remedy "$v")"; else why="the jump-holder gate did not load."; fi
  _bhrg_abort "$g" "${v:-<empty verdict>}: replacing the bastion while it may hold the jump would cut every CI jump through it. ${why}"
  return 1
}

bastion_host_replace_gate() {
  local plan_json="${1:-}" pin="${2-}" doc="${3:-}" g="bastion_host_replace_gate"
  local allow_json arm before_id prior_has out_of_scope bad_actions missing nic_before_ok
  local att_rebound shape_type shape_name shape_role offenders api_ids
  local srv="$_BGC_WANT_ADDR" key="$_BGC_KEY_ADDR" nic="$_BGC_NIC_ADDR" att="$_BGC_ATT_ADDR" ip="$_BGC_NIC_IP"
  if ! _bhrg_pin_ok "$pin"; then
    _bhrg_abort "$g" "pin argument malformed: it must be a Hetzner server id (^[1-9][0-9]{0,11}\$) or the literal none."
    return 1
  fi
  arm=replace
  [[ "$pin" == none ]] && arm=recovery

  plan_gate_assert_readable     "$g" "$plan_json" || { _bhrg_abort "$g" "the plan is unreadable (the line above)."; return 1; }
  plan_gate_assert_classifiable "$g" "$plan_json" || { _bhrg_abort "$g" "the plan is unclassifiable (the line above)."; return 1; }
  bastion_gate_load_allow "$g" "$_BHRG_LIST" || { _bhrg_abort "$g" "the allow-set list refused (the line above)."; return 1; }
  allow_json="$BASTION_GATE_ALLOW_JSON"

  before_id=$(jq -r --arg s "$srv" '[.resource_changes[] | select(.address == $s) | .change.before | select(type == "object") | .id | select(. != null) | tostring | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end][0] // "none"' < "$plan_json" 2>/dev/null)
  [[ -n "$before_id" ]] || before_id=unread
  prior_has=$(jq --arg s "$srv" '[(.prior_state // {}) | .. | objects | select(.address? == $s and has("values"))] | length' < "$plan_json" 2>/dev/null)
  out_of_scope=$(jq --argjson allow "$allow_json" '[.resource_changes[]
    | select(.change.actions | any(. != "no-op" and . != "read"))
    | select(IN(.address; $allow[]) | not)] | length' < "$plan_json" 2>/dev/null)
  # The per-address action table (header). A listed address must appear exactly once, with an allowed set.
  bad_actions=$(jq -r --arg arm "$arm" --argjson allow "$allow_json" --arg s "$srv" --arg n "$nic" --arg t "$att" '
    def allowed($a):
      if $a == $s then (if $arm == "replace" then [["delete","create"]] else [["create"]] end)
      elif $a == $n then (if $arm == "replace" then [["delete","create"],["create"]] else [["create"]] end)
      elif $a == $t then [["update"],["create"]]
      else [["no-op"]] end;
    . as $p | [ $allow[] as $a | [$p.resource_changes[] | select(.address == $a)] as $e
      | select(($e | length) == 1 and (any(allowed($a)[]; . == $e[0].change.actions) | not))
      | "\($a) planned \($e[0].change.actions | tojson)" ] | join("; ")' < "$plan_json" 2>/dev/null) || bad_actions="<jq failed>"
  missing=$(jq -r --argjson allow "$allow_json" '. as $p | [ $allow[] as $a | select(([$p.resource_changes[] | select(.address == $a)] | length) != 1) | $a ] | join(", ")' < "$plan_json" 2>/dev/null) || missing="<jq failed>"
  # Replace arm: the NIC record the replace deletes is pinned to the same server.
  nic_before_ok=$(jq --arg pin "$pin" --arg n "$nic" --arg ip "$ip" '[.resource_changes[] | select(.address == $n)
    | select((.change.actions != ["delete","create"])
          or (((.change.before.server_id? // null) | tostring) == $pin and (.change.before.ip? // null) == $ip))] | length' < "$plan_json" 2>/dev/null)
  # The attachment binds the NEW server: its server_ids stay unknown at plan time (a known old id is a no-op re-bind).
  att_rebound=$(jq --arg t "$att" '[.resource_changes[] | select(.address == $t)
    | select(((.change.after_unknown.server_ids? // null) == true)
          or (((.change.after_unknown.server_ids? // null) == [true]) and ((.change.after.server_ids? // null) == [null])))] | length' < "$plan_json" 2>/dev/null)
  shape_type=$(jq --arg s "$srv" --arg v "$_BGC_TYPE" '[.resource_changes[] | select(.address == $s) | select(.change.after.server_type? == $v)] | length' < "$plan_json" 2>/dev/null)
  shape_name=$(jq --arg s "$srv" --arg v "$_BGC_NAME" '[.resource_changes[] | select(.address == $s) | select(.change.after.name? == $v)] | length' < "$plan_json" 2>/dev/null)
  shape_role=$(jq --arg s "$srv" --arg v "$_BGC_ROLE" '[.resource_changes[] | select(.address == $s) | select(.change.after.labels.role? == $v)] | length' < "$plan_json" 2>/dev/null)
  bastion_gate_create_side_measure "$g" "$plan_json" "$pin" || { _bhrg_abort "$g" "a shared counter did not evaluate (the line above)."; return 1; }

  plan_gate_assert_numeric "$g" "prior_has=${prior_has}" "out_of_scope=${out_of_scope}" "nic_before_ok=${nic_before_ok}" \
    "att_rebound=${att_rebound}" "shape_type=${shape_type}" "shape_name=${shape_name}" \
    "shape_role=${shape_role}" || { _bhrg_abort "$g" "a counter did not evaluate (the line above)."; return 1; }

  api_ids=$(jq -r '[.servers[]? | (.id | tostring) | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end] | join(",")' < "$doc" 2>/dev/null) || api_ids=unread
  echo "${g}: arm=${arm} pin=${pin} api_ids=${api_ids:-none} before.id=${before_id} prior_has=${prior_has} out_of_scope=${out_of_scope} nic_before_ok=${nic_before_ok} att_before_bad=${BGC_ATT_BEFORE_BAD} att_before_unreadable=${BGC_ATT_BEFORE_UNREADABLE} att_before_labels=${BGC_ATT_BEFORE_LABELS} att_before_fw=${BGC_ATT_BEFORE_FW} att_rebound=${att_rebound} shape=${shape_type}/${shape_name}/${shape_role} nic_ip_ok=${BGC_NIC_IP_OK} fw_rules=${BGC_FW_RULES} fw_unreadable=${BGC_FW_UNREADABLE} fw_apply_to=${BGC_FW_APPLY_TO} att_labels=${BGC_ATT_LABELS} inline_fw=${BGC_INLINE_FW} att_ok=${BGC_ATT_OK}"

  bastion_replace_identity "$pin" "$doc" "$before_id" "$g" || return 1
  if [[ "$arm" == recovery ]]; then
    if [[ "$prior_has" -ne 0 ]]; then
      _bhrg_abort "$g" "RECOVERY REFUSED: pin none but prior_state still holds ${srv}. The recovery arm needs no server in state AND none in the API; pin the id the API reports."
      return 1
    fi
  fi
  if [[ "$out_of_scope" -ne 0 ]]; then
    offenders=$(jq -r --argjson allow "$allow_json" '[.resource_changes[] | select(.change.actions | any(. != "no-op" and . != "read"))
      | select(IN(.address; $allow[]) | not) | "\(.address) \(.change.actions | tojson)"] | .[0:10] | join(", ")' < "$plan_json" 2>/dev/null)
    _bhrg_abort "$g" "${out_of_scope} out-of-scope change(s): ${offenders}. A bastion replace changes only the addresses in bastion-resources.txt."
    return 1
  fi
  if [[ -n "$missing" ]]; then
    _bhrg_abort "$g" "${missing} is not in the plan exactly once. Every bastion address must appear in a scoped replace: one missing means the -target set is mis-scoped."
    return 1
  fi
  if [[ -n "$bad_actions" ]]; then
    if [[ "$bad_actions" == *"$key"* ]]; then
      _bhrg_abort "$g" "ACTION NOT ALLOWED: ${bad_actions}. The host key is exactly no-op on this route (ADR-327, F5); a deliberate rotation is #13116 and a key regenerated after lost state is #13117."
    else
      _bhrg_abort "$g" "ACTION NOT ALLOWED: ${bad_actions} (arm ${arm}; the per-address table is in this gate's header)."
    fi
    return 1
  fi
  if [[ "$arm" == replace ]]; then
    if [[ "$nic_before_ok" -ne 1 ]]; then
      _bhrg_abort "$g" "NIC BEFORE PIN: ${nic}'s delete is not of the pinned server's NIC (before.server_id must equal ${pin} and before.ip ${ip}). A NIC mapped onto another server would detach that server from the private network."
      return 1
    fi
  fi
  # The arms shared with the birth gate (the attachment's before, NIC IP pin, inline firewall_ids, firewall
  # content, the live binding, label bindings, the attachment binding): bastion-gate-common.sh.
  bastion_gate_create_side_judge "$g" "$plan_json" || { _bhrg_abort "$g" "a shared create-side check refused (the line above)."; return 1; }
  if [[ "$att_rebound" -ne 1 ]]; then
    _bhrg_abort "$g" "ATTACHMENT NOT RE-BOUND: ${att}'s after.server_ids is not the new server's still-unknown id ([null] with after_unknown [true], or wholly unknown). A known id is the old server's."
    return 1
  fi
  if [[ "$shape_type" -ne 1 ]]; then
    _bhrg_abort "$g" "REPLACEMENT SHAPE: after.server_type of ${srv} is not ${_BGC_TYPE}."
    return 1
  fi
  if [[ "$shape_name" -ne 1 ]]; then
    _bhrg_abort "$g" "REPLACEMENT SHAPE: after.name of ${srv} is not ${_BGC_NAME}."
    return 1
  fi
  if [[ "$shape_role" -ne 1 ]]; then
    _bhrg_abort "$g" "REPLACEMENT SHAPE: after.labels.role of ${srv} is not ${_BGC_ROLE}."
    return 1
  fi

  if [[ "$arm" == replace ]]; then
    echo "${g}: PASS — arm=replace: destroy and recreate soleur-bastion server ${pin} (pin = API id = before.id), its NIC recreated at 10.0.1.70, its zero-rule firewall re-bound to the new server by id, host key and firewall no-op, 0 out-of-scope changes."
  else
    echo "${g}: PASS — arm=recovery: create soleur-bastion (no server in the Hetzner project, none in state), its NIC at 10.0.1.70, its zero-rule firewall bound to it by id, host key and firewall no-op, 0 out-of-scope changes."
  fi
  return 0
}

# bastion_replace_next_dispatch <pre-ids|none> <servers-doc|-> <state-server: 0|1|unread>
# The one ready-to-run line the always-run summary prints, from a FRESH read (never a guess):
#   no server anywhere            -> expected_bastion_server_id=none
#   only a new id (not pre-apply) -> that id
#   only a pre-apply id           -> the same pin
# A failed read ("-"), a state read that failed, two servers, a non-numeric id, or the API and state
# disagreeing print a reason and no line.
bastion_replace_next_dispatch() {
  local pre="${1:-}" doc="${2:-}" state="${3:-}" n id line
  [[ "$pre" == none ]] && pre=""
  if [[ "$doc" == - || -z "$doc" || ! -f "$doc" ]] || ! jq -e '.servers | arrays' < "$doc" >/dev/null 2>&1; then
    echo "next dispatch: unread (API read failed); no line to copy"
    return 0
  fi
  if [[ "$state" != 0 && "$state" != 1 ]]; then
    echo "::error::bastion-host-replace: post-failure state read FAILED; no next dispatch"
    return 0
  fi
  n=$(jq '.servers | length' < "$doc" 2>/dev/null)
  if [[ "$n" == 0 ]]; then
    if [[ "$state" == 1 ]]; then
      echo "next dispatch: none applies (state holds hcloud_server.bastion but the Hetzner project shows no soleur-bastion); no line to copy. Read bastion-host.md 'Recovering a failed replace'."
      return 0
    fi
    id=none
  elif [[ "$n" == 1 ]]; then
    id=$(jq -r '.servers[0].id | tostring' < "$doc" 2>/dev/null)
    if ! (LC_ALL=C; [[ "$id" =~ ^[1-9][0-9]{0,11}$ ]]); then
      echo "next dispatch: the API's server id is not numeric; no line to copy"
      return 0
    fi
    if [[ "$state" == 0 ]]; then
      echo "next dispatch: none applies (the Hetzner project shows soleur-bastion ${id} but state holds no hcloud_server.bastion); no line to copy. Lost state, or an apply cut off before its state write: #13117, bastion-host.md 'Recovering a failed replace'."
      return 0
    fi
  else
    echo "next dispatch: ${n} soleur-bastion servers exist; refusing to guess, no line to copy"
    return 0
  fi
  if ! declare -F _bbv_dispatch_line >/dev/null 2>&1 && ! source "$_BHRG_BBV" >/dev/null 2>&1; then
    echo "next dispatch: the dispatch template (scripts/lib/bastion-boot-verify.sh) did not load; no line to copy"
    return 0
  fi
  line="$(_bbv_dispatch_line "$id")"
  if [[ "$id" != none && " ${pre} " == *" ${id} "* ]]; then
    echo "next dispatch (the pre-apply server ${id} is still the live one; same pin; rehearse, then re-run without plan_only): ${line}"
  elif [[ "$id" == none ]]; then
    echo "next dispatch (no soleur-bastion exists: the recovery arm; rehearse, then re-run without plan_only): ${line}"
  else
    echo "next dispatch (a new server ${id} exists; rehearse, then re-run without plan_only): ${line}"
  fi
  return 0
}

# ── F8 (#12867 C-a, Guard 4): no replace removes the only live tunnel connector ────────────────────────────────────────
#
#   bastion_connector_guard <target> <pin|-> <census-http-code> <census-body> <bastion-id> <expected> <sent-epoch> [server-state]
#     0 PASS, 1 ABORT. Pure: no read. target is `bastion` (pin = expected_bastion_server_id: a server id, or `none` for
#     recovery) or a web host key `web-<n>` (pin `-`). The census is the GET .../cfd_tunnel/<id>/connections answer.
#     The bastion id is its latest SENT connector id (stage tunnel_connector, detail connector_id=<uuid>, 72 h, the
#     current server only, read from the infra-only Sentry project that no client bundle carries): `none` when it sent none
#     (or no soleur-bastion exists), `unread` when the Hetzner or Sentry read failed, `-` when not read. That project's DSN
#     is not secret: the Tier-A Sentry tokens can read it, so an event can be forged (added, not removed), no single event
#     is proof, and the guard compares them (F12, CTO rulings 2026-12-31 and 2027-01-01). expected
#     is the committed holders count (tunnel-connector-holders.lock); sent-epoch is that event's time, or `-`.
#     server-state is Hetzner's word on the pinned bastion server: `off`, its creation time as an epoch, or `-` when it
#     was not read or did not read (the default, so a caller that passes none gets the refusing side). For a web target it is
#     `absent` when Hetzner lists no soleur-bastion: the refusal then names the recovery replace and claims no Sentry read.
#     (#13894 review, CTO rulings 2026-12-10.)
#     - Recovery (bastion, pin none) is exempt: no bastion is live, so it holds no connector. Nothing else is.
#     - An unreadable census REFUSES. Zero live connectors PASSES and two or more PASS (a replace then never removes
#       the only one): neither reads Hetzner or Sentry, so a vendor outage blocks no such replace.
#     - What counts as live (_bhrg_cg_count; CTO rulings 2026-12-28): an entry with at least one conn that Cloudflare does
#       not mark is_pending_reconnect. Cloudflare lists a cut connection for several minutes with that mark, so a
#       connector whose conns all carry it is neither live nor zero. Connectors are counted by distinct client_id: one
#       listed twice is one. With two live connectors nothing else matters. With fewer, the census REFUSES as unreadable
#       when an entry has no conns array, when two live entries do not show two readable ids, or when every listed
#       connector is pending (#13918).
#     - A bastion target whose server Hetzner reports `off` PASSES at one live connector and at each of those three,
#       whatever the ids say: an off server runs no connector. A failed census or holders-lock read still refuses first.
#     - Exactly one live connector: the target is judged. An unread bastion id, or a live entry without one readable
#       client_id, REFUSES. No bastion id: inert PASS only while the lock reads 1 (the shape before the bastion is a
#       holder). With the lock >= 2 it is no evidence of "no connector" (its sends may be lost), so it REFUSES as
#       IDENTITY UNKNOWN, except a bastion target when the live connector started before the pinned server was created
#       (run_at < created). A known id: the live id equal to it is taken for the bastion's, unless F12 below refuses; a bastion target whose id is not live
#       PASSES only when this server never sent the live id in 90 days and the live connector started more than 120 s
#       before that send, else IDENTITY CONTRADICTED or IDENTITY STALE refuses (STALE: a
#       restart's new id whose send was lost). The sent time is Sentry's receipt time: an old id still in flight across a
#       restart arrives after the new connector's start, by as long as the sender's retry waits (_BHRG_SEND_MARGIN). Two
#       ids sent in one second are not told apart; the margin refuses either pick. A connector listed twice counts from
#       its latest start, and every one of its entries' run_at must read.
#     - The census must not be older than the id: the live and plan forms read the clock before the census and take an id
#       sent at or after that moment as `unread` (cause=sent_after_census). Otherwise a bastion connector that restarts
#       between the two reads is judged as the old, already gone id and the guard PASSES (#13918 review). The sent
#       time is Sentry's receipt time for the bastion's own sends (they carry none); a forged event may carry another time, so
#       no pass may rest on it alone beyond the accepted residual. Sentry's skew against the runner is not measured.
#     - Lost sends: the id is sent daily (up to 1 h late), so one lost send leaves it at most 49 h old, inside the 72 h
#       window. Two in a row leave it up to 73 h old, so it can read as none for about an hour before the next send; three
#       do not fit. It then reads as none, and only the proofs above pass.
#     - A web host target with no id in 72 h (#13918 V-4): the live form then asks whether the CURRENT soleur-bastion server
#       sent exactly the live connector's id within 90 days. After one such event the connector is taken for the bastion's,
#       so the web host holds none and the replace passes, unless the next rule refuses. No event changes nothing (IDENTITY
#       UNKNOWN); a failed read is unread. The same question is asked for a bastion target whose latest sent id is not the
#       live one (F12), and of nobody else. Without it, a down web-2 connector and failing id sends made both replaces refuse
#       for good. An id never sent, or last sent more than 90 days ago, still does.
#     - Events that contradict each other (F12) REFUSE as IDENTITY CONTRADICTED, which names no host to replace. Four rules:
#       (1) a bastion target: the latest sent id is not the live one, but this server did send the live id within 90 days;
#       (2) a web target: the live id was sent as the bastion's, but the same server sent another id more than 120 s after the
#       live connector started, and a bastion's connector never goes back to an old id; (3) either target: the live id was sent
#       as the bastion's, but that connector started before the current bastion server was created; (4) a web target: the live id
#       was sent as the bastion's, but Hetzner reports that server off. Rules 2 and 3 count from the EARLIEST start, the
#       refusing side here. On a web target a start, status or creation that does not read, a start or another id's send not
#       before the census, or a full page without another id is unread. The accepted residual: ADR-327, addendum of 2027-01-01.
#     - Accepted residuals (with reasons: the ADR-327 addendum of 2026-12-28; those of F12: 2027-01-01): a dead connector that
#       Cloudflare still lists without is_pending_reconnect counts as live; the hand power-off in bastion-host.md runs
#       outside this guard, on written proofs, the owner's go and a deploy dial.
#     - Accepted false refusals (the same addendum), one of them here: a web host replace refuses on an entry without
#       conns even when the one readable live connector is the bastion's.
#   bastion_connector_guard_live <target> [pin|-]
#     The reads, then the guard. Recovery reads nothing. The census first: CF_API_TOKEN (the caller's, else Doppler
#     soleur/prd_terraform with the caller's DOPPLER_TOKEN) and the tunnel ids (TUNNEL_ACCOUNT_ID / TUNNEL_ID, else
#     `terraform output` of apps/web-platform/infra), as DR-1 reads them. Only when it reads one live connector (or, for a
#     bastion target, an unknown count): the holders lock, for a bastion target the pinned server's state (a Hetzner
#     read with HCLOUD_TOKEN; `off`, or an unknown count, ends the reads there), the bastion's server id (the pin on
#     the bastion route, which the replace gate has proved = API id = before.id; a Hetzner read with HCLOUD_TOKEN on the
#     web route) and the sent id (Sentry's org events endpoint with SENTRY_ACTIONS_RO_TOKEN, the infra project,
#     re-filtered client-side on stage, host_name and host_id; a full page reads as unread), then at most one 90-day question
#     on a bastion target and two on a web target. So a web run makes at most five reads (340 s: four of 80 s, and one
#     Hetzner attempt of 20 s) and a bastion run four (260 s). Every read failure prints at least one
#     `bastion_connector_guard_live: ... cause=<word>` line, never a credential.
#   Called from the plan step of bastion-host-replace.yml and the web_host_replace plan step of
#   apply-web-platform-infra.yml; test-bastion-host-replace-gate.sh's route sweep requires every job that replaces
#   hcloud_server.bastion or a web host to call it before its apply.
#
# The census library (scripts/tunnel-connector-census.sh) sets `-euo pipefail` at its top, so it is sourced with the
# caller's errexit, nounset and pipefail saved and restored: this library changes no shell option. They are read from
# `$-` and `shopt -qo`, never from `$(set +o)`: bash clears errexit inside a command substitution, so that capture
# reads `set +o errexit` and restoring it turned errexit OFF in every caller (#13894 review). A failed source leaves
# the classifier undefined, and the guard then refuses by name.
_BHRG_CENSUS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/tunnel-connector-census.sh"
_BHRG_BC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/lib/bearer-curl.sh"
_bhrg_o_e=0; [[ $- == *e* ]] && _bhrg_o_e=1
_bhrg_o_u=0; [[ $- == *u* ]] && _bhrg_o_u=1
_bhrg_o_p=0; shopt -qo pipefail && _bhrg_o_p=1
# shellcheck source=scripts/tunnel-connector-census.sh
source "$_BHRG_CENSUS" >/dev/null 2>&1 || true
set +eu +o pipefail
if ((_bhrg_o_e)); then set -e; fi
if ((_bhrg_o_u)); then set -u; fi
if ((_bhrg_o_p)); then set -o pipefail; fi
unset _bhrg_o_e _bhrg_o_u _bhrg_o_p
# How long before the bastion's send another host's connector must have started. Measured 2026-12-28: the sender's
# `--retry 1` waits out a Retry-After that its `-m 8` does not cap, so 60 s of Retry-After make about 77 s. (A bastion
# replaced since #12868 PR 1 stops retrying after 10 s; the margin stays for the older ones.)
_BHRG_SEND_MARGIN=120
# The entries that are live, each with its live conns only: a conn marked is_pending_reconnect is cut (an absent mark reads
# as live), and a cut conn's client_id never counts, not even inside an entry that serves.
_BHRG_SERVING='select((.conns | type) == "array") | .conns |= map(select((try .is_pending_reconnect catch null) != true)) | select(.conns | length > 0)'
# One server object -> `off`, or its creation as an epoch; an error when its status or created does not read.
_BHRG_SERVER_STATE='(.created | sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601 | floor | tostring) as $created
  | if (.status | type) != "string" or .status == "" then error("no status") else . end
  | if .status == "off" then "off" else $created end'
_BHRG_UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

_bhrg_cg_abort() { echo "${1}: ABORT — ${2} NOTHING HAS BEEN DESTROYED — this guard runs before the apply."; }
# _bhrg_cg_args_ok <target> <pin>: bastion with a pin (server id or none), or web-<n> with `-`.
_bhrg_cg_args_ok() {
  local LC_ALL=C
  [[ "${1:-}" =~ ^web-[1-9][0-9]{0,2}$ && "${2-}" == - ]] && return 0
  [[ "${1:-}" == bastion ]] && _bhrg_pin_ok "${2-}"
}

# _bhrg_cg_count <code> <body>: `<verdict> <n> <serving> <pending> <unmarked>`, the one count the verdict and the judge
# both use; the rules are in the header. The last three are for the log: listed entries that are live and that are cut, and
# conns without an is_pending_reconnect mark (above 0: Cloudflare may have stopped sending it, and a cut connector would
# read as live). Every verdict but `ok` has n = -1, so no test for 0, 1 or 2 matches it; the off pass and the judge name -1
# themselves, after census_unavailable is ruled out. The raw body goes through the shared classifier first: `.result[]`
# also walks an object, which would read as an empty census, and that PASSES.
_bhrg_cg_count() {
  local code="${1-}" body="${2-}" v n out
  read -r v n <<<"$(classify_connector_census "$code" "$body")"
  if [[ "$v" == census_unavailable ]]; then echo "$v $n"; return 0; fi
  out="$(jq -r 'def ids: [.[] | (try .client_id catch null)];
    def readable: type == "string" and test("\\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\\z");
    ([.result[] | select((.conns | type) == "array" and (.conns | length) > 0)] | length) as $listed
    | [.result[] | '"$_BHRG_SERVING"' | .conns] as $s | ($s | length) as $n
    | ([$s[] | ids[] | select(readable)] | unique | length) as $k
    | (if $k >= 2 and $n >= 2 then "ok \([$k, $n] | min)"
       elif any(.result[]; (.conns | type) != "array") then "conns_missing -1"
       elif $n >= 2 and any($s[]; any(ids[]; readable | not)) then "ids_unreadable -1"
       elif $n == 0 and $listed > 0 then "all_pending -1"
       else "ok \([$n, 1] | min)" end) + " \($n) \($listed - $n) "
      + ([.result[] | .conns | select(type == "array") | .[] | select((try (.is_pending_reconnect | type) catch "") != "boolean")] | length | tostring)' <<<"$body" 2>/dev/null)" || out=""
  [[ "$out" =~ ^[a-z_]+\ (-1|[0-9]+)(\ [0-9]+){3}$ ]] || out="census_unavailable -1"
  echo "$out"
}

# _bhrg_cg_live_ids <body-file>: the distinct client_ids of the live conns, one per line, or nothing and 1 when one of them
# is not a full id (census_live_client_ids, on the live conns only).
_bhrg_cg_live_ids() { census_live_client_ids "$(jq -c ".result |= map(${_BHRG_SERVING})" < "$1" 2>/dev/null)"; }

# _bhrg_cg_starts <body>: one `<client_id|?> <epoch|unread>` line per listed entry, pending ones too (a later start is the
# refusing side), in the answer's order: when it started
# (run_at). A missing, malformed or zero-date run_at is unread; `?` is an entry without exactly one readable client_id.
_bhrg_cg_starts() {
  jq -r '.result[] | select((.conns | type) == "array" and (.conns | length) > 0)
    | ([.conns[] | try .client_id catch null] | unique
       | if length == 1 and (.[0] | type == "string" and test("\\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\\z")) then .[0] else "?" end) + " "
      + (try (.run_at | sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601 | floor
              | if . > 0 then tostring else error("zero date") end) catch "unread")' <<<"${1-}" 2>/dev/null
}

bastion_connector_guard() {
  local target="${1-}" pin="${2-}" code="${3-}" body="${4-}" bid="${5-}" expected="${6-}" bt="${7-}" st="${8--}" g=bastion_connector_guard
  local v n serving pending unmarked ids k=0 short live ra starts reread="" wayout=""
  if ! _bhrg_cg_args_ok "$target" "$pin"; then
    _bhrg_cg_abort "$g" "argument malformed: the target is bastion with a pin (a server id or none) or web-<n> with the pin '-'."
    return 1
  fi
  if [[ "$target" == bastion && "$pin" == none ]]; then
    echo "${g}: PASS — pin none (recovery): no bastion is live, so it holds no connector; nothing was judged."
    return 0
  fi
  if [[ "$bid" != none && "$bid" != unread && "$bid" != - && ! "$bid" =~ $_BHRG_UUID_RE ]] \
     || ! [[ "$expected" == - || "$expected" =~ ^[1-9][0-9]{0,3}$ ]] || ! [[ "$bt" == - || "$bt" =~ ^[1-9][0-9]{0,11}$ ]] \
     || ! [[ "$st" == - || "$st" == off || "$st" =~ ^[1-9][0-9]{0,11}$ || "$st" == absent && "$target" != bastion ]]; then
    _bhrg_cg_abort "$g" "argument malformed: the bastion id is a lowercase UUID, none, unread or -; expected is a count or -; the sent time an epoch or -; the server state off, an epoch or -, or absent for a web target."
    return 1
  fi
  if ! declare -F classify_connector_census >/dev/null || ! declare -F census_live_client_ids >/dev/null; then
    _bhrg_cg_abort "$g" "CENSUS UNREADABLE: scripts/tunnel-connector-census.sh did not load, so the census cannot be judged."
    return 1
  fi
  read -r v n serving pending unmarked <<<"$(_bhrg_cg_count "$code" "$body")"
  if [[ "$target" == bastion ]]; then
    wayout=" Or, only once web-2's connector is confirmed to be the live one (bastion-host.md 'Powering the bastion off to pass the guard'), power soleur-bastion off on the owner's typed go: a bastion replace then passes."
  fi
  starts=""; [[ "$v" == census_unavailable ]] || starts="$(_bhrg_cg_starts "$body")" || starts=""
  if [[ -n "$starts" ]]; then echo "${g}: run_at $(sed -E 's/^([^ ]{1,8})[^ ]* /\1=/' <<<"$starts" | paste -sd' ' -)"; fi
  if [[ "$v" == census_unavailable || ! "$n" =~ ^(-1|[0-9]+)$ ]]; then
    _bhrg_cg_abort "$g" "CENSUS UNREADABLE: the tunnel's connections did not read (http=${code//[^0-9]/}, verdict ${v:-none}), so whether ${target}'s connector is the only live one is unknown. An unreadable census is never zero connectors. With http=200 the body was cut or is not a census: re-dispatch. Otherwise fix the read the cause line above names, or wait if curl retries that cause, then re-dispatch."
    return 1
  fi
  ids="$(_bhrg_cg_live_ids /dev/stdin <<<"$body")" || ids=""
  [[ -z "$ids" ]] || k="$(grep -c . <<<"$ids" || true)"  # ids is non-empty here, so grep -c counts >= 1
  short="$(cut -c1-8 <<<"$ids" | paste -sd, -)"
  echo "${g}: target=${target} live=${n/#-1/unknown} ids=${short} bastion_id=${bid:0:8} expected=${expected} serving=${serving} pending=${pending} unmarked=${unmarked}"
  if [[ "$target" == bastion && "$st" == off ]] && (( n == 1 || n == -1 )); then
    echo "${g}: PASS — soleur-bastion (server ${pin}) is off, so it runs no connector and this replace removes none."
    return 0
  fi
  case "$v" in
    conns_missing)
      [[ "$k" -ge 1 ]] || wayout=""  # the power-off's check needs the full id of every live entry (#13918 V-5)
      _bhrg_cg_abort "$g" "CENSUS UNREADABLE: a listed entry has no conns array, so whether it is live is unknown, and fewer than two others are live. Re-dispatch; if it repeats, bring a second connector live, which passes whatever that entry is.${wayout} If it still repeats, take it to the owner."
      return 1 ;;
    ids_unreadable)
      _bhrg_cg_abort "$g" "CENSUS UNREADABLE: two or more live entries but fewer than two readable client_ids, so they may be one connector. Re-dispatch; if it repeats, take it to the owner."
      return 1 ;;
    all_pending)
      _bhrg_cg_abort "$g" "CENSUS UNREADABLE: every listed connector is disconnected and Cloudflare still tracks it (is_pending_reconnect). That is not zero connectors. Wait 10 minutes, re-dispatch; if it repeats, take it to the owner."
      return 1 ;;
  esac
  if [[ "$n" -eq 0 ]]; then
    echo "${g}: PASS — 0 live connectors: the tunnel is already dark, and this replace removes none."
    return 0
  fi
  if [[ "$n" -ge 2 ]]; then
    echo "${g}: PASS — ${target}'s connector is not the only live one (live=${n}); no identity read is needed."
    return 0
  fi
  if [[ "$bid" == unread ]]; then
    _bhrg_cg_abort "$g" "BASTION ID UNREAD: one live connector, and the bastion's latest sent connector id did not read (the cause line above names it: the Hetzner server read, the Sentry read, the runner's clock, an id sent after the census, the live connector's start, or the server's status or creation). An unread id is never 'no id': fix that read, or wait if curl retries that cause, then re-dispatch. cause=sent_after_census and cause=start_after_census need no fix: re-dispatch, and if it repeats take it to the owner; an http_200 cause with a client_rc other than 0 means the body was cut: re-dispatch."
    return 1
  fi
  if [[ "$bid" == - || "$expected" == - ]]; then
    _bhrg_cg_abort "$g" "argument malformed: one live connector needs the bastion id and the holders count read."
    return 1
  fi
  if [[ "$k" -ne 1 ]]; then
    _bhrg_cg_abort "$g" "IDENTITY UNREADABLE: one live connector but ${k} readable client_id(s), so whether it is ${target}'s is unknown. Re-dispatch once the census lists the connector's client_id."
    return 1
  fi
  live="$ids"
  # The latest start of the live connector, or unread when any entry that lists it, or may list it (`?`), did not read:
  # later is the refusing side.
  ra="$(awk -v c="$live" '$1 == "?" { bad = 1 } $1 == c { if ($2 == "unread") bad = 1; else if ($2 + 0 > m + 0) m = $2 } END { print (bad || !m) ? "unread" : m }' <<<"$starts")"
  [[ "$ra" =~ ^[1-9][0-9]{0,11}$ ]] || ra=unread
  if [[ "$bid" == none ]]; then
    if [[ "$expected" -eq 1 ]]; then
      echo "${g}: PASS — inert: one live connector, no bastion id and one committed holder (the bastion is not a holder), so the bastion holds no connector."
      return 0
    fi
    if [[ "$target" == bastion ]]; then
      if [[ "$ra" != unread && "$st" != - ]] && (( ra < st )); then
        echo "${g}: PASS — bastion holds no live connector (the one live connector started before this server was created: run_at ${ra}, created ${st}), so this replace removes none."
        return 0
      fi
      [[ "$st" != - ]] || reread="The server's state did not read (the cause line above says why): fix that read if it names one, and re-dispatch first. Otherwise: "
      _bhrg_cg_abort "$g" "IDENTITY UNKNOWN: ${expected} committed holders, one live connector (client_id ${live:0:8}) and no bastion id in 72 h, so it may be the bastion's own with its id sends lost. It is provably another host's only if it started before this server was created: created ${st/#-/unread}, run_at ${ra}. ${reread}Bring a second connector live, or wait for the bastion's next daily send (bastion-connector-id.timer), then re-dispatch.${wayout}"
      return 1
    fi
    if [[ "$st" == absent ]]; then
      _bhrg_cg_abort "$g" "IDENTITY UNKNOWN: ${expected} committed holders, one live connector (client_id ${live:0:8}) and no soleur-bastion server exists, so the live one is taken to be ${target}'s and the only one. Rehearse a bastion replace with expected_bastion_server_id=none and plan_only=true (apply_target=bastion-host-replace), then run the real one; each dispatch needs the owner's typed go. Re-dispatch this one once the census shows two connectors."
      return 1
    fi
    _bhrg_cg_abort "$g" "IDENTITY UNKNOWN: ${expected} committed holders, one live connector (client_id ${live:0:8}), no bastion id in 72 h, and no send of the live id by this bastion server in 90 days, so the live one is ${target}'s by elimination and the only one (or the bastion's, with its id sends lost). First read why no id came: the current bastion server's tunnel_connector_install, _probe, _start and _id warnings, and fix the cause they name (bastion-host.md 'The tunnel connector' has the remedy for each; no warning proves nothing). Otherwise wait for the bastion's next daily send (bastion-connector-id.timer), then re-dispatch. If none comes, rehearse a bastion replace (apply_target=bastion-host-replace, plan_only=true), which this guard passes when the bastion is off or was created after the live connector started, then run the real one, only if the line on which the rehearsal passes says 'is off' or 'started before this server was created'; each dispatch needs the owner's typed go. Re-dispatch this one once the census shows two connectors. If it refuses too, replace nothing: bastion-host.md 'When every route refuses'."
    return 1
  fi
  if [[ "$target" != bastion ]]; then
    if [[ "$live" == "$bid" ]]; then
      echo "${g}: PASS — ${target} holds no live connector (by its sent events the one live connector is the bastion's), so this replace removes none. This rests on sent ids, and one forged event gives the same line: bastion-host.md 'A pass that rests on sent ids'."
      return 0
    fi
    _bhrg_cg_abort "$g" "SOLE LIVE CONNECTOR: ${target}'s connector (client_id ${live:0:8}) is the only live tunnel connector; replacing ${target} would leave deploy., ssh. and registry. dark. (After a bastion restart whose send was lost it is the bastion's: its next daily send then names it.) The events do not name this connector as the bastion's, but a send can be lost and an event can be forged. If the bastion's connector may be running, replace neither host and take it to the owner. Otherwise bring the bastion's connector up first (apply_target=bastion-host-replace, plan_only=true first; each dispatch needs the owner's typed go), then re-dispatch."
    return 1
  fi
  if [[ "$live" == "$bid" ]]; then
    _bhrg_cg_abort "$g" "SOLE LIVE CONNECTOR: by its sent events the bastion's connector (client_id ${live:0:8}) is the only live tunnel connector; replacing it would leave deploy., ssh. and registry. dark. An event can be forged. If web-2's connector may be running, replace neither host and take it to the owner. Otherwise bring web-2's connector up first (apply_target=web-host-replace, plan_only=true first; each dispatch needs the owner's typed go), then re-dispatch."
    return 1
  fi
  if [[ "$bt" == - || "$ra" == unread ]] || (( ra + _BHRG_SEND_MARGIN >= bt )); then
    _bhrg_cg_abort "$g" "IDENTITY STALE: the one live connector (client_id ${live:0:8}) is not the bastion's last sent id (${bid:0:8}), and it did not start more than ${_BHRG_SEND_MARGIN} s before that send (run_at ${ra}, sent ${bt}), so it may be the bastion's own after a restart whose send was lost. Wait for the bastion's next send (bastion-connector-id.timer, daily) or re-dispatch once the census shows another connector. No send within 25 h of the last one means that the bastion or its sends are down, and waiting longer does not help.${wayout}"
    return 1
  fi
  echo "${g}: PASS — bastion holds no live connector (the one live connector started more than ${_BHRG_SEND_MARGIN} s before its last send), so this replace removes none. This rests on sent ids, and one forged event gives the same line: bastion-host.md 'A pass that rests on sent ids'."
  return 0
}

# RETRIES (#13918): the two bc_curl reads below retry a transient failure twice (curl's --retry: a timeout, 408, 429, 500,
# 502, 503 or 504; newer versions also 522 and 524). No attempt starts after 60 s and each lasts at most 20 s, so one read
# ends within about 80 s. A 401, 403 or 520 is not retried, and neither is a 200 whose body was cut: never add
# --retry-all-errors. A read that still fails refuses as before, naming the last status and curl's exit code. The Hetzner
# read (_bhrg_cg_servers) is deliberately not retried. The census is read before Sentry, so a retry widens that gap;
# _bhrg_cg_judge refuses an id sent inside it.
# client_rc is bc_curl's exit code: curl's, or 2, 64 or 78 when bc_curl refused and sent nothing.
_BHRG_RETRIED="(curl retries, up to twice, a timeout, 408, 429, 500, 502, 503 or 504, and in newer versions 522 and 524; client_rc 2, 64 or 78 with http_000: bc_curl may have refused before any request)"

# _bhrg_cg_census <body-out>: the census read. The body goes to <body-out>; the HTTP code is printed (000 when no
# transfer happened, with a cause line on stderr). The token stays in this function's local: bc_curl reads it by name.
_bhrg_cg_census() {
  local out="${1:-}" code crc=0 root acct="${TUNNEL_ACCOUNT_ID:-}" tun="${TUNNEL_ID:-}" _bhrg_cf_tok="${CF_API_TOKEN:-}" m="bastion_connector_guard_live: census read failed"
  case "$-" in *x*) echo "${m} cause=xtrace_on" >&2; echo 000; return 0 ;; esac
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
  if [[ -z "$_bhrg_cf_tok" ]]; then
    _bhrg_cf_tok="$(doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw 2>/dev/null)" || { echo "${m} cause=doppler_cf_api_token_rc=$?" >&2; echo 000; return 0; }
  fi
  if [[ -z "$tun" ]]; then
    tun="$(terraform -chdir="${root}/apps/web-platform/infra" output -raw cf_tunnel_id 2>/dev/null)" || { echo "${m} cause=terraform_output_cf_tunnel_id_rc=$?" >&2; echo 000; return 0; }
  fi
  if [[ -z "$acct" ]]; then
    acct="$(terraform -chdir="${root}/apps/web-platform/infra" output -raw cf_tunnel_account_id 2>/dev/null)" || { echo "${m} cause=terraform_output_cf_tunnel_account_id_rc=$?" >&2; echo 000; return 0; }
  fi
  if ! (LC_ALL=C; [[ "$acct" =~ ^[0-9a-f]{32}$ && "$tun" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]); then
    echo "${m} cause=tunnel_ids_malformed" >&2; echo 000; return 0
  fi
  if ! declare -F bc_curl >/dev/null && ! source "$_BHRG_BC" >/dev/null 2>&1; then echo "${m} cause=bearer_curl_unloaded" >&2; echo 000; return 0; fi
  code="$(bc_curl bastion-connector-guard 'Authorization:Bearer :_bhrg_cf_tok' -- -sS --max-time 20 --retry 2 --retry-max-time 60 -o "$out" -w '%{http_code}' \
    "https://api.cloudflare.com/client/v4/accounts/${acct}/cfd_tunnel/${tun}/connections" 2>/dev/null)" || crc=$?
  [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
  if [[ "$code" != 200 ]]; then echo "${m} cause=http_${code} client_rc=${crc} ${_BHRG_RETRIED}" >&2
  elif [[ "$crc" -ne 0 ]]; then echo "${m% failed} ended early cause=http_200 client_rc=${crc}; its body is judged as it is" >&2; fi
  echo "$code"
}

# _bhrg_cg_servers: the soleur-bastion server list (GET /v1/servers?name=soleur-bastion) for the two readers below, which
# parse it and never print it; 1 with one cause line on stderr when it did not read.
_bhrg_cg_servers() {
  local doc why rc=0 m="bastion_connector_guard_live: the soleur-bastion server read failed"
  if ! declare -F _bbv_servers_doc >/dev/null && ! source "$_BHRG_BBV" >/dev/null 2>&1; then echo "${m} cause=boot_verify_unloaded" >&2; return 1; fi
  doc="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-servers.XXXXXXXX")" || { echo "${m} cause=mktemp_failed" >&2; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  why="$(_bbv_servers_doc "$doc")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then rm -f -- "$doc"; echo "${m} ${why#*FAILED } cause=hetzner_read" >&2; return 1; fi
  cat -- "$doc"
  rm -f -- "$doc"
}

# _bhrg_cg_server_state <pin>: `off`, the creation time as an epoch (any other status), or `-` and 1 with a cause line when
# the pinned server, its status or its created did not read. The server is chosen by id: a bastion being replaced can be
# listed beside another. jq parses the time: the suite replaces `date`.
_bhrg_cg_server_state() {
  local pin="${1-}" doc st
  doc="$(_bhrg_cg_servers)" || { echo -; return 1; }
  st="$(jq -r --arg pin "$pin" '[.servers[] | select((.id | tostring) == $pin)] | if length != 1 then error("not one server") else .[0] end
      | '"$_BHRG_SERVER_STATE" <<<"$doc" 2>/dev/null)" || st=""
  if [[ "$st" == off || "$st" =~ ^[1-9][0-9]{0,11}$ ]]; then echo "$st"; return 0; fi
  echo "bastion_connector_guard_live: the state of server ${pin//[^0-9]/} did not read (no such soleur-bastion, or no status or created; re-dispatch, and if it repeats take it to the owner) cause=server_unreadable" >&2
  echo -; return 1
}

# _bhrg_cg_bastion_sid <target> <pin>: the CURRENT soleur-bastion server id (the Sentry host_id filter) and, on the web route, a
# second word: `off`, its creation time as an epoch (any other status), or `-` when its status or creation did not read.
# `none` when no soleur-bastion exists, or `unread` and 1 (a failed read, or two servers: never a guess). On the bastion route
# the pin alone: _bhrg_cg_server_state read its creation.
_bhrg_cg_bastion_sid() {
  local target="${1:-}" pin="${2-}" doc n id born m="bastion_connector_guard_live: the soleur-bastion server read failed"
  if [[ "$target" == bastion ]]; then echo "$pin"; return 0; fi
  doc="$(_bhrg_cg_servers)" || { echo unread; return 1; }
  n="$(jq '.servers | length' <<<"$doc" 2>/dev/null)" || n=""
  id="$(jq -r '.servers[0].id // empty | tostring' <<<"$doc" 2>/dev/null)" || id=""
  if [[ "$n" == 0 ]]; then echo none; return 0; fi
  if [[ "$n" == 1 ]] && (LC_ALL=C; [[ "$id" =~ ^[1-9][0-9]{0,11}$ ]]); then
    born="$(jq -r '.servers[0] | '"$_BHRG_SERVER_STATE" <<<"$doc" 2>/dev/null)" || born=""
    [[ "$born" == off || "$born" =~ ^[1-9][0-9]{0,11}$ ]] || born=-
    echo "$id $born"; return 0
  fi
  echo "${m} cause=servers_${n:-unparsed}" >&2; echo unread; return 1
}

# _bhrg_cg_id_page <server-id> <&statsPeriod=...> [query term]: one page (100, newest first) of that server's connector-id
# events, on stdout; 1 with one cause line on stderr when it did not read in full (a failed read, no data array, or a row
# without one of the asked columns: missing or null, an empty string is a value). The project is the infra-only identity
# project, whose DSN is in no client bundle (#13894 review: the web-platform DSN is public, so anyone can forge its events).
# A holder of a Tier-A Sentry token can still forge an event here (header, F12), so no single event is proof.
_BHRG_ID_PROJECT=bastion-identity
_bhrg_cg_id_page() {
  local sid="${1:-}" tmp code crc=0 enc m="bastion_connector_guard_live: the Sentry read failed"
  if [[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}" ]]; then echo "${m} cause=SENTRY_ACTIONS_RO_TOKEN_unbound" >&2; return 1; fi
  if ! (LC_ALL=C; [[ "$sid" =~ ^[1-9][0-9]{0,11}$ ]]); then echo "${m} cause=server_id_malformed" >&2; return 1; fi
  if ! declare -F bc_curl >/dev/null && ! source "$_BHRG_BC" >/dev/null 2>&1; then echo "${m} cause=bearer_curl_unloaded" >&2; return 1; fi
  tmp="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-sentry.XXXXXXXX")" || { echo "${m} cause=mktemp_failed" >&2; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  enc="$(printf '%s' "project:${_BHRG_ID_PROJECT} stage:tunnel_connector host_name:soleur-bastion host_id:${sid}${3:+ $3}" | jq -sRr @uri)"
  code="$(bc_curl bastion-connector-guard 'Authorization:Bearer :SENTRY_ACTIONS_RO_TOKEN' -- -sS --max-time 20 --retry 2 --retry-max-time 60 -o "$tmp" -w '%{http_code}' \
    "https://de.sentry.io/api/0/organizations/jikigai-eu/events/?query=${enc}${2}&dataset=errors&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail" 2>/dev/null)" || crc=$?
  [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
  if [[ "$code" != 200 ]] || ! jq -e '.data | arrays' < "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"; echo "${m} cause=http_${code}_or_no_data_array client_rc=${crc} ${_BHRG_RETRIED}" >&2; return 1
  fi
  # A full page is told apart from an unreadable row by the caller: its rows may lack columns (F8-R11).
  if ! jq -e '(.data | length >= 100) or ([.data[] | (.stage, .host_name, .host_id, .timestamp, .detail)] | all(. != null))' < "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"; echo "${m} cause=columns_missing (a returned event lacks stage, host_name, host_id, timestamp or detail; re-dispatch, and if it repeats take it to the owner)" >&2; return 1
  fi
  cat -- "$tmp"; rm -f -- "$tmp"
}

# _bhrg_cg_sent_id <server-id>: `<id> <epoch|->`, the bastion's latest sent connector id on that server within 72 h and
# its time, `none` when it sent none, or `unread` and 1 (a failed read, a full page, or a row without one of its
# columns). The newest event carrying a well-formed connector_id wins; another server's never counts. A row that cannot be
# read in full may be the bastion's latest id, so it is never skipped.
_bhrg_cg_sent_id() {
  local sid="${1:-}" page id m="bastion_connector_guard_live: the Sentry read failed"
  page="$(_bhrg_cg_id_page "$sid" "&statsPeriod=72h")" || { echo unread; return 1; }
  # A full page may hide the real event under newer ones (anyone flooding the project): never read it as none.
  if ! jq -e '.data | length < 100' <<<"$page" >/dev/null 2>&1; then
    echo "${m} cause=page_full (100 or more connector ids sent in 72 h, so the bastion's connector is most likely restarting in a loop. First confirm that web-2's connector is live (bastion-host.md 'Powering the bastion off to pass the guard'), then power soleur-bastion off on the owner's typed go: a bastion replace then passes; a web host replace does not)" >&2
    echo unread; return 1
  fi
  id="$(jq -r --arg sid "$sid" '[.data[] | select(.stage == "tunnel_connector" and .host_name == "soleur-bastion" and (.host_id | tostring) == $sid)
      | {t: (.timestamp | tostring), id: (.detail | tostring | capture("(^|[^A-Za-z0-9_])connector_id=(?<id>[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})($|[^0-9a-f-])")? | .id)}
      | select(.id != null)] | sort_by(.t) | reverse
      | if length == 0 then "none" else .[0] | .id + " " + ((.t | sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601 | floor | tostring)? // "-") end' <<<"$page" 2>/dev/null)" || id=""
  if [[ "$id" == none ]] || [[ "${id%% *}" =~ $_BHRG_UUID_RE && "${id#* }" =~ ^([1-9][0-9]{0,11}|-)$ ]]; then echo "$id"; return 0; fi
  echo "${m} cause=event_projection_failed" >&2; echo unread; return 1
}

# _bhrg_cg_sent_ever <server-id> <connector-id>: `seen` when that server sent exactly that id within 90 days, `none` when it
# did not, or `unread` and 1 (#13918 V-4). Every condition of the query is checked again on the rows it returned.
_bhrg_cg_sent_ever() {
  local sid="${1:-}" live="${2:-}" page out m="bastion_connector_guard_live: the 90-day Sentry read failed"
  if [[ ! "$live" =~ $_BHRG_UUID_RE ]]; then echo "${m} cause=live_id_malformed" >&2; echo unread; return 1; fi
  page="$(_bhrg_cg_id_page "$sid" "&statsPeriod=90d" "detail:\"*${live}*\"")" || { echo unread; return 1; }
  out="$(jq -r --arg sid "$sid" --arg live "$live" 'if any(.data[]; .stage == "tunnel_connector" and .host_name == "soleur-bastion" and (.host_id | tostring) == $sid and .detail != null
      and (.detail | tostring | test("(^|[^A-Za-z0-9_])connector_id=" + $live + "($|[^0-9a-zA-Z-])"))) then "seen" elif (.data | length) >= 100 then "full" else "none" end' <<<"$page" 2>/dev/null)" || out=""
  if [[ "$out" == seen || "$out" == none ]]; then echo "$out"; return 0; fi
  echo "${m} cause=$([[ "$out" == full ]] && echo page_full || echo event_projection_failed)" >&2; echo unread; return 1
}

# _bhrg_cg_sent_other <server-id> <live-id> <start-epoch>: `<id> <epoch>`, the newest id other than <live-id> that this server
# sent more than _BHRG_SEND_MARGIN after <start-epoch>, `none` when it sent none such in 90 days, or `unread` and 1 (F12). It
# looks at every row, never at the newest one alone: a forged newest event would hide the genuine one below it. The query leaves
# the live id's own daily sends out, so they never fill the page; every condition is checked again on the rows it returned.
_bhrg_cg_sent_other() {
  local sid="${1:-}" live="${2:-}" ra="${3:-}" cut page out m="bastion_connector_guard_live: the 90-day contradiction read failed"
  if [[ ! "$live" =~ $_BHRG_UUID_RE ]]; then echo "${m} cause=live_id_malformed" >&2; echo unread; return 1; fi
  if ! (LC_ALL=C; [[ "$ra" =~ ^[1-9][0-9]{0,11}$ ]]); then echo "${m} cause=start_malformed" >&2; echo unread; return 1; fi
  cut=$((ra + _BHRG_SEND_MARGIN))
  page="$(_bhrg_cg_id_page "$sid" "&statsPeriod=90d" "!detail:\"*${live}*\" timestamp:>$(jq -rn --argjson t "$cut" '$t | strftime("%Y-%m-%dT%H:%M:%S")')")" || { echo unread; return 1; }
  out="$(jq -r --arg sid "$sid" --arg live "$live" --argjson cut "$cut" '
    def other: [.data[] | select(.stage == "tunnel_connector" and .host_name == "soleur-bastion" and (.host_id | tostring) == $sid) | {id: (.detail | tostring | capture("(^|[^A-Za-z0-9_])connector_id=(?<id>[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})($|[^0-9a-zA-Z-])")? | .id), t: .timestamp}
        | select(.id != $live) | .t |= (sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601 | floor) | select(.t > $cut)] | max_by(.t);
    (.data | length) as $n | other as $o
    | if $o then "\($o.id) \($o.t)" elif $n >= 100 then "full" else "none" end' <<<"$page" 2>/dev/null)" || out=""
  if [[ "$out" == none ]]; then echo none; return 0; fi
  if [[ "${out%% *}" =~ $_BHRG_UUID_RE && "${out#* }" =~ ^[1-9][0-9]{0,11}$ ]]; then echo "$out"; return 0; fi
  echo "${m} cause=$([[ "$out" == full ]] && echo page_full || echo event_projection_failed)" >&2; echo unread; return 1
}

# _bhrg_cg_expected: the committed holders count, from apps/web-platform/infra/tunnel-connector-holders.lock.
_bhrg_cg_expected() {
  connector_holders_expected "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/apps/web-platform/infra/tunnel-connector-holders.lock"
}

# _bhrg_cg_contradicted <g> <what> [<so what>]: the refusal for events that contradict each other (F12). It names no host to
# replace: the live connector may be either host's, and a web host replace could pass on it (ADR-327, the accepted residual).
_bhrg_cg_contradicted() {
  _bhrg_cg_abort "$1" "IDENTITY CONTRADICTED: ${2}. ${3:-An event is forged or the census lists a dead connector, so whose the one live connector is stays unknown.} Replace neither host, and do not restart the live connector to clear this. Rehearse again (plan_only=true) after 10 minutes. If it repeats, re-dispatch once the census shows two live connectors: the guard then needs no event. Otherwise take it to the owner (bastion-host.md 'When IDENTITY CONTRADICTED repeats')."
}

# _bhrg_cg_judge <g> <target> <pin> <code> <body-file> <epoch>: the verdict on a census already read; <epoch> is the time
# just before that read. Only when exactly one connector is live does it read further: the holders lock, for a bastion
# target the pinned server's state, then the bastion server id and the bastion's sent id. A server that is off needs no id. Then
# the 90-day question about the live connector's own id (a web target with no id in 72 h, or a bastion target with another latest
# id), and for a web target whose live id was sent as the bastion's, the question about another id after its start (header).
# An unknown count (n = -1 with a readable census) reads the lock and the state for a bastion target, and never an id. An id
# sent at or after <epoch>, or an unreadable <epoch>, is unread (header).
_bhrg_cg_judge() {
  local g="${1-}" target="${2-}" pin="${3-}" code="${4-}" body="${5-}" t0="${6-}" sid bid=- bt=- sent exp=- st=- v="" n="" live other first born
  if declare -F classify_connector_census >/dev/null; then read -r v n _ <<<"$(_bhrg_cg_count "$code" "$(cat -- "$body" 2>/dev/null)")"; fi
  if [[ "$n" == 1 || "$n" == -1 && "$v" != census_unavailable && "$target" == bastion ]]; then
    if ! exp="$(_bhrg_cg_expected 2>&1)"; then
      _bhrg_cg_abort "$g" "HOLDERS LOCK UNREADABLE: ${exp//$'\n'/ }"; return 1
    fi
    if [[ "$target" == bastion ]]; then
      st="$(_bhrg_cg_server_state "$pin")" || st=-
      case "$st" in
        off) echo "bastion_connector_guard_live: pinned server ${pin}: off" ;;
        -) echo "bastion_connector_guard_live: pinned server ${pin}: unread" ;;
        *) echo "bastion_connector_guard_live: pinned server ${pin}: created ${st}" ;;
      esac
    fi
  fi
  if [[ "$n" == 1 && "$st" != off ]]; then
    read -r sid born <<<"$(_bhrg_cg_bastion_sid "$target" "$pin")"
    if [[ "$sid" == unread || -z "$sid" ]]; then bid=unread
    elif [[ "$sid" == none ]]; then bid=none st=absent   # a web target only: the bastion route's id is its pin
    else
      sent="$(_bhrg_cg_sent_id "$sid")" || sent=unread
      read -r bid bt <<<"$sent"; bt="${bt:--}"
      if [[ ! "$t0" =~ ^[1-9][0-9]{0,11}$ ]]; then
        echo "bastion_connector_guard_live: the clock did not read before the census, so the bastion's id cannot be ordered against it cause=clock_unread" >&2
        bid=unread; bt=-
      elif [[ "$bt" != - ]] && (( bt >= t0 )); then
        echo "bastion_connector_guard_live: the bastion's id was sent at ${bt}, not before the census read at ${t0}, so the census may still show its previous connector cause=sent_after_census" >&2
        bid=unread; bt=-
      fi
      # (#13918 V-4) No id in 72 h: is the one live connector one this bastion server ever named? The header has the rule.
      # (F12) A bastion target whose latest sent id is not the live one: was the live id ever sent? One forged event is then no proof.
      live="$(_bhrg_cg_live_ids "$body")" || live=""
      [[ "$live" =~ $_BHRG_UUID_RE ]] || live=""  # no one full id: the guard refuses by itself
      if [[ -n "$live" ]] && { [[ "$bid" == none && "$target" != bastion && "$exp" -ge 2 ]] || [[ "$target" == bastion && "$bid" =~ $_BHRG_UUID_RE && "$bid" != "$live" ]]; }; then
        case "$(_bhrg_cg_sent_ever "$sid" "$live")" in
          seen) if [[ "$target" == bastion ]]; then
                  _bhrg_cg_contradicted "$g" "this bastion server sent the live connector's id (${live:0:8}) within 90 days, but its latest sent id is another one (${bid:0:8}, sent ${bt})" \
                    "The bastion's connector restarted and its old id's send arrived late, the census lists a dead connector, or an event is forged, so whose the one live connector is stays unknown. After such a restart the bastion's next daily send (within 25 h) ends this refusal, and the next dispatch then says SOLE LIVE CONNECTOR: follow that one."
                  return 1
                fi
                bid="$live"; echo "bastion_connector_guard_live: soleur-bastion (server ${sid}) sent the live connector's id (${live:0:8}) within 90 days, so that connector is taken for the bastion's unless another event contradicts it" ;;
          none) ;;
          *) bid=unread bt=- ;;
        esac
      fi
      # (F12) The events say the live connector is the bastion's: rules 2 to 4 of the header. `unread` (also for an entry that may
      # list the live connector, `?`) sorts as 0, so it comes first and refuses. A bastion target refuses anyway: here it only
      # learns not to blame the bastion.
      if [[ -n "$live" && "$bid" == "$live" ]]; then
        [[ "$target" != bastion ]] || born="$st"
        if [[ "$born" == off ]]; then
          _bhrg_cg_contradicted "$g" "the live connector's id (${live:0:8}) was sent as the bastion's, but Hetzner reports soleur-bastion (server ${sid}) off" "An off server runs no connector: that event is forged, or the census still lists the connector it ran before it went off."
          return 1
        fi
        other=none first="$(_bhrg_cg_starts "$(cat -- "$body" 2>/dev/null)" | awk -v c="$live" '$1 == c { print $2 } $1 == "?" { print "unread" }' | sort -n | sed -n 1p)"
        if [[ ! "$first" =~ ^[1-9][0-9]{0,11}$ || ! "$born" =~ ^[1-9][0-9]{0,11}$ ]]; then
          [[ "$target" == bastion ]] || other=unread
          echo "bastion_connector_guard_live: the live connector's start (${first:-unread}) or the status or creation of server ${sid} (${born:--}) did not read, so they cannot be ordered cause=start_or_created_unread" >&2
        elif (( first < born )); then
          _bhrg_cg_contradicted "$g" "the live connector's id (${live:0:8}) was sent as the bastion's, but that connector started (${first}) before the current bastion server was created (${born})" "That event is forged or a clock is wrong, and the live connector is not this bastion server's."
          return 1
        elif [[ "$target" != bastion ]]; then
          if (( first >= t0 )); then
            echo "bastion_connector_guard_live: the live connector started at ${first}, not before the census read at ${t0}, so no later send can be told apart cause=start_after_census" >&2; other=unread
          else
            other="$(_bhrg_cg_sent_other "$sid" "$live" "$first")" || other=unread
            if [[ "$other" == *" "* ]] && (( ${other#* } >= t0 )); then
              echo "bastion_connector_guard_live: this bastion server sent another id (${other:0:8}) at ${other#* }, not before the census read at ${t0}, so the census may still show its previous connector cause=sent_after_census" >&2; other=unread
            fi
          fi
        fi
        if [[ "$other" == unread ]]; then bid=unread bt=-
        elif [[ "$other" != none ]]; then
          _bhrg_cg_contradicted "$g" "the live connector's id (${live:0:8}) was sent as the bastion's, but the same bastion server sent another id (${other:0:8}, sent ${other#* }) more than ${_BHRG_SEND_MARGIN} s after that connector started"
          return 1
        fi
      fi
    fi
  fi
  bastion_connector_guard "$target" "$pin" "$code" "$(cat -- "$body" 2>/dev/null)" "$bid" "$exp" "$bt" "$st"
}

bastion_connector_guard_live() {
  local target="${1-}" pin="${2:--}" g=bastion_connector_guard_live body code t0 rc=0
  if ! _bhrg_cg_args_ok "$target" "$pin" || [[ "$target" == bastion && "$pin" == none ]]; then
    bastion_connector_guard "$target" "$pin" "" "" - - -   # a malformed argument refuses; recovery passes: no read either way
    return
  fi
  body="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-census.XXXXXXXX")" || { _bhrg_cg_abort "$g" "mktemp failed, so nothing was read."; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  t0="$(date +%s)" || t0=""
  code="$(_bhrg_cg_census "$body")" || code=000
  _bhrg_cg_judge "$g" "$target" "$pin" "$code" "$body" "$t0" || rc=$?
  rm -f -- "$body"
  return "$rc"
}

# ── The plan guard (#13894 review, ruling E): every apply of a saved plan in this root ─────────────────────────────
# bastion_connector_plan_targets <plan.json>: one "<target> <pin>" line per connector-holder candidate the plan deletes
# (any actions holding "delete": a delete, or a replace in either order), module-prefixed addresses included:
# hcloud_server.bastion -> `bastion <change.before.id>`, hcloud_server.web["web-<n>"] -> `web-<n> -`. Refuses (a
# message and 1) a plan JSON without a resource_changes array or with one of these hosts lacking its actions, a bastion delete without a server id in its before
# (a delete is never the `none` recovery), and a web key that is not web-<n>.
bastion_connector_plan_targets() {
  local f="${1:-}" g=bastion_connector_guard_plan out line bad=""
  out="$(jq -r 'if (.resource_changes | type) != "array" then "NO_RESOURCE_CHANGES" else
      (.resource_changes[] | select(.mode == "managed" and .type == "hcloud_server" and (.name == "bastion" or .name == "web"))
       | if (.change.actions | type) != "array" then error("no actions") else . end
       | select((.change.actions | index("delete")) != null)
       | if .name == "bastion" then "bastion " + ((.change.before.id // "") | tostring)
         else ((.index // "") | tostring) + " -" end) end' < "$f" 2>/dev/null)" \
    || { _bhrg_cg_abort "$g" "the plan JSON did not parse, so its deletes are unknown."; return 1; }
  if [[ "$out" == NO_RESOURCE_CHANGES ]]; then
    _bhrg_cg_abort "$g" "the plan JSON has no resource_changes array, so its deletes are unknown (an unreadable plan is never read as deleting nothing)."
    return 1
  fi
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if ! (LC_ALL=C; [[ "$line" =~ ^bastion\ [1-9][0-9]{0,11}$ || "$line" =~ ^web-[1-9][0-9]{0,2}\ -$ ]]); then bad+=" [${line:0:40}]"; fi
  done <<<"$out"
  if [[ -n "$bad" ]]; then
    _bhrg_cg_abort "$g" "a deleted hcloud_server.bastion without a server id in change.before, or an hcloud_server.web key that is not web-<n>:${bad}."
    return 1
  fi
  [[ -z "$out" ]] || sort -u <<<"$out"
}

# bastion_connector_guard_plan <saved-plan>: run in the root, on the exact plan file the next apply applies. It runs
# `terraform show -json` on it; any failure refuses. A plan deleting no bastion or web server passes with no read and
# no credential. Otherwise the census is read ONCE and each deleted host is judged against it, as
# bastion_connector_guard_live judges one; any refusal refuses. A plan deleting two or more candidates while any
# connector is live refuses too (each alone may be "not the only live" while together they are all of them): replace
# them one at a time.
bastion_connector_guard_plan() {
  local plan="${1-}" g=bastion_connector_guard_plan doc targets t p code body t0 v n k bad=0
  if [[ $# -ne 1 || -z "$plan" || "$plan" == -* ]]; then _bhrg_cg_abort "$g" "argument malformed: one saved plan file."; return 1; fi
  if [[ ! -f "$plan" ]]; then _bhrg_cg_abort "$g" "the saved plan ${plan} is not a file here, so its deletes are unknown."; return 1; fi
  # The plan JSON is held in memory and handed to the reader on stdin: no temp file, so no write to a path built
  # from RUNNER_TEMP/TMPDIR (fixture-relative-assert) and nothing to clean up on any return path.
  if ! doc="$(terraform show -json "$plan" 2>/dev/null)"; then
    _bhrg_cg_abort "$g" "terraform show -json ${plan} failed, so the plan's deletes are unknown."; return 1
  fi
  targets="$(bastion_connector_plan_targets /dev/stdin <<<"$doc")" || { echo "$targets"; return 1; }
  if [[ -z "$targets" ]]; then
    echo "${g}: PASS — ${plan} deletes no bastion or web server; nothing was read."
    return 0
  fi
  k="$(wc -l <<<"$targets")"; k="${k//[!0-9]/}"
  echo "${g}: ${plan} deletes ${k} connector-holder candidate(s): $(cut -d' ' -f1 <<<"$targets" | tr '\n' ' ')"
  body="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-census.XXXXXXXX")" || { _bhrg_cg_abort "$g" "mktemp failed, so nothing was read."; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  t0="$(date +%s)" || t0=""
  code="$(_bhrg_cg_census "$body")" || code=000
  if [[ "$k" -gt 1 ]] && declare -F classify_connector_census >/dev/null; then
    read -r v n <<<"$(classify_connector_census "$code" "$(cat -- "$body" 2>/dev/null)")"
    if [[ "${v:-}" != census_unavailable && "${n:-}" =~ ^[1-9][0-9]*$ ]]; then
      rm -f -- "$body"
      _bhrg_cg_abort "$g" "MULTIPLE HOLDER DELETES: the plan deletes ${k} hosts that may hold connectors while ${n} connector(s) are live; replace them one at a time."
      return 1
    fi
  fi
  while read -r t p; do
    _bhrg_cg_judge "$g" "$t" "$p" "$code" "$body" "$t0" || bad=1
  done <<<"$targets"
  rm -f -- "$body"
  return "$bad"
}

# Run as a command: `bash <this file> connector-guard <target> [pin|-]` runs bastion_connector_guard_live in its own
# process and exits with its status (2 on any other first word). The web_host_replace plan step runs it so: SOURCING
# this file marks a workflow as a bastion-address replace for test-jump-holder-gate.sh's DR-1 sweep (its MARK), and that
# route replaces no bastion address. `sent-id <server id>` prints
# _bhrg_cg_sent_id's answer for scripts/lib/bastion-boot-verify.sh's connector check. Sourced, this block does nothing.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  case "${1:-}" in
    connector-guard) shift; bastion_connector_guard_live "$@"; exit $? ;;
    connector-guard-plan) shift; bastion_connector_guard_plan "$@"; exit $? ;;
    sent-id) shift; _bhrg_cg_sent_id "$@"; exit $? ;;
    *) echo "usage: bash ${0##*/} connector-guard <bastion <pin|none> | web-<n> -> | connector-guard-plan <saved-plan> | sent-id <server id>" >&2; exit 2 ;;
  esac
fi
