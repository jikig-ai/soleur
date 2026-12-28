#!/usr/bin/env bash
# Tests for tests/scripts/lib/destroy-guard-filter-web-platform.jq (used
# inline by .github/workflows/apply-web-platform-infra.yml "Terraform plan
# (allow-list, non-SSH resources only)" step). Closes #4419 (sibling of
# #4420 — the github-infra widening).
#
# Six nested-block Cloudflare surfaces plus one reboot-update surface are
# covered:
#   1. cloudflare_ruleset.*                              .rules
#   2. cloudflare_zero_trust_tunnel_cloudflared_config.* .config[0].ingress_rule
#   3. cloudflare_zone_settings_override.*               .settings[0].security_header
#   4. cloudflare_notification_policy.*                  .email_integration
#   5. cloudflare_zero_trust_access_policy.*             .include
#   6. cloudflare_list.*                                 .item (#8364)
#   7. hcloud_server.* reboot-forcing in-place update    placement_group_id /
#                                                        server_type (#5911)
#   8. relay hello-key pair (PR A of #8211 / #12167, F1)  relay_hello_key_changes:
#                                                        random_bytes.proxy_hello_hmac +
#                                                        doppler_secret.proxy_hello_hmac_key,
#                                                        rows T66a-T66o (15; floor tally at the foot)
#   9. tunnel create (#13300 review, CTO ruling R2)       tunnel_creates: any "create" at
#                                                        cloudflare_zero_trust_tunnel_cloudflared(_config),
#                                                        rows T68a-T68c (3)
#  10. git-data LUKS volume (#14762, ADR-282)            git_data_volume_changes: create/delete/forget/move at
#                                                        hcloud_volume.git_data_luks; a protection lift counts in
#                                                        nested_deletes. Rows T69a-T69d (4)
#
# Deterministic; no network. Uses synthesized fixtures plus one captured
# real `terraform show -json` baseline (redacted).
#
# Re-capturing `tfplan-web-platform-real-baseline.json` (e.g. after a
# provider upgrade trips T10) MUST use the canonical Doppler triplet
# (separate AWS_* exports + --name-transformer tf-var) per
# 2026-05-09-drift-runbook-canonical-tf-invocation-and-fresh-plan.md:
#   cd apps/web-platform/infra
#   ssh-keygen -t ed25519 -f /tmp/ci_ssh_key -N "" -q  # ephemeral; HCL file() at plan time
#   doppler run -p soleur -c prd_terraform -- terraform init -input=false
#   # Targets are the source-of-truth in apply-web-platform-infra.yml.
#   # Extract via:
#   TARGETS=$(awk '/^[[:space:]]*-target=/ { gsub(/\\$/, ""); gsub(/^[[:space:]]+/, ""); print }' \
#               ../../../.github/workflows/apply-web-platform-infra.yml | tr '\n' ' ')
#   AWS_ACCESS_KEY_ID=$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain) \
#   AWS_SECRET_ACCESS_KEY=$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain) \
#     doppler run -p soleur -c prd_terraform --name-transformer tf-var -- \
#       terraform plan -no-color -input=false -out=/tmp/tfplan \
#         -var="ssh_key_path=/tmp/ci_ssh_key.pub" $TARGETS
#   terraform show -json /tmp/tfplan > /tmp/raw.json
#   # MANDATORY redaction. Three secret-leak surfaces past `.variables`:
#   #   (1) .output_changes[*].before/after when .{before,after}_sensitive=true
#   #       — Cloudflare Access service-token client_secret (bare hex, no prefix),
#   #         Cloudflare Tunnel connector token (base64 of {a,t,s} JSON),
#   #         BetterStack heartbeat URL with path-segment auth, etc. The sentinel
#   #         regex below is BLIND to bespoke unprefixed token shapes; the only
#   #         reliable scrub is by Terraform's own sensitive-flag.
#   #   (2) .resource_changes[].change.{before,after} for sensitive-type
#   #         resources (doppler_secret.value, tls_private_key.private_key_pem,
#   #         random_id.{b64_*,hex}, github_actions_secret.plaintext_value).
#   #   (3) .planned_values / .prior_state mirror the same fields.
#   # The filter only consumes .resource_changes[].change.actions and the
#   # path-specific nested counts on the 6 vulnerable Cloudflare types — every
#   # other key is dead weight.
#   jq 'del(.variables, .planned_values, .prior_state, .configuration,
#          .relevant_attributes)
#       | (.output_changes // {}) |= with_entries(
#           if (.value.before_sensitive == true or .value.after_sensitive == true)
#           then .value.before = null | .value.after = null | .value.after_unknown = false
#           else . end)
#       | .resource_changes |= map(
#           if (.type | IN("doppler_secret","tls_private_key","random_id",
#                          "github_actions_secret","doppler_service_token",
#                          "cloudflare_zero_trust_access_service_token",
#                          "cloudflare_zero_trust_tunnel_cloudflared",
#                          "betteruptime_heartbeat"))
#           then .change.before = null | .change.after = null
#                | .change.after_unknown = {}
#                | .change.before_sensitive = false | .change.after_sensitive = false
#           else . end)' /tmp/raw.json \
#     > tests/scripts/fixtures/tfplan-web-platform-real-baseline.json
#   # Verify no secret bytes survive (extended sentinel covers Cloudflare /
#   # Doppler / Resend / Sentry bespoke shapes beyond the pre-#4419 set;
#   # MUST still hand-review the resulting JSON for tenancy identifiers the
#   # operator wants stripped — zone_id, account_id, tunnel_id):
#   ! grep -qE 'BEGIN [A-Z ]*PRIVATE KEY|ghp_|ghs_|github_pat_|sbp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|sk_(test|live)_[a-zA-Z0-9]{24,}|sntrys_|dp\.st\.|re_[A-Za-z0-9]{16,}' \
#       tests/scripts/fixtures/tfplan-web-platform-real-baseline.json
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FILTER="$REPO_ROOT/tests/scripts/lib/destroy-guard-filter-web-platform.jq"
FIXTURES="$REPO_ROOT/tests/scripts/fixtures"
# The web-2 RETIRE gate (#6538) is an EXTRACTED, SOURCED shell function (AC5/AC6) —
# this test calls it DIRECTLY (not a re-derived inline copy), so the bytes the
# operator runs are the bytes under test.
#
# It is graded against web2_retire_allow, which REQUIRES hcloud_volume.workspaces
# ["web-2"] because destroying the data volume IS the retirement. An allow-set is
# specific to ONE operation's contract; the sibling recreate gate that encoded the
# opposite contract (preserve the volume) was deleted with the dispatch sweep
# (#6575, 2026-07-20). Never grade one operation's plan against another's set.
WEB2_RETIRE_GATE_LIB="$REPO_ROOT/tests/scripts/lib/web2-retire-gate.sh"
# shellcheck source=tests/scripts/lib/web2-retire-gate.sh
source "$WEB2_RETIRE_GATE_LIB"
pass=0; fail=0

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then
    pass=$((pass + 1))
    echo "[ok] $label"
  else
    fail=$((fail + 1))
    echo "[FAIL] $label $detail" >&2
  fi
}

# INSTRUMENT SELF-TEST (ADR-193). Drive BOTH arms once each and refuse to
# continue unless both counters moved.
#
# The anti-vacuity floor below counts `pass + fail`, i.e. this helper's own
# counters — so it backstops DELETION and is blind to DISARMING. Measured by the
# review panel: rewriting `_report`'s body to `pass=$((pass + 1)); echo "[ok] …"`
# left this suite reporting `56 passed, 0 failed` with every verdict routed to
# the PASS arm and the floor satisfied. A mis-routing helper cannot move both
# counters, which is what this catches and the floor cannot.
_p0=$pass; _f0=$fail
_report "instrument self-test: the PASS arm records" ok
_report "instrument self-test: the FAIL arm records (EXPECTED — subtracted)" FAIL
if [[ "$pass" -ne $((_p0 + 1)) || "$fail" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test: _report did not route both arms (pass %d->%d, fail %d->%d)\n' \
    "$_p0" "$pass" "$_f0" "$fail" >&2
  exit 2
fi
pass=$((pass - 1)); fail=$((fail - 1))

# Mirror the workflow's bash pipeline exactly. Returns
# "rdel:ndel:rupd:dcount:rc". Byte-identical to apply-web-platform-infra.yml's
# regex.
_run_gate() {
  local fixture="$1" head_msg="$2"
  local counts rdel ndel rupd dcount ack rc=0
  if ! counts=$(jq -f "$FILTER" < "$fixture" 2>/dev/null); then
    echo "ERROR:ERROR:ERROR:ERROR:99"
    return
  fi
  rdel=$(echo "$counts" | jq -r '.resource_deletes')
  ndel=$(echo "$counts" | jq -r '.nested_deletes')
  rupd=$(echo "$counts" | jq -r '.reboot_updates')
  if [[ ! "$rdel" =~ ^[0-9]+$ ]] || [[ ! "$ndel" =~ ^[0-9]+$ ]] || [[ ! "$rupd" =~ ^[0-9]+$ ]]; then
    echo "PARSE:PARSE:PARSE:PARSE:1"
    return
  fi
  dcount=$((rdel + ndel + rupd))
  ack=false
  if [[ "$head_msg" =~ (^|$'\n')\[ack-destroy\]($|$'\n') ]]; then
    ack=true
  fi
  if [[ "$dcount" -gt 0 ]] && [[ "$ack" != "true" ]]; then
    rc=1
  fi
  echo "$rdel:$ndel:$rupd:$dcount:$rc"
}

# 8th surface (#6416): the `host_creates` HALT. Deliberately a SECOND, SEPARATE
# rc source rather than a 6th field threaded through _run_gate, for two reasons:
#
#   1. _run_gate's "$rdel:$ndel:$rupd:$dcount:$rc" string encodes the ack
#      semantics (rc=1 iff dcount>0 && !ack). The host_creates HALT is
#      ack-INDEPENDENT and sits OUTSIDE the destroy_count sum, so it cannot be
#      expressed by that rc at all — it needs its own.
#   2. Widening the string would touch ~54 counter-string assertions across
#      T1–T28 for zero added signal: host_creates is 0 in every one of them.
#
# Mirrors apply-web-platform-infra.yml's host_creates block exactly. Takes NO
# head_msg parameter — that absence IS the ack-independence, structurally: the
# workflow's HALT never reads HEAD_MSG. T29b proves it against a live
# [ack-destroy] message. Returns "hc:rc".
_run_host_creates_gate() {
  local fixture="$1"
  local counts hc rc=0
  if ! counts=$(jq -f "$FILTER" < "$fixture" 2>/dev/null); then
    echo "ERROR:99"
    return
  fi
  hc=$(echo "$counts" | jq -r '.host_creates')
  # Fail-closed numeric validation: an empty value from a jq failure would
  # silently evaluate false in the `-gt 0` test and let a host create slip past.
  if [[ ! "$hc" =~ ^[0-9]+$ ]]; then
    echo "PARSE:1"
    return
  fi
  if [[ "$hc" -gt 0 ]]; then
    rc=1
  fi
  echo "$hc:$rc"
}

# 10th surface (#7695): the `luks_passphrase_rotations` HALT. Same shape and same reasoning as
# _run_host_creates_gate above — a SECOND, ack-INDEPENDENT rc source, taking no head_msg
# parameter, because the workflow's HALT never reads HEAD_MSG. Returns "lr:rc".
_run_luks_rotation_gate() {
  local fixture="$1"
  local counts lr rc=0
  if ! counts=$(jq -f "$FILTER" < "$fixture" 2>/dev/null); then
    echo "ERROR:99"
    return
  fi
  lr=$(echo "$counts" | jq -r '.luks_passphrase_rotations')
  if [[ ! "$lr" =~ ^[0-9]+$ ]]; then
    echo "PARSE:1"
    return
  fi
  if [[ "$lr" -gt 0 ]]; then
    rc=1
  fi
  echo "$lr:$rc"
}

if [[ ! -f "$FILTER" ]]; then
  echo "ERROR: $FILTER does not exist — RED phase expected this." >&2
  exit 1
fi

# T1: cloudflare_ruleset rule removal trips guard (the ACME carve-out
# regression shape; rules 13 → 12).
t_ruleset_rule_removal_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-ruleset-rule-removal.json" "feat: trim redirects")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T1 cloudflare_ruleset.rules removal trips guard (rdel=0 ndel=1 rupd=0 dcount=1 rc=1)" ok
  else
    _report "T1 cloudflare_ruleset.rules removal trips guard" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# T2: cloudflare_zero_trust_tunnel ingress_rule removal trips guard
# (SSH ingress shape; would brick CI deploy pipeline).
t_tunnel_ingress_removal_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-tunnel-ingress-removal.json" "feat: prune ssh ingress")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T2 cloudflare_zero_trust_tunnel ingress_rule removal trips guard" ok
  else
    _report "T2 cloudflare_zero_trust_tunnel ingress_rule removal trips guard" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# T3: cloudflare_zone_settings_override security_header removal trips
# guard (HSTS off; single-block-shrinkage variant).
t_zone_settings_header_removal_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-zone-settings-header-removal.json" "feat: drop HSTS")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T3 cloudflare_zone_settings_override security_header removal trips guard" ok
  else
    _report "T3 cloudflare_zone_settings_override security_header removal trips guard" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# T4: cloudflare_notification_policy email_integration removal trips guard.
t_notification_email_removal_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-notification-integration-removal.json" "feat: silence expiry alerts")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T4 cloudflare_notification_policy email_integration removal trips guard" ok
  else
    _report "T4 cloudflare_notification_policy email_integration removal trips guard" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# T5: cloudflare_zero_trust_access_policy include removal trips guard.
t_access_policy_include_removal_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-access-policy-include-removal.json" "feat: empty access policy")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T5 cloudflare_zero_trust_access_policy include removal trips guard" ok
  else
    _report "T5 cloudflare_zero_trust_access_policy include removal trips guard" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# T61: cloudflare_list item removal trips guard (#8364 — the 6th nested
# surface). legal_redirects carries the whole bulk-redirect set; an item
# leaving the array strands that legacy URL's edge 301 with no resource
# delete and no reboot. items 3 → 2.
t_list_item_removal_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-list-item-removal.json" "feat: drop a bulk redirect")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T61 cloudflare_list.item removal trips guard (rdel=0 ndel=1 rupd=0 dcount=1 rc=1)" ok
  else
    _report "T61 cloudflare_list.item removal trips guard" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# T62: item ADDITION (the control arm — before=2, after=3) must NOT page the
# destroy guard: select(. > 0) filters growth, dcount=0. Derived from the
# removal fixture by swapping change.before/change.after, so the only variable
# between T61 and this arm is the direction of the diff.
t_list_item_addition_passes() {
  local tmp; tmp=$(mktemp)  # lint-trap-ownership: ok — rm -f inline below; single tmp, no exit between alloc and cleanup; bounded (matches T55's pattern, #6734)
  jq '.resource_changes[].change |= (. as $c | .before = $c.after | .after = $c.before)' \
    "$FIXTURES/tfplan-cf-list-item-removal.json" > "$tmp"
  local out; out=$(_run_gate "$tmp" "feat: add a bulk redirect")
  rm -f "$tmp"
  if [[ "$out" == "0:0:0:0:0" ]]; then
    _report "T62 cloudflare_list item addition is ignored (rdel=0 ndel=0)" ok
  else
    _report "T62 cloudflare_list item addition is ignored" fail "got '$out' want '0:0:0:0:0'"
  fi
}

# T6: no-changes plan passes silently.
t_no_changes_passes() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-web-platform-no-changes.json" "feat: docs only")
  if [[ "$out" == "0:0:0:0:0" ]]; then
    _report "T6 no-changes plan passes (rdel=0 ndel=0 rupd=0 dcount=0 rc=0)" ok
  else
    _report "T6 no-changes plan passes" fail "got '$out' want '0:0:0:0:0'"
  fi
}

# T7: resource-level delete on cloudflare_ruleset — no double-count by
# nested clause (select(.. | not) guard). rdel=1, ndel=0.
t_ruleset_resource_delete_no_double_count() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-ruleset-resource-delete.json" "feat: drop allowlist_ai_crawlers ruleset")
  if [[ "$out" == "1:0:0:1:1" ]]; then
    _report "T7 cloudflare_ruleset resource-delete: no nested double-count" ok
  else
    _report "T7 cloudflare_ruleset resource-delete: no nested double-count" fail "got '$out' want '1:0:0:1:1'"
  fi
}

# T8: mixed plan (1 resource-delete + 1 nested removal across different
# resources) — both counters increment, dcount=2.
t_mixed_delete_and_nested() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-web-platform-mixed.json" "feat: drop www + trim cache rules")
  if [[ "$out" == "1:1:0:2:1" ]]; then
    _report "T8 mixed resource-delete + nested removal sum to 2" ok
  else
    _report "T8 mixed resource-delete + nested removal sum to 2" fail "got '$out' want '1:1:0:2:1'"
  fi
}

# T9: rule ADDITION (before=12, after=13) — select(. > 0) filters
# additions, dcount=0.
t_ruleset_rule_addition_passes() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-ruleset-rule-addition.json" "feat: add /legal/dpa redirect")
  if [[ "$out" == "0:0:0:0:0" ]]; then
    _report "T9 cloudflare_ruleset rule addition is ignored (rdel=0 ndel=0)" ok
  else
    _report "T9 cloudflare_ruleset rule addition is ignored" fail "got '$out' want '0:0:0:0:0'"
  fi
}

# T65 (ADR-321 items 10 and 13, #10479): the origin-TLS rules were ALWAYS PRESENT until the cleanup, and only `enabled` toggled,
# because the documented rollback was a workflow_dispatch apply and `github.event.head_commit.message` is EMPTY there, so a rule
# REMOVAL (nested_deletes >= 1) can never be acked on that path. These fixtures are REAL `terraform plan` + `terraform show -json`
# documents (provider config stripped), planned against a prior state built from the "before" configuration's own planned values
# (no live apply, no credentials); the filter under test is the real one. Empty head message = a dispatch. The five toggle
# fixtures and the dynamic-block hazard are kept as historical filter regressions after the cleanup.
#
# tfplan-origin-tls-cleanup.json was REGENERATED 2026-11-13 for the cleanup PR as an offline real plan: Terraform 1.9.8 with
# cloudflare/cloudflare 4.52.7 from the local plugin cache (`init -plugin-dir`, no registry), a scratch root holding only
# cloudflare_ruleset.seo_config_settings with a dummy token and zone id. "before" = the pre-cleanup 5-rule list with both
# ORIGIN-TLS rules enabled, planned from empty state; the prior state is that plan's `after` with synthetic rule ids filled
# in; "after" = this PR's 3-rule list, planned against it with -refresh=false; only format_version, terraform_version and
# resource_changes are kept. The filter reads counts only, so T65 also asserts the fixture's `after` shape (3 rules, the
# dcb85b75 rule strict on the app host): that row anchors Guard 1 of the cleanup plan to the plan Terraform actually produced.
t_origin_tls_rules_toggle_not_remove() {
  local n out want
  for spec in \
    "merge:tfplan-origin-tls-merge.json:0:0:0:0:0:the merge adds ONE disabled rule to the live four-rule list" \
    "flip-on:tfplan-origin-tls-flip-on.json:0:0:0:0:0:flip on = enabled false->true in place" \
    "rollback:tfplan-origin-tls-rollback.json:0:0:0:0:0:ROLLBACK = enabled true->false in place, acceptable on a dispatch" \
    "canary-off:tfplan-origin-tls-canary-off.json:0:0:0:0:0:canary off = enabled true->false in place" \
    "canary-off-strict-on:tfplan-origin-tls-canary-off-strict-on.json:0:0:0:0:0:canary off while strict stays on"; do
    IFS=: read -r n f a b c d e label <<<"$spec"
    out=$(_run_gate "$FIXTURES/$f" "")
    want="$a:$b:$c:$d:$e"
    if [[ "$out" == "$want" ]]; then _report "T65 origin-TLS $n: $label (dispatch, empty message -> $want)" ok
    else _report "T65 origin-TLS $n: $label" fail "got '$out' want '$want'"; fi
  done
  # The cleanup change REMOVES two rules: a deliberate, reviewed removal that needs a PUSH apply whose merge commit acks it.
  out=$(_run_gate "$FIXTURES/tfplan-origin-tls-cleanup.json" "")
  if [[ "$out" == "0:2:0:2:1" ]]; then _report "T65 origin-TLS cleanup (-2 rules) is REFUSED without an ack (0:2:0:2:1)" ok
  else _report "T65 origin-TLS cleanup refused without ack" fail "got '$out' want '0:2:0:2:1'"; fi
  out=$(_run_gate "$FIXTURES/tfplan-origin-tls-cleanup.json" $'chore: cleanup\n\n[ack-destroy]\n')
  if [[ "$out" == "0:2:0:2:0" ]]; then _report "T65 origin-TLS cleanup passes with an [ack-destroy] line on a push (0:2:0:2:0)" ok
  else _report "T65 origin-TLS cleanup acked" fail "got '$out' want '0:2:0:2:0'"; fi
  out=$(jq -r '.resource_changes[] | select(.address == "cloudflare_ruleset.seo_config_settings") | .change
    | [(.after.rules | length),
       ([.after.rules[] | select(.ref == "dcb85b75bc3c4f4aa2a8c13a080bf854")
         | "\(.action_parameters[0].ssl)|\(.expression)|\(.enabled)"] | join(","))] | map(tostring) | join(":")' \
    "$FIXTURES/tfplan-origin-tls-cleanup.json" 2>/dev/null)
  want='3:strict|(http.host eq "app.soleur.ai")|true'
  if [[ "$out" == "$want" ]]; then _report "T65 origin-TLS cleanup fixture: after = 3 rules, the dcb85b75 rule strict on (http.host eq \"app.soleur.ai\")" ok
  else _report "T65 origin-TLS cleanup fixture after-shape" fail "got '$out' want '$want'"; fi
  # The hazard the always-present shape avoids: the first design (dynamic blocks) rolled back by REMOVING a rule.
  out=$(_run_gate "$FIXTURES/tfplan-origin-tls-old-dynamic-rollback.json" "")
  if [[ "$out" == "0:1:0:1:1" ]]; then _report "T65 origin-TLS dynamic-block rollback (-1 rule) is REFUSED on a dispatch (0:1:0:1:1): the hazard" ok
  else _report "T65 origin-TLS dynamic-block rollback hazard" fail "got '$out' want '0:1:0:1:1'"; fi
}

# T10: regression anchor against captured real baseline plan.
t_real_baseline_zero() {
  if [[ ! -f "$FIXTURES/tfplan-web-platform-real-baseline.json" ]]; then
    _report "T10 captured real baseline yields destroy_count=0 (regression anchor)" fail \
      "fixture missing — operator must capture per file-header procedure"
    return
  fi
  local out; out=$(_run_gate "$FIXTURES/tfplan-web-platform-real-baseline.json" "")
  if [[ "$out" == "0:0:0:0:0" ]]; then
    _report "T10 captured real baseline yields destroy_count=0 (regression anchor)" ok
  else
    _report "T10 captured real baseline yields destroy_count=0 (regression anchor)" fail "got '$out' want '0:0:0:0:0'"
  fi
}

# T11: nested removal + [ack-destroy] line allows through.
t_ack_destroy_allows_nested() {
  local msg
  msg=$'feat: prune redirects\n\n[ack-destroy]\n\nRefs #4419.'
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-ruleset-rule-removal.json" "$msg")
  if [[ "$out" == "0:1:0:1:0" ]]; then
    _report "T11 [ack-destroy] line allows nested removal through (rc=0)" ok
  else
    _report "T11 [ack-destroy] line allows nested removal through" fail "got '$out' want '0:1:0:1:0'"
  fi
}

# T12: [ack-destroy] as substring mid-line (NOT line-anchored) must NOT
# satisfy the gate. Pins the (^|\n)\[ack-destroy\]($|\n) regex.
t_ack_destroy_substring_rejected() {
  local msg="chore: discuss [ack-destroy] policy inline"
  local out; out=$(_run_gate "$FIXTURES/tfplan-cf-ruleset-rule-removal.json" "$msg")
  if [[ "$out" == "0:1:0:1:1" ]]; then
    _report "T12 [ack-destroy] substring (not line-anchored) is rejected (rc=1)" ok
  else
    _report "T12 [ack-destroy] substring (not line-anchored) is rejected" fail "got '$out' want '0:1:0:1:1'"
  fi
}

# ---------------------------------------------------------------------------
# 7th surface (#5911): hcloud_server.* reboot-forcing in-place `update`.
# `placement_group_id` / `server_type` change → power-off reboot of the
# RUNNING host with ZERO destroys — invisible to resource_deletes + the 6
# Cloudflare nested clauses. reboot_updates (rupd) counts these. Reuses the
# same `[ack-destroy]` gate (no new token; regex-parity still 6 sites).
# ---------------------------------------------------------------------------

# T13: SINGLETON hcloud_server.web placement_group_id 0 → 987654 in-place
# update trips the guard (rupd=1). Live pre-migration shape (placement-group
# `moved` not yet operator-consumed).
t_hcloud_placement_group_update_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-placement-group-update.json" "feat: pin web to placement group")
  if [[ "$out" == "0:0:1:1:1" ]]; then
    _report "T13 hcloud_server.web placement_group_id update trips guard (rdel=0 ndel=0 rupd=1 dcount=1 rc=1)" ok
  else
    _report "T13 hcloud_server.web placement_group_id update trips guard" fail "got '$out' want '0:0:1:1:1'"
  fi
}

# T14: after-unknown placement_group_id (resource-reference resolved
# same-plan: after.placement_group_id absent, value in after_unknown, before
# = 0). `0 != null` still trips (errs SAFE — an unknown `after` never yields a
# missed reboot). for_each ["web-1"] shape.
t_hcloud_placement_group_after_unknown_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-placement-group-after-unknown.json" "feat: rewire placement group")
  if [[ "$out" == "0:0:1:1:1" ]]; then
    _report "T14 hcloud_server placement_group_id after-unknown still trips (0 != null)" ok
  else
    _report "T14 hcloud_server placement_group_id after-unknown still trips" fail "got '$out' want '0:0:1:1:1'"
  fi
}

# T15: server_type cx33 → cx43 in-place update (multi-attr: labels also
# change) trips the guard. Pins that detection keys off the reboot-attr diff
# even when a non-reboot attr also changes.
t_hcloud_server_type_update_trips() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-type-update.json" "feat: resize web to cx43")
  if [[ "$out" == "0:0:1:1:1" ]]; then
    _report "T15 hcloud_server server_type update trips guard (multi-attr)" ok
  else
    _report "T15 hcloud_server server_type update trips guard" fail "got '$out' want '0:0:1:1:1'"
  fi
}

# T16: location change forces a REPLACE (actions ["delete","create"]) —
# counted by resource_deletes (rdel=1), NOT double-counted by the reboot
# clause (rupd=0). The invariant-not-proxy anchor.
t_hcloud_location_replace_no_double_count() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-location-replace.json" "feat: move web to fsn1")
  if [[ "$out" == "1:0:0:1:1" ]]; then
    _report "T16 hcloud_server location REPLACE counted by resource_deletes, not reboot clause" ok
  else
    _report "T16 hcloud_server location REPLACE not double-counted" fail "got '$out' want '1:0:0:1:1'"
  fi
}

# T17: in-place update changing a NON-reboot attr only (labels) — reboot
# attrs unchanged. rupd=0 (proves the clause detects the reboot-forcing
# ATTRIBUTE diff, not merely "hcloud_server has an update action").
t_hcloud_noop_attr_update_passes() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-noop-attr-update.json" "feat: relabel web")
  if [[ "$out" == "0:0:0:0:0" ]]; then
    _report "T17 hcloud_server non-reboot attr update ignored (rupd=0)" ok
  else
    _report "T17 hcloud_server non-reboot attr update ignored" fail "got '$out' want '0:0:0:0:0'"
  fi
}

# T18: CREATE of a 2nd host (hcloud_server.web["web-2"]) is not a REBOOT — the
# reboot clause selects only ["update"], so rupd=0. That invariant is unchanged
# and still worth pinning.
#
# What T18 no longer claims (#6416): this fixture used to be named "a legit new
# host" and its 0:0:0:0:0 was read as "…therefore the plan is fine". It is not.
# A `+ create` of hcloud_server on the per-PR apply path is exactly the drift
# that left soleur-web-2 alive with NO private-net attachment — invisible to
# resource_deletes, nested_deletes AND reboot_updates alike. The reboot gate
# passing it is correct; the CONCLUSION that it was therefore legitimate was the
# codified belief this plan overturns. T29 is where that plan shape now HALTs.
t_hcloud_create_is_not_a_reboot() {
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-create.json" "feat: add web-2 host")
  if [[ "$out" == "0:0:0:0:0" ]]; then
    _report "T18 hcloud_server create is not a REBOOT (rupd=0; legitimacy is T29's call, not this gate's)" ok
  else
    _report "T18 hcloud_server create is not a REBOOT" fail "got '$out' want '0:0:0:0:0'"
  fi
}

# T19: [ack-destroy] on its own line allows a reboot-forcing update through
# (rc=0). Per the issue's "[ack-destroy]-style acknowledgement" requirement —
# an emergency override, NOT the normal reboot resolution (see the filter
# header + the workflow ::error:: steer to the operator maintenance-window
# apply).
t_hcloud_reboot_ack_allows() {
  local msg
  msg=$'feat: pin web to placement group\n\n[ack-destroy]\n\nRefs #5911.'
  local out; out=$(_run_gate "$FIXTURES/tfplan-hcloud-server-placement-group-update.json" "$msg")
  if [[ "$out" == "0:0:1:1:0" ]]; then
    _report "T19 [ack-destroy] allows reboot-forcing update through (rc=0)" ok
  else
    _report "T19 [ack-destroy] allows reboot-forcing update through" fail "got '$out' want '0:0:1:1:0'"
  fi
}

# ---------------------------------------------------------------------------
# 8th surface (#6416): `host_creates` — a pure `+ create` of an hcloud_server /
# hcloud_volume on the per-PR apply path.
#
# Why an 8th counter was needed: `-target` is transitive at the RESOURCE level, so
# every allow-listed resource referencing ANY hcloud_server.web instance
# (cloudflare_record.app at dns.tf:16, hcloud_firewall_attachment.web at
# firewall.tf:93) pulls the whole for_each map — web-2 included. A pure create
# has no delete, no nested-block shrinkage and no ["update"], so all three
# existing counters read 0 and the plan sails through. That is how web-2 was born
# on a per-PR apply WITHOUT its hcloud_server_network attachment (#6416): the
# attachment is not itself target-reachable, so the host came up on the public
# IP only and could never reach zot at 10.0.1.30:5000.
#
# The gate is a TRIPWIRE, not a routine gate: host_creates == 0 on every normal
# merge (T30/T31 pin that), so this costs nothing until the drift recurs.
# ---------------------------------------------------------------------------

# T29c (#12866, ADR-327 step 2a): a per-merge plan that births the dedicated bastion HALTs. Its full
# five-address fan-out (synthesized) counts exactly one host create: only hcloud_server.bastion, never
# its key, firewall, NIC or attachment. ADR-327 relies on this HALT to keep the bastion's birth on
# bastion-host-create; the per-merge plan is targeted, so this is the break-glass path's tripwire.
t_host_create_bastion_halts() {
  local out; out=$(_run_host_creates_gate "$FIXTURES/tfplan-hcloud-server-bastion-create.json")
  if [[ "$out" == "1:1" ]]; then
    _report "T29c per-merge hcloud_server.bastion create HALTs (hc=1 rc=1; key/firewall/NIC/attachment uncounted)" ok
  else
    _report "T29c per-merge hcloud_server.bastion create HALTs" fail "got '$out' want '1:1'"
  fi
}

# T29 (RED→GREEN anchor): the exact plan shape from #6416 — a per-PR
# `hcloud_server.web["web-2"]` create — HALTs. Reuses the EXISTING
# tfplan-hcloud-server-create.json fixture (measured host_creates=1); T18 above
# asserts the same fixture is invisible to all three legacy counters, so this
# pair is the whole argument for the 8th surface in two tests.
t_host_create_halts() {
  local out; out=$(_run_host_creates_gate "$FIXTURES/tfplan-hcloud-server-create.json")
  if [[ "$out" == "1:1" ]]; then
    _report "T29 per-PR hcloud_server create HALTs (hc=1 rc=1 — the #6416 drift shape)" ok
  else
    _report "T29 per-PR hcloud_server create HALTs" fail "got '$out' want '1:1'"
  fi
}

# T29b (no ack bypass): the SAME fixture with a line-anchored [ack-destroy].
# _run_gate returns rc=0 (the legacy gate never even fires — dcount=0), while the
# host_creates gate still returns rc=1. Proves the HALT sits OUTSIDE the
# destroy_count sum and has no ack path: an operator cannot type their way past a
# host create the way they can past a nested-block removal (T11).
t_host_create_no_ack_bypass() {
  local msg
  msg=$'feat: add web-2 host\n\n[ack-destroy]\n\nRefs #6416.'
  local legacy; legacy=$(_run_gate "$FIXTURES/tfplan-hcloud-server-create.json" "$msg")
  local out; out=$(_run_host_creates_gate "$FIXTURES/tfplan-hcloud-server-create.json")
  if [[ "$legacy" == "0:0:0:0:0" && "$out" == "1:1" ]]; then
    _report "T29b [ack-destroy] cannot bypass the host_creates HALT (legacy rc=0, host_creates rc=1)" ok
  else
    _report "T29b [ack-destroy] cannot bypass the host_creates HALT" fail \
      "got legacy='$legacy' (want '0:0:0:0:0') host_creates='$out' (want '1:1')"
  fi
}

# T30 (a REPLACE births a host and must HALT): a location change forces a REPLACE
# (["delete","create"]). It DESTROYS AND RE-CREATES the host — and the reborn host
# has no hcloud_server_network attach, exactly like a fresh create. So it must trip
# host_creates.
#
# This test asserted the OPPOSITE until review (`0:0`, "not double-counted"). That
# was wrong, and it was the guard's most dangerous hole: a replace trips
# resource_deletes, the destroy gate then prints "Add [ack-destroy] to
# acknowledge", and an author acking a legitimate sibling change in the same merge
# would ack the host rebirth through with it — #6416 reproducing THROUGH the guard.
# There was never a double-count to avoid: host_creates is not a term in the
# workflow's destroy_count sum, and the HALT is evaluated first and
# unconditionally, so the destroy gate's count is never reached on this plan.
t_host_replace_halts() {
  local out; out=$(_run_host_creates_gate "$FIXTURES/tfplan-hcloud-server-location-replace.json")
  if [[ "$out" == "1:1" ]]; then
    _report "T30 hcloud_server REPLACE HALTs (hc=1 rc=1 — a reborn host is an unattached host)" ok
  else
    _report "T30 hcloud_server REPLACE HALTs" fail "got '$out' want '1:1'"
  fi
}

# T31 (no false-fire on the steady state): the captured real baseline must read
# host_creates=0, i.e. the tripwire is silent on a normal merge.
t_host_creates_baseline_zero() {
  if [[ ! -f "$FIXTURES/tfplan-web-platform-real-baseline.json" ]]; then
    _report "T31 captured real baseline yields host_creates=0" fail "fixture missing"
    return
  fi
  local out; out=$(_run_host_creates_gate "$FIXTURES/tfplan-web-platform-real-baseline.json")
  if [[ "$out" == "0:0" ]]; then
    _report "T31 captured real baseline yields host_creates=0 (tripwire silent on normal merges)" ok
  else
    _report "T31 captured real baseline yields host_creates=0" fail "got '$out' want '0:0'"
  fi
}

# T32 (fail-closed, not fail-open): a malformed plan document must ABORT, never
# coast. Mirrors the workflow's numeric-parse validation — the block whose own
# comment warns that "empty values from a jq failure would silently evaluate
# false in the `-gt 0` test and let destructive plans slip past the guard".
t_host_creates_parse_failure_fails_closed() {
  local tmp; tmp=$(mktemp)
  printf 'not json at all' > "$tmp"
  local out; out=$(_run_host_creates_gate "$tmp")
  rm -f "$tmp"
  if [[ "$out" == "ERROR:99" ]]; then
    _report "T32 malformed plan document fails CLOSED (rc!=0, never a silent pass)" ok
  else
    _report "T32 malformed plan document fails CLOSED" fail "got '$out' want 'ERROR:99'"
  fi
}

# ---------------------------------------------------------------------------
# T40-T49 — the web-2 RETIRE gate (#6538). Graded against web2_retire_allow (5
# addresses). The 3-address recreate allow-set it used to contrast against was
# deleted with the dispatch sweep (#6575).
#
# THE NO-STRAND INVARIANT (T43). B6.2's local plan destroys 4 web-2 resources +
# updates hcloud_firewall_attachment.web. Terraform applies sequentially and can
# die mid-way, so the gate must accept any RETRY SUBSET (T41/T42) — strict
# equality would fail closed on retry and strand a half-retired host forever.
# But a bare subset rule would also accept the push-apply shape (measured
# 2026-07-17: `0 to add, 1 to change, 1 to destroy` — server destroyed, volume
# NOT in scope), which is the exact hazard: the server dies, the 20 GB volume
# survives and bills forever with nothing attached to it.
#
# The discriminator is an IMPLICATION, not a count:
#     web2_server_destroyed == 1  =>  web2_volume_destroyed == 1
# A plan is computed from CURRENT state, so:
#   - fresh retire  : both in state, both destroyed        -> 1=>1  PASS (T40)
#   - retry (server already gone): server_destroyed=0      -> vacuous PASS (T41/T42)
#   - push-apply shape: server destroyed, volume unscoped  -> 1=>0  ABORT (T43)
# This is subset-safe AND strand-proof with no strict equality.
_run_web2_retire_gate() {
  local fixture="$1" path counts oos srv net vat vol fwu fwd rc
  path="$FIXTURES/$fixture"
  if ! counts=$(jq -f "$FILTER" < "$path" 2>/dev/null); then
    echo "ERROR:99"; return 0
  fi
  oos=$(echo "$counts" | jq -r '.web2_retire_out_of_scope_changes')
  srv=$(echo "$counts" | jq -r '.web2_server_destroyed')
  net=$(echo "$counts" | jq -r '.web2_server_network_destroyed')
  vat=$(echo "$counts" | jq -r '.web2_volume_attachment_destroyed')
  vol=$(echo "$counts" | jq -r '.web2_volume_destroyed')
  fwu=$(echo "$counts" | jq -r '.retire_firewall_attachment_updates')
  fwd=$(echo "$counts" | jq -r '.retire_firewall_attachment_deletes')
  web2_retire_gate "$path" >/dev/null 2>&1 && rc=0 || rc=$?
  # Column order is LOAD-BEARING — every T40-T49 assertion pins this exact tuple.
  # Legend: oos : server_destroyed : network_destroyed : volume_attachment_destroyed :
  #         volume_destroyed : firewall_updates : firewall_deletes : gate_rc.
  echo "$oos:$srv:$net:$vat:$vol:$fwu:$fwd:$rc"
}

# T40: the exact measured B6.2 shape (4 destroys + 1 firewall update) PASSES.
# Measured live 2026-07-17 over the 5-target scope: `0 to add, 1 to change, 4 to destroy`.
t_web2_retire_scoped_passes() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-scoped.json")
  if [[ "$out" == "0:1:1:1:1:1:0:0" ]]; then
    _report "T40 web-2 retire scoped shape PASSES (4 destroys + fw update)" ok
  else
    _report "T40 web-2 retire scoped shape PASSES" fail "got '$out' want '0:1:1:1:1:1:0:0'"
  fi
}

# T41: RETRY after the apply died having destroyed the server — 3 of 4 remain.
# MUST PASS (B1.7): strict equality here strands a half-retired host.
t_web2_retire_retry_3of4_passes() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-retry-3of4.json")
  if [[ "$out" == "0:0:1:1:1:0:0:0" ]]; then
    _report "T41 web-2 retire RETRY (3 of 4 remaining) PASSES — subset, not equality" ok
  else
    _report "T41 web-2 retire RETRY (3 of 4 remaining) PASSES" fail "got '$out' want '0:0:1:1:1:0:0:0'"
  fi
}

# T42: RETRY where only the volume remains. Same destroy COUNT as the stranding
# shape (T43) — only the ADDRESS differs. Proves the gate discriminates by
# address, not by counting destroys.
t_web2_retire_retry_volume_only_passes() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-retry-volume-only.json")
  if [[ "$out" == "0:0:0:0:1:0:0:0" ]]; then
    _report "T42 web-2 retire RETRY (volume only) PASSES — discriminates by address" ok
  else
    _report "T42 web-2 retire RETRY (volume only) PASSES" fail "got '$out' want '0:0:0:0:1:0:0:0'"
  fi
}

# T43: THE STRANDING HAZARD. The measured push-apply shape (server destroyed,
# volume not in scope) fed to the retire gate MUST ABORT. Applying it kills the
# host and leaves a 20 GB orphan volume billing with nothing attached.
t_web2_retire_server_only_strands_volume_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-server-only-strands-vol.json")
  if [[ "$out" == "0:1:0:0:0:1:0:1" ]]; then
    _report "T43 server-only ABORTS — no-strand invariant (server=>volume)" ok
  else
    _report "T43 server-only ABORTS — no-strand invariant" fail "got '$out' want '0:1:0:0:0:1:0:1'"
  fi
}

# T44: any web-1 touch is out-of-scope -> ABORT. web-1 is the sole live origin.
t_web2_retire_web1_touch_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-web1-touch.json")
  if [[ "$out" == "1:1:1:1:1:1:0:1" ]]; then
    _report "T44 web-1 delete ABORTS (oos=1)" ok
  else
    _report "T44 web-1 delete ABORTS" fail "got '$out' want '1:1:1:1:1:1:0:1'"
  fi
}

# T45: web-1's VOLUME destroy -> ABORT. Pins the volume counter to the exact
# web-2 address: a bare `hcloud_volume.*` count would let web-1's volume satisfy it.
t_web2_retire_web1_volume_destroy_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-web1-volume-destroy.json")
  if [[ "$out" == "1:1:1:1:1:1:0:1" ]]; then
    _report "T45 web-1 VOLUME destroy ABORTS (address-pinned, not hcloud_volume.*)" ok
  else
    _report "T45 web-1 VOLUME destroy ABORTS" fail "got '$out' want '1:1:1:1:1:1:0:1'"
  fi
}

# T46: firewall attachment DELETE -> ABORT. The attachment must UPDATE (dropping
# web-2 from server_ids). A delete strips web-1's firewall entirely.
t_web2_retire_firewall_delete_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-firewall-delete.json")
  if [[ "$out" == "0:1:1:1:1:0:1:1" ]]; then
    _report "T46 firewall attachment DELETE ABORTS (never delete — strips web-1)" ok
  else
    _report "T46 firewall attachment DELETE ABORTS" fail "got '$out' want '0:1:1:1:1:0:1:1'"
  fi
}

# T47: THE ADR-118 BIRTH HAZARD (D1(A), measured 2026-07-17). When #6538 retired
# web-2 the proxy-TLS resources were ABSENT from state and from Doppler prd, so they
# planned as CREATE, not replace/update. They are deliberately ABSENT from
# web2_retire_allow, so any attempt to birth them inside a host retirement trips
# oos -> ABORT. Guards against adding `-target=doppler_secret.proxy_tls_cert` to the
# retire scope, which would write PROXY_TLS_CERT to prd with NO matching PROXY_TLS_KEY.
# This pin is about the RETIRE operation's contract, not about whether the material
# exists today: since the #12167 flip the quartet is created by the per-merge saved
# plan (T47b/T47c), and a retirement still must not carry it.
t_web2_retire_proxy_tls_birth_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-proxy-tls-birth.json")
  if [[ "$out" == "2:1:1:1:1:1:0:1" ]]; then
    _report "T47 proxy-TLS create ABORTS (oos=2 — no keyless cert into prd)" ok
  else
    _report "T47 proxy-TLS create ABORTS" fail "got '$out' want '2:1:1:1:1:1:0:1'"
  fi
}

# T47b (#12167): the flip's own plan — four `[0]` CREATEs on the per-merge saved plan —
# is NOT a retirement and trips NO halting counter: no deletes, no host/volume create,
# no reboot, no LUKS rotation, no undecidable entry. The legacy gate passes without an
# [ack-destroy], and the retire gate (a different operation's contract) still refuses it
# because none of the four is a web-2 retire member.
t_proxy_tls_flip_create_is_not_a_retirement() {
  local fx="$FIXTURES/tfplan-proxy-tls-flip-create.json" counts halting legacy retire rc
  counts=$(jq -f "$FILTER" < "$fx" 2>/dev/null) || counts='{}'
  halting=$(echo "$counts" | jq -r '[.plan_ok, .resource_deletes, .nested_deletes, .reboot_updates, .host_creates, .non_terraform_data_deletes, .luks_passphrase_rotations, .undecidable_entries, .web2_server_destroyed, .web2_volume_destroyed] | map(tostring) | join(":")')
  legacy=$(_run_gate "$fx" "feat: flip host_proxy_tls_enabled")
  web2_retire_gate "$fx" >/dev/null 2>&1 && rc=0 || rc=$?
  retire="$rc"
  if [[ "$halting" == "true:0:0:0:0:0:0:0:0:0" && "$legacy" == "0:0:0:0:0" && "$retire" == "1" ]]; then
    _report "T47b proxy-TLS flip CREATEs trip no counter, need no ack, and are not a retirement" ok
  else
    _report "T47b proxy-TLS flip CREATEs are not a retirement" fail \
      "got counters='$halting' legacy='$legacy' retire_rc='$retire' want 'true:0:0:0:0:0:0:0:0:0' / '0:0:0:0:0' / '1'"
  fi
}

# T47c (#12167, ADR-118 §3.D): after the flip, a roster change (a host added to or
# removed from var.web_hosts) re-derives the cert SANs, which is `RequiresReplace`:
# delete+create on the cert and an in-place update on the Doppler copy. That is an
# ordinary ackable delete (rdel=1, rc=1 without [ack-destroy], rc=0 with it) and NEVER a
# host_creates halt, so the cert rotation is loud on the per-merge plan without being
# un-passable. The key stays untouched (it has no dependency on var.web_hosts).
t_proxy_tls_roster_change_cert_replace_is_ackable() {
  local fx="$FIXTURES/tfplan-proxy-tls-roster-change-cert-replace.json"
  local bare ack hc
  bare=$(_run_gate "$fx" "feat: add web-3 to var.web_hosts")
  ack=$(_run_gate "$fx" $'feat: add web-3 to var.web_hosts\n\n[ack-destroy]\n')
  hc=$(_run_host_creates_gate "$fx")
  if [[ "$bare" == "1:0:0:1:1" && "$ack" == "1:0:0:1:0" && "$hc" == "0:0" ]]; then
    _report "T47c proxy-TLS cert replace on a roster change is ackable and not a host_creates halt" ok
  else
    _report "T47c proxy-TLS cert replace is ackable" fail \
      "got bare='$bare' (want 1:0:0:1:1) ack='$ack' (want 1:0:0:1:0) host_creates='$hc' (want 0:0)"
  fi
}

# T48: a no-op plan ABORTS — the gate must not authorize an apply that does
# nothing (the dispatch must be a real, scoped retirement).
t_web2_retire_noop_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-noop.json")
  if [[ "$out" == "0:0:0:0:0:0:0:1" ]]; then
    _report "T48 no-op plan ABORTS (>=1 member required)" ok
  else
    _report "T48 no-op plan ABORTS" fail "got '$out' want '0:0:0:0:0:0:0:1'"
  fi
}

# T50: THE RESURRECTION HAZARD. A web-2 server REPLACE (delete+create) is entirely
# in-allow-set (oos=0) and does not strand the volume (srv=1 <= vol=1), so the
# no-strand + oos + firewall checks all pass — yet it REBIRTHS the host the retire
# exists to destroy (the #6416 unattached-reborn-host failure mode). The retire
# gate must be as strict as its siblings (the per-PR path's host_creates HALT and
# the recreate gate's web2_server_replaced guard both stop this). A pure retire
# CREATES nothing, so host_creates==0 is the guard; it aborts with oos=0 and
# srv<=vol, uniquely implicating the host_creates check.
t_web2_retire_server_replace_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-server-replace.json")
  if [[ "$out" == "0:1:1:1:1:1:0:1" ]]; then
    _report "T50 web-2 server REPLACE ABORTS — no resurrection (host_creates==0)" ok
  else
    _report "T50 web-2 server REPLACE ABORTS" fail "got '$out' want '0:1:1:1:1:1:0:1'"
  fi
}

# T49: a Terraform 1.7+ `removed{}` state-drop on the web-2 volume serializes as
# actions==["forget"] — it drops the resource from state WITHOUT destroying the
# real volume. That is the stranding hazard wearing a different hat: the volume
# survives, bills, and Terraform no longer knows about it. "forget" must NOT
# satisfy web2_volume_destroyed.
t_web2_retire_volume_forget_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-volume-forget.json")
  if [[ "$out" == "0:1:1:1:0:1:0:1" ]]; then
    _report "T49 volume ['forget'] ABORTS — a state-drop is not a destroy" ok
  else
    _report "T49 volume ['forget'] ABORTS" fail "got '$out' want '0:1:1:1:0:1:0:1'"
  fi
}

# T57 — SUBSTRING-COLLISION: an otherwise-perfect retire plan that ALSO touches the
# bare `hcloud_server.web` (no for_each key) must ABORT. This pins the allow-set
# membership test to EXACT equality via IN(.address; web2_retire_allow[]): an
# `inside`/array-`contains` form does SUBSTRING matching, so the bare address would
# false-match `hcloud_server.web["web-2"]` and sail through while a real change to
# the whole for_each map went ungated.
#
# RETARGETED from the web-2-recreate gate (#6575, 2026-07-20). The recreate gate and
# its fixtures were deleted with the dispatch sweep, but this was the ONLY direct test
# of the exact-equality mechanism, and the retire gate uses the same construct — so the
# fixture was re-derived against web2_retire_allow rather than dropped. Deleting it
# would have lowered coverage of a live gate to zero for the sake of removing a dead one.
t_web2_retire_substring_collision_aborts() {
  local out; out=$(_run_web2_retire_gate "tfplan-web2-retire-substring-collision.json")
  if [[ "$out" == "1:1:1:1:1:1:0:1" ]]; then
    _report "T57 bare hcloud_server.web ABORTS (IN() exact-equality, not substring)" ok
  else
    _report "T57 bare hcloud_server.web ABORTS" fail "got '$out' want '1:1:1:1:1:1:0:1'"
  fi
}

# ---------------------------------------------------------------------------
# STRUCTURAL host_creates HALT proofs (#6718) — the grep-over-YAML technique.
#
# The warm_standby job that originally motivated this block was deleted with the
# web-2 dispatch sweep (#6575, 2026-07-20). The technique and its four sharp edges
# still bind the SURVIVING proofs below: T54 (`apply`) and T56 (deploy-pipeline-fix).
#
# WHY A GREP OVER THE YAML AND NOT A COUNTS FIXTURE. `_run_host_creates_gate`
# above is a hand-maintained bash MIRROR of the workflow block (its own header
# says so; nothing enforces the mirror). A fixture therefore proves the MIRROR,
# never the workflow — it would stay green if the real YAML lost the guard
# tomorrow. Only a grep over the workflow can prove the job's own regex. T32 already covers the mirror's parse-failure arm, so this adds the one
# proof that was missing rather than a second copy of one that exists.
#
# WHY THESE JOBS NEED IT. Each -targets a resource referencing hcloud_server.web
# ["web-1"], and `-target` is TRANSITIVE at the resource level, so the server sits
# in the plan graph. Neither passes -var image_name, so a transitive web-1 birth
# would use the mutable :latest default — and web-1 is the sole web host since
# web-2 retired 2026-07-17 (#6538). Exactly ONE automated path may birth it — the
# web-host-create dispatch (#6730, ADR-145), which sources its own inverted gate and does
# NOT read host_creates. Since #6969 a SECOND dispatch (web-host-replace, ADR-148) also
# creates one — the create half of a delete+create — graded by its own gate and likewise not
# reading host_creates. So the T54/T56 HALT proofs below are scoped to the per-PR apply path,
# which is what they always tested. Reason about THIS tripwire, never about -target
# membership: "web-1 appears in no -target=" is a recorded invalid inference
# (ADR-114 2026-07-19 amendment item 5).
#
# SHARP EDGES THIS TEST IS BUILT AROUND:
#   SE-1  The block MUST be extracted with flag-based awk. A range address
#         (`awk '/^  <job>:/,/^  [a-z-]+:/'`) SELF-MATCHES: the end
#         pattern is satisfied by the start line, so it yields the heading alone
#         and every `grep -c` over it reads 0 — assertions that pass on an empty
#         body. Non-emptiness is therefore asserted FIRST.
#   SE-2  Never `printf "$block" | grep -q`. Under `set -o pipefail` a matching
#         `grep -q` closes the pipe, the producer takes SIGPIPE (141), and the
#         pipeline exits non-zero DESPITE the match. Here-strings throughout.
#   SE-4  `[[ "null" -gt 0 ]]` is TRUE-shaped and evaluates FALSE: `jq -r` on a
#         missing key yields the string "null", which `[[ ]]` resolves as an
#         unset name to 0. So the ^[0-9]+$ VALIDATION line — not the comparison
#         — is the load-bearing assert. Without it the guard fails OPEN.
#
# Comments are stripped before asserting: a body-grep sees comment prose too,
# and every token below also appears in the explanatory comments around it, so
# an unstripped block would false-PASS on its own documentation.
# ---------------------------------------------------------------------------

WORKFLOW_YML="${REPO_ROOT}/.github/workflows/apply-web-platform-infra.yml"

_job_block() {
  local file="$1" job="$2"
  awk -v job="$job" '
    $0 ~ "^  " job ":([[:space:]]|$)" { inblock = 1; print; next }
    inblock && /^  [A-Za-z_]/ { inblock = 0 }
    inblock && /^[A-Za-z]/    { inblock = 0 }
    inblock { print }
  ' "$file"
}

# ── T56 — the SECOND workflow that reaches hcloud_server.web. ────────────────
#
# apply-deploy-pipeline-fix.yml fires on push:main AND workflow_dispatch and
# runs `terraform apply -auto-approve` over four terraform_data targets that each
# reference hcloud_server.web["web-1"] (server_id / connection host), so -target
# transitivity puts the server in its plan graph, and it passes no -var
# image_name either.
#
# It was UNGUARDED and unenumerated until #6725's review: that PR asserted "no
# automated path can birth a web host" without walking the workflow list. The
# assertion was false. This assert exists so the claim stays checkable rather
# than re-asserted — if someone strips the guard, the enumeration in the sibling
# HALT texts, both ADRs and #6730 all become false again, silently.
t_deploy_pipeline_fix_carries_host_creates_halt() {
  local wf code validation
  wf="${REPO_ROOT}/.github/workflows/apply-deploy-pipeline-fix.yml"
  if [[ ! -f "$wf" ]]; then
    _report "T56 apply-deploy-pipeline-fix carries the host_creates HALT" fail "missing $wf"
    return
  fi
  code="$(grep -vE '^[[:space:]]*#' "$wf" || true)"

  if grep -qE "host_creates=\\\$\\(echo \"\\\$counts\" \| jq -r '\.host_creates'" <<<"$code"; then
    _report "T56a deploy-pipeline-fix parses the .host_creates key" ok
  else
    _report "T56a deploy-pipeline-fix parses the .host_creates key" fail \
      "no exact \`jq -r '.host_creates'\` — this push:main workflow reaches hcloud_server.web[\"web-1\"] transitively"
  fi

  validation="$(grep -E '\[\[ ! "\$host_creates" =~ \^\[0-9\]\+\$ \]\]' <<<"$code" | head -1 || true)"
  if [[ -n "$validation" ]]; then
    _report "T56b deploy-pipeline-fix's host_creates is numerically validated (fail-CLOSED)" ok
  else
    _report "T56b deploy-pipeline-fix validates host_creates" fail \
      "missing the ^[0-9]+\$ guard: jq -r on an absent key yields \"null\" and [[ \"null\" -gt 0 ]] PASSES"
  fi

  if grep -qF '[[ "$host_creates" -gt 0 ]]' <<<"$code"; then
    _report "T56c deploy-pipeline-fix HALTs on host_creates > 0" ok
  else
    _report "T56c deploy-pipeline-fix HALTs on host_creates > 0" fail "no -gt 0 comparison"
  fi

  # The plan must SAVE a plan for the guard to read; without -out the guard reads
  # a stale/absent tfplan and the whole block is decorative.
  if grep -qF '\-out=tfplan' <<<"$code" || grep -qF -- '-out=tfplan' <<<"$code"; then
    _report "T56d deploy-pipeline-fix saves the plan (-out=tfplan) the guard reads" ok
  else
    _report "T56d deploy-pipeline-fix saves the plan the guard reads" fail \
      "no -out=tfplan — \`terraform show -json tfplan\` would have nothing to read"
  fi
}

# ── T63 — deploy-pipeline-fix refuses non-terraform_data deletes (#8705). ─────
#
# That workflow's -targets reach hcloud_server.web["web-1"] and, through its user_data, every
# credential the server's templatefile reads, so a pending credential rename plans as a replace
# THERE, with no [ack-destroy] path and without re-firing the credential's SSH installers.
# Mirrors the workflow block: counter from the shared filter, fail-closed numeric validation,
# HALT on > 0. Returns "n:rc". Fixtures are synthesized inline (cq-test-fixtures-synthesized-only).
_run_ntd_gate() {
  local fixture="$1"
  local counts n rc=0
  if ! counts=$(jq -f "$FILTER" < "$fixture" 2>/dev/null); then
    echo "ERROR:99"
    return
  fi
  n=$(echo "$counts" | jq -r '.non_terraform_data_deletes')
  if [[ ! "$n" =~ ^[0-9]+$ ]]; then
    echo "PARSE:1"
    return
  fi
  if [[ "$n" -gt 0 ]]; then
    rc=1
  fi
  echo "$n:$rc"
}

_ntd_case() {
  local label="$1" plan="$2" want="$3" tmp out
  tmp=$(mktemp)  # lint-trap-ownership: ok — rm -f inline below; single tmp, no exit between alloc and cleanup (T55's pattern)
  printf '%s' "$plan" > "$tmp"
  out=$(_run_ntd_gate "$tmp")
  rm -f "$tmp"
  if [[ "$out" == "$want" ]]; then
    _report "$label" ok
  else
    _report "$label" fail "got '$out' want '$want'"
  fi
}

t_non_terraform_data_deletes_counter() {
  _ntd_case "T63a a doppler_service_token create_before_destroy replace counts 1 and HALTs" \
    '{"resource_changes":[{"mode":"managed","type":"doppler_service_token","address":"doppler_service_token.fixture","change":{"actions":["create","delete"]}}]}' "1:1"
  _ntd_case "T63b a terraform_data replace (this path's routine) counts 0" \
    '{"resource_changes":[{"mode":"managed","type":"terraform_data","address":"terraform_data.fixture","change":{"actions":["delete","create"]}}]}' "0:0"
  _ntd_case "T63c a forget of a non-terraform_data resource counts 1 and HALTs" \
    '{"resource_changes":[{"mode":"managed","type":"hcloud_volume","address":"hcloud_volume.fixture","change":{"actions":["forget"]}}]}' "1:1"
  _ntd_case "T63d a no-op and a create count 0" \
    '{"resource_changes":[{"mode":"managed","type":"hcloud_server","address":"hcloud_server.fixture","change":{"actions":["no-op"]}},{"mode":"managed","type":"random_password","address":"random_password.fixture","change":{"actions":["create"]}}]}' "0:0"
  local out
  out=$(_run_ntd_gate "$FIXTURES/tfplan-hcloud-server-location-replace.json")
  if [[ "$out" =~ ^[1-9][0-9]*:1$ ]]; then
    _report "T63e the hcloud_server location-replace fixture HALTs" ok
  else
    _report "T63e the hcloud_server location-replace fixture HALTs" fail "got '$out'"
  fi
  out=$(_run_ntd_gate "$FIXTURES/tfplan-web-platform-real-baseline.json")
  if [[ "$out" == "0:0" ]]; then
    _report "T63f the captured real baseline counts 0 (routine merges stay green)" ok
  else
    _report "T63f the captured real baseline counts 0" fail "got '$out' want '0:0'"
  fi
}

t_deploy_pipeline_fix_carries_ntd_halt() {
  local wf code halt_ln apply_ln
  wf="${REPO_ROOT}/.github/workflows/apply-deploy-pipeline-fix.yml"
  code="$(grep -vE '^[[:space:]]*#' "$wf" 2>/dev/null || true)"
  if grep -qF "ntd_deletes=\$(echo \"\$counts\" | jq -r '.non_terraform_data_deletes') || ntd_rc=\$?" <<<"$code"; then
    _report "T56e deploy-pipeline-fix parses .non_terraform_data_deletes with a guarded capture" ok
  else
    _report "T56e deploy-pipeline-fix parses .non_terraform_data_deletes" fail "no guarded jq -r '.non_terraform_data_deletes' capture"
  fi
  if grep -qF '[[ "$ntd_rc" -ne 0 || ! "$ntd_deletes" =~ ^[0-9]+$ ]]' <<<"$code"; then
    _report "T56f deploy-pipeline-fix validates non_terraform_data_deletes (fail-CLOSED)" ok
  else
    _report "T56f deploy-pipeline-fix validates non_terraform_data_deletes" fail "missing the ^[0-9]+\$ / rc guard"
  fi
  # `|| true` inside the capture: under this suite's `set -e` a no-match grep would otherwise
  # abort the run at the assignment, before the row that reports it.
  halt_ln=$({ grep -nF '[[ "$ntd_deletes" -gt 0 ]]' <<<"$code" || true; } | head -1 | cut -d: -f1)
  # dispatch-agnostic: the broker migration invokes the apply as `doppler-read.sh tf apply ...`,
  # a de-brokered reversion as `terraform apply ...` — the invariant is the apply with these
  # exact flags over the plan file, not which binary execs it
  apply_ln=$({ grep -nF 'apply -auto-approve -input=false tfplan' <<<"$code" || true; } | head -1 | cut -d: -f1)
  if [[ -n "$halt_ln" && -n "$apply_ln" && "$halt_ln" -lt "$apply_ln" ]]; then
    _report "T56g deploy-pipeline-fix HALTs on non_terraform_data_deletes > 0 before its apply" ok
  else
    _report "T56g deploy-pipeline-fix HALTs before its apply" fail "halt line='${halt_ln}' apply line='${apply_ln}'"
  fi
  local window
  window="$(awk -v s="${halt_ln:-0}" 'NR >= s && NR < s + 8' <<<"$code")"
  if [[ -n "$halt_ln" ]] && grep -qE '^[[:space:]]*exit 1$' <<<"$window"; then
    _report "T56h the non_terraform_data_deletes HALT exits non-zero" ok
  else
    _report "T56h the non_terraform_data_deletes HALT exits non-zero" fail "no exit 1 within the HALT block"
  fi
  if grep -qF "rb_updates=\$(echo \"\$counts\" | jq -r '.reboot_updates') || rb_rc=\$?" <<<"$code" \
     && grep -qF '[[ "$rb_rc" -ne 0 || ! "$rb_updates" =~ ^[0-9]+$ ]]' <<<"$code"; then
    _report "T56i deploy-pipeline-fix parses and validates .reboot_updates (fail-CLOSED)" ok
  else
    _report "T56i deploy-pipeline-fix parses and validates .reboot_updates" fail "no guarded, validated capture"
  fi
  local rb_ln
  rb_ln=$({ grep -nF '[[ "$rb_updates" -gt 0 ]]' <<<"$code" || true; } | head -1 | cut -d: -f1)
  window="$(awk -v s="${rb_ln:-0}" 'NR >= s && NR < s + 5' <<<"$code")"
  if [[ -n "$rb_ln" && -n "$apply_ln" && "$rb_ln" -lt "$apply_ln" ]] && grep -qE '^[[:space:]]*exit 1$' <<<"$window"; then
    _report "T56j deploy-pipeline-fix HALTs on reboot_updates > 0 before its apply" ok
  else
    _report "T56j deploy-pipeline-fix HALTs on reboot_updates > 0 before its apply" fail "reboot line='${rb_ln}' apply line='${apply_ln}'"
  fi
}

# ── T55 — the host_creates arm is hcloud_server-scoped (#6919). ──────────────
#
# host_creates counts hcloud_server BIRTHS only. hcloud_volume was DROPPED from
# the arm (#6919, re-scoped 2026-07-24 to add web-2): once var.web_hosts holds
# >1 key, a job's OWN legitimate `hcloud_volume.workspaces[<newhost>]` create is
# a routine for_each fan-out, not a host birth — and every rationale in the
# shipped HALT text (no -var image_name, mutable :latest, cloud-init
# stage=verify) applies to hcloud_server ONLY. Counting the volume tripped a
# HALT whose text says "there is NO automated path" on a VALID dispatch; a
# tripwire that fires on normal operation is the failure mode that gets the
# tripwire deleted, strictly worse than the accident it guards. The #6416
# failure mode is a HOST born unattached; a volume-only create never births a
# serving host, so this narrowing loses no #6416 coverage — T29/T30 still pin the
# server-birth HALT, and the retire path keeps its address-pinned volume
# counters. (Was a var.web_hosts single-key precondition; discharged now that the
# arm is server-scoped — #6725 review, user-impact finding 2.)
#
# The lockstep guard on the narrowing: a synthesized volume-ONLY create plan must
# yield host_creates=0 (rc=0, no HALT). Goes RED if the arm ever re-adds
# hcloud_volume. Fixture is synthesized inline (hand-authored minimal plan shape),
# never captured — cq-test-fixtures-synthesized-only.
t_volume_create_does_not_trip_host_birth_halt() {
  local tmp; tmp=$(mktemp)  # lint-trap-ownership: ok — rm -f inline below every call; single tmp, no exit between alloc and cleanup; bounded (matches T32's pattern, #6734)
  printf '%s' '{"resource_changes":[{"type":"hcloud_volume","address":"hcloud_volume.workspaces[\"web-2\"]","change":{"actions":["create"],"before":null,"after":{"size":20}}}]}' > "$tmp"
  local out; out=$(_run_host_creates_gate "$tmp")
  rm -f "$tmp"
  if [[ "$out" == "0:0" ]]; then
    _report "T55 a legitimate hcloud_volume create does NOT trip the host-birth HALT (arm re-scoped to hcloud_server, #6919)" ok
  else
    _report "T55 hcloud_volume create must not trip host-birth HALT" fail \
      "got '$out' want '0:0' — the host_creates arm still counts hcloud_volume; re-scope it to .type == \"hcloud_server\" (a volume fan-out for a legitimate web host is routine, not a host birth)."
  fi
}

t_apply_job_host_creates_halt_job_scoped() {
  local block code validation
  block="$(_job_block "$WORKFLOW_YML" "apply")"
  if [[ -z "$block" ]]; then
    _report "T54 apply block extracts non-empty" fail "empty block — extractor broken"
    return
  fi
  code="$(grep -vE '^[[:space:]]*#' <<<"$block" || true)"

  if grep -qE "host_creates=\\\$\\(echo \"\\\$counts\" \| jq -r '\.host_creates'" <<<"$code"; then
    _report "T54a apply parses host_creates from the .host_creates key (job-scoped)" ok
  else
    _report "T54a apply parses the .host_creates key" fail \
      "no exact \`jq -r '.host_creates'\` in the apply block — a renamed key would go undetected"
  fi

  validation="$(grep -E '\[\[ ! "\$[a-z_]+" =~ \^\[0-9\]\+\$ \]\]' <<<"$code" | head -1 || true)"
  if [[ -n "$validation" ]] && grep -qE '! "\$host_creates" =~' <<<"$validation"; then
    _report "T54b apply's ^[0-9]+\$ validation covers host_creates (job-scoped, fail-CLOSED)" ok
  else
    _report "T54b apply's validation covers host_creates" fail \
      "apply would fail OPEN. line='${validation}'"
  fi

  if grep -qF '[[ "$host_creates" -gt 0 ]]' <<<"$code"; then
    _report "T54c apply HALTs on host_creates > 0 (job-scoped)" ok
  else
    _report "T54c apply HALTs on host_creates > 0" fail "no -gt 0 comparison in the apply block"
  fi
}

t_ruleset_rule_removal_trips
t_tunnel_ingress_removal_trips
t_zone_settings_header_removal_trips
t_notification_email_removal_trips
t_access_policy_include_removal_trips
t_list_item_removal_trips
t_list_item_addition_passes
t_no_changes_passes
t_ruleset_resource_delete_no_double_count
t_mixed_delete_and_nested
t_ruleset_rule_addition_passes
t_origin_tls_rules_toggle_not_remove
t_real_baseline_zero
t_ack_destroy_allows_nested
t_ack_destroy_substring_rejected
t_hcloud_placement_group_update_trips
t_hcloud_placement_group_after_unknown_trips
t_hcloud_server_type_update_trips
t_hcloud_location_replace_no_double_count
t_hcloud_noop_attr_update_passes
t_hcloud_create_is_not_a_reboot
t_hcloud_reboot_ack_allows
t_host_create_halts
t_host_create_bastion_halts
t_host_create_no_ack_bypass
t_host_replace_halts
t_host_creates_baseline_zero
t_host_creates_parse_failure_fails_closed
t_web2_retire_scoped_passes
t_web2_retire_retry_3of4_passes
t_web2_retire_retry_volume_only_passes
t_web2_retire_server_only_strands_volume_aborts
t_web2_retire_web1_touch_aborts
t_web2_retire_web1_volume_destroy_aborts
t_web2_retire_firewall_delete_aborts
t_web2_retire_proxy_tls_birth_aborts
t_proxy_tls_flip_create_is_not_a_retirement
t_proxy_tls_roster_change_cert_replace_is_ackable
t_web2_retire_noop_aborts
t_web2_retire_volume_forget_aborts
t_web2_retire_substring_collision_aborts
t_web2_retire_server_replace_aborts
t_apply_job_host_creates_halt_job_scoped
t_volume_create_does_not_trip_host_birth_halt
t_deploy_pipeline_fix_carries_host_creates_halt
t_non_terraform_data_deletes_counter
t_deploy_pipeline_fix_carries_ntd_halt


# ── #7695: the LUKS passphrase HALT ──────────────────────────────────────────────
#
# Both the passphrase and its Doppler mirror are in the per-merge `-target=` allow-list, so a
# routine merge apply reaches them. A rotation mints a new value while the live volume's LUKS
# header is still cut from the old one: the store is unopenable, on a host with no SSH and no
# console, and the AOF it holds is user prompts and agent output.

t_luks_passphrase_replace_halts() {
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-inngest-luks-passphrase-rotation.json")
  # TWO, not one: the rotation fixture carries BOTH the random_password replace AND the
  # doppler_secret `["update"]` that propagates the new value. The counter only started seeing
  # the second one when `update` was added to its verb set — before that it read 1, and a lone
  # Doppler-side edit read 0 and reached no gate at all. The HALT itself tests `-gt 0`.
  if [[ "$out" == "2:1" ]]; then
    _report "T60 a passphrase REPLACE HALTs (both resources counted, rc=1)" ok
  else
    _report "T60 a passphrase REPLACE HALTs" fail "got '$out' want '1:1'"
  fi
}

# THE POINT OF THE SEPARATE HALT. A replace trips resource_deletes, so the legacy gate prints
# "Add [ack-destroy] to acknowledge" — and an author acking a legitimate sibling change in the
# same merge would ack the passphrase rotation through with it. The legacy gate goes rc=0 under
# the ack; this one must still refuse.
t_luks_passphrase_no_ack_bypass() {
  local msg
  msg=$'chore: rotate a secret\n\n[ack-destroy]\n\nRefs #7695.'
  local legacy; legacy=$(_run_gate "$FIXTURES/tfplan-inngest-luks-passphrase-rotation.json" "$msg")
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-inngest-luks-passphrase-rotation.json")
  if [[ "$legacy" == "1:0:0:1:0" && "$out" == "2:1" ]]; then
    _report "T60b [ack-destroy] cannot bypass the LUKS passphrase HALT (legacy rc=0, luks rc=1)" ok
  else
    _report "T60b [ack-destroy] cannot bypass the LUKS passphrase HALT" fail \
      "got legacy='$legacy' (want '1:0:0:1:0') luks='$out' (want '2:1')"
  fi
}

# A `forget` is the strongest case: resource_deletes is ZERO, so the legacy gate never fires at
# all and prompts for nothing. The state entry is dropped while the header stays cut from a value
# nothing records any more — the stranding hazard wearing a different hat (T49).
t_luks_passphrase_forget_halts() {
  local legacy; legacy=$(_run_gate "$FIXTURES/tfplan-inngest-luks-passphrase-forget.json" "chore: drop from state")
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-inngest-luks-passphrase-forget.json")
  if [[ "$legacy" == "0:0:0:0:0" && "$out" == "1:1" ]]; then
    _report "T60c a state-drop (forget) HALTs even though the legacy gate is silent" ok
  else
    _report "T60c a state-drop (forget) HALTs" fail "got legacy='$legacy' (want '0:0:0:0:0') luks='$out' (want '1:1')"
  fi
}

# MUST-HALT (#9879, flipped from must-pass): a create of the inngest pair is the STATE-LOSS shape. The recut route that
# once made a first create legal is retired (#8285) and the volume is already cut to LUKS, so create+create (state
# lost BOTH members) would mint a new passphrase over the live Doppler key while the header is cut from the old one.
# The fixture holds the password create AND the key-copy create; only the password counts, so it reads 1, rc=1.
# (The fixture's name predates the halt: tfplan-inngest-luks-passphrase-first-create.json is now the must-HALT fixture.)
t_luks_passphrase_first_create_halts() {
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-inngest-luks-passphrase-first-create.json")
  if [[ "$out" == "1:1" ]]; then
    _report "T60d a CREATE of BOTH inngest pair members (the state-loss shape) HALTs (one create counted, rc=1)" ok
  else
    _report "T60d a CREATE of BOTH inngest pair members HALTs" fail "got '$out' want '1:1'"
  fi
}

# Inngest create shapes, each one entry or two, built from the first-create fixture's own entries so no new fixture file
# is needed: the password create ALONE halts; the Doppler copy create ALONE stays legal (the documented recovery for a
# lost Doppler copy, restoring the same state-held value); an UPDATE of either member still halts; and the pair as
# no-op (the per-merge plan shape, Phase 0 evidence plan: no creates) reads 0.
# #9294 PR-2 / #10582 PR-C: the web-platform apply's deploy-policy gate treats a plan WITHOUT the deploy or ci_ssh Access
# policy entry as a changed policy (both policies are always in the -target list, so a real plan always carries them as
# no-ops). A synthetic plan driven through the REAL apply step must therefore carry both, or the step halts on the policy
# gate and never reaches the case under test.
_with_deploy_policy() { # stdin plan JSON -> stdin plus the deploy and ci_ssh policy no-op entries
  jq '
    (if any(.resource_changes[]?; .address == "cloudflare_zero_trust_access_policy.deploy_service_token") then . else .resource_changes += [{"address":"cloudflare_zero_trust_access_policy.deploy_service_token","mode":"managed","type":"cloudflare_zero_trust_access_policy","name":"deploy_service_token","change":{"actions":["no-op"],"before":{"include":[{"service_token":["00000000-0000-4000-8000-000000000001"]}]},"after":{"include":[{"service_token":["00000000-0000-4000-8000-000000000001"]}]}}}] end)
    | (if any(.resource_changes[]?; .address == "cloudflare_zero_trust_access_policy.ci_ssh_service_token") then . else .resource_changes += [{"address":"cloudflare_zero_trust_access_policy.ci_ssh_service_token","mode":"managed","type":"cloudflare_zero_trust_access_policy","name":"ci_ssh_service_token","change":{"actions":["no-op"],"before":{"include":[{"service_token":["00000000-0000-4000-8000-000000000002"]}]},"after":{"include":[{"service_token":["00000000-0000-4000-8000-000000000002"]}]}}}] end)
  '
}
_inngest_pair_plan() { # <password-actions-json|null> <key-actions-json|null> -> plan JSON on stdout (a `null` omits that entry)
  jq --argjson p "${1:-null}" --argjson k "${2:-null}" '
    .resource_changes |= [ .[]
      | if .address == "random_password.inngest_redis_luks" then (if $p == null then empty else .change.actions = $p end)
        elif .address == "doppler_secret.inngest_redis_luks_key" then (if $k == null then empty else .change.actions = $k end)
        else . end ]' "$FIXTURES/tfplan-inngest-luks-passphrase-first-create.json"
}
t_luks_inngest_create_shapes() {
  local tmp; tmp="$(mktemp)"
  local out
  _inngest_pair_plan '["create"]' null > "$tmp"; out=$(_run_luks_rotation_gate "$tmp")
  if [[ "$out" == "1:1" ]]; then
    _report "T60l a CREATE of random_password.inngest_redis_luks ALONE HALTs (rc=1)" ok
  else
    _report "T60l a CREATE of random_password.inngest_redis_luks ALONE HALTs" fail "got '$out' want '1:1'"
  fi
  local detail='' keyalone pairnoop
  _inngest_pair_plan null '["create"]' > "$tmp"; keyalone=$(_run_luks_rotation_gate "$tmp")
  [[ "$keyalone" == "0:0" ]] || detail="${detail} key-copy-create-alone=${keyalone}(want 0:0);"
  _inngest_pair_plan '["no-op"]' '["no-op"]' > "$tmp"; pairnoop=$(_run_luks_rotation_gate "$tmp")
  [[ "$pairnoop" == "0:0" ]] || detail="${detail} pair-no-op=${pairnoop}(want 0:0);"
  if [[ -z "$detail" ]]; then
    _report "T60m a CREATE of the Doppler copy ALONE stays legal (the documented recovery) and the pair as no-op reads 0 (rc=0)" ok
  else
    _report "T60m a CREATE of the Doppler copy ALONE stays legal and the pair as no-op reads 0" fail "$detail"
  fi
  detail=''
  _inngest_pair_plan '["update"]' '["no-op"]' > "$tmp"; out=$(_run_luks_rotation_gate "$tmp")
  [[ "$out" == "1:1" ]] || detail="${detail} password-update=${out}(want 1:1);"
  _inngest_pair_plan '["no-op"]' '["update"]' > "$tmp"; out=$(_run_luks_rotation_gate "$tmp")
  [[ "$out" == "1:1" ]] || detail="${detail} key-copy-update=${out}(want 1:1);"
  rm -f "$tmp"
  if [[ -z "$detail" ]]; then
    _report "T60n an UPDATE of either inngest pair member still HALTs (rc=1)" ok
  else
    _report "T60n an UPDATE of either inngest pair member still HALTs" fail "$detail"
  fi
}

t_luks_rotations_baseline_zero() {
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-web-platform-real-baseline.json")
  if [[ "$out" == "0:0" ]]; then
    _report "T60e the real baseline plan carries zero passphrase rotations" ok
  else
    _report "T60e the real baseline plan carries zero passphrase rotations" fail "got '$out' want '0:0'"
  fi
}

t_luks_rotations_parse_failure_fails_closed() {
  local tmp; tmp="$(mktemp)"; printf 'not json' > "$tmp"
  local out; out=$(_run_luks_rotation_gate "$tmp"); rm -f "$tmp"
  if [[ "$out" == "ERROR:99" ]]; then
    _report "T60f an unparseable plan fails CLOSED (never a silent zero)" ok
  else
    _report "T60f an unparseable plan fails CLOSED" fail "got '$out' want 'ERROR:99'"
  fi
}

# The HALT must live in the APPLY job and OUTSIDE the destroy_count sum. A counter the workflow
# computes and never compares is the silent-and-green failure this whole file exists to catch.
# T60h — the one degraded shape that stayed SILENT. `any(...)` over `[]` is false, so an entry at
# a LUKS address with `"actions": []`, `before` populated and `after` null — the shape of a destroy
# — scored 0 on luks_passphrase_rotations AND 0 on resource_deletes, and the apply reached neither
# gate. No source edit required: this is a plan-document shape, not a code change. The two sibling
# degraded shapes (`"actions": null`, no `.change` key) make jq exit non-zero, so they are loud;
# this one was not. `["no-op"]` and `["create"]` must still score 0 — no-op is the routine merge
# reading and a create of a Doppler copy restores the same state-held value (a create of an inngest or web-class
# PASSWORD halts, T60d/T60l/T64d) — so the arm pins BOTH directions.
# T60i — the HALT's operator-facing text must name the verbs the counter actually counts. It said
# "DELETE or FORGET" while the counter had already been widened to include `update` (a Doppler-side
# value change plans as a bare ["update"]) and then to include an unreadable action list. An
# operator reading that message during an incident would look for a delete that is not there and
# conclude the HALT misfired. The message is the only thing they see; the jq is not.
# T60j — THE CLASS, not the instance (#7695 review F1). I closed `"actions": []` at the two LUKS
# addresses and left every other counter in the same filter blind to it. MEASURED on the filter
# before `undecidable_entries` existed, with three such entries at hcloud_volume.inngest_redis,
# hcloud_server.web["web-1"] and hcloud_volume.workspaces["web-2"] — all `before` populated, `after`
# null, i.e. three destroys of sole-copy volumes:
#     {"plan_ok":true,"resource_deletes":0,"host_creates":0,"nested_deletes":0,
#      "reboot_updates":0,"luks_passphrase_rotations":0}
# A clean plan. destroy_count 0, so [ack-destroy] was never even demanded.
t_undecidable_entries_counts_every_address() {
  local tmp; tmp="$(mktemp)"; local ok=1 detail=''
  cat > "$tmp" <<'JSON'
{"resource_changes":[
{"address":"hcloud_volume.inngest_redis","type":"hcloud_volume","change":{"actions":[],"before":{"id":"12345"},"after":null}},
{"address":"hcloud_server.web[\"web-1\"]","type":"hcloud_server","change":{"actions":[],"before":{"id":"999"},"after":null}},
{"address":"hcloud_volume.workspaces[\"web-2\"]","type":"hcloud_volume","change":{"actions":[],"before":{"id":"777"},"after":null}}
]}
JSON
  local got; got="$(jq -f "$FILTER" "$tmp" | jq -r '.undecidable_entries')"
  [[ "$got" == "3" ]] || { ok=0; detail="three empty-actions destroys scored ${got}, want 3;"; }
  # The real prod baseline and every shipped fixture must stay 0, or this HALT fires on every merge.
  local base; base="$(jq -f "$FILTER" "$REPO_ROOT/tests/scripts/fixtures/tfplan-web-platform-real-baseline.json" | jq -r '.undecidable_entries')"
  [[ "$base" == "0" ]] || { ok=0; detail="${detail} real baseline scored ${base}, want 0;"; }
  rm -f "$tmp"
  if [[ "$ok" -eq 1 ]]; then
    _report "T60j undecidable_entries counts an empty actions array at ANY address, and is 0 on the real plan" ok
  else
    _report "T60j undecidable_entries counts an empty actions array at ANY address" fail "$detail"
  fi
}

# T60k — the HALT is wired, validated, and upstream of the destroy_count sum (so [ack-destroy]
# cannot reach it). Job-scoped and comment-stripped, per T60g.
t_undecidable_halt_wired_and_upstream() {
  local block code ok=1 detail='' halt_off sum_off
  block="$(_job_block "$WORKFLOW_YML" "apply")"
  code="$(grep -vE '^[[:space:]]*#' <<<"$block" || true)"
  grep -qF "undecidable_entries=\$(echo \"\$counts\" | jq -r '.undecidable_entries')" <<<"$code" || { ok=0; detail="${detail} not-parsed;"; }
  grep -qF '! "$undecidable_entries" =~ ^[0-9]+$' <<<"$code" || { ok=0; detail="${detail} not-validated;"; }
  halt_off="$(grep -n '\[\[ "\$undecidable_entries" -gt 0 \]\]' <<<"$code" | head -1 | cut -d: -f1 || true)"
  sum_off="$(grep -n 'destroy_count=\$((resource_deletes' <<<"$code" | head -1 | cut -d: -f1 || true)"
  [[ -n "$halt_off" && -n "$sum_off" && "$halt_off" -lt "$sum_off" ]] || { ok=0; detail="${detail} halt_off=${halt_off:-none} sum_off=${sum_off:-none};"; }
  if [[ "$ok" -eq 1 ]]; then
    _report "T60k the undecidable-entries HALT is parsed, validated and upstream of the destroy_count sum" ok
  else
    _report "T60k the undecidable-entries HALT is parsed, validated and upstream of the destroy_count sum" fail "$detail"
  fi
}

t_luks_halt_message_names_the_counted_verbs() {
  # JOB-SCOPED AND COMMENT-STRIPPED, like T60g one function above — which is exactly the treatment
  # this arm shipped without. MEASURED: commenting out the single `echo "::error::"` line the
  # operator actually reads during the incident left the suite at 73 passed, 0 failed with T60i
  # still [ok], because the commented line still carries the message text. T60g reds on the block
  # but never reads the message, so the one line that matters could be deleted silently. Same
  # cq-assert-anchor-not-bare-token class this commit family closed eight instances of.
  local wf="$WORKFLOW_YML" line ok=1 missing='' block code
  block="$(_job_block "$wf" "apply")"
  code="$(grep -vE '^[[:space:]]*#' <<<"$block" || true)"
  line="$(grep -F 'LUKS passphrase resource(s) (inngest or workspaces' <<<"$code" | head -1 || true)"
  # It must be an EMISSION, not merely text present in the job.
  grep -qF 'echo "::error::' <<<"$line" || { ok=0; missing="${missing} not-an-::error::-emission"; }
  if [[ -z "$line" ]]; then
    _report "T60i the LUKS HALT message names the verbs the counter counts" fail "the HALT message line is gone"
    return
  fi
  local v
  for v in CREATE UPDATE DELETE FORGET 'could not be read'; do
    grep -qF "$v" <<<"$line" || { ok=0; missing="${missing} ${v}"; }
  done
  if [[ "$ok" -eq 1 ]]; then
    _report "T60i the LUKS HALT message names every verb the counter counts (update/delete/forget/undecidable)" ok
  else
    _report "T60i the LUKS HALT message names every verb the counter counts" fail "message omits:${missing}"
  fi
}

t_luks_counter_undecidable_actions_fails_closed() {
  local addr='doppler_secret.inngest_redis_luks_key' got want ok=1 detail=''
  local shape tmp; tmp="$(mktemp)"
  for shape in '[]:1' '["delete"]:1' '["update"]:1' '["forget"]:1' '["no-op"]:0' '["create"]:0'; do
    want="${shape##*:}"
    printf '{"resource_changes":[{"address":"%s","type":"doppler_secret","change":{"actions":%s,"before":{"id":"x"},"after":null}}]}' \
      "$addr" "${shape%:*}" > "$tmp"
    got="$(jq -f "$FILTER" "$tmp" | jq -r '.luks_passphrase_rotations')"
    [[ "$got" == "$want" ]] || { ok=0; detail="${detail} actions=${shape%:*} got=${got} want=${want}"; }
  done
  rm -f "$tmp"
  if [[ "$ok" -eq 1 ]]; then
    _report "T60h luks_passphrase_rotations fails CLOSED on an undecidable verb set, open on no-op/create" ok
  else
    _report "T60h luks_passphrase_rotations fails closed on an undecidable verb set" fail "$detail"
  fi
}

t_apply_job_luks_halt_job_scoped() {
  # The name promised job-scoping; the body did neither job-scoping nor comment-stripping, and
  # every token it grepped for ALSO appears in the prose that documents the HALT. Measured: the
  # whole HALT block plus its parse line commented out (14 lines) left this suite at 56 passed,
  # 0 failed, exit 0 — the arm was reading the workflow's own explanation of the code it deleted.
  # Same defect T54's header already warned about, in the arm added right below it.
  local block code halt_off sum_off
  block="$(_job_block "$WORKFLOW_YML" "apply")"
  if [[ -z "$block" ]]; then
    _report "T60g apply block extracts non-empty" fail "empty block — extractor broken"
    return
  fi
  code="$(grep -vE '^[[:space:]]*#' <<<"$block" || true)"

  local ok=1
  grep -qF 'luks_rotations=$(echo "$counts" | jq -r '"'"'.luks_passphrase_rotations'"'"')' <<<"$code" || ok=0
  grep -qF '[[ "$luks_rotations" -gt 0 ]]' <<<"$code" || ok=0
  # Offsets are WITHIN the stripped apply block, so the ordering claim is about executable lines in
  # the job that runs them — not about two file positions that may sit in different jobs entirely.
  #
  # `|| true` on both is load-bearing, not defensive noise: this suite runs under `set -euo
  # pipefail`, so a `grep` matching nothing kills the function in the EXACT case this arm exists to
  # report. Measured before that fix: the `-gt 999` mutant produced no verdict line and no suite
  # summary, and the run "failed" rc=1 for the wrong reason.
  halt_off="$(grep -n '\[\[ "\$luks_rotations" -gt 0 \]\]' <<<"$code" | head -1 | cut -d: -f1 || true)"
  sum_off="$(grep -n 'destroy_count=\$((resource_deletes' <<<"$code" | head -1 | cut -d: -f1 || true)"
  [[ -n "$halt_off" && -n "$sum_off" && "$halt_off" -lt "$sum_off" ]] || ok=0

  if [[ "$ok" -eq 1 ]]; then
    _report "T60g the apply job HALTs on luks_passphrase_rotations, before the destroy_count sum (job-scoped, comments stripped)" ok
  else
    _report "T60g the apply job HALTs on luks_passphrase_rotations, before the destroy_count sum" fail \
      "halt_off=${halt_off:-none} sum_off=${sum_off:-none} (offsets are within the stripped apply block)"
  fi
}

# ── #9377 decision A2: the workspaces passphrase pair joins the non-ackable HALT ─────────────────────
#
# random_password.workspaces_luks (web-1), random_password.workspaces_luks_web (web-class) and their two
# Doppler copies are -target-reachable from the per-merge apply (the web copy and its password directly; web-1's
# password as a dependency of the web key until the swap, and always as the pair named for defense in depth).
# A rotation leaves the LUKS header cut from the OLD value with no surviving copy. `[ack-destroy]` cannot tell
# a passphrase replace from any other delete in the same merge, so it must not reach it. A CREATE of the
# web-class passphrase halts too since the retirement change for #9372 (its single-use create workflow is retired, so a
# planned create means state lost the entry), and so does a CREATE of the inngest passphrase since #9879 (the recut route is
# retired, #8285); a create at the other four addresses, the two Doppler copies included,
# stays legal (a key-copy-alone create restores the same state-held value; CTO ruling 2026-10-06).
WL_ADDRS=(
  random_password.workspaces_luks
  random_password.workspaces_luks_web
  doppler_secret.workspaces_luks_key
  doppler_secret.workspaces_luks_web_key
)

# TEST-SIDE literal: the addresses whose CREATE must halt (the web-class passphrase, and the inngest passphrase since
# #9879). Never derived from the filter, or emptying the filter's own list would shrink the expectation with it and every
# row below would stay green.
WL_CREATE_HALT=(
  random_password.workspaces_luks_web
  random_password.inngest_redis_luks
)
_wl_create_want() { # <bare address> -> 1 when a CREATE there must count, else 0
  local x
  for x in "${WL_CREATE_HALT[@]}"; do [[ "$x" == "$1" ]] && { printf 1; return; }; done
  printf 0
}

t_workspaces_passphrase_replace_halts() {
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-rotation.json")
  if [[ "$out" == "4:1" ]]; then
    _report "T64 a workspaces passphrase REPLACE HALTs (all four addresses counted, rc=1)" ok
  else
    _report "T64 a workspaces passphrase REPLACE HALTs" fail "got '$out' want '4:1'"
  fi
}

t_workspaces_passphrase_no_ack_bypass() {
  local msg=$'chore: unrelated delete\n\n[ack-destroy]\n\nRef #9377.'
  local legacy; legacy=$(_run_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-rotation.json" "$msg")
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-rotation.json")
  if [[ "$legacy" == "2:0:0:2:0" && "$out" == "4:1" ]]; then
    _report "T64b [ack-destroy] cannot bypass the workspaces passphrase HALT (legacy rc=0, luks rc=1)" ok
  else
    _report "T64b [ack-destroy] cannot bypass the workspaces passphrase HALT" fail \
      "got legacy='$legacy' (want '2:0:0:2:0') luks='$out' (want '4:1')"
  fi
}

t_workspaces_passphrase_forget_halts() {
  local legacy; legacy=$(_run_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-forget.json" "chore: drop from state")
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-forget.json")
  if [[ "$legacy" == "0:0:0:0:0" && "$out" == "1:1" ]]; then
    _report "T64c a state-drop (forget) of the web key copy HALTs although the legacy gate is silent" ok
  else
    _report "T64c a state-drop (forget) of the web key copy HALTs" fail "got legacy='$legacy' (want '0:0:0:0:0') luks='$out' (want '1:1')"
  fi
}

# MUST-HALT: a CREATE of the web-class passphrase. Its single-use create workflow is retired, so a planned create
# means state lost the entry, and applying it would mint a new passphrase over the live header. The fixture holds the
# password create AND the key-copy create; only the password counts, so it reads 1, rc=1.
_t64d_holds() { [[ "$1" == "1:1" ]]; } # the must-HALT predicate, shared with the T64n harness row so that row cannot restate it
t_workspaces_passphrase_create_halts() {
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-first-create.json")
  if _t64d_holds "$out"; then
    _report "T64d a CREATE of the web-class passphrase HALTs (one create counted, rc=1; which address counted is pinned by T64n and T64e)" ok
  else
    _report "T64d a CREATE of the web-class passphrase HALTs" fail "got '$out' want '1:1'"
  fi
}

# MUST-STAY-LEGAL and SUITE-SIDE HARNESS rows for the create arm (Guard 1).
#  (1) a create at the OTHER four addresses reads 0 (the two Doppler copies, web-1 pair), and a no-op at all six reads 0:
#      widening the arm to all six, or counting no-op, reds this row.
#  (2) the T64d expectation is not satisfiable by a plan that does nothing: with the first-create fixture's actions
#      changed from ["create"] to ["no-op"] the T64d predicate ("1:1") must NOT hold, so a must-HALT row that passes
#      on a no-op is caught here.
t_workspaces_passphrase_create_scope_and_harness() {
  local tmp detail='' a got
  tmp="$(mktemp)"
  # the key copy of the web-class pair is in this list ON PURPOSE: a create of it alone restores the same state-held value
  for a in doppler_secret.inngest_redis_luks_key random_password.workspaces_luks doppler_secret.workspaces_luks_key doppler_secret.workspaces_luks_web_key; do
    printf '{"resource_changes":[{"address":"%s","type":"x","change":{"actions":["create"],"before":null,"after":{"id":"x"}}}]}' "$a" > "$tmp"
    got="$(jq -f "$FILTER" "$tmp" | jq -r '.luks_passphrase_rotations')"
    [[ "$got" == "0" ]] || detail="${detail} create@${a}=${got}(want 0);"
  done
  for a in "${WL_CREATE_HALT[@]}" doppler_secret.workspaces_luks_web_key random_password.workspaces_luks doppler_secret.workspaces_luks_key doppler_secret.inngest_redis_luks_key; do
    printf '{"resource_changes":[{"address":"%s","type":"x","change":{"actions":["no-op"],"before":{"id":"x"},"after":{"id":"x"}}}]}' "$a" > "$tmp"
    got="$(jq -f "$FILTER" "$tmp" | jq -r '.luks_passphrase_rotations')"
    [[ "$got" == "0" ]] || detail="${detail} no-op@${a}=${got}(want 0);"
  done
  # harness row: the T64d predicate against a no-op copy of its own fixture must NOT hold
  jq '.resource_changes |= map(.change.actions = ["no-op"])' "$FIXTURES/tfplan-workspaces-luks-passphrase-first-create.json" > "$tmp"
  got="$(_run_luks_rotation_gate "$tmp")"
  ! _t64d_holds "$got" || detail="${detail} T64d-predicate-holds-on-a-no-op-plan(${got});"
  rm -f "$tmp"
  if [[ -z "$detail" ]]; then
    _report "T64n a create at the other four addresses (both Doppler key copies included) and a no-op at all six read 0, and the must-HALT predicate does not hold on a no-op plan" ok
  else
    _report "T64n create scope (the web-class and inngest passphrases only) and the must-HALT harness row" fail "$detail"
  fi
}

# Instrument check for the create arm: remove ONE member from `luks_passphrase_create_halt_addrs` only (the six-address
# list keeps it, so the update/delete rows stay green) and the per-address row must go red for that member. The mutation
# is confined to the create list's own block, and its landing is checked.
t_workspaces_passphrase_create_arm_mutants_caught() {
  local a mut
  for a in "${WL_CREATE_HALT[@]}"; do
    mut="$(mktemp)"
    sed "/^def luks_passphrase_create_halt_addrs: \\[/,/^\\];/ s/\"${a}\"/\"${a}-mutant-removed\"/" "$FILTER" > "$mut"
    if cmp -s "$FILTER" "$mut"; then
      _report "T64o mutant: removing ${a} from the create list" fail "the mutation did not land (list or member absent from the filter)"
    elif [[ -z "$(_wl_shape_check "$FILTER" "$a" 1)" && -n "$(_wl_shape_check "$mut" "$a" 1)" ]]; then
      _report "T64o mutant: removing ${a} from the create list is caught by the per-address row (control green)" ok
    else
      _report "T64o mutant: removing ${a} from the create list is caught by the per-address row" fail "control or mutant verdict wrong"
    fi
    rm -f "$mut"
  done
}

# One entry at ONE address, every verb shape: each of the four addresses must score on update/delete/forget/
# unreadable, on create only at the WL_CREATE_HALT address, and never on no-op. Removing any one address from the
# filter reds its row.
_wl_shape_check() { # <filter file> <address> [create-want 0|1] -> prints a detail string of mismatches (empty = all as wanted)
  local filter="$1" addr="$2" cw="${3:-0}" shape want got detail='' tmp; tmp="$(mktemp)"
  for shape in '[]:1' '["delete"]:1' '["delete","create"]:1' '["create","delete"]:1' '["create","update"]:1' '["update"]:1' '["forget"]:1' '["no-op"]:0' "[\"create\"]:${cw}"; do
    want="${shape##*:}"
    printf '{"resource_changes":[{"address":%s,"type":"x","change":{"actions":%s,"before":{"id":"x"},"after":null}}]}' \
      "$(jq -Rn --arg a "$addr" '$a')" "${shape%:*}" > "$tmp"
    got="$(jq -f "$filter" "$tmp" | jq -r '.luks_passphrase_rotations')"
    [[ "$got" == "$want" ]] || detail="${detail} ${addr} actions=${shape%:*} got=${got} want=${want};"
  done
  rm -f "$tmp"
  printf '%s' "$detail"
}

t_workspaces_passphrase_every_address_counted() {
  local a detail='' d
  for a in "${WL_ADDRS[@]}"; do
    d="$(_wl_shape_check "$FILTER" "$a" "$(_wl_create_want "$a")")"; detail="${detail}${d}"
  done
  if [[ -z "$detail" ]]; then
    _report "T64e each of the four workspaces passphrase addresses scores on update/delete/forget/unreadable, a create counts at the web-class and the inngest passphrase addresses only (never the key copy), and no-op never counts" ok
  else
    _report "T64e each of the four workspaces passphrase addresses is counted" fail "$detail"
  fi
}

# HARNESS ROWS (instrument self-check): remove ONE address from a copy of the filter and the per-address check
# for that address MUST go red. A row that stays green with the address removed proves nothing.
t_workspaces_passphrase_removal_mutants_caught() {
  local a mut label
  for a in "${WL_ADDRS[@]}"; do
    mut="$(mktemp)"
    sed "s/\"${a}\"/\"${a}-mutant-removed\"/" "$FILTER" > "$mut"
    if cmp -s "$FILTER" "$mut"; then
      _report "T64f mutant: removing ${a} from the filter" fail "the mutation did not land (address not literal in the filter)"
    elif [[ -n "$(_wl_shape_check "$mut" "$a" "$(_wl_create_want "$a")")" ]]; then
      _report "T64f mutant: removing ${a} from the filter is caught by the per-address check" ok
    else
      _report "T64f mutant: removing ${a} from the filter is caught by the per-address check" fail "the mutant filter still scored ${a}"
    fi
    rm -f "$mut"
  done
}

# NEGATIVE NEIGHBOURS (population). The per-address rows above prove each listed address IS counted; nothing proved a
# near-name is NOT. Adding `doppler_secret.workspaces_luks_web_header_bucket` to luks_passphrase_addrs kept the suite
# green, and that secret is -target-reachable and legitimately updatable on a routine merge: it would have turned an
# ordinary header-bucket edit into an un-ackable HALT. Each neighbour must score ZERO on update and on a replace.
WL_NEIGHBOURS=(
  doppler_secret.workspaces_luks_header_bucket
  doppler_secret.workspaces_luks_header_r2_endpoint
  doppler_secret.workspaces_luks_web_header_bucket
  doppler_secret.workspaces_luks_web_header_r2_endpoint
  doppler_secret.workspaces_luks_heartbeat_url
  doppler_service_token.workspaces_luks_fresh_boot_web
  doppler_service_token.workspaces_luks_fresh_boot
  doppler_service_token.workspaces_luks
  random_password.workspaces_luks_web_x
  random_password.workspaces_luks_x
  doppler_secret.workspaces_luks_web_key_x
  'random_password.workspaces_luks_web_x["web-2"]'
  'doppler_secret.workspaces_luks_web_header_bucket["web-2"]'
  'module.x["a\".b"].random_password.workspaces_luks_web_x'
)

_wl_neighbour_check() { # <filter file> <address> -> mismatch detail (empty = scored 0 on every mutating verb)
  local filter="$1" addr="$2" shape got detail='' tmp; tmp="$(mktemp)"
  for shape in '["update"]' '["delete","create"]' '["delete"]' '["forget"]'; do
    printf '{"resource_changes":[{"address":%s,"type":"x","change":{"actions":%s,"before":{"id":"x"},"after":null}}]}' \
      "$(jq -Rn --arg a "$addr" '$a')" "$shape" > "$tmp"
    got="$(jq -f "$filter" "$tmp" | jq -r '.luks_passphrase_rotations')"
    [[ "$got" == "0" ]] || detail="${detail} ${addr} actions=${shape} got=${got} want=0;"
  done
  rm -f "$tmp"
  printf '%s' "$detail"
}

t_workspaces_passphrase_neighbours_not_counted() {
  local a detail='' d
  for a in "${WL_NEIGHBOURS[@]}"; do
    d="$(_wl_neighbour_check "$FILTER" "$a")"; detail="${detail}${d}"
  done
  if [[ -z "$detail" ]]; then
    _report "T64h near-name neighbours of the passphrase set (other header secrets, fresh-boot tokens, decoys) score ZERO on update and replace" ok
  else
    _report "T64h near-name neighbours of the passphrase set score zero" fail "$detail"
  fi
}

# Instrument check: widening the set by ONE neighbour must red the neighbour row (an unmutated control first).
t_workspaces_passphrase_widening_mutant_caught() {
  local mut n=doppler_secret.workspaces_luks_web_header_bucket
  mut="$(mktemp)"
  sed "s/^  \"doppler_secret.workspaces_luks_web_key\"\$/  \"doppler_secret.workspaces_luks_web_key\",\n  \"${n}\"/" "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T64i mutant: adding a neighbour to luks_passphrase_addrs" fail "the mutation did not land"
  elif [[ -z "$(_wl_neighbour_check "$FILTER" "$n")" && -n "$(_wl_neighbour_check "$mut" "$n")" ]]; then
    _report "T64i mutant: adding ${n} to luks_passphrase_addrs is caught by the neighbour row (control green)" ok
  else
    _report "T64i mutant: adding a neighbour to luks_passphrase_addrs is caught by the neighbour row" fail "control or mutant verdict wrong"
  fi
  rm -f "$mut"
}

# INDEXED / MODULE-PREFIXED addresses of a listed resource are the same secret (a for_each/count rebirth, #9372, plans
# `random_password.workspaces_luks_web["web-2"]`). Each form of each of the four addresses must score on a replace and
# score on create only where the bare address does (the WL_CREATE_HALT address); the inngest pair is covered by the
# same normalization.
t_workspaces_passphrase_indexed_forms_counted() {
  local a f detail='' d
  for a in "${WL_ADDRS[@]}" random_password.inngest_redis_luks doppler_secret.inngest_redis_luks_key; do
    for f in "${a}[\"web-2\"]" "${a}[0]" "module.x.${a}" "module.x[\"k.j\"].${a}[0]" "module.a.module.b.${a}" \
             "module.x[\"a\\\".b\"].${a}" "module.x[\"a\\\"b\"].${a}[0]"; do
      d="$(_wl_shape_check "$FILTER" "$f" "$(_wl_create_want "$a")")"; detail="${detail}${d}"
    done
  done
  if [[ -z "$detail" ]]; then
    _report "T64j indexed and module-prefixed forms of each listed passphrase address score like the bare address" ok
  else
    _report "T64j indexed and module-prefixed forms of each listed passphrase address are counted" fail "$detail"
  fi
}

t_workspaces_passphrase_indexed_fixture_halts() {
  local out; out=$(_run_luks_rotation_gate "$FIXTURES/tfplan-workspaces-luks-passphrase-indexed-rotation.json")
  if [[ "$out" == "4:1" ]]; then
    _report "T64k an INDEXED / module-prefixed workspaces passphrase rotation plan HALTs (4 entries counted, rc=1)" ok
  else
    _report "T64k an indexed workspaces passphrase rotation plan HALTs" fail "got '$out' want '4:1'"
  fi
}

# Instrument check: the normalization is what scores the indexed forms. With it removed (plain `.address`), the
# indexed fixture must read 0 — otherwise T64j/T64k pass for an unrelated reason.
t_workspaces_passphrase_normalization_mutant_caught() {
  local mut got
  mut="$(mktemp)"
  sed 's/select(IN(\.address | strings | luks_passphrase_base; luks_passphrase_addrs\[\]))/select(IN(.address; luks_passphrase_addrs[]))/' "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T64l mutant: dropping the index/module normalization" fail "the mutation did not land"
    rm -f "$mut"; return
  fi
  got="$(jq -f "$mut" "$FIXTURES/tfplan-workspaces-luks-passphrase-indexed-rotation.json" | jq -r '.luks_passphrase_rotations')"
  if [[ "$got" == "0" && -n "$(_wl_shape_check "$mut" 'random_password.workspaces_luks_web["web-2"]' 1)" ]]; then
    _report "T64l mutant: dropping the index/module normalization is caught (indexed fixture reads 0, row reds)" ok
  else
    _report "T64l mutant: dropping the index/module normalization is caught" fail "mutant read '${got}' on the indexed fixture"
  fi
  rm -f "$mut"
}

# EXECUTED, not text-pinned. T60g/T64g read the HALT's text; inserting `[[ -n "${ALLOW_LUKS:-}" ]] && exit 0` before its
# `exit 1` left every one of them green. This row runs the REAL apply-step script, comment-stripped, from the START of
# the step's `run:` block (the plan command included, with `doppler` and `terraform` replaced by PATH stubs that serve
# the fixture) through the line before the destroy_count sum: every executable line that stands between the step start
# and the ackable gate. It runs with the step's REAL environment shape (HEAD_MSG, the ack source, set to a message
# carrying [ack-destroy], [ack-luks] and [skip-web-platform-apply]; plus ALLOW_LUKS and SKIP_LUKS) under `bash -e`
# (the step has no `shell:` key, so GitHub runs `bash -e {0}`). The rotation plan must exit 1 AND print the offending
# plan lines from the explicit six-address grep (30 unrelated `_luks` lines precede them in the stub tfplan.txt, so a
# generic grep | head -20 would hide them); the web-class create plan and the inngest create+create plan must exit 1, and an inngest Doppler-copy-alone create plan and the real baseline plan must fall through (rc 0).
# Results are returned in APPLY_SPAN_RC / APPLY_SPAN_OUT (globals, so no output-file operand is needed).
APPLY_SPAN_RC=''; APPLY_SPAN_OUT=''
_run_apply_halt_span() { # <fixture> <tfplan.txt> [mutate-sed-expr]
  local fixture="$1" txt="$2" mut="${3:-}" block code span w
  block="$(_job_block "$WORKFLOW_YML" "apply")"
  code="$(grep -vE '^[[:space:]]*#' <<<"$block" || true)"
  # The run block that holds the destroy guard: lines after the LAST `run:` header seen before the destroy_count sum.
  span="$(awk '/^ *run: *[|>]/ { buf=""; next } /^ *destroy_count=\$\(\(resource_deletes/ { if (buf ~ /counts=\$\(jq -f /) { printf "%s", buf; exit } } { buf = buf $0 "\n" }' <<<"$code")"
  if [[ -n "$mut" ]]; then span="$(sed -E "$mut" <<<"$span")"; fi
  w="$(mktemp -d)"
  mkdir -p "$w/bin"
  printf '#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done; shift; exec "$@"\n' > "$w/bin/doppler"
  printf '#!/bin/sh\ncase "$1 $2" in\n  "plan -no-color") : > tfplan ;;\n  "show -no-color") cat "$STUB_TXT" ;;\n  "show -json") cat "$STUB_JSON" ;;\n  *) echo "stub terraform: unexpected: $*" >&2; exit 97 ;;\nesac\n' > "$w/bin/terraform"
  chmod +x "$w/bin/doppler" "$w/bin/terraform"
  _with_deploy_policy < "$fixture" > "$w/plan.json"; cp "$txt" "$w/plan.txt"
  printf '%s\n' "$span" > "$w/span.sh"
  # The deploy-policy gate reads tunnel.tf's committed deploy id; these rows judge the HALTs, so the nil
  # placeholder is filled in a workspace copy (a no-op once minted; test-deploy-access-token-forget.sh Q8 owns it).
  mkdir -p "$w/ws/apps/web-platform/infra"; ln -s "$REPO_ROOT/tests" "$w/ws/tests"
  sed 's/"00000000-0000-0000-0000-000000000000"/"00000000-0000-4000-8000-0000000000a1"/' \
    "$REPO_ROOT/apps/web-platform/infra/tunnel.tf" > "$w/ws/apps/web-platform/infra/tunnel.tf"
  APPLY_SPAN_RC=0
  APPLY_SPAN_OUT="$( cd "$w" && env -i PATH="$w/bin:$PATH" HOME="$w" GITHUB_WORKSPACE="$w/ws" INFRA_DIR="$w" \
      DOPPLER_TOKEN=stub CI_SSH_PUB=stub STUB_TXT="$w/plan.txt" STUB_JSON="$w/plan.json" \
      HEAD_MSG=$'chore: unrelated\n\n[ack-destroy]\n[ack-luks]\n[skip-web-platform-apply]' ALLOW_LUKS=1 SKIP_LUKS=1 SKIP_GUARD=1 \
      bash -e span.sh 2>&1 )" || APPLY_SPAN_RC=$?
  rm -rf "$w"
}

t_apply_job_luks_halt_executes() {
  local txt rc_rot out_rot rc_new rc_base a detail='' i
  txt="$(mktemp)"
  for i in $(seq 1 30); do printf '  # hcloud_volume.workspaces_luks_noise%s will be created\n' "$i"; done > "$txt"
  while IFS= read -r a; do printf '  # %s must be replaced\n' "$a"; done < <(_luks_addrs) >> "$txt"
  printf 'Plan: 4 to add, 2 to change, 2 to destroy.\n' >> "$txt"

  _run_apply_halt_span "$FIXTURES/tfplan-workspaces-luks-passphrase-rotation.json" "$txt"
  rc_rot="$APPLY_SPAN_RC"; out_rot="$APPLY_SPAN_OUT"
  [[ "$rc_rot" == "1" ]] || detail="${detail} rotation-rc=${rc_rot}(want 1);"
  grep -q 'LUKS passphrase resource' <<<"$out_rot" || detail="${detail} rotation-halt-message-missing;"
  while IFS= read -r a; do
    grep -qE "^  # ${a//./\\.} must be replaced\$" <<<"$out_rot" || detail="${detail} grep-output-lacks:${a};"
  done < <(_luks_addrs)
  grep -q 'noise' <<<"$out_rot" && detail="${detail} grep-printed-unrelated-luks-lines;"
  grep -q '^Plan: ' <<<"$out_rot" || detail="${detail} grep-output-lacks-Plan-line;"

  _run_apply_halt_span "$FIXTURES/tfplan-workspaces-luks-passphrase-first-create.json" "$txt"
  rc_new="$APPLY_SPAN_RC"
  [[ "$rc_new" == "1" ]] || detail="${detail} web-class-create-rc=${rc_new}(want 1):${APPLY_SPAN_OUT:0:200};"
  grep -q 'LUKS passphrase resource' <<<"$APPLY_SPAN_OUT" || detail="${detail} web-class-create-halt-message-missing;"
  _run_apply_halt_span "$FIXTURES/tfplan-inngest-luks-passphrase-first-create.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "1" ]] || detail="${detail} inngest-create-pair-rc=${APPLY_SPAN_RC}(want 1):${APPLY_SPAN_OUT:0:200};"
  grep -q 'LUKS passphrase resource' <<<"$APPLY_SPAN_OUT" || detail="${detail} inngest-create-pair-halt-message-missing;"
  local keyplan; keyplan="$(mktemp)"; _inngest_pair_plan null '["create"]' | _with_deploy_policy > "$keyplan"
  _run_apply_halt_span "$keyplan" "$txt"
  [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} inngest-key-copy-create-alone-rc=${APPLY_SPAN_RC}(want 0):${APPLY_SPAN_OUT:0:200};"
  rm -f "$keyplan"
  _run_apply_halt_span "$FIXTURES/tfplan-web-platform-real-baseline.json" "$txt"
  rc_base="$APPLY_SPAN_RC"
  [[ "$rc_base" == "0" ]] || detail="${detail} real-baseline-rc=${rc_base}(want 0):${APPLY_SPAN_OUT:0:200};"

  # Instrument check: the executor must SEE each way of skipping or neutering the HALT. Every mutation below is
  # applied to the extracted step text and must turn the rotation plan's rc into 0 — otherwise the rows above cannot
  # red. The first two are keyed on HEAD_MSG, the real ack source: a bypass on a variable the harness never sets
  # would not fire here (those are the allow-list's job, in the parity suite). The last four are the one-line edits an
  # allow-list of line SHAPES accepted: each defeats the HALT when run UNCHECKED (rc 0 below), which is why the parity
  # suite's closed-sequence checker rows for them are load-bearing and not decorative.
  local -a MUTS=(
    '/luks_rotations" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1[[ -n "${ALLOW_LUKS:-}" ]] \&\& exit 0\n\1exit 1/'
    '/luks_rotations" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1exit 0/'
    's/^( *)(luks_rotations=.*)$/\1\2\n\1[[ "$HEAD_MSG" == *"[ack-luks]"* ]] \&\& luks_rotations=0/'
    's/^( *)(luks_rotations=.*)$/\1\2\n\1echo x; [[ -n "${SKIP_LUKS:-}" ]] \&\& exit 0/'
    's/^( *)(counts=.*)$/\1[[ "$HEAD_MSG" == *"[skip-web-platform-apply]"* ]] \&\& exit 0\n\1\2/'
    's/^( *)(set -euo pipefail)$/\1\2\n\1[[ -n "${SKIP_GUARD:-}" ]] \&\& exit 0/'
    's/^( *)(if \[\[ "\$luks_rotations" -gt 0 \]\]; then)$/\1exit $rc\n\1\2/'
    's/^( *)(if \[\[ "\$luks_rotations" -gt 0 \]\]; then)$/\1if [[ $rc -ne 0 ]]; then\n\1\2/;/luks_rotations" -gt 0/,/^ *fi *$/ s/^( *)fi *$/\1fi\n\1fi/'
    's/^( *)(if \[\[ "\$luks_rotations" -gt 0 \]\]; then)$/\1echo "::error::${a[luks_rotations=0]:-}"\n\1\2/'
    's/^( *)(if \[\[ "\$luks_rotations" -gt 0 \]\]; then)$/\1grep -F x${a[luks_rotations=0]:-} tfplan.txt >\&2 || true\n\1\2/'
  )
  local -a MUT_NAMES=(ALLOW_LUKS-before-exit-1 exit-1-flipped-to-0 HEAD_MSG-counter-rewrite echo-prefixed-SKIP_LUKS-exit before-counts-jq-line step-start-short-circuit exit-rc-before-HALT rc-if-wrapper-plus-extra-fi echo-array-subscript-assignment grep-array-subscript-assignment)
  for i in "${!MUTS[@]}"; do
    _run_apply_halt_span "$FIXTURES/tfplan-workspaces-luks-passphrase-rotation.json" "$txt" "${MUTS[$i]}"
    [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} instrument-${MUT_NAMES[$i]}-rc=${APPLY_SPAN_RC}(want 0);"
  done
  rm -f "$txt"
  if [[ -z "$detail" ]]; then
    _report "T64m the REAL apply step, run from its start with the real ack env under bash -e, exits 1 on a rotation plan (explicit six-address grep, nothing truncated), on a web-class create and on an inngest create+create, falls through on an inngest Doppler-copy-alone create and the real baseline, and the executor sees each of 10 skip/neuter mutations" ok
  else
    _report "T64m the real apply step executes the luks HALT as a hard stop" fail "$detail"
  fi
}

# The six counted addresses, read from the filter itself so a seventh member cannot be added there and escape the
# HALT text and the plan-line grep (pattern 3: the list and its consumers share one source).
_luks_addrs() {
  sed -n '/^def luks_passphrase_addrs: \[/,/^\];/p' "$FILTER" | grep -o '"[^"]*"' | tr -d '"'
}

# The body of the apply job's `luks_rotations` HALT (comment-stripped code in $1), from its `if` to the `fi` at the
# same indent.
_luks_halt_body() {
  awk '/^ *if \[\[ "\$luks_rotations" -gt 0 \]\]; then *$/ { on=1 } on { print } on && /^ *fi *$/ { exit }' <<<"$1"
}

t_apply_job_luks_halt_names_workspaces() {
  local block code line ok=1 missing='' v
  block="$(_job_block "$WORKFLOW_YML" "apply")"
  code="$(grep -vE '^[[:space:]]*#' <<<"$block" || true)"
  # Emissions only (comment-stripped, `echo "::error::` lines): the operator reads these during the incident.
  local emitted; emitted="$(grep -F 'echo "::error::' <<<"$code" || true)"
  for v in 'random_password.workspaces_luks_web' 'doppler_secret.workspaces_luks_web_key' 'luksChangeKey' 'NEVER a replace' 'escrow-create workflow is retired' 'no documented or verified automated recovery' 'NOT a supported route' 'is not refused' '[skip-web-platform-apply]'; do
    grep -qF "$v" <<<"$emitted" || { ok=0; missing="${missing} ${v};"; }
  done
  # CREATE is required in the FIRST emission of the HALT body only: the uppercase verb also occurs in other emissions
  # of the job, so a job-wide grep would stay green with the HALT's own opening line reverted to its three-verb text.
  local first_emit; first_emit="$(_luks_halt_body "$code" | grep -F 'echo "::error::' | head -1 || true)"
  grep -qF 'CREATE' <<<"$first_emit" || { ok=0; missing="${missing} CREATE-in-first-emission;"; }
  grep -qF 'a CREATE counts at the web-class and inngest passphrases' <<<"$first_emit" || { ok=0; missing="${missing} create-scope-in-first-emission;"; }
  grep -qF 'CREATE, UPDATE, DELETE or FORGET' <<<"$first_emit" || { ok=0; missing="${missing} verb-list-in-first-emission;"; }
  # ABSENCE pins: the retracted recovery and the retired "only legal verb" sentence must not come back in any emission of the job
  for v in 'reviewed import' 'first create is the only legal verb' 'imports the existing state entry'; do
    ! grep -qF "$v" <<<"$emitted" || { ok=0; missing="${missing} retired-text-present:${v};"; }
  done
  # The offending-lines grep must name EVERY address of the counted set explicitly, derived from the filter's own
  # luks_passphrase_addrs (a generic `_luks` pattern matches 42 resource names, and the earlier anchor-free regex was
  # satisfied by the pre-change `inngest_redis_luks` pattern). Boundary-matched, so `random_password.workspaces_luks`
  # is not satisfied by its `_web` sibling, and the line must not truncate (`head`) the lines it exists to show.
  local gline a
  gline="$(_luks_halt_body "$code" | grep -v '^[[:space:]]*echo ' | grep 'tfplan\.txt' || true)"
  [[ -n "$gline" ]] || { ok=0; missing="${missing} plan-line-grep-absent;"; }
  [[ "$gline" != *'| head'* && "$gline" != *'|head'* ]] || { ok=0; missing="${missing} plan-line-grep-truncates;"; }
  while IFS= read -r a; do
    grep -qE "(^|[^A-Za-z0-9_])${a//./\\.}([^A-Za-z0-9_]|\$)" <<<"$gline" || { ok=0; missing="${missing} grep-lacks:${a};"; }
  done < <(_luks_addrs)
  if [[ "$ok" -eq 1 ]]; then
    _report "T64g the apply job's LUKS HALT names the workspaces pair, the re-key remediation, the CREATE halt with the retired route and the no-supported-recovery statement, and widens the plan-line grep" ok
  else
    _report "T64g the apply job's LUKS HALT names the workspaces pair and its remediation" fail "missing:${missing}"
  fi
}

# ── Hello-key destroy-guard counter (F1, PR A of #8211 / #12167): `relay_hello_key_changes` ─────────────────────────
#
# random_bytes.proxy_hello_hmac[0] and doppler_secret.proxy_hello_hmac_key[0] (apps/web-platform/infra/proxy-hello-hmac.tf)
# mint PROXY_HELLO_HMAC_KEY, the secret every relayed (proxied) session hello is signed with. Both are -target-reachable from
# the per-merge apply, and since the signed-hello change the key is READ, so a replace, update, delete or forget of the pair
# is a relay outage (the two hosts disagree on the key), not a no-op. `[ack-destroy]` cannot tell a key replace from any
# other delete in the same merge, so the counter is read OUTSIDE the destroy_count sum. A dedicated counter, not an edit to
# luks_passphrase_addrs: the LUKS set protects data already encrypted under the old value, its HALT text and its exact
# floor are LUKS-worded, and this failure is a rolling-deploy outage, not data loss (CTO ruling F1, 2026-11-09).
# Both addresses are `[0]`-indexed in a real plan (count-gated on host_proxy_tls_enabled), so the match goes through
# luks_passphrase_base. A CREATE halts at random_bytes only: a lone CREATE of the Doppler copy re-derives the state-held
# value and stays legal.
_run_relay_hello_gate() { # <fixture> [filter file] -> "n:rc"; ack-INDEPENDENT (no head_msg parameter, same shape as the LUKS gate)
  local fixture="$1" filter="${2:-$FILTER}" counts n rc=0
  if ! counts=$(jq -f "$filter" < "$fixture" 2>/dev/null); then
    echo "ERROR:99"
    return
  fi
  n=$(echo "$counts" | jq -r '.relay_hello_key_changes')
  if [[ ! "$n" =~ ^[0-9]+$ ]]; then
    echo "PARSE:1"
    return
  fi
  if [[ "$n" -gt 0 ]]; then
    rc=1
  fi
  echo "$n:$rc"
}

# TEST-SIDE literals: never derived from the filter, or emptying the filter's own list would shrink the expectation with it.
RH_ADDRS=(random_bytes.proxy_hello_hmac doppler_secret.proxy_hello_hmac_key)
RH_CREATE_HALT=(random_bytes.proxy_hello_hmac)
_rh_create_want() { # <bare address> -> 1 when a CREATE there must count, else 0
  local x
  for x in "${RH_CREATE_HALT[@]}"; do [[ "$x" == "$1" ]] && { printf 1; return; }; done
  printf 0
}

# One entry at ONE address, every verb shape: update/delete/forget/unreadable always score, create scores only where
# <create-want> is 1, no-op never scores. Prints a detail string of mismatches (empty = all as wanted).
_rh_shape_check() { # <filter file> <address> <create-want 0|1>
  local filter="$1" addr="$2" cw="${3:-0}" shape want got detail='' tmp; tmp="$(mktemp)"
  for shape in '[]:1' '["delete"]:1' '["delete","create"]:1' '["create","delete"]:1' '["create","update"]:1' '["update"]:1' '["forget"]:1' '["no-op"]:0' "[\"create\"]:${cw}"; do
    want="${shape##*:}"
    printf '{"resource_changes":[{"address":%s,"type":"x","change":{"actions":%s,"before":{"id":"x"},"after":null}}]}' \
      "$(jq -Rn --arg a "$addr" '$a')" "${shape%:*}" > "$tmp"
    got="$(jq -f "$filter" "$tmp" | jq -r '.relay_hello_key_changes')"
    [[ "$got" == "$want" ]] || detail="${detail} ${addr} actions=${shape%:*} got=${got} want=${want};"
  done
  rm -f "$tmp"
  printf '%s' "$detail"
}

t_relay_hello_replace_halts() { # T66a
  local out; out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-replace.json")
  if [[ "$out" == "2:1" ]]; then
    _report "T66a a REPLACE of the hello-key pair HALTs (both addresses counted, rc=1)" ok
  else
    _report "T66a a REPLACE of the hello-key pair HALTs" fail "got '$out' want '2:1'"
  fi
}

t_relay_hello_no_ack_bypass() { # T66b
  local msg=$'chore: unrelated delete\n\n[ack-destroy]\n\nRef #12289.'
  local legacy out
  legacy=$(_run_gate "$FIXTURES/tfplan-proxy-hello-replace.json" "$msg")
  out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-replace.json")
  if [[ "$legacy" == "2:0:0:2:0" && "$out" == "2:1" ]]; then
    _report "T66b [ack-destroy] cannot bypass the hello-key HALT (legacy rc=0, relay rc=1)" ok
  else
    _report "T66b [ack-destroy] cannot bypass the hello-key HALT" fail \
      "got legacy='$legacy' (want '2:0:0:2:0') relay='$out' (want '2:1')"
  fi
}

t_relay_hello_forget_halts() { # T66c
  local legacy out
  legacy=$(_run_gate "$FIXTURES/tfplan-proxy-hello-forget.json" "chore: drop from state")
  out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-forget.json")
  if [[ "$legacy" == "0:0:0:0:0" && "$out" == "2:1" ]]; then
    _report "T66c a state-drop (forget) of the hello-key pair HALTs although the legacy gate is silent" ok
  else
    _report "T66c a state-drop (forget) of the hello-key pair HALTs" fail "got legacy='$legacy' (want '0:0:0:0:0') relay='$out' (want '2:1')"
  fi
}

t_relay_hello_random_bytes_create_halts() { # T66d
  local legacy out
  legacy=$(_run_gate "$FIXTURES/tfplan-proxy-hello-create.json" "chore: create")
  out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-create.json")
  if [[ "$legacy" == "0:0:0:0:0" && "$out" == "1:1" ]]; then
    _report "T66d a CREATE of random_bytes.proxy_hello_hmac HALTs (one counted: the secret create alongside it is not), legacy gate silent" ok
  else
    _report "T66d a CREATE of random_bytes.proxy_hello_hmac HALTs" fail "got legacy='$legacy' (want '0:0:0:0:0') relay='$out' (want '1:1')"
  fi
}

t_relay_hello_secret_create_alone_legal() { # T66e
  local out; out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-secret-create-only.json")
  if [[ "$out" == "0:0" ]]; then
    _report "T66e a lone CREATE of doppler_secret.proxy_hello_hmac_key reads 0 (restores the state-held value, stays legal)" ok
  else
    _report "T66e a lone CREATE of doppler_secret.proxy_hello_hmac_key reads 0" fail "got '$out' want '0:0'"
  fi
}

t_relay_hello_noop_reads_zero() { # T66f
  local out; out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-noop.json")
  if [[ "$out" == "0:0" ]]; then
    _report "T66f the no-op pair (the routine per-merge shape after the key exists) reads 0" ok
  else
    _report "T66f the no-op pair reads 0" fail "got '$out' want '0:0'"
  fi
}

t_relay_hello_update_only_halts() { # T66g
  local legacy out
  legacy=$(_run_gate "$FIXTURES/tfplan-proxy-hello-secret-update.json" "chore: update")
  out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-secret-update.json")
  if [[ "$legacy" == "0:0:0:0:0" && "$out" == "1:1" ]]; then
    _report "T66g a bare UPDATE of the Doppler copy HALTs although no destroy counter moves" ok
  else
    _report "T66g a bare UPDATE of the Doppler copy HALTs" fail "got legacy='$legacy' (want '0:0:0:0:0') relay='$out' (want '1:1')"
  fi
}

t_relay_hello_indexed_forms_counted() { # T66h
  local a f detail='' d
  for a in "${RH_ADDRS[@]}"; do
    for f in "$a" "${a}[0]" "${a}[\"web-2\"]" "module.x.${a}" "module.x[\"k.j\"].${a}[0]" "module.a.module.b.${a}" \
             "module.x[\"a\\\".b\"].${a}"; do
      d="$(_rh_shape_check "$FILTER" "$f" "$(_rh_create_want "$a")")"; detail="${detail}${d}"
    done
  done
  # previous_address sub-case: a state move off a key address (verb no-op) counts; a move onto one from elsewhere reads 0.
  local tmp got; tmp="$(mktemp)"
  for a in "${RH_ADDRS[@]}"; do
    printf '{"resource_changes":[{"address":"x.moved","previous_address":"%s[0]","type":"x","change":{"actions":["no-op"],"before":{"id":"x"},"after":{"id":"x"}}}]}' "$a" > "$tmp"
    got="$(jq -f "$FILTER" "$tmp" | jq -r '.relay_hello_key_changes')"
    [[ "$got" == "1" ]] || detail="${detail} previous_address=${a} got=${got} want=1;"
  done
  printf '{"resource_changes":[{"address":"x.moved","previous_address":"x.other","type":"x","change":{"actions":["no-op"],"before":{"id":"x"},"after":{"id":"x"}}}]}' > "$tmp"
  got="$(jq -f "$FILTER" "$tmp" | jq -r '.relay_hello_key_changes')"
  [[ "$got" == "0" ]] || detail="${detail} previous_address=unrelated got=${got} want=0;"
  # a key address that merely carries an UNRELATED previous_address (no-op) is still the routine merge reading
  for a in "${RH_ADDRS[@]}"; do
    printf '{"resource_changes":[{"address":"%s","previous_address":"x.other","type":"x","change":{"actions":["no-op"],"before":{"id":"x"},"after":{"id":"x"}}}]}' "$a" > "$tmp"
    got="$(jq -f "$FILTER" "$tmp" | jq -r '.relay_hello_key_changes')"
    [[ "$got" == "0" ]] || detail="${detail} key-address+unrelated-previous_address=${a} got=${got} want=0;"
  done
  # mutation (control green above): a filter that never reads previous_address must miss the moved-off-the-key case
  local mut; mut="$(mktemp)"
  sed '/^  relay_hello_key_changes: (/,/^  ),/ s/\.previous_address?/.previous_address_x?/g' "$FILTER" > "$mut"
  printf '{"resource_changes":[{"address":"x.moved","previous_address":"random_bytes.proxy_hello_hmac","type":"x","change":{"actions":["no-op"],"before":{"id":"x"},"after":{"id":"x"}}}]}' > "$tmp"
  if cmp -s "$FILTER" "$mut"; then detail="${detail} previous_address mutation did not land;"
  elif [[ "$(jq -f "$mut" "$tmp" | jq -r '.relay_hello_key_changes')" != "0" ]]; then detail="${detail} previous_address mutant still counts the move;"; fi
  # mutation 2: the clause counts ANY previous_address (drops the key-membership test) -> the unrelated-previous_address row must go red
  local mut2; mut2="$(mktemp)"
  sed '/^  relay_hello_key_changes: (/,/^  ),/ s/| IN(\.; relay_hello_key_addrs\[\]) \] | any)/| true ] | any)/g' "$FILTER" > "$mut2"
  printf '{"resource_changes":[{"address":"random_bytes.proxy_hello_hmac","previous_address":"x.other","type":"x","change":{"actions":["no-op"],"before":{"id":"x"},"after":{"id":"x"}}}]}' > "$tmp"
  if cmp -s "$FILTER" "$mut2"; then detail="${detail} previous_address membership mutation did not land;"
  elif [[ "$(jq -f "$mut2" "$tmp" | jq -r '.relay_hello_key_changes')" != "1" ]]; then detail="${detail} previous_address membership mutant not counting an unrelated previous_address;"; fi
  rm -f "$tmp" "$mut" "$mut2"
  if [[ -z "$detail" ]]; then
    _report "T66h indexed and module-prefixed forms of each hello-key address score like the bare address (create only at random_bytes)" ok
  else
    _report "T66h indexed and module-prefixed forms of each hello-key address are counted" fail "$detail"
  fi
}

_rh_neighbour_check() { # <filter file> <address> -> mismatch detail (empty = scored 0 on every mutating verb)
  local filter="$1" addr="$2" shape got detail='' tmp; tmp="$(mktemp)"
  for shape in '["update"]' '["delete","create"]' '["delete"]' '["forget"]' '[]'; do
    printf '{"resource_changes":[{"address":%s,"type":"x","change":{"actions":%s,"before":{"id":"x"},"after":null}}]}' \
      "$(jq -Rn --arg a "$addr" '$a')" "$shape" > "$tmp"
    got="$(jq -f "$filter" "$tmp" | jq -r '.relay_hello_key_changes')"
    [[ "$got" == "0" ]] || detail="${detail} ${addr} actions=${shape} got=${got} want=0;"
  done
  rm -f "$tmp"
  printf '%s' "$detail"
}

t_relay_hello_decoys_read_zero() { # T66i
  local out a detail='' d
  out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-decoys.json")
  [[ "$out" == "0:0" ]] || detail=" decoy fixture got '${out}' want '0:0';"
  for a in tls_private_key.proxy_server 'tls_private_key.proxy_server[0]' doppler_secret.proxy_tls_key doppler_secret.proxy_tls_cert \
           'doppler_secret.proxy_tls_cert[0]' random_bytes.other random_bytes.proxy_hello_hmac_x doppler_secret.proxy_hello_hmac_key_x \
           'random_bytes.proxy_hello_hmac_x[0]'; do
    d="$(_rh_neighbour_check "$FILTER" "$a")"; detail="${detail}${d}"
  done
  if [[ -z "$detail" ]]; then
    _report "T66i near-name neighbours of the hello-key pair (proxy TLS key and cert, other random_bytes) score ZERO on update, replace, delete, forget" ok
  else
    _report "T66i near-name neighbours of the hello-key pair score zero" fail "$detail"
  fi
}

t_relay_hello_undecidable_counts() { # T66j
  local out a detail=''
  out=$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-undecidable.json")
  [[ "$out" == "2:1" ]] || detail=" undecidable fixture got '${out}' want '2:1';"
  for a in "${RH_ADDRS[@]}"; do
    local tmp; tmp="$(mktemp)"
    printf '{"resource_changes":[{"address":"%s[0]","type":"x","change":{"actions":[],"before":{"id":"x"},"after":null}}]}' "$a" > "$tmp"
    [[ "$(jq -f "$FILTER" "$tmp" | jq -r '.relay_hello_key_changes')" == "1" ]] || detail="${detail} empty-actions@${a} did not count;"
    rm -f "$tmp"
  done
  if [[ -z "$detail" ]]; then
    _report "T66j an entry at the hello-key pair whose action list cannot be read (actions: []) counts, and the pair fixture HALTs" ok
  else
    _report "T66j an undecidable action list at the hello-key pair counts" fail "$detail"
  fi
}

# MUTANT ROWS (instrument checks): each edits a COPY of the filter, asserts the edit landed, and requires the control (the
# real filter) green and the mutant red on the row that exists to catch it.
t_relay_hello_mutant_random_bytes_removed() { # T66k
  local a=random_bytes.proxy_hello_hmac mut; mut="$(mktemp)"
  sed "/^def relay_hello_key_addrs: \\[/,/^\\];/ s/\"${a}\"/\"${a}-mutant-removed\"/" "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T66k mutant: removing ${a} from relay_hello_key_addrs" fail "the mutation did not land"
  elif [[ -z "$(_rh_shape_check "$FILTER" "$a" 1)" && -n "$(_rh_shape_check "$mut" "$a" 1)" ]]; then
    _report "T66k mutant: removing ${a} from relay_hello_key_addrs is caught by the per-address row (control green)" ok
  else
    _report "T66k mutant: removing ${a} from relay_hello_key_addrs is caught by the per-address row" fail "control or mutant verdict wrong"
  fi
  rm -f "$mut"
}

t_relay_hello_mutant_doppler_secret_removed() { # T66l
  local a=doppler_secret.proxy_hello_hmac_key mut; mut="$(mktemp)"
  sed "/^def relay_hello_key_addrs: \\[/,/^\\];/ s/\"${a}\"/\"${a}-mutant-removed\"/" "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T66l mutant: removing ${a} from relay_hello_key_addrs" fail "the mutation did not land"
  elif [[ -z "$(_rh_shape_check "$FILTER" "$a" 0)" && -n "$(_rh_shape_check "$mut" "$a" 0)" ]]; then
    _report "T66l mutant: removing ${a} from relay_hello_key_addrs is caught by the per-address row (control green)" ok
  else
    _report "T66l mutant: removing ${a} from relay_hello_key_addrs is caught by the per-address row" fail "control or mutant verdict wrong"
  fi
  rm -f "$mut"
}

t_relay_hello_mutant_normalization_dropped() { # T66m
  local mut ctl got; mut="$(mktemp)"
  sed 's/^          IN(\.address | strings | luks_passphrase_base; relay_hello_key_addrs\[\])$/          IN(.address; relay_hello_key_addrs[])/' "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T66m mutant: dropping the index/module normalization" fail "the mutation did not land"
    rm -f "$mut"; return
  fi
  ctl="$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-replace.json")"
  got="$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-replace.json" "$mut")"
  if [[ "$ctl" == "2:1" && "$got" == "0:0" && -n "$(_rh_shape_check "$mut" 'random_bytes.proxy_hello_hmac[0]' 1)" ]]; then
    _report "T66m mutant: dropping the index/module normalization is caught (the [0]-indexed replace fixture reads 0, the indexed row reds, control green)" ok
  else
    _report "T66m mutant: dropping the index/module normalization is caught" fail "control '${ctl}' (want 2:1), mutant '${got}' (want 0:0)"
  fi
  rm -f "$mut"
}

t_relay_hello_mutant_create_list_removed() { # T66n
  local a=random_bytes.proxy_hello_hmac mut ctl got; mut="$(mktemp)"
  sed "/^def relay_hello_key_create_halt_addrs: \\[/,/^\\];/ s/\"${a}\"/\"${a}-mutant-removed\"/" "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T66n mutant: removing ${a} from the create-halt list" fail "the mutation did not land"
    rm -f "$mut"; return
  fi
  ctl="$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-create.json")"
  got="$(_run_relay_hello_gate "$FIXTURES/tfplan-proxy-hello-create.json" "$mut")"
  if [[ "$ctl" == "1:1" && "$got" == "0:0" && -n "$(_rh_shape_check "$mut" "$a" 1)" && -z "$(_rh_shape_check "$FILTER" "$a" 1)" ]]; then
    _report "T66n mutant: removing ${a} from the create-halt list is caught (the create fixture reads 0, the create row reds, control green)" ok
  else
    _report "T66n mutant: removing ${a} from the create-halt list is caught" fail "control '${ctl}' (want 1:1), mutant '${got}' (want 0:0)"
  fi
  rm -f "$mut"
}

# EXECUTED, not text-pinned (the T64m shape for the hello-key HALT): the REAL apply-step text from the step start through the
# line before the destroy_count sum, under bash -e with the real ack env. A replace plan and a random_bytes create plan exit
# 1 and print the offending plan lines from the explicit two-address grep (30 unrelated lines precede them in the stub
# tfplan.txt, so a generic grep | head -20 would hide them); the lone secret create, the no-op pair and the real baseline fall
# through (rc 0); and the executor sees each way of skipping or neutering the HALT.
t_apply_job_relay_hello_halt_executes() { # T66o
  local txt i detail='' rc_rep out_rep
  txt="$(mktemp)"
  for i in $(seq 1 30); do printf '  # hcloud_volume.proxy_hello_noise%s will be created\n' "$i"; done > "$txt"
  printf '  # random_bytes.proxy_hello_hmac[0] must be replaced\n  # doppler_secret.proxy_hello_hmac_key[0] must be replaced\n' >> "$txt"
  printf 'Plan: 2 to add, 0 to change, 2 to destroy.\n' >> "$txt"

  _run_apply_halt_span "$FIXTURES/tfplan-proxy-hello-replace.json" "$txt"
  rc_rep="$APPLY_SPAN_RC"; out_rep="$APPLY_SPAN_OUT"
  [[ "$rc_rep" == "1" ]] || detail="${detail} replace-rc=${rc_rep}(want 1);"
  grep -q 'relay hello key resource' <<<"$out_rep" || detail="${detail} replace-halt-message-missing;"
  grep -q 'LUKS' <<<"$out_rep" && detail="${detail} halt-text-carries-LUKS-wording;"
  grep -qE '^  # random_bytes\.proxy_hello_hmac\[0\] must be replaced$' <<<"$out_rep" || detail="${detail} grep-output-lacks-random_bytes;"
  grep -qE '^  # doppler_secret\.proxy_hello_hmac_key\[0\] must be replaced$' <<<"$out_rep" || detail="${detail} grep-output-lacks-doppler_secret;"
  grep -q 'noise' <<<"$out_rep" && detail="${detail} grep-printed-unrelated-lines;"
  grep -q '^Plan: ' <<<"$out_rep" || detail="${detail} grep-output-lacks-Plan-line;"
  grep -qF '[skip-web-platform-apply]' <<<"$out_rep" || detail="${detail} UNWEDGE-text-missing;"

  _run_apply_halt_span "$FIXTURES/tfplan-proxy-hello-create.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "1" ]] || detail="${detail} random_bytes-create-rc=${APPLY_SPAN_RC}(want 1):${APPLY_SPAN_OUT:0:200};"
  _run_apply_halt_span "$FIXTURES/tfplan-proxy-hello-secret-update.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "1" ]] || detail="${detail} secret-update-rc=${APPLY_SPAN_RC}(want 1):${APPLY_SPAN_OUT:0:200};"
  _run_apply_halt_span "$FIXTURES/tfplan-proxy-hello-secret-create-only.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} secret-create-alone-rc=${APPLY_SPAN_RC}(want 0):${APPLY_SPAN_OUT:0:200};"
  _run_apply_halt_span "$FIXTURES/tfplan-proxy-hello-noop.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} noop-pair-rc=${APPLY_SPAN_RC}(want 0):${APPLY_SPAN_OUT:0:200};"
  _run_apply_halt_span "$FIXTURES/tfplan-web-platform-real-baseline.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} real-baseline-rc=${APPLY_SPAN_RC}(want 0):${APPLY_SPAN_OUT:0:200};"

  # Instrument check: the executor must SEE each way of skipping or neutering the HALT (each turns the replace plan's rc
  # into 0, otherwise the rows above cannot red). Keyed on HEAD_MSG / SKIP_GUARD, the variables the harness really sets.
  local -a MUTS=(
    '/relay_hello_key_changes" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1[[ "$HEAD_MSG" == *"[ack-destroy]"* ]] \&\& exit 0\n\1exit 1/'
    '/relay_hello_key_changes" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1exit 0/'
    's/^( *)(relay_hello_key_changes=.*)$/\1\2\n\1[[ "$HEAD_MSG" == *"[ack-destroy]"* ]] \&\& relay_hello_key_changes=0/'
    's/^( *)(relay_hello_key_changes=.*)$/\1\2\n\1echo x; [[ -n "${SKIP_GUARD:-}" ]] \&\& exit 0/'
    's/^( *)(set -euo pipefail)$/\1\2\n\1[[ -n "${SKIP_GUARD:-}" ]] \&\& exit 0/'
    's/^( *)(if \[\[ "\$relay_hello_key_changes" -gt 0 \]\]; then)$/\1exit $rc\n\1\2/'
    's/"\$relay_hello_key_changes" -gt 0 \]\]/"$relay_hello_key_changes" -gt 999 ]]/'
  )
  local -a MUT_NAMES=(HEAD_MSG-before-exit-1 exit-1-flipped-to-0 HEAD_MSG-counter-rewrite echo-prefixed-SKIP_GUARD-exit step-start-short-circuit exit-rc-before-HALT threshold-raised)
  for i in "${!MUTS[@]}"; do
    _run_apply_halt_span "$FIXTURES/tfplan-proxy-hello-replace.json" "$txt" "${MUTS[$i]}"
    [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} instrument-${MUT_NAMES[$i]}-rc=${APPLY_SPAN_RC}(want 0);"
  done
  rm -f "$txt"
  if [[ -z "$detail" ]]; then
    _report "T66o the REAL apply step, run from its start with the real ack env under bash -e, exits 1 on a hello-key replace, a random_bytes create and a secret update (explicit two-address grep, no LUKS wording), falls through on a lone secret create, the no-op pair and the real baseline, and the executor sees each of 7 skip/neuter mutations" ok
  else
    _report "T66o the real apply step executes the hello-key HALT as a hard stop" fail "$detail"
  fi
}

# ── T68 — tunnel-create HALT (#13300 review, CTO ruling R2): `tunnel_creates` ─────────────────────────────────────────
#
# Any action list holding "create" at cloudflare_zero_trust_tunnel_cloudflared or ..._config counts; the apply job
# HALTs on it OUTSIDE the destroy_count sum, so [ack-destroy] cannot reach it. Fixtures are synthesized inline
# (cq-test-fixtures-synthesized-only). TEST-SIDE type literals, never read from the filter.
TC_TYPES=(cloudflare_zero_trust_tunnel_cloudflared cloudflare_zero_trust_tunnel_cloudflared_config)
_tc_plan() { # <type> <actions-json> -> one-entry plan JSON
  jq -cn --arg t "$1" --argjson a "$2" '{resource_changes:[{address:($t + ".web"),mode:"managed",type:$t,name:"web",change:{actions:$a,before:null,after:{}}}]}'
}
_tc_shape_check() { # <filter file> -> mismatch detail (empty = every shape scored as wanted)
  local filter="$1" t shape want got detail='' tmp; tmp="$(mktemp)"
  for t in "${TC_TYPES[@]}"; do
    for shape in '["create"]:1' '["delete","create"]:1' '["create","delete"]:1' '["update"]:0' '["delete"]:0' '["no-op"]:0' '["forget"]:0'; do
      want="${shape##*:}"
      _tc_plan "$t" "${shape%:*}" > "$tmp"
      got="$(jq -f "$filter" "$tmp" | jq -r '.tunnel_creates')"
      [[ "$got" == "$want" ]] || detail="${detail} ${t} actions=${shape%:*} got=${got} want=${want};"
    done
  done
  # a create of a neighbouring type (the tunnel route, the virtual network, an Access app) is not a tunnel birth
  for t in cloudflare_zero_trust_tunnel_route cloudflare_zero_trust_tunnel_virtual_network cloudflare_zero_trust_access_application; do
    _tc_plan "$t" '["create"]' > "$tmp"
    got="$(jq -f "$filter" "$tmp" | jq -r '.tunnel_creates')"
    [[ "$got" == "0" ]] || detail="${detail} neighbour ${t} create got=${got} want=0;"
  done
  rm -f "$tmp"
  printf '%s' "$detail"
}

t_tunnel_creates_counter() { # T68a
  local d; d="$(_tc_shape_check "$FILTER")"
  if [[ -z "$d" ]]; then
    _report "T68a tunnel_creates counts create, delete+create and create+delete at the tunnel and its config, and 0 on update, delete, no-op, forget and neighbour types" ok
  else
    _report "T68a tunnel_creates verb and type table" fail "$d"
  fi
}

t_tunnel_creates_mutant_config_type_dropped() { # T68b
  local mut; mut="$(mktemp)"
  sed '/^  tunnel_creates: (/,/^  ),/ s/ or \.type == "cloudflare_zero_trust_tunnel_cloudflared_config")/)/' "$FILTER" > "$mut"
  if cmp -s "$FILTER" "$mut"; then
    _report "T68b mutant: dropping the _config type from tunnel_creates" fail "the mutation did not land"
  elif [[ -z "$(_tc_shape_check "$FILTER")" && -n "$(_tc_shape_check "$mut")" ]]; then
    _report "T68b mutant: dropping the _config type from tunnel_creates is caught by T68a's table (control green)" ok
  else
    _report "T68b mutant: dropping the _config type from tunnel_creates is caught" fail "control or mutant verdict wrong"
  fi
  rm -f "$mut"
}

# EXECUTED (the T66o shape): the REAL apply step through the line before the destroy_count sum, under bash -e with
# [ack-destroy] in HEAD_MSG. A tunnel replace plan exits 1 with the tunnel HALT text and its own plan-line grep; the
# real baseline falls through; and the executor sees each way of skipping or neutering the HALT.
t_apply_job_tunnel_create_halt_executes() { # T68c
  local txt plan i detail=''
  txt="$(mktemp)"; plan="$(mktemp)"
  for i in $(seq 1 30); do printf '  # hcloud_volume.tunnel_noise%s will be created\n' "$i"; done > "$txt"
  printf '  # cloudflare_zero_trust_tunnel_cloudflared.web must be replaced\nPlan: 1 to add, 0 to change, 1 to destroy.\n' >> "$txt"
  _tc_plan cloudflare_zero_trust_tunnel_cloudflared '["delete","create"]' > "$plan"
  _run_apply_halt_span "$plan" "$txt"
  [[ "$APPLY_SPAN_RC" == "1" ]] || detail="${detail} replace-rc=${APPLY_SPAN_RC}(want 1):${APPLY_SPAN_OUT:0:200};"
  grep -q 'Cloudflare tunnel resource' <<<"$APPLY_SPAN_OUT" || detail="${detail} tunnel-halt-message-missing;"
  grep -qE '^  # cloudflare_zero_trust_tunnel_cloudflared\.web must be replaced$' <<<"$APPLY_SPAN_OUT" || detail="${detail} grep-output-lacks-tunnel-line;"
  grep -q 'noise' <<<"$APPLY_SPAN_OUT" && detail="${detail} grep-printed-unrelated-lines;"
  grep -qF '[skip-web-platform-apply]' <<<"$APPLY_SPAN_OUT" || detail="${detail} UNWEDGE-text-missing;"
  _run_apply_halt_span "$FIXTURES/tfplan-web-platform-real-baseline.json" "$txt"
  [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} real-baseline-rc=${APPLY_SPAN_RC}(want 0):${APPLY_SPAN_OUT:0:200};"
  local -a MUTS=(
    '/tunnel_creates" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1[[ "$HEAD_MSG" == *"[ack-destroy]"* ]] \&\& exit 0\n\1exit 1/'
    '/tunnel_creates" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1exit 0/'
    's/^( *)(tunnel_creates=.*)$/\1\2\n\1[[ "$HEAD_MSG" == *"[ack-destroy]"* ]] \&\& tunnel_creates=0/'
    's/"\$tunnel_creates" -gt 0 \]\]/"$tunnel_creates" -gt 999 ]]/'
  )
  local -a MUT_NAMES=(HEAD_MSG-before-exit-1 exit-1-flipped-to-0 HEAD_MSG-counter-rewrite threshold-raised)
  for i in "${!MUTS[@]}"; do
    _run_apply_halt_span "$plan" "$txt" "${MUTS[$i]}"
    [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} instrument-${MUT_NAMES[$i]}-rc=${APPLY_SPAN_RC}(want 0);"
  done
  rm -f "$txt" "$plan"
  if [[ -z "$detail" ]]; then
    _report "T68c the REAL apply step, run with [ack-destroy] in HEAD_MSG under bash -e, exits 1 on a tunnel replace (tunnel HALT text, its own plan-line grep), falls through on the real baseline, and the executor sees each of 4 skip/neuter mutations" ok
  else
    _report "T68c the real apply step executes the tunnel-create HALT as a hard stop" fail "$detail"
  fi
}

# ── T69 — the git-data LUKS volume (#14762, ADR-282): `git_data_volume_changes`, and the ack on a protection lift ────
#
# hcloud_volume.git_data_luks may hold the only copy of users' repositories, and the per-merge apply targets it so its
# delete protection reaches the live volume. That target may only ever UPDATE it: a create (state lost, volume gone)
# plans a BLANK replacement that first boot then formats, and a delete detaches the mounted store before Hetzner refuses
# it. create/delete/forget/move/unreadable HALT outside the destroy_count sum; an update passes, except that switching
# delete_protection off counts in nested_deletes, so that merge needs [ack-destroy]. TEST-SIDE literal address.
GDV_ADDR=hcloud_volume.git_data_luks
_gdv_plan() { # <address> <actions-json> [previous_address] [before-json] [after-json] -> one-entry plan JSON
  jq -cn --arg a "$1" --argjson v "$2" --arg p "${3:-}" --argjson b "${4:-null}" --argjson n "${5:-null}" \
    '{resource_changes:[{address:$a,mode:"managed",type:"hcloud_volume",name:"git_data_luks",change:{actions:$v,before:$b,after:$n}} + (if $p == "" then {} else {previous_address:$p} end)]}'
}
_gdv_check() { # <filter file> -> mismatch detail (empty = every shape scored as wanted)
  local filter="$1" a shape prev want got detail='' tmp; tmp="$(mktemp)"
  # address | actions | previous_address | want
  while IFS='|' read -r a shape prev want; do
    _gdv_plan "$a" "$shape" "$prev" > "$tmp"
    got="$(jq -f "$filter" "$tmp" | jq -r '.git_data_volume_changes')"
    [[ "$got" == "$want" ]] || detail="${detail} ${a} ${shape} prev=${prev:-none} got=${got} want=${want};"
  done <<ROWS
${GDV_ADDR}|["create"]||1
${GDV_ADDR}|["delete"]||1
${GDV_ADDR}|["delete","create"]||1
${GDV_ADDR}|["create","delete"]||1
${GDV_ADDR}|["forget"]||1
${GDV_ADDR}|[]||1
${GDV_ADDR}|{}||1
${GDV_ADDR}[0]|["create"]||1
module.x.${GDV_ADDR}|["delete"]||1
hcloud_volume.renamed|["no-op"]|${GDV_ADDR}|1
hcloud_volume.renamed|["update"]|${GDV_ADDR}[0]|1
${GDV_ADDR}|["update"]||0
${GDV_ADDR}|["no-op"]||0
${GDV_ADDR}|["read"]||0
${GDV_ADDR}|["no-op"]|hcloud_volume.other|0
hcloud_volume.git_data_luks2|["create"]||0
hcloud_volume.workspaces["web-2"]|["create"]||0
hcloud_volume_attachment.git_data_luks|["delete","create"]||0
ROWS
  rm -f "$tmp"
  printf '%s' "$detail"
}

t_git_data_volume_counter() { # T69a
  local d; d="$(_gdv_check "$FILTER")"
  if [[ -z "$d" ]]; then
    _report "T69a git_data_volume_changes counts create, delete, replace, forget, a move and an unreadable action at the git-data volume, and 0 on update, no-op, read and neighbours" ok
  else
    _report "T69a git_data_volume_changes verb and address table" fail "$d"
  fi
}

t_git_data_volume_counter_mutants() { # T69b
  local mut e detail='' ctl; mut="$(mktemp)"
  ctl="$(_gdv_check "$FILTER")"; [[ -z "$ctl" ]] || detail=" control red;"
  for e in 's/\. == "create" or //' 's/ or \. == "delete"//' 's/ or \. == "forget"//' 's/\.previous_address\?/.previous_address_x?/' \
           's/== 0/== 99/' 's/\. == "create" or/. == "update" or . == "create" or/'; do
    sed -E "/^  git_data_volume_changes: \\(/,/^  \\),/ ${e}" "$FILTER" > "$mut"
    if cmp -s "$FILTER" "$mut"; then detail="${detail} mutation did not land: ${e};"
    elif [[ -z "$(_gdv_check "$mut")" ]]; then detail="${detail} survived: ${e};"; fi
  done
  rm -f "$mut"
  if [[ -z "$detail" ]]; then
    _report "T69b 6 mutants of git_data_volume_changes (each verb dropped, move dropped, empty actions, update added) are caught by T69a's table (control green)" ok
  else
    _report "T69b mutants of git_data_volume_changes are caught" fail "$detail"
  fi
}

t_git_data_volume_lift_needs_ack() { # T69c
  local tmp detail='' a v b n want got; tmp="$(mktemp)"
  # address | actions | before | after | want nested_deletes:git_data_volume_changes
  while IFS='|' read -r a v b n want; do
    _gdv_plan "$a" "$v" "" "$b" "$n" > "$tmp"
    got="$(jq -f "$FILTER" "$tmp" | jq -r '"\(.nested_deletes):\(.git_data_volume_changes)"')"
    [[ "$got" == "$want" ]] || detail="${detail} ${a} ${v} ${b}->${n} got=${got} want=${want};"
  done <<ROWS
${GDV_ADDR}|["update"]|{"delete_protection":true}|{"delete_protection":false}|1:0
${GDV_ADDR}|["update"]|{"delete_protection":true}|{"delete_protection":null}|1:0
${GDV_ADDR}|["update"]|{"delete_protection":true}|{}|1:0
${GDV_ADDR}[0]|["update"]|{"delete_protection":true}|{"delete_protection":false}|1:0
module.x.${GDV_ADDR}|["update"]|{"delete_protection":true}|{"delete_protection":false}|1:0
${GDV_ADDR}|["update"]|{"delete_protection":false}|{"delete_protection":true}|0:0
${GDV_ADDR}|["update"]|{"delete_protection":false,"size":20}|{"delete_protection":false,"size":40}|0:0
${GDV_ADDR}|["update"]|{"delete_protection":true,"size":20}|{"delete_protection":true,"size":40}|0:0
${GDV_ADDR}|["no-op"]|{"delete_protection":true}|{"delete_protection":false}|0:0
hcloud_volume.workspaces["web-2"]|["update"]|{"delete_protection":true}|{"delete_protection":false}|0:0
ROWS
  _gdv_plan "$GDV_ADDR" '["update"]' "" '{"delete_protection":true}' '{"delete_protection":false}' > "$tmp"
  got="$(_run_gate "$tmp" "chore: lift")"; [[ "$got" == *:1 ]] || detail="${detail} un-acked lift passed the gate (${got});"
  got="$(_run_gate "$tmp" $'chore: lift\n\n[ack-destroy]')"; [[ "$got" == *:0 ]] || detail="${detail} acked lift was refused (${got});"
  rm -f "$tmp"
  if [[ -z "$detail" ]]; then
    _report "T69c switching the git-data volume's delete_protection off needs [ack-destroy]; switching it on, or a size change, does not" ok
  else
    _report "T69c a protection lift needs [ack-destroy]" fail "$detail"
  fi
}

# EXECUTED (the T68c shape): the REAL apply step up to the destroy_count sum, with [ack-destroy] in HEAD_MSG.
t_apply_job_git_data_volume_halt_executes() { # T69d
  local txt plan v i detail=''
  txt="$(mktemp)"; plan="$(mktemp)"
  for i in $(seq 1 30); do printf '  # hcloud_volume.noise%s will be created\n' "$i"; done > "$txt"
  printf '  # hcloud_volume.git_data_luks will be created\nPlan: 1 to add, 0 to change, 0 to destroy.\n' >> "$txt"
  for v in '["delete"]' '["forget"]' '["create"]'; do
    _gdv_plan "$GDV_ADDR" "$v" > "$plan"
    _run_apply_halt_span "$plan" "$txt"
    [[ "$APPLY_SPAN_RC" == "1" ]] || detail="${detail} ${v}-rc=${APPLY_SPAN_RC}(want 1):${APPLY_SPAN_OUT:0:200};"
    grep -q 'only copy' <<<"$APPLY_SPAN_OUT" || detail="${detail} ${v}-halt-message-missing;"
  done
  grep -qE '^  # hcloud_volume\.git_data_luks will be created$' <<<"$APPLY_SPAN_OUT" || detail="${detail} grep-output-lacks-the-volume-line;"
  grep -q 'noise' <<<"$APPLY_SPAN_OUT" && detail="${detail} grep-printed-unrelated-lines;"
  grep -qF '[skip-web-platform-apply]' <<<"$APPLY_SPAN_OUT" || detail="${detail} UNWEDGE-text-missing;"
  local -a MUTS=(
    '/git_data_volume_changes" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1[[ "$HEAD_MSG" == *"[ack-destroy]"* ]] \&\& exit 0\n\1exit 1/'
    '/git_data_volume_changes" -gt 0/,/^ *fi *$/ s/^( *)exit 1 *$/\1exit 0/'
    's/^( *)(git_data_volume_changes=.*)$/\1\2\n\1[[ "$HEAD_MSG" == *"[ack-destroy]"* ]] \&\& git_data_volume_changes=0/'
    's/"\$git_data_volume_changes" -gt 0 \]\]/"$git_data_volume_changes" -gt 999 ]]/'
  )
  local -a MUT_NAMES=(HEAD_MSG-before-exit-1 exit-1-flipped-to-0 HEAD_MSG-counter-rewrite threshold-raised)
  for i in "${!MUTS[@]}"; do
    _run_apply_halt_span "$plan" "$txt" "${MUTS[$i]}"
    [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} instrument-${MUT_NAMES[$i]}-rc=${APPLY_SPAN_RC}(want 0);"
  done
  # Exactly one assignment in the span: a second one could zero the counter under any token or event name.
  i="$(_job_block "$WORKFLOW_YML" "apply" | grep -vE '^[[:space:]]*#' | grep -cE "git_data_volume_changes=[^']" || true)"
  [[ "$i" == "1" ]] || detail="${detail} git_data_volume_changes assigned ${i} times (want 1);"
  # The unlock refusal sits after the span, so its text is read from the job: it must say whose review an ack needs.
  i="$(_job_block "$WORKFLOW_YML" "apply" | grep -cF "Do NOT ack it yourself: revert it, or get the owner's and the CLO's review first" || true)"
  [[ "$i" == "1" ]] || detail="${detail} unlock-refusal-text ${i} times (want 1);"
  # This PR's own delivery (protection off -> on) must fall through.
  _gdv_plan "$GDV_ADDR" '["update"]' "" '{"delete_protection":false}' '{"delete_protection":true}' > "$plan"
  _run_apply_halt_span "$plan" "$txt"
  [[ "$APPLY_SPAN_RC" == "0" ]] || detail="${detail} protection-on-rc=${APPLY_SPAN_RC}(want 0):${APPLY_SPAN_OUT:0:200};"
  rm -f "$txt" "$plan"
  if [[ -z "$detail" ]]; then
    _report "T69d the REAL apply step exits 1 on a create, delete and forget of the git-data volume despite [ack-destroy], prints its plan line, sees 4 neuter mutations, and lets the protection update through" ok
  else
    _report "T69d the real apply step executes the git-data volume HALT as a hard stop" fail "$detail"
  fi
}

# ── #6997: the shared fail-closed preamble is INVOKED, not merely sourced ─────────
#
# A1/A2 pin the two degraded shapes the retrofit closes. Both PASSED this gate's
# predecessor: an entry with "actions": [] is invisible to `any(...)` and to
# `index("delete")` simultaneously, and a scalar `.change` makes a negative-search
# classifiability check read a jq ERROR as "condition false".
#
# A4 is the arm that nothing in test-plan-gate-preamble.sh can replace: it proves THIS
# gate CALLS the preamble. Neutering the call must leave the plan REJECTED (so the
# retrofit never opened a door) while the preamble-distinctive signature DISAPPEARS (so
# the rejection was really the preamble's).
#
# THE ANCHOR IS NOT THE GATE NAME. Every abort this gate emits — including its own
# pre-existing ones — is prefixed with the gate name, so a name anchor cannot tell a
# preamble abort from a gate abort and the arm would be a redness detector, not a
# binding. `unclassifiable plan entry` is text only the preamble can produce.
#
# A3 (the happy plan still PASSES) is NOT duplicated here: this suite's existing PASS
# arms already are it, and an always-aborting gate would redden them.

# This suite records through _report and allocates no shared TMP, so the harness's
# pass/fail/TMP contract is satisfied by three adapters rather than by rewriting it.
pass() { _report "$1" ok; }
fail() { _report "$1" fail "${3:-}"; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
_PG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="${_PG_DIR}/lib/web2-retire-gate.sh"
PREAMBLE="${_PG_DIR}/lib/plan-gate-preamble.sh"
# shellcheck source=tests/scripts/lib/gate-suite-harness.sh
source "${_PG_DIR}/lib/gate-suite-harness.sh"


# The harness's own wrappers self-test here. gate_check() and gate_mutate_layered() are defined in
# gate-suite-harness.sh, not in this file, so this suite's local instrument self-test never drove
# them: a bare `pass "$name"` in gate_check left six suites totalling 280 assertions green on ONE
# edit. Placed after GATE/PREAMBLE are set, because gate_mutate_layered reads both.
gate_harness_selftest || true

mk_plan "$TMP/pg-d5.json" "[$(rc_empty_actions 'hcloud_volume.workspaces' 'hcloud_volume')]"
mk_plan "$TMP/pg-d6.json" "[$(rc_scalar_change 'hcloud_volume.workspaces' 'hcloud_volume')]"

gate_check "A1 (D5): an EMPTY actions array hiding a destroy => fail-closed ABORT" \
  web2_retire_gate 1 "unclassifiable plan entry" "$TMP/pg-d5.json"
gate_check "A1 (D5): the ABORT is the preamble's and names this gate" \
  web2_retire_gate 1 "web2_retire_gate: ABORT — unclassifiable" "$TMP/pg-d5.json"
gate_check "A2 (D6): a SCALAR .change => fail-closed ABORT" \
  web2_retire_gate 1 "unclassifiable plan entry" "$TMP/pg-d6.json"
gate_check "A2 (D6): the ABORT names the offending address" \
  web2_retire_gate 1 "hcloud_volume.workspaces" "$TMP/pg-d6.json"

gate_mutate_layered "A4: classifiability call (invoked, not merely sourced)" \
  's/^  plan_gate_assert_classifiable .*/  :/' \
  "unclassifiable plan entry" "jq filter failed" \
  web2_retire_gate "$TMP/pg-d5.json"




# ---------------------------------------------------------------------------------------
# AC72 — PF9b MECHANIZED: the apex `moved` actually re-addressed the survivor (#7640 PR4b)
# ---------------------------------------------------------------------------------------
# THE HAZARD THIS EXISTS FOR, AND WHY NOTHING ELSE CATCHES IT.
#
# PR4b flips the apex A record to a CNAME at ONE Terraform address, so core
# serialises Delete->Create and the Cloudflare 81053 collision (an A and a CNAME
# coexisting at one name) cannot occur. That property depends ENTIRELY on the
# `moved` block's `from` naming the key that is actually in STATE.
#
# Terraform does not error on a `moved` whose source is absent from state. It
# no-ops. `pages_apex` then plans as a BARE CREATE while the real survivor plans
# as a SEPARATE delete: two unrelated addresses, dispatched concurrently, hazard
# fully restored, no error anywhere.
#
# Two drift shapes produce exactly that, and both defeat every other gate:
#   - a CONSISTENT repo-side rename of the pin and the `dns.tf` key, which passes
#     `apex-single-node-replace.test.sh` 11/11 because that guard is static text;
#   - a PR4a that merged without CONVERGING ([skip-web-platform-apply], or a
#     failed apply), leaving state with four instances while the repo says one.
#
# `[ack-destroy]` cannot discriminate either, because `destroy_count` is 1 in the
# CORRECT plan and 1 in the BROKEN one. This clause is the only check in the
# system that reads what the plan is moving FROM rather than what the text says.
APEX_MOVE_SURVIVOR='cloudflare_record.github_pages["185.199.108.153"]'

_apex_orphans() { # <fixture> -> the counter, or "ERROR"
  local out
  out=$(jq -f "$FILTER" < "$1" 2>/dev/null | jq -r '.apex_move_orphans') || { echo "ERROR"; return; }
  [[ "$out" =~ ^[0-9]+$ ]] || { echo "ERROR"; return; }
  echo "$out"
}

# Both directions, each fixtured ALONE. A suite whose fixtures all trip cannot
# see a clause that became too aggressive, and one whose fixtures all pass cannot
# see one that stopped firing.
# THE TRUTH TABLE. The property is "no pages_apex create alongside ANY
# github_pages delete" — i.e. NOT TWO ADDRESSES — not "the move resolved".
# Every conjunct is made load-bearing by at least one fixture that isolates it,
# because a fixture set that moves only one axis leaves the others satisfied
# vacuously: the review panel proved that deleting the `.type`, `.name` and
# `index("create")` conjuncts each left the previous four-row set fully green.
#
# fixture      | shape                                              | expect
# correct      | replace carrying previous_address, no sibling      | 0
# orphaned     | bare create + a separate github_pages delete       | 1
# wrongkey     | replace from a DIFFERENT key, no sibling delete    | 0
# converged    | no pages_apex create at all                        | 0
# midreplace   | bare create, NO sibling delete (the recovery)      | 0
# unconverged  | correct previous_address + 3 sibling deletes       | 3
# otherrecord  | an unrelated create + a github_pages delete        | 0
# wrongtype    | a non-cloudflare_record labelled pages_apex        | 0
_ac72_row() { # <fixture> <expected> <description>
  local got; got="$(_apex_orphans "$FIXTURES/tfplan-web-platform-pr4b-apex-move-$1.json")"
  [[ "$got" == "$2" ]] \
    && _report "AC72 [$1]: $3" ok \
    || _report "AC72 [$1]: $3" FAIL "expected $2, got '$got'"
}

_ac72_row correct 0 "a correct single-address replace reads 0"
_ac72_row orphaned 1 "a no-opped move (bare create + a separate github_pages delete) is caught"

# wrongkey reads 0 DELIBERATELY under this property, and the change is a
# correction rather than a weakening. A replace moved from a different key is
# still ONE address in flight, so there is no collision to prevent; if state also
# held the survivor, that survivor would appear as a sibling delete and the
# `unconverged` row is what catches it. Repo-side byte-identity of the pin
# remains covered by apex-single-node-replace.test.sh M3, which is where a text
# assertion belongs.
_ac72_row wrongkey 0 "a single-address replace from another key is not a two-address hazard"
_ac72_row converged 0 "once converged (no pages_apex create) the tripwire stays silent"

# THE RECOVERY THE PREVIOUS CLAUSE BLOCKED. A replace that dies between Delete
# and Create leaves state holding neither address, so the re-run's moved no-ops
# for a legitimate reason and pages_apex plans as a bare create. There is no
# surviving A record to collide with. The old clause scored this 1 and HALTed it
# above the ack — with no bypass — in the single worst state of the migration:
# apex recordless, NXDOMAIN negative-cached for 1800 s against the zone SOA.
_ac72_row midreplace 0 "the died-mid-replace recovery is NOT blocked (no sibling delete = no second address)"

# THE CASE THE PREVIOUS CLAUSE MISSED. previous_address is CORRECT here, so a
# previous_address-only check reads clean, while three orphan siblings plan as
# separate concurrent deletes. destroy_count is 4, and PR4b's merge commit
# already carries [ack-destroy] for the healthy destroy_count of 1 — so the ack
# authorising the intended replace would have authorised these too.
_ac72_row unconverged 3 "an unconverged PR4a (correct previous_address + 3 orphan siblings) IS caught"

# Conjunct isolation: without `.name`/`.type` these score 1 and HALT a routine
# apply with an error about the apex.
_ac72_row otherrecord 0 "an unrelated record's create alongside a github_pages delete is not counted"
_ac72_row wrongtype 0 "a non-cloudflare_record labelled pages_apex is not counted"

# NON-VACUITY OF THE COUNTER ITSELF. Every clause reads `.resource_changes[]?`,
# so a structurally empty plan yields 0 for every counter and the workflow's
# `^[0-9]+$` validation accepts it — a plan JSON that is empty or not an array
# would pass every gate in the step. Assert the filter refuses to grade one.
_pv="$(printf '{"format_version":"1.2"}' | jq -f "$FILTER" 2>/dev/null | jq -r '.plan_ok' 2>/dev/null || true)"
[[ "$_pv" == "false" ]] \
  && _report "AC72: a plan with no resource_changes array is flagged ungradeable (plan_ok=false)" ok \
  || _report "AC72: a plan with no resource_changes array is flagged ungradeable" FAIL "plan_ok='$_pv'"
_pv="$(jq -f "$FILTER" < "$FIXTURES/tfplan-web-platform-pr4b-apex-move-correct.json" | jq -r '.plan_ok')"
[[ "$_pv" == "true" ]] \
  && _report "AC72: a real plan is gradeable (plan_ok=true) — the flag is not stuck false" ok \
  || _report "AC72: a real plan is gradeable (plan_ok=true)" FAIL "plan_ok='$_pv'"

# DRIFT PARITY, over the literals that are actually pinned.
#
# The filter no longer carries the survivor IP at all: counting the CO-OCCURRENCE
# of a pages_apex create with a github_pages delete expresses the hazard ("not two
# addresses") without needing to know which address survived. That removed one of
# the three copies rather than guarding it — the best outcome available.
#
# Two literals remain, and each is asserted across the files that share it:
#   - the survivor IP: dns.tf's moved.from  <->  the static guard's SURVIVING_APEX_KEY
#   - the resource NAME: dns.tf's moved.to  <->  the filter's `.name ==` selector
# A rename touching one side of either pair is the co-mutation class AC72 exists
# to catch, one level down.
_guard_key=$(grep -oE '^SURVIVING_APEX_KEY="[^"]+"' \
  "$REPO_ROOT/apps/web-platform/infra/apex-single-node-replace.test.sh" | sed 's/.*="//; s/"$//' || true)
_dns_key=$(grep -oE 'from = cloudflare_record\.github_pages\["[0-9.]+"\]' \
  "$REPO_ROOT/apps/web-platform/infra/dns.tf" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' || true)
if [[ -n "$_guard_key" && "$_guard_key" == "$_dns_key" ]]; then
  _report "AC72: the survivor IP agrees between dns.tf's moved.from and the static guard ($_guard_key)" ok
else
  _report "AC72: the survivor IP agrees between dns.tf's moved.from and the static guard" FAIL \
    "guard='$_guard_key' dns.tf='$_dns_key'"
fi

_jq_name=$(grep -oE 'select\(\.name == "pages_apex"\)' "$FILTER" | head -1 | grep -oE '"pages_apex"' | tr -d '"' || true)
_dns_name=$(grep -oE '^  to   = cloudflare_record\.[a-z_0-9]+' \
  "$REPO_ROOT/apps/web-platform/infra/dns.tf" | sed 's/.*cloudflare_record\.//' || true)
if [[ -n "$_jq_name" && "$_jq_name" == "$_dns_name" ]]; then
  _report "AC72: the pages_apex resource NAME agrees between the filter and dns.tf's moved.to ($_jq_name)" ok
else
  _report "AC72: the pages_apex resource NAME agrees between the filter and dns.tf's moved.to" FAIL \
    "filter='$_jq_name' dns.tf='$_dns_name'"
fi

# THE TRIPWIRE IS NOT ACK-BYPASSABLE. `[ack-destroy]` authorizes a destroy; it
# cannot authorize a plan whose ordering property is absent, and the counts are
# identical in both cases — so an ack-gated arm here would be no gate at all.
# Mirrors the host_creates HALT, which sits above the ack for the same reason.
_wf="$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml"
_halt_line=$(grep -n 'apex_move_orphans" -gt 0\|apex_move_orphans" -ne 0' "$_wf" | head -1 | cut -d: -f1 || true)
# One pattern, scoped to the line that READS the ack. The previous primary
# pattern matched zero lines in the workflow (inside single quotes grep saw a BRE
# with a literal backslash), so it was dead code that read as protective while a
# fallback silently did all the work.
_ack_line=$(grep -n 'ALL_MSGS.*ack-destroy' "$_wf" | head -1 | cut -d: -f1 || true)
if [[ -n "$_halt_line" && -n "$_ack_line" && "$_halt_line" -lt "$_ack_line" ]]; then
  _report "AC72: the apex-move HALT precedes the [ack-destroy] gate (line $_halt_line < $_ack_line)" ok
else
  _report "AC72: the apex-move HALT precedes the [ack-destroy] gate" FAIL \
    "halt='$_halt_line' ack='$_ack_line'"
fi

# MUTATION PROOF, not a read-through. Strip the clause from a sandbox copy of the
# filter and confirm the orphaned fixture stops being detected — an assertion
# that cannot be driven the other way is not evidence the clause is load-bearing.
_sbx=$(mktemp -d -t apex-ac72.XXXXXXXX) || { echo "[FATAL] mktemp failed" >&2; exit 2; }
# bash does NOT stack EXIT handlers — this replaced the suite's earlier
# `trap 'rm -rf "$TMP"' EXIT`, leaking $TMP on every run. One handler owns both.
trap 'rm -rf "$TMP" "$_sbx"' EXIT INT TERM HUP
sed '/apex_move_orphans: (/,/^  ),$/d' "$FILTER" > "$_sbx/mutant.jq"
if cmp -s "$_sbx/mutant.jq" "$FILTER"; then
  _report "AC72 mutation: the clause was actually removed from the sandbox copy" FAIL "sed matched nothing — this row scored the baseline"
else
  _mut=$(jq -f "$_sbx/mutant.jq" < "$FIXTURES/tfplan-web-platform-pr4b-apex-move-orphaned.json" 2>/dev/null | jq -r '.apex_move_orphans' || true)
  # A SIBLING KEY MUST STILL EVALUATE. `_mut` is empty whenever jq FAILS, which a
  # syntactically destroyed filter also does — so an empty result alone credits
  # "I broke the file" as "the clause is load-bearing". Requiring an untouched
  # counter to still return its expected value separates the two.
  _sib=$(jq -f "$_sbx/mutant.jq" < "$FIXTURES/tfplan-web-platform-pr4b-apex-move-orphaned.json" 2>/dev/null | jq -r '.resource_deletes' || true)
  [[ "$_sib" == "1" ]] \
    && _report "AC72 mutation: the mutant filter still parses (sibling counter intact) — the next row is not measuring a broken file" ok \
    || _report "AC72 mutation: the mutant filter still parses" FAIL "resource_deletes='$_sib', expected 1"
  [[ "$_mut" == "null" || -z "$_mut" ]] \
    && _report "AC72 mutation: removing the clause makes the orphaned plan undetectable (the clause is what detects it)" ok \
    || _report "AC72 mutation: removing the clause makes the orphaned plan undetectable" FAIL "mutant still reported '$_mut'"
fi

# #7695 — the LUKS passphrase HALT arms. Invoked HERE rather than in the runner list above
# because their definitions live below it; a call ahead of its definition is a `command not
# found` under `set -uo pipefail`, which this suite would report as a failure rather than
# silently skip.
t_luks_passphrase_replace_halts
t_luks_passphrase_no_ack_bypass
t_luks_passphrase_forget_halts
t_luks_passphrase_first_create_halts
t_luks_inngest_create_shapes
t_luks_rotations_baseline_zero
t_luks_rotations_parse_failure_fails_closed
t_undecidable_entries_counts_every_address
t_undecidable_halt_wired_and_upstream
t_luks_halt_message_names_the_counted_verbs
t_luks_counter_undecidable_actions_fails_closed
t_apply_job_luks_halt_job_scoped
t_workspaces_passphrase_replace_halts
t_workspaces_passphrase_no_ack_bypass
t_workspaces_passphrase_forget_halts
t_workspaces_passphrase_create_halts
t_workspaces_passphrase_create_scope_and_harness
t_workspaces_passphrase_create_arm_mutants_caught
t_workspaces_passphrase_every_address_counted
t_workspaces_passphrase_removal_mutants_caught
t_apply_job_luks_halt_names_workspaces
t_workspaces_passphrase_neighbours_not_counted
t_workspaces_passphrase_widening_mutant_caught
t_workspaces_passphrase_indexed_forms_counted
t_workspaces_passphrase_indexed_fixture_halts
t_workspaces_passphrase_normalization_mutant_caught
t_apply_job_luks_halt_executes
# Hello-key counter (F1): one invocation per row id, T66a-T66o.
t_relay_hello_replace_halts
t_relay_hello_no_ack_bypass
t_relay_hello_forget_halts
t_relay_hello_random_bytes_create_halts
t_relay_hello_secret_create_alone_legal
t_relay_hello_noop_reads_zero
t_relay_hello_update_only_halts
t_relay_hello_indexed_forms_counted
t_relay_hello_decoys_read_zero
t_relay_hello_undecidable_counts
t_relay_hello_mutant_random_bytes_removed
t_relay_hello_mutant_doppler_secret_removed
t_relay_hello_mutant_normalization_dropped
t_relay_hello_mutant_create_list_removed
t_apply_job_relay_hello_halt_executes
# Tunnel-create HALT (#13300 review, CTO ruling R2): T68a-T68c.
t_tunnel_creates_counter
t_tunnel_creates_mutant_config_type_dropped
t_apply_job_tunnel_create_halt_executes
t_git_data_volume_counter
t_git_data_volume_counter_mutants
t_git_data_volume_lift_needs_ack
t_apply_job_git_data_volume_halt_executes

# ── T67 — coalesced-commit feed for the kill-switch + [ack-destroy] gates (#12403). ────
#
# The merge-queue coalesce that buried [ack-deploy-policy] one squash below the tip
# (#12404) left the same tip-only blind spot on two sibling readers of
# github.event.head_commit.message: the preflight kill-switch (fail-UNSAFE — a buried
# [skip-web-platform-apply] is silently ignored and the apply runs inside the window the
# token was holding open) and the apply step's [ack-destroy] test (fail-closed — a buried
# ack refuses the apply). Both now read ALL_MSGS = tip + every event.commits[*].message,
# the identical idiom #12404 shipped for deploy_policy_gate (any-commit reach, CTO-ruled
# 2026-11-09).

_t67_kill_switch_run() {
  awk '
    /^      - id: kill_switch/ { instep = 1; next }
    instep && /^        run: \|/ { inrun = 1; next }
    inrun && /^          / { print; next }
    inrun { exit }
    instep && /^      [^ ]/ { instep = 0 }
  ' "$WORKFLOW_YML"
}

t67_coalesced_gate_feeds() {
  local blk
  blk="$(_job_block "$WORKFLOW_YML" "preflight" | grep -vE '^[[:space:]]*#' || true)"
  grep -qF 'EVENT_MSGS_JSON: ${{ toJSON(github.event.commits.*.message) }}' <<<"$blk" \
    && _report "T67a: the preflight job carries the EVENT_MSGS_JSON feed env" ok \
    || _report "T67a: the preflight job carries the EVENT_MSGS_JSON feed env" FAIL \
       "env line absent in comment-stripped preflight block"
  grep -nE '\$ALL_MSGS.*skip-web-platform-apply' <<<"$blk" >/dev/null \
    && _report "T67b: the kill_switch token test reads ALL_MSGS" ok \
    || _report "T67b: the kill_switch token test reads ALL_MSGS" FAIL \
       "no ALL_MSGS-reads-skip-token line in comment-stripped preflight block"
  blk="$(_job_block "$WORKFLOW_YML" "apply" | grep -vE '^[[:space:]]*#' || true)"
  grep -nE '\$ALL_MSGS.*ack-destroy' <<<"$blk" >/dev/null \
    && _report "T67c: the [ack-destroy] test reads ALL_MSGS" ok \
    || _report "T67c: the [ack-destroy] test reads ALL_MSGS" FAIL \
       "no ALL_MSGS-reads-ack-token line in comment-stripped apply block"
  grep -qF 'EVENT_MSGS_JSON: ${{ toJSON(github.event.commits.*.message) }}' <<<"$blk" \
    && grep -qF 'jq -r '"'"'join("\n")'"'"'' <<<"$blk" \
    && grep -qE 'ALL_MSGS=.*more_msgs' <<<"$blk" \
    && _report "T67h: the apply job carries the EVENT_MSGS_JSON feed + concat" ok \
    || _report "T67h: the apply job carries the EVENT_MSGS_JSON feed + concat" FAIL \
       "apply block lost the feed env, the jq concat, or the append line — consumer name alone reverts to tip-only"
}

t67_executed_kill_switch_span() {
  local run_body out log rc
  run_body="$(_t67_kill_switch_run)"
  out="$(mktemp -t t66-goutput.XXXXXX)"
  log="$(mktemp -t t66-runlog.XXXXXX)"

  : > "$out"; rc=0
  HEAD_MSG='chore: tip' \
    EVENT_MSGS_JSON='["feat: infra\n\n[skip-web-platform-apply]"]' \
    GITHUB_OUTPUT="$out" bash -e -c "$run_body" >"$log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] && grep -qF 'skip=true' "$out" \
    && _report "T67d executed: a line-anchored token buried in event.commits arms the kill-switch" ok \
    || _report "T67d executed: a line-anchored token buried in event.commits arms the kill-switch" FAIL \
       "rc=$rc GITHUB_OUTPUT: $(cat "$out") log: $(cat "$log")"

  : > "$out"; rc=0
  HEAD_MSG='chore: tip' \
    EVENT_MSGS_JSON='["feat: see [skip-web-platform-apply] note"]' \
    GITHUB_OUTPUT="$out" bash -e -c "$run_body" >"$log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] && grep -qF 'skip=false' "$out" \
    && _report "T67e executed: a mid-line token does not arm (anchor preserved through the concat)" ok \
    || _report "T67e executed: a mid-line token does not arm" FAIL "rc=$rc GITHUB_OUTPUT: $(cat "$out") log: $(cat "$log")"

  : > "$out"; rc=0
  HEAD_MSG='chore: tip' GITHUB_OUTPUT="$out" bash -e -c "$run_body" >"$log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] && grep -qF 'skip=false' "$out" \
    && _report "T67f executed: EVENT_MSGS_JSON absent (dispatch shape) degrades to tip-only" ok \
    || _report "T67f executed: EVENT_MSGS_JSON absent degrades to tip-only" FAIL "rc=$rc GITHUB_OUTPUT: $(cat "$out") log: $(cat "$log")"

  : > "$out"; rc=0
  HEAD_MSG=$'chore\n\n[skip-web-platform-apply]' \
    GITHUB_OUTPUT="$out" bash -e -c "$run_body" >"$log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] && grep -qF 'skip=true' "$out" \
    && _report "T67g executed: a tip-carried token still arms (baseline preserved)" ok \
    || _report "T67g executed: a tip-carried token still arms" FAIL "rc=$rc GITHUB_OUTPUT: $(cat "$out") log: $(cat "$log")"

  rm -f "$out" "$log"
}

t67_coalesced_gate_feeds
t67_executed_kill_switch_span

# ANTI-VACUITY FLOOR (#6997). Nothing else asserts that the assertions RAN. Every
# non-vacuity mechanism in this suite lives inside a helper — the `cmp -s` mutation floors,
# the layered contract's unmutated control, the preamble-distinctive anchors — so deleting
# the CALLS to those helpers silences all of them at once while the suite still exits 0,
# because the only merge gate is the `fail -eq 0` expression below and CI reads only the
# exit code. Measured: removing one arm block took a sibling suite from 13 assertions to 8,
# still exit 0.
#
# DELIBERATELY SELF-CONTAINED — bash builtins and this suite's own counters only, no
# harness function. The first version called a helper from gate-suite-harness.sh and the
# harness `source` lived INSIDE the arm block, so deleting the arms also undefined the
# floor: it exited 127 under `set -uo pipefail`, recorded nothing, and the suite passed. A
# floor that depends on the thing it guards is not a floor.
#
# A FLOOR, NOT EQUALITY — the count is developer-incremented, so `-eq` would redden the
# suite on every legitimately-added assertion and train people to bump it unread.
_ran=$((pass + fail))
# Measured on the as-written suite after the origin/main merge: 49 shared with the merge base,
# + 9 added by that branch, + 15 added by main (PR4b/AC72) = 73, then + 2 from later arms and
# + 2 cloudflare_list arms (#8364, T61/T62) = 77, + 10 deploy-pipeline-fix non-terraform_data
# delete arms (#8705, T63a-f, T56e-h) = 87, + 2 reboot_updates arms (T56i-j) = 89, + 10 workspaces passphrase HALT arms (#9377, T64, T64b-g: 4 gates + e + 4 removal mutants + g) = 99, + 6 review-round arms (T64h-m: neighbours, widening mutant,
# indexed forms, indexed fixture, normalization mutant, executed HALT segment) = 105, + 2 create-arm rows (the retirement change for #9372:
# T64n create scope plus the must-HALT harness row, T64o x 1 create-list removal mutant) = 107, + 4 inngest create-arm rows (#9879: T60l, T60m, T60n, and the second
# T64o create-list removal mutant for random_password.inngest_redis_luks; T60d flipped, not added) = 111, + 2 proxy-TLS flip rows (#12167, T47b flip CREATEs are not a retirement,
# T47c roster-change cert replace is ackable) = 113, + 8 origin-TLS rollback replay rows (ADR-321 item 10: T65 x 5 toggles, 2 cleanup, 1 hazard) = 121, + 15 relay hello-key counter rows (PR A of #8211 / #12167, F1: T66a-T66o, one
# _report call per id: a-j behaviour, k-n the four mutant rows, o the executed HALT segment) = 136, + 8 coalesced-feed rows (#12403:
# T67a-c feed pins + T67d-g executed kill-switch span + T67h apply-side feed pin; renumbered from T66 on the
# hello-key merge collision) = 144, + 1 T65 cleanup-fixture after-shape row (ADR-321 item 13, #10479) = 145, + 1 T29c bastion create row (#12866) = 146, + 3 tunnel-create rows (#13300 review, CTO ruling R2:
# T68a verb/type table, T68b config-type mutant, T68c executed HALT) = 149, + 4 git-data volume rows (#14762: T69a table, T69b mutants,
# T69c lift needs an ack, T69d executed HALT) = 153. Exact, not a
# ceiling: deleting a single arm invocation reports "only 152 assertions ran, floor is 153". The floor sits at the
# current count rather than leaving slack: the review panel showed 3 assertions of headroom absorbed a deleted arm
# silently, and slack in an anti-vacuity floor is attack budget, not padding. Re-derive with a green run when adding rows.
if [[ "$_ran" -lt 153 ]]; then
  fail=$((fail + 1))
  printf '  FAIL ANTI-VACUITY: only %s assertions ran, floor is 153. Arms were deleted, skipped, or the suite exited early.\n' "$_ran"
else
  printf '  ok   anti-vacuity floor: %s assertions ran (floor 153)\n' "$_ran"
fi

echo "=== $pass passed, $fail failed ==="
[[ "$fail" -eq 0 ]]
