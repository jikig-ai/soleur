# shellcheck shell=bash
# Sourced destroy-guard gate for the web-host REPLACE dispatch
# (apply_target=web-host-replace in .github/workflows/apply-web-platform-infra.yml, #6969).
#
# EXTRACTED + SOURCED (mirrors web-host-birth-gate.sh / git-data-host-replace-gate.sh):
# both the workflow's web_host_replace plan step AND
# tests/scripts/test-web-host-replace-gate.sh source this file and call
# web_host_replace_gate directly, so the CI decision logic is the SAME bytes the test
# exercises (no re-derived inline copy to drift).
#
# ── WHY THIS GATE EXISTS AT ALL ──────────────────────────────────────────────────
#
# `soleur-web-2` went dark and there was NO mechanism to replace it. web-host-create is
# additive-only: its gate demands EXACTLY ONE create and permits NO destroys, so a
# dispatch against a host already in state plans zero creates and the birth gate correctly
# refuses ("the host already exists — a no-op the gate must not rubber-stamp"). That gate's
# own header names this file:
#
#   "Scoped host REPLACEMENT is a different operation with a different gate; it does not
#    borrow this one."
#
# This is that sibling. NOT a widened birth: the birth/replace distinction is precisely
# what makes the birth gate's destroy arm meaningful, and dissolving it would mean a
# `["delete","create"]` — one create to a naive counter, while destroying a live host —
# could ride the additive path.
#
# A NEW DISPATCH JOB INHERITS NOTHING. The per-PR `host_creates` HALT is a separate inline
# copy in the `apply` job, whose `if:` is mutually exclusive with every dispatch job. So
# this gate is not defense-in-depth behind an existing check — for this path it is the ONLY
# check. Treat every branch as load-bearing.
#
# ── WHY WEB-1 IS REFUSED BY NAME ─────────────────────────────────────────────────
#
# Measured against the worktree, not assumed. The plan this was built from asserted that a
# web host owns two symmetric per-host volume families, mirroring git-data. It does not:
#
#   • hcloud_volume.workspaces IS per host (server.tf) — since #6604 step 7 its for_each is
#     local.plaintext_workspaces_hosts, i.e. web-2 only: web-1's plaintext volume is retired.
#   • hcloud_volume.workspaces_luks is a SINGLETON (workspaces-luks.tf), and
#     hcloud_volume_attachment.workspaces_luks.server_id is hardcoded to
#     hcloud_server.web["web-1"].id. web-2 has no LUKS volume AT ALL.
#
# So replacing web-1 is not "web-2 with a bigger blast radius" — it entails two members no
# other key has:
#   1. hcloud_volume_attachment.workspaces_luks must be RECREATED (server_id is ForceNew).
#      Omit it and the LUKS at-rest store boots UNATTACHED while the host reports healthy.
#   2. cloudflare_record.app must be RE-POINTED (its content is
#      hcloud_server.web["web-1"].ipv4_address, dns.tf). Omit it and app.soleur.ai resolves
#      to a destroyed host — a total product outage.
#
#   3. every terraform_data.* SSH provisioner pinned to web-1 hardcodes
#      connection.host = hcloud_server.web["web-1"].ipv4_address. `-target` is
#      upstream-only, so NONE of them is pulled into the plan — including the seccomp and
#      AppArmor sandbox controls. A replaced web-1 leaves every one un-run against a dead IP,
#      and no plan-shaped arm can see them. COUNT (measured 2026-10-02 with
#      `grep -c 'host *= *hcloud_server.web\["web-1"\]'` per file of the infra root): 22 —
#      18 in server.tf, 3 in workspaces-luks.tf, 1 in ci-ssh-key.tf. The earlier text of this
#      header said 17 and the refusal message said 15; neither was a measurement, and both
#      counted server.tf alone. The count drifts, so this comment is dated and re-derived
#      rather than trusted.
#
# And the decisive reason, which is NOT a plan property and therefore not something any
# plan-shaped gate can observe:
#
#   HISTORICAL (MEASURED 2026-07-27, true until #6604 step 7): /mnt/data on a fresh host pins
#   BY-ID to hcloud_volume.workspaces[key] (cloud-init.yml,
#   `/dev/disk/by-id/scsi-0HC_Volume_${workspaces_volume_id}`), which on web-1 was the
#   PLAINTEXT volume the 2026-07-23 cutover SUPERSEDED, then retained as the rollback
#   backstop. A rebuilt web-1 would have mounted that backstop and served every user
#   worktree rolled back to 2026-07-23.
#
#   SINCE #6604 step 7 that volume is wiped, deleted and forgotten from state, and web-1's
#   workspaces_volume_id renders the literal "retired-6604" (server.tf). Live data is solely
#   on hcloud_volume.workspaces_luks. Nothing on a fresh boot opens the mapper — crypttab is
#   written with keyfile `none` + nofail (soleur-host-bootstrap.sh) and the guest-side unlock
#   path for the TEMPLATE web-1 was built from has no opener (the fresh-boot path #6931 delivered, ADR-263, serves fresh hosts and does not change web-1). So a rebuilt web-1 now boots onto an EMPTY /mnt/data (cloud-init
#   emits `workspaces_mount fatal`) while every user worktree sits on the attached, unopened
#   LUKS volume. Different symptom, same refusal: still not a plan property.
#
# CORRECTION, recorded because the earlier wording was load-bearing and false: this header
# used to name an "AMBIGUOUS `scsi-0HC_Volume_*` glob" as the decisive reason, quoting a
# workspaces-luks.tf comment that went stale when #6604 pinned the mount by-id. There is no
# glob; the repo carries a live assertion that it stays gone. Worse, that wording named
# "ADR-119 §Sequencing's volume-ID mount pin" as the unblock condition — a section that does
# not exist, for a pin that ALREADY SHIPPED — so the refusal read as relaxable today. A
# reviewer who relaxed it on that basis would inherit reasons 1-3 with NO gate arms at all.
#
# A gate that admitted web-1 would be certifying a safety property it structurally cannot
# check. #6931 (the fresh-boot guest-side LUKS path, ADR-263) is DONE and is no longer the
# blocker. THE REMAINING UNBLOCK CONDITIONS ARE key-conditional requirement arms for
# hcloud_volume_attachment.workspaces_luks and cloudflare_record.app, plus a rehearsal on a
# non-production host (no web-1 replace has ever been performed), plus #6964.
#
# ── PASS (rc=0) iff ALL of ───────────────────────────────────────────────────────
#
#   replaced       == 1   exactly one hcloud_server is replaced (delete+create)
#   replaced_addr  == the requested   the replaced host is the one authorized
#   workspaces_volume_destroyed == 0  the per-host plaintext store survives
#   luks_volume_destroyed       == 0  the LUKS at-rest store survives
#   luks_passphrase_touched     == 0  no rotation strands data behind a new header
#   reboot_updates == 0   no OTHER live host is power-cycled
#   out_of_scope   == 0   nothing outside the four-member fan-out changes
#   nic  >= 1  |  vatt >= 1  |  fw >= 1        the members the replace ENTAILS
#   key == _WEB_HOST_REPLACE_LUKS_ARMS_KEY only (reachable only with the refusal cleared):
#   luks_att >= 1 | apex >= 1                    the two members web-1 alone entails
#
# The first seven are PROHIBITIONS; the rest are REQUIREMENTS: three for every key (nic, vatt, fw) plus
# the two keyed arms (luks_att, apex), i.e. FIVE requirements for web-1 and three for any other key. A gate built only from
# prohibitions cannot make a replace safe — it constrains what the plan may ALSO do, never
# what it must do — and the birth gate shipped exactly that way until review found it
# accepted a plan whose only entry was the server itself.
#
# WHY THOSE THREE REQUIREMENTS AND NOT THE WHOLE FAN-OUT. Each is entailed by the server's
# own replacement, so the implication holds by construction:
#   • hcloud_server_network.web[k]           — server_id is ForceNew. Absent ⇒ #6416: the
#       host boots with no private IP and, transiently, no firewall, and it looks exactly
#       like a successful apply.
#   • hcloud_volume_attachment.workspaces[k] — server_id is ForceNew. Absent ⇒ cloud-init's
#       /mnt/data mount is fail-open (`|| true` + `nofail`), so the host writes every user
#       worktree to the ROOT DISK, serves happily, and loses all of them the first time the
#       real volume mounts over that path.
#   • hcloud_firewall_attachment.web         — a fleet singleton whose `server_ids` is
#       `[for h in hcloud_server.web : h.id]`, so it UPDATES rather than replaces. Absent ⇒
#       a fresh Hetzner host boots NAKED on its public IPv4/IPv6.
# hcloud_volume.workspaces[k] is deliberately NOT required: it legitimately pre-exists and
# must survive, which is the opposite requirement.
#
# ── PRESERVED BY OMISSION ────────────────────────────────────────────────────────
#
# hcloud_volume.workspaces[k], hcloud_volume.workspaces_luks, random_password.workspaces_luks
# and doppler_secret.workspaces_luks_key are OUTSIDE the allow-set. NOT because "an untargeted
# resource cannot be planned for destroy" — that is false, `-target` prunes DEPENDENTS, not
# DEPENDENCIES. hcloud_volume.workspaces[k] IS in the graph (the targeted attachment
# references it) and shows as a no-op; it is held by prevent_destroy (a PLAN-time error) plus
# out_of_scope + workspaces_volume_destroyed. The LUKS volume and passphrase are genuinely
# outside the graph because nothing targeted references them. Since #6604 step 7 (PR #9348)
# Terraform declares prevent_destroy + delete_protection on the LUKS volume (the sole copy) and
# prevent_destroy on its attachment, so out_of_scope + luks_volume_destroyed now back a plan-time
# error, and a Hetzner-side refusal once the post-merge SSH-stage apply has delivered
# delete_protection (until then they were its ONLY guards). A web-1 replace also forces a new
# hcloud_volume_attachment.workspaces_luks, so its plan fails closed even without the name refusal. The three named backstops below are INTENTIONALLY REDUNDANT — they exist for the
# error text an operator reads mid-abort. "an address you did not authorize changed" is true
# and tells nobody that the workspace store was about to be destroyed.
#
# NOTE the volume still APPEARS in a real plan as a no-op dependency of the targeted
# attachment. The positive-action filter (create/update/delete/forget) excludes both `no-op`
# and `read`, so a data-source read or a no-op dependency does NOT false-abort. A gate that
# refused every correct plan would be an outage dressed as a safety feature.
#
# NO [ack-destroy] BYPASS: a destructive prod host recreate is authorized by the menu-ack
# workflow_dispatch (hr-menu-option-ack-not-prod-write-auth), never a commit trailer.
#
# FAIL-CLOSED. A missing file, unparseable JSON, a null `resource_changes`, an entry with no
# array `.change.actions`, or an empty host key all ABORT. This gate authorizes DESTROYING a
# production host; "I could not check" must never read as "it is fine".
#
# Usage:  source tests/scripts/lib/web-host-replace-gate.sh
#         web_host_replace_gate <plan-json-file> <web-host-key>   # 0=PASS, 1=ABORT

# The var.web_hosts key whose replacement entails the LUKS singleton attachment and the apex
# A record — see the header. Named rather than inlined so the refusal arm reads as a
# topology fact with one place to change when ADR-119's mount pin lands.
_WEB_HOST_REPLACE_LUKS_PINNED_KEY="web-1"

# The key the KEYED ARMS below apply to (#9356). A separate constant from the refusal on
# purpose: terraform-target-parity.test.ts binds the refusal literal to the workflow's
# fail-fast copy, and the arms must be able to exist while the refusal is active. The arms
# are dead code while the refusal holds; they are the evidence a later relaxing change is
# graded against. T2 (#9357) dissolves the workspaces_luks address and this arm becomes
# obsolete with it.
_WEB_HOST_REPLACE_LUKS_ARMS_KEY="web-1"

# The replace fan-out, defined ONCE.
#
# The birth gate carried this twice — once in the counting filter, once in the offenders
# extraction — and review mutation-proved the second copy was guarded by nothing: deleting a
# member from it left that suite fully green. One definition, both call sites.
#
# KEEP IN LOCKSTEP WITH the -target list in apply-web-platform-infra.yml's web_host_replace
# job. plugins/soleur/test/terraform-target-parity.test.ts enforces it; this comment tells
# you why it will fail.
_WEB_HOST_REPLACE_ALLOW='def allow($k): [
      "hcloud_server.web[\"\($k)\"]",
      "hcloud_server_network.web[\"\($k)\"]",
      "hcloud_volume_attachment.workspaces[\"\($k)\"]",
      "hcloud_firewall_attachment.web"
];'

# The KEYED extension of the allow-set (#9356): two addresses, applicable to
# _WEB_HOST_REPLACE_LUKS_ARMS_KEY ONLY. Kept as its own definition so the base `allow($k)`
# above stays the single literal terraform-target-parity.test.ts compares to the workflow's
# -target list, and so the extension is pinned separately as exactly these two addresses.
# hcloud_volume.workspaces_luks and the passphrase resources are deliberately NOT here: they
# remain prohibitions.
#
# `$akey` is supplied to every jq program that includes this text (--arg akey). The
# comparison `$k == $akey` is what keeps web-2 (and any other key) on the base allow-set.
_WEB_HOST_REPLACE_ARMS_ALLOW='def allow_arms: [
      "hcloud_volume_attachment.workspaces_luks",
      "cloudflare_record.app"
];
def effective_allow($k): allow($k) + (if $k == $akey then allow_arms else [] end);'

web_host_replace_gate() {
  local plan_json="${1:-}" host_key="${2:-}"
  local want_addr counts offenders v
  local oos wvd lvd lpt replaced replaced_addr nic vatt fw reboot arms latt apex

  if [[ -z "$host_key" ]]; then
    echo "web_host_replace_gate: ABORT — no host key supplied. The gate cannot verify WHICH host is being replaced without the request it is grading against, and a replace gate that does not check identity is a count check wearing a costume — one satisfied by destroying web-1. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  # Refused BEFORE the plan is even read: this is a property of the request, not of the
  # plan, and there is no plan shape that would make it safe. See the header for the
  # measured topology (LUKS singleton attachment + apex A record + 22 web-1-pinned SSH
  # provisioners + the unopened-mapper boot, which is the decisive one).
  if [[ "$host_key" == "$_WEB_HOST_REPLACE_LUKS_PINNED_KEY" ]]; then
    echo "web_host_replace_gate: ABORT — '${host_key}' is the LUKS-pinned host and this path REFUSES it by name. Replacing it entails two members no other key has (hcloud_volume_attachment.workspaces_luks, whose server_id is hardcoded to this host and is ForceNew; and cloudflare_record.app, the apex A record pinned to its ipv4_address). It also leaves every web-1-pinned terraform_data SSH provisioner un-run against a dead IP (-target is upstream-only). DECISIVELY: nothing on a fresh boot opens the LUKS mapper (crypttab keyfile is 'none' on the template path web-1 was built from; the fresh-boot guest-side LUKS path that #6931 delivered, ADR-263, serves fresh hosts and does not change web-1), and this host no longer owns a plaintext workspaces volume (the one superseded by the 2026-07-23 LUKS cutover was wiped and deleted in #6604 step 7; cloud-init renders the 'retired-6604' sentinel). A rebuilt host would boot onto an EMPTY /mnt/data while every user worktree sat on the attached, unopened LUKS volume. That is a cloud-init property, invisible to any plan-shaped gate, so no arm below could certify it. NOTHING HAS BEEN DESTROYED. Do not re-dispatch — the key-conditional gate arms now exist but are arms-only and cannot observe any of the blockers above, so this still needs a rehearsal on a non-production host and #6964 first."
    return 1
  fi

  if [[ ! -f "$plan_json" ]]; then
    echo "web_host_replace_gate: ABORT — plan JSON not found: ${plan_json} NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  want_addr="hcloud_server.web[\"${host_key}\"]"

  # `resource_changes[]?` tolerates the key being absent, which is why this null-guard is a
  # SEPARATE explicit check: `null | length` is 0 in jq and `-eq 0` would read a degraded
  # document as "no changes" — the same fail-open shape that lets a 200-with-null-body pass
  # a count check. An unreadable plan is an abort, not a zero.
  if ! jq -e 'has("resource_changes") and (.resource_changes | type == "array")' \
       < "$plan_json" >/dev/null 2>&1; then
    echo "web_host_replace_gate: ABORT — the document at ${plan_json} is unparseable or has no resource_changes array. Fail-closed: an unreadable plan is not evidence of a safe one. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  # Every entry MUST carry an ARRAY .change.actions before any counter reads one.
  #
  # jq's `null | index("delete")` returns null rather than erroring, so an entry missing
  # `.change.actions` is silently DROPPED by every select — a resource that vanishes from
  # the work-list instead of failing closed. What that hides is precisely a destroy the gate
  # cannot see. MEASURED, not assumed: the mutation battery proves neutering this arm makes
  # a no-actions plan PASS.
  # POSITIVE assertion, and that shape is the whole point. The earlier form searched for
  # offenders with `.change.actions` (no `?`): when `.change` is a SCALAR, jq raises
  # "Cannot index string with actions" and exits 5 — and `if jq -e ...; then` reads a jq
  # ERROR as "no offenders found". The counting filter below uses `.change.actions?`, which
  # swallows the same error and drops the entry from every select. MEASURED: a plan carrying
  # {"address":"hcloud_volume.workspaces[\"web-2\"]","change":"delete"} returned rc=0 PASS
  # with workspaces_volume_destroyed=0 and out_of_scope=0 — every user worktree on the host
  # destroyed, invisible to all three arms that exist to name it.
  #
  # `all(...)` requires EVERY entry to be well-formed, so any error, any missing key and any
  # wrong type all land on the abort side. The inner `all(.change.actions[]; type=="string")`
  # closes the nested case: `"actions": [["delete"]]` passes a bare `type=="array"` check and
  # then compares an array to a string in every `any(. == "delete")`, which is false forever.
  if ! jq -e 'all(.resource_changes[];
                  (.change | type) == "object"
                  and (.change.actions | type) == "array"
                  and (.change.actions | length) > 0
                  and all(.change.actions[]; type == "string"))' \
       < "$plan_json" >/dev/null 2>&1; then
    # `.change.actions?` here, matching the counting filter — without it this extraction
    # errors on the very entry it is trying to name and the operator gets an empty list.
    offenders=$(jq -r '[.resource_changes[] | select(((.change | type) != "object") or ((.change.actions? | type) != "array") or ((.change.actions? | length) == 0)) | .address] | .[0:10] | join(", ")' < "$plan_json" 2>/dev/null)
    echo "web_host_replace_gate: ABORT — unclassifiable plan entry: ${offenders} has no object .change carrying a NON-EMPTY array of string .change.actions, so it cannot be classified as create/replace/destroy/no-op. Fail-closed: an entry the gate cannot read is not evidence of a safe plan — a destroy hiding in an unreadable entry is exactly what this refuses to wave through. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  # Read from the STRUCTURED plan JSON (terraform show -json), never stderr.
  # EXACT-EQUALITY membership via IN(.address; allow($k)[]) — NOT `inside`/`contains`, which
  # substring-match, so the bare for_each map address `hcloud_server.web` would satisfy the
  # keyed member and wave the entire fleet through. Verified on jq 1.8.x.
  if ! counts=$(jq -n --slurpfile p "$plan_json" --arg k "$host_key" --arg akey "$_WEB_HOST_REPLACE_LUKS_ARMS_KEY" "${_WEB_HOST_REPLACE_ALLOW}${_WEB_HOST_REPLACE_ARMS_ALLOW}"'
      $p[0] as $plan
      | {
          out_of_scope: (
            # DENY-LIST of the two known-inert verbs, NOT an allow-list of mutating ones.
            # The allow-list form shipped here first and its comment claimed "an allow-list of
            # verbs stays correct as the action vocabulary grows" — that is backwards, and it
            # is the fail-open direction: anything terraform emits that is not one of the four
            # named verbs was classified INERT. Terraform has already grown the vocabulary once
            # (`forget`, 1.7). MEASURED: {"actions":["destroy"]} on hcloud_volume.workspaces_luks
            # returned PASS. Only a deny-list of `no-op`/`read` stays correct as it grows again.
            [ $plan.resource_changes[]?
              | select([.change.actions[]] - ["no-op", "read"] | length > 0)
              | select(IN(.address; effective_allow($k)[]) | not) ]
            | length
          ),
          workspaces_volume_destroyed: (
            # Named backstop for THIS host'"'"'s plaintext workspace store (server.tf). It is OUT
            # of the allow-set, so out_of_scope already catches any positive action — this is
            # the operator-legible "every workspace on this host would be destroyed" line.
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume.workspaces[\"\($k)\"]")
              | select(.change.actions? | any(. == "delete" or . == "forget")) ]
            | length
          ),
          luks_volume_destroyed: (
            # Named backstop for the LUKS at-rest store (workspaces-luks.tf; Art.17 + the
            # rollback backstop). A SINGLETON, not per-host — see the header.
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume.workspaces_luks")
              | select(.change.actions? | any(. == "delete" or . == "forget")) ]
            | length
          ),
          luks_passphrase_touched: (
            # A rotated passphrase luksFormat/luksOpens a NEW header on the fresh boot,
            # STRANDING the existing at-rest data while the host boots and reports healthy.
            # The web-1 random_password and its doppler_secret key copy, AND the web host class own
            # generator random_password.workspaces_luks_web with its doppler_secret key copy (#9377: the
            # web class holds a DISTINCT passphrase, not a copy of the web-1 one), must show ZERO positive actions.
            [ $plan.resource_changes[]?
              | select(.address == "random_password.workspaces_luks" or .address == "doppler_secret.workspaces_luks_key" or .address == "doppler_secret.workspaces_luks_web_key" or .address == "random_password.workspaces_luks_web")
              | select([.change.actions[]] - ["no-op", "read"] | length > 0) ]
            | length
          ),
          replaced: (
            # TYPE-scoped, not address-scoped, so a replace of the WRONG host is counted and
            # can then be named by the identity arm. An address-scoped count would report 0
            # and abort with "nothing to replace", which reads like a mis-scoped -target
            # rather than "you are about to destroy a different host".
            [ $plan.resource_changes[]?
              | select(.type == "hcloud_server")
              | select((.change.actions? | index("delete")) and (.change.actions? | index("create"))) ]
            | length
          ),
          replaced_addr: (
            [ $plan.resource_changes[]?
              | select(.type == "hcloud_server")
              | select((.change.actions? | index("delete")) and (.change.actions? | index("create")))
              | .address ][0] // ""
          ),
          nic: (
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_server_network.web[\"\($k)\"]")
              | select(.change.actions? | index("create")) ]
            | length
          ),
          vatt: (
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume_attachment.workspaces[\"\($k)\"]")
              | select(.change.actions? | index("create")) ]
            | length
          ),
          fw: (
            # server_ids is a plain updatable list, so the fleet singleton UPDATES as the
            # replaced host'"'"'s id changes. `create` is accepted for the first-ever attachment.
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_firewall_attachment.web")
              | select((.change.actions? == ["update"]) or (.change.actions? == ["create"])) ]
            | length
          ),
          reboot_updates: (
            # Reboot-forcing IN-PLACE update on ANY hcloud_server. TYPE-scoped: web-1 is the
            # host this arm is really about, but git_data / inngest / registry hold volumes
            # whose power-cycle is no cheaper. Selecting `actions == ["update"]` exactly never
            # double-counts the replace (which carries a "delete") and never fires on a create.
            # location/datacenter force a full REPLACE, which the cardinality + identity arms
            # already own.
            [ $plan.resource_changes[]?
              | select(.type == "hcloud_server")
              | select(.change.actions? == ["update"])
              | select(.change.before.placement_group_id != .change.after.placement_group_id
                    or .change.before.server_type       != .change.after.server_type) ]
            | length
          )
        }
    ' 2>/dev/null); then
    echo "web_host_replace_gate: ABORT — jq evaluation failed on ${plan_json}. Fail-closed. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  oos=$(echo "$counts" | jq -r '.out_of_scope')
  wvd=$(echo "$counts" | jq -r '.workspaces_volume_destroyed')
  lvd=$(echo "$counts" | jq -r '.luks_volume_destroyed')
  lpt=$(echo "$counts" | jq -r '.luks_passphrase_touched')
  replaced=$(echo "$counts" | jq -r '.replaced')
  replaced_addr=$(echo "$counts" | jq -r '.replaced_addr')
  nic=$(echo "$counts" | jq -r '.nic')
  vatt=$(echo "$counts" | jq -r '.vatt')
  fw=$(echo "$counts" | jq -r '.fw')
  reboot=$(echo "$counts" | jq -r '.reboot_updates')

  # Parse-validate every NUMERIC counter (replaced_addr is a string and is compared, not
  # counted). A jq null/empty would evaluate false in the arithmetic below and could
  # silently mis-decide; fail LOUD instead.
  for v in "$oos" "$wvd" "$lvd" "$lpt" "$replaced" "$nic" "$vatt" "$fw" "$reboot"; do
    if [[ ! "$v" =~ ^[0-9]+$ ]]; then
      echo "web_host_replace_gate: ABORT — counter parse failed (out_of_scope='${oos}' workspaces_volume_destroyed='${wvd}' luks_volume_destroyed='${lvd}' luks_passphrase_touched='${lpt}' replaced='${replaced}' nic='${nic}' vatt='${vatt}' fw='${fw}' reboot_updates='${reboot}'). Fail-closed. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
      return 1
    fi
  done

  echo "web_host_replace_gate: requested=${host_key} replaced=${replaced} replaced_addr=${replaced_addr} workspaces_volume_destroyed=${wvd} luks_volume_destroyed=${lvd} luks_passphrase_touched=${lpt} nic_recreated=${nic} volume_attachment_recreated=${vatt} firewall_ok=${fw} reboot_updates=${reboot} out_of_scope=${oos}"

  if [[ "$replaced" -ne 1 ]]; then
    if [[ "$replaced" -eq 0 ]]; then
      echo "web_host_replace_gate: ABORT — no host replace in this plan. \`terraform plan -replace=<addr>\` on an address ABSENT from state exits 0 with no warning and plans a plain CREATE — which is a BIRTH, and a birth must go through apply_target=web-host-create so it is graded against the additive contract. Either '${host_key}' is not in state, or the -target set is mis-scoped. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    else
      echo "web_host_replace_gate: ABORT — ${replaced} hcloud_server replaces; expected exactly 1. The -target set has escaped its scope; one authorization replaces one host. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    fi
    return 1
  fi

  if [[ "$replaced_addr" != "$want_addr" ]]; then
    echo "web_host_replace_gate: ABORT — IDENTITY MISMATCH: the plan replaces ${replaced_addr} but the dispatch authorized ${want_addr} (key '${host_key}'). A count-only check passes this plan. If the replaced host is web-1, applying it would DESTROY the singleton behind the app.soleur.ai A record, which has no failover partner and no load balancer. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$wvd" -ne 0 ]]; then
    echo "web_host_replace_gate: ABORT — ${wvd} destroy/forget action(s) on hcloud_volume.workspaces[\"${host_key}\"], this host's workspaces volume. That volume holds every user worktree on the host and is preserved by OMISSION from the -target set; a plan that destroys it is not a replace, it is data loss. (It also carries prevent_destroy, so this plan could not apply — but a gate that relies on a downstream error to save it is not a gate.) NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$lvd" -ne 0 ]]; then
    echo "web_host_replace_gate: ABORT — ${lvd} destroy/forget action(s) on hcloud_volume.workspaces_luks, the LUKS at-rest volume. It is the Art.17 at-rest store and the rollback backstop, it belongs to no host's replace fan-out, and it is preserved by omission. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$lpt" -ne 0 ]]; then
    echo "web_host_replace_gate: ABORT — ${lpt} action(s) on the LUKS passphrase (random_password.workspaces_luks / doppler_secret.workspaces_luks_key / doppler_secret.workspaces_luks_web_key / random_password.workspaces_luks_web). A rotated passphrase opens a NEW header on the fresh boot and STRANDS the existing at-rest data behind it, while the host boots and reports perfectly healthy. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$reboot" -ne 0 ]]; then
    echo "web_host_replace_gate: ABORT — ${reboot} reboot-forcing in-place update(s) on a LIVE hcloud_server (placement_group_id or server_type). Replacing one host must not power-cycle another. This is reachable because hcloud_firewall_attachment.web is a singleton over the whole for_each map, so targeting it pulls every web host into the plan — web-1 included, the sole live origin behind app.soleur.ai. Apply the reboot as its own maintenance-window operation, not as a side effect of a replace. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$oos" -ne 0 ]]; then
    offenders=$(jq -r --arg k "$host_key" --arg akey "$_WEB_HOST_REPLACE_LUKS_ARMS_KEY" "${_WEB_HOST_REPLACE_ALLOW}${_WEB_HOST_REPLACE_ARMS_ALLOW}"'
      [ .resource_changes[]
        | select(.change.actions | any(. == "create" or . == "update" or . == "delete" or . == "forget"))
        | select(IN(.address; effective_allow($k)[]) | not) | .address ] | .[0:10] | join(", ")' \
      < "$plan_json" 2>/dev/null)
    echo "web_host_replace_gate: ABORT — ${oos} out-of-scope change(s), outside the replace fan-out for '${host_key}': ${offenders}. One authorization replaces one host and touches only that host's four fan-out addresses (plus the two keyed web-1 arms addresses for that key alone). A sibling host's NIC, the apex A record, or a Cloudflare ruleset riding along is a different operation that has not been authorized here. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  # ── REQUIREMENT ARMS ─────────────────────────────────────────────────────────────
  #
  # Everything above is a PROHIBITION. Prohibitions alone cannot make a replace safe: they
  # constrain what the plan may ALSO do, never what it must do, and the allow-set says these
  # addresses are PERMITTED to change, not that they must. Kept as three separate arms rather
  # than a loop so each names its OWN consequence — the message is what an operator acts on.
  if [[ "$nic" -lt 1 ]]; then
    echo "web_host_replace_gate: ABORT — the plan replaces ${want_addr} but does NOT create hcloud_server_network.web[\"${host_key}\"] (${nic} creates; expected >= 1). server_id is ForceNew, so a new server entails a new NIC by construction; its absence means the -target set is mis-scoped. A server without its private NIC comes up with no private-net IP and, transiently, no firewall — that is #6416, and it looks exactly like a successful apply. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$vatt" -lt 1 ]]; then
    echo "web_host_replace_gate: ABORT — the plan replaces ${want_addr} but does NOT create hcloud_volume_attachment.workspaces[\"${host_key}\"] (${vatt} creates; expected >= 1). server_id is ForceNew, so the attachment is entailed by the replace. A server without it writes /mnt/data to the ROOT DISK behind a fail-open mount, serves normally, and loses every workspace the first time the real volume mounts over that path. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  if [[ "$fw" -lt 1 ]]; then
    echo "web_host_replace_gate: ABORT — the plan replaces ${want_addr} but hcloud_firewall_attachment.web shows no create/update (${fw}; expected >= 1). Its server_ids is [for h in hcloud_server.web : h.id], so replacing a host changes that list by construction. Without the re-attachment the fresh Hetzner host boots NAKED on its public IPv4/IPv6. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
    return 1
  fi

  # ── KEY-CONDITIONAL ARMS (#9356) ─────────────────────────────────────────────────
  #
  # Reachable ONLY for _WEB_HOST_REPLACE_LUKS_ARMS_KEY and, today, only with the refusal at the
  # top of this function cleared (it is the first statement, so a complete web-1 plan still
  # aborts while it is active — CPO condition 1). They run AFTER every prohibition above and
  # after the three generic requirement arms, so no arm here can mask a prohibition.
  #
  # ARMS ONLY — "arms complete" is NOT "web-1 safe". Three blockers are invisible to any
  # plan-shaped gate: (1) /mnt/data pins by-id to the superseded PLAINTEXT volume, (2) the
  # web-1-pinned terraform_data SSH provisioners are not in a -target plan (count them with
  # grep -c at work time; see the header), (3) -target is upstream-only. A fixture that
  # satisfies these arms is an ARMS-ONLY fixture and certifies nothing about those.
  #
  #   luks_att  hcloud_volume_attachment.workspaces_luks shows a CREATE (server_id is ForceNew,
  #             so replacing web-1 recreates it) AND its after.volume_id equals the LUKS volume
  #             id in the PRIOR STATE. `index("create")` alone also passes a delete+create onto
  #             a DIFFERENT volume — the exact shape that boots the host with the wrong disk.
  #   apex      cloudflare_record.app is updated IN PLACE (exactly ["update"]: a delete+create
  #             of the apex record is an outage window), its content CHANGES, every other
  #             attribute is unchanged, and the content is sourced from the replaced server
  #             (after_unknown.content is true for ANY replace, so the plan JSON configuration
  #             references are what prove the source).
  if [[ "$host_key" == "$_WEB_HOST_REPLACE_LUKS_ARMS_KEY" ]]; then
    if ! arms=$(jq -n --slurpfile p "$plan_json" --arg k "$host_key" '
        # Every attribute except content is unchanged. The five named attributes must be PRESENT on
        # both sides and equal; any other attribute present on both sides must be equal too. An
        # attribute the plan marks unknown is absent from `after` (a provider-computed field such as
        # a modified-on stamp) and is tolerated ONLY if it is not one of the five; an attribute that
        # appears only in `after` is a change and is refused.
        def apex_attrs_equal:
          .change as $c | ($c.before // {}) as $b | ($c.after // {}) as $a
          | all(["name", "type", "proxied", "ttl", "zone_id"][]; . as $n | ($b | has($n)) and ($a | has($n)) and ($b[$n] == $a[$n]))
            and all(($b | keys_unsorted)[]; . as $n | $n == "content" or (($a | has($n)) | not) or $b[$n] == $a[$n])
            and all(($a | keys_unsorted)[]; . as $n | $n == "content" or ($b | has($n)));
        # The record content must be sourced from THIS replaced server: a configuration reference to
        # hcloud_server.web["<key>"]. after_unknown.content is true for ANY replace, so it proves nothing.
        def apex_sourced($plan; $key):
          any(($plan.configuration.root_module.resources[]? | select(.address == "cloudflare_record.app") | .expressions.content.references[]?);
              type == "string" and startswith("hcloud_server.web[\"" + $key + "\"]"));
        $p[0] as $plan
        | ( [ $plan.prior_state.values.root_module.resources[]?
              | select(.address == "hcloud_volume.workspaces_luks")
              | .values.id | select(. != null) | tostring | select(length > 0) ][0] // "" ) as $luksid
        | {
            luks_att: (
              [ $plan.resource_changes[]?
                | select(.address == "hcloud_volume_attachment.workspaces_luks")
                | select(.change.actions? | index("create"))
                | select($luksid != "" and (.change.after.volume_id != null) and ((.change.after.volume_id | tostring) == $luksid)) # arm:luks-volume-id
              ] | length
            ),
            apex: (
              [ $plan.resource_changes[]?
                | select(.address == "cloudflare_record.app")
                | select(.change.actions == ["update"]) # arm:apex-actions
                | select((.change.after.content != null and .change.after.content != .change.before.content) or .change.after_unknown.content == true) # arm:apex-content
                | select(apex_attrs_equal) # arm:apex-attrs
                | select(apex_sourced($plan; $k)) # arm:apex-source
              ] | length
            )
          }' 2>/dev/null); then
      echo "web_host_replace_gate: ABORT — jq evaluation failed on the keyed arms for ${plan_json}. Fail-closed. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
      return 1
    fi
    latt=$(echo "$arms" | jq -r '.luks_att')
    apex=$(echo "$arms" | jq -r '.apex')
    for v in "$latt" "$apex"; do
      if [[ ! "$v" =~ ^[0-9]+$ ]]; then
        echo "web_host_replace_gate: ABORT — keyed-arm counter parse failed (luks_att='${latt}' apex='${apex}'). Fail-closed. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
        return 1
      fi
    done
    echo "web_host_replace_gate: keyed arms for ${host_key}: luks_attachment_recreated_onto_prior_volume=${latt} apex_record_repointed_in_place=${apex}"

    if [[ "$latt" -lt 1 ]]; then
      echo "web_host_replace_gate: ABORT — the plan replaces ${want_addr} but does NOT create hcloud_volume_attachment.workspaces_luks onto the LUKS volume recorded in the prior state (${latt} matching creates; expected >= 1). Its server_id is ForceNew and hardcoded to this host, so the attachment is entailed by the replace; absent it the LUKS at-rest store boots UNATTACHED while the host reports healthy, and a create onto a DIFFERENT volume id boots it with the wrong disk. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
      return 1
    fi

    if [[ "$apex" -lt 1 ]]; then
      echo "web_host_replace_gate: ABORT — the plan replaces ${want_addr} but cloudflare_record.app is not updated in place to the replaced server (${apex} qualifying entries; expected 1: exactly [\"update\"], content changing, name/type/proxied/ttl/zone_id unchanged, content sourced from hcloud_server.web[\"${host_key}\"]). The apex A record is pinned to this host's ipv4_address: left stale it resolves app.soleur.ai to a destroyed host, and a delete+create of it is an outage window. NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Do not re-dispatch; hand this line to an engineer."
      return 1
    fi
  fi

  echo "web_host_replace_gate: PASS — scoped replace of ${want_addr} permitted (exactly 1 host replace + its private NIC + its workspaces volume attachment + the fleet firewall re-attachment; the workspaces volume, the LUKS volume and the LUKS passphrase preserved by omission; 0 reboots of other hosts, 0 out-of-scope changes, identity matches the dispatch request '${host_key}')."
  return 0
}

# ── OPT-IN WEB-1 PHASE F, PHASE R & 21-PHASE RECOVERY CLASSIFIER (Ref #14081) ───────
#
# Generic web_host_replace_gate above remains 100% untouched and continues refusing
# web-1 by name. The three opt-in functions below grade:
#   1. web1_replace_gate_phase_f  — Phase F singleton LUKS attachment detach
#   2. web1_replace_gate_phase_r  — Phase R 4-member web-1 replacement
#   3. web1_recovery_classify     — canonical 21-phase recovery/failure classifier
#
# Inline fail-closed JSON/actions validation is preserved here so this library stays
# aligned with #7044 EXPECTED_EXCLUSIONS in tests/scripts/test-plan-gate-preamble.sh.
# Zero trap ... RETURN; zero mktemp; zero literal double-quoted web-1 key.

_web1_replace_assert_plan_shape() {
  local gate="$1" plan_json="${2:-}" status kind detail
  if [[ -z "$plan_json" || ! -f "$plan_json" ]]; then
    echo "${gate}: ABORT — plan JSON not found: ${plan_json}. Fail-closed. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if ! status=$(python3 -I - "$plan_json" <<'PY' 2>/dev/null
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
        print("UNPARSEABLE|utf8_bom")
        sys.exit(0)
    doc = json.loads(
        raw.decode("utf-8", errors="strict"),
        object_pairs_hook=no_dup_pairs,
        parse_constant=reject_const,
    )
except Exception as exc:
    msg = str(exc)
    if "duplicate_key" in msg:
        print("UNPARSEABLE|duplicate_key")
    elif "nonfinite_number" in msg:
        print("UNPARSEABLE|nonfinite_number")
    elif "Extra data" in msg:
        print("UNPARSEABLE|multi_doc")
    else:
        print("UNPARSEABLE|invalid_json")
    sys.exit(0)

if type(doc) is not dict or type(doc.get("resource_changes")) is not list:
    print("UNPARSEABLE|no_resource_changes_array")
    sys.exit(0)

for entry in doc["resource_changes"]:
    if type(entry) is not dict:
        print("UNCLASSIFIABLE|entry_not_object")
        sys.exit(0)
    chg = entry.get("change")
    if type(chg) is not dict:
        print("UNCLASSIFIABLE|change_not_object")
        sys.exit(0)
    acts = chg.get("actions")
    if type(acts) is not list or len(acts) == 0 or not all(type(a) is str for a in acts):
        print("UNCLASSIFIABLE|bad_actions")
        sys.exit(0)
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
    echo "${gate}: ABORT — plan JSON at ${plan_json} is unparseable (validator failed). Fail-closed. NOTHING HAS BEEN DESTROYED."
    return 1
  fi

  kind="${status%%|*}"
  detail="${status#*|}"
  case "$kind" in
    OK) return 0 ;;
    UNPARSEABLE)
      echo "${gate}: ABORT — plan JSON at ${plan_json} is unparseable or has no resource_changes array (${detail}). Fail-closed. NOTHING HAS BEEN DESTROYED."
      return 1
      ;;
    UNCLASSIFIABLE)
      echo "${gate}: ABORT — unclassifiable plan entry in ${plan_json} (${detail}; missing object .change or non-empty string array .change.actions). Fail-closed. NOTHING HAS BEEN DESTROYED."
      return 1
      ;;
    MARKER)
      echo "${gate}: ABORT — forbidden plan marker (${detail}) in ${plan_json}; deposed/moved/importing transitions are refused. Fail-closed. NOTHING HAS BEEN DESTROYED."
      return 1
      ;;
    *)
      echo "${gate}: ABORT — plan JSON at ${plan_json} is unparseable (unexpected validator status). Fail-closed. NOTHING HAS BEEN DESTROYED."
      return 1
      ;;
  esac
}

# web1_replace_gate_phase_f <plan_json> <q4_exit_json> <expected_volume_id>
web1_replace_gate_phase_f() {
  case "$-" in *x*) echo "web1_replace_gate_phase_f: ABORT — xtrace enabled"; return 78 ;; esac
  local plan_json="${1:-}" q4_exit_json="${2:-}" expected_volume_id="${3:-}"
  local w1_key='web-1'
  local q4_out q4_verdict q4_old_sid f_counts f_forget f_oos f_attach_delete f_attach_bad_act f_attach_vol_ok f_attach_srv_ok v offenders

  if [[ ! "$expected_volume_id" =~ ^[1-9][0-9]*$ ]]; then
    echo "web1_replace_gate_phase_f: ABORT — invalid expected_volume_id '${expected_volume_id}'. Fail-closed."
    return 1
  fi
  if [[ -z "$q4_exit_json" || ! -f "$q4_exit_json" ]]; then
    echo "web1_replace_gate_phase_f: ABORT — Q4-exit evidence JSON not found: ${q4_exit_json}. Fail-closed."
    return 1
  fi

  _web1_replace_assert_plan_shape "web1_replace_gate_phase_f" "$plan_json" || return 1

  if ! q4_out=$(python3 -I - "$q4_exit_json" "$expected_volume_id" "$w1_key" <<'PY' 2>/dev/null
import datetime
import json
import re
import sys

q4_path, exp_vol, want_host = sys.argv[1:4]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
BUNDLE_ID_RE = re.compile(r"\A[A-Za-z0-9._-]{1,128}\Z")
POS_INT_RE = re.compile(r"\A[1-9][0-9]*\Z")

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
    raw = open(q4_path, "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        fail("utf8-bom")
    q4 = json.loads(
        raw.decode("utf-8", errors="strict"),
        object_pairs_hook=no_dup_pairs,
        parse_constant=reject_const,
    )
except Exception as exc:
    msg = str(exc)
    if "duplicate_key" in msg:
        fail("duplicate-key")
    if "nonfinite_number" in msg:
        fail("nonfinite-number")
    if "Extra data" in msg:
        fail("multi-doc")
    fail("unparseable")

if type(q4) is not dict:
    fail("not-object")
if q4.get("b2_only") is True or q4.get("boundary") == "B2":
    fail("b2-only-refused")
if "stage" in q4 and q4["stage"] != "q4_exit":
    fail("b2-only-or-wrong-stage")
if "phase" in q4 and q4["phase"] != "Q4":
    fail("wrong-phase")
if q4.get("expected_host") != want_host:
    fail("wrong-host")

bid = q4.get("bundle_id")
b2_bid = q4.get("b2_bundle_id")
bsha = q4.get("bundle_sha256")
b2_sha = q4.get("b2_bundle_sha256")
if type(bid) is not str or not BUNDLE_ID_RE.fullmatch(bid):
    fail("invalid-bundle-id")
if type(b2_bid) is not str or not BUNDLE_ID_RE.fullmatch(b2_bid):
    fail("invalid-b2-bundle-id")
if bid == b2_bid:
    fail("b2-bundle-id-reused")
if type(bsha) is not str or not HEX64_RE.fullmatch(bsha):
    fail("invalid-bundle-sha256")
if type(b2_sha) is not str or not HEX64_RE.fullmatch(b2_sha):
    fail("invalid-b2-bundle-sha256")
if bsha == b2_sha:
    fail("b2-bundle-reused")

t_start = parse_ts(q4.get("started_at")) if "started_at" in q4 else None
if "started_at" in q4 and t_start is None:
    fail("invalid-started-at")
t_off = parse_ts(q4.get("actual_off_at"))
if t_off is None:
    fail("invalid-actual-off-at")
t_val = parse_ts(q4.get("valid_until"))
if t_val is None:
    fail("invalid-valid-until")
now_dt = datetime.datetime.now(datetime.timezone.utc)
if t_start is not None and t_start > t_off:
    fail("chronology-violation")
if t_off > now_dt + datetime.timedelta(minutes=5):
    fail("actual-off-in-future")
if not (t_off < t_val):
    fail("valid-until-before-actual-off")
if (t_val - t_off) > datetime.timedelta(hours=24):
    fail("ttl-exceeds-24h")
if now_dt >= t_val:
    fail("evidence-expired")

if q4.get("offhost_positive_controls_passed") is not True:
    fail("offhost-controls-failed")
if type(q4.get("active_writers")) is not int or q4["active_writers"] != 0:
    fail("active-writers-nonzero")
if q4.get("containers_stopped") is not True:
    fail("containers-not-stopped")
if q4.get("sync_completed") is not True:
    fail("sync-not-completed")
if q4.get("unmount_completed") is not True:
    fail("unmount-not-completed")
if q4.get("cryptclose_completed") is not True:
    fail("cryptclose-not-completed")
if "mapper_path" in q4 and q4["mapper_path"] != "/dev/mapper/workspaces":
    fail("wrong-mapper-path")
if q4.get("mountpoint_active") is not False:
    fail("mountpoint-active")
if q4.get("mapper_active") is not False:
    fail("mapper-active")
if q4.get("provider_status") != "off":
    fail("provider-not-off")
if q4.get("acpi_only") is not False:
    fail("acpi-only-refused")
if q4.get("bounded_poll_only") is not False:
    fail("bounded-poll-only-refused")
if q4.get("volume_delete_protection") is not True:
    fail("volume-unprotected")
if q4.get("direct_argv_used") is not False:
    fail("direct-argv-refused")

vol_str = parse_pos_id(q4.get("volume_id"))
if vol_str != exp_vol:
    fail("volume-id-mismatch")

old_sid = parse_pos_id(q4.get("old_server_id"))
if old_sid is None:
    fail("invalid-old-server-id")

print(f"OK|{old_sid}")
PY
  ); then
    q4_out="ERR|unparseable"
  fi

  q4_verdict="${q4_out%%|*}"
  if [[ "$q4_verdict" != "OK" ]]; then
    local q4_reason="${q4_out#*|}"
    echo "web1_replace_gate_phase_f: ABORT — Q4-exit evidence invalid (${q4_reason:-unparseable}). Phase F requires fresh Q4-exit actual-off, mapper-inactive, mountpoint-inactive, zero-writers, delete-protected evidence distinct from B2. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  q4_old_sid="${q4_out#*|}"

  if ! f_counts=$(jq -rn --slurpfile p "$plan_json" --arg vol "$expected_volume_id" --arg old_sid "$q4_old_sid" '
    (if ($p | length) != 1 then error("multi_doc") else $p[0] end) as $plan
    | [ $plan.resource_changes[] | select([.change.actions[]] - ["no-op", "read"] | length > 0) ] as $pos
    | [
        ([ $pos[] | select(.change.actions | index("forget")) ] | length),
        ([ $pos[] | select(.address != "hcloud_volume_attachment.workspaces_luks") ] | length),
        ([ $pos[] | select(.address == "hcloud_volume_attachment.workspaces_luks" and .change.actions == ["delete"]) ] | length),
        ([ $pos[] | select(.address == "hcloud_volume_attachment.workspaces_luks" and .change.actions != ["delete"]) ] | length),
        ([ $pos[]
          | select(.address == "hcloud_volume_attachment.workspaces_luks")
          | select((.change.before | type) == "object" and .change.before.volume_id != null and (.change.before.volume_id | tostring) == $vol) ] | length),
        ([ $pos[]
          | select(.address == "hcloud_volume_attachment.workspaces_luks")
          | select((.change.before | type) == "object" and .change.before.server_id != null and (.change.before.server_id | tostring) == $old_sid) ] | length)
      ] | @tsv' 2>/dev/null); then
    echo "web1_replace_gate_phase_f: ABORT — jq evaluation failed on ${plan_json}. Fail-closed."
    return 1
  fi

  IFS=$'\t' read -r f_forget f_oos f_attach_delete f_attach_bad_act f_attach_vol_ok f_attach_srv_ok <<<"$f_counts"

  for v in "$f_forget" "$f_oos" "$f_attach_delete" "$f_attach_bad_act" "$f_attach_vol_ok" "$f_attach_srv_ok"; do
    if [[ ! "$v" =~ ^[0-9]+$ ]]; then
      echo "web1_replace_gate_phase_f: ABORT — counter parse failed. Fail-closed."
      return 1
    fi
  done

  if [[ "$f_forget" -ne 0 ]]; then
    echo "web1_replace_gate_phase_f: ABORT — forget action refused (${f_forget}). Phase F must perform a real detach ([\"delete\"]), never state-forget. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$f_oos" -ne 0 ]]; then
    if ! offenders=$(jq -r '[.resource_changes[] | select([.change.actions[]] - ["no-op", "read"] | length > 0) | select(.address != "hcloud_volume_attachment.workspaces_luks") | .address] | .[0:10] | join(", ")' < "$plan_json" 2>/dev/null); then
      offenders="<unparseable>"
    fi
    echo "web1_replace_gate_phase_f: ABORT — ${f_oos} out-of-scope change(s) in Phase F: ${offenders}. Phase F permits ONLY hcloud_volume_attachment.workspaces_luks [\"delete\"]. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$f_attach_bad_act" -ne 0 || "$f_attach_delete" -ne 1 ]]; then
    echo "web1_replace_gate_phase_f: ABORT — Phase F requires exact 1 [\"delete\"] on hcloud_volume_attachment.workspaces_luks (got delete=${f_attach_delete} bad_action=${f_attach_bad_act}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$f_attach_vol_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_f: ABORT — hcloud_volume_attachment.workspaces_luks before.volume_id does not match expected volume_id=${expected_volume_id}. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$f_attach_srv_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_f: ABORT — hcloud_volume_attachment.workspaces_luks before.server_id does not match Q4-proven old_server_id=${q4_old_sid}. NOTHING HAS BEEN DESTROYED."
    return 1
  fi

  echo "web1_replace_gate_phase_f: PASS — Phase F singleton LUKS attachment detach permitted (volume_id=${expected_volume_id}, old_server_id=${q4_old_sid}, 1 delete on hcloud_volume_attachment.workspaces_luks, Q4-exit verified, 0 out-of-scope changes)."
  return 0
}

# web1_replace_gate_phase_r <plan_json> <f_unassigned_json> <expected_old_server_id> <expected_web2_server_id> <expected_volume_id> <expected_pg_id>
web1_replace_gate_phase_r() {
  case "$-" in *x*) echo "web1_replace_gate_phase_r: ABORT — xtrace enabled"; return 78 ;; esac
  local plan_json="${1:-}" f_unassigned_json="${2:-}" expected_old_sid="${3:-}" expected_web2_sid="${4:-}" expected_vol_id="${5:-}" expected_pg_id="${6:-}"
  local w1_key='web-1'
  local f_verdict r_counts v offenders
  local r_forget r_oos r_srv_cfg_present r_cbd r_ignore_pg r_srv_dc r_srv_old_ok r_srv_shutdown_ok r_srv_keepdisk_ok r_srv_pg_ok
  local r_nic_dc r_nic_ip_ok r_att_create_only r_att_vol_ok r_att_automount_ok r_att_sid_unk_ok r_att_ref_ok r_att_pd_ok r_fw_upd r_fw_w2_ok

  for v in "$expected_old_sid" "$expected_web2_sid" "$expected_vol_id" "$expected_pg_id"; do
    if [[ ! "$v" =~ ^[1-9][0-9]*$ ]]; then
      echo "web1_replace_gate_phase_r: ABORT — invalid numeric ID parameter '${v}'. Fail-closed."
      return 1
    fi
  done
  if [[ "$expected_old_sid" == "$expected_web2_sid" ]]; then
    echo "web1_replace_gate_phase_r: ABORT — expected_old_server_id must differ from expected_web2_server_id. Fail-closed."
    return 1
  fi
  if [[ -z "$f_unassigned_json" || ! -f "$f_unassigned_json" ]]; then
    echo "web1_replace_gate_phase_r: ABORT — F-unassigned readback JSON not found: ${f_unassigned_json}. Fail-closed."
    return 1
  fi

  _web1_replace_assert_plan_shape "web1_replace_gate_phase_r" "$plan_json" || return 1

  if ! f_verdict=$(python3 -I - "$f_unassigned_json" "$expected_vol_id" "$expected_old_sid" <<'PY' 2>/dev/null
import datetime
import json
import re
import sys

f_path, exp_vol, exp_old = sys.argv[1:4]
ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
BUNDLE_ID_RE = re.compile(r"\A[A-Za-z0-9._-]{1,128}\Z")
POS_INT_RE = re.compile(r"\A[1-9][0-9]*\Z")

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
    print(reason)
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
    raw = open(f_path, "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        fail("utf8-bom")
    fev = json.loads(
        raw.decode("utf-8", errors="strict"),
        object_pairs_hook=no_dup_pairs,
        parse_constant=reject_const,
    )
except Exception as exc:
    msg = str(exc)
    if "duplicate_key" in msg:
        fail("duplicate-key")
    if "nonfinite_number" in msg:
        fail("nonfinite-number")
    if "Extra data" in msg:
        fail("multi-doc")
    fail("unparseable")

if type(fev) is not dict:
    fail("not-object")
if fev.get("readback_verified") is not True:
    fail("readback-failed")
if fev.get("volume_unassigned") is not True or fev.get("attached_server_id") is not None:
    fail("volume-not-unassigned")
if fev.get("old_server_off") is not True:
    fail("old-server-not-off")
if fev.get("volume_delete_protection") is not True:
    fail("volume-unprotected")
if parse_pos_id(fev.get("volume_id")) != exp_vol:
    fail("volume-id-mismatch")
if parse_pos_id(fev.get("old_server_id")) != exp_old:
    fail("old-server-id-mismatch")

bid = fev.get("bundle_id")
bsha = fev.get("bundle_sha256")
if type(bid) is not str or not BUNDLE_ID_RE.fullmatch(bid):
    fail("invalid-bundle-id")
if type(bsha) is not str or not HEX64_RE.fullmatch(bsha):
    fail("invalid-bundle-sha256")
if "q4_bundle_sha256" in fev:
    q4_sha = fev["q4_bundle_sha256"]
    if type(q4_sha) is not str or not HEX64_RE.fullmatch(q4_sha) or q4_sha == bsha:
        fail("q4-bundle-reused")
if "q4_bundle_id" in fev:
    q4_bid = fev["q4_bundle_id"]
    if type(q4_bid) is not str or not BUNDLE_ID_RE.fullmatch(q4_bid) or q4_bid == bid:
        fail("q4-bundle-id-reused")

t_col = parse_ts(fev.get("collected_at"))
if t_col is None:
    fail("invalid-collected-at")
t_val = parse_ts(fev.get("valid_until"))
if t_val is None:
    fail("invalid-valid-until")
now_dt = datetime.datetime.now(datetime.timezone.utc)
if t_col > now_dt + datetime.timedelta(minutes=5):
    fail("collected-at-in-future")
if not (t_col < t_val):
    fail("valid-until-before-collected-at")
if (t_val - t_col) > datetime.timedelta(hours=24):
    fail("ttl-exceeds-24h")
if now_dt >= t_val:
    fail("evidence-expired")

print("ok")
PY
  ); then
    f_verdict="unparseable"
  fi

  if [[ "$f_verdict" != "ok" ]]; then
    echo "web1_replace_gate_phase_r: ABORT — F-unassigned readback invalid (${f_verdict:-unparseable}). Refusing detach-succeeded/readback-failed, stale, or assigned volume before Phase R. NOTHING HAS BEEN DESTROYED."
    return 1
  fi

  if ! r_counts=$(jq -rn --slurpfile p "$plan_json" \
      --arg w1 "$w1_key" \
      --arg old "$expected_old_sid" \
      --arg w2 "$expected_web2_sid" \
      --arg vol "$expected_vol_id" \
      --arg pg "$expected_pg_id" '
    def has_unknown: [.. | select(. == true)] | length > 0;
    def field_unknown($au; $k):
      if ($au | type) == "object" then (($au[$k] // false) | has_unknown)
      elif $au == false then false
      else true
      end;
    def field_explicitly_unknown($au; $k):
      ($au | type) == "object" and (($au[$k] // false) | has_unknown);
    def r_allow($k): [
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
        ([ $pos[] | select(.change.actions | index("forget")) ] | length),
        ([ $pos[] | select(IN(.address; r_allow($w1)[]) | not) ] | length),
        ($srv_cfgs | length),
        (
          ([ $pos[] | select(.address == $srv_addr and .change.actions == ["create", "delete"]) ] | length)
          + ([ $srv_cfgs[] | select((.lifecycle.create_before_destroy // .create_before_destroy // false) != false) ] | length)
        ),
        (
          [ $srv_cfgs[]
            | (.lifecycle.ignore_changes // .ignore_changes // [])
            | select((type != "array" and . != "all")
                  or (type == "array" and any(.[]; . == "placement_group_id" or . == "all"))
                  or . == "all") ] | length
        ),
        ([ $pos[] | select(.address == $srv_addr and .change.actions == ["delete", "create"]) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.before | type) == "object" and .change.before.id != null and (.change.before.id | tostring) == $old) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.after | type) == "object"
              and ((.change.after | has("shutdown_before_deletion") | not)
                   or .change.after.shutdown_before_deletion == false
                   or .change.after.shutdown_before_deletion == null)
              and ((.change.before | type) == "object")
              and ((.change.before | has("shutdown_before_deletion") | not)
                   or .change.before.shutdown_before_deletion == false
                   or .change.before.shutdown_before_deletion == null)
              and (field_unknown(.change.after_unknown; "shutdown_before_deletion") | not)) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.after | type) == "object"
              and (.change.after.keep_disk == true)
              and (field_unknown(.change.after_unknown; "keep_disk") | not)) ] | length),
        ([ $pos[]
          | select(.address == $srv_addr)
          | select((.change.after | type) == "object"
              and .change.after.placement_group_id != null
              and (.change.after.placement_group_id | tostring) == $pg
              and (field_unknown(.change.after_unknown; "placement_group_id") | not)) ] | length),
        ([ $pos[] | select(.address == $nic_addr and .change.actions == ["delete", "create"]) ] | length),
        ([ $pos[]
          | select(.address == $nic_addr)
          | select((.change.before | type) == "object" and (.change.after | type) == "object"
              and (.change.before.ip | type) == "string" and (.change.before.ip | length) > 0
              and (.change.after.ip == .change.before.ip)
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
              and any(.change.after.server_ids[]; . != null and (. | tostring) == $w2)
              and all(.change.after.server_ids[]; . == null or (. | tostring) != $old)) ] | length)
      ] | @tsv' 2>/dev/null); then
    echo "web1_replace_gate_phase_r: ABORT — jq evaluation failed on ${plan_json}. Fail-closed."
    return 1
  fi

  IFS=$'\t' read -r r_forget r_oos r_srv_cfg_present r_cbd r_ignore_pg r_srv_dc r_srv_old_ok \
    r_srv_shutdown_ok r_srv_keepdisk_ok r_srv_pg_ok r_nic_dc r_nic_ip_ok r_att_create_only \
    r_att_vol_ok r_att_automount_ok r_att_sid_unk_ok r_att_ref_ok r_att_pd_ok r_fw_upd r_fw_w2_ok <<<"$r_counts"

  for v in "$r_forget" "$r_oos" "$r_srv_cfg_present" "$r_cbd" "$r_ignore_pg" "$r_srv_dc" "$r_srv_old_ok" \
           "$r_srv_shutdown_ok" "$r_srv_keepdisk_ok" "$r_srv_pg_ok" "$r_nic_dc" "$r_nic_ip_ok" \
           "$r_att_create_only" "$r_att_vol_ok" "$r_att_automount_ok" "$r_att_sid_unk_ok" \
           "$r_att_ref_ok" "$r_att_pd_ok" "$r_fw_upd" "$r_fw_w2_ok"; do
    if [[ ! "$v" =~ ^[0-9]+$ ]]; then
      echo "web1_replace_gate_phase_r: ABORT — counter parse failed. Fail-closed."
      return 1
    fi
  done

  if [[ "$r_forget" -ne 0 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — forget action refused in Phase R (${r_forget}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_oos" -ne 0 ]]; then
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
    echo "web1_replace_gate_phase_r: ABORT — ${r_oos} out-of-scope change(s) in Phase R: ${offenders}. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_srv_cfg_present" -lt 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — hcloud_server.web configuration block missing from plan configuration (${r_srv_cfg_present}); cannot verify create_before_destroy or ignore_changes. Fail-closed. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_cbd" -ne 0 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — create_before_destroy refused in Phase R (${r_cbd}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_ignore_pg" -ne 0 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — ignore_changes on placement_group_id refused in Phase R (${r_ignore_pg}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_srv_dc" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — server must be [\"delete\",\"create\"] (got ${r_srv_dc}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_srv_old_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — server before.id mismatch (expected ${expected_old_sid}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_srv_shutdown_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — shutdown_before_deletion=true or non-boolean refused in Phase R. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_srv_keepdisk_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — keep_disk=true required in Phase R. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_srv_pg_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — create-time placement_group_id=${expected_pg_id} required on server in Phase R. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_nic_dc" -ne 1 || "$r_nic_ip_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — NIC must be [\"delete\",\"create\"] preserving non-empty before.ip == after.ip (dc=${r_nic_dc} ip_ok=${r_nic_ip_ok}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_att_create_only" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — hcloud_volume_attachment.workspaces_luks must be create-only ([\"create\"]) in Phase R (got ${r_att_create_only}). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_att_vol_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — LUKS attachment after.volume_id must equal ${expected_vol_id}. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_att_automount_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — LUKS attachment automount=false required in Phase R. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_att_sid_unk_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — LUKS attachment server_id must be after_unknown=true (not literal). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_att_ref_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — LUKS attachment config ref must point to hcloud_server.web[${w1_key}] (not literal ID). NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_att_pd_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — LUKS attachment prevent_destroy must be preserved in configuration. NOTHING HAS BEEN DESTROYED."
    return 1
  fi
  if [[ "$r_fw_upd" -ne 1 || "$r_fw_w2_ok" -ne 1 ]]; then
    echo "web1_replace_gate_phase_r: ABORT — firewall attachment must be [\"update\"] preserving web-2 server_id=${expected_web2_sid} and dropping old server_id=${expected_old_sid}. NOTHING HAS BEEN DESTROYED."
    return 1
  fi

  echo "web1_replace_gate_phase_r: PASS — Phase R 4-member replacement permitted (old_server_id=${expected_old_sid}, web2_server_id=${expected_web2_sid}, volume_id=${expected_vol_id}, placement_group_id=${expected_pg_id}, 0 out-of-scope changes)."
  return 0
}

# web1_recovery_classify <recovery_input_json>
# Canonical 21-phase enum (MGMT_SSH..LISTENER_HANDOFF) + 12 failure/recovery rows.
# Exit 0 ONLY for OK (command_failed=false) or actionable classified recovery arms.
# Exit 1 for EVERY explicit HOLD classification (HOLD / HOLD_UNKNOWN) and every error.
web1_recovery_classify() {
  case "$-" in *x*) echo "web1_recovery_classify: VERDICT=HOLD_UNKNOWN reason=xtrace_enabled dispatch_terminated=true"; return 78 ;; esac
  local input_json="${1:-}" result status
  if [[ -z "$input_json" || ! -f "$input_json" ]]; then
    echo "web1_recovery_classify: VERDICT=HOLD_UNKNOWN reason=input_not_found dispatch_terminated=true"
    return 1
  fi

  if ! result=$(python3 -I - "$input_json" <<'PY' 2>/dev/null
import json
import sys

PHASES = {
    "MGMT_SSH", "MGMT_DEPLOY", "MGMT_FALLBACK", "HOSTKEY_PREP",
    "Q1", "Q2", "Q3", "Q4", "F", "R", "IDENTITY_ATTEST", "HOSTKEY_CAPTURE",
    "VERIFY", "LB_REPOINT", "APEX_UPDATE", "RESTORE", "DEPLOY_FAILBACK",
    "FINAL_RELEASE", "POST_RELEASE_VERIFY", "UNPAUSE", "LISTENER_HANDOFF",
}

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError("duplicate_key")
        d[k] = v
    return d

def reject_const(_c):
    raise ValueError("nonfinite_number")

def hold_unknown(reason):
    print(f"HOLD_UNKNOWN|{reason}")
    sys.exit(0)

try:
    raw = open(sys.argv[1], "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        hold_unknown("utf8_bom")
    doc = json.loads(
        raw.decode("utf-8", errors="strict"),
        object_pairs_hook=no_dup_pairs,
        parse_constant=reject_const,
    )
except Exception as exc:
    msg = str(exc)
    if "duplicate_key" in msg:
        hold_unknown("duplicate_key")
    if "nonfinite_number" in msg:
        hold_unknown("nonfinite_number")
    if "Extra data" in msg:
        hold_unknown("multi_doc")
    hold_unknown("unparseable_json")

if type(doc) is not dict:
    hold_unknown("not_object")
ph = doc.get("phase")
if type(ph) is not str or ph not in PHASES:
    hold_unknown("unknown_phase")
idx = doc.get("command_index")
if type(idx) is not int or idx < 0:
    hold_unknown("invalid_command_index")
cf = doc.get("command_failed")
if type(cf) is not bool:
    hold_unknown("invalid_command_failed")
if cf is True and doc.get("dispatch_continued") is True:
    hold_unknown("dispatch_not_terminated")
if doc.get("always_readonly_boundary") is not True or doc.get("always_mutated") is True:
    hold_unknown("always_boundary_not_readonly")
lsm = doc.get("last_success_marker")
if type(lsm) is not str or len(lsm) == 0:
    hold_unknown("missing_last_success_marker")
st = doc.get("fresh_live_state")
if type(st) is not dict:
    hold_unknown("missing_fresh_live_state")
if (
    st.get("source") != "live_api"
    or st.get("inventory_complete") is not True
    or st.get("epoch_correlated") is not True
):
    hold_unknown("incomplete_or_nonlive_inventory")

fc = doc.get("failure_class")

# Global unknown/unprotected/unverified HOLD invariant evaluated FIRST, before any arm routing.
if st.get("volume_attachment_state") == "unknown":
    if cf is True and fc == "attach_unknown_state" and ph in {"F", "R"}:
        print(f"HOLD_CLASSIFIED|{ph}|{idx}|attach_unknown_state|HOLD_VOLUME_STATE_UNKNOWN|true")
        sys.exit(0)
    hold_unknown("volume_attachment_state_unknown")

if st.get("volume_delete_protection") is not True:
    hold_unknown("volume_delete_protection_not_true")

if ph in {"F", "R"} and st.get("readback_verified") is False:
    if cf is True and fc == "f_detach_readback_failed" and ph == "F":
        print(f"HOLD_CLASSIFIED|{ph}|{idx}|f_detach_readback_failed|HOLD_READBACK_REQUIRED|true")
        sys.exit(0)
    hold_unknown("readback_unverified")

if cf is False:
    if fc is None or fc == "none":
        print(f"OK|{ph}|{idx}|none|continue|false")
        sys.exit(0)
    hold_unknown("contradictory_failure_class_without_command_failure")

if fc == "absent":
    if ph != "R":
        hold_unknown("phase_incompatible_with_absent")
    if (
        st.get("web1_server_present") is not False
        or st.get("volume_attachment_state") != "unassigned"
        or st.get("volume_delete_protection") is not True
        or type(st.get("mounts_active")) is not int
        or st.get("mounts_active") != 0
        or type(st.get("active_writers")) is not int
        or st.get("active_writers") != 0
    ):
        hold_unknown("contradictory_absent_live_state")
    print(f"CLASSIFIED|{ph}|{idx}|absent|absent_create_recovery|true")
elif fc == "tainted":
    if ph not in {"R", "IDENTITY_ATTEST", "VERIFY"}:
        hold_unknown("phase_incompatible_with_tainted")
    if st.get("web1_server_present") is not True:
        hold_unknown("contradictory_tainted_live_state")
    print(f"CLASSIFIED|{ph}|{idx}|tainted|tainted_replace_or_hold|true")
elif fc == "f_detach_readback_failed":
    if ph != "F":
        hold_unknown("phase_incompatible_with_f_detach_readback_failed")
    if st.get("readback_verified") is not False:
        hold_unknown("contradictory_readback_state")
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|f_detach_readback_failed|HOLD_READBACK_REQUIRED|true")
elif fc == "r_partial_failure":
    if ph != "R":
        hold_unknown("phase_incompatible_with_r_partial_failure")
    print(f"CLASSIFIED|{ph}|{idx}|r_partial_failure|reconcile_live_state_before_retry|true")
elif fc == "create_succeeded_verify_failed":
    if ph not in {"R", "IDENTITY_ATTEST", "HOSTKEY_CAPTURE", "VERIFY"}:
        hold_unknown("phase_incompatible_with_create_succeeded_verify_failed")
    if st.get("web1_server_present") is not True:
        hold_unknown("contradictory_verify_failed_live_state")
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|create_succeeded_verify_failed|HOLD_KEEP_WEB2_SERVING_DIAGNOSE_NEW_WEB1|true")
elif fc == "attach_unknown_state":
    if ph not in {"F", "R"}:
        hold_unknown("phase_incompatible_with_attach_unknown_state")
    hold_unknown("contradictory_attach_unknown_state")
elif fc == "partial_mgmt_failover":
    if ph not in {"MGMT_SSH", "MGMT_DEPLOY", "MGMT_FALLBACK"}:
        hold_unknown("phase_incompatible_with_partial_mgmt_failover")
    print(f"CLASSIFIED|{ph}|{idx}|partial_mgmt_failover|reconcile_mgmt_routes_before_q|true")
elif fc == "deploy_failback_failed":
    if ph != "DEPLOY_FAILBACK":
        hold_unknown("phase_incompatible_with_deploy_failback_failed")
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|deploy_failback_failed|HOLD_KEEP_WEB2_DEPLOY_ROUTE|true")
elif fc == "final_release_failed":
    if ph != "FINAL_RELEASE":
        hold_unknown("phase_incompatible_with_final_release_failed")
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|final_release_failed|HOLD_FREEZE_ACTIVE_KEEP_B4|true")
elif fc == "b5_failed":
    if ph not in {"POST_RELEASE_VERIFY", "UNPAUSE"}:
        hold_unknown("phase_incompatible_with_b5_failed")
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|b5_failed|HOLD_KEEP_FROZEN_DO_NOT_UNPAUSE|true")
elif fc == "partial_or_uncertain_unpause":
    if ph != "UNPAUSE":
        hold_unknown("phase_incompatible_with_partial_or_uncertain_unpause")
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|partial_or_uncertain_unpause|HOLD_REVERIFY_FREEZE_STATE|true")
elif fc == "duplicate_or_crash_or_timeout_or_lost_runner_or_stale_approval":
    print(f"HOLD_CLASSIFIED|{ph}|{idx}|duplicate_or_crash_or_timeout_or_lost_runner_or_stale_approval|HOLD_RECONCILE_FRESH_ATTEMPT_1|true")
else:
    hold_unknown("unknown_failure_class")
PY
  ); then
    echo "web1_recovery_classify: VERDICT=HOLD_UNKNOWN reason=unparseable_json dispatch_terminated=true"
    return 1
  fi

  local ph idx cls route term reason
  IFS='|' read -r status ph idx cls route term <<<"$result"
  case "$status" in
    CLASSIFIED|OK)
      echo "web1_recovery_classify: VERDICT=${status} phase=${ph} command_index=${idx} class=${cls} route=${route} dispatch_terminated=${term} always_readonly=true"
      return 0
      ;;
    HOLD_CLASSIFIED)
      echo "web1_recovery_classify: VERDICT=HOLD phase=${ph} command_index=${idx} class=${cls} route=${route} dispatch_terminated=${term} always_readonly=true"
      return 1
      ;;
    *)
      reason="${result#*|}"
      echo "web1_recovery_classify: VERDICT=HOLD_UNKNOWN reason=${reason:-unknown} dispatch_terminated=true"
      return 1
      ;;
  esac
}
