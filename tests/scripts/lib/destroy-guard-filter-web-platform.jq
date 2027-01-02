# Destroy-guard counter for apply-web-platform-infra.yml. Path-specific
# per #4420; NO recursive walk(). Six resource types have array-of-blocks
# or single-block surfaces in the current apply allow-list (verified
# 2026-05-25 via apps/web-platform/infra/*.tf inspection — closes #4419;
# cloudflare_list added #8364 — it carries the bulk-redirect item set);
# a seventh surface (#5911) counts reboot-forcing in-place updates on
# hcloud_server.*; an eighth (#6416) counts hcloud_server CREATES:
#
#   1. cloudflare_ruleset.*                              .rules
#   2. cloudflare_zero_trust_tunnel_cloudflared_config.* .config[0].ingress_rule
#   3. cloudflare_zone_settings_override.*               .settings[0].security_header
#   4. cloudflare_notification_policy.*                  .email_integration
#   5. cloudflare_zero_trust_access_policy.*             .include
#   6. cloudflare_list.*                                 .item (#8364)
#   7. hcloud_server.* reboot-forcing in-place update    placement_group_id /
#                                                        server_type (#5911)
#   8. hcloud_server.* host BIRTH                       actions incl. "create"
#                                                        (create OR replace; #6416.
#                                                        hcloud_volume dropped #6919/T55)
#
# The HIGHEST-impact case is (1) — removing the ACME carve-out
# (cloudflare_ruleset.seo_page_redirects.rules[10] at seo-rulesets.tf)
# would silently re-fire the 2026-05-18 cert-renewal outage on the next
# ~60-day Let's Encrypt renewal cycle. (6) is the widest single surface by
# item count: cloudflare_list.legal_redirects carries the entire bulk-redirect
# set (legal slugs + reslugs + tombstones), so an emptied or shrunken `item`
# array is the largest silent-redirect-loss shape this guard covers.
#
# SCHEMA STABILITY: `terraform show -json change.before` / `change.after`
# are documented contracts
# (https://developer.hashicorp.com/terraform/internals/json-format#change-representation).
# When a single-block (MaxItems: 1) surface is omitted, Terraform encodes
# it as an empty array in the JSON plan — that's why .config[0],
# .settings[0], .email_integration, and .include all index identically
# via `[.<path>[]?] | length`.
#
# SHARP EDGE: `["forget"]` actions (Terraform 1.7+ `removed { lifecycle {
# destroy = false } }` blocks) will trip nested_deletes against this filter
# because `change.actions = ["forget"]` is excluded only from resource_deletes
# (the `index("delete")` check) but `before.rules` is populated while `after`
# is null → positive count. Do not keep a hand-written inventory of the root's
# `removed` blocks here: list them with
#   grep -n '^removed' apps/web-platform/infra/*.tf
# and check each "from" type against the six types the nested_deletes clauses
# below select on. Only a forget of one of THOSE types trips it; the remedy
# DEPENDS ON THE CONSUMER:
#   - `apply` job only — acknowledge with `[ack-destroy]` (operator intent matches).
#   - apply-deploy-pipeline-fix — `[ack-destroy]` is UNAVAILABLE there (a push
#     path with no ack token to type past), so the
#     only remedy is widening the nested-clause guard to
#     `index("delete") + index("forget")`.
# Prefer the widening: it is the one fix that works for every consumer. Note also
# that `["forget"]` is counted by NO host_creates arm on any path — a state-drop
# of hcloud_server/hcloud_volume passes every gate and silently strands the
# volume (the hazard T49 guards on the retire path). Pre-existing; recorded here
# so the next author does not rediscover it.
#
# PROVIDER PIN: cloudflare/cloudflare ~> 4.0 (currently 4.52.7). Two of
# the six clauses are at risk on a v5 upgrade
# (`ingress_rule` → `ingress` rename; `cloudflare_zone_settings_override`
# removed in v5). See learning
# `2026-03-20-cloudflare-terraform-v4-v5-resource-names.md`. When
# bumping to v5, extend the clauses in lockstep and re-capture
# tests/scripts/fixtures/tfplan-web-platform-real-baseline.json.
#
# CAP-COUPLING CONVENTION: this is the third path-specific destroy-guard
# filter (alongside destroy-guard-filter.jq and destroy-guard-filter-sentry.jq).
# A future apply-* workflow MUST follow the same pattern: dedicated
# `destroy-guard-filter-<workflow>.jq`, dedicated
# `test-destroy-guard-counter-<workflow>.sh`, CODEOWNERS rows.
#
# Input: `terraform show -json <plan>` document.
# Output: {resource_deletes: int, nested_deletes: int, reboot_updates: int,
#          host_creates: int, non_terraform_data_deletes: int,
#          luks_passphrase_rotations: int, relay_hello_key_changes: int,
#          deploy_policy_changes: int, deploy_policy_unsafe: int,
#          access_token_stray_forgets: int, tunnel_creates: int,
#          git_data_volume_changes: int, …}.
# Every key past the first three is ADDITIVE; the first three are byte-unchanged
# so the manual-rerun consumer that reads only them keeps working. host_creates
# has TWO workflow readers: the `apply` job (#6416) and apply-deploy-pipeline-fix.yml
# (#6718) — plus tests/scripts/lib/web2-retire-gate.sh, which is test-only
# (sourced by the counter suite, never by a workflow). Both workflow readers
# evaluate it OUTSIDE any destroy_count sum, so `[ack-destroy]` cannot bypass
# either; deploy-pipeline-fix has no ack path at all.
#
# The web2_out_of_scope_changes / web2_server_replaced keys were removed with the
# web-2 dispatch sweep (#6575, 2026-07-20) along with their sole reader, the
# web_2_recreate job's sourced gate. The retire keys below are unaffected.
#
# Each `_count($side)` helper uses `$side` value-binding (jq 1.7+; safe on
# jq 1.8.x). NOT the call-by-name filter-arg shape that crashed v1 of
# #4420 on string-key descent. The `($side // {})` null-coalesce keeps
# the count valid for resources whose `before` or `after` is null
# (resource-create / resource-delete edges that the outer
# `select(.change.actions? | index("delete") | not)` guard already
# excludes from this branch).

def cf_ruleset_rules_count($side):
  ($side // {}) | [.rules[]?] | length;

def cf_tunnel_ingress_count($side):
  ($side // {}) | [.config[]?.ingress_rule[]?] | length;

def cf_zone_security_header_count($side):
  ($side // {}) | [.settings[]?.security_header[]?] | length;

def cf_notif_email_integration_count($side):
  ($side // {}) | [.email_integration[]?] | length;

def cf_access_policy_include_count($side):
  ($side // {}) | [.include[]?] | length;

def cf_list_item_count($side):
  ($side // {}) | [.item[]?] | length;

# --- web-2 retire scoped guard (#6538) -------------------------------------
# web-2 RETIRE allow-set (#6538). FIVE addresses.
#
# hcloud_volume.workspaces["web-2"] is REQUIRED here — destroying the data volume
# IS the retirement. Leaving it behind is the stranding hazard (20 GB billing,
# nothing attached). This is the OPPOSITE of the contract a scoped host -replace
# needs, where the data volume must SURVIVE and any change to it must abort. The
# sibling recreate allow-set that encoded that opposite contract was removed with
# the web-2 dispatch sweep (#6575, 2026-07-20). The warning it carried still binds
# any future host gate: an allow-set is specific to ONE operation's contract, and
# copy-pasting one into another operation's gate silently grades a plan against the
# wrong contract. Derive a new set from the operation's own semantics; never reuse
# this one for a replace.
# hcloud_firewall_attachment.web is the measured "1 to change": the attachment
# UPDATES to drop web-2 from server_ids. It must never DELETE (that strips web-1's
# firewall) — see retire_firewall_attachment_deletes.
#
# proxy-TLS is DELIBERATELY ABSENT (ADR-118 premise falsified, measured 2026-07-17).
# tls_private_key.proxy_server / tls_self_signed_cert.proxy_server /
# doppler_secret.proxy_tls_{cert,key} were absent from BOTH state and Doppler prd at
# the #6538 retirement — `proxy-tls.tf` was "contract before consumer" config that had
# never been applied — so they planned as CREATE, not the replace/update ADR-118
# assumed. Excluding them means any attempt to birth them inside a host retirement
# trips web2_retire_out_of_scope_changes and ABORTS. Do NOT add them here or to a
# retire -target list: targeting doppler_secret.proxy_tls_cert without
# doppler_secret.proxy_tls_key writes a cert to prd with NO matching key.
# (#8754, #12167) They are count-gated on host_proxy_tls_enabled, which the multi-host
# flip (#12167) defaulted to true, so the per-merge saved plan now CREATES all four
# (addresses carry `[0]`). That create is not a retirement: it trips no counter in this
# file (T47b), and a later roster change plans the cert as an ordinary ackable
# delete+create (T47c), never a host_creates halt. They stay outside web2_retire_allow
# because that set is one operation's contract (retire web-2), not a fleet allow-list.
def web2_retire_allow: [
  "hcloud_server.web[\"web-2\"]",
  "hcloud_server_network.web[\"web-2\"]",
  "hcloud_volume_attachment.workspaces[\"web-2\"]",
  "hcloud_volume.workspaces[\"web-2\"]",
  "hcloud_firewall_attachment.web"
];

# The LUKS passphrase set the per-merge apply must never rotate, replace, drop or forget (the
# `luks_passphrase_rotations` HALT below). Six addresses, one per line so a reviewer sees each:
#   - the inngest pair (#7695): random_password.inngest_redis_luks and its Doppler copy;
#   - the workspaces pair for web-1 (random_password.workspaces_luks + doppler_secret.workspaces_luks_key);
#   - the workspaces pair for the web host class (random_password.workspaces_luks_web + its Doppler copy
#     doppler_secret.workspaces_luks_web_key), #9377 decision A2.
# Exact-equality membership (IN), never a substring match, applied to the address with any module prefix and any
# trailing instance index stripped (luks_passphrase_base below): a for_each/count rebirth (#9372) re-addresses
# random_password.workspaces_luks_web as random_password.workspaces_luks_web["web-2"], and that is the same secret.
# The set may only GROW. Per-address rows (T64e/T64f) exist in tests/scripts/test-destroy-guard-counter-web-platform.sh
# for the FOUR workspaces addresses only; the inngest pair is pinned by the T60 fixtures and the T64o create-list rows. The three dispatch gates that
# name the workspaces members carry removal rows of their own, and need no index normalization: an indexed or
# module-prefixed address is not in their exact-match allow-set, so it lands in out_of_scope and aborts.
def luks_passphrase_addrs: [
  "random_password.inngest_redis_luks",
  "doppler_secret.inngest_redis_luks_key",
  "random_password.workspaces_luks",
  "doppler_secret.workspaces_luks_key",
  "random_password.workspaces_luks_web",
  "doppler_secret.workspaces_luks_web_key"
];

# The two addresses where a CREATE also halts: the web-class passphrase (the retirement change for #9372) and the
# inngest passphrase (#9879). Only a create of a random_password can mint a new passphrase over a live header, and no
# route creates either one any more (the web escrow-create workflow is retired, and so is the inngest recut route,
# #8285), so a planned create means state lost the entry. State losing BOTH pair members plans create+create, and
# applying it would mint a new passphrase over the live Doppler key while the header is cut from the old one. A create
# of the Doppler copy alone (doppler_secret.workspaces_luks_web_key, doppler_secret.inngest_redis_luks_key) re-derives
# the same state-held value and stays legal, because without the password in the same plan it restores the live
# passphrase rather than replacing it (hosts read the key from Doppler at boot, so a missing copy is itself an
# incident and must stay repairable). The set is deliberately NARROWER than luks_passphrase_addrs: a create at the
# other four stays legal (web-1's pair already exists with no creation flow). Widening it is a tracked follow-up
# (#9572), not an edit to make here. Matched through luks_passphrase_base like the six-address list, so a
# for_each-indexed address counts too. One address per line, exact-equality membership.
def luks_passphrase_create_halt_addrs: [
  "random_password.workspaces_luks_web",
  "random_password.inngest_redis_luks"
];

# The relay hello-key pair (PR A of #8211 / #12167): random_bytes.proxy_hello_hmac mints PROXY_HELLO_HMAC_KEY and
# doppler_secret.proxy_hello_hmac_key delivers it to Doppler prd (apps/web-platform/infra/proxy-hello-hmac.tf, both
# count-gated on host_proxy_tls_enabled, so a real plan addresses them with `[0]`). Both are in the per-merge `-target=`
# list. Since the signed-hello change every relayed session hello is signed under this key and both web hosts read it
# from Doppler at container start, so a replace, update, delete or forget of either member leaves the hosts disagreeing
# on the key (or one without it): a relay outage for every user whose lease sits on the other host. It is NOT data loss,
# which is why this is a DEDICATED counter (relay_hello_key_changes) with its own HALT text rather than two more rows in
# luks_passphrase_addrs: the LUKS set protects data already encrypted under the old value and its HALT wording, parity
# test and exact floor are LUKS-worded (CTO ruling F1, 2026-11-09). Exact-equality membership after luks_passphrase_base,
# like the LUKS lists. One address per line; the set may only GROW.
def relay_hello_key_addrs: [
  "random_bytes.proxy_hello_hmac",
  "doppler_secret.proxy_hello_hmac_key"
];

# The one address where a CREATE also halts: only a create of the random_bytes can mint a new key. State losing the
# entry plans create+create, and applying it would write a different value over the live Doppler copy that the running
# hosts hold. A create of the Doppler copy ALONE re-derives the state-held value (the random_bytes is untouched) and stays
# legal, so a lost Doppler copy remains repairable. Deliberately NARROWER than relay_hello_key_addrs.
def relay_hello_key_create_halt_addrs: [
  "random_bytes.proxy_hello_hmac"
];

# The resource address with a leading module path and a trailing instance index removed, so
# `random_password.workspaces_luks_web["web-2"]`, `...[0]` and `module.x.random_password.workspaces_luks_web`
# all read as `random_password.workspaces_luks_web`. Used by luks_passphrase_rotations and relay_hello_key_changes
# (both address lists carry `[0]`/`["k"]`-indexed spellings in a real plan): every other counter
# keeps its exact-address semantics. The module arm eats `module.<name>` plus an optional `["k"]`/`[0]` per level (a
# quoted key may hold escaped characters such as `\"`);
# after it the first `[` is the resource's own index.
def luks_passphrase_base:
  sub("^(module\\.[^.\\[]+(\\[(\"(?:[^\"\\\\]|\\\\.)*\"|[0-9]+)\\])?\\.)+"; "") | sub("\\[.*$"; "");

# The git-data LUKS volume (#14762, ADR-282). It may hold the only copy of users' repositories. The per-merge apply
# targets it only to UPDATE it (delivery of delete_protection). Used by git_data_volume_changes and by the
# protection-lift clause of nested_deletes.
def git_data_volume_addrs: [
  "hcloud_volume.git_data_luks"
];
# Count DESTROY actions at one exact address. Address-pinned by design: a bare
# `hcloud_volume.*` count would let WEB-1's volume satisfy the web-2 volume
# counter (T45). "forget" is deliberately NOT counted — a Terraform 1.7+
# `removed{}` state-drop leaves the real volume alive and billing while dropping
# it from state, which is the stranding hazard wearing a different hat (T49).
def destroyed_at($addr):
  [ .resource_changes[]?
    | select(.address == $addr)
    | select(.change.actions? | index("delete")) ]
  | length;

# --- deploy-policy gate: the Access policies it judges (#9294 G1; extended #12937) ---------------
# ONE selector table for every policy the gate covers, so no counter below can select on one address
# and miss its sibling (Guard 2's defect class: an address-equality select on only one address).
# Each policy is judged against its OWN committed token reference: the deploy one against the ids the
# apply step reads from tunnel.tf and passes as `--argjson ids` (plan JSON carries no locals), the other
# two against the reference expression in the plan's `configuration` section (their token id is unknown
# while the token is being replaced).
# `$ARGS.named.ids` is read with a null default so every caller that passes no ids keeps working;
# without ids a planned deploy update is unsafe (fail-closed), which is why only the apply step's
# deploy_policy_counts output feeds deploy_policy_gate.
#
# A ROUTINE APPLY NEVER BIRTHS OR REMOVES A STANDING GATED ADDRESS (#12937 ruling, 2026-11-23; the per-host deploy pairs
# of #12868 may be born, access_birth_addrs below). The #12931 tunnel
# phase (done 2026-11-28, PR #12958; ADR-329) forgot and recreated these addresses on the new account under
# its own gate, which did not read these counters. So on this path
# only a no-op or an in-place update in the committed shape is admissible: a create means state lost the
# entry or the account id flipped ahead of the phase, and a delete, forget or replace opens the host.
def deploy_policy_addr: "cloudflare_zero_trust_access_policy.deploy_service_token";
def ci_ssh_policy_addr: "cloudflare_zero_trust_access_policy.ci_ssh_service_token";
def access_policy_refs: {
  "cloudflare_zero_trust_access_policy.deploy_service_token": "local.deploy_service_token_ids",
  "cloudflare_zero_trust_access_policy.ci_ssh_service_token": "local.ci_ssh_service_token_ids",
  "cloudflare_zero_trust_access_policy.registry_push_service_token": "cloudflare_zero_trust_access_service_token.registry_push",
  "cloudflare_zero_trust_access_policy.deploy_web_1": "local.deploy_service_token_ids",
  "cloudflare_zero_trust_access_policy.deploy_web_2": "local.deploy_service_token_ids"
};
def access_policy_addrs: access_policy_refs | keys;
# EVERY Access app/policy address in this repo, with its role. A literal object on purpose: the static
# side (test-deploy-access-token-forget.sh Q12) evaluates THIS def with jq and requires its keys to equal
# the `resource` (and `removed { from }`) blocks of that family in apps/web-platform/infra/**/*.tf.
def access_family_table: {
  "cloudflare_zero_trust_access_application.deploy": "gated_app",
  "cloudflare_zero_trust_access_application.ssh": "gated_app",
  "cloudflare_zero_trust_access_application.registry": "gated_app",
  "cloudflare_zero_trust_access_policy.deploy_service_token": "gated_policy",
  "cloudflare_zero_trust_access_policy.ci_ssh_service_token": "gated_policy",
  "cloudflare_zero_trust_access_policy.registry_push_service_token": "gated_policy",
  "cloudflare_zero_trust_access_application.deploy_web_1": "gated_app",
  "cloudflare_zero_trust_access_application.deploy_web_2": "gated_app",
  "cloudflare_zero_trust_access_policy.deploy_web_1": "gated_policy",
  "cloudflare_zero_trust_access_policy.deploy_web_2": "gated_policy"
};
# (#12868) The only addresses a ROUTINE apply may create: the per-host deploy pairs. A literal list, so a standing
# address (deploy, ssh, registry) stays refused, and a new host is added here by a reviewed PR. A birth is a pure
# create with no prior object; it is then judged as an in-place update whose `before` is its own `after`, so every
# absolute shape check below applies to it, and it still needs [ack-deploy-policy] (deploy_policy_changes counts it).
# With no prior object to compare, a born app's zone and base domain are compared with deploy.'s app in the same plan.
def access_birth_addrs: [
  "cloudflare_zero_trust_access_application.deploy_web_1",
  "cloudflare_zero_trust_access_application.deploy_web_2",
  "cloudflare_zero_trust_access_policy.deploy_web_1",
  "cloudflare_zero_trust_access_policy.deploy_web_2"
];
def access_is_birth: .change.actions? == ["create"] and .change.before == null and IN(.address; access_birth_addrs[]);
def access_judged_actions: if access_is_birth then ["update"] else (.change.actions? // []) end;
def access_gated_apps: [ access_family_table | to_entries[] | select(.value == "gated_app") | .key ];
def access_gated_addrs: access_policy_addrs + access_gated_apps;
def deploy_policy_has_true: [.. | select(. == true)] | length > 0;
def deploy_policy_blank: . == null or . == false or . == [] or . == "" or . == {};

# The planned include of a gated policy is bound to its committed reference: exactly one include
# block in the configuration, whose service_token expression references ONLY that one name (the
# token resource, or for the deploy policy the committed local) and is not a literal.
def access_policy_ref_ok($plan; $addr):
  access_policy_refs[$addr] as $ref
  | [ $plan.configuration.root_module.resources[]? | select(.address == $addr) ] as $cfg
  | (($cfg | length) == 1)
    and ((($cfg[0].expressions.include? // []) | length) == 1)
    and (($cfg[0].expressions.include[0].service_token? // {}) as $e
         | ($e.constant_value? == null)
           and ([ $e.references[]? ] as $r
                | ($r | length) > 0
                  and ($r | all(. == $ref or . == ($ref + ".id")))
                  and (if ($ref | startswith("local.")) then true else ($r | index($ref + ".id")) != null end)));

# A per-host policy (#12868) names its OWN host's app: the policy and the app share a resource name. The app's id is
# unknown while it is being created, so the binding is read from the configuration.
def access_policy_app_ok($plan; $addr):
  if access_policy_refs[$addr] != "local.deploy_service_token_ids" or $addr == deploy_policy_addr then true
  else ($addr | sub("access_policy"; "access_application")) as $app
    | [ $plan.configuration.root_module.resources[]? | select(.address == $addr) ] as $cfg
    | ($cfg | length) == 1
      and (($cfg[0].expressions.application_id? // {}) as $e
           | ($e.constant_value? == null)
             and ([ $e.references[]? ] | length > 0 and all(. == $app or . == ($app + ".id"))))
  end;

# `.` is one resource_changes entry at a gated policy. Anything but a no-op or an in-place update is
# unsafe (header). The include is an allowlist: only service_token may carry a value (known or unknown),
# and decision must be a known "non_identity".
def access_policy_unsafe($plan; $ids; $ci_ssh_ids):
  access_judged_actions as $act
  | ((.change.after // {}) | .include? // []) as $inc
  | (.change.after_unknown.include? // []) as $unk
  | if ($act | type) != "array" or ($act | length) == 0 then true
    elif $act == ["no-op"] or $act == ["read"] then false
    elif $act != ["update"] then true
    elif ($inc | type) != "array" or ($inc | length) != 1 or ($inc[0] | type) != "object" then true
    elif ($inc[0] | to_entries | any(.key != "service_token" and (.value | deploy_policy_blank | not))) then true
    elif ($unk | type) != "array" or ($unk | length) > 1 then true
    elif (($unk[0] // {}) | if type == "object" then del(.service_token) else . end | deploy_policy_has_true) then true
    elif ((.change.after // {}).decision? // null) != "non_identity" then true
    elif (access_policy_ref_ok($plan; .address) | not) then true
    elif (access_policy_app_ok($plan; .address) | not) then true
    elif access_policy_refs[.address] == "local.deploy_service_token_ids" then
      ($unk | deploy_policy_has_true)
      or (($ids | type) != "array") or (($ids | length) == 0)
      or (($inc[0].service_token? // null) != $ids)
    elif .address == ci_ssh_policy_addr then
      ($unk | deploy_policy_has_true)
      or (($ci_ssh_ids | type) != "array") or (($ci_ssh_ids | length) == 0)
      or (($inc[0].service_token? // null) != $ci_ssh_ids)
    # The real provider plans a token replaced in the same apply as service_token absent from `after`
    # and wholly unknown; ref_ok above already bound it to this policy's own token. ref_ok cannot see a
    # LITERAL id beside the reference (config `references` list no constants), so while the token is
    # unknown the static rows Q2/Q3 are the only defence against an extra literal token.
    elif (($unk[0].service_token? // false) == true) then false
    else
      ((($inc[0].service_token? // []) | length) != 1)
    end;

# `.` is one changed entry at a gated app. Only an in-place update is admissible, and only while the
# gate-shaping attributes hold the committed shape: zone-scoped (a known zone_id; the apps take
# var.cf_zone_id), self_hosted, `<host>.<base>` with no path or wildcard, and none of policies /
# options_preflight_bypass / self_hosted_domains / destinations / cors_headers set, known or unknown.
# The update must leave all of them equal to `before`. A create, delete, forget or replace is unsafe:
# a removed or re-created app leaves the host behind the tunnel ungated.
def access_app_keys: ["zone_id", "domain", "type", "policies", "options_preflight_bypass", "self_hosted_domains", "destinations", "cors_headers"];
def access_born_like_deploy($plan; $host):
  [ $plan.resource_changes[]? | select(.address == "cloudflare_zero_trust_access_application.deploy") | .change.after ] as $d
  | ($d | length) == 1 and (.zone_id == $d[0].zone_id)
    and ($d[0].domain? // "" | startswith("deploy.")) and (.domain == $host + ($d[0].domain | ltrimstr("deploy")));
def access_app_unsafe($plan):
  access_judged_actions as $act
  | (.change.after // {}) as $a
  | (if access_is_birth then .change.after else .change.before end // {}) as $b
  | (.change.after_unknown // {}) as $u
  | (.address | ltrimstr("cloudflare_zero_trust_access_application.") | gsub("_"; "-")) as $host
  | if ($act | type) != "array" or ($act | length) == 0 then true
    elif $act != ["update"] then true
    elif ($a | type) != "object" or ($u | type) != "object" then true
    elif any(access_app_keys[]; . as $k | $u[$k] | deploy_policy_has_true) then true
    elif ($a.zone_id | type) != "string" or $a.zone_id == "" then true
    elif $a.type != "self_hosted" then true
    # Plan JSON does not carry var.app_domain_base, so only the host label is checked here; static Q4 pins the full domain.
    elif ($a.domain | type) != "string" or ($a.domain | startswith($host + ".") | not) or ($a.domain | test("[/*]")) then true
    elif any(access_app_keys[3:][]; . as $k | $a[$k] | deploy_policy_blank | not) then true
    elif any(access_app_keys[]; . as $k | $a[$k] != $b[$k]?) then true
    elif access_is_birth and ($a | access_born_like_deploy($plan; $host) | not) then true
    else false end;

# The Access family ALLOWLIST: no ack can admit a second gate on a host. A non-no-op entry of type
# cloudflare_(zero_trust_)access_(policy|application), in ANY module, is unsafe when its address is not in
# access_family_table (a new policy or app, a legacy type name, a module or indexed address, however it
# is bound), or when it is a gated app off its committed shape. The gated policies have their own
# per-address check (access_policy_unsafe).
def access_family_unsafe:
  . as $plan
  | [ .resource_changes[]?
    | select((.type? // "") | test("^cloudflare_(zero_trust_)?access_(policy|application)$"))
    | select((.change.actions? // []) as $a | $a != ["no-op"] and $a != ["read"])
    | access_family_table[.address | tostring] as $role
    | select(
        $role == null
        or ($role == "gated_app" and access_app_unsafe($plan))) ]
  | length;

{
  # IS THIS PLAN GRADEABLE AT ALL? Every clause below reads `.resource_changes[]?`,
  # whose `?` swallows a missing or non-array value — so a structurally empty plan
  # ({}, a null, an error document) yields 0 for EVERY counter, and the consumer's
  # `^[0-9]+$` validation accepts all of them. A plan nobody could grade would pass
  # every gate in the step and the apply would proceed against the saved binary
  # tfplan. This flag is the difference between "no destructive changes" and
  # "nothing was read".
  plan_ok: (.resource_changes | type == "array"),
  resource_deletes: ([.resource_changes[]? | select(.change.actions? | index("delete"))] | length),
  nested_deletes: (
    [
      # 1. cloudflare_ruleset.rules
      (.resource_changes[]?
       | select(.type == "cloudflare_ruleset")
       | select(.change.actions? | index("delete") | not)
       | (cf_ruleset_rules_count(.change.before) - cf_ruleset_rules_count(.change.after))
       | select(. > 0)),
      # 2. cloudflare_zero_trust_tunnel_cloudflared_config.config[0].ingress_rule
      (.resource_changes[]?
       | select(.type == "cloudflare_zero_trust_tunnel_cloudflared_config")
       | select(.change.actions? | index("delete") | not)
       | (cf_tunnel_ingress_count(.change.before) - cf_tunnel_ingress_count(.change.after))
       | select(. > 0)),
      # 3. cloudflare_zone_settings_override.settings[0].security_header
      (.resource_changes[]?
       | select(.type == "cloudflare_zone_settings_override")
       | select(.change.actions? | index("delete") | not)
       | (cf_zone_security_header_count(.change.before) - cf_zone_security_header_count(.change.after))
       | select(. > 0)),
      # 4. cloudflare_notification_policy.email_integration
      (.resource_changes[]?
       | select(.type == "cloudflare_notification_policy")
       | select(.change.actions? | index("delete") | not)
       | (cf_notif_email_integration_count(.change.before) - cf_notif_email_integration_count(.change.after))
       | select(. > 0)),
      # 5. cloudflare_zero_trust_access_policy.include
      (.resource_changes[]?
       | select(.type == "cloudflare_zero_trust_access_policy")
       | select(.change.actions? | index("delete") | not)
       | (cf_access_policy_include_count(.change.before) - cf_access_policy_include_count(.change.after))
       | select(. > 0)),
      # 6. cloudflare_list.item (#8364 — the bulk-redirect list; an item
      #    removal strands the legacy URL it was 301ing with no resource
      #    delete and no reboot, invisible to every other counter)
      (.resource_changes[]?
       | select(.type == "cloudflare_list")
       | select(.change.actions? | index("delete") | not)
       | (cf_list_item_count(.change.before) - cf_list_item_count(.change.after))
       | select(. > 0)),
      # git-data volume: an update that switches delete_protection off. Not a delete, but it removes the lock on the
      # only copy, so it needs the same [ack-destroy] (ADR-282).
      (.resource_changes[]?
       | select(IN(.address | strings | luks_passphrase_base; git_data_volume_addrs[]))
       | select(.change.actions == ["update"])
       | select(.change.before.delete_protection? == true and .change.after.delete_protection? != true)
       | 1)
    ] | add // 0
  ),
  # 7th surface (#5911): hcloud_server.* reboot-forcing IN-PLACE update.
  # A placement_group_id / server_type change → power-off reboot of the
  # RUNNING host with ZERO destroys → invisible to resource_deletes + the 6
  # Cloudflare nested clauses above. TYPE-scoped select (not address)
  # INTENTIONALLY covers BOTH hcloud_server.web AND hcloud_server.git_data
  # (git-data.tf) — git_data is not target-reachable today but a git_data
  # reboot (holds the LUKS git volume) is MORE disruptive, so
  # defense-in-depth. `location`/`datacenter` force a full REPLACE (actions
  # include "delete") → already caught by resource_deletes and NOT compared
  # here (a REPLACE never matches actions==["update"], so comparing them
  # would be dead code). Selecting ONLY actions==["update"] never
  # double-counts a REPLACE, never false-fires on a CREATE (web-2 add), and
  # never false-fires on a `moved` re-address (serializes as no-op). An
  # `after` value UNKNOWN at plan time (placement_group_id is a resource
  # reference → serialized into change.after_unknown, change.after.<attr>
  # absent → jq yields null) still trips (before != null) — errs SAFE
  # (availability friction, never a missed reboot). KNOWN-UNCOVERED: a future
  # reboot/power-cycle attr (rescue, iso) or a provider upgrade flipping a
  # ForceNew attr to in-place silently returns rupd=0; any new hcloud_server
  # argument must be consciously classified reboot/non-reboot (CODEOWNERS
  # coupling on server.tf + this filter).
  reboot_updates: (
    [ .resource_changes[]?
      | select(.type == "hcloud_server")
      | select(.change.actions == ["update"])
      | select(.change.before.placement_group_id != .change.after.placement_group_id
            or .change.before.server_type       != .change.after.server_type) ]
    | length
  ),
  # 8th surface (#6416): a pure `+ create` of an hcloud_server on the per-PR apply
  # path. INVISIBLE to every counter above — no delete (resource_deletes=0), no
  # nested-block shrinkage (nested_deletes=0), and not an ["update"]
  # (reboot_updates=0). Measured against tfplan-hcloud-server-create.json.
  #
  # HOW THE DRIFT HAPPENS: `-target` is transitive at the RESOURCE level
  # (verified, TF 1.10.5), so EVERY allow-listed resource referencing ANY
  # hcloud_server.web instance pulls the whole for_each map — web-2 included.
  # There are TWO such pullers, not one: cloudflare_record.app (dns.tf:16) AND
  # hcloud_firewall_attachment.web (firewall.tf:93). cloudflare_record.app is
  # UNREMOVABLE (it is the apex A record for app.soleur.ai), so the pull cannot
  # be broken by trimming the allow-list — it must be GUARDED here instead.
  # That transitive pull-in is `-target` SEMANTICS, not a resource bug.
  #
  # WHY IT MATTERS (#6416): the per-PR apply created soleur-web-2 but NOT its
  # hcloud_server_network attachment (not target-reachable), so the host booted
  # public-IP-only and could never reach zot. A `+ create` also boots WITHOUT a
  # firewall: hcloud provider 1.63.0 documents that hcloud_firewall_attachment
  # (unlike hcloud_server.firewall_ids) does NOT attach before first boot. Tunnel
  # topology + measured failure rates: ADR-114 (do not restate them here).
  #
  # TYPE-scoped to hcloud_server (not address) for the same defense-in-depth
  # reason reboot_updates is: it covers hcloud_server.git_data / .inngest /
  # .registry, not just hcloud_server.web. hcloud_volume was DROPPED from this
  # arm 2026-07-24 (#6919, T55): once var.web_hosts holds >1 key, a job's OWN
  # legitimate `hcloud_volume.workspaces[<newhost>]` create is a routine
  # for_each fan-out, not a host birth — counting it tripped a HALT whose
  # remediation text ("no -var image_name", ":latest", cloud-init stage=verify)
  # is written for hcloud_server ONLY. The #6416 failure mode is a HOST born
  # unattached; a volume-only create never births a serving host, so dropping it
  # loses no #6416 coverage. The retire path keeps its own ADDRESS-pinned volume
  # counters (web2_volume_destroyed etc.) below — unaffected by this narrowing.
  #
  # `index("create")`, NOT `== ["create"]`. This counts EVERY action shape that
  # BIRTHS a host: ["create"], ["delete","create"] (a -replace), and
  # ["create","delete"] (create_before_destroy). An earlier draft used the exact
  # form, reasoning "a -replace is already counted by resource_deletes → no
  # double-count". That reasoning is FALSE here, and dangerously so:
  # host_creates is NOT a term in the workflow's destroy_count sum, so there is
  # nothing to double-count against — the exactness bought nothing and cost the
  # guarantee. Worse, a -replace trips resource_deletes, and the destroy gate
  # then PRINTS "Add [ack-destroy] to acknowledge". An author acking a legitimate
  # sibling change (say a ruleset-rule removal in the same merge) would ack the
  # host rebirth through with it — and a reborn host has no
  # hcloud_server_network attach, which is #6416 reproducing THROUGH the guard
  # built to prevent it. The reboot_updates surface already learned this lesson
  # (#5911's steer says "do NOT add [ack-destroy]"); host REBIRTH must get the
  # same treatment. Caught at review by security-sentinel.
  #
  # Not double-counted in practice either: a -replace increments BOTH
  # resource_deletes (via index("delete")) and host_creates, but they are
  # evaluated by two INDEPENDENT gates — the HALT fires first and unconditionally,
  # so the destroy gate's count is never reached. MEASURED against
  # tfplan-hcloud-server-location-replace.json: resource_deletes=1,
  # host_creates=1 (T30).
  #
  # KNOWN-UNCOVERED (declared, not accidental): a create/delete of
  # hcloud_server_network against an EXISTING host is invisible to all 11
  # surfaces. The server create catches the born-unattached case that caused
  # #6416, but detaching a live host's private NIC would pass. That is the I1
  # runtime-precondition gap tracked in #6441, not a counter this filter can add.
  #
  # BACKWARD-COMPAT: additive key. The manual-rerun consumer that reads only
  # resource_deletes/nested_deletes/reboot_updates stays byte-unchanged.
  # host_creates is read by BOTH the `apply` job (#6416) and
  # apply-deploy-pipeline-fix.yml (#6718), and each evaluates its HALT OUTSIDE
  # the destroy_count sum — there is deliberately NO [ack-destroy] bypass on
  # either (a host create is never the right thing to type past on an unattended
  # per-PR apply, nor on a push path that passes no -var image_name; the dispatch
  # jobs that legitimately create/replace are separate jobs and do not read this
  # key). As of #6730 (ADR-145) web hosts DO have an automated birth path — the
  # `web-host-create` dispatch — but it is a separate job that does not read this
  # key at all: it sources its own INVERTED gate
  # (tests/scripts/lib/web-host-birth-gate.sh), which demands exactly one create OF
  # THE REQUESTED HOST plus zero destroys/reboots/out-of-scope changes. This HALT is
  # unchanged and still correct for every route that reaches it.
  host_creates: (
    [ .resource_changes[]?
      | select(.type == "hcloud_server")
      | select(.change.actions? | index("create")) ]
    | length
  ),

  # (#13300 review, CTO ruling R2) A CREATE of the Cloudflare tunnel or its config on the per-merge apply path.
  # The tunnel was recreated on the Soleur account by the #12931 tunnel phase (ADR-329 Decision 5), whose gated job
  # and state-reading predicate were deleted in the Phase 5 cleanup. A tunnel token reaches a host only through
  # create-time user_data, so a NEW tunnel here mints a tunnel no running cloudflared holds a token for, and the
  # config create points the deploy/ssh/registry hostnames at it: the deploy webhook and CI SSH go dark. A planned
  # create means state lost the entry (a state restore or `state rm`) or the ids moved; it is never routine.
  # `index("create")` counts ["create"], ["delete","create"] and ["create","delete"]: a replace births a new tunnel
  # too. Read OUTSIDE the destroy_count sum by the apply job, so `[ack-destroy]` cannot reach its HALT (a replace
  # also trips resource_deletes, and acking an unrelated delete would ack the rebirth with it). Only
  # `[skip-web-platform-apply]` bypasses it, by never reaching the step. Type-scoped, so a module or indexed address
  # counts. Residual (state restored to the OLD zone ids) is in ADR-329's 2026-12-02 amendment.
  tunnel_creates: (
    [ .resource_changes[]?
      | select(.type == "cloudflare_zero_trust_tunnel_cloudflared"
            or .type == "cloudflare_zero_trust_tunnel_cloudflared_config")
      | select((.change.actions? // []) | index("create")) ]
    | length
  ),

  # (#8705) apply-deploy-pipeline-fix.yml's only reader. That workflow's -targets reach
  # hcloud_server.web["web-1"], and through its user_data every credential the server's
  # templatefile reads (e.g. doppler_service_token.web_probes), so a pending rename of
  # such a credential plans as a replace INSIDE that workflow — which has no [ack-destroy]
  # path and does not re-fire the credential's SSH installers. Replacing its own
  # terraform_data resources is routine there; deleting or forgetting anything else is
  # never its job. Counted separately from resource_deletes for that reason.
  non_terraform_data_deletes: (
    [ .resource_changes[]?
      | select((.mode // "managed") == "managed")
      | select(.type != "terraform_data")
      | select((.change.actions // []) | any(. == "delete" or . == "forget")) ]
    | length
  ),

  # 9th surface (#7640 PR4b, plan AC72): the apex transition must never plan TWO
  # addresses at once.
  #
  # THE ONLY CLAUSE HERE THAT IS ABOUT STATE RATHER THAN TEXT. Cloudflare rejects
  # an A and a CNAME coexisting at one name (81053), so the cutover collapses the
  # transition onto ONE Terraform address and lets core serialise Delete->Create.
  # That holds only while the plan really is one address.
  #
  # THE PROPERTY IS "NOT TWO ADDRESSES", NOT "THE MOVE RESOLVED". An earlier
  # revision counted a `pages_apex` create whose `previous_address` was absent or
  # wrong. That is a PROXY for the hazard, and it is wrong in both directions:
  #
  #   - It MISSED a PR4a that merged without converging. State then holds four
  #     `github_pages` instances; the `moved` resolves the pinned one correctly
  #     (so `previous_address` is right and the proxy is satisfied) while the
  #     other three plan as separate deletes — four apex addresses in flight.
  #
  #   - It FIRED on the mid-replace recovery, which is the one moment the apex is
  #     already dark. A replace that dies between Delete and Create leaves state
  #     holding NEITHER address, so the re-run's `moved` no-ops and `pages_apex`
  #     plans as a bare create with no `previous_address`. There is no surviving
  #     A record to collide with — it is the correct, safe recovery — and the
  #     HALT blocked it with no `[ack-destroy]` bypass, while its own remediation
  #     text told the operator not to delete the `moved` block. Measured by the
  #     review panel against this filter: the recovery plan scored 1.
  #
  # Counting the CO-OCCURRENCE instead is both stricter and correct: it catches
  # the unconverged case the proxy missed, and admits the recovery the proxy
  # blocked. `[ack-destroy]` still cannot discriminate any of this — `destroy_count`
  # is 1 in the healthy plan and 1 in the orphaned one — which is why the consumer
  # HALTs on this counter ABOVE the ack rather than behind it.
  #
  # Permanently 0 once converged: a plan that does not birth `pages_apex` scores 0
  # whatever else it contains, so a one-time transition cannot block later applies.
  apex_move_orphans: (
    ([ .resource_changes[]?
       | select(.type == "cloudflare_record")
       | select(.name == "pages_apex")
       | select(.change.actions? | index("create")) ] | length) as $apex_create
    | ([ .resource_changes[]?
         | select(.type == "cloudflare_record")
         | select(.name == "github_pages")
         | select(.change.actions? | index("delete")) ] | length) as $sibling_delete
    | if $apex_create > 0 and $sibling_delete > 0 then $sibling_delete else 0 end
  ),

  # 10th surface (#7695), widened by #9377 decision A2: a LUKS PASSPHRASE ROTATION on the per-PR apply path.
  #
  # WIDENED TO THE WORKSPACES PAIRS (six addresses, luks_passphrase_addrs above). The web-class passphrase
  # (random_password.workspaces_luks_web and its Doppler copy) is -target-reachable from the per-merge apply, and
  # random_password.workspaces_luks (web-1's) entered that plan as a dependency of the web key copy before the swap
  # to an independent passphrase; its address stays listed after the swap as defense in depth, so a later change
  # that re-links it cannot rotate it silently. `[ack-destroy]` cannot discriminate a passphrase replace from any
  # other delete in the same merge, so the workspaces members get the same non-ackable treatment as the inngest
  # pair, and for the same reason: a rotated value leaves the LUKS header cut from the old one, no copy of the old
  # value survives (Terraform state keeps only the latest), and the host has no console. A CREATE of the
  # web-class and inngest passphrase halts as well; why those two addresses only is written once, at
  # luks_passphrase_create_halt_addrs above. Rotating a populated volume is a header
  # re-key (`cryptsetup luksChangeKey`) followed by an intentional state change under review, never a Terraform
  # replace; the apply job's HALT text says so.
  #
  # `random_password.inngest_redis_luks` and `doppler_secret.inngest_redis_luks_key` are BOTH in
  # the per-merge `-target=` allow-list, so a routine merge apply reaches them. A delete/replace
  # there mints a new passphrase while the LUKS header on the live volume is still cut from the
  # OLD one — the store is then unopenable, on a host with no SSH and no console, and the AOF it
  # holds is user prompts and agent output. There is no recovery: the OLD value is not
  # recoverable once state is overwritten (the state copy is the second copy).
  #
  # WHY IT NEEDS ITS OWN COUNTER RATHER THAN resource_deletes. A replace trips resource_deletes,
  # and the destroy gate then prints "Add [ack-destroy] to acknowledge" — so an author acking a
  # legitimate sibling change in the same merge acks the passphrase rotation through with it. That
  # is exactly the reasoning host_creates records for host REBIRTH, and it applies here with a
  # worse outcome: a reborn host is recoverable, a rotated header is not. Read OUTSIDE the
  # destroy_count sum, so `[ack-destroy]` cannot reach it.
  #
  # `update` OR `delete` OR `forget`, and NOT `create`.
  #
  # `update` WAS MISSING, and the comment below already claimed it was here. A Doppler-side
  # value change plans as a bare `["update"]` on the secret — no delete, no forget — so it scored
  # ZERO on every counter in this file, `destroy_count` stayed 0, and the apply never even reached
  # the ackable destroy gate, let alone this HALT. Measured on this repo's own rotation fixture
  # with the sibling random_password row removed:
  #     {"resource_deletes":0,"luks_passphrase_rotations":0}
  # That address is in the per-merge `-target=` list, so an unattended merge apply reaches it. The
  # result is a Doppler passphrase the live LUKS header was never cut from: the store is
  # unopenable on the next boot, on a host with no SSH and no console, and the OLD value is not
  # recoverable once state is overwritten (the state copy is the second copy). The parity claim below is now true rather than aspirational. A CREATE of the inngest passphrase HALTS
  # (#9879): the volume is already cut to LUKS and the recut route that made a first create legal is retired (#8285),
  # so a planned create means state lost the entry; a create of the Doppler copy alone stays legal (see
  # luks_passphrase_create_halt_addrs). `forget` IS counted: a Terraform 1.7+ state-drop
  # of the passphrase leaves the header cut from a value nothing records any more, which is the
  # stranding hazard wearing a different hat (the same note the retire counters carry at T49).
  # 11th surface (#7695 review F1): AN ENTRY WHOSE VERB SET CANNOT BE READ, AT ANY ADDRESS.
  #
  # I closed this shape at the two LUKS addresses and left the CLASS open everywhere else — the
  # instance fixed, the defect kept. `[] | any(...)` is `false` and `[] | index("delete")` is null,
  # so an entry with `"actions": []`, `before` populated and `after` null — the shape of a destroy —
  # is invisible to resource_deletes, host_creates, reboot_updates, apex_move_orphans, destroyed_at()
  # and every web2 retire counter. MEASURED on this filter before this counter existed, with three
  # such entries at hcloud_volume.inngest_redis, hcloud_server.web["web-1"] and
  # hcloud_volume.workspaces["web-2"]:
  #     {"plan_ok":true,"resource_deletes":0,"host_creates":0,"nested_deletes":0,
  #      "reboot_updates":0,"luks_passphrase_rotations":0}
  # Three destroys of sole-copy volumes — the Inngest AOF and every user's repository tree — read as
  # a clean plan. `destroy_count` is then 0, so `[ack-destroy]` is never even demanded and the apply
  # proceeds against the saved binary tfplan.
  #
  # This is NOT hypothetical and it is not new: gate-suite-harness.sh's own `rc_empty_actions`
  # docstring records a real 18-address birth plan that also carried hcloud_server.web["web-1"] with
  # `"actions": []` and `"after": null` — a destroy of the singleton behind app.soleur.ai — scoring
  # destroys=0, out_of_scope=0, and PASSING. The shape was measured in this repo and the general
  # remedy was never applied to this filter.
  #
  # `plan_gate_preamble.sh` closes exactly this for the GATE scripts via plan_gate_assert_classifiable;
  # it does not run on the workflow path, which is why the check has to exist here too.
  #
  # `[]` is the ONLY silent shape. `"actions": null`, a missing `.change`, and a scalar `.change` all
  # make jq exit non-zero, which `set -e` on the `counts=$(jq …)` assignment surfaces. This counter
  # covers the one that returns rc 0 with a well-formed all-zeros document.
  undecidable_entries: (
    [ .resource_changes[]?
      | select(((.change.actions | type) != "array") or ((.change.actions | length) == 0)) ]
    | length
  ),

  luks_passphrase_rotations: (
    [ .resource_changes[]?
      | select(IN(.address | strings | luks_passphrase_base; luks_passphrase_addrs[]))
      | select(
          # DECIDABILITY FIRST, then the verb set. `any(...)` over an empty array is `false`, so an
          # entry present at one of these six addresses with `"actions": []` — `before` populated,
          # `after` null, i.e. the shape of a destroy — scored ZERO here AND zero on
          # resource_deletes, and the apply never reached either gate. Measured on this filter
          # before the fix: {"luks_passphrase_rotations":0,"resource_deletes":0}. It is the only
          # degraded shape that stays silent; `"actions": null` and a missing `.change` both make
          # jq exit non-zero, which the apply surfaces. This is the same class #6997 closed for the
          # gate scripts via plan-gate-preamble.sh, which does not run on this workflow path.
          #
          # An entry AT THESE ADDRESSES whose verb set cannot be read is not evidence of safety, so
          # it counts. `["no-op"]` is decidable and legitimately scores 0 — it is the routine merge
          # reading — and so is a `["create"]` at any address NOT in luks_passphrase_create_halt_addrs (the
          # inngest and web-class Doppler copies, web-1's pair). A create of the web-class or inngest passphrase counts
          # (rationale at that list). The base address goes through luks_passphrase_base like the
          # membership test above, so an indexed or module-prefixed spelling counts too.
          ((.change.actions | type) != "array")
          or ((.change.actions | length) == 0)
          or (.change.actions | any(. == "update" or . == "delete" or . == "forget"))
          or (
            (.change.actions | any(. == "create"))
            and IN(.address | strings | luks_passphrase_base; luks_passphrase_create_halt_addrs[])
          )
        ) ]
    | length
  ),

  # 12th surface (PR A of #8211 / #12167, CTO ruling F1): a CHANGE TO THE RELAY HELLO-KEY PAIR on the per-merge apply path.
  # Same verb semantics as luks_passphrase_rotations just above, over relay_hello_key_addrs: `update` OR `delete` OR
  # `forget` counts, and so does ANY entry whose `previous_address` is a key address, whatever its verb (a `moved{}` plans
  # as `no-op` at the new address and takes the live entry off the address the HALT watches), an entry whose verb set cannot be read counts (decidability first: `any(...)` over `[]` is false),
  # a CREATE counts at relay_hello_key_create_halt_addrs only (the random_bytes; a lone create of the Doppler copy reads 0),
  # and `["no-op"]` reads 0, the routine merge shape once the key exists. Matched through luks_passphrase_base because the
  # real addresses are `[0]`-indexed. Read OUTSIDE the destroy_count sum by the apply job, so `[ack-destroy]` cannot
  # reach its HALT: a replace also trips resource_deletes, and acking an unrelated delete in the same merge would ack the
  # key replace through with it. A replace is a relay outage (the hosts disagree on the signing key), recoverable only by
  # restoring the previous value, which Terraform state no longer holds once overwritten.
  relay_hello_key_changes: (
    [ .resource_changes[]?
      # A state MOVE (`moved{}`) off a key address plans as `["no-op"]` at the NEW address with the key address in
      # previous_address: the live entry leaves the address the HALT watches. Counted whatever the verb. Built as a
      # boolean array so an absent previous_address yields `false`, never `empty` (which would drop the entry).
      | select(
          IN(.address | strings | luks_passphrase_base; relay_hello_key_addrs[])
          or ([ (.previous_address? // empty) | strings | luks_passphrase_base
                | IN(.; relay_hello_key_addrs[]) ] | any)
        )
      | select(
          ([ (.previous_address? // empty) | strings | luks_passphrase_base
             | IN(.; relay_hello_key_addrs[]) ] | any)
          or ((.change.actions | type) != "array")
          or ((.change.actions | length) == 0)
          or (.change.actions | any(. == "update" or . == "delete" or . == "forget"))
          or (
            (.change.actions | any(. == "create"))
            and IN(.address | strings | luks_passphrase_base; relay_hello_key_create_halt_addrs[])
          )
        ) ]
    | length
  ),

  # git_data_volume_changes (#14762, ADR-282): create, delete, forget, a move off the address, or an unreadable action
  # list at the git-data LUKS volume. An UPDATE is this path's one legitimate verb there and is not counted. A create
  # means state lost the volume (or it is gone): the merge would birth a BLANK one, which first boot formats and which
  # then reads as a healthy, empty store. Read by the `apply` job OUTSIDE the destroy_count sum ([ack-destroy] cannot reach it).
  git_data_volume_changes: (
    [ .resource_changes[]?
      | select(
          ([ (.previous_address? // empty) | strings | luks_passphrase_base | IN(.; git_data_volume_addrs[]) ] | any)
          or (
            IN(.address | strings | luks_passphrase_base; git_data_volume_addrs[])
            and (((.change.actions | type) != "array") or ((.change.actions | length) == 0)
                 or (.change.actions | any(. == "create" or . == "delete" or . == "forget")))
          )
        ) ]
    | length
  ),

  # --- web-2 RETIRE counters (#6538) -------------------------------------
  # Read ONLY by web2_retire_gate (tests/scripts/lib/web2-retire-gate.sh) against
  # the B6.2 operator-local 5-target plan. BACKWARD-COMPAT: additive keys; the
  # apply / manual-rerun consumers are unchanged.
  #
  # EXACT-EQUALITY membership via IN(...) — NOT
  # `inside`/array-`contains`, which do SUBSTRING matching and would false-match
  # a bare `hcloud_server.web`. "forget" IS counted here: a `removed{}` state-drop
  # on any out-of-set address is an out-of-scope change.
  web2_retire_out_of_scope_changes: (
    [ .resource_changes[]?
      | select(.change.actions? | any(. == "create" or . == "update" or . == "delete" or . == "forget"))
      | select(IN(.address; web2_retire_allow[]) | not) ]
    | length
  ),
  # Four NAMED per-address destroy counters, not a bare `length == 4` — the gate
  # must know WHICH resources are going, not how many (T42/T45).
  web2_server_destroyed:             destroyed_at("hcloud_server.web[\"web-2\"]"),
  web2_server_network_destroyed:     destroyed_at("hcloud_server_network.web[\"web-2\"]"),
  web2_volume_attachment_destroyed:  destroyed_at("hcloud_volume_attachment.workspaces[\"web-2\"]"),
  web2_volume_destroyed:             destroyed_at("hcloud_volume.workspaces[\"web-2\"]"),
  # The firewall attachment must UPDATE (drop web-2 from server_ids), never DELETE
  # (that strips web-1's firewall). Split into two counters rather than one
  # `_ok` boolean so the gate can require deletes==0 STRICTLY while keeping
  # updates retry-tolerant (<=1): on a retry the attachment may already be
  # updated, yielding 0 — which must not fail closed.
  retire_firewall_attachment_updates: (
    [ .resource_changes[]?
      | select(.address == "hcloud_firewall_attachment.web")
      | select(.change.actions == ["update"]) ]
    | length
  ),
  retire_firewall_attachment_deletes: (
    [ .resource_changes[]?
      | select(.address == "hcloud_firewall_attachment.web")
      | select(.change.actions? | index("delete")) ]
    | length
  )  ,
  # G1 PR-2 (#9294, ADR-241 D10; Ruled by CTO agent, 2026-10-23). The deploy webhook's Access policy admits
  # the ids in local.deploy_service_token_ids; a wrong id in the single `include` block locks the deploy
  # channel out at Access, and nothing above can see it: cf_access_policy_include_count counts BLOCKS (an
  # id swap inside the one block counts 0) and an in-place update is not a delete. These three counters are
  # evaluated by the workflow OUTSIDE the destroy_count sum, so `[ack-destroy]` cannot reach them.
  #
  # deploy_policy_changes: a gated policy or app entry is anything but exactly ["no-op"]. An ABSENT deploy
  # policy counts as 1 (it is always in the -target list, so an absent entry is a changed plan shape); the
  # per-merge -target coverage (terraform-target-parity.test.ts) keeps the others in the plan. The only
  # acknowledgeable changes: an in-place update in the committed shape, or the birth of a per-host deploy pair
  # (access_birth_addrs), carrying [ack-deploy-policy].
  deploy_policy_changes: (
    (if ([ .resource_changes[]? | select(.address == deploy_policy_addr) ] | length) == 0 then 1 else 0 end)
    + (if ([ .resource_changes[]? | select(.address == ci_ssh_policy_addr) ] | length) == 0 then 1 else 0 end)
    + ([ .resource_changes[]?
         | select(IN(.address; access_gated_addrs[]))
         | select(.change.actions != ["no-op"]) ] | length)
  ),
  # deploy_policy_unsafe: never acknowledgeable, this is the lockout shape. A gated policy that would be
  # created (outside access_birth_addrs), deleted, forgotten or replaced, or whose planned update leaves its include other than ONE block
  # bound to its own committed reference (the deploy/ci_ssh ones: the planned id list must EQUAL `--argjson ids` /
  # `--argjson ci_ssh_ids`, the lists committed in tunnel.tf), sets any include key but service_token, or a decision
  # other than non_identity. access_family_unsafe adds every Access app/policy change outside the address allowlist
  # and a gated app off its committed shape.
  deploy_policy_unsafe: (
    . as $plan
    | ($ARGS.named.ids // null) as $ids
    | ($ARGS.named.ci_ssh_ids // null) as $ci_ssh_ids
    | ([ .resource_changes[]?
         | select(IN(.address; access_policy_addrs[]))
         | select(access_policy_unsafe($plan; $ids; $ci_ssh_ids)) ] | length)
      + access_family_unsafe
  ),
  # access_token_stray_forgets: a forget of an Access service token other than the deploy (#9294 G1) or
  # ci_ssh (#10582 G1b) tokens forgotten on purpose (registry_push is another credential and stays blocked).
  # Once a forget has applied, the `removed` tombstone yields no plan entry, so the permanent rule needs no maintenance.
  access_token_stray_forgets: (
    [ .resource_changes[]?
      | select(.type == "cloudflare_zero_trust_access_service_token")
      | select((.change.actions? // []) | any(. == "forget"))
      | select(.address != "cloudflare_zero_trust_access_service_token.deploy"
               and .address != "cloudflare_zero_trust_access_service_token.ci_ssh") ]
    | length
  )
}
