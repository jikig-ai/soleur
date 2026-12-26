# shellcheck shell=bash
# Sourced birth gate for the web-host CREATE dispatch (#6730).
#
# THE INVERSE OF web2-retire-gate.sh. That gate permits destroys and requires
# host_creates == 0; this one requires EXACTLY ONE host create and permits no
# destroys at all. Its header carries the warning that binds this file: never grade
# one operation's plan against another operation's allow-set. They are siblings by
# shape and opposites by contract.
#
# WHY THIS GATE EXISTS AT ALL. Every automated route to `hcloud_server.web` HALTs on
# `host_creates > 0` (#6416: the per-PR apply can reach the server but not its
# `hcloud_server_network` attachment, so a birth there yields a host with no private
# IP and, transiently, no firewall). That HALT is correct and stays. This dispatch is
# the ONE route granted the capability, and this gate is the price: the HALT is not
# removed, it is INVERTED — "must never create a host" becomes "must create exactly
# the one host that was authorized, and nothing else."
#
# A NEW DISPATCH JOB INHERITS NOTHING. The per-PR HALT is a separate inline copy in
# the `apply` job, whose `if:` is mutually exclusive with every dispatch job. So this
# gate is not defense-in-depth behind an existing check — for this job it is the ONLY
# check. Treat every branch as load-bearing.
#
# PASS (rc=0) iff ALL of:
#   creates        == 1                exactly one hcloud_server is born
#   created address == the requested   the born host is the one authorized
#   destroys       == 0                purely additive; no delete/replace/forget
#   reboot_updates == 0                no live host is power-cycled by the birth
#   out_of_scope   == 0                nothing outside the birth fan-out changes
#   NIC + volume attachment each create — the two members the server's own creation
#                                        entails; their absence IS #6416 / data loss
#   volume born RAW                    the host's keyed hcloud_volume.workspaces[k] is
#                                        planned with NO format (#6931, ADR-143 R3 D2)
#   host key != web-1                  web-1 is refused by name (#6931 Guard 2, #6964)
#
# The first five are PROHIBITIONS; the sixth (and the raw-volume arm) are REQUIREMENTS. A gate built only from
# prohibitions cannot make a birth safe — it constrains what the plan may ALSO do, never
# what it must do — and this gate shipped that way until review found it accepted a plan
# whose only entry was the server create.
#
# WHY IDENTITY AND NOT JUST A COUNT. A count-only gate passes a plan that births
# exactly one host that is not the one requested. `hcloud_server.web["web-1"]` is the
# singleton behind the app.soleur.ai A record with no failover partner; birthing it
# by a mis-scoped `-target` would be a total outage, and it reads identical to a
# correct web-2 birth in every count-based check. The identity comparison is the arm
# that makes this gate worth having.
#
# WHY "NO DESTROYS" AND NOT "FEW DESTROYS". A replace is `["delete","create"]` — one
# create to a naive counter, while destroying a live host. Counting destroys
# separately and requiring zero is what separates a birth from a replace. Scoped
# host REPLACEMENT is a different operation with a different gate; it does not
# borrow this one.
#
# WHY A REBOOT ARM ON A CREATE-ONLY OPERATION. The birth `-target` set is not closed
# over the fleet. `hcloud_firewall_attachment.web` is a SINGLETON whose `server_ids`
# is `[for h in hcloud_server.web : h.id]`, and it MUST ride the birth — omit it and
# the new host boots with no firewall, which is half of the #6416 failure mode. But
# targeting it drags every `hcloud_server.web` instance into the plan, web-1
# included. A `placement_group_id` / `server_type` delta on web-1 then power-cycles
# the sole live origin behind app.soleur.ai, with zero destroys and a host-create
# count of exactly 1. Same surface as the #5911 `reboot_updates` counter in
# destroy-guard-filter-web-platform.jq, scoped to the same two attributes:
# `location`/`datacenter` force a full REPLACE, which shows up as a delete and is
# already caught by the destroy arm.
#
# THIS ARM IS LAYERED, NOT SOLE. An earlier comment here said such a plan was
# "invisible to every other arm" — false, and contradicted by this file's own test
# suite 130 lines further down. The out-of-scope allow-set is keyed on the requested
# host, so `hcloud_server.web["web-1"]` is out of scope on a web-2 birth and that arm
# catches it too. What this arm adds is the MESSAGE: the allow-set says "an address
# you did not authorize changed", which is true but does not tell an operator that
# the live origin was about to be power-cycled. It also survives a future widening of
# the allow-set, which would silence the backstop but not this. Both are real reasons;
# neither is "nothing else catches it".
#
# The `placement_group_id` half is currently UNREACHABLE: server.tf carries
# `lifecycle { ignore_changes = [..., placement_group_id] }`, so terraform never emits
# that delta. Kept because the arm should not silently narrow to one attribute if that
# ignore_changes entry is ever removed — but do not read it as live coverage.
#
# WHY AN ALLOW-SET RATHER THAN NESTED-BLOCK COUNTERS. The sibling per-PR guard counts
# deletions *inside* five Cloudflare block arrays, because that path legitimately
# changes Cloudflare resources and only the shrinkage is suspicious. This path
# changes NONE of them, so the stronger and simpler contract is that no such address
# may appear in the plan at all. That subsumes nested-block shrinkage without
# re-implementing five provider-schema-shaped counters that would drift on the next
# provider major (the v4→v5 `ingress_rule` rename is already documented as pending).
#
# FAIL-CLOSED. A missing file, unparseable JSON, a null `resource_changes`, or an
# empty host key all ABORT. This gate authorizes creating a billing host on the
# production network; "I could not check" must never read as "it is fine".
#
# THE RAW-VOLUME REQUIREMENT AND THE WEB-1 REFUSAL (#6931, Guard 2). The guest-side
# fresh-boot LUKS path treats a device that already reads as ext4 as a FATAL wrong plan and
# never reformats it, so the volume a birth hands it must be planned with NO `format`
# (null or absent; Hetzner formats at create when `format` is set). And web-1 is refused by
# name because `hcloud_volume_attachment.workspaces_luks` is hard-bound to web-1 and is
# outside the birth fan-out above; a web-1 birth through this job would hand back a
# host without its LUKS attachment. The raw-volume arm sits AFTER the prohibitions and the NIC /
# attachment requirement so those arms keep owning their own messages; the web-1 refusal sits FIRST,
# before the plan is even read, because it needs only the request (its pinned key is bound to the
# attachment's Terraform literal by terraform-target-parity.test.ts).
#
# Usage:  source tests/scripts/lib/web-host-birth-gate.sh
#         web_host_birth_gate <plan-json-file> <web-host-key>   # 0=PASS, 1=ABORT

# The birth fan-out, defined ONCE.
#
# It used to appear twice inside this function — once in the counting filter and once in
# the offenders extraction — differing only in `| length` vs `| join`. The counting copy
# decides the abort; the offenders copy only shapes the message, so drift between them
# degrades the one line an operator reads mid-abort without changing the verdict. Review
# mutation-proved the second copy was guarded by nothing: deleting a member from it left
# the suite fully green. `def allow($k)` mirrors git-data-host-replace-gate.sh, which
# terraform-target-parity.test.ts already extracts and pins against the workflow's
# -target list; the same assertion now covers this gate.
#
# KEEP IN LOCKSTEP WITH the -target list in apply-web-platform-infra.yml's web_host_create
# job. The parity test enforces it; this comment tells you why it will fail.
_WEB_HOST_BIRTH_ALLOW='def allow($k): [
      "hcloud_server.web[\"\($k)\"]",
      "hcloud_server_network.web[\"\($k)\"]",
      "hcloud_volume.workspaces[\"\($k)\"]",
      "hcloud_volume_attachment.workspaces[\"\($k)\"]",
      "hcloud_firewall_attachment.web",
      "cloudflare_record.app",
      "betteruptime_heartbeat.web_zot_consumer[\"\($k)\"]",
      "betteruptime_heartbeat.web_nic_guard[\"\($k)\"]",
      "betteruptime_heartbeat.web_bash_synthetic[\"\($k)\"]",
      "doppler_secret.web_zot_consumer_url[\"\($k)\"]",
      "doppler_secret.web_nic_guard_url[\"\($k)\"]",
      "doppler_secret.web_bash_synthetic_url[\"\($k)\"]"
];'

# The host key whose LUKS attachment lives OUTSIDE the birth fan-out (singleton
# `hcloud_volume_attachment.workspaces_luks`, server_id hardcoded to this host, ForceNew).
# Mirrors `_WEB_HOST_REPLACE_LUKS_PINNED_KEY` in web-host-replace-gate.sh. To lift the
# refusal, give the dispatch a key-conditional `-target` of that attachment (#6964 option 2)
# and replace this refusal with a key-conditional requirement arm (decision-challenges DC-3).
_WEB_HOST_BIRTH_LUKS_PINNED_KEY="web-1"

# THE FAIL-CLOSED PREAMBLE (#6997). A gate that authorises destructive production
# infrastructure must never let "I could not check" read as "it is fine". These three
# assertions refuse a plan document the gate cannot READ, cannot CLASSIFY, or whose
# counters did not evaluate — the shapes that otherwise score zero-of-everything and PASS.
#
# The `declare -F` guard makes the source idempotent: the workflow step may have sourced
# the preamble already, in either order.
# shellcheck source=tests/scripts/lib/plan-gate-preamble.sh
if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then
  _WHBG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=/dev/null
  source "${_WHBG_DIR}/plan-gate-preamble.sh"
fi

web_host_birth_gate() {
  local plan_json="$1" host_key="${2:-}"
  local want_addr creates destroys created_addr reboot_updates out_of_scope
  local offenders

  # THE ASSERTS LIVE INSIDE THE FUNCTION, AS ITS FIRST STATEMENTS, because they consume
  # $plan_json — a FUNCTION PARAMETER that does not exist at file scope. (Not, as an
  # earlier revision claimed, because a file-scope failure would fail open: `set -e` is
  # armed at every gate source site in apply-web-platform-infra.yml, so a file-scope
  # failure fails CLOSED. Getting the right answer from the wrong mechanism is still a
  # defect when the mechanism ends up in an ADR.)
  #
  # `|| return 1` also catches a 127 undefined-function status, so a preamble that failed
  # to source aborts the gate rather than silently skipping the check.
  plan_gate_assert_readable     "web_host_birth_gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "web_host_birth_gate" "$plan_json" || return 1

  if [[ -z "$host_key" ]]; then
    echo "web_host_birth_gate: ABORT — no host key supplied. The gate cannot verify WHICH host is being born without the request it is grading against, and a birth gate that does not check identity is a count check wearing a costume."
    return 1
  fi


  if [[ "$host_key" == "$_WEB_HOST_BIRTH_LUKS_PINNED_KEY" ]]; then
    echo "web_host_birth_gate: ABORT — this path REFUSES ${host_key} by name. Its LUKS volume attachment (hcloud_volume_attachment.workspaces_luks) is hard-bound to that host's server id and is NOT in this dispatch's birth fan-out, so a ${host_key} birth through here would produce a host with no LUKS attachment: it would boot, serve, and write /mnt/data to the ROOT DISK or mount the superseded plaintext volume. Mirrors web-host-replace's by-name refusal; the full fix is #6964. NOTHING HAS BEEN CREATED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  want_addr="hcloud_server.web[\"${host_key}\"]"

  # Read from the STRUCTURED plan JSON (terraform show -json), never stderr.
  #
  # THE READABILITY AND CLASSIFIABILITY CHECKS THAT USED TO LIVE HERE WERE DELETED IN
  # #6997 — plan_gate_assert_readable and plan_gate_assert_classifiable above are the same
  # assertions, and STRICTLY STRONGER on two shapes this gate's inline copy missed:
  #
  #   - `"actions": []`. The inline check tested `type != "array"` only, and `[]` IS an
  #     array — so it passed, and an empty actions array is invisible to every downstream
  #     arm at once (`[] | any(...)` is false, `[] | index("delete")` is null). That is the
  #     MEASURED hole: a happy 18-address birth that also carried
  #     hcloud_server.web["web-1"] with "actions": [] and "after": null — a destroy of the
  #     singleton behind app.soleur.ai — scored destroys=0, out_of_scope=0 and PASSED.
  #
  #   - a SCALAR `.change`. The inline form was a NEGATIVE search (`if jq -e '[…|select(bad)]
  #     | length > 0'`), which reads a jq ERROR as "condition false". `.change.actions` on a
  #     number raises, jq exits 5, and the gate reported the plan classifiable. The shared
  #     helper asserts the property POSITIVELY with `all(...)`, so an error lands on the
  #     abort side.
  #
  # This is why the retrofit was NOT "pure deletion changing no safety property", as #6997
  # and ADR-149 both originally claimed. Deleting these was a strict strengthening.
  creates=$(jq '[.resource_changes[] | select(.type == "hcloud_server") | select(.change.actions | index("create"))] | length' < "$plan_json" 2>/dev/null)

  # Any destroy-shaped action ANYWHERE in the plan, not just on hcloud_server: a birth
  # that deletes a sibling volume or attachment is not the additive operation that was
  # authorized. "forget" counts — a `removed{}` state-drop abandons a live billing
  # resource, which is not a destroy but is equally not a birth.
  destroys=$(jq '[.resource_changes[] | select(.change.actions | index("delete") or index("forget"))] | length' < "$plan_json" 2>/dev/null)

  # Reboot-forcing IN-PLACE update on ANY hcloud_server. TYPE-scoped, not
  # address-scoped: web-1 is the host this arm is really about, but git_data /
  # inngest / registry hold volumes whose power-cycle is no cheaper. Selecting
  # `actions == ["update"]` exactly never double-counts a replace (that carries a
  # "delete" and the destroy arm already owns it) and never fires on the create.
  reboot_updates=$(jq '[.resource_changes[]
    | select(.type == "hcloud_server")
    | select(.change.actions == ["update"])
    | select(.change.before.placement_group_id != .change.after.placement_group_id
          or .change.before.server_type       != .change.after.server_type)] | length' \
    < "$plan_json" 2>/dev/null)

  # Anything CHANGED whose address is not in this birth's fan-out. `no-op` entries
  # are excluded by listing the four mutating actions explicitly rather than negating
  # "no-op" — terraform also emits `read` for data sources, which is not a change
  # either, and an allow-list of verbs stays correct as the action vocabulary grows.
  #
  # IN(...) is exact-equality membership. `contains`/`inside` would substring-match,
  # so a bare `hcloud_server.web` — the whole for_each map — would satisfy the
  # keyed `hcloud_server.web["web-2"]` member and wave the entire fleet through.
  out_of_scope=$(jq -r --arg k "$host_key" "${_WEB_HOST_BIRTH_ALLOW}"'
    [ .resource_changes[]
      | select(.change.actions | any(. == "create" or . == "update" or . == "delete" or . == "forget"))
      | select(IN(.address; allow($k)[]) | not) ] | length' \
    < "$plan_json" 2>/dev/null)

  # Every counter is a non-negative integer BEFORE any arithmetic compares one.
  # A counter that did not evaluate is the empty string, and [[ "" -gt 0 ]] is FALSE
  # under bash coercion — so an uncomputed counter silently satisfies every threshold.
  # The shared helper names WHICH counter failed rather than reporting them all.
  plan_gate_assert_numeric "web_host_birth_gate" "creates=${creates}" "destroys=${destroys}" "reboot_updates=${reboot_updates}" "out_of_scope=${out_of_scope}" || return 1

  echo "web_host_birth_gate: requested=${host_key} host_creates=${creates} destroys=${destroys} reboot_updates=${reboot_updates} out_of_scope=${out_of_scope}"

  if [[ "$creates" -ne 1 ]]; then
    if [[ "$creates" -eq 0 ]]; then
      echo "web_host_birth_gate: ABORT — no host create in this plan. The dispatch asked to birth '${host_key}' and the plan births nothing: either the host already exists (a no-op the gate must not rubber-stamp) or the -target set is mis-scoped."
    else
      echo "web_host_birth_gate: ABORT — ${creates} hcloud_server creates; expected exactly 1. The -target set has escaped its scope; one authorization births one host."
    fi
    return 1
  fi

  if [[ "$destroys" -ne 0 ]]; then
    echo "web_host_birth_gate: ABORT — ${destroys} destroy/forget action(s). A birth is purely ADDITIVE. A replace (delete+create) reads as one create to a count check while destroying a live host; scoped host replacement is a different operation with its own gate and does not borrow this one."
    return 1
  fi

  created_addr=$(jq -r '[.resource_changes[] | select(.type == "hcloud_server") | select(.change.actions | index("create")) | .address][0]' < "$plan_json" 2>/dev/null)

  if [[ "$created_addr" != "$want_addr" ]]; then
    echo "web_host_birth_gate: ABORT — IDENTITY MISMATCH: the plan births ${created_addr} but the dispatch authorized ${want_addr} (key '${host_key}'). A count-only check passes this plan. If the born host is web-1, applying it would create the singleton behind the app.soleur.ai A record, which has no failover partner."
    return 1
  fi

  if [[ "$reboot_updates" -ne 0 ]]; then
    echo "web_host_birth_gate: ABORT — ${reboot_updates} reboot-forcing in-place update(s) on a LIVE hcloud_server (placement_group_id or server_type). A birth must not power-cycle a running host. This is reachable because hcloud_firewall_attachment.web is a singleton over the whole for_each map, so targeting it pulls every web host into the plan — including web-1, the sole live origin behind app.soleur.ai. Apply the reboot as its own maintenance-window operation, not as a side effect of a birth."
    return 1
  fi

  if [[ "$out_of_scope" -ne 0 ]]; then
    offenders=$(jq -r --arg k "$host_key" "${_WEB_HOST_BIRTH_ALLOW}"'
      [ .resource_changes[]
        | select(.change.actions | any(. == "create" or . == "update" or . == "delete" or . == "forget"))
        | select(IN(.address; allow($k)[]) | not) | .address ] | .[0:10] | join(", ")' \
      < "$plan_json" 2>/dev/null)
    echo "web_host_birth_gate: ABORT — ${out_of_scope} out-of-scope change(s), outside the birth fan-out for '${host_key}': ${offenders}. One authorization births one host and touches only that host's birth fan-out addresses. A sibling host's volume, or a Cloudflare ruleset riding along, is a different operation that has not been authorized here."
    return 1
  fi

  # ── REQUIREMENT ARM ────────────────────────────────────────────────────────────
  #
  # Every arm above is a PROHIBITION. Prohibitions alone cannot make a birth safe: they
  # constrain what the plan may ALSO do, never what it must do. Without this arm the gate
  # passed a plan whose only entry was the server create — a host with no private IP and,
  # transiently, no firewall, which is #6416 verbatim, the failure this path exists to
  # prevent. The allow-set could not close it: it says these addresses are PERMITTED to
  # change, not that they must.
  #
  # WHY THESE TWO AND NOT THE WHOLE FAN-OUT. Both are bound to the server's id
  # (`hcloud_server_network.web[k]` and `hcloud_volume_attachment.workspaces[k]` reference
  # `hcloud_server.web[k].id`), so a NEW server implies a NEW instance of each — the
  # implication holds by construction, which is what makes the requirement safe to assert.
  # The others do not have it:
  #   • hcloud_volume.workspaces[k] can legitimately pre-exist. A retry after a partial
  #     apply that created the volume but not the server re-plans the volume as a no-op,
  #     and that retry is the documented recovery path — requiring its create would break
  #     the one case the apply-failure message tells the operator is safe.
  #   • hcloud_firewall_attachment.web is a fleet singleton: it UPDATES (server_ids grows),
  #     it does not create.
  #   • the per-host web-probe resources (one heartbeat and one URL secret per beat) are per-key
  #     but may pre-exist for the same partial-apply reason as the volume.
  #
  # So the rule is not "require the fan-out", it is "require exactly those members whose
  # existence the server's own creation entails". Anything looser breaks a legitimate
  # retry; anything tighter is unenforceable.
  local required_addr required_creates
  for required_addr in \
    "hcloud_server_network.web[\"${host_key}\"]" \
    "hcloud_volume_attachment.workspaces[\"${host_key}\"]"; do
    required_creates=$(jq --arg a "$required_addr" \
      '[.resource_changes[] | select(.address == $a) | select(.change.actions | index("create"))] | length' \
      < "$plan_json" 2>/dev/null)
    if [[ ! "$required_creates" =~ ^[0-9]+$ ]]; then
      echo "web_host_birth_gate: ABORT — counter parse failed for required address ${required_addr} (got '${required_creates}'). Fail-closed."
      return 1
    fi
    if [[ "$required_creates" -ne 1 ]]; then
      echo "web_host_birth_gate: ABORT — the plan births ${want_addr} but does NOT create ${required_addr} (${required_creates} creates; expected exactly 1). A server without its private NIC comes up with no private-net IP and, transiently, no firewall — that is #6416, and it looks exactly like a successful apply. A server without its volume attachment writes /mnt/data to the ROOT DISK behind a fail-open mount, serves normally, and loses every workspace the first time the real volume mounts over it. Both are entailed by the server's own creation, so their absence means the -target set is mis-scoped, not that they were deliberately omitted."
      return 1
    fi
  done

  # ── RAW-VOLUME REQUIREMENT (#6931 Guard 2) ──────────────────────────────────────
  #
  # The host's keyed volume must be PLANNED with no `format`. This reads the planned `after`
  # rather than requiring a volume CREATE, on purpose: the partial-apply retry (volume already
  # exists, re-plans as a no-op) stays legal when that volume is raw, and a pre-existing ext4
  # volume is refused because the provisioner would meet it as ext4 and go FATAL.
  #
  # "No format" is `format` null OR absent. A real `terraform show -json` plan serialises an
  # unset format as an explicit `"format": null`, so key-presence alone is the wrong test, and
  # a `format` flagged unknown in `after_unknown` cannot be proven absent, so it refuses too.
  # Any other value (ext4, xfs, "") is refused. The entry must exist exactly once. A real plan ALWAYS
  # carries `after_unknown` (the volume's id is computed), so a missing or null one is a document this
  # gate cannot classify and ABORTS (`after-unknown-absent`) instead of being read as "nothing unknown".
  local vol_addr vol_verdict
  vol_addr="hcloud_volume.workspaces[\"${host_key}\"]"
  vol_verdict=$(jq -r --arg a "$vol_addr" '
    [ .resource_changes[] | select(.address == $a) ] as $v
    | if ($v | length) != 1 then "entries=\($v | length)"
      else $v[0].change as $c
        | if ($c.after | type) != "object" then "after-not-object"
          elif $c.after_unknown == null then "after-unknown-absent"
          elif ($c.after_unknown | if type == "object" then ((.format // false) != false) else true end) then "format-unknown"
          elif ($c.after | has("format")) and ($c.after.format != null) then "format=\($c.after.format | tojson)"
          else "raw" end
      end' < "$plan_json" 2>/dev/null)
  if [[ -z "$vol_verdict" ]]; then
    echo "web_host_birth_gate: ABORT — could not evaluate the planned format of ${vol_addr}. Fail-closed."
    return 1
  fi
  if [[ "$vol_verdict" != "raw" ]]; then
    echo "web_host_birth_gate: ABORT — BORN-FORMATTED VOLUME: ${vol_addr} is not planned raw (${vol_verdict}). The guest-side fresh-boot LUKS path expects an UNFORMATTED device: a volume that reads as ext4 at first boot is a FATAL wrong plan (it is never reformatted), and the format arm would be dead code behind a green apply. The birth plan must carry exactly one ${vol_addr} entry whose planned state has no 'format' (null or absent; 'entries=N' means the entry was missing or duplicated, 'format-unknown' means it is computed, 'after-unknown-absent' means the plan entry carries no after_unknown at all). Drop 'format' from hcloud_volume.workspaces (ADR-143 R3 D2); a live ext4 volume is converted by the gated rebirth, not by this route."
    return 1
  fi

  echo "web_host_birth_gate: PASS — scoped birth of ${want_addr} permitted (exactly 1 host create + its private NIC + its volume attachment, volume planned raw, 0 destroys, 0 reboots, 0 out-of-scope changes, identity matches the dispatch request '${host_key}')."
  return 0
}

# ── OPT-IN WEB-1 ABSENT-CREATE RECOVERY GATE (Ref #14081) ─────────────────────────
#
# Generic web_host_birth_gate above stays 100% untouched and continues refusing web-1
# by name. This opt-in gate grades ONLY a verified absent-create recovery plan after
# complete fresh live server/volume inventory correlated to the apply epoch proves the
# host is absent, the sole-copy LUKS volume is unassigned and delete-protected with
# zero active mounts/writers, and a fresh attempt-1 approval linked to prior_run_id
# carries a coherent post-prerequisite tuple.
#
# Usage: web1_birth_gate_recovery_absent_create <plan_json> <recovery_evidence_json> <expected_volume_id> <expected_pg_id> [expected_web2_server_id]
web1_birth_gate_recovery_absent_create() {
  case "$-" in *x*) echo "web1_birth_gate_recovery_absent_create: ABORT — xtrace enabled"; return 78 ;; esac
  local plan_json="${1:-}" recovery_evidence_json="${2:-}" expected_vol_id="${3:-}" expected_pg_id="${4:-}" expected_w2_arg="${5:-}"
  local w1_key='web-1'
  local plan_strict ev_out ev_verdict expected_w2_sid expected_priv_ip rec_counts offenders
  local rec_destroys rec_oos rec_srv_cfg_present rec_cbd rec_ignore_pg rec_srv_create rec_srv_pg_ok rec_srv_keepdisk_ok rec_srv_shutdown_ok
  local rec_nic_create rec_nic_ip_ok rec_att_create rec_att_vol_ok rec_att_automount_ok rec_att_sid_unk rec_att_ref_ok rec_att_pd_ok rec_fw_upd rec_fw_w2_ok

  plan_gate_assert_readable     "web1_birth_gate_recovery_absent_create" "$plan_json" || return 1
  plan_gate_assert_classifiable "web1_birth_gate_recovery_absent_create" "$plan_json" || return 1

  if [[ ! "$expected_vol_id" =~ ^[1-9][0-9]*$ || ! "$expected_pg_id" =~ ^[1-9][0-9]*$ ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — invalid expected_volume_id='${expected_vol_id}' or expected_pg_id='${expected_pg_id}'. Fail-closed."
    return 1
  fi
  if [[ -n "$expected_w2_arg" && ! "$expected_w2_arg" =~ ^[1-9][0-9]*$ ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — invalid expected_web2_server_id='${expected_w2_arg}'. Fail-closed."
    return 1
  fi
  if [[ -z "$recovery_evidence_json" || ! -f "$recovery_evidence_json" ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — recovery evidence JSON not found: ${recovery_evidence_json}. Fail-closed."
    return 1
  fi

  if ! plan_strict=$(python3 -I - "$plan_json" <<'PY' 2>/dev/null
import json
import sys

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        print("ERR|utf8_bom")
        sys.exit(0)
    doc = json.loads(
        raw.decode("utf-8", errors="strict"),
        object_pairs_hook=no_dup_pairs,
        parse_constant=reject_const,
    )
except Exception as exc:
    msg = str(exc)
    if "duplicate_key" in msg:
        print("ERR|duplicate_key")
    elif "nonfinite_number" in msg:
        print("ERR|nonfinite_number")
    elif "Extra data" in msg:
        print("ERR|multi_doc")
    else:
        print("ERR|unparseable")
    sys.exit(0)

if type(doc) is not dict or type(doc.get("resource_changes")) is not list:
    print("ERR|no_resource_changes_array")
    sys.exit(0)

for entry in doc["resource_changes"]:
    if type(entry) is not dict or type(entry.get("change")) is not dict:
        print("ERR|unclassifiable")
        sys.exit(0)
    chg = entry["change"]
    for marker in ("previous_address", "deposed", "deposed_key", "moved", "importing"):
        val = entry.get(marker)
        if val is not None and val is not False:
            print(f"MARKER|{marker}")
            sys.exit(0)
    for marker in ("importing", "moved"):
        val = chg.get(marker)
        if val is not None and val is not False:
            print(f"MARKER|change.{marker}")
            sys.exit(0)

print("OK|ok")
PY
  ); then
    plan_strict="ERR|unparseable"
  fi
  if [[ "${plan_strict%%|*}" != "OK" ]]; then
    local plan_strict_reason="${plan_strict#*|}"
    echo "web1_birth_gate_recovery_absent_create: ABORT — plan strict validation failed (${plan_strict_reason:-unparseable}); duplicate keys, non-finite numbers, multi-document streams, and deposed/moved/importing markers are refused. NOTHING HAS BEEN CREATED."
    return 1
  fi

  if ! ev_out=$(python3 -I - "$recovery_evidence_json" "$expected_vol_id" "$expected_pg_id" "$expected_w2_arg" <<'PY' 2>/dev/null
import datetime
import ipaddress
import json
import re
import sys

ev_path, exp_vol, exp_pg, exp_w2_arg = sys.argv[1:5]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
POS_INT_RE = re.compile(r"\A[1-9][0-9]*\Z")
RFC1918_NETS = (
    ipaddress.IPv4Network("10.0.0.0/8"),
    ipaddress.IPv4Network("172.16.0.0/12"),
    ipaddress.IPv4Network("192.168.0.0/16"),
)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def fail(reason):
    print(f"ERR|{reason}")
    sys.exit(0)

def parse_ts(val):
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        return None
    try:
        return datetime.datetime.fromisoformat(val.replace("Z", "+00:00"))
    except ValueError:
        return None

def parse_pos_id(val):
    if type(val) is int and val > 0:
        return str(val)
    if type(val) is str and POS_INT_RE.fullmatch(val):
        return val
    return None

try:
    raw = open(ev_path, "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        fail("utf8_bom")
    ev = json.loads(
        raw.decode("utf-8", errors="strict"),
        object_pairs_hook=no_dup_pairs,
        parse_constant=reject_const,
    )
except Exception as exc:
    msg = str(exc)
    if "duplicate_key" in msg:
        fail("duplicate_key")
    if "nonfinite_number" in msg:
        fail("nonfinite_number")
    if "Extra data" in msg:
        fail("multi_doc")
    fail("unparseable")

if type(ev) is not dict:
    fail("not-object")
if ev.get("inventory_source") != "live_server_and_volume_inventory":
    fail("inventory_source")
if ev.get("inventory_complete") is not True:
    fail("inventory_complete")
if ev.get("epoch_correlated") is not True:
    fail("epoch_correlated")
if parse_ts(ev.get("apply_epoch")) is None:
    fail("apply_epoch")

t_col = parse_ts(ev.get("collected_at"))
if t_col is None:
    fail("collected_at")
t_val = parse_ts(ev.get("valid_until"))
if t_val is None:
    fail("valid_until")
now_dt = datetime.datetime.now(datetime.timezone.utc)
if t_col > now_dt + datetime.timedelta(minutes=5):
    fail("collected_at_future")
if not (t_col < t_val):
    fail("valid_until_before_collected_at")
if (t_val - t_col) > datetime.timedelta(hours=24):
    fail("ttl_exceeds_24h")
if now_dt >= t_val:
    fail("evidence_expired")

if ev.get("web1_absent_live") is not True or type(ev.get("live_web1_server_count")) is not int or ev["live_web1_server_count"] != 0:
    fail("web1_absent_live")
if parse_pos_id(ev.get("volume_id")) != exp_vol:
    fail("volume_id")
if parse_pos_id(ev.get("placement_group_id")) != exp_pg:
    fail("placement_group_id")

w2_sid = parse_pos_id(ev.get("expected_web2_server_id"))
if w2_sid is None:
    fail("expected_web2_server_id")
if exp_w2_arg and w2_sid != exp_w2_arg:
    fail("expected_web2_server_id_mismatch")

priv_ip = ev.get("expected_private_ip")
if type(priv_ip) is not str:
    fail("expected_private_ip")
try:
    ip_obj = ipaddress.IPv4Address(priv_ip)
except ValueError:
    fail("expected_private_ip")
if not any(ip_obj in net for net in RFC1918_NETS):
    fail("expected_private_ip")

if ev.get("volume_unassigned") is not True or ev.get("attached_server_id") is not None:
    fail("volume_unassigned")
if ev.get("volume_delete_protection") is not True:
    fail("volume_delete_protection")
if type(ev.get("mounts_active")) is not int or ev["mounts_active"] != 0:
    fail("mounts_active")
if type(ev.get("active_writers")) is not int or ev["active_writers"] != 0:
    fail("active_writers")

img = ev.get("image_tag")
if type(img) is not str or len(img) == 0 or img == "latest" or img.endswith(":latest"):
    fail("image_tag")
if ev.get("luks_profile") != "primary":
    fail("luks_profile")
if ev.get("coherent_recovery_pair") is not True:
    fail("coherent_recovery_pair")
if ev.get("qf_equivalent_proven") is not True:
    fail("qf_equivalent_proven")
if type(ev.get("run_attempt")) is not int or ev["run_attempt"] != 1:
    fail("run_attempt")

prior_rid = ev.get("prior_run_id")
if type(prior_rid) is not str or not POS_INT_RE.fullmatch(prior_rid):
    fail("prior_run_id")
run_id = ev.get("run_id")
if run_id is not None and run_id != "":
    rid = parse_pos_id(run_id)
    if rid is None or rid == prior_rid:
        fail("prior_run_id")

print(f"OK|{w2_sid}|{priv_ip}")
PY
  ); then
    ev_out="ERR|unparseable"
  fi

  ev_verdict="${ev_out%%|*}"
  if [[ "$ev_verdict" != "OK" ]]; then
    local ev_reason="${ev_out#*|}"
    echo "web1_birth_gate_recovery_absent_create: ABORT — recovery evidence invalid (${ev_reason:-unparseable}). Complete fresh live server/volume inventory correlated to apply epoch, unassigned delete-protected volume, zero mounts/writers, coherent post-prerequisite tuple, Q/F-equivalent proof, expected_web2_server_id, expected_private_ip, and attempt-1 numeric prior_run_id linkage are required. NOTHING HAS BEEN CREATED."
    return 1
  fi
  IFS='|' read -r _ expected_w2_sid expected_priv_ip <<<"$ev_out"

  if ! rec_counts=$(jq -rn --slurpfile p "$plan_json" \
      --arg w1 "$w1_key" \
      --arg vol "$expected_vol_id" \
      --arg pg "$expected_pg_id" \
      --arg w2 "$expected_w2_sid" \
      --arg exp_ip "$expected_priv_ip" '
    def has_unknown: [.. | select(. == true)] | length > 0;
    def field_unknown($au; $k):
      if ($au | type) == "object" then (($au[$k] // false) | has_unknown)
      elif $au == false then false
      else true
      end;
    def field_explicitly_unknown($au; $k):
      ($au | type) == "object" and (($au[$k] // false) | has_unknown);
    def rec_allow($k): [
      ("hcloud_server.web[\"" + $k + "\"]"),
      ("hcloud_server_network.web[\"" + $k + "\"]"),
      "hcloud_volume_attachment.workspaces_luks",
      "hcloud_firewall_attachment.web"
    ];
    (if ($p | length) != 1 then error("multi_doc") else $p[0] end) as $plan
    | ("hcloud_server.web[\"" + $w1 + "\"]") as $srv_addr
    | ("hcloud_server_network.web[\"" + $w1 + "\"]") as $nic_addr
    | [ $plan.resource_changes[] | select([.change.actions[]] - ["no-op", "read"] | length > 0) ] as $pos
    | [ $plan.configuration.root_module.resources[]? | select(.address == "hcloud_server.web" or .address == $srv_addr) ] as $srv_cfgs
    | [ $plan.configuration.root_module.resources[]? | select(.address == "hcloud_volume_attachment.workspaces_luks") ] as $att_cfgs
    | [
        ([ $plan.resource_changes[] | select(.change.actions | any(. == "delete" or . == "forget")) ] | length),
        ([ $pos[] | select(IN(.address; rec_allow($w1)[]) | not) ] | length),
        ($srv_cfgs | length),
        ([ $srv_cfgs[] | select((.lifecycle.create_before_destroy // .create_before_destroy // false) != false) ] | length),
        ([ $srv_cfgs[]
          | (.lifecycle.ignore_changes // .ignore_changes // [])
          | select((type != "array" and . != "all")
                or (type == "array" and any(.[]; . == "placement_group_id" or . == "all"))
                or . == "all") ] | length),
        ([ $pos[] | select(.address == $srv_addr and .change.actions == ["create"]) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.after | type) == "object"
              and .change.after.placement_group_id != null
              and (.change.after.placement_group_id | tostring) == $pg
              and (field_unknown(.change.after_unknown; "placement_group_id") | not)) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.after | type) == "object"
              and (.change.after.keep_disk == true)
              and (field_unknown(.change.after_unknown; "keep_disk") | not)) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.after | type) == "object"
              and ((.change.after | has("shutdown_before_deletion") | not)
                   or .change.after.shutdown_before_deletion == false
                   or .change.after.shutdown_before_deletion == null)
              and (field_unknown(.change.after_unknown; "shutdown_before_deletion") | not)) ] | length),
        ([ $pos[] | select(.address == $nic_addr and .change.actions == ["create"]) ] | length),
        ([ $pos[]
          | select(.address == $nic_addr)
          | select((.change.after | type) == "object"
              and (.change.after.ip | type) == "string"
              and (.change.after.ip == $exp_ip)
              and (field_unknown(.change.after_unknown; "ip") | not)) ] | length),
        ([ $pos[] | select(.address == "hcloud_volume_attachment.workspaces_luks" and .change.actions == ["create"]) ] | length),
        ([ $pos[]
          | select(.address == "hcloud_volume_attachment.workspaces_luks")
          | select((.change.after | type) == "object"
              and .change.after.volume_id != null
              and (.change.after.volume_id | tostring) == $vol
              and (field_unknown(.change.after_unknown; "volume_id") | not)) ] | length),
        ([ $pos[]
          | select(.address == "hcloud_volume_attachment.workspaces_luks")
          | select((.change.after | type) == "object"
              and (.change.after.automount == false)
              and (field_unknown(.change.after_unknown; "automount") | not)) ] | length),
        ([ $pos[]
          | select(.address == "hcloud_volume_attachment.workspaces_luks")
          | select((.change.after | type) == "object"
              and ((.change.after.server_id // null) == null)
              and field_explicitly_unknown(.change.after_unknown; "server_id")) ] | length),
        ([ $att_cfgs[]
          | select((.expressions.server_id.constant_value // null) == null)
          | select(any((.expressions.server_id.references // [])[];
              type == "string" and startswith($srv_addr))) ] | length),
        ([ $att_cfgs[]
          | select((.lifecycle.prevent_destroy // .prevent_destroy // false) == true) ] | length),
        ([ $pos[] | select(.address == "hcloud_firewall_attachment.web" and .change.actions == ["update"]) ] | length),
        ([ $pos[]
          | select(.address == "hcloud_firewall_attachment.web")
          | select((.change.after | type) == "object"
              and (.change.after.server_ids | type) == "array"
              and any(.change.after.server_ids[]; . != null and (. | tostring) == $w2)) ] | length)
      ] | @tsv' 2>/dev/null); then
    echo "web1_birth_gate_recovery_absent_create: ABORT — jq evaluation failed on ${plan_json}. Fail-closed."
    return 1
  fi

  IFS=$'\t' read -r rec_destroys rec_oos rec_srv_cfg_present rec_cbd rec_ignore_pg rec_srv_create \
    rec_srv_pg_ok rec_srv_keepdisk_ok rec_srv_shutdown_ok rec_nic_create rec_nic_ip_ok \
    rec_att_create rec_att_vol_ok rec_att_automount_ok rec_att_sid_unk rec_att_ref_ok \
    rec_att_pd_ok rec_fw_upd rec_fw_w2_ok <<<"$rec_counts"

  plan_gate_assert_numeric "web1_birth_gate_recovery_absent_create" \
    "rec_destroys=${rec_destroys}" "rec_oos=${rec_oos}" "rec_srv_cfg_present=${rec_srv_cfg_present}" \
    "rec_cbd=${rec_cbd}" "rec_ignore_pg=${rec_ignore_pg}" "rec_srv_create=${rec_srv_create}" \
    "rec_srv_pg_ok=${rec_srv_pg_ok}" "rec_srv_keepdisk_ok=${rec_srv_keepdisk_ok}" \
    "rec_srv_shutdown_ok=${rec_srv_shutdown_ok}" "rec_nic_create=${rec_nic_create}" \
    "rec_nic_ip_ok=${rec_nic_ip_ok}" "rec_att_create=${rec_att_create}" \
    "rec_att_vol_ok=${rec_att_vol_ok}" "rec_att_automount_ok=${rec_att_automount_ok}" \
    "rec_att_sid_unk=${rec_att_sid_unk}" "rec_att_ref_ok=${rec_att_ref_ok}" \
    "rec_att_pd_ok=${rec_att_pd_ok}" "rec_fw_upd=${rec_fw_upd}" "rec_fw_w2_ok=${rec_fw_w2_ok}" || return 1

  if [[ "$rec_destroys" -ne 0 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — ${rec_destroys} destroy/forget action(s) in absent-create recovery plan. Recovery create must be purely additive. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_oos" -ne 0 ]]; then
    if ! offenders=$(jq -r --arg w1 "$w1_key" '
      [ .resource_changes[]
        | select([.change.actions[]] - ["no-op", "read"] | length > 0)
        | select(IN(.address; [
            ("hcloud_server.web[\"" + $w1 + "\"]"),
            ("hcloud_server_network.web[\"" + $w1 + "\"]"),
            "hcloud_volume_attachment.workspaces_luks",
            "hcloud_firewall_attachment.web"
          ][]) | not)
        | .address ] | .[0:10] | join(", ")' < "$plan_json" 2>/dev/null); then
      offenders="<unparseable>"
    fi
    echo "web1_birth_gate_recovery_absent_create: ABORT — ${rec_oos} out-of-scope change(s) in absent-create recovery plan: ${offenders}. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_srv_cfg_present" -lt 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — hcloud_server.web configuration block missing from plan configuration (${rec_srv_cfg_present}); cannot verify create_before_destroy or ignore_changes. Fail-closed. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_cbd" -ne 0 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — create_before_destroy refused in absent-create recovery (${rec_cbd}). NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_ignore_pg" -ne 0 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — ignore_changes on placement_group_id refused in absent-create recovery (${rec_ignore_pg}). NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_srv_create" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — expected exact 1 [\"create\"] on hcloud_server.web[${w1_key}] (got ${rec_srv_create}). NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_srv_pg_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — create-time placement_group_id=${expected_pg_id} required on hcloud_server.web[${w1_key}]. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_srv_keepdisk_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — keep_disk=true required on hcloud_server.web[${w1_key}]. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_srv_shutdown_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — shutdown_before_deletion=true or non-boolean refused on hcloud_server.web[${w1_key}]. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_nic_create" -ne 1 || "$rec_nic_ip_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — expected exact 1 [\"create\"] on hcloud_server_network.web[${w1_key}] with known private ip=${expected_priv_ip} (create=${rec_nic_create} ip_ok=${rec_nic_ip_ok}). NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_att_create" -ne 1 || "$rec_att_vol_ok" -ne 1 || "$rec_att_sid_unk" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — hcloud_volume_attachment.workspaces_luks must be [\"create\"] onto volume_id=${expected_vol_id} with after_unknown.server_id=true (create=${rec_att_create} vol_ok=${rec_att_vol_ok} sid_unk=${rec_att_sid_unk}). NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_att_automount_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — hcloud_volume_attachment.workspaces_luks automount=false required. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_att_ref_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — LUKS attachment config ref must point to hcloud_server.web[${w1_key}] (not literal ID). NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_att_pd_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — LUKS attachment prevent_destroy must be preserved in configuration. NOTHING HAS BEEN CREATED."
    return 1
  fi
  if [[ "$rec_fw_upd" -ne 1 || "$rec_fw_w2_ok" -ne 1 ]]; then
    echo "web1_birth_gate_recovery_absent_create: ABORT — expected exact 1 [\"update\"] on hcloud_firewall_attachment.web preserving web-2 server_id=${expected_w2_sid} (upd=${rec_fw_upd} w2_ok=${rec_fw_w2_ok}). NOTHING HAS BEEN CREATED."
    return 1
  fi

  echo "web1_birth_gate_recovery_absent_create: PASS — absent-create recovery permitted (volume_id=${expected_vol_id}, placement_group_id=${expected_pg_id}, web2_server_id=${expected_w2_sid}, ip=${expected_priv_ip}, 0 destroys/forgets, 0 out-of-scope changes)."
  return 0
}
