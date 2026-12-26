#!/usr/bin/env bash
# runner-plan-shape.sh <plan.json> <set> - Guard 1 (ADR-352 D14), the single chokepoint that decides
# whether a saved plan of apps/factory-orchestrator/infra may be applied for a factory-runner stage.
# scripts/runner-apply.sh calls it with `terraform show -json <planfile>`; nothing else applies.
#
# <set> names one committed set in ../runner-expected-sets.json (the file beside this script's
# directory, never a path the caller passes, so one diff cannot edit both the table and the plan):
#   none access host tunnel_up                     the forward stage transitions (Apply 0, A1, A2, A3)
#   steady                                         every other apply from A1 on (CTO ruling F24)
#   host-replace generation-rotation callback-rotation
#   token-rotation                                 a new secret for the runner Access token (#14450)
#   rollback-tunnel_up-to-host rollback-host-to-access rollback-access-to-none
#   revert-worker                                  a revert of the Worker change of Apply 0 (runbook 3.1)
#
# Rule (follows scripts/git-data-rung2-plan-shape.sh, stricter on pairs):
#   - an unparseable plan, a plan without resource_changes, or one with zero rows is refused;
#   - any row carrying a non-null .change.importing is refused (an import plans as no-op or update);
#   - every row whose actions are not exactly ["no-op"] is compared as an (address, actions) pair;
#     ["read"] data rows, ["forget"] rows (a `removed` block) and both replace orders are pairs like
#     any other, so an action Terraform adds later is refused by default;
#   - a named set admits the plan only when its pairs equal the set's pairs exactly; every set but
#     steady must compare at least one pair (vacuity, Guard 1 row 2);
#   - a set that updates the runner's Access token admits the plan only when client_secret_version rises (a lower
#     version plans the same pairs as a rotation) and no other known attribute of the token or of its Doppler secret
#     changes, because no caller prints attributes (#14450);
#   - steady admits the plan only when no pair touches a runner_owned resource (any instance key), and no
#     pair deletes or replaces a runner OBLIGATION resource (below; an update or a create is allowed);
#   - steady also judges every non-no-op, non-read row by VALUE, not by HCL spelling (round-2 SB-1/SB-2,
#     the run-time binding the static root window in tests/runner-closed-sets.sh cannot give): it refuses
#     a row with no .type, any module-scoped row, any hcloud_* row, any doppler_* row whose before/after
#     project (doppler_project: name) is the runner project, and any doppler_* row outside runner_owned
#     whose project is unknown at plan time (after_unknown.project == true: fail closed);
#   - round-3 class fix (ST-1/ST-2/ST-4/ST-5), steady only, bound to the plan where the plan can see it:
#       TYPE ALLOWLIST: a row outside runner_owned is admitted only when its .type is one of NONRUNNER_TYPES,
#         exactly the resource types the non-runner root files declare (runner-scripts.test.sh derives the set
#         from the tree and reds on drift). terraform_data, null_resource, doppler_service_account*, any new
#         type: refused;
#       DEEP VALUE: every string leaf of .change.before and .change.after of a row outside runner_owned is
#         walked; one matching factory[-_.]?runner (any case, separator optional: the runner hostname, project, tunnel names) is
#         refused unless its exact (address, path, value) triple is in DEEP_ALLOW (list indices read as []);
#         an object KEY matching it is always refused. A value unknown at plan time is absent from .after and
#         is NOT judged by this rule (an unknown string at an allowlisted path is fine; an unknown elsewhere is
#         left to the type allowlist and the static root window in tests/runner-closed-sets.sh);
#       PROVISIONERS: the plan must carry configuration.root_module (a terraform show -json always does), and
#         no resource in it or in any module call may carry provisioners (they run with the apply's credentials
#         and no plan row shows their effect);
#       OBLIGATIONS admit only ["update"] or ["create"]: delete, replace and forget (a `removed` block,
#         actions ["forget"], Terraform >= 1.7) are refused. runner_owned rows are refused for every action,
#         forget included;
#   - round-5 CTO ruling (2026-12-21), steady only:
#       (a) REFERENCE BINDING: every `.references[]` array in configuration (provider_config, and at every module level
#         of root_module: each resource outside runner_owned and RUNNER_NAMES at any depth, count/for_each included;
#         each output; each module call's own expressions) is read. Terraform normalises references, so the binding is
#         independent of HCL spelling (`var /**/ . x` plans as "var.x"). A reference naming a runner resource
#         (runner_owned), or a runner var/local/data source/module (RUNNER_NAMES) is refused (reason=runner_reference)
#         unless its exact (site, name) pair is in REF_ALLOW (the two provider credentials and the three runner outputs).
#         Module bodies are walked with the root's names: fail closed, the root has no module calls;
#       (b) UNKNOWN HOSTNAME: a row of a hostname-bearing type (HOSTNAME_ATTRS) whose hostname, domain, zone-name,
#         pattern or destination attribute is unknown at plan time (true anywhere in .change.after_unknown under one of
#         those keys, list leaves included) is refused (reason=unknown_hostname): deep value cannot judge an absent value;
#     every other pair is allowed and printed.
# THREAT MODEL (ruling (e), same as R-census in ADR-352): ACCIDENTAL REGRESSION, a well-meant edit of a non-runner
# file that starts to read, write or name runner state. Steady's plan binding above is the load-bearing control; the
# static root window in tests/runner-closed-sets.sh is defense in depth (it sees text, this script sees the plan).
# Residual R-confinement (accepted, not closed here): a deliberate, obfuscated .tf edit can read ANY credential the
# terraform process holds (AWS state keys, the Supabase service-role key, the cloudflare and doppler tokens, not only
# the runner's) through paths no plan row or reference shows. Its boundary is a reviewed PR plus an attended
# credentialed plan through scripts/runner-apply.sh; the root split (ruling (g)) is due before any unattended one.
# The plan JSON embeds sensitive values (user_data, HMAC secrets) in cleartext, so this script prints
# only addresses, action verbs, attribute names and the token's two client_secret_version numbers, never another value.
#
# Exit: 0 admitted | 1 refused (or unparseable) | 64 usage.
set -euo pipefail

usage() { printf 'usage: runner-plan-shape.sh <plan.json> <set>\n' >&2; exit 64; }
[[ $# -eq 2 ]] || usage
PLAN="$1"
SET="$2"
[[ "$SET" =~ ^[a-z_-]{1,40}$ ]] || usage

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETS_FILE="$SCRIPT_DIR/../runner-expected-sets.json"

# Runner obligations outside runner_owned: cloudflare_workflow.runner_purge (worker.tf) is the Art. 17 purge
# workflow, ungated by ruling (T7/F6/F19), so it is in no stage set; a delete or replace of it drops in-flight purge
# instances, so steady refuses one (review SA-A2). An update (a new script version) stays admitted.
OBLIGATIONS='cloudflare_workflow.runner_purge'
# The runner's Access service token (runner-access.tf): the row whose update is a rotation of its client secret.
TOKEN_ADDR='cloudflare_zero_trust_access_service_token.factory_runner[0]'
TOKEN_SECRET_ADDR='doppler_secret.runner_worker_access_client_secret[0]'
# The runner's Doppler project (runner-variables.tf local.runner_doppler_project; runner-scripts.test.sh pins parity).
RUNNER_PROJECT='soleur-factory-runner'
# Steady type allowlist: exactly the `resource "<type>"` headers of the root's non-runner *.tf files (access, dispatch-sink,
# main, outputs, storage, variables, worker). runner-scripts.test.sh derives this set from the tree and reds on any difference.
NONRUNNER_TYPES='cloudflare_queue
cloudflare_queue_consumer
cloudflare_r2_bucket
cloudflare_r2_bucket_lifecycle
cloudflare_workers_custom_domain
cloudflare_workers_script
cloudflare_workers_script_subdomain
cloudflare_workflow
cloudflare_zero_trust_access_application
cloudflare_zero_trust_access_policy
cloudflare_zero_trust_access_service_token
doppler_config
doppler_secret
random_password'
# Deep-value allowlist: the only (address, path, value) triples outside runner_owned whose value may name factory-runner.
# Both carry variables.tf local.runner_purge_workflow_name (the Art. 17 purge workflow and the Worker binding to it).
DEEP_ALLOW='[{"address":"cloudflare_workflow.runner_purge","path":"workflow_name","value":"soleur-factory-runner-purge-staging"},
{"address":"cloudflare_workers_script.factory_orchestrator","path":"bindings.[].workflow_name","value":"soleur-factory-runner-purge-staging"}]'
# Runner-defined names other than resources (those are runner_owned): exactly the variable, locals, data and module
# names runner-*.tf declare (runner-scripts.test.sh derives this set from the tree and reds on any difference).
RUNNER_NAMES='data.cloudflare_zero_trust_organization.factory_runner
data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner
local.runner_access_count
local.runner_cf_access_team_name
local.runner_cloud_init
local.runner_cloud_init_inputs
local.runner_cloud_init_keyless
local.runner_doppler_config
local.runner_doppler_project
local.runner_host_count
local.runner_hostname
local.runner_stage_ordinal
local.runner_stage_ordinals
local.runner_tunnel_name
local.runner_tunnel_up_count
local.runner_unstaged_count
var.cf_api_token_dns_edit
var.hcloud_token_factory
var.runner_base_image_digest
var.runner_betterstack_ingest_host
var.runner_commit_sha
var.runner_doppler_read_token
var.runner_enabled
var.runner_location
var.runner_secret_generation
var.runner_server_type
var.runner_stage'
# The only (site, runner name) reference pairs outside runner-*.tf: the cloudflare.dns and hcloud provider credentials
# (main.tf) and the three runner outputs (outputs.tf). runner-scripts.test.sh reds when the tree's set drifts from these.
REF_ALLOW='[{"at":"provider_config cloudflare.dns","ref":"var.cf_api_token_dns_edit"},{"at":"provider_config hcloud","ref":"var.hcloud_token_factory"},{"at":"output runner_tunnel_id","ref":"cloudflare_zero_trust_tunnel_cloudflared.factory_runner"},{"at":"output runner_access_aud","ref":"cloudflare_zero_trust_access_application.factory_runner"},{"at":"output runner_server_id","ref":"hcloud_server.factory_runner"}]'
# Hostname-bearing v5 types present in this root and the after_unknown keys that carry a hostname under each. Only the
# access application and the workers custom domain are non-runner types; the other two are runner_owned here and are
# listed so a non-runner copy is refused by this rule as well as by the type allowlist. No exact-address exemption:
# no committed fixture of a non-runner resource carries an unknown hostname.
HOSTNAME_ATTRS='{"cloudflare_dns_record":["name","content"],"cloudflare_workers_custom_domain":["hostname","zone_name"],"cloudflare_zero_trust_access_application":["domain","self_hosted_domains","destinations","uri","hostname"],"cloudflare_zero_trust_tunnel_cloudflared_config":["config","ingress","hostname"]}'

refuse() { printf 'runner-plan-shape: REFUSED (%s): %s\n' "$SET" "$1" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || refuse "jq is not installed"
[[ -r "$SETS_FILE" ]] || refuse "cannot read runner-expected-sets.json"
jq -e --arg s "$SET" '.sets | has($s)' "$SETS_FILE" >/dev/null 2>&1 || usage
[[ -r "$PLAN" ]] || refuse "cannot read the plan JSON"

if ! jq -e 'type == "object" and (.resource_changes | type == "array")' "$PLAN" >/dev/null 2>&1; then
  refuse "unparseable plan JSON or no resource_changes array; an unreadable plan is never read as a clean one"
fi
if jq -e '.resource_changes | length == 0' "$PLAN" >/dev/null; then
  refuse "the plan has zero resource_changes rows (a plan of this root always lists its resources)"
fi

imports="$(jq -r '.resource_changes[] | select((.change.importing // null) != null) | .address' "$PLAN")"
if [[ -n "$imports" ]]; then
  while IFS= read -r a; do printf 'runner-plan-shape: import refused: %s\n' "$a" >&2; done <<<"$imports"
  refuse "the plan imports existing objects"
fi

# One line per compared pair: <address>[ deposed]<TAB><actions joined by ,>, sorted.
actual="$(jq -r '.resource_changes[]
  | select(.change.actions != ["no-op"])
  | "\(.address)\(if (.deposed // null) != null then " deposed" else "" end)\t\(.change.actions | join(","))"' "$PLAN" | LC_ALL=C sort)"

if [[ "$SET" == steady ]]; then
  owned="$(jq -r '.runner_owned[]' "$SETS_FILE")"
  bad=0
  # Provisioners (ST-1): only configuration shows them; a plan without it is refused, never read as provisioner-free.
  jq -e '(.configuration.root_module | type) == "object"' "$PLAN" >/dev/null 2>&1 \
    || refuse "the plan carries no configuration.root_module (a terraform show -json always does; provisioners are visible only there)"
  provs="$(jq -r 'def mods: ., ((.module_calls // {}) | .[] | (.module // {}) | mods);
    .configuration.root_module | mods | (.resources // [])[] | select(((.provisioners // []) | length) > 0) | .address' "$PLAN")" || refuse "steady evaluation failed reason=plan_parse_failed (provisioner walk, jq rc $?)"
  while IFS= read -r addr; do
    [[ -n "$addr" ]] || continue
    printf 'runner-plan-shape: provisioner refused under steady: %s carries provisioners (they run with the apply credentials, no row shows their effect)\n' "$addr" >&2
    bad=1
  done <<<"$provs"
  # Reference binding (round-5 ruling (a)): one "<site><TAB><runner name>" line per refused reference. A reference is
  # cut to its name (index keys dropped): var.x, local.x, module.x, data.t.n, t.n.
  refbad="$(jq -r --slurpfile sets "$SETS_FILE" --arg names "$RUNNER_NAMES" --argjson allow "$REF_ALLOW" '
    def rname: split(".") | map(sub("\\[.*$"; "")) | if .[0] == "data" then "data.\(.[1]).\(.[2])" else "\(.[0]).\(.[1] // "")" end;
    def refs: [.. | objects | .references? | arrays | .[] | strings | rname] | unique | .[];
    def mods: ., ((.module_calls // {}) | .[] | (.module // {}) | mods);
    def hit($at; $rn): refs | select(. as $r | $rn | index([$r]) != null)
      | select(. as $r | any($allow[]; .at == $at and .ref == $r) | not) | "\($at)\t\(.)";
    ($sets[0].runner_owned + ($names | split("\n") | map(select(length > 0)))) as $rn
    | .configuration
    | (((.provider_config // {}) | to_entries[] | .key as $k | .value | hit("provider_config \($k)"; $rn)),
       (.root_module | mods
         | (((.resources // [])[] | select(.address as $x | $rn | index([$x]) == null) | hit("resource \(.address)"; $rn)),
            ((.outputs // {}) | to_entries[] | .key as $k | .value | hit("output \($k)"; $rn)),
            ((.module_calls // {}) | to_entries[] | .key as $k | .value | del(.module) | hit("module_call \($k)"; $rn)))))' "$PLAN")" \
    || refuse "steady evaluation failed reason=plan_parse_failed (reference walk, jq rc $?)"
  while IFS=$'\t' read -r site name; do
    [[ -n "$site" ]] || continue
    printf 'runner-plan-shape: runner reference refused under steady: %s references %s reason=runner_reference\n' "$site" "$name" >&2
    bad=1
  done <<<"$refbad"
  # Runner-class by value: one "<address>[ deposed]<TAB><reason>" line per refused row. In a real
  # `terraform show -json`, an attribute unknown at plan time is ABSENT from .after and true in .after_unknown.
  classbad="$(jq -r --arg rp "$RUNNER_PROJECT" --slurpfile sets "$SETS_FILE" --arg types "$NONRUNNER_TYPES" --argjson allow "$DEEP_ALLOW" --argjson hattrs "$HOSTNAME_ATTRS" '
    def obj(x): if (x | type) == "object" then x else {} end;
    def unkhost(x; $keys): [x | paths(. == true) | select((map(strings) | last) as $k | $keys | index([$k]) != null)
      | map(if type == "number" then "[]" else tostring end) | join(".")] | unique;
    def rn: ascii_downcase | test("factory[-_.]?runner");
    def leafhits(x): [x | paths(type == "string") as $p
      | {p: ($p | map(if type == "number" then "[]" else tostring end) | join(".")), v: (x | getpath($p))} | select(.v | rn)];
    def keyhits(x): [x | paths | .[-1] | strings | select(rn)];
    ($types | split("\n") | map(select(length > 0))) as $tset
    | $sets[0].runner_owned as $owned
    | .resource_changes[]
    | select(.change.actions != ["no-op"] and .change.actions != ["read"])
    | "\(.address)\(if (.deposed // null) != null then " deposed" else "" end)" as $a
    | (.address | sub("\\[.*$"; "")) as $base
    | (.type // null) as $t
    | obj(.change.before) as $b | obj(.change.after) as $af | obj(.change.after_unknown) as $u
    | if ($t | type) != "string" then "\($a)\tthe row carries no .type (not a terraform show -json resource_change)"
      elif (.address | startswith("module.")) or ((.module_address // null) != null) then "\($a)\ta module-scoped change (a module call carries values past the root window)"
      elif any($owned[]; . == $base) then empty
      elif ($t | startswith("hcloud_")) then "\($a)\tan hcloud_* change outside runner_owned (hcloud is runner-class by type)"
      elif ($t | startswith("doppler_")) and ($b.project == $rp or $af.project == $rp
             or ($t == "doppler_project" and ($b.name == $rp or $af.name == $rp))) then "\($a)\ta doppler resource bound to the runner project by value"
      elif ($t | startswith("doppler_")) and ($u.project == true or ($t == "doppler_project" and $u.name == true)) then "\($a)\ta doppler resource whose project is unknown at plan time (fail closed: it could be the runner project)"
      elif ($hattrs[$t] // null) != null and (unkhost($u; $hattrs[$t]) | length) > 0 then "\($a)\ta hostname attribute is unknown at plan time (fail closed: it could be the runner hostname) at \(unkhost($u; $hattrs[$t]) | join(",")) reason=unknown_hostname"
      elif ($tset | index([$t])) == null then "\($a)\ttype \($t) is not one the non-runner root files declare (steady type allowlist)"
      elif (keyhits($b) + keyhits($af) | length) > 0 then "\($a)\tan object key names factory-runner (deep value)"
      else ([leafhits($b)[], leafhits($af)[]
              | select(. as $h | any($allow[]; .address == $base and .path == $h.p and .value == $h.v) | not) | .p] | unique) as $hp
        | if ($hp | length) > 0 then "\($a)\ta value names factory-runner outside the deep-value allowlist at \($hp | join(","))"
          else empty end
      end' "$PLAN")" || refuse "steady evaluation failed reason=plan_parse_failed (runner-class walk, jq rc $?)"
  while IFS=$'\t' read -r addr why; do
    [[ -n "$addr" ]] || continue
    printf 'runner-plan-shape: runner-class change refused under steady: %s: %s\n' "$addr" "$why" >&2
    bad=1
  done <<<"$classbad"
  classaddrs="$(cut -f1 <<<"$classbad")"
  while IFS=$'\t' read -r addr acts; do
    [[ -n "$addr" ]] || continue
    base="${addr%% deposed}"
    base="${base%%\[*}"
    if [[ -n "$classbad" ]] && grep -Fqx -- "$addr" <<<"$classaddrs"; then
      continue
    elif grep -Fqx -- "$base" <<<"$owned"; then
      printf 'runner-plan-shape: runner-owned change refused under steady: %s %s\n' "$addr" "$acts" >&2
      bad=1
    elif grep -Fqx -- "$base" <<<"$OBLIGATIONS" && [[ "$acts" != update && "$acts" != create ]]; then
      printf 'runner-plan-shape: runner obligation delete, replace or forget refused under steady: %s %s\n' "$addr" "$acts" >&2
      bad=1
    else
      printf 'runner-plan-shape: allowed (not runner-owned): %s %s\n' "$addr" "$acts"
    fi
  done <<<"$actual"
  [[ "$bad" -eq 0 ]] || refuse "steady admits zero changes to runner-owned or runner-class rows, no provisioner, and only an update or create of a runner obligation"
  printf 'runner-plan-shape: ADMITTED (steady): no runner-owned change\n'
  exit 0
fi

expected="$(jq -r --arg s "$SET" '.sets[$s][] | "\(.address)\t\(.actions | join(","))"' "$SETS_FILE" | LC_ALL=C sort)"
[[ -n "$expected" ]] || refuse "the committed set is empty"
[[ -n "$actual" ]] || refuse "zero compared pairs: the plan changes nothing this set expects"

if [[ "$actual" != "$expected" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && printf 'runner-plan-shape: unexpected: %s\n' "${line/$'\t'/ }" >&2
  done < <(LC_ALL=C comm -23 <(printf '%s\n' "$actual") <(printf '%s\n' "$expected"))
  while IFS= read -r line; do
    [[ -n "$line" ]] && printf 'runner-plan-shape: missing: %s\n' "${line/$'\t'/ }" >&2
  done < <(LC_ALL=C comm -13 <(printf '%s\n' "$actual") <(printf '%s\n' "$expected"))
  refuse "the plan's (address, actions) pairs differ from the committed set"
fi

# Token rotation (#14450). The rule reads the address, not the set name, so it binds every set that holds this row. A
# version that is not a number is refused and never printed.
if grep -Fqx -- "$TOKEN_ADDR"$'\tupdate' <<<"$actual"; then
  versions="$(jq -r --arg a "$TOKEN_ADDR" 'def shown: if type == "number" then tostring else "not-a-number" end;
    .resource_changes[] | select(.address == $a) | .change | .before.client_secret_version as $b | .after.client_secret_version as $n
    | "\(if ($b | type) == "number" and ($n | type) == "number" and $n > $b then "rises" else "refused" end) \($b | shown) to \($n | shown)"' "$PLAN" 2>/dev/null)" \
    || refuse "the token's client_secret_version could not be read from the plan"
  [[ "$versions" == "rises "* ]] || refuse "the token's client_secret_version must rise: ${versions#refused }"
  # Prints attribute names, never values; a jq error can quote a value, so its stderr is dropped.
  others="$(jq -r --arg a "$TOKEN_ADDR" --arg d "$TOKEN_SECRET_ADDR" '.resource_changes[] | select(.address == $a or .address == $d)
    | .address as $at | .change | (.before // {}) as $b | (.after // {}) as $n | (.after_unknown // {}) as $u
    | ($b + $n | keys[]) | select($u[.] != true and $b[.] != $n[.])
    | select($at != $a or (. != "client_secret_version" and . != "previous_client_secret_expires_at")) | "\($at) \(.)"' "$PLAN" 2>/dev/null)" \
    || refuse "the attributes that this rotation changes could not be read from the plan"
  [[ -z "$others" ]] || refuse "a rotation changes only the secret, its version and its expiry, not: ${others//$'\n'/, }"
fi

# An empty committed set is a valid admission (0 pairs), and grep -c exits 1 on zero matches.
count="$(printf '%s\n' "$actual" | grep -c .)" || true
printf 'runner-plan-shape: ADMITTED (%s): %s pair(s) equal the committed set\n' "$SET" "$count"
while IFS=$'\t' read -r addr acts; do printf '  %s %s\n' "$addr" "$acts"; done <<<"$actual"
