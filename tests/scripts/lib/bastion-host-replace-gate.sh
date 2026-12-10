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
#   bastion_connector_guard <target> <pin|-> <census-http-code> <census-body> <bastion-sent-id|none|unread>   # 0 PASS, 1 ABORT
#     Pure: no read. target is `bastion` (pin = expected_bastion_server_id: a server id, or `none` for recovery) or a
#     web host key `web-<n>` (pin `-`). The census is the GET .../cfd_tunnel/<id>/connections answer. The bastion id is
#     its latest SENT connector id (Sentry stage tunnel_connector, detail connector_id=<uuid>, 48 h, the current server
#     only), `none` when it sent none (or no soleur-bastion exists), `unread` when the read failed.
#     - Recovery (bastion, pin none) is exempt: no bastion is live, so it holds no connector. Nothing else is.
#     - An unreadable census, or an unread bastion id, REFUSES. Zero live connectors PASSES (a replace removes none).
#     - Active only when the bastion id is known or >= 2 connectors are live; otherwise inert (today's shape: one live
#       connector, web-2's, and no bastion id). An unknown id counts the bastion as holding no connector (F8 residual:
#       it fails open only on a double fault).
#     - The target's connector, keyed on the LIVE ids (census_live_client_ids), never on the committed holders: the
#       bastion's is the live client_id equal to its sent id; a web host's is identified by elimination (the live ids
#       that are not the bastion's). It REFUSES only when that connector is the sole live connector.
#   bastion_connector_guard_live <target> [pin|-]
#     The reads, then the guard. Recovery reads nothing. The census: CF_API_TOKEN (the caller's, else Doppler
#     soleur/prd_terraform with the caller's DOPPLER_TOKEN) and the tunnel ids (TUNNEL_ACCOUNT_ID / TUNNEL_ID, else
#     `terraform output` of apps/web-platform/infra), as DR-1 reads them. The bastion's server id: the pin on the bastion
#     route (the replace gate has already proved pin = API id = before.id); a Hetzner read (HCLOUD_TOKEN) on the web
#     route. The sent id: Sentry's org events endpoint with SENTRY_ACTIONS_RO_TOKEN (the query shape
#     fresh-host-boot-trail.sh's origin_query uses), re-filtered client-side on stage, host_name and host_id. Every read
#     failure prints one `bastion_connector_guard_live: ... cause=<word>` line, never a credential, and reads as unread.
#   Called from the plan step of bastion-host-replace.yml and the web_host_replace plan step of
#   apply-web-platform-infra.yml; test-bastion-host-replace-gate.sh's route sweep requires every job that replaces
#   hcloud_server.bastion or a web host to call it before its apply.
#
# The census library (scripts/tunnel-connector-census.sh) sets `-euo pipefail` at its top, so it is sourced with the
# caller's options saved and restored: this library changes no shell option. A failed source leaves the classifier
# undefined, and the guard then refuses by name.
_BHRG_CENSUS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/tunnel-connector-census.sh"
_BHRG_BC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/lib/bearer-curl.sh"
_BHRG_OPTS="$(set +o)"
# shellcheck source=scripts/tunnel-connector-census.sh
source "$_BHRG_CENSUS" >/dev/null 2>&1 || true
eval "$_BHRG_OPTS"; unset _BHRG_OPTS
_BHRG_UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

_bhrg_cg_abort() { echo "${1}: ABORT — ${2} NOTHING HAS BEEN DESTROYED — this guard runs before the apply."; }
# _bhrg_cg_args_ok <target> <pin>: bastion with a pin (server id or none), or web-<n> with `-`.
_bhrg_cg_args_ok() {
  local LC_ALL=C
  [[ "${1:-}" =~ ^web-[1-9][0-9]{0,2}$ && "${2-}" == - ]] && return 0
  [[ "${1:-}" == bastion ]] && _bhrg_pin_ok "${2-}"
}

bastion_connector_guard() {
  local target="${1-}" pin="${2-}" code="${3-}" body="${4-}" bid="${5-}" g=bastion_connector_guard
  local v n ids k=0 active mine="" short
  if ! _bhrg_cg_args_ok "$target" "$pin"; then
    _bhrg_cg_abort "$g" "argument malformed: the target is bastion with a pin (a server id or none) or web-<n> with the pin '-'."
    return 1
  fi
  if [[ "$target" == bastion && "$pin" == none ]]; then
    echo "${g}: PASS — pin none (recovery): no bastion is live, so it holds no connector; nothing was judged."
    return 0
  fi
  if [[ "$bid" != none && "$bid" != unread && ! "$bid" =~ $_BHRG_UUID_RE ]]; then
    _bhrg_cg_abort "$g" "argument malformed: the bastion id is a lowercase UUID, none or unread."
    return 1
  fi
  if ! declare -F classify_connector_census >/dev/null || ! declare -F census_live_client_ids >/dev/null; then
    _bhrg_cg_abort "$g" "CENSUS UNREADABLE: scripts/tunnel-connector-census.sh did not load, so the census cannot be judged."
    return 1
  fi
  read -r v n <<<"$(classify_connector_census "$code" "$body")"
  if [[ "$v" == census_unavailable || ! "$n" =~ ^[0-9]+$ ]]; then
    _bhrg_cg_abort "$g" "CENSUS UNREADABLE: the tunnel's connections did not read (http=${code//[^0-9]/}, verdict ${v:-none}), so whether ${target}'s connector is the only live one is unknown. An unreadable census is never zero connectors."
    return 1
  fi
  if [[ "$bid" == unread ]]; then
    _bhrg_cg_abort "$g" "SENTRY READ FAILED: the bastion's latest sent connector id (Sentry stage tunnel_connector, 48 h, the current server) was not read; the cause line above names why. An unread id is never 'no id': re-run once the read works."
    return 1
  fi
  if [[ "$n" -eq 0 ]]; then
    echo "${g}: target=${target} live=0 ids= bastion_id=${bid:0:8} active=0"
    echo "${g}: PASS — 0 live connectors: the tunnel is already dark, and this replace removes none."
    return 0
  fi
  active=0; if [[ "$bid" != none ]] || (( n >= 2 )); then active=1; fi
  ids="$(census_live_client_ids "$body")" || ids=""
  [[ -z "$ids" ]] || k="$(grep -c . <<<"$ids")"
  short="$(cut -c1-8 <<<"$ids" | paste -sd, -)"
  echo "${g}: target=${target} live=${n} ids=${short} bastion_id=${bid:0:8} active=${active}"
  if [[ "$active" -eq 0 ]]; then
    echo "${g}: PASS — inert: one live connector and no bastion id (the bastion holds no connector), the shape before the bastion is a holder."
    return 0
  fi
  if [[ "$k" -ne "$n" ]]; then
    _bhrg_cg_abort "$g" "IDENTITY UNREADABLE: ${n} live connector(s) but ${k} readable client_id(s), so which one is ${target}'s is unknown."
    return 1
  fi
  if [[ "$target" == bastion ]]; then
    if grep -qxF -- "$bid" <<<"$ids"; then mine="$bid"; fi
  else
    mine="$(grep -vxF -- "$bid" <<<"$ids")" || mine=""
  fi
  if [[ -z "$mine" ]]; then
    echo "${g}: PASS — ${target} holds no live connector (live=${n}), so this replace removes none."
    return 0
  fi
  if [[ "$k" -eq 1 && "$mine" == "$ids" ]]; then
    _bhrg_cg_abort "$g" "SOLE LIVE CONNECTOR: ${target}'s connector (client_id ${mine:0:8}) is the only live tunnel connector; replacing ${target} would leave deploy., ssh. and registry. dark. Bring another holder's connector up first (the census reads it live), then re-dispatch."
    return 1
  fi
  echo "${g}: PASS — ${target}'s connector is not the only live one (live=${n})."
  return 0
}

# _bhrg_cg_census <body-out>: the census read. The body goes to <body-out>; the HTTP code is printed (000 when no
# transfer happened, with a cause line on stderr). The token stays in this function's local: bc_curl reads it by name.
_bhrg_cg_census() {
  local out="${1:-}" code root acct="${TUNNEL_ACCOUNT_ID:-}" tun="${TUNNEL_ID:-}" _bhrg_cf_tok="${CF_API_TOKEN:-}" m="bastion_connector_guard_live: census read failed"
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
  code="$(bc_curl bastion-connector-guard 'Authorization:Bearer :_bhrg_cf_tok' -- -sS --max-time 20 -o "$out" -w '%{http_code}' \
    "https://api.cloudflare.com/client/v4/accounts/${acct}/cfd_tunnel/${tun}/connections" 2>/dev/null)" || true
  [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
  [[ "$code" == 200 ]] || echo "${m} cause=http_${code}" >&2
  echo "$code"
}

# _bhrg_cg_bastion_sid <target> <pin>: the CURRENT soleur-bastion server id (the Sentry host_id filter), `none` when no
# soleur-bastion exists, or `unread` and 1 (a failed read, or two servers: never a guess). The bastion route's pin.
_bhrg_cg_bastion_sid() {
  local target="${1:-}" pin="${2-}" doc why n id rc=0 m="bastion_connector_guard_live: the soleur-bastion server read failed"
  if [[ "$target" == bastion ]]; then echo "$pin"; return 0; fi
  if ! declare -F _bbv_servers_doc >/dev/null && ! source "$_BHRG_BBV" >/dev/null 2>&1; then echo "${m} cause=boot_verify_unloaded" >&2; echo unread; return 1; fi
  doc="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-servers.XXXXXXXX")" || { echo "${m} cause=mktemp_failed" >&2; echo unread; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  why="$(_bbv_servers_doc "$doc")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then rm -f -- "$doc"; echo "${m} ${why#*FAILED } cause=hetzner_read" >&2; echo unread; return 1; fi
  n="$(jq '.servers | length' < "$doc" 2>/dev/null)" || n=""
  id="$(jq -r '.servers[0].id // empty | tostring' < "$doc" 2>/dev/null)" || id=""
  rm -f -- "$doc"
  if [[ "$n" == 0 ]]; then echo none; return 0; fi
  if [[ "$n" == 1 ]] && (LC_ALL=C; [[ "$id" =~ ^[1-9][0-9]{0,11}$ ]]); then echo "$id"; return 0; fi
  echo "${m} cause=servers_${n:-unparsed}" >&2; echo unread; return 1
}

# _bhrg_cg_sent_id <server-id>: the bastion's latest sent connector id on that server within 48 h, `none` when it sent
# none, or `unread` and 1. The newest event carrying a well-formed connector_id wins; another server's never counts.
_bhrg_cg_sent_id() {
  local sid="${1:-}" tmp code enc id m="bastion_connector_guard_live: the Sentry read failed"
  if [[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}" ]]; then echo "${m} cause=SENTRY_ACTIONS_RO_TOKEN_unbound" >&2; echo unread; return 1; fi
  if ! (LC_ALL=C; [[ "$sid" =~ ^[1-9][0-9]{0,11}$ ]]); then echo "${m} cause=server_id_malformed" >&2; echo unread; return 1; fi
  if ! declare -F bc_curl >/dev/null && ! source "$_BHRG_BC" >/dev/null 2>&1; then echo "${m} cause=bearer_curl_unloaded" >&2; echo unread; return 1; fi
  tmp="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-sentry.XXXXXXXX")" || { echo "${m} cause=mktemp_failed" >&2; echo unread; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  enc="$(printf '%s' "project:web-platform stage:tunnel_connector host_name:soleur-bastion host_id:${sid}" | jq -sRr @uri)"
  code="$(bc_curl bastion-connector-guard 'Authorization:Bearer :SENTRY_ACTIONS_RO_TOKEN' -- -sS --max-time 20 -o "$tmp" -w '%{http_code}' \
    "https://de.sentry.io/api/0/organizations/jikigai-eu/events/?query=${enc}&statsPeriod=48h&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail" 2>/dev/null)" || true
  [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
  if [[ "$code" != 200 ]] || ! jq -e '.data | arrays' < "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"; echo "${m} cause=http_${code}_or_no_data_array" >&2; echo unread; return 1
  fi
  id="$(jq -r --arg sid "$sid" '[.data[] | select(.stage == "tunnel_connector" and .host_name == "soleur-bastion" and ((.host_id // "") | tostring) == $sid)
      | {t: (.timestamp // "" | tostring), id: ((.detail // "" | tostring) | capture("(^|[^A-Za-z0-9_])connector_id=(?<id>[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})($|[^0-9a-f-])")? | .id)}
      | select(.id != null)] | sort_by(.t) | reverse | (.[0].id // "none")' < "$tmp" 2>/dev/null)" || id=""
  rm -f -- "$tmp"
  if [[ "$id" == none ]] || [[ "$id" =~ $_BHRG_UUID_RE ]]; then echo "$id"; return 0; fi
  echo "${m} cause=event_projection_failed" >&2; echo unread; return 1
}

bastion_connector_guard_live() {
  local target="${1-}" pin="${2:--}" g=bastion_connector_guard_live body code sid bid rc=0
  if ! _bhrg_cg_args_ok "$target" "$pin" || [[ "$target" == bastion && "$pin" == none ]]; then
    bastion_connector_guard "$target" "$pin" "" "" none   # a malformed argument refuses; recovery passes: no read either way
    return
  fi
  body="$(umask 077; mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bhrg-census.XXXXXXXX")" || { _bhrg_cg_abort "$g" "mktemp failed, so nothing was read."; return 1; }  # lint-trap-ownership: ok sourced lib (a trap would clobber the caller's); rm -f on every return path; RUNNER_TEMP is wiped at job end
  code="$(_bhrg_cg_census "$body")" || code=000
  sid="$(_bhrg_cg_bastion_sid "$target" "$pin")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then bid=unread
  elif [[ "$sid" == none ]]; then bid=none
  else bid="$(_bhrg_cg_sent_id "$sid")" || bid=unread; fi
  rc=0; bastion_connector_guard "$target" "$pin" "$code" "$(cat -- "$body" 2>/dev/null)" "$bid" || rc=$?
  rm -f -- "$body"
  return "$rc"
}

# Run as a command: `bash <this file> connector-guard <target> [pin|-]` runs bastion_connector_guard_live in its own
# process and exits with its status (2 on any other first word). The web_host_replace plan step runs it so: SOURCING
# this file marks a workflow as a bastion-address replace for test-jump-holder-gate.sh's DR-1 sweep (its MARK), and that
# route replaces no bastion address. Sourced, this block does nothing.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  case "${1:-}" in
    connector-guard) shift; bastion_connector_guard_live "$@"; exit $? ;;
    *) echo "usage: bash ${0##*/} connector-guard <bastion <pin|none> | web-<n> ->" >&2; exit 2 ;;
  esac
fi
