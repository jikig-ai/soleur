# shellcheck shell=bash
# cf-lb-overlay-gate.sh — plan grader for cf-lb-overlay.yml's seven arms (#11181 F3,
# #6027 continuation PR #11766).
# Sourced, never executed directly. One function per arm; each reads the SAVED plan
# JSON (terraform show -json tfplan) and asserts the change set is EXACTLY what the
# arm is allowed to do — the same "reads the plan, not the flags" posture as
# vector-redeliver-gate.sh, on the same plan-gate-preamble.sh floor every sibling
# grader carries (the `local plan_json` parameter name is load-bearing: the drift
# derivation in test-plan-gate-preamble.sh scans `*gate*.sh` for it).
#
# Allow-sets (exact addresses — the staging root holds nothing else; the GA sets
# live in the parent root and are counted, so every GA address carries [0]: the parity
# rows in test-cf-lb-overlay-gate.sh derive that from cloudflare-lb.tf):
#   RECORD    = cloudflare_record.lb_staging
#   LB3       = cloudflare_load_balancer_monitor.lb_staging,
#               cloudflare_load_balancer_pool.lb_staging,
#               cloudflare_load_balancer.lb_staging
#   GA3       = cloudflare_load_balancer_monitor.web[0],
#               cloudflare_load_balancer_pool.web_1[0],
#               cloudflare_load_balancer.app[0]   (parent root, ga-overlay arm, creates; the pool also
#               as a plain update beside an LB create)
#   UPDATE    = cloudflare_load_balancer_monitor.web[0]   (ga-monitor-fix, update-only)
#               cloudflare_load_balancer_monitor.web[0]   (ga-monitor-https, update-only, ADR-321 R7)
#   POOL-UPD  = cloudflare_load_balancer_pool.web_1[0] +
#               cloudflare_load_balancer.app[0]           (update-only)
#               + cloudflare_notification_policy.web_lb_health[0] (create|update —
#               a NEW resource on first dispatch, OPERATOR_APPLIED_EXCLUSIONS-listed,
#               so the ga-pool-update arm is its only apply path)
#
# Two grading rules, both precedented:
#   NEGATIVE ACTION FILTER (vector-redeliver-gate.sh): only ["no-op"] and ["read"]
#   rows are "not a change". forget/import/moved/empty-[]/future verbs are CHANGES
#   and must satisfy the arm's allow-set — a positive verb list silently admits
#   whatever Terraform adds next.
#   IDENTITY PINS (.change.after): the address allow-set bounds WHICH resources;
#   the after values bound WHAT THEY SAY. A config edit renaming the record to
#   "app"/"*" or pointing the GA pool at another IP passes an address-only gate —
#   the create arms ride infra-privileged, so the pin is the content check.
#
# Every gate FAILS CLOSED: a plan jq can't parse, a change outside the allow-set,
# an unpinned attribute, or any action the arm doesn't permit → rc 1, NOTHING applied.

# shellcheck source=tests/scripts/lib/plan-gate-preamble.sh
if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then
  _CFLB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  source "${_CFLB_DIR}/plan-gate-preamble.sh"
  unset _CFLB_DIR
fi

# LB-ENABLED GATE (#12931, on since #12983). cloudflare-lb.tf counts the four GA addresses (monitor, pool,
# notification policy, load balancer) on var.cf_load_balancing_enabled, true since Load Balancing was bought on the
# Soleur account. This gate is now a guard against a REVERT: with the flag false the addresses are count = 0, so an
# arm would plan against nothing, or plan to destroy a live LB. Never revert the flag while an LB address is in
# state: every arm stops here, the drain included. Re-land it instead. To take the LB out of service without a code
# change, disable it in Cloudflare (the proxied A record then serves).
#
# The signal is the COMMITTED default in variables.tf: a Doppler TF_VAR cannot unlock this gate, because a false
# default refuses whatever Doppler holds. Anything but a literal `true` refuses.
cf_lb_gate_lb_enabled() {
  local vars_tf="$1" val
  if [[ ! -f "$vars_tf" || ! -r "$vars_tf" ]]; then
    echo "::error::cf-lb-overlay LB gate: cannot read ${vars_tf}, so whether Load Balancing is enabled is unknown. Refusing. NOTHING planned or applied."
    return 1
  fi
  val=$(awk '
    /^variable "cf_load_balancing_enabled"[[:space:]]*\{/ { f = 1; next }
    f && /^\}/ { exit }
    f {
      line = $0
      sub(/#.*/, "", line)
      if (match(line, /^[[:space:]]*default[[:space:]]*=[[:space:]]*/)) {
        v = substr(line, RLENGTH + 1)
        gsub(/[[:space:]]/, "", v)
        print v
        exit
      }
    }' "$vars_tf")
  case "$val" in
    true)
      echo "cf-lb-overlay LB gate: cf_load_balancing_enabled defaults to true in ${vars_tf}; the arm may proceed."
      return 0 ;;
    false)
      echo "::error::cf-lb-overlay LB gate: Load Balancing is gated off (cf_load_balancing_enabled defaults to false in ${vars_tf}). Every arm refuses while it is off, drain included: the GA LB addresses are count = 0, so a plan would hold no LB or destroy a live one. Never revert the flag while an LB address is in state. Re-land it (#12983); to stop traffic through the LB meanwhile, disable it in Cloudflare. NOTHING planned or applied."
      return 1 ;;
    *)
      echo "::error::cf-lb-overlay LB gate: no literal true/false default for cf_load_balancing_enabled in ${vars_tf} (got '${val}'). Refusing. NOTHING planned or applied."
      return 1 ;;
  esac
}

# ARM ALLOW-LIST (#12983, CTO F2). The purchase is Basic Load Balancing with 2 endpoints, both used by the GA pool.
# The staging pool is a third endpoint, and the lb-staging state may still hold entries of the pre-move zone and
# account, so all three staging arms refuse, teardown included. A new dispatch option refuses until it is added here
# on purpose. Called by lb_enabled_gate, which every arm needs, so a refused arm reaches no credential, environment
# or Terraform call.
cf_lb_gate_arm_allowed() {
  local arm="${1:-}"
  case "$arm" in
    ga-overlay | ga-monitor-fix | ga-monitor-https | ga-pool-update)
      echo "cf-lb-overlay arm gate: ${arm} may run."
      return 0 ;;
    staging-record | staging-overlay | staging-teardown)
      echo "::error::cf-lb-overlay arm gate: ${arm} refuses: the purchase is 2 endpoints and the GA pool uses both (a staging pool is a third), and the lb-staging state may hold entries of the old zone. Buying an endpoint or retiring that root is a separate decision; see #12983. NOTHING planned or applied."
      return 1 ;;
    *)
      echo "::error::cf-lb-overlay arm gate: $(printf '%q' "$arm") is not an arm this gate knows. NOTHING planned or applied."
      return 1 ;;
  esac
}

# Entries that are NOT a change for grading purposes: converged no-ops and deferred
# data-source reads. Everything else (incl. forget/import/moved/[] verbs) is a change.
_CF_LB_CHANGES='[.resource_changes[] | select(.change.actions != ["no-op"] and .change.actions != ["read"])]'

# staging-record: exactly one change = create cloudflare_record.lb_staging, with the
# throwaway hostname pinned — OR zero changes with the record already converged
# (idempotent re-dispatch: a successful first apply + a timed-out settle wait must
# not brick the arm; the overlay arm is the sanctioned next step).
cf_lb_gate_record() {
  local plan_json="$1"
  plan_gate_assert_readable "cf_lb_gate_record" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_record" "$plan_json" || return 1
  local bad creates rec_noop
  bad=$(jq -r "${_CF_LB_CHANGES} | map(select(.address != \"cloudflare_record.lb_staging\" or .change.actions != [\"create\"])) | length" "$plan_json")
  creates=$(jq -r "${_CF_LB_CHANGES} | map(select(.address == \"cloudflare_record.lb_staging\" and .change.actions == [\"create\"])) | length" "$plan_json")
  rec_noop=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.lb_staging" and .change.actions == ["no-op"])] | length' "$plan_json")
  if [[ "$bad" != "0" ]]; then
    echo "::error::staging-record gate: $bad change(s) that are not 'create cloudflare_record.lb_staging' — refusing. NOTHING applied."
    return 1
  fi
  if [[ "$creates" == "1" ]]; then
    local rec_name rec_type rec_proxied
    rec_name=$(jq -r '.resource_changes[] | select(.address == "cloudflare_record.lb_staging" and .change.actions == ["create"]) | .change.after.name // ""' "$plan_json")
    rec_type=$(jq -r '.resource_changes[] | select(.address == "cloudflare_record.lb_staging" and .change.actions == ["create"]) | .change.after.type // ""' "$plan_json")
    rec_proxied=$(jq -r '.resource_changes[] | select(.address == "cloudflare_record.lb_staging" and .change.actions == ["create"]) | .change.after.proxied // false' "$plan_json")
    if [[ "$rec_name" != "lb-staging" || "$rec_type" != "A" || "$rec_proxied" != "true" ]]; then
      echo "::error::staging-record gate: record after={name:${rec_name},type:${rec_type},proxied:${rec_proxied}} is not {name:lb-staging,type:A,proxied:true} — a config edit cannot silently mint a prod-hostname A record. NOTHING applied."
      return 1
    fi
    echo "cf-lb-overlay gate[staging-record]: 1 create (cloudflare_record.lb_staging, name=lb-staging type=A proxied) — pass"
    return 0
  fi
  if [[ "$creates" == "0" && "$rec_noop" -ge 1 ]]; then
    echo "cf-lb-overlay gate[staging-record]: record already converged (no-op) — idempotent re-dispatch; next arm is staging-overlay. Pass."
    return 0
  fi
  echo "::error::staging-record gate: plan is not exactly 'create cloudflare_record.lb_staging' (creates=$creates, record no-op=$rec_noop). If the record already exists, run staging-overlay; if you intend a clean redo, run staging-teardown first. NOTHING applied."
  return 1
}

# staging-overlay: changes ⊆ creates of LB3 ONLY; the record must already exist
# converged (["no-op"]) — staging-record is the mandatory first arm and the
# record→settle→overlay ordering is the GA precondition being rehearsed. The LB's
# name must be exactly "lb-staging.soleur.ai" (the throwaway-hostname pin).
cf_lb_gate_overlay() {
  local plan_json="$1"
  plan_gate_assert_readable "cf_lb_gate_overlay" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_overlay" "$plan_json" || return 1
  local bad_creates rec_seq lb_name offenders
  bad_creates=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"create\"] or (.address | IN(\"cloudflare_load_balancer_monitor.lb_staging\",\"cloudflare_load_balancer_pool.lb_staging\",\"cloudflare_load_balancer.lb_staging\") | not))) | length" "$plan_json")
  rec_seq=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_record.lb_staging" and .change.actions == ["no-op"])] | length' "$plan_json")
  lb_name=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer.lb_staging") | .change.after.name // ""] | .[0] // ""' "$plan_json")
  offenders=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"create\"] or (.address | IN(\"cloudflare_load_balancer_monitor.lb_staging\",\"cloudflare_load_balancer_pool.lb_staging\",\"cloudflare_load_balancer.lb_staging\") | not)) | .address) | join(\", \")" "$plan_json")
  if [[ "$bad_creates" != "0" ]]; then
    echo "::error::staging-overlay gate: $bad_creates change(s) outside the LB3 create set (${offenders}). NOTHING applied."
    return 1
  fi
  if [[ "$rec_seq" == "0" ]]; then
    echo "::error::staging-overlay gate: cloudflare_record.lb_staging is not present-and-converged — the record arm must run first (record→settle→overlay is the ordering being rehearsed). Run arm=staging-record. NOTHING applied."
    return 1
  fi
  if [[ "$lb_name" != "lb-staging.soleur.ai" ]]; then
    echo "::error::staging-overlay gate: cloudflare_load_balancer.lb_staging name is '$lb_name', not 'lb-staging.soleur.ai' — refusing (the throwaway hostname pin is what keeps a config edit off app.soleur.ai). NOTHING applied."
    return 1
  fi
  local lb_creates
  lb_creates=$(jq -r "${_CF_LB_CHANGES} | length" "$plan_json")
  echo "cf-lb-overlay gate[staging-overlay]: $lb_creates create(s) within LB3, record converged, name=lb-staging.soleur.ai — pass"
}

# staging-teardown: EVERY change is a delete confined to the four staging addresses
# (a `terraform plan -destroy` on this root). Deferred data reads (mode:"data"
# ["read"] entries terraform can emit on destroy plans) are not changes. Zero
# changes is a pass (already torn down — idempotent).
cf_lb_gate_teardown() {
  local plan_json="$1"
  plan_gate_assert_readable "cf_lb_gate_teardown" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_teardown" "$plan_json" || return 1
  local bad offenders
  bad=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"delete\"] or (.address | IN(\"cloudflare_record.lb_staging\",\"cloudflare_load_balancer_monitor.lb_staging\",\"cloudflare_load_balancer_pool.lb_staging\",\"cloudflare_load_balancer.lb_staging\") | not))) | length" "$plan_json")
  offenders=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"delete\"] or (.address | IN(\"cloudflare_record.lb_staging\",\"cloudflare_load_balancer_monitor.lb_staging\",\"cloudflare_load_balancer_pool.lb_staging\",\"cloudflare_load_balancer.lb_staging\") | not)) | .address) | join(\", \")" "$plan_json")
  if [[ "$bad" != "0" ]]; then
    echo "::error::staging-teardown gate: $bad change(s) outside the four-address delete set (${offenders}). NOTHING destroyed."
    return 1
  fi
  echo "cf-lb-overlay gate[staging-teardown]: deletes confined to the staging allow-set — pass"
}

# The reviewed monitor shape (ADR-321 R7), shared by ga-monitor-https (an update) and ga-overlay (a create, or the
# no-op a partial apply left): one projection, one literal, so the two arms cannot drift apart.
_CF_LB_MON_PROJ='{type: (.type // ""), port: (.port // 0), path: (.path // ""), expected_codes: (.expected_codes // ""), allow_insecure: (.allow_insecure // false), header: ((.header // []) | map({header: .header, values: (.values // [])}))}'
_CF_LB_MON_HTTPS='{"type":"https","port":443,"path":"/health","expected_codes":"200","allow_insecure":false,"header":[{"header":"Host","values":["app.soleur.ai"]}]}'

# The Soleur account and the soleur.ai zone (CTO D4, #12983): cf_account_id and cf_zone_id come from Doppler, and
# variables.tf rejects only the old ids. Parity rows in test-cf-lb-overlay-gate.sh tie both to their siblings.
_CF_LB_ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"
_CF_LB_ZONE_ID="951ce525552201ec6c696b24251abed7"

# The closed after-states of ga-overlay (CTO D2), as `terraform show -json` prints them for provider 4.52.7 with empty
# values stripped. Not here: description, the computed ids and times, the references (graded by WIRING) and the
# origins (graded against the plan-resolved addresses). An attribute that is not here must be empty, so a new one
# (a header, load shedding, a second region) refuses until it is added on purpose. The no-op shape of a monitor or pool
# is the create shape plus follow_redirects=false, which is what a read stores; no live no-op plan was read.
_CF_LB_GA_WANT='{
  "monitor": {"type":"https","port":443,"method":"GET","path":"/health","expected_codes":"200","allow_insecure":false,
    "header":[{"header":"Host","values":["app.soleur.ai"]}],"interval":60,"retries":2,"timeout":5,
    "consecutive_down":2,"consecutive_up":1},
  "pool": {"name":"web-1","enabled":true,"minimum_origins":1,"check_regions":["WEU"],"latitude":0,"longitude":0,
    "origin_steering":[{"policy":"random"}]},
  "lb": {"name":"app.soleur.ai","enabled":true,"proxied":true,"session_affinity":"none","steering_policy":"off"}
}'

# The LB block of cloudflare-lb.tf, comments and description stripped, and the pool's one monitor line. The plan JSON
# cannot prove these on a fresh create: provider 4.52.7 marks the WHOLE default_pool_ids list unknown, so a foreign
# literal beside the pool id reads exactly like the pool id alone (measured 2026-11-29).
# shellcheck disable=SC2016
_CF_LB_HCL_APP='resource "cloudflare_load_balancer" "app" {
count = var.cf_load_balancing_enabled ? 1 : 0
zone_id = var.cf_zone_id
name = "app.soleur.ai"
default_pool_ids = [cloudflare_load_balancer_pool.web_1[0].id]
fallback_pool_id = cloudflare_load_balancer_pool.web_1[0].id
steering_policy = "off"
proxied = true
session_affinity = "none"
}'
_CF_LB_HCL_MONITOR='monitor = cloudflare_load_balancer_monitor.web[0].id'

# _cf_lb_hcl_block <tf> <type> <name>: that resource's text, one attribute per line, no comments, no description.
_cf_lb_hcl_block() {
  awk -v head="resource \"$2\" \"$3\" {" '
    $0 == head { f = 1 }
    f {
      line = $0
      if (line !~ /^[[:space:]]*#/ && line !~ /^[[:space:]]*description[[:space:]]*=[[:space:]]*"[^"]*"[[:space:]]*$/) {
        sub(/[[:space:]]+#.*$/, "", line); gsub(/[[:space:]]+/, " ", line); sub(/^ /, "", line); sub(/ $/, "", line)
        if (line != "") print line
      }
      if ($0 == "}") f = 0
    }' "$1"
}

# _cf_lb_gate_ga_hcl <cloudflare-lb.tf>: the source text ga-overlay plans from. A block comment or a heredoc could hold a
# copy of the reviewed block that Terraform never reads, so the file may contain neither; with the block live, a second
# declaration anywhere is a Terraform error. An override file or a .tf.json beside it could replace an attribute without
# touching the block, so either one refuses.
_cf_lb_gate_ga_hcl() {
  local tf="$1" dir f mon
  dir="$(dirname "$tf")"
  if [[ ! -f "$tf" || ! -r "$tf" ]]; then
    echo "cannot read ${tf}"; return 1
  fi
  if grep -qE '/\*|<<' "$tf"; then
    echo "${tf} holds a block comment or a heredoc, so its text cannot be pinned"; return 1
  fi
  for f in "$dir"/override.tf "$dir"/*_override.tf "$dir"/*.tf.json; do
    if [[ -e "$f" ]]; then echo "${f} could override the load balancer"; return 1; fi
  done
  if [[ "$(_cf_lb_hcl_block "$tf" cloudflare_load_balancer app)" != "$_CF_LB_HCL_APP" ]]; then
    echo "the load balancer block in ${tf} is not the reviewed text"; return 1
  fi
  mon="$(_cf_lb_hcl_block "$tf" cloudflare_load_balancer_pool web_1 | grep -E '^monitor\b' || true)"
  if [[ "$mon" != "$_CF_LB_HCL_MONITOR" ]]; then
    echo "the pool's monitor line in ${tf} is not the reviewed text"; return 1
  fi
}

# ga-overlay (PARENT root): the plan must leave behind the reviewed shape and nothing else (Guard 3, #12983).
#   CHANGE SET  creates of GA3, plus ONE exception: a plain update of the pool beside an LB create. That is the
#               partial-apply re-dispatch after web-2 came back on a new address: the pool landed earlier, the LB
#               never did, so no traffic can reach it yet and refusing would strand the half-created overlay. A pool
#               update on a pool an LB already serves is ga-pool-update's job.
#   ONE ENTRY   exactly one monitor, one pool and one LB in the whole plan, each at [0] and plain (no state move,
#               import or deposed marker). The LB must be a create; the monitor a create or a plain no-op; the pool
#               either of those or the update above. A second pool of any kind is a third billed endpoint.
#   AFTER-STATE the pool is graded by ONE rule set whichever verb carries it, so a no-op pool that drifted hot is
#               refused exactly like a hot create: 2 origins, name-to-IP bound to the plan-resolved server addresses
#               (no-op hcloud_server entries that -target transitivity pulls in, never a literal), weights exactly
#               {web-1:1, web-2:0} as numbers, nothing disabled.
#   WIRING      pool -> monitor and LB -> pool (default and fallback), each reference either unknown because its
#               target is a create in this plan, or equal to the target's existing id. A literal id while the target
#               is still being created is a foreign id by construction. country/pop/region pools and rules must be
#               empty: each routes around the one graded pool.
#   CLOSED      each after-state equals _CF_LB_GA_WANT plus the account or zone constant, and only computed ids, times
#               and references to a create may be unknown.
#   CONFIG      .configuration: the default provider, no provisioner, the count and every reference exactly as reviewed;
#               and the HCL text itself (_cf_lb_gate_ga_hcl), which is what rules out a literal beside the pool id.
# The CLOSED comparison reads raw values. _CF_LB_MON_PROJ, shared with ga-monitor-https, does use `// false`, so an absent
# allow_insecure is refused by CLOSED, not by it.
cf_lb_gate_ga() {
  local plan_json="$1" tf="${2:-}" out
  plan_gate_assert_readable "cf_lb_gate_ga" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_ga" "$plan_json" || return 1
  [[ -n "$tf" ]] || tf="$(dirname "${BASH_SOURCE[0]}")/../../../apps/web-platform/infra/cloudflare-lb.tf"
  out="$(_cf_lb_gate_ga_hcl "$tf" 2>&1)" || {
    echo "::error::ga-overlay gate: ${out:-the HCL check failed without a reason}. NOTHING applied."
    return 1
  }
  out=$(jq -r --argjson mon_shape "$_CF_LB_MON_HTTPS" --argjson want "$_CF_LB_GA_WANT" --arg acct "$_CF_LB_ACCOUNT_ID" --arg zone "$_CF_LB_ZONE_ID" '
    def stripped: with_entries(select(.value != null and .value != "" and .value != [] and .value != {}));
    # one after-state against its closed shape: a violation line naming the keys that differ, or nothing
    def closed($name; $c; $drop; $w):
      (($c.after // {}) | stripped | del(.description, .id, .created_on, .modified_on) | with_entries(select(.key | IN($drop[]) | not))
        | if $c.actions != ["create"] and .follow_redirects == false then del(.follow_redirects) else . end) as $got
      | select($got != $w)
      | [($got + $w | keys[]) as $k | select($got[$k] != $w[$k]) | "\($k)=\($got[$k] | tojson)"] as $d
      | "\($name) is not the reviewed shape: \($d | join(", "))";
    # every true leaf of after_unknown must be a key this verb may leave open
    def unknowns($name; $c; $refs):
      (["created_on", "modified_on"] + (if $c.actions == ["create"] then ["id"] + $refs else [] end)) as $ok
      | ($c.after_unknown // {}) as $u
      | [$u | paths(. == true) | select((. | length) == 1 or (. == ["default_pool_ids", 0])) | .[0] | tostring] as $top
      | [$u | paths(. == true) | select(((. | length) == 1 or . == ["default_pool_ids", 0]) | not) | map(tostring) | join(".")] as $deep
      | (($top | map(select(IN($ok[]) | not))) + $deep) | select(length > 0)
      | "\($name) leaves \(join(", ")) unknown";
    # one resource block of .configuration: the default provider, no provisioner, the count, and the listed references
    def config($cfg; $addr; $refs):
      [$cfg[] | select(.address == $addr)] as $r
      | if ($r | length) != 1 then "configuration holds \($r | length) blocks for \($addr), want 1"
        elif $r[0].provider_config_key != "cloudflare" then "\($addr) uses provider \($r[0].provider_config_key | tojson)"
        elif $r[0] | has("provisioners") then "\($addr) carries a provisioner"
        elif ($r[0].count_expression != {"references": ["var.cf_load_balancing_enabled"]}) or ($r[0] | has("for_each_expression"))
          then "\($addr) is not counted on cf_load_balancing_enabled alone"
        else ($refs | to_entries[] | select($r[0].expressions[.key] != {"references": .value})
          | "\($addr).\(.key) is not the reviewed reference (\($r[0].expressions[.key] | tojson))") end;
    def refs_to($a): ["\($a)[0].id", "\($a)[0]", $a];
    def plain: (has("previous_address") or has("deposed") or (.change | has("importing"))) | not;
    def off: . != null and (tostring == "false");
    # an LB/pool reference: one violation line, or nothing
    def ref($name; $c; $key; $target):
      ($c.after // {}) as $a | ($c.after_unknown // {}) as $u
      | ($target.change.actions == ["create"]) as $new
      | ($target.change.before.id // $target.change.after.id // "") as $id
      | if $u[$key] == true or $u[$key] == [true]
        then (if $new then empty else "\($name): unknown although its target already exists" end)
        elif $a[$key] == null then "\($name): absent or null, and not unknown"
        elif $new then "\($name): a known id while its target is still a create (\($a[$key] | tojson))"
        elif $id == "" then "\($name): the target has no id in the plan"
        elif ([$a[$key]] | flatten) == [$id] then empty
        else "\($name): not the plan-resolved id \($id) (\($a[$key] | tojson))" end;
    (.resource_changes) as $all
    | (.configuration.root_module.resources // []) as $cfg_all
    | "cloudflare_load_balancer_monitor.web[0]" as $mon_a
    | "cloudflare_load_balancer_pool.web_1[0]" as $pool_a
    | "cloudflare_load_balancer.app[0]" as $lb_a
    | '"${_CF_LB_CHANGES}"' as $chg
    | ([$all[] | select((.address // "") | contains("cloudflare_load_balancer_monitor."))]) as $mons
    | ([$all[] | select((.address // "") | contains("cloudflare_load_balancer_pool."))]) as $pools
    | ([$all[] | select((.address // "") | contains("cloudflare_load_balancer."))]) as $lbs
    | any($lbs[]; .address == $lb_a and .change.actions == ["create"]) as $lb_create
    | [$chg[] | select(
        ((.change.actions == ["create"]) and ((.address // "") | IN($mon_a, $pool_a, $lb_a)))
        or ($lb_create and .address == $pool_a and .change.actions == ["update"])
        | not) | (.address // "<no address>") + "(" + (.change.actions | join("+")) + ")"] as $bad
    | [$chg[] | select(.change.actions == ["create"])] as $creates
    | def ip($k): [$all[] | select(.address == "hcloud_server.web[\"\($k)\"]") | .change.after.ipv4_address // empty] | .[0] // "";
      ip("web-1") as $ip1 | ip("web-2") as $ip2
    | if ($bad | length) > 0 then "\($bad | length) change(s) outside the GA create set (\($bad | join(", ")))"
      elif ($creates | length) == 0 then "zero GA creates - a plan that grades nothing approves nothing"
      elif ($mons | map(.address)) != [$mon_a] or ($pools | map(.address)) != [$pool_a] or ($lbs | map(.address)) != [$lb_a]
        then "the plan must hold exactly 1 entry each at \($mon_a), \($pool_a) and \($lb_a), got \([$mons[], $pools[], $lbs[]] | map(.address) | join(", "))"
      elif any($all[]; plain | not) then "an entry carries a state move, import or deposed marker (\([$all[] | select(plain | not) | .address // "<no address>"] | join(", ")))"
      elif ($lbs[0].change.actions != ["create"]) or any($mons[0], $pools[0]; .change.actions | IN(["create"], ["no-op"], ["update"]) | not)
        then "the LB is not a create, or the monitor or pool is neither a create nor a plain no-op"
      elif $ip1 == "" or $ip2 == "" then "cannot read both web hosts ipv4_address from the plan no-op server entries (web-1=\($ip1) web-2=\($ip2)) - the origins are unprovable"
      elif $ip1 == $ip2 then "both web hosts share one address (\($ip1)) - the origins are unprovable"
      else
        ($pools[0].change) as $p | ($lbs[0].change) as $l | ($mons[0].change) as $m
        | ($p.after // {}) as $pa | ($l.after // {}) as $la
        | ($pa.origins | if type == "array" then . else [] end) as $o
        | [ (if ($o | length) != 2 then "the pool must hold exactly 2 origins (2 endpoints are bought, #12983), got \($o | length)"
             elif ($o | map([.name, .address]) | sort) != [["web-1", $ip1], ["web-2", $ip2]]
               then "name-to-IP binding: the origins must be web-1 at \($ip1) and web-2 at \($ip2), got \($o | map([.name, .address]) | tojson)"
             elif ($o | sort_by(.name) | map(.weight)) != [1, 0]
               then "weights are not {web-1:1, web-2:0}, got \($o | sort_by(.name) | map(.weight) | tojson) - web-2 is served only by mode=serve behind its gate chain"
             else empty end),
            (($o | map(select(.enabled | off)) | length) | select(. > 0) | "\(.) origin(s) with enabled=false - a disabled member is not a drained member"),
            (if $pa.enabled | off then "pool enabled is false" else empty end),
            ref("pool monitor"; $p; "monitor"; $mons[0]),
            (($m.after // {} | '"${_CF_LB_MON_PROJ}"') | select(. != $mon_shape) | "monitor after=\(tojson) is not the reviewed https/:443 shape"),
            (if $la.name != "app.soleur.ai" or $la.enabled != true or $la.proxied != true
               then "\($lb_a) after={name:\($la.name),enabled:\($la.enabled),proxied:\($la.proxied)} is not {name:app.soleur.ai,enabled:true,proxied:true}" else empty end),
            (if $la.session_affinity != "none" then "session_affinity is \($la.session_affinity | tojson), not none - an affinity cookie overrides weight 0 (ADR-068 b.3)" else empty end),
            ref("default_pool_ids"; $l; "default_pool_ids"; $pools[0]),
            ref("fallback_pool_id"; $l; "fallback_pool_id"; $pools[0]),
            ("country_pools", "pop_pools", "region_pools", "rules"
              | select(($la[.] // []) != [] or (($l.after_unknown // {})[.] // []) != []) | "the LB routes outside the pool (\(.))"),
            closed("monitor"; $m; []; $want.monitor + {account_id: $acct}),
            closed("pool"; $p; ["monitor", "origins"]; $want.pool + {account_id: $acct}),
            closed("load balancer"; $l; ["default_pool_ids", "fallback_pool_id"]; $want.lb + {zone_id: $zone}),
            ($o | map(stripped | del(.name, .address, .weight)) | map(select(. != {"enabled": true})) | select(length > 0)
              | "an origin carries more than its name, address, weight and enabled=true: \(tojson)"),
            unknowns("monitor"; $m; []),
            unknowns("pool"; $p; ["monitor"]),
            unknowns("load balancer"; $l; ["default_pool_ids", "fallback_pool_id"]),
            ($cfg_all as $cfg
              | config($cfg; "cloudflare_load_balancer_monitor.web"; {account_id: ["var.cf_account_id"]}),
                config($cfg; "cloudflare_load_balancer_pool.web_1"; {account_id: ["var.cf_account_id"], monitor: refs_to("cloudflare_load_balancer_monitor.web")}),
                config($cfg; "cloudflare_load_balancer.app"; {zone_id: ["var.cf_zone_id"], default_pool_ids: refs_to("cloudflare_load_balancer_pool.web_1"), fallback_pool_id: refs_to("cloudflare_load_balancer_pool.web_1")}))
          ]
        | if length > 0 then join("; ")
          else "PASS \($creates | length) create(s), name=app.soleur.ai, pool \($p.actions | join("+")) at {web-1:\($ip1),web-2:\($ip2)} drained {1,0}" end
      end' "$plan_json") || {
    echo "::error::ga-overlay gate: the plan could not be graded (jq failed). Refusing. NOTHING applied."
    return 1
  }
  if [[ "$out" != "PASS "* || "$out" == *$'\n'* ]]; then
    echo "::error::ga-overlay gate: ${out:-empty verdict}. NOTHING applied."
    return 1
  fi
  echo "cf-lb-overlay gate[ga-overlay]: ${out#PASS } - pass"
}

# ga-monitor-fix (PARENT root): exactly ONE change — update of
# cloudflare_load_balancer_monitor.web[0], and its after-state must be exactly
# {type:"http", port:80, path:"/health", expected_codes:"200"}: the rollback of the
# https/:443 probe (ADR-321 R7), after a revert PR. A create/delete/replace,
# a second member smuggled beside it, or any drift in the pinned fields → refuse.
cf_lb_gate_ga_monitor_update() {
  local plan_json="$1"
  plan_gate_assert_readable "cf_lb_gate_ga_monitor_update" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_ga_monitor_update" "$plan_json" || return 1
  local bad offenders updates m_type m_port m_path m_codes
  bad=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"update\"] or .address != \"cloudflare_load_balancer_monitor.web[0]\")) | length" "$plan_json")
  offenders=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"update\"] or .address != \"cloudflare_load_balancer_monitor.web[0]\") | .address) | join(\", \")" "$plan_json")
  updates=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions == [\"update\"] and .address == \"cloudflare_load_balancer_monitor.web[0]\")) | length" "$plan_json")
  if [[ "$bad" != "0" ]]; then
    echo "::error::ga-monitor-fix gate: $bad change(s) that are not 'update cloudflare_load_balancer_monitor.web[0]' (${offenders}) — a non-update verb or a second member beside it would launder an ungraded change. NOTHING applied."
    return 1
  fi
  if [[ "$updates" != "1" ]]; then
    echo "::error::ga-monitor-fix gate: expected exactly 1 monitor update, got $updates — a plan that grades nothing approves nothing. Refusing."
    return 1
  fi
  m_type=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_monitor.web[0]" and .change.actions == ["update"]) | .change.after.type // ""] | .[0] // ""' "$plan_json")
  m_port=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_monitor.web[0]" and .change.actions == ["update"]) | .change.after.port // 0] | .[0] // 0' "$plan_json")
  m_path=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_monitor.web[0]" and .change.actions == ["update"]) | .change.after.path // ""] | .[0] // ""' "$plan_json")
  m_codes=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_monitor.web[0]" and .change.actions == ["update"]) | .change.after.expected_codes // ""] | .[0] // ""' "$plan_json")
  if [[ "$m_type" != "http" || "$m_port" != "80" || "$m_path" != "/health" || "$m_codes" != "200" ]]; then
    echo "::error::ga-monitor-fix gate: monitor after={type:${m_type},port:${m_port},path:${m_path},expected_codes:${m_codes}} is not {type:http,port:80,path:/health,expected_codes:200} — this arm is the http/:80 rollback and grades no other shape. NOTHING applied."
    return 1
  fi
  echo "cf-lb-overlay gate[ga-monitor-fix]: monitor update pinned to {http,:80,/health,200} — pass"
}

# ga-monitor-https (PARENT root; ADR-321 R7, #10479): exactly ONE change - an update of
# cloudflare_load_balancer_monitor.web[0] - whose after-state is exactly
# {type:"https", port:443, path:"/health", expected_codes:"200", allow_insecure:false,
#  header:[{header:"Host", values:["app.soleur.ai"]}]}. The certificate is VALIDATED
# (allow_insecure=false): an unvalidated probe would report the listener healthy while
# proving nothing about the Origin CA trust R7 requires. A different shape (http, another
# port, allow_insecure true or unset, a missing or different Host), a create/delete/
# replace, or a second member beside it -> refuse. The http/:80 gate above stays the
# rollback grader: after a revert PR the code is http again and ga-monitor-fix applies it.
cf_lb_gate_ga_monitor_https() {
  local plan_json="$1"
  plan_gate_assert_readable "cf_lb_gate_ga_monitor_https" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_ga_monitor_https" "$plan_json" || return 1
  local bad offenders updates shape
  bad=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"update\"] or .address != \"cloudflare_load_balancer_monitor.web[0]\")) | length" "$plan_json")
  offenders=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions != [\"update\"] or .address != \"cloudflare_load_balancer_monitor.web[0]\") | .address) | join(\", \")" "$plan_json")
  updates=$(jq -r "${_CF_LB_CHANGES} | map(select(.change.actions == [\"update\"] and .address == \"cloudflare_load_balancer_monitor.web[0]\")) | length" "$plan_json")
  if [[ "$bad" != "0" ]]; then
    echo "::error::ga-monitor-https gate: $bad change(s) that are not 'update cloudflare_load_balancer_monitor.web[0]' (${offenders}) - a non-update verb or a second member beside it would launder an ungraded change. Refusing."
    return 1
  fi
  if [[ "$updates" != "1" ]]; then
    echo "::error::ga-monitor-https gate: expected exactly 1 monitor update, got $updates - a plan that grades nothing approves nothing. Refusing."
    return 1
  fi
  shape=$(jq -c '[.resource_changes[] | select(.address == "cloudflare_load_balancer_monitor.web[0]" and .change.actions == ["update"]) | .change.after | '"${_CF_LB_MON_PROJ}"'] | .[0]' "$plan_json")
  if [[ "$shape" != "$_CF_LB_MON_HTTPS" ]]; then
    echo "::error::ga-monitor-https gate: monitor after=${shape} is not {type:https,port:443,path:/health,expected_codes:200,allow_insecure:false,header:[Host=app.soleur.ai]} - refusing to apply an unpinned probe shape to the live pool."
    return 1
  fi
  echo "cf-lb-overlay gate[ga-monitor-https]: monitor update pinned to {https,:443,/health,200,validate-cert,Host=app.soleur.ai} - pass"
}

# ga-pool-update (PARENT root): PER-VERB allow-set over {pool web_1, LB app,
# notification policy web_lb_health} — the pool and LB admit ["update"] ONLY; the
# policy admits ["create"] or ["update"] (it is a NEW resource on first dispatch,
# and OPERATOR_APPLIED_EXCLUSIONS-listed, so this arm is its only apply path —
# refusing its create would make the arm's own -target permanently ungradable).
# Replace/delete/forget/empty-[] verbs refuse on all three (the negative filter
# already counts them as changes; the verb check gives them a named refusal).
#
# Origins are graded PRESENCE-AND-PIN, SYMMETRIC BY RESOLVED IP in both modes —
# the subset check alone passed a pool whose after-state dropped web-1, held zero
# origins, or carried a renamed web-2 member, and the name-only pins passed a
# serve plan that dropped web-1's IP entirely, a third member shadowing at a
# pinned IP, a name/IP swap, and a drain plan with web-1 under weight 1:
#   * after.origins must exist and carry >= 1 member (a zero-origin pool is an
#     outage; an absent/null list is unprovable — distinct refusal below);
#   * every member's address resolves to a declared hcloud_server.web[*]
#     ipv4_address from the plan's no-op entries (never a literal);
#   * every member stays enabled != false (via tostring — a string "false" does
#     not escape) — a disabled member is not a drained member;
#   * no duplicate origin names AND no duplicate origin addresses — a shadow
#     member at a pinned IP splits/multiplies its weight invisibly;
#   * a canonical name on the WRONG host's IP refuses (name↔IP binding — the
#     declared shape is {web-1@web1_ip, web-2@web2_ip}, so a swap cannot read as
#     its declared-shape twin);
#   * an origin NAMED web-1 must exist with enabled != false and weight > 0 —
#     without it the pool has no serving member;
#   * >= 1 origin must resolve to EACH of web-1's and web-2's plan IPs.
#
# `drain` pins EVERY origin at web-1's resolved IP to weight 1 and every origin
# at web-2's resolved IP to weight 0 — name-independent, so a renamed origin
# block cannot dodge the pin. `serve` is the web-2 serving arm: the §(c) gate
# chain ran in the job BEFORE plan, and the grader pins the declared serving
# shape — the web-1-named AND web-2-named origins at weight 1 AND every origin at
# EITHER resolved IP at weight 1 (weights compared as numbers, not strings).
# `serve` grades the pool whether the plan carries it as an `update` (the 0-to-1
# flip) or as a `no-op` (live is already {web-1:1, web-2:1} since the 2026-11-08
# serve flip, #12363): the public wrapper `cf_lb_gate_ga_pool_update` normalises
# a provably-plain no-op pool entry into an update in a temp copy, then hands it
# to the unchanged grader `_cf_lb_gate_ga_pool_update_graded`, so every origins,
# enabled, monitor, resolved-IP and weight pin grades the no-op exactly as it
# grades a 0-to-1 update. `serve` never skips the pool: a plan with no pool entry
# (or several) is refused, because the pool-less remnant branch below is
# drain-only.
#
# REMNANT-ONLY plans: a graded set with NO pool.web_1 update is admitted iff the
# per-verb allow-set + the attribute pins below pass on whichever entries exist —
# a partial-apply re-dispatch emitting {policy:create} alone must not wedge into
# the ungraded manual apply. The origins pins skip (no pool after-state exists);
# a clear message marks the degraded grade.
#
# Resource after-state pins refuse only EXPLICIT bad values (absent/unknown keys
# are OK, except on an LB update, the pool's monitor and the pool attributes of
# _CF_LB_GA_WANT, below): lb.app enabled==false / session_affinity!="none" (ADR-068 correction
# (b.3): an affinity cookie overrides weight 0) / default_pool_ids present-empty
# or carrying any id != the plan-resolved web_1 pool id / fallback_pool_id
# present-and-!= that same id (a literal foreign pool id is a repoint the address
# allow-set cannot see — unresolvable + values present fails closed); pool
# enabled==false / monitor==null-when-present (unbinding the monitor re-blinds
# the signal the monitor-fix arm repairs); policy enabled==false, and on
# ["create"] OR ["update"] a present alert_type must be
# load_balancing_health_alert.
_cf_lb_gate_ga_pool_update_graded() {
  local plan_json="$1" mode="${2:-drain}"
  plan_gate_assert_readable "cf_lb_gate_ga_pool_update" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_ga_pool_update" "$plan_json" || return 1
  if [[ "$mode" != "drain" && "$mode" != "serve" ]]; then
    echo "::error::ga-pool-update gate: mode must be drain|serve, got '${mode}'. Refusing."
    return 1
  fi
  local bad offenders updates pool_updates web1_ip web2_ip
  local origins_n bad_origins disabled_n dup_names dup_addrs misbound w1_ok w1ip_n w2ip_n
  # A change grades clean iff it is an update on the pool or the LB, or a
  # create/update on the notification policy. Anything else — a replace
  # (["delete","create"]), a delete, forget/import, an empty-[] verb list the
  # negative filter already counts as a change, or an out-of-set address — refuses.
  bad=$(jq -r "${_CF_LB_CHANGES} | map(select(
      (.address == \"cloudflare_load_balancer_pool.web_1[0]\" and .change.actions != [\"update\"])
      or (.address == \"cloudflare_load_balancer.app[0]\" and .change.actions != [\"update\"])
      or (.address == \"cloudflare_notification_policy.web_lb_health[0]\" and .change.actions != [\"create\"] and .change.actions != [\"update\"])
      or (.address | IN(\"cloudflare_load_balancer_pool.web_1[0]\",\"cloudflare_load_balancer.app[0]\",\"cloudflare_notification_policy.web_lb_health[0]\") | not)
    )) | length" "$plan_json")
  offenders=$(jq -r "${_CF_LB_CHANGES} | map(select(
      (.address == \"cloudflare_load_balancer_pool.web_1[0]\" and .change.actions != [\"update\"])
      or (.address == \"cloudflare_load_balancer.app[0]\" and .change.actions != [\"update\"])
      or (.address == \"cloudflare_notification_policy.web_lb_health[0]\" and .change.actions != [\"create\"] and .change.actions != [\"update\"])
      or (.address | IN(\"cloudflare_load_balancer_pool.web_1[0]\",\"cloudflare_load_balancer.app[0]\",\"cloudflare_notification_policy.web_lb_health[0]\") | not)
    ) | .address + \"(\" + (.change.actions | join(\"+\")) + \")\") | join(\", \")" "$plan_json")
  updates=$(jq -r "${_CF_LB_CHANGES} | length" "$plan_json")
  pool_updates=$(jq -r "${_CF_LB_CHANGES} | map(select(.address == \"cloudflare_load_balancer_pool.web_1[0]\" and .change.actions == [\"update\"])) | length" "$plan_json")
  web1_ip=$(jq -r '[.resource_changes[] | select(.address == "hcloud_server.web[\"web-1\"]") | .change.after.ipv4_address // empty] | .[0] // ""' "$plan_json")
  web2_ip=$(jq -r '[.resource_changes[] | select(.address == "hcloud_server.web[\"web-2\"]") | .change.after.ipv4_address // empty] | .[0] // ""' "$plan_json")
  if [[ "$bad" != "0" ]]; then
    echo "::error::ga-pool-update gate: $bad change(s) outside the per-verb allow-set {pool.web_1: update, lb.app: update, notification_policy.web_lb_health: create|update} (${offenders}). NOTHING applied."
    return 1
  fi
  if [[ "$updates" == "0" ]]; then
    echo "::error::ga-pool-update gate: empty change set — a plan that grades nothing approves nothing. Refusing."
    return 1
  fi
  if [[ "$pool_updates" == "0" ]]; then
    # REMNANT-ONLY plans (partial-apply re-dispatch): a graded set carrying no
    # pool.web_1 update is NOT refused outright — the per-verb allow-set already
    # bounded every change, and the LB/policy attribute pins below still grade
    # whichever entries exist, so a {policy:create}-only plan is admissible while
    # a {lb.app update enabled:false}-only plan still refuses. The origins pins
    # are skipped only because there is no pool after-state to grade them
    # against; the repair path stays graded, never the ungraded manual apply.
    echo "cf-lb-overlay gate[ga-pool-update:${mode}]: no cloudflare_load_balancer_pool.web_1[0] change — grading the remaining change(s) only (LB/policy attribute pins still apply)"
  else
    # ORIGINS grading — presence-and-pin, SYMMETRIC BY RESOLVED IP in both modes:
    # the name pins below declare the planned shape {web-1@ip1, web-2@ip2}; the
    # IP pins bind the traffic reality a rename cannot dodge (a serve plan that
    # drops web-1's IP entirely, a third member shadowing at a pinned IP, a
    # name/IP swap, or a drain plan with web-1 under 1 all read as their
    # declared-shape twins under name-only grading — every one refused here).
    if [[ -z "$web1_ip" || -z "$web2_ip" ]]; then
      echo "::error::ga-pool-update gate: cannot resolve both web hosts' ipv4_address from the plan's no-op entries (web-1='${web1_ip}' web-2='${web2_ip}') — the origins set is unprovable. Refusing."
      return 1
    fi
    origins_n=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]?] | length' "$plan_json")
    if [[ "$origins_n" == "0" ]]; then
      echo "::error::ga-pool-update gate: no origins in pool after-state — a pool with zero origins serves nothing, and an absent/null origins list is unprovable. NOTHING applied."
      return 1
    fi
    bad_origins=$(jq -r --arg ip1 "$web1_ip" --arg ip2 "$web2_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | (.address // "")] | map(select(. != $ip1 and . != $ip2)) | length' "$plan_json")
    # enabled via tostring — a STRING "false" must not sail past a boolean-typed
    # comparison (uniform with the pool/LB/policy coercion below).
    disabled_n=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select((.enabled | if . == null then true else . end | tostring) == "false")] | length' "$plan_json")
    dup_names=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | (.name // "")] | group_by(.) | map(select(length > 1)) | length' "$plan_json")
    # A shadow member at a pinned address hides just as well as a shadow name —
    # {web-1@ip1, extra@ip1} splits weight off the declared member invisibly.
    dup_addrs=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | (.address // "")] | group_by(.) | map(select(length > 1)) | length' "$plan_json")
    # Name↔IP binding: a canonical name parked on the OTHER host's IP is the
    # name/IP swap — the declared shape is {web-1@web1_ip, web-2@web2_ip}.
    misbound=$(jq -r --arg ip1 "$web1_ip" --arg ip2 "$web2_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select((.name == "web-1" and .address != $ip1) or (.name == "web-2" and .address != $ip2))] | length' "$plan_json")
    w1_ok=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.name == "web-1" and ((.enabled | if . == null then true else . end | tostring) != "false") and ((.weight // 0) > 0))] | length' "$plan_json")
    w1ip_n=$(jq -r --arg ip1 "$web1_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.address == $ip1)] | length' "$plan_json")
    w2ip_n=$(jq -r --arg ip2 "$web2_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.address == $ip2)] | length' "$plan_json")
    if [[ "$bad_origins" != "0" ]]; then
      echo "::error::ga-pool-update gate: $bad_origins pool origin(s) outside the plan-resolved set {web-1:${web1_ip},web-2:${web2_ip}} — a repointed origin would send app.soleur.ai traffic elsewhere. NOTHING applied."
      return 1
    fi
    if [[ "$disabled_n" != "0" ]]; then
      echo "::error::ga-pool-update gate: $disabled_n origin(s) with enabled=false — a disabled member is not a drained member (drain = weight 0 + health-checked); it blinds the per-origin health signal this PR exists to repair. NOTHING applied."
      return 1
    fi
    if [[ "$dup_names" != "0" ]]; then
      echo "::error::ga-pool-update gate: duplicate origin name(s) in the pool after-state — a second name==\"web-2\" entry at weight 1 would hide behind the pinned drained entry. NOTHING applied."
      return 1
    fi
    if [[ "$dup_addrs" != "0" ]]; then
      echo "::error::ga-pool-update gate: duplicate origin address(es) in the pool after-state — a shadow member at a pinned IP splits or multiplies its weight invisibly (the address dup pin is symmetric with the name dup pin). NOTHING applied."
      return 1
    fi
    if [[ "$misbound" != "0" ]]; then
      echo "::error::ga-pool-update gate: $misbound origin(s) carry a canonical name on the WRONG plan IP (web-1 must resolve ${web1_ip}, web-2 must resolve ${web2_ip}) — a name/IP swap would serve web-2's host under web-1's name. NOTHING applied."
      return 1
    fi
    if [[ "$w1_ok" == "0" ]]; then
      echo "::error::ga-pool-update gate: no origin named web-1 with enabled!=false and weight>0 in the after-state — without it the pool has no serving member (an all-zero pool is an outage). NOTHING applied."
      return 1
    fi
    if [[ "$w1ip_n" == "0" ]]; then
      echo "::error::ga-pool-update gate: no origin resolves to web-1's plan IP (${web1_ip}) — a pool whose after-state dropped web-1's address entirely reads as its declared-shape twin under name-only grading. NOTHING applied."
      return 1
    fi
    if [[ "$w2ip_n" == "0" ]]; then
      echo "::error::ga-pool-update gate: no origin resolves to web-2's plan IP (${web2_ip}) — the drained member (drain mode) / flip target (serve mode) is absent from the after-state. NOTHING applied."
      return 1
    fi
    # Per-IP weight pins, weight compared as a NUMBER (a string "1"/"0" is not
    # the declared shape — the bash != "1" comparison it escaped is gone).
    if [[ "$mode" == "drain" ]]; then
      local w1ip_bad w2_bad
      w1ip_bad=$(jq -r --arg ip1 "$web1_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.address == $ip1 and ((.weight | type) != "number" or .weight != 1))] | length' "$plan_json")
      w2_bad=$(jq -r --arg ip2 "$web2_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.address == $ip2 and ((.weight // -1) != 0))] | length' "$plan_json")
      if [[ "$w1ip_bad" != "0" ]]; then
        echo "::error::ga-pool-update gate[drain]: $w1ip_bad origin(s) at web-1's resolved IP (${web1_ip}) carry weight != 1 — the drained shape is {web-1:1, web-2:0}; a partial web-1 weight splits traffic invisibly. NOTHING applied."
        return 1
      fi
      if [[ "$w2_bad" != "0" ]]; then
        echo "::error::ga-pool-update gate[drain]: $w2_bad origin(s) at web-2's resolved IP (${web2_ip}) carry weight != 0 — the pin binds by resolved IP, not name (a renamed origin cannot dodge it), and the 0→1 flip rides mode=serve behind the §(c) gate chain, never the drain arm. NOTHING applied."
        return 1
      fi
    else
      local w1_w w2named_w w1ip_bad w2ip_bad
      w1_w=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.name == "web-1") | .weight // -1] | .[0] // -1' "$plan_json")
      w2named_w=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.name == "web-2") | .weight // -1] | .[0] // -1' "$plan_json")
      w1ip_bad=$(jq -r --arg ip1 "$web1_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.address == $ip1 and ((.weight | type) != "number" or .weight != 1))] | length' "$plan_json")
      w2ip_bad=$(jq -r --arg ip2 "$web2_ip" '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after.origins[]? | select(.address == $ip2 and ((.weight | type) != "number" or .weight != 1))] | length' "$plan_json")
      if [[ "$w1_w" != "1" ]]; then
        echo "::error::ga-pool-update gate[serve]: the web-1-named origin weight is '${w1_w}', not 1 — the declared post-flip shape is {web-1:1, web-2:1}. NOTHING applied."
        return 1
      fi
      if [[ "$w2named_w" != "1" ]]; then
        echo "::error::ga-pool-update gate[serve]: the web-2-named origin weight is '${w2named_w}', not 1 — the 0→1 flip is the only act this arm exists to apply. NOTHING applied."
        return 1
      fi
      if [[ "$w1ip_bad" != "0" ]]; then
        echo "::error::ga-pool-update gate[serve]: $w1ip_bad origin(s) at web-1's resolved IP (${web1_ip}) carry weight != 1 — the pin binds by resolved IP, not name; a third member at web-1's IP or a partial weight cannot hide behind the named pins. NOTHING applied."
        return 1
      fi
      if [[ "$w2ip_bad" != "0" ]]; then
        echo "::error::ga-pool-update gate[serve]: $w2ip_bad origin(s) at web-2's resolved IP (${web2_ip}) carry weight != 1 — the pin binds by resolved IP, not name, exactly like the drain pin. NOTHING applied."
        return 1
      fi
    fi
  fi
  # Attribute pins — refuse only on EXPLICIT bad values (absent/unknown keys OK, with the exceptions named above).
  # lb.app's after is graded from whichever plan entry carries it (update OR
  # converged no-op): a drifted LB shape fails the arm even when the plan does not
  # touch the LB.
  local lb_enabled lb_affinity lb_pools pool_id lb_pools_foreign lb_fallback pool_enabled pool_monitor pol_enabled pol_alert
  lb_enabled=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer.app[0]") | (.change.after | if has("enabled") then (.enabled | tostring) else "absent" end)] | .[0] // "absent"' "$plan_json")
  if [[ "$lb_enabled" == "false" ]]; then
    echo "::error::ga-pool-update gate: cloudflare_load_balancer.app[0] after.enabled=false — a disabled LB falls back to the bare A record and strands this update. NOTHING applied."
    return 1
  fi
  lb_affinity=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer.app[0]") | .change.after.session_affinity // "absent"] | .[0] // "absent"' "$plan_json")
  if [[ "$lb_affinity" != "absent" && "$lb_affinity" != "none" ]]; then
    echo "::error::ga-pool-update gate: cloudflare_load_balancer.app[0] session_affinity='${lb_affinity}', not \"none\" — ADR-068 correction (b.3): an affinity cookie overrides weight 0 and would route users to the drained host. NOTHING applied."
    return 1
  fi
  # Pool-identity pin (the repoint bound): the LB's pool references are UUIDs —
  # a literal FOREIGN pool id passes every shape check above while repointing
  # app.soleur.ai at a pool this arm never graded. The web_1 pool's own id is
  # read off the pool's change entry (before.id first — it always names the
  # existing pool; after.id as fallback). Present-empty stays refused; absent is
  # allowed; present-with-values pins EVERY element, and an unresolvable pool id
  # with values present fails closed.
  pool_id=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]") | (.change.before.id // .change.after.id // "")] | map(select(. != "")) | .[0] // ""' "$plan_json")
  lb_pools=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer.app[0]") | (.change.after.default_pool_ids // "absent") | if type == "array" then (length | tostring) else "absent" end] | .[0] // "absent"' "$plan_json")
  if [[ "$lb_pools" == "0" ]]; then
    echo "::error::ga-pool-update gate: cloudflare_load_balancer.app[0] default_pool_ids is present-and-empty — an LB with no default pool serves nothing. NOTHING applied."
    return 1
  fi
  if [[ "$lb_pools" != "absent" && "$lb_pools" != "0" ]]; then
    if [[ -z "$pool_id" ]]; then
      echo "::error::ga-pool-update gate: cloudflare_load_balancer.app[0] default_pool_ids carries ${lb_pools} id(s) but the web_1 pool id cannot be resolved from the plan's own entries — an unprovable pool identity fails closed. NOTHING applied."
      return 1
    fi
    lb_pools_foreign=$(jq -r --arg pid "$pool_id" '[.resource_changes[] | select(.address == "cloudflare_load_balancer.app[0]") | (.change.after.default_pool_ids // [])] | .[0] | map(select(. != $pid)) | length' "$plan_json")
    if [[ "$lb_pools_foreign" != "0" ]]; then
      echo "::error::ga-pool-update gate: cloudflare_load_balancer.app[0] default_pool_ids carries ${lb_pools_foreign} id(s) != the plan-resolved web_1 pool (${pool_id}) — a literal foreign pool id repoints app.soleur.ai past every shape pin. NOTHING applied."
      return 1
    fi
  fi
  # fallback_pool_id: the same pin — when present it must BE the resolved web_1
  # pool id (absent allowed; present-empty/absent-id/foreign all refuse).
  lb_fallback=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer.app[0]") | (.change.after | if has("fallback_pool_id") then (.fallback_pool_id // "null") else "absent" end)] | .[0] // "absent"' "$plan_json")
  if [[ "$lb_fallback" != "absent" && ( "$lb_fallback" == "null" || -z "$pool_id" || "$lb_fallback" != "$pool_id" ) ]]; then
    echo "::error::ga-pool-update gate: cloudflare_load_balancer.app[0] fallback_pool_id='${lb_fallback}' does not equal the plan-resolved web_1 pool id ('${pool_id:-unresolvable}') — the degrade path must fall back to web-1's pool, not a foreign or empty id. NOTHING applied."
    return 1
  fi
  # An LB UPDATE writes the whole LB, so it must leave the reviewed routing and nothing the repoint pins above cannot see
  # (CTO D3, #12983). A no-op LB keeps only those pins: refusing drift there would wedge the drain.
  local lb_upd_bad
  lb_upd_bad=$(jq -r --arg pid "$pool_id" '[.resource_changes[] | select(.address == "cloudflare_load_balancer.app[0]" and .change.actions == ["update"])
    | (.change.after // {}) as $a | (.change.after_unknown // {}) as $u
    | (if $a.name != "app.soleur.ai" then "name" else empty end),
      (if $a.enabled != true then "enabled" else empty end),
      (if $a.proxied != true then "proxied" else empty end),
      (if $a.session_affinity != "none" then "session_affinity" else empty end),
      (if $a.steering_policy != "off" then "steering_policy" else empty end),
      (if $pid == "" or $a.default_pool_ids != [$pid] then "default_pool_ids" else empty end),
      (if $pid == "" or $a.fallback_pool_id != $pid then "fallback_pool_id" else empty end),
      (("country_pools", "pop_pools", "region_pools", "rules") | select(($a[.] // []) != [] or ($u[.] // []) != []))
    ] | join(", ")' "$plan_json") || lb_upd_bad="ungradable"
  if [[ -n "$lb_upd_bad" ]]; then
    echo "::error::ga-pool-update gate: the cloudflare_load_balancer.app[0] update does not leave the reviewed shape (${lb_upd_bad}). NOTHING applied."
    return 1
  fi
  pool_enabled=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | (.change.after | if has("enabled") then (.enabled | tostring) else "absent" end)] | .[0] // "absent"' "$plan_json")
  if [[ "$pool_enabled" == "false" ]]; then
    echo "::error::ga-pool-update gate: pool after.enabled=false — a disabled pool serves nothing. NOTHING applied."
    return 1
  fi
  pool_monitor=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change.after | if has("monitor") then (.monitor // "null") else "absent" end] | .[0] // "absent"' "$plan_json")
  if [[ "$pool_monitor" == "null" ]]; then
    echo "::error::ga-pool-update gate: pool after.monitor=null — unbinding the monitor re-blinds the very health signal the monitor-fix arm repairs. NOTHING applied."
    return 1
  fi
  # A bound monitor must be THE monitor of this plan, and never one only known after the write (CTO D3).
  local pool_monitor_bad
  pool_monitor_bad=$(jq -r '([.resource_changes[] | select(.address == "cloudflare_load_balancer_monitor.web[0]") | (.change.before.id // .change.after.id // "")] | .[0] // "") as $mid
    | [.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change
       | if (.after_unknown // {}).monitor == true then "unknown"
         elif (.after | has("monitor")) and ($mid == "" or .after.monitor != $mid) then "\(.after.monitor | tojson), the plan resolves \($mid | tojson)"
         else empty end] | .[0] // ""' "$plan_json") || pool_monitor_bad="ungradable"
  if [[ -n "$pool_monitor_bad" ]]; then
    echo "::error::ga-pool-update gate: pool after.monitor is not this plan's monitor (${pool_monitor_bad}). NOTHING applied."
    return 1
  fi
  # A pool UPDATE writes the whole pool. Its after-state is the configuration's (every attribute graded here is set in
  # cloudflare-lb.tf or is not computed), so a present value that differs from the reviewed one, an unknown one, or an
  # attribute the reviewed shape does not have is refused. An absent key stays OK.
  local pool_attr_bad
  pool_attr_bad=$(jq -r --argjson want "$_CF_LB_GA_WANT" --arg acct "$_CF_LB_ACCOUNT_ID" '($want.pool + {account_id: $acct}) as $w
    | [.resource_changes[] | select(.address == "cloudflare_load_balancer_pool.web_1[0]" and .change.actions == ["update"]) | .change
       | ((.after // {}) | to_entries[] | select(.value != null and .value != "" and .value != [])
          | select(.key | IN("id", "created_on", "modified_on", "description", "monitor", "origins", "enabled") | not)
          | select(.value != $w[.key]) | .key),
         ((.after.origins // [])[] | to_entries[] | select(.value != null and .value != "" and .value != [])
          | select(.key | IN("name", "address", "weight", "enabled") | not) | "origins.\(.key)"),
         ((.after_unknown // {}) | paths(. == true) | select(.[0] | IN("id", "created_on", "modified_on", "monitor") | not) | map(tostring) | join(".") | "unknown \(.)")]
    | unique | join(", ")' "$plan_json") || pool_attr_bad="ungradable"
  if [[ -n "$pool_attr_bad" ]]; then
    echo "::error::ga-pool-update gate: the pool update does not leave the reviewed shape (${pool_attr_bad}). NOTHING applied."
    return 1
  fi
  pol_enabled=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_notification_policy.web_lb_health[0]" and (.change.actions == ["create"] or .change.actions == ["update"])) | (.change.after | if has("enabled") then (.enabled | tostring) else "absent" end)] | .[0] // "absent"' "$plan_json")
  if [[ "$pol_enabled" == "false" ]]; then
    echo "::error::ga-pool-update gate: notification policy after.enabled=false — a disabled health alert re-creates the silent origin-down incident class this resource exists to page on. NOTHING applied."
    return 1
  fi
  # alert_type pins on BOTH verbs: if CF treats alert_type as ForceNew an update
  # carrying one can never arrive — the pin costs nothing and the grader does not
  # rely on uncited provider mutability.
  pol_alert=$(jq -r '[.resource_changes[] | select(.address == "cloudflare_notification_policy.web_lb_health[0]" and (.change.actions == ["create"] or .change.actions == ["update"])) | .change.after.alert_type // "absent"] | .[0] // "absent"' "$plan_json")
  if [[ "$pol_alert" != "absent" && "$pol_alert" != "load_balancing_health_alert" ]]; then
    echo "::error::ga-pool-update gate: policy create/update carries alert_type='${pol_alert}', not load_balancing_health_alert — a wrong-type policy would page on nothing this arm is about. NOTHING applied."
    return 1
  fi
  local suffix=""
  [[ "$mode" == "drain" ]] && suffix=", web-2 weight=0"
  if [[ "$pool_updates" == "0" ]]; then
    echo "cf-lb-overlay gate[ga-pool-update:${mode}]: $updates remnant change(s) within the pool/LB/policy set, no pool change — LB/policy attribute pins applied — pass"
  else
    echo "cf-lb-overlay gate[ga-pool-update:${mode}]: $updates change(s) within the pool/LB/policy set, origins ⊆ {web-1:${web1_ip},web-2:${web2_ip}}${suffix} — pass"
  fi
}


# Public entry point (the only function cf-lb-overlay.yml calls). A thin wrapper so
# the pool selectors inside the graded function stay byte-identical:
#   drain  -> the graded function, untouched (a no-op-only pool is the existing
#             "empty change set" refusal; a policy-only remnant keeps its path);
#   serve  -> ONE read of the RAW .resource_changes[] (the graded function's
#             _CF_LB_CHANGES drops no-ops and reads, so it cannot see a no-op or
#             read pool at all) yields a verdict token, and a `case` whose DEFAULT
#             arm refuses dispatches on it:
#               absent | ambiguous (0 or >1 pool entries) -> refuse;
#               update                                    -> the graded function, original file;
#               plain-noop (exact address, no previous_address / deposed / importing)
#                                                         -> normalise in a copy, grade, remove;
#               unplain-noop | anything else (replace, read, forget, unknown) -> refuse.
# The normalised copy holds the plan's resource_changes only (the graded function
# reads nothing else): the same content as the plan JSON already on the runner. It is
# written beside the plan file (no mktemp: a sourced lib must not own the caller's
# EXIT trap, and the census of trap-less tempfile owners only ratchets down) under
# umask 077, opened O_EXCL so an existing path or symlink is refused atomically, and
# removed on every normal return path (a SIGKILL or a cancelled run mid-grade leaves
# one file on an ephemeral runner).
# rc is returned explicitly: the call site runs under set -e, and errexit is
# suppressed inside a function called in an || list.
cf_lb_gate_ga_pool_update() {
  local plan_json="$1" mode="${2:-drain}"
  plan_gate_assert_readable "cf_lb_gate_ga_pool_update" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_ga_pool_update" "$plan_json" || return 1
  if [[ "$mode" != "drain" && "$mode" != "serve" ]]; then
    echo "::error::ga-pool-update gate: mode must be drain|serve, got '${mode}'. Refusing."
    return 1
  fi
  if [[ "$mode" == "drain" ]]; then
    _cf_lb_gate_ga_pool_update_graded "$plan_json" "$mode"
    return $?
  fi
  local verdict tmp rc=0
  verdict=$(jq -r '
    [.resource_changes[] | select((.address // "") | contains("cloudflare_load_balancer_pool.web_1"))] as $p
    | if ($p | length) == 0 then "absent"
      elif ($p | length) > 1 then "ambiguous"
      elif $p[0].change.actions == ["update"] then "update"
      elif $p[0].change.actions == ["no-op"] then
        (if $p[0].address == "cloudflare_load_balancer_pool.web_1[0]"
            and ($p[0] | has("previous_address") | not)
            and ($p[0] | has("deposed") | not)
            and ($p[0].change | has("importing") | not)
         then "plain-noop" else "unplain-noop" end)
      else "other" end' "$plan_json") || return 1
  case "$verdict" in
    update)
      _cf_lb_gate_ga_pool_update_graded "$plan_json" "$mode"
      return $?
      ;;
    plain-noop)
      # A path beside the plan, opened O_EXCL (dd conv=excl): an existing path or a symlink planted at the name,
      # even one planted after a check, fails the write instead of being followed or truncated. No redirect and no
      # mktemp: a sourced lib must not own the caller's EXIT trap, and the census of trap-less tempfile owners only
      # ratchets down.
      tmp="${plan_json}.serve-norm.$$"
      ( set -o pipefail; umask 077; jq '{resource_changes: [.resource_changes[] | if .address == "cloudflare_load_balancer_pool.web_1[0]" then (.change.actions = ["update"]) else . end]}' "$plan_json" | dd of="$tmp" conv=excl status=none ) || {
        echo "::error::ga-pool-update gate[serve]: cannot write the normalised plan copy (${tmp} already exists, or the plan directory is not writable). NOTHING applied."
        return 1
      }
      _cf_lb_gate_ga_pool_update_graded "$tmp" "$mode" || rc=$?
      rm -f "$tmp"
      if [[ "$rc" -eq 0 ]]; then
        echo "cf-lb-overlay gate[ga-pool-update:serve]: pool already {web-1:1, web-2:1} (no-op against live, graded as the equivalent update)"
      fi
      return "$rc"
      ;;
    absent | ambiguous)
      echo "::error::ga-pool-update gate[serve]: pool absent from, or ambiguous in, the plan (cloudflare_load_balancer_pool.web_1[0]: ${verdict}, exactly 1 entry required) — serve grades the pool and a plan that carries none (or several) approves nothing about it. NOTHING applied."
      return 1
      ;;
    unplain-noop)
      echo "::error::ga-pool-update gate[serve]: the pool no-op entry carries a state move, import or deposed marker (or a non-exact address) — only a plain no-op against live is normalised. NOTHING applied."
      return 1
      ;;
    *)
      echo "::error::ga-pool-update gate[serve]: the pool entry is neither an update nor a plain no-op (verdict '${verdict:-none}') — a replace, read, forget or unknown verb has never been graded by this arm. NOTHING applied."
      return 1
      ;;
  esac
}

# cf_lb_gate_web1_replacement_transition <plan_json> <transition_phase> <evidence_json> [prior_bundles_json]
# Opt-in Cloudflare Load Balancer transition gate for immutable web-1 replacement
# (Ref #14081, Phase 3.4). Leaves all existing cf-lb-overlay-gate functions untouched.
# Calls plan_gate_assert_readable + plan_gate_assert_classifiable, and strictly grades
# ONLY Q3, LB_REPOINT, and RESTORE pool-only updates against fresh B1/B3/B4 evidence.
cf_lb_gate_web1_replacement_transition() {
  case "$-" in *x*) echo "::error::cf-lb-web1-transition gate: xtrace enabled — refusing to run under set -x" >&2; return 78 ;; esac
  local plan_json="${1:-}" transition_phase="${2:-}" evidence_json="${3:-}" prior_bundles_json="${4:-}"
  local w1='web-1' out="" rc=0

  plan_gate_assert_readable "cf_lb_gate_web1_replacement_transition" "$plan_json" || return 1
  plan_gate_assert_classifiable "cf_lb_gate_web1_replacement_transition" "$plan_json" || return 1

  case "$transition_phase" in
    Q3 | LB_REPOINT | RESTORE) ;;
    *)
      echo "::error::cf-lb-web1-transition gate: unsupported transition_phase '${transition_phase}' (allowed: Q3, LB_REPOINT, RESTORE). NOTHING applied." >&2
      return 1
      ;;
  esac

  if [[ -z "$evidence_json" || ! -f "$evidence_json" || ! -r "$evidence_json" ]]; then
    echo "::error::cf-lb-web1-transition gate[${transition_phase}]: evidence JSON '${evidence_json}' missing or unreadable. NOTHING applied." >&2
    return 1
  fi
  if [[ -n "$prior_bundles_json" && ( ! -f "$prior_bundles_json" || ! -r "$prior_bundles_json" ) ]]; then
    echo "::error::cf-lb-web1-transition gate[${transition_phase}]: prior_bundles JSON '${prior_bundles_json}' missing or unreadable. NOTHING applied." >&2
    return 1
  fi

  out=$(python3 -I - "$plan_json" "$transition_phase" "$evidence_json" "$w1" "$prior_bundles_json" <<'PY'
import datetime, ipaddress, json, re, sys

plan_path, phase, ev_path, w1, prior_path = sys.argv[1:6]

def abort(msg):
    print("FAIL " + msg)
    sys.exit(0)

def no_dup_pairs(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise ValueError(f"duplicate JSON key {k!r}")
        d[k] = v
    return d

def reject_const(c):
    raise ValueError(f"non-finite JSON constant {c!r}")

def load_single_obj(path, label):
    try:
        raw_bytes = open(path, "rb").read()
    except OSError as exc:
        abort(f"cannot read {label} {path}: {exc}")
    if raw_bytes.startswith(b"\xef\xbb\xbf"):
        abort(f"UTF-8 BOM rejected in {label}")
    try:
        raw = raw_bytes.decode("utf-8", errors="strict")
    except UnicodeDecodeError as exc:
        abort(f"invalid UTF-8 in {label}: {exc}")
    s = raw.strip()
    if not s:
        abort(f"{label} is empty")
    dec = json.JSONDecoder(object_pairs_hook=no_dup_pairs, parse_constant=reject_const)
    try:
        obj, end = dec.raw_decode(s)
    except (json.JSONDecodeError, ValueError) as exc:
        abort(f"invalid JSON in {label}: {exc}")
    if s[end:].strip():
        abort(f"trailing data after JSON document in {label}")
    if not isinstance(obj, dict):
        abort(f"{label} top-level must be a JSON object")
    return obj

ISO_UTC_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|\+00:00)\Z")
HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")

def parse_iso_utc(val, field):
    if type(val) is not str or not ISO_UTC_RE.fullmatch(val):
        abort(f"stale/invalid {field}: must be strict ISO-8601 UTC timestamp")
    norm = val[:-1] + "+00:00" if val.endswith("Z") else val
    try:
        dt = datetime.datetime.fromisoformat(norm)
    except ValueError:
        abort(f"stale/invalid {field}: invalid calendar timestamp")
    if dt.tzinfo is None:
        abort(f"stale/invalid {field}: missing UTC timezone")
    return dt.astimezone(datetime.timezone.utc)

def valid_ipv4(val):
    if type(val) is not str or not val:
        return False
    try:
        ipaddress.IPv4Address(val)
        return True
    except ValueError:
        return False

def is_num_eq(val, target):
    return type(val) in (int, float) and type(val) is not bool and val == target

def has_true_leaf(obj):
    if obj is True:
        return True
    if isinstance(obj, dict):
        return any(has_true_leaf(v) for v in obj.values())
    if isinstance(obj, list):
        return any(has_true_leaf(v) for v in obj)
    return False

plan = load_single_obj(plan_path, "plan")
ev = load_single_obj(ev_path, "evidence")

# --- Evidence freshness & boundary contract ---
if type(ev.get("bundle_id")) is not str or not ev["bundle_id"].strip():
    abort("evidence missing non-empty bundle_id")
if type(ev.get("bundle_sha256")) is not str or not HEX64_RE.fullmatch(ev["bundle_sha256"]):
    abort("evidence bundle_sha256 must be 64 lowercase hex chars")

prior_ids = set()
prior_shas = set()

def collect_prior_refs(src_obj, label, require_any):
    found = False
    if "prior_bundle_ids" in src_obj:
        found = True
        pids = src_obj["prior_bundle_ids"]
        if not isinstance(pids, list) or not all(type(x) is str and bool(x.strip()) for x in pids):
            abort(f"{label}.prior_bundle_ids must be a list of non-empty strings")
        prior_ids.update(pids)
    if "prior_bundle_sha256s" in src_obj:
        found = True
        pshas = src_obj["prior_bundle_sha256s"]
        if not isinstance(pshas, list) or not all(type(x) is str and bool(HEX64_RE.fullmatch(x)) for x in pshas):
            abort(f"{label}.prior_bundle_sha256s must be a list of 64 lowercase hex strings")
        prior_shas.update(pshas)
    if require_any:
        if "bundle_id" in src_obj:
            found = True
            bid = src_obj["bundle_id"]
            if type(bid) is not str or not bid.strip():
                abort(f"{label}.bundle_id must be a non-empty string")
            prior_ids.add(bid)
        if "bundle_sha256" in src_obj:
            found = True
            bsha = src_obj["bundle_sha256"]
            if type(bsha) is not str or not HEX64_RE.fullmatch(bsha):
                abort(f"{label}.bundle_sha256 must be 64 lowercase hex chars")
            prior_shas.add(bsha)
        if not found:
            abort(f"{label} must carry prior_bundle_ids, prior_bundle_sha256s, bundle_id, or bundle_sha256")

collect_prior_refs(ev, "evidence", False)
if prior_path:
    prior_obj = load_single_obj(prior_path, "prior_bundles")
    collect_prior_refs(prior_obj, "prior_bundles", True)

if ev["bundle_id"] in prior_ids:
    abort("evidence bundle_id reuses a prior bundle_id (boundary non-reuse)")
if ev["bundle_sha256"] in prior_shas:
    abort("evidence bundle_sha256 reuses a prior bundle_sha256 (boundary non-reuse)")

if "stale" in ev:
    if type(ev["stale"]) is not bool:
        abort("evidence.stale must be boolean")
    if ev["stale"] is True:
        abort("evidence is stale (stale=true)")

collected_at = parse_iso_utc(ev.get("collected_at"), "collected_at")
valid_until = parse_iso_utc(ev.get("valid_until"), "valid_until")
if collected_at >= valid_until:
    abort("evidence is stale: collected_at must be strictly before valid_until")
if (valid_until - collected_at) > datetime.timedelta(hours=24):
    abort("evidence is stale: TTL exceeds 24h maximum")
now_dt = datetime.datetime.now(datetime.timezone.utc)
if collected_at > now_dt + datetime.timedelta(minutes=5):
    abort("evidence is stale: collected_at is in the future")
if now_dt >= valid_until:
    abort("evidence is stale: valid_until has expired")

want_boundary = {"Q3": "B1", "LB_REPOINT": "B3", "RESTORE": "B4"}[phase]
if ev.get("boundary") != want_boundary:
    abort(f"evidence boundary={ev.get('boundary')!r} != required {want_boundary!r} for {phase}")
if ev.get("sole_target") != phase:
    abort(f"evidence sole_target={ev.get('sole_target')!r} != required {phase!r} (boundary non-reuse)")
if "lb_disabled" in ev and ev["lb_disabled"] is not False:
    abort("evidence lb_disabled must be boolean false")

if phase == "Q3":
    if ev.get("fallback_target") != "web-2":
        abort(f"Q3 requires pre-Q retained fallback_target='web-2', got {ev.get('fallback_target')!r}")
    if ev.get("fallback_healthy") is not True:
        abort("Q3 requires pre-Q healthy retained web-2 fallback (fallback_healthy=true)")
    if ev.get("web2_eligible") is not True:
        abort("Q3 requires web-2 complete serve-gate eligibility (web2_eligible=true)")
elif phase == "LB_REPOINT":
    old_ev_ip = ev.get("old_web1_ipv4")
    w2_ev_ip = ev.get("web2_ipv4")
    new_ev_ip = ev.get("new_web1_ipv4")
    if not (valid_ipv4(old_ev_ip) and valid_ipv4(w2_ev_ip) and valid_ipv4(new_ev_ip)):
        abort("LB_REPOINT requires valid IPv4 old_web1_ipv4, web2_ipv4, and new_web1_ipv4")
    if len({old_ev_ip, w2_ev_ip, new_ev_ip}) != 3:
        abort(f"LB_REPOINT requires new_web1_ipv4 ({new_ev_ip}) distinct from old_web1_ipv4 ({old_ev_ip}) and web2_ipv4 ({w2_ev_ip})")
    if ev.get("fallback_healthy") is not True:
        abort("LB_REPOINT requires healthy retained web-2 fallback (fallback_healthy=true)")
    if ev.get("fallback_target") != "web-2":
        abort(f"LB_REPOINT requires fallback_target='web-2', got {ev.get('fallback_target')!r}")
    fb_ip = ev.get("fallback_ipv4")
    if not valid_ipv4(fb_ip) or fb_ip == old_ev_ip or fb_ip != w2_ev_ip:
        abort(f"LB_REPOINT requires fallback_ipv4={w2_ev_ip} (got {fb_ip!r}; must target web-2, never destroyed {old_ev_ip})")
    if ev.get("fallback_uses_stale_apex") is not False:
        abort(f"LB_REPOINT requires fallback_uses_stale_apex=false (got {ev.get('fallback_uses_stale_apex')!r}; refuses stale-apex fallback targeting destroyed old IP)")
    if ev.get("active_lb_precedence_proven") is not True:
        abort("LB_REPOINT requires active_lb_precedence_proven=true")
    if ev.get("lb_disabled") is not False:
        abort("LB_REPOINT requires active-LB precedence proven without LB disable (lb_disabled=false)")
elif phase == "RESTORE":
    if ev.get("post_r_roster_boot_join_verified") is not True:
        abort("RESTORE requires post_r_roster_boot_join_verified=true")
    if ev.get("new_web1_readonly_eligible") is not True:
        abort("RESTORE requires new_web1_readonly_eligible=true")
    if ev.get("post_apex_censuses_ok") is not True:
        abort("RESTORE requires post_apex_censuses_ok=true")

# --- Plan grading ---
rcs = plan.get("resource_changes") or []
pool_addr = "cloudflare_load_balancer_pool.web_1[0]"
lb_addr = "cloudflare_load_balancer.app[0]"
w1_srv_addr = "hcloud_server.web[" + json.dumps(w1) + "]"
w2_srv_addr = 'hcloud_server.web["web-2"]'

def marker_present(val):
    return val is not None and val is not False and val != ""

for entry in rcs:
    chg = entry.get("change") or {}
    if (
        marker_present(entry.get("previous_address"))
        or marker_present(entry.get("moved"))
        or marker_present(entry.get("deposed"))
        or marker_present(chg.get("importing"))
        or marker_present(entry.get("importing"))
    ):
        abort(f"entry {entry.get('address')!r} carries a state move, import, or deposed marker")

changes = [e for e in rcs if (e.get("change") or {}).get("actions") not in (["no-op"], ["read"])]
bad_changes = [
    f"{e.get('address', '<no address>')}({'+'.join((e.get('change') or {}).get('actions', []))})"
    for e in changes
    if e.get("address") != pool_addr or (e.get("change") or {}).get("actions") != ["update"]
]
if bad_changes:
    abort(f"{len(bad_changes)} change(s) outside pool-only update of {pool_addr} ({', '.join(bad_changes)})")

pool_entries = [e for e in rcs if e.get("address") == pool_addr]
if len(pool_entries) != 1 or (pool_entries[0].get("change") or {}).get("actions") != ["update"]:
    abort(f"expected exactly 1 update entry for {pool_addr}, got {len(pool_entries)}")

# Verify no-op LB if present is not disabled or misconfigured with session affinity.
for e in rcs:
    if e.get("address") == lb_addr:
        la = (e.get("change") or {}).get("after") or {}
        if "enabled" in la and (la["enabled"] is not True):
            abort(f"{lb_addr} enabled is {la['enabled']!r}, must be true")
        if "proxied" in la and (la["proxied"] is not True):
            abort(f"{lb_addr} proxied is {la['proxied']!r}, must be true")
        if "session_affinity" in la and la["session_affinity"] != "none":
            abort(f"{lb_addr} session_affinity is {la['session_affinity']!r}, must be 'none'")

def server_ip(addr):
    ips = [
        ((e.get("change") or {}).get("after") or {}).get("ipv4_address")
        for e in rcs
        if e.get("address") == addr
    ]
    ips = [ip for ip in ips if valid_ipv4(ip)]
    return ips[0] if ips else ""

plan_w1_ip = server_ip(w1_srv_addr)
plan_w2_ip = server_ip(w2_srv_addr)

# Resolve expected origin IPs and weights per phase.
ev_w2_ip = ev.get("web2_ipv4") if valid_ipv4(ev.get("web2_ipv4")) else ""
if plan_w2_ip and ev_w2_ip and plan_w2_ip != ev_w2_ip:
    abort(f"web-2 IP mismatch between plan ({plan_w2_ip}) and evidence ({ev_w2_ip})")
want_w2_ip = plan_w2_ip or ev_w2_ip
if not want_w2_ip:
    abort("cannot resolve web-2 IPv4 address from plan or evidence")

if phase == "Q3":
    ev_old_ip = ev.get("old_web1_ipv4") if valid_ipv4(ev.get("old_web1_ipv4")) else ""
    if plan_w1_ip and ev_old_ip and plan_w1_ip != ev_old_ip:
        abort(f"old {w1} IP mismatch between plan ({plan_w1_ip}) and evidence ({ev_old_ip})")
    want_w1_ip = plan_w1_ip or ev_old_ip
    if not want_w1_ip or want_w1_ip == want_w2_ip:
        abort(f"cannot resolve distinct old {w1} IPv4 address")
    want_w1_w, want_w2_w = 0, 1
elif phase == "LB_REPOINT":
    want_w1_ip = ev["new_web1_ipv4"]
    if plan_w1_ip and plan_w1_ip != want_w1_ip:
        abort(f"plan {w1_srv_addr} ipv4_address ({plan_w1_ip}) != attested new_web1_ipv4 ({want_w1_ip})")
    want_w1_w, want_w2_w = 0, 1
else:  # RESTORE
    ev_new_ip = ev.get("new_web1_ipv4") if valid_ipv4(ev.get("new_web1_ipv4")) else ""
    if plan_w1_ip and ev_new_ip and plan_w1_ip != ev_new_ip:
        abort(f"new {w1} IP mismatch between plan ({plan_w1_ip}) and evidence ({ev_new_ip})")
    want_w1_ip = plan_w1_ip or ev_new_ip
    if not want_w1_ip or want_w1_ip == want_w2_ip:
        abort(f"cannot resolve distinct new {w1} IPv4 address")
    ev_old_ip = ev.get("old_web1_ipv4") if valid_ipv4(ev.get("old_web1_ipv4")) else ""
    if ev_old_ip and want_w1_ip == ev_old_ip:
        abort(f"RESTORE target {w1} IP ({want_w1_ip}) equals destroyed old_web1_ipv4")
    want_w1_w, want_w2_w = 1, 0

p_chg = pool_entries[0]["change"]
p_after = p_chg.get("after")
if not isinstance(p_after, dict):
    abort(f"{pool_addr} change.after must be an object")
if p_after.get("enabled") is not True:
    abort(f"pool {pool_addr} after.enabled must be boolean true (got {p_after.get('enabled')!r})")
if "monitor" in p_after and not p_after["monitor"]:
    abort(f"pool {pool_addr} after.monitor cannot be empty or null")

p_unk = p_chg.get("after_unknown")
if p_unk is not None and p_unk is not False:
    if not isinstance(p_unk, dict):
        abort(f"pool {pool_addr} carries non-object after_unknown ({type(p_unk).__name__})")
    for k, v in p_unk.items():
        if k in ("id", "created_on", "modified_on"):
            continue
        if has_true_leaf(v):
            abort(f"pool {pool_addr} leaves {k} unknown")

origins = p_after.get("origins")
if not isinstance(origins, list) or len(origins) != 2:
    abort(f"pool {pool_addr} must hold exactly 2 origins (zero origin removals), got {len(origins) if isinstance(origins, list) else type(origins).__name__}")

by_name = {}
seen_addrs = set()
for o in origins:
    if not isinstance(o, dict):
        abort("pool origin entry must be an object")
    oname = o.get("name")
    oaddr = o.get("address")
    if type(oname) is not str or oname in by_name:
        abort(f"invalid or duplicate origin name {oname!r}")
    if not valid_ipv4(oaddr) or oaddr in seen_addrs:
        abort(f"invalid or duplicate origin address {oaddr!r}")
    if o.get("enabled") is not True:
        abort(f"origin {oname!r} enabled must be boolean true (got {o.get('enabled')!r})")
    by_name[oname] = o
    seen_addrs.add(oaddr)

if set(by_name.keys()) != {w1, "web-2"}:
    abort(f"pool origin names must be {{{w1}, web-2}}, got {sorted(by_name.keys())}")

o1 = by_name[w1]
o2 = by_name["web-2"]
if o1["address"] != want_w1_ip:
    abort(f"{w1} origin address {o1['address']!r} != expected {want_w1_ip!r}")
if o2["address"] != want_w2_ip:
    abort(f"web-2 origin address {o2['address']!r} != expected {want_w2_ip!r}")
if not is_num_eq(o1.get("weight"), want_w1_w) or not is_num_eq(o2.get("weight"), want_w2_w):
    abort(f"pool origin weights {{{w1}:{o1.get('weight')!r}, web-2:{o2.get('weight')!r}}} != expected {{{w1}:{want_w1_w}, web-2:{want_w2_w}}}")

print(f"PASS boundary={want_boundary}, origins={{{w1}:{want_w1_ip}@{want_w1_w},web-2:{want_w2_ip}@{want_w2_w}}}")
PY
  ) || rc=$?

  if [[ "$rc" -ne 0 || "$out" != "PASS "* || "$out" == *$'\n'* ]]; then
    echo "::error::cf-lb-web1-transition gate[${transition_phase}]: ${out#FAIL }. NOTHING applied." >&2
    return 1
  fi
  echo "cf-lb-overlay gate[web1-replacement:${transition_phase}]: pool-only update graded (${out#PASS }) — pass"
  return 0
}
