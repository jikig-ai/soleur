# shellcheck shell=bash
# Sourced destroy-guard gate for the inngest-host-replace scoped -replace
# (apply_target=inngest-host-replace in .github/workflows/apply-web-platform-infra.yml).
#
# EXTRACTED + SOURCED (mirrors registry-host-replace-gate.sh): the workflow's
# inngest_host_replace plan step and apply step AND tests/scripts/test-inngest-host-replace-gate.sh
# source this file and call its functions directly, so the CI decision
# logic is the SAME bytes the test exercises (no re-derived inline copy to drift).
#
# SELF-CONTAINED jq (unlike web2's shared destroy-guard-filter-web-platform.jq): the
# inngest replace has a small, fixed allow-set, so the counter logic lives inline here.
#
# It reads a `terraform show -json <plan>` document and PERMITS EXACTLY the scoped
# inngest-host recreate: a -replace of hcloud_server.inngest + its two id-referencing
# dependents that terraform replaces because they interpolate the NEW server id:
#   - hcloud_server_network.inngest        (network.tf; server_id is ForceNew -> replace)
#   - hcloud_volume_attachment.inngest_redis_luks (inngest-redis-luks.tf; server_id is ForceNew -> replace)
#   - doppler_service_token.inngest        (#6178: an UPSTREAM ForceNew that CAUSES the
#     recreate. `access` is immutable on a Doppler service token, so an access change (e.g.
#     the read->read/write flip #6889 needs for the on-host cutover FSM) destroys+recreates
#     the token -> new `.key` -> user_data changes (no ignore_changes=[user_data]) -> host
#     replace. Admitting it lets that token-rotation-driven recreate flow through THIS gated,
#     AOF-preserving path instead of an ungated direct `terraform apply`. It is in-scope by
#     nature: the plan is STILL required to replace hcloud_server.inngest AND preserve the
#     Redis volume, so admitting the token cannot let a destructive plan through — a token
#     rotation that did NOT cascade to a host replace would fail inngest_server_replaced==1.)
#   - doppler_service_token.inngest_flip  (the flip-token split, ADR-282 addendum "2026-10-30
#     (#9927 item 4, the flip-token design)": the read/write token the cutover flip unit reads
#     through a cloud-init drop-in. It is upstream of hcloud_server.inngest's `user_data` exactly as
#     the boot token is: a first apply after the split creates it (["create"]), a flip-only rotation
#     replaces it (["delete","create"]), and either way the host replaces. It is admitted by EXACT
#     equality like the boot token — a lookalike such as `..._flip_x` still aborts out_of_scope — and
#     the plan is STILL required to replace hcloud_server.inngest AND preserve the Redis volume, so
#     admitting it cannot let a destructive plan through. BOTH token addresses carry a per-address
#     action rule (doppler_token_touched below: no-op | create | replace only, no bare update, delete
#     or forget), because membership alone would pass a bare flip-token delete or forget beside a
#     server replace. It is NOT a `-target` of the inngest_host_replace job (the job
#     keeps its three targets; terraform pulls the token in as a dependency of the server).)
# This allow-set was DERIVED (2026-06, #6178) from the then-current web-2-recreate golden
# fixture, which showed that a scoped `-replace` of an hcloud server touches EXACTLY
# server + server_network + volume_attachment. Its claim that the firewall attachment "does NOT
# change" left inngest unfirewalled after every replace (#8754, ADR-100 2026-09-25 addendum).
# That fixture was removed with the web-2 dispatch sweep (#6575, 2026-07-20); the derivation
# it justified is unchanged and is now pinned by this gate's OWN tests, which are the live
# guarantee. Do not re-add a pointer to a deleted fixture.
#
# RETIRED (#8285): hcloud_volume.inngest_redis and hcloud_volume_attachment.inngest_redis (the plaintext
# backstop pair) are no longer declared or `-target`ed; the volume was destroyed 2026-10-09 by the
# since-deleted inngest-backstop-retire dispatch. Both are DELIBERATELY ABSENT from the allow-set, so ANY
# action on either trips inngest_out_of_scope_changes; the named redis_volume_* counters below stay as
# loud backstops. The live store is hcloud_volume.inngest_redis_luks (preserved by omission).
#
# NO [ack-destroy] BYPASS: a destructive prod host recreate is authorized by the menu-ack
# workflow_dispatch (hr-menu-option-ack-not-prod-write-auth), never a commit trailer.
#
# PER-ADDRESS PERMITTED ACTIONS (#6894 CTO ruling, Option C). Allow-set MEMBERSHIP only says an
# address may appear; these counters say WHAT it may do. Before them, a plan replacing the server
# while UPDATING (resizing) the live AOF volume printed PASS — measured on a synthesized
# `hcloud_server.inngest ["delete","create"]` + `hcloud_volume.inngest_redis ["update"]` fixture —
# because an update is neither a delete nor out of the allow-set.
#   hcloud_volume.inngest_redis (orphan)         no-op ONLY                → redis_volume_touched
#   hcloud_volume.inngest_redis_luks            no-op | create        → luks_volume_touched
#   hcloud_volume_attachment.inngest_redis_luks
#                                               no-op | create | replace (delete+create, either order)
#                                                                     → attachment_touched
#   random_password.inngest_redis_luks / doppler_secret.inngest_redis_luks_key
#                                               ABSENT (any entry, a no-op included)
#                                                                     → luks_passphrase_in_graph
#   doppler_service_token.inngest / doppler_service_token.inngest_flip
#                                               no-op | create | replace (delete+create, either order)
#                                                                     → doppler_token_touched
#                                               and, on any entry that creates the token, after.access ==
#                                               "read" (boot) / "read/write" (flip); a missing after.access
#                                               fails closed (#11831)             → doppler_token_access_wrong
#   (token access, #11831: the pin judges what the plan MINTS, not state. A token an earlier ungated apply
#   already minted wrong shows as no-op and is outside it, and the `apply_target=inngest-host` shape gate
#   for an already-absent host does not carry the pin; the owner's pre-go read of inngest-host.tf covers both.)
#   hcloud_server.inngest (its create)          after.firewall_ids == [id of hcloud_firewall.inngest]
#                                                                     → firewall_not_bound (#8754)
#
# PASS (rc=0) iff every counter is 0 and inngest_server_replaced==1. The ABORT line names the first
# failing counter as `reason=<token>`.
# redis_volume_destroyed==0 is INTENTIONALLY REDUNDANT with the out-of-scope counter
# (a Redis-volume delete is also an out-of-allow-set change) — kept as a named, loud
# backstop so an operator sees "Redis AOF volume would be destroyed" specifically.
#
# Usage:  source tests/scripts/lib/inngest-host-replace-gate.sh
#         inngest_host_replace_gate <plan-json-file>   # 0=PASS, 1=ABORT

# THE FAIL-CLOSED PREAMBLE (#6997). A gate that authorises destructive production
# infrastructure must never let "I could not check" read as "it is fine". These three
# assertions refuse a plan document the gate cannot READ, cannot CLASSIFY, or whose
# counters did not evaluate — the shapes that otherwise score zero-of-everything and PASS.
#
# The `declare -F` guard makes the source idempotent: the workflow step may have sourced
# the preamble already, in either order.
# shellcheck source=tests/scripts/lib/plan-gate-preamble.sh
if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then
  _IHRG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=/dev/null
  source "${_IHRG_DIR}/plan-gate-preamble.sh"
fi

inngest_host_replace_gate() {
  local plan_json="$1"
  local counts oos rdel ldel replaced rvt lvt att dtt dta dao lpig fnb reason

  # THE ASSERTS LIVE INSIDE THE FUNCTION, AS ITS FIRST STATEMENTS, because they consume
  # $plan_json — a FUNCTION PARAMETER that does not exist at file scope. (Not, as an
  # earlier revision claimed, because a file-scope failure would fail open: `set -e` is
  # armed at every gate source site in apply-web-platform-infra.yml, so a file-scope
  # failure fails CLOSED. Getting the right answer from the wrong mechanism is still a
  # defect when the mechanism ends up in an ADR.)
  #
  # `|| return 1` also catches a 127 undefined-function status, so a preamble that failed
  # to source aborts the gate rather than silently skipping the check.
  plan_gate_assert_readable     "inngest_host_replace_gate" "$plan_json" || return 1
  plan_gate_assert_classifiable "inngest_host_replace_gate" "$plan_json" || return 1

  # Read from the STRUCTURED plan JSON (terraform show -json), never stderr.
  # EXACT-EQUALITY membership via IN(.address; $allow[]) — NOT `inside`/`contains`
  # (substring matching would false-match similar addresses). Verified on jq 1.8.x.
  if ! counts=$(jq -n --slurpfile p "$plan_json" '
      # THE ONE PLACE the two Doppler token addresses and their required `access` are named (#11831,
      # review): the allow-set below, the per-address action rule (doppler_token_touched) and the access
      # pin (doppler_token_access_wrong) all read it, so a third token address cannot be admitted by one
      # list and judged by neither of the others. The flip entry leads with a comma on its own line so
      # the T1h mutation (delete the flip address line) leaves valid jq.
      def tokens: {
        "doppler_service_token.inngest": "read"
        , "doppler_service_token.inngest_flip": "read/write"
      };
      def allow: [
        "hcloud_server.inngest",
        "hcloud_server_network.inngest",
        # #6894 / ADR-142. The ADDITIVE target volume ATTACHMENT. It interpolates the
        # server id exactly as its plaintext sibling does, so a replace FORCES it into the
        # plan; without admitting it this gate aborts `inngest_out_of_scope_changes=1` and
        # the first replace after that volume merges becomes a dead end. Not a widening of
        # what the gate protects — it protects VOLUMES, and this is an attachment.
        "hcloud_volume_attachment.inngest_redis_luks",
        # And the additive VOLUME, admitted for CREATE ONLY, on the identical reasoning the
        # plaintext admission above records: the server `user_data` embeds this volume id
        # with no `ignore_changes`, so an absent volume makes that id unknown at plan time and
        # every route out is refused. `luks_volume_destroyed` below is the twin backstop —
        # it counts delete/forget at this exact address, so a plan that DESTROYS the additive
        # target aborts, and the only newly-permitted shape is creating one that is missing.
        "hcloud_volume.inngest_redis_luks"
      ] + (tokens | keys);
      def pair: ["random_password.inngest_redis_luks", "doppler_secret.inngest_redis_luks_key"];
      def attachments: ["hcloud_volume_attachment.inngest_redis_luks"];
      $p[0] as $plan
      | def access_bad: [ $plan.resource_changes[]?
          | select(IN(.address; (tokens | keys[])))
          | select(.change.actions? | any(. == "create"))
          | select((.change.after.access? // "") != tokens[.address]) ];
      {
          redis_volume_touched: (
            # The retired plaintext AOF orphan: a replace must not act on it at all (no create-of-absent
            # recovery route exists any more -- the resource is no longer declared).
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume.inngest_redis")
              | select(.change.actions != ["no-op"]) ]
            | length
          ),
          luks_volume_touched: (
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume.inngest_redis_luks")
              | select(.change.actions as $a | ([["no-op"], ["create"]] | index([$a])) == null) ]
            | length
          ),
          attachment_touched: (
            # A replace re-creates the server, so each attachment is legitimately replaced; a bare
            # update, delete or forget is a detach/re-point this dispatch never needs.
            [ $plan.resource_changes[]?
              | select(IN(.address; attachments[]))
              | select(.change.actions as $a | ([["no-op"], ["create"], ["delete", "create"], ["create", "delete"]] | index([$a])) == null) ]
            | length
          ),
          doppler_token_touched: (
            # Both token addresses are upstream of the server user_data and are admitted by the allow-set
            # above; membership alone says nothing about WHAT may happen to them. A first apply creates
            # them, a rotation replaces them, a settled one is a no-op; a bare update, delete or forget
            # (a token deleted with no server replace, or one that leaves state) is never part of this path.
            [ $plan.resource_changes[]?
              | select(IN(.address; (tokens | keys[])))
              | select(.change.actions as $a | ([["no-op"], ["create"], ["delete", "create"], ["create", "delete"]] | index([$a])) == null) ]
            | length
          ),
          doppler_token_access_wrong: (
            # #11831: the ACCESS level is pinned on any plan entry that CREATES a token (create,
            # delete+create, create+delete): the flip token is the read/write one, the boot token the
            # read one. `access` is a configured literal in inngest-host.tf, so it is present in
            # .change.after at plan time even on a first replace. A missing or unreadable after.access
            # reads as "" and equals neither, so it fails closed. A no-op token creates nothing and is
            # not judged (a token a prior ungated apply already minted wrong is outside this gate: it
            # judges what the plan MINTS, not state; the owner pre-go read of inngest-host.tf covers it).
            access_bad | length
          ),
          doppler_token_access_offenders: (
            # What the ABORT line prints so a reader does not re-derive the plan: address, wanted
            # access, and the planned value truncated and reduced to a safe charset.
            [ access_bad[] | "\(.address) want=\(tokens[.address]) got=\((.change.after.access? // "<absent>") | tostring | .[0:32] | gsub("[^A-Za-z0-9/_<> -]"; "?"))" ]
          ),
          luks_passphrase_in_graph: (
            [ $plan.resource_changes[]? | select(IN(.address; pair[])) ] | length
          ),
          inngest_out_of_scope_changes: (
            [ $plan.resource_changes[]?
              | select(.change.actions? | any(. == "create" or . == "update" or . == "delete" or . == "forget"))
              | select(IN(.address; allow[]) | not) ]
            | length
          ),
          redis_volume_destroyed: (
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume.inngest_redis")
              | select(.change.actions? | any(. == "delete" or . == "forget")) ]
            | length
          ),
          luks_volume_destroyed: (
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_volume.inngest_redis_luks")
              | select(.change.actions? | any(. == "delete" or . == "forget")) ]
            | length
          ),
          firewall_not_bound: (
            # #8754: the replacement must be CREATED bound to exactly the deny-all firewall. The id
            # comes from the plan entry of that firewall (a no-op dependency on a replace). An absent
            # entry or unknown id reads as "", which no firewall_ids list equals: fail closed.
            ([ $plan.resource_changes[]? | select(.address == "hcloud_firewall.inngest")
               | (.change.after.id? // .change.before.id?) ] | first // null) as $raw
            | (if ($raw | type) == "number" or ($raw | type) == "string" then ($raw | tostring) else "" end) as $fw
            | [ $plan.resource_changes[]?
                | select(.address == "hcloud_server.inngest")
                | select(.change.actions? | index("create"))
                | select((.change.after.firewall_ids? | if type == "array" then map(tostring) else null end) != [$fw]) ]
            | length
          ),
          inngest_server_replaced: (
            [ $plan.resource_changes[]?
              | select(.address == "hcloud_server.inngest")
              | select((.change.actions? | index("delete")) and (.change.actions? | index("create"))) ]
            | length
          )
        }
    ' 2>/dev/null); then
    echo "inngest_host_replace_gate: jq evaluation failed on ${plan_json}"
    return 1
  fi
  oos=$(echo "$counts" | jq -r '.inngest_out_of_scope_changes')
  rdel=$(echo "$counts" | jq -r '.redis_volume_destroyed')
  ldel=$(echo "$counts" | jq -r '.luks_volume_destroyed')
  replaced=$(echo "$counts" | jq -r '.inngest_server_replaced')
  rvt=$(echo "$counts" | jq -r '.redis_volume_touched')
  lvt=$(echo "$counts" | jq -r '.luks_volume_touched')
  att=$(echo "$counts" | jq -r '.attachment_touched')
  dtt=$(echo "$counts" | jq -r '.doppler_token_touched')
  dta=$(echo "$counts" | jq -r '.doppler_token_access_wrong')
  dao=$(echo "$counts" | jq -r '.doppler_token_access_offenders | join("; ")')
  lpig=$(echo "$counts" | jq -r '.luks_passphrase_in_graph')
  fnb=$(echo "$counts" | jq -r '.firewall_not_bound')

  # Every counter is a non-negative integer BEFORE any arithmetic compares one.
  # A counter that did not evaluate is the empty string, and [[ "" -gt 0 ]] is FALSE
  # under bash coercion — so an uncomputed counter silently satisfies every threshold.
  # The shared helper names WHICH counter failed rather than reporting them all.
  plan_gate_assert_numeric "inngest_host_replace_gate" "inngest_out_of_scope_changes=${oos}" "redis_volume_destroyed=${rdel}" "luks_volume_destroyed=${ldel}" "inngest_server_replaced=${replaced}" \
    "redis_volume_touched=${rvt}" "luks_volume_touched=${lvt}" "attachment_touched=${att}" "doppler_token_touched=${dtt}" "doppler_token_access_wrong=${dta}" "luks_passphrase_in_graph=${lpig}" "firewall_not_bound=${fnb}" || return 1

  echo "inngest_out_of_scope_changes=${oos} redis_volume_destroyed=${rdel} luks_volume_destroyed=${ldel} inngest_server_replaced=${replaced} redis_volume_touched=${rvt} luks_volume_touched=${lvt} attachment_touched=${att} doppler_token_touched=${dtt} doppler_token_access_wrong=${dta} luks_passphrase_in_graph=${lpig} firewall_not_bound=${fnb}"
  if [[ "$oos" -eq 0 && "$rdel" -eq 0 && "$ldel" -eq 0 && "$replaced" -eq 1 && "$rvt" -eq 0 && "$lvt" -eq 0 && "$att" -eq 0 && "$dtt" -eq 0 && "$dta" -eq 0 && "$lpig" -eq 0 && "$fnb" -eq 0 ]]; then
    echo "inngest_host_replace_gate: PASS — scoped inngest-host recreate permitted (server + 3 dependents replace; BOTH the Redis AOF volume and the ADR-142 additive target preserved)"
    return 0
  fi
  # reason=<token>: the FIRST failing counter, most specific first.
  reason=unknown
  if   [[ "$lpig" -ne 0 ]]; then reason=luks_passphrase_in_graph
  elif [[ "$rdel" -ne 0 ]]; then reason=redis_volume_destroyed
  elif [[ "$rvt"  -ne 0 ]]; then reason=redis_volume_touched
  elif [[ "$ldel" -ne 0 ]]; then reason=luks_volume_destroyed
  elif [[ "$lvt"  -ne 0 ]]; then reason=luks_volume_touched
  elif [[ "$att"  -ne 0 ]]; then reason=attachment_touched
  elif [[ "$dtt"  -ne 0 ]]; then reason=doppler_token_touched
  elif [[ "$dta"  -ne 0 ]]; then reason=doppler_token_access
  elif [[ "$oos"  -ne 0 ]]; then reason=inngest_out_of_scope_changes
  elif [[ "$replaced" -ne 1 ]]; then reason=server_not_replaced
  elif [[ "$fnb"  -ne 0 ]]; then reason=firewall_not_bound
  fi
  [[ "$reason" == doppler_token_access ]] && echo "inngest_host_replace_gate: access offenders: ${dao}"
  echo "inngest_host_replace_gate: ABORT reason=${reason} — plan is NOT the exact scoped inngest-host recreate (out-of-scope change, any action on the live Redis AOF volume, an update/delete/forget of the additive target, a bare attachment update/delete/forget, a bare update/delete/forget of either Doppler service token, a created token minted with the wrong access (flip must be read/write, boot must be read), the LUKS passphrase pair in the plan, no server replace, or a replacement not born bound to hcloud_firewall.inngest)"
  return 1
}

# ──────────────────────────────────────────────────────────────────────────────────────────────────
# GUARD 4 — id-pin identity (inngest_replace_identity), its live-read helper and the rehearsal report.
# Modelled on bastion_replace_identity (bastion-host-replace-gate.sh, #13111). It differs in more than the
# literals: the refusal channel (`::error::[tag]`, three tags), no `none` pin (an absent host is the birth
# path, apply_target=inngest-host: this job's destroy-guard refuses a bare create), name and label values
# clamped and `::`-stripped before they reach an annotation, and the apply-time recheck below. A fix to one
# identity check is owed to the other.
#
# Usage:  inngest_replace_fetch_servers <out-file> [gate-name]            # GET the live soleur-inngest read
#         inngest_replace_identity <pin> <servers-json-file> <before-id|none> [gate-name]   # 0 PASS, 1 REFUSE
#         inngest_replace_recheck <plan-time-doc> <apply-time-doc> [gate-name]           # 0 SAME, 1 REFUSE
#         inngest_replace_before_id <tfplan.json>     # prints digits | none | <non-numeric> | <unreadable>
#         inngest_replace_rehearsal_report <tfplan.json> <servers-doc>    # always 0
#
# THE LABEL. hcloud_server.inngest (apps/web-platform/infra/inngest-host.tf, `labels = {`) sets ONE label,
# app=soleur-web-platform, and NO `role` label (unlike hcloud_server.bastion). The identity check therefore
# pins the exact name AND that label; the ?name= filter is never trusted alone.
#
# Every refusal is `::error::[id-pin-missing]` (the pin is empty or malformed), `::error::[id-pin-unreadable]`
# (the live read failed or is not a server list: an instrument fault, never zero servers) or
# `::error::[id-pin-mismatch]` (anything else), says no destroy has happened, and NEVER prints a ready-to-paste
# dispatch command: the natural repair of a refusal must need a fresh read (the rehearsal) and a fresh typed go.
# Only digits, `none` or `<non-numeric>` are printed for an id; the pin is printed only once its shape is valid.
# ──────────────────────────────────────────────────────────────────────────────────────────────────
_IRI_NAME="soleur-inngest"
_IRI_LABEL_KEY="app"
_IRI_LABEL_VAL="soleur-web-platform"
_IRI_API_URL="https://api.hetzner.cloud/v1/servers?name=${_IRI_NAME}"
_IRI_TAIL="NO DESTROY HAS HAPPENED — this check runs before the apply. Next: dispatch with plan_only=true and read the live id from its ::notice::[inngest-rehearsal] line; a new real dispatch needs that fresh read."

# _iri_refuse <gate> <tag> <message>
_iri_refuse() { echo "::error::[${2}] ${1}: ${3} ${_IRI_TAIL}"; }

# _iri_pin_ok <pin>: the pin's shape, under LC_ALL=C (a locale must not widen [0-9]).
_iri_pin_ok() { local LC_ALL=C; [[ "${1:-}" =~ ^[1-9][0-9]{0,11}$ ]]; }

# _iri_bearer_ok <token>: refuse an empty token or one that could inject a curl config line.
_iri_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }

# _inngest_servers_fetch <url>: the injectable transport (a suite redefines this, or shims `curl` on PATH; no
# network in tests). The bearer rides curl's stdin config channel via the builtin printf, never an argument.
# Same form as _stock_fetch in stock-preflight-gate.sh.
_inngest_servers_fetch() {
  curl --disable --noproxy '*' -sS --fail-with-body --max-time 20 --config - "$1" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "${HCLOUD_TOKEN:-}")
}

# inngest_replace_fetch_servers <out-file> [gate-name]
# GET /v1/servers?name=soleur-inngest into <out-file> (HCLOUD_TOKEN from the environment). Any transport
# failure, an unusable token or an unwritable path refuses; the file is removed on failure so a stale or
# partial body can never be read as an answer.
inngest_replace_fetch_servers() {
  local out="${1:-}" g="${2:-inngest_replace_fetch_servers}" rc=0 body
  if [[ -z "$out" ]]; then
    _iri_refuse "$g" id-pin-unreadable "HETZNER READ UNREADABLE: no output path was given. An unread answer is not zero servers."
    return 1
  fi
  if ! _iri_bearer_ok "${HCLOUD_TOKEN:-}"; then
    rm -f -- "$out"
    _iri_refuse "$g" id-pin-unreadable "HETZNER READ UNREADABLE: HCLOUD_TOKEN is empty or not token-shaped, so no request was made. An unread answer is not zero servers."
    return 1
  fi
  # The body is captured first and written only on success, so a half-written body never lands at the
  # caller's path. The path is the CALLER's operand (an absolute $RUNNER_TEMP or mktemp path at every call
  # site); it is written with tee, not a redirect from this function.
  body="$(_inngest_servers_fetch "$_IRI_API_URL" 2>/dev/null)" || rc=$?
  if [[ "$rc" -eq 0 ]] && ! printf '%s\n' "$body" | tee -- "$out" >/dev/null 2>&1; then rc=74; fi
  if [[ "$rc" -ne 0 ]]; then
    rm -f -- "$out"
    _iri_refuse "$g" id-pin-unreadable "HETZNER READ UNREADABLE: the live server read failed (curl exit ${rc}). An unread answer is not zero servers."
    return 1
  fi
  return 0
}

# inngest_replace_identity <pin> <servers-doc> <before-id|none> [gate-name]
# PASS iff the dispatch pin, the live Hetzner server and the plan's before.id name the same ONE server
# (exact name, app label, numeric id, digit-string equality). There is no `none` pin (F2): a lost host is
# reborn by apply_target=inngest-host, and this job's destroy-guard refuses a bare create anyway.
# An unreadable document refuses: it is not zero servers.
inngest_replace_identity() {
  local pin="${1-}" doc="${2:-}" before="${3-}" g="${4:-inngest_replace_identity}" n ids bshow
  if ! _iri_pin_ok "$pin"; then
    _iri_refuse "$g" id-pin-missing "the expected server id is empty or malformed: it must be a Hetzner server id (^[1-9][0-9]{0,11}\$). A lost host is not replaced: it is reborn by apply_target=inngest-host."
    return 1
  fi
  if [[ -z "$doc" || ! -f "$doc" ]] || ! jq -e '.servers | arrays' < "$doc" >/dev/null 2>&1; then
    _iri_refuse "$g" id-pin-unreadable "HETZNER DOCUMENT UNREADABLE: the server read has no .servers array (missing, unparseable or not an array). An unreadable answer is not zero servers."
    return 1
  fi
  n=$(jq '.servers | length' < "$doc" 2>/dev/null)
  plan_gate_assert_numeric "$g" "api_count=${n}" >/dev/null || {
    _iri_refuse "$g" id-pin-unreadable "the live server count did not evaluate."
    return 1
  }
  ids=$(jq -r '[.servers[] | (.id | tostring) | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end] | join(",")' < "$doc" 2>/dev/null)
  if [[ "$before" =~ ^[0-9]+$ || "$before" == none ]]; then bshow="$before"; else bshow="<non-numeric>"; fi
  if [[ "$n" -gt 1 ]]; then
    _iri_refuse "$g" id-pin-mismatch "API COUNT: ${n} servers are named ${_IRI_NAME} (ids ${ids}); refusing to guess which one this dispatch may destroy. Inspect the Hetzner project now."
    return 1
  fi
  if [[ "$n" -eq 0 ]]; then
    _iri_refuse "$g" id-pin-mismatch "IDENTITY MISMATCH: pin=${pin} but the Hetzner project holds no ${_IRI_NAME} (api_ids=none, before.id=${bshow}). A lost host is reborn by apply_target=inngest-host, not replaced."
    return 1
  fi
  if ! jq -e --arg n "$_IRI_NAME" '.servers[0].name == $n' < "$doc" >/dev/null 2>&1; then
    _iri_refuse "$g" id-pin-mismatch "API NAME MISMATCH: the server the API returned is named $(jq -c '(.servers[0].name | tostring | .[0:64] | gsub("::"; "")) | @json' < "$doc" 2>/dev/null), not exactly \"${_IRI_NAME}\" (the ?name= filter is never trusted alone)."
    return 1
  fi
  if ! jq -e --arg k "$_IRI_LABEL_KEY" --arg v "$_IRI_LABEL_VAL" '.servers[0].labels[$k]? == $v' < "$doc" >/dev/null 2>&1; then
    _iri_refuse "$g" id-pin-mismatch "API ROLE MISMATCH: ${_IRI_NAME}'s ${_IRI_LABEL_KEY} label is $(jq -c --arg k "$_IRI_LABEL_KEY" '(.servers[0].labels[$k]? | tostring | .[0:64] | gsub("::"; "")) | @json' < "$doc" 2>/dev/null), not \"${_IRI_LABEL_VAL}\"."
    return 1
  fi
  if ! jq -e '(.servers[0].id | type) == "number" and (.servers[0].id | tostring | test("\\A[0-9]+\\z"))' < "$doc" >/dev/null 2>&1; then
    _iri_refuse "$g" id-pin-mismatch "API ID NOT NUMERIC: the API server id is not a JSON number (api_ids=${ids})."
    return 1
  fi
  if ! jq -e --arg pin "$pin" --arg b "$before" '(.servers[0].id | tostring) == $pin and $pin == $b' < "$doc" >/dev/null 2>&1; then
    _iri_refuse "$g" id-pin-mismatch "IDENTITY MISMATCH: pin=${pin} api_ids=${ids} before.id=${bshow}. All three must name the same server: the dispatch input, the live Hetzner API and the plan's hcloud_server.inngest before.id."
    return 1
  fi
  return 0
}

# inngest_replace_before_id <tfplan.json>
# The plan's hcloud_server.inngest `change.before.id`, the plan-side leg of the id-pin and of the rehearsal report: ONE
# reader for both. Prints the digit string, `none` (no before: a bare create), `<non-numeric>`, or `<unreadable>` (the
# plan is missing or not JSON). Never `after.id`, never another address. Always returns 0.
inngest_replace_before_id() {
  local plan="${1:-}" v=""
  if [[ -n "$plan" && -f "$plan" ]]; then
    v=$(jq -r '[.resource_changes[]? | select(.address == "hcloud_server.inngest") | .change.before | select(type == "object") | .id | select(. != null) | tostring | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end][0] // "none"' < "$plan" 2>/dev/null) || v=""
  fi
  printf '%s\n' "${v:-<unreadable>}"
}

# inngest_replace_recheck <plan-time-doc> <apply-time-doc> [gate-name]
# The apply step's TOCTOU re-read: the live soleur-inngest list (id, name, app label) must be byte-identical to
# the one the identity check passed at plan time. A failed re-read or an unreadable document refuses.
inngest_replace_recheck() {
  local was="${1:-}" now="${2:-}" g="${3:-inngest_replace_recheck}" a b
  local f='[.servers[] | {id, name, app: (.labels.app? // null)}]'
  a=""; b=""
  [[ -n "$was" && -f "$was" ]] && { a=$(jq -c "$f" < "$was" 2>/dev/null) || a=""; }
  [[ -n "$now" && -f "$now" ]] && { b=$(jq -c "$f" < "$now" 2>/dev/null) || b=""; }
  if [[ -z "$a" || -z "$b" ]]; then
    _iri_refuse "$g" id-pin-unreadable "HETZNER READ UNREADABLE: the plan-time or apply-time server list is not readable. An unread answer is not an unchanged one."
    return 1
  fi
  if [[ "$a" != "$b" ]]; then
    _iri_refuse "$g" id-pin-mismatch "THE LIVE ${_IRI_NAME} CHANGED between plan and apply (id, name or ${_IRI_LABEL_KEY} label); the plan no longer describes the host it would destroy."
    return 1
  fi
  return 0
}

# inngest_replace_rehearsal_report <tfplan.json> <servers-doc>
# The plan_only rehearsal's report: nothing was applied; the live host id, the plan's before.id, the interlock
# verdicts the preflight wrote to "$RUNNER_TEMP/inngest-preflight-verdicts.txt" (one
# `<check>=<ok|refused|would-refuse|instrument-fault>[:<tag>]` line each) and the exact real-dispatch command.
# The details go to "$GITHUB_STEP_SUMMARY" when set, else stdout. ONE `::notice::[inngest-rehearsal]` line and
# the command (when printed) ALWAYS go to stdout too: a step summary has no REST read, an annotation and the log do.
# Always returns 0, under errexit too: it reports, it never grades. No command is printed when the live read is
# not exactly one numeric-id server (none means the host is absent: the birth path) or when any interlock would
# refuse or could not run (the real dispatch would stop there).
inngest_replace_rehearsal_report() {
  local plan="${1:-}" doc="${2:-}" dest="${GITHUB_STEP_SUMMARY:-}" vf="${RUNNER_TEMP:-}/inngest-preflight-verdicts.txt"
  local live before n line would=0 faults=0 bad=0 verdicts="" cmd="" why="" have_vf=false idout="" idrc=0
  live="<unreadable>"
  if [[ -n "$doc" && -f "$doc" ]] && jq -e '.servers | arrays' < "$doc" >/dev/null 2>&1; then
    n=$(jq '.servers | length' < "$doc" 2>/dev/null) || n=""
    if [[ "$n" == 0 ]]; then
      live=none
    elif [[ "$n" == 1 ]]; then
      live=$(jq -r '.servers[0].id | tostring | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end' < "$doc" 2>/dev/null) || live=""
      [[ -n "$live" ]] || live="<unreadable>"
    elif [[ "$n" =~ ^[0-9]+$ ]]; then
      live="<multiple:${n}>"
    fi
  fi
  before=$(inngest_replace_before_id "$plan")
  if [[ -n "${RUNNER_TEMP:-}" && -f "$vf" ]]; then
    have_vf=true
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ -n "$line" ]] || continue
      if [[ "$line" =~ ^[a-z0-9_-]+=(ok|refused|would-refuse|instrument-fault)(:[A-Za-z0-9_-]+)?$ ]]; then
        verdicts+="- \`${line}\`"$'\n'
        case "${BASH_REMATCH[1]}" in
          refused|would-refuse) would=$((would + 1)) ;;
          instrument-fault) faults=$((faults + 1)) ;;
        esac
      else
        bad=$((bad + 1))
      fi
    done < "$vf"
  else
    verdicts="- interlock verdicts unavailable (no verdicts file was written by the preflight bundle)"$'\n'
  fi
  if [[ ! "$live" =~ ^[1-9][0-9]{0,11}$ ]]; then
    if [[ "$live" == none ]]; then
      why="the Hetzner project holds no soleur-inngest: there is nothing to replace. A lost host is reborn by apply_target=inngest-host."
    else
      why="the live read was ${live}, so there is no single id to pin. Inspect the Hetzner project, then re-run the rehearsal."
    fi
  elif [[ "$would" -gt 0 || "$faults" -gt 0 ]]; then
    why="${would} interlock(s) would refuse and ${faults} could not run, so a real dispatch would stop before the destroy. Fix them, then re-run the rehearsal."
  elif [[ "$have_vf" != true || "$bad" -gt 0 ]]; then
    why="the interlock verdicts are missing or malformed, so this rehearsal cannot say a real dispatch would pass. Re-run the rehearsal."
  elif idout=$(inngest_replace_identity "$live" "$doc" "$before" 2>&1); idrc=$?; [[ "$idrc" -ne 0 ]]; then
    # The id-pin the printed command would carry, judged here exactly as the real dispatch judges it (id, name,
    # label, plan before.id): a command the real dispatch would refuse is never printed.
    why="the id-pin check would refuse (${idout//$'\n'/ }). Re-run the rehearsal."
  else
    cmd="gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=${live} -f reason=\"<why>\""
  fi
  {
    echo "## Rehearsal — nothing applied"
    echo ""
    echo "- live soleur-inngest host id: \`${live}\`"
    echo "- plan hcloud_server.inngest before.id: \`${before}\`"
    echo ""
    echo "### Interlock verdicts"
    printf '%s' "$verdicts"
    [[ "$bad" -eq 0 ]] || echo "- ${bad} malformed verdict line(s) ignored"
    if [[ "$would" -gt 0 ]]; then
      echo ""
      echo "**${would} interlock(s) WOULD REFUSE a real dispatch.**"
    fi
    [[ "$faults" -eq 0 ]] || echo "- ${faults} interlock(s) reported an instrument-fault (the check could not run)"
    echo ""
    echo "### Real dispatch (needs a fresh typed go for this exact command)"
    if [[ -n "$cmd" ]]; then
      echo '```'
      echo "$cmd"
      echo '```'
    else
      echo "No command printed: ${why}"
    fi
  } >> "${dest:-/dev/stdout}" 2>/dev/null || true
  echo "::notice::[inngest-rehearsal] live_id=${live} before_id=${before} would_refuse=${would} instrument_faults=${faults} command=$([[ -n "$cmd" ]] && echo printed || echo withheld)"
  if [[ -n "$cmd" ]]; then echo "real dispatch command: ${cmd}"; else echo "no real dispatch command: ${why}"; fi
  return 0
}
